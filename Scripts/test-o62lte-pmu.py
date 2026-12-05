#!/usr/bin/env python3
"""Exercise S4 eSIM PMU paging, keys and W1C through real ISPI transactions.

Usage: python3 Scripts/test-o62lte-pmu.py /path/to/vela_ap.bin [qemu-system-arm]
The CPU stays paused; no firmware or device storage is modified.
"""
import pathlib
import socket
import subprocess
import sys
import tempfile
import time

qemu = sys.argv[2] if len(sys.argv) > 2 else 'External/qemu-miwear/build/qemu-system-arm'
with tempfile.TemporaryDirectory(prefix='o62lte-pmu-') as directory:
    endpoint = directory + '/qtest'
    process = subprocess.Popen([
        qemu, '-M', 'miwear,profile=o62lte', '-kernel', sys.argv[1], '-S',
        '-display', 'none', '-serial', 'null', '-monitor', 'none',
        '-qtest', 'unix:' + endpoint + ',server=on,wait=off',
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
            print('PASS: PMU chip ID, paging, both buttons, edge masks and W1C')
    finally:
        process.terminate()
        process.communicate(timeout=10)
