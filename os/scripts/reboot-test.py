#!/usr/bin/env python3
"""Reboot stress test: reboots the KR260 from Linux N times and counts how
often it comes back to the login prompt. A hung board is recovered with a
JTAG power-on reset.

    scripts/reboot-test.py [-n 5] [--before 'shell command run before each reboot']
"""

import argparse
import os
import re
import subprocess
import time

import serial

XSDB = os.path.expanduser("~/amd/2026.1/Vivado/bin/xsdb")
REBOOT_TCL = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                          "..", "..", "core", "scripts", "reboot.tcl")


def wait(port, pattern, timeout):
    buf = b""
    t0 = time.monotonic()
    while time.monotonic() - t0 < timeout:
        buf += port.read(4096)
        if re.search(pattern, buf):
            break
    return buf.decode(errors="replace").replace("\r", "")


def booted(out):
    return out.rstrip().endswith("login:")


def shell(port):
    """Gets a root shell prompt, power-on resetting the board if needed."""
    port.write(b"\r")
    out = wait(port, rb"login: $|# $", 3)
    if not re.search(r"login: $|# $", out):
        subprocess.run([XSDB, REBOOT_TCL], capture_output=True)
        out = wait(port, rb"login: $", 120)
    if out.endswith("login: "):
        port.write(b"root\r")
        wait(port, rb"# $", 10)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-n", type=int, default=5)
    ap.add_argument("--before", help="command to run on the board before each reboot")
    ap.add_argument("--logdir")
    args = ap.parse_args()

    port = serial.Serial("/dev/serial/by-id/usb-Xilinx_KR_Carrier_Card_XFL1MFE10F23-if01-port0", 115200, timeout=0.1)
    ok = 0
    for i in range(args.n):
        shell(port)
        if args.before:
            port.write(args.before.encode() + b"\r")
            wait(port, rb"# $", 30)
        port.write(b"reboot\r")
        out = wait(port, rb"login: $|Please RESET the board|Kernel panic", 150)
        if args.logdir:
            with open(os.path.join(args.logdir, f"reboot{i}.log"), "w") as f:
                f.write(out)
        good = booted(out)
        ok += good
        why = "" if good else " (" + ("U-Boot crash" if "RESET the board" in out else "no login") + ")"
        print(f"reboot {i + 1}: {'ok' if good else 'FAIL'}{why}", flush=True)
    shell(port)
    print(f"{ok}/{args.n} reboots ok")


if __name__ == "__main__":
    main()
