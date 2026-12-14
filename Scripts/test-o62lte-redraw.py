#!/usr/bin/env python3
"""Exercise the S4 eSIM 3.202.79 redraw compatibility path in isolated QEMU.

Usage: python3 Scripts/test-o62lte-redraw.py /path/to/vela_ap.bin [qemu-system-arm]
No device images are attached. Stop at the original LVGL destinations, before
executing a return or assertion with a synthetic stack.
"""
import hashlib
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time

QEMU = Path(__file__).resolve().parents[1] / "External/qemu-miwear"
sys.path.insert(0, str(QEMU / "emu"))
from nsh import Rsp

AP_SHA = "19c3b196413213acdb4d9fab7d902fcf5e3bae0f4dc17759d6368981c98c0703"
NORMAL, DUPLICATE, ASSERT = 0x2C3D9906, 0x2C3D99B2, 0x2C3D9A30


def verify(g):
    g.send("?")
    # The AP's uncached NOR alias must still match the original image.
    assert g.send("m283d9902,4") == "00f19580"
    assert g.send("m28c4e000,4") == "00000000"
    for addr in (NORMAL, DUPLICATE, ASSERT):
        assert g.send(f"Z0,{addr:x},2") == "OK"

    def word(address, value):
        data = struct.pack("<I", value).hex()
        assert g.send(f"M{address:x},4:{data}") == "OK"

    def run(expected, *, rendering=True, event=20, caller=0x2C3CD3E3,
            count=1, left=0, bottom=465, callback=0x47B05928):
        display, sp, plugin = 0x3C400000, 0x3C500000, 0x3D100000
        word(display + 0x25C, count)
        for i, value in enumerate((left, 0, 465, bottom)):
            word(display + 0x2FC + i * 4, value)
        word(sp + 0xAC, plugin + 5)
        word(sp + 0xF8, event)
        word(plugin, callback)
        g.setreg(13, sp)
        g.setreg(14, caller)
        g.setreg(4, display)
        g.setreg(3, 2 if rendering else 0)
        g.setreg(15, 0x2C3D9900)  # flags from the real rendering_in_progress test
        reply = g.send("c")
        pc = g.reg(15)
        assert pc == expected, (reply, hex(pc), hex(expected))

    run(NORMAL, rendering=False)
    run(DUPLICATE)
    run(ASSERT, event=21)
    run(ASSERT, caller=0x2C3CD329)
    run(ASSERT, count=2)
    run(ASSERT, left=1)
    run(ASSERT, bottom=464)
    run(ASSERT, callback=0x47B85928)


def main():
    ap = Path(sys.argv[1]).resolve()
    if hashlib.sha256(ap.read_bytes()).hexdigest() != AP_SHA:
        sys.exit("Expected the original o62lte 3.202.79 AP image")
    binary = sys.argv[2] if len(sys.argv) > 2 else QEMU / "build/qemu-system-arm"
    with tempfile.TemporaryDirectory(prefix="mirage-lvgl-") as tmp:
        endpoint = Path(tmp) / "gdb"
        proc = subprocess.Popen([
            binary, "-M", "miwear,profile=o62lte", "-kernel", ap,
            "-display", "none", "-serial", "null", "-monitor", "none", "-S",
            "-gdb", f"unix:{endpoint},server=on,wait=off",
        ], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        try:
            for _ in range(250):
                if proc.poll() is not None:
                    raise RuntimeError(proc.stderr.read().decode())
                if endpoint.exists():
                    break
                time.sleep(0.02)
            with socket.socket(socket.AF_UNIX) as channel:
                channel.settimeout(5)
                channel.connect(str(endpoint))
                g = Rsp.__new__(Rsp)  # Rsp's default constructor uses TCP
                g.s, g.buf = channel, b""
                verify(g)
            print("PASS: stock NOR, normal redraw, duplicate cover and six assertion cases")
        finally:
            proc.terminate()
            proc.communicate(timeout=10)


if __name__ == "__main__":
    main()
