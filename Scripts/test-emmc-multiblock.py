#!/usr/bin/env python3
"""Check eMMC multiblock DMA against an isolated temporary disk.

Usage: python3 Scripts/test-emmc-multiblock.py /path/to/vela_ap.bin [qemu-system-arm]
The o62lte board stays paused. Firmware and existing device disks are untouched.
"""
import pathlib
import socket
import struct
import subprocess
import sys
import tempfile
import time

qemu = sys.argv[2] if len(sys.argv) > 2 else 'External/qemu-miwear/build/qemu-system-arm'
with tempfile.TemporaryDirectory(prefix='mirage-emmc-') as directory:
    disk = pathlib.Path(directory) / 'emmc.img'
    with disk.open('wb') as image:
        image.truncate(4 * 1024 ** 3)
    endpoint = directory + '/qtest'
    with (pathlib.Path(directory) / 'qemu.log').open('wb') as log:
        process = subprocess.Popen([
            qemu, '-M', 'miwear,profile=o62lte', '-kernel', sys.argv[1],
            '-accel', 'qtest', '-display', 'none', '-serial', 'null',
            '-monitor', 'none', '-drive', f'if=sd,file={disk},format=raw',
            '-qtest-log', '/dev/null',
            '-qtest', f'unix:{endpoint},server=on,wait=off',
        ], stdout=subprocess.DEVNULL, stderr=log)
        try:
            for _ in range(200):
                if pathlib.Path(endpoint).exists():
                    break
                if process.poll() is not None:
                    raise RuntimeError('QEMU exited before opening qtest')
                time.sleep(0.02)
            with socket.socket(socket.AF_UNIX) as connection:
                connection.settimeout(10)
                connection.connect(endpoint)
                stream = connection.makefile('rwb', buffering=0)

                def command(value):
                    stream.write((value + '\n').encode())
                    result = stream.readline().decode().strip()
                    assert result.startswith('OK'), (value, result)
                    return result.split()[1] if len(result.split()) > 1 else '0'

                base = 0x50150000

                def write_register(offset, value, width='l'):
                    command(f'write{width} {base + offset:#x} {value:#x}')

                def read_register(offset):
                    return int(command(f'readl {base + offset:#x}'), 0)

                def card_command(number, argument=0, flags=0x1a, mode=0):
                    write_register(0x30, 0xffffffff)
                    write_register(0x08, argument)
                    write_register(0x0c, mode, 'w')
                    write_register(0x0e, number << 8 | flags, 'w')
                    command('clock_step 100000')
                    status = read_register(0x30)
                    assert not status & 0xffff8000, (number, hex(status))
                    return read_register(0x10)

                def write_memory(address, data):
                    for offset in range(0, len(data), 512):
                        chunk = data[offset:offset + 512]
                        command(f'write {address + offset:#x} {len(chunk)} 0x{chunk.hex()}')

                def read_memory(address, size):
                    return bytes.fromhex(command(f'read {address:#x} {size}')[2:])

                # Power, SD clock and status enables, followed by MMC identification.
                write_register(0x29, 15, 'b')
                write_register(0x2c, 7, 'w')
                write_register(0x34, 0xffffffff)
                card_command(0, flags=0)
                assert card_command(1, 0x40ff8000, 2) & 0xc0000000 == 0xc0000000
                card_command(2, flags=9)
                card_command(3, 1 << 16)
                card_command(7, 1 << 16, 0x1b)
                card_command(16, 512)

                def transfer(number, sector, parts, data=None, counted=False):
                    size = sum(parts)
                    assert size % 512 == 0
                    if counted:
                        card_command(23, size // 512)
                    address, table = 0x20008000, 0x20003000
                    write_memory(address, data if data is not None else b'\xa7' * size)
                    descriptors = bytearray()
                    offset = 0
                    for index, length in enumerate(parts):
                        # ADMA2 data addresses have four-byte alignment.
                        assert (address + offset) % 4 == 0
                        attributes = 0x23 if index == len(parts) - 1 else 0x21
                        descriptors += struct.pack('<HHI', attributes, length & 0xffff,
                                                   address + offset)
                        offset += length
                    write_memory(table, descriptors)
                    write_register(0x28, 0x10, 'b')  # 32-bit ADMA2
                    write_register(0x58, table)
                    write_register(0x04, 512, 'w')
                    write_register(0x06, size // 512, 'w')
                    mode = 0x23 | (0x10 if number == 18 else 0)
                    card_command(number, sector, 0x3a, mode)
                    assert read_register(0x30) & 2, 'DMA transfer did not complete'
                    if not counted:
                        card_command(12, flags=0x1b)
                    return read_memory(address, size)

                for parts in ([8704], [4, 508, 12, 500, 516, 7164],
                              [512] * 17, [65536]):
                    size = sum(parts)
                    payload = bytes((index * 73 + (index >> 8) * 19) & 255
                                    for index in range(size))
                    for counted in (True, False):
                        transfer(25, 64, parts, payload, counted)
                        assert transfer(18, 64, list(reversed(parts)),
                                        counted=counted) == payload
                        with disk.open('rb') as image:
                            image.seek(64 * 512)
                            assert image.read(size) == payload
                print('PASS: eMMC CMD18/CMD25, CMD23/STOP, partial ADMA blocks and 64 KiB descriptors')
        finally:
            process.terminate()
            process.communicate(timeout=10)
