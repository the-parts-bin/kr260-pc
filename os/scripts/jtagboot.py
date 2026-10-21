#!/usr/bin/env python3
"""Boot the Buildroot kernel + initramfs on the KR260 over JTAG.

Power-on resets the board, stops U-Boot (from QSPI) at its prompt over the
serial console, downloads Image.gz, system.dtb and rootfs.cpio.gz into DDR
through JTAG (AXI access port at 30 MHz, ~1.2 MB/s), checks them with
U-Boot's crc32 and starts them with booti. The SD card is not touched.

    scripts/jtagboot.py [--images output/images] [--tty /dev/serial/by-id/...KR_Carrier_Card...-if01-port0]
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
import time
import zlib

import serial

XSDB = os.path.expanduser("~/amd/2026.1/Vivado/bin/xsdb")

# DDR load addresses (clear of U-Boot at the top of DDR and of the R5
# carveouts at 0x3ed00000). U-Boot 2026.01 inflates the kernel to address 0
# (~28 MB), so the DTB goes above that.
DTB_ADDR = 0x03000000
KERNEL_ADDR = 0x00200000
INITRD_ADDR = 0x04000000
# booti moves the compressed kernel here and inflates it to KERNEL_ADDR
KERNEL_COMP_ADDR = 0x10000000

BOOTARGS = "console=ttyPS1,115200 earlycon clk_ignore_unused"
UBOOT_PROMPT = re.compile(rb"ZynqMP> $")


def xsdb(script):
    with tempfile.NamedTemporaryFile("w", suffix=".tcl", delete=False) as f:
        f.write(script)
        path = f.name
    try:
        res = subprocess.run([XSDB, path], capture_output=True, text=True)
    finally:
        os.unlink(path)
    if res.returncode != 0:
        sys.exit(f"xsdb failed:\n{res.stdout}{res.stderr}")


class Console:
    def __init__(self, tty):
        self.port = serial.Serial(tty, 115200, timeout=0.1)
        self.buf = b""
        self.last = b""

    def expect(self, pattern, timeout, poke=None, echo=True):
        """Reads until pattern matches the received data; optionally keeps
        sending `poke` while waiting."""
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if poke is not None:
                self.port.write(poke)
            data = self.port.read(4096)
            if data:
                if echo:
                    sys.stdout.write(data.decode(errors="replace"))
                    sys.stdout.flush()
                self.buf = (self.buf + data)[-8192:]
                m = re.search(pattern, self.buf)
                if m:
                    self.last = self.buf[:m.end()]
                    self.buf = self.buf[m.end():]
                    return m
        sys.exit(f"\ntimed out waiting for {pattern!r}")

    def command(self, cmd, timeout=10):
        self.port.write(cmd.encode() + b"\r")
        return self.expect(UBOOT_PROMPT, timeout)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--images", default=os.path.join(here, "..", "output", "images"))
    ap.add_argument("--tty", default="/dev/serial/by-id/usb-Xilinx_KR_Carrier_Card_XFL1MFE10F23-if01-port0")
    ap.add_argument("--wait", default=r"login: ",
                    help="regex marking a finished boot (default: login prompt)")
    args = ap.parse_args()

    images = os.path.abspath(args.images)
    files = {name: os.path.join(images, name)
             for name in ("Image.gz", "system.dtb", "rootfs.cpio.gz")}
    for path in files.values():
        if not os.path.exists(path):
            sys.exit(f"missing {path}")

    con = Console(args.tty)

    print("== resetting board")
    xsdb('connect\n'
         'targets -set -nocase -filter {name =~ "PS TAP"}\n'
         'rst -por\n'
         'disconnect\n')

    print("== stopping U-Boot")
    con.expect(rb"Hit any key to stop autoboot", 60)
    con.expect(UBOOT_PROMPT, 10, poke=b" ")

    print("\n== loading images over JTAG")
    loads = [(files["system.dtb"], DTB_ADDR),
             (files["Image.gz"], KERNEL_ADDR),
             (files["rootfs.cpio.gz"], INITRD_ADDR)]
    t0 = time.monotonic()
    # Writes go through the debug AXI port: no core is halted and U-Boot
    # never touches these addresses before booti cleans its caches.
    xsdb('connect\n'
         'jtag targets 1\n'
         'jtag frequency 30000000\n'
         'targets -set -nocase -filter {name =~ "PSU"}\n'
         + "".join(f'dow -data {{{path}}} 0x{addr:x}\n' for path, addr in loads)
         + 'disconnect\n')
    size = sum(os.path.getsize(p) for p, _ in loads)
    elapsed = time.monotonic() - t0
    print(f"   {size / 1e6:.1f} MB in {elapsed:.1f} s")

    con.command("")
    for path, addr in loads:
        with open(path, "rb") as f:
            want = zlib.crc32(f.read())
        con.command(f"crc32 0x{addr:x} 0x{os.path.getsize(path):x}")
        got = re.search(rb"==> ([0-9a-f]{8})", con.last)
        if not got or int(got.group(1), 16) != want:
            sys.exit(f"\ncrc mismatch for {os.path.basename(path)}: expected {want:08x}")

    initrd_size = os.path.getsize(files["rootfs.cpio.gz"])
    con.command(f"setenv bootargs '{BOOTARGS}'")
    con.command(f"setenv kernel_comp_addr_r 0x{KERNEL_COMP_ADDR:x}")
    con.command(f"setenv kernel_comp_size 0x{os.path.getsize(files['Image.gz']):x}")
    con.port.write(f"booti 0x{KERNEL_ADDR:x} 0x{INITRD_ADDR:x}:0x{initrd_size:x} "
                   f"0x{DTB_ADDR:x}\r".encode())
    con.expect(args.wait.encode(), 120)
    print()


if __name__ == "__main__":
    main()
