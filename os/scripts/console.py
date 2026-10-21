#!/usr/bin/env python3
"""Runs shell commands on the KR260 serial console and prints the output.

    scripts/console.py 'uname -a' 'ls /dev/rpmsg*'

Logs in as root if the console is at a login prompt.
"""

import re
import sys
import time

import serial

PROMPT = re.compile(rb"# $")


def read_until(port, pattern, timeout):
    buf = b""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        buf += port.read(4096)
        m = re.search(pattern, buf)
        if m:
            return buf, m
    return buf, None


def main():
    port = serial.Serial("/dev/serial/by-id/usb-Xilinx_KR_Carrier_Card_XFL1MFE10F23-if01-port0", 115200, timeout=0.1)
    port.write(b"\r")
    buf, m = read_until(port, rb"login: $|# $", 5)
    if m and m.group(0).startswith(b"login"):
        port.write(b"root\r")
        read_until(port, PROMPT, 10)
    elif not m:
        sys.exit("no shell prompt on the console")
    for cmd in sys.argv[1:]:
        port.write(cmd.encode() + b"\r")
        out, m = read_until(port, PROMPT, 30)
        text = out.decode(errors="replace").replace("\r", "")
        # drop the echoed command line and trailing prompt
        lines = text.split("\n")[1:-1]
        print(f"$ {cmd}")
        print("\n".join(lines))
        if not m:
            print("(timed out)")


if __name__ == "__main__":
    main()
