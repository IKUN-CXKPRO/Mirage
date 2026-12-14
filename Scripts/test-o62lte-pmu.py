#!/usr/bin/env python3
"""Exercise S4 eSIM PMU paging, keys and W1C through real ISPI transactions.

Usage: python3 Scripts/test-o62lte-pmu.py /path/to/vela_ap.bin [qemu-system-arm]
The CPU stays paused; no firmware or device storage is modified.
"""
import json
import pathlib
import socket
import subprocess
import sys
import tempfile
import time

qemu = sys.argv[2] if len(sys.argv) > 2 else 'External/qemu-miwear/build/qemu-system-arm'
with tempfile.TemporaryDirectory(prefix='o62lte-pmu-') as directory:
    endpoint = directory + '/qtest'
    qmp_endpoint = directory + '/qmp'
    process = subprocess.Popen([
        qemu, '-M', 'miwear,profile=o62lte,battery-level=37', '-kernel', sys.argv[1], '-accel', 'qtest',
        '-display', 'none', '-serial', 'null', '-monitor', 'none',
        '-qtest-log', '/dev/null',
        '-qtest', 'unix:' + endpoint + ',server=on,wait=off',
        '-qmp', 'unix:' + qmp_endpoint + ',server=on,wait=off',
    ], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        for _ in range(200):
            if pathlib.Path(endpoint).exists():
                break
            if process.poll() is not None:
                raise RuntimeError(process.stderr.read().decode())
            time.sleep(0.02)
        with socket.socket(socket.AF_UNIX) as connection:
            connection.connect(endpoint)
            stream = connection.makefile('rwb', buffering=0)

            def command(value):
                stream.write((value + '\n').encode())
                result = stream.readline().decode().strip()
                assert result.startswith('OK'), (value, result)
                return int(result.split()[1], 0) if len(result.split()) > 1 else 0

            def transaction(register, value=None):
                word = register << 18
                word |= 1 << 26 if value is None else value << 2
                command(f'writel 0x5000a008 {word:#x}')
                assert command('readl 0x5000a00c') & 4
                return (command('readl 0x5000a008') >> 2) & 0xffff

            def select(page):
                transaction(0, 0xa000 | page << 4)

            # UART RX remains asserted after ICR until the FIFO is drained.
            command('writel 0x5000b02c 0x70')  # FIFO, eight-bit words
            command('writel 0x5000b030 0x381')  # enabled RX/TX and loopback
            command('writel 0x5000b038 0x10')
            for byte in range(16):
                command(f'writel 0x5000b000 {byte}')
            command('writel 0x5000b044 0x10')
            assert command('readl 0x5000b040') & 0x10
            for byte in range(16):
                assert command('readl 0x5000b000') == byte
            assert not command('readl 0x5000b040') & 0x10

            # Sensor SPI DMA must complete, including a partial FIFO burst.
            command('writel 0x58009000 7')
            command('writel 0x58009004 3')  # 8-bit loopback, SSE
            command('writel 0x58009024 3')  # RX/TX DMA requests
            command('writel 0x58120030 1')
            command('writel 0x20608000 0x12345678')
            command('writel 0x58120120 0x58009008')
            command('writel 0x58120124 0x20608100')
            command('writel 0x5812012c 0x88000004')
            command('writel 0x58120130 0x900d')  # P2M, source request 6
            command('writel 0x58120100 0x20608000')
            command('writel 0x58120104 0x58009008')
            command('writel 0x5812010c 0x84000004')
            command('writel 0x58120110 0x89c1')  # M2P, dest request 7
            assert command('readl 0x20608100') == 0x12345678
            assert command('readl 0x58120004') & 3 == 3
            assert command('readl 0x5812001c') & 3 == 0
            command('writel 0x58120008 3')
            command('writel 0x58009024 0')

            def gauge_read(register, count=1, address=0x64):
                controller = 0x58004000  # sensor I2C0
                command(f'writel {controller + 4:#x} {address:#x}')
                command(f'writel {controller + 0x6c:#x} 1')
                command(f'writel {controller + 0x10:#x} {register:#x}')
                result = []
                for index in range(count):
                    flags = 0x100 | (0x400 if index == 0 else 0)
                    flags |= 0x200 if index == count - 1 else 0
                    command(f'writel {controller + 0x10:#x} {flags:#x}')
                    result.append(command(f'readl {controller + 0x10:#x}'))
                return result

            assert gauge_read(0) == [0xa0]
            assert gauge_read(4, 2) == [37, 0]
            voltage = (3500 + 9 * 37) * 16 // 5
            assert gauge_read(2, 2) == [voltage >> 8, voltage & 255]
            assert gauge_read(0xa6) == [100]
            def charger_write(register, value):
                command('writel 0x58004004 0x68')
                command(f'writel 0x58004010 {register:#x}')
                command(f'writel 0x58004010 {0x200 | value:#x}')

            assert gauge_read(0x42, address=0x68) == [0xe7]
            charger_write(0x16, 1)
            with socket.socket(socket.AF_UNIX) as qmp:
                qmp.settimeout(5)
                qmp.connect(qmp_endpoint)
                messages = qmp.makefile('rwb', buffering=0)
                messages.readline()

                def execute(name, arguments=None):
                    request = {'execute': name}
                    if arguments is not None:
                        request['arguments'] = arguments
                    messages.write((json.dumps(request) + '\n').encode())
                    while True:
                        response = json.loads(messages.readline())
                        if 'error' in response:
                            raise RuntimeError(response)
                        if 'return' in response:
                            return response['return']

                execute('qmp_capabilities')
                for level, plugged, expected in ((37, False, 0), (37, True, 4),
                                                  (100, True, 1), (100, False, 0)):
                    execute('qom-set', {'path': '/machine', 'property': 'battery-level', 'value': level})
                    execute('qom-set', {'path': '/machine', 'property': 'battery-charging', 'value': plugged})
                    assert gauge_read(4) == [level]
                    assert gauge_read(3, address=0x68) == [expected]
                    select(1)
                    assert bool(transaction(0x48) & (1 << 12)) == (not plugged)
                execute('qom-set', {'path': '/machine', 'property': 'battery-charging', 'value': True})
                charger_write(0x15, 8)
                assert gauge_read(3, address=0x68) == [0]
                charger_write(0x15, 0)
                assert gauge_read(3, address=0x68) == [1]
                charger_write(0x12, 1)
                assert gauge_read(0x12, address=0x68) == [0]
                assert gauge_read(0x16, address=0x68) == [0]
            select(0)
            # SENS and AP share one physical PMU register file.
            command('writel 0x5800b008 0x4000000')
            assert (command('readl 0x5800b008') >> 2) & 0xffff == 0x1861
            assert transaction(0) == 0x1861
            select(1)
            transaction(0x47, 0x1234)  # must not alias page-zero register 47
            select(0)
            assert transaction(0x47) == 0
            assert transaction(0) == 0x1861  # page select preserves chip ID
            select(1)
            for pin in (117, 118):
                line, bit = pin - 82, 1 << (pin - 114)
                command(f'set_irq_in /machine/ispi pmu-gpio {line} 1')
                assert transaction(0x47) & bit
                transaction(0x4b, bit)  # GPIO group 2 IRQ enable
                transaction(0x73, bit)  # primary IRQ mask
                transaction(0x57, 0)    # falling edge
                command(f'set_irq_in /machine/ispi pmu-gpio {line} 0')
                assert not transaction(0x47) & bit
                assert transaction(0x6b) == bit
                assert transaction(0x14) & 0x50 == 0x50
                transaction(0x63, bit)  # W1C
                assert transaction(0x6b) == 0
                command(f'set_irq_in /machine/ispi pmu-gpio {line} 1')
                assert transaction(0x6b) == 0  # opposite edge is masked
            # MCU LPU wake reports 26 MHz / PLL ready after automatic switching.
            # STATUS26/PLL are hardware outputs, independent of written bits.
            for control, expected in ((0, 0), (0x1000, 0x5000),
                                      (0x2000, 0xa000), (0x3000, 0xf000),
                                      (0xc000, 0)):
                for base in (0x50000000, 0x58000000):
                    command(f'writel {base + 0x8c:#x} {control:#x}')
                    assert command(f'readl {base + 0x8c:#x}') == expected
            # The legacy TEE reads JEDEC ID using quad sampling of two
            # serial dies: eight FIFO bytes per ID byte, IO1 on each die.
            command('writel 0x50190204 0xc0000')
            command('writel 0x50190004 1')
            command('writel 0x50190000 0x3119f')
            samples = []
            for _ in range(6):
                word = command('readl 0x50190010')
                samples.extend((word >> shift) & 255 for shift in (0, 8, 16, 24))
            decoded = [sum(bool(samples[i * 8 + bit] & 2) << (7 - bit)
                           for bit in range(8)) for i in range(3)]
            assert decoded == [0xc8, 0x60, 0x17], decoded
            assert command('readl 0x5019000c') & 8  # FIFO drained
            assert command('readl 0x50188060') & 0x7f == 0x50
            command('writel 0x5018019c 1')
            assert command('readl 0x5018019c') == 3
            # VGLite STATE + DATA + END, clipping a 32-bit fill at the
            # right edge of a padded surface. Leave both guards untouched.
            buf, target = 0x38010000, 0x38020000
            for ctrl, fmt, color, expected in (
                (0x10000101, 0x102, 0xff332211, 0xff112233),  # opaque over
                (0x10000004, 0x103, 0x80332211, 0x80112233),  # replace
                (0x10000004, 0x123, 0xff332211, 0xff332211),  # swizzled
                (0x10000101, 0x103, 0x00000000, 0x12345678),  # transparent
            ):
                words = [0x30010a00, ctrl, 0x30010a02, color,
                         0x30040a10, fmt, target, 24, 0x00020005, 0,
                         0x40000001, 0, 1, 0x00020008, 0, 0]
                for i, word in enumerate(words):
                    command(f'writel {buf + 4 * i:#x} {word:#x}')
                for i in range(12):
                    command(f'writel {target + 4 * i:#x} 0x12345678')
                command(f'writel 0x501e0500 {buf:#x}')
                command(f'writel 0x501e0504 {len(words) // 2}')
                assert command('readl 0x501e0010') & 1
                pixels = [command(f'readl {target + 4 * i:#x}') for i in range(12)]
                assert pixels == ([0x12345678] + [expected] * 4 + [0x12345678]) * 2, pixels
            command('writel 0x501c01c0 0x200000')
            command('writel 0x501c0224 1')
            command('clock_step 20000000')
            status = command('readl 0x501c01c4')
            assert status & 0x80200000 == 0x80200000, hex(status)
            command('writel 0x20608000 0x12345678')
            assert command('readl 0x00608000') == 0x12345678
            command('writel 0x50000098 0xc0')  # secure/nonsecure doorbells
            assert command('readl 0x50000098') == 0xc0
            command('writel 0x5000009c 0x80')
            assert command('readl 0x50000098') == 0x40
            command('writel 0x5000009c 0x40')
            assert command('readl 0x50000098') == 0
            # Exercise each real mailbox pair in both directions. Clearing
            # a sender indication acknowledges it and raises sender done.
            for left, right, indication, rx_status, tx_status in (
                (0x500000a0, 0x40000134, (2, 2), (21, 13), (23, 15)),
                (0x50000128, 0x58000098, (4, 4), (24, 24), (28, 28)),
                (0x40000128, 0x580000a0, (4, 2), (24, 21), (28, 23)),
            ):
                for side, (sender, receiver) in enumerate(((left, right), (right, left))):
                    command(f'writel {sender:#x} {1 << indication[side]:#x}')
                    assert command(f'readl {receiver:#x}') & (1 << rx_status[1 - side])
                    command(f'writel {sender + 4:#x} {1 << indication[side]:#x}')
                    assert not command(f'readl {receiver:#x}') & (1 << rx_status[1 - side])
                    assert command(f'readl {sender:#x}') & (1 << tx_status[side])
                    command(f'writel {sender + 4:#x} 1')
                    assert not command(f'readl {sender:#x}') & (1 << tx_status[side])
            print('PASS: battery/charger, UART, PMU keys/IRQs, NOR, PSRAM, VGLite, LCDC and IPC')
    finally:
        process.terminate()
        process.communicate(timeout=10)
