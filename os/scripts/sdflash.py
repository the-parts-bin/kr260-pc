#!/usr/bin/env python3
"""Update the KR260's SD card over the network.

By default only the files on the BOOT partition are replaced (kernel, device
tree, initramfs root filesystem, extlinux.conf); /data is left alone. This
works while the board runs from the card, as the root filesystem lives in
RAM. Reboot afterwards to use the new files.

With --full --erase-data the whole card is rewritten from sdcard.img,
recreating both partitions (needed the first time, or to change the layout).

The board needs a shell on the serial console and network access to this
machine, which serves the files over HTTP.

    scripts/sdflash.py                    # update boot files
    scripts/sdflash.py --full --erase-data
"""

import argparse
import gzip
import hashlib
import http.server
import os
import re
import socket
import sys
import threading
import time

import serial

PROMPT = re.compile(rb"# $")
BOOT_FILES = ["Image", "system.dtb", "rootfs.cpio.gz", "extlinux.conf"]
# where each file lives on the BOOT partition
BOOT_PATHS = {"extlinux.conf": "extlinux/extlinux.conf"}


class Board:
    def __init__(self, tty):
        self.port = serial.Serial(tty, 115200, timeout=0.1)
        self.port.write(b"\r")
        out = self.read_until(rb"login: $|# $", 5)
        if out.endswith(b"login: "):
            self.port.write(b"root\r")
            self.read_until(PROMPT, 10)

    def read_until(self, pattern, timeout):
        buf = b""
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            buf += self.port.read(4096)
            if re.search(pattern, buf):
                return buf
        sys.exit(f"timed out waiting for {pattern!r}; got:\n{buf.decode(errors='replace')}")

    def run(self, cmd, timeout=30):
        """Runs cmd and returns its output (without echo and prompt)."""
        self.port.write(cmd.encode() + b"\r")
        out = self.read_until(PROMPT, timeout).decode(errors="replace").replace("\r", "")
        return "\n".join(out.split("\n")[1:-1])

    def check(self, cmd, timeout=30):
        """Runs cmd and exits with its output if it fails."""
        out = self.run(f"{cmd}; echo rc=$?", timeout)
        if not out.rstrip().endswith("rc=0"):
            sys.exit(f"'{cmd}' failed on the board:\n{out}")
        return out


def serve(host_ip, port, files):
    """Serves {name: bytes} over HTTP in a background thread."""
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            data = files.get(self.path.lstrip("/"))
            if data is None:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *a):
            pass

    server = http.server.HTTPServer((host_ip, port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def local_ip_towards(addr):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect((addr, 9))
        return s.getsockname()[0]


def update_boot(board, url, images):
    boot = board.run("blkid -t LABEL=BOOT -o device /dev/sd*").strip()
    if not boot.startswith("/dev/"):
        sys.exit("no BOOT partition on the card (old layout?): use --full --erase-data")
    board.check("mkdir -p /mnt/boot && mount -t vfat %s /mnt/boot" % boot)
    try:
        for name in BOOT_FILES:
            with open(os.path.join(images, name), "rb") as f:
                md5 = hashlib.md5(f.read()).hexdigest()
            dest = "/mnt/boot/" + BOOT_PATHS.get(name, name)
            print(f"  {BOOT_PATHS.get(name, name)}")
            # download to RAM first so a failed transfer leaves the old file
            board.check(f"wget -q -O /tmp/{name} {url}/{name}", 300)
            board.check(f"mkdir -p {os.path.dirname(dest)} && cp /tmp/{name} {dest}.new "
                        f"&& mv {dest}.new {dest} && rm /tmp/{name}", 120)
            board.check("sync", 60)
            got = board.run(f"md5sum {dest}").split()[0]
            if got != md5:
                sys.exit(f"checksum mismatch for {dest}: {got} != {md5}")
    finally:
        board.run("umount /mnt/boot")


def write_full(board, url, img_size, md5):
    model = board.run("cat /sys/block/sda/device/model").strip()
    if "Ultra HS-COMBO" not in model:
        sys.exit(f"/dev/sda is '{model}', not the KR260's SD card reader")
    board.run("[ -x /etc/init.d/S25data ] && /etc/init.d/S25data stop")
    if "sda" in board.run("grep sda /proc/mounts"):
        sys.exit("a partition of /dev/sda is still mounted; boot from RAM "
                 "(scripts/jtagboot.py) or unmount it first")
    board.check(f"wget -q -O - {url}/sdcard.img.gz | gunzip | dd of=/dev/sda bs=4M "
                "2>/dev/null && sync", 600)
    got = board.run(f"head -c {img_size} /dev/sda | md5sum", 120).split()[0]
    if got != md5:
        sys.exit(f"checksum mismatch: {got} != {md5}")
    board.run("partprobe /dev/sda")


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--images", default=os.path.join(here, "..", "output", "images"))
    ap.add_argument("--tty", default="/dev/serial/by-id/usb-Xilinx_KR_Carrier_Card_XFL1MFE10F23-if01-port0")
    ap.add_argument("--host-ip", help="address the board can reach this machine on")
    ap.add_argument("--port", type=int, default=8000)
    ap.add_argument("--full", action="store_true",
                    help="rewrite the whole card from sdcard.img")
    ap.add_argument("--erase-data", action="store_true",
                    help="confirm that --full may erase the /data partition")
    args = ap.parse_args()
    if args.full and not args.erase_data:
        sys.exit("--full recreates the /data partition: add --erase-data to confirm")

    images = os.path.abspath(args.images)
    if args.full:
        with open(os.path.join(images, "sdcard.img"), "rb") as f:
            data = f.read()
        files = {"sdcard.img.gz": gzip.compress(data, compresslevel=1)}
        img_size, md5 = len(data), hashlib.md5(data).hexdigest()
    else:
        files = {}
        for name in BOOT_FILES:
            with open(os.path.join(images, name), "rb") as f:
                files[name] = f.read()

    board = Board(args.tty)
    board_ip = board.run("ip -4 addr show | grep -o 'inet [0-9.]*' | grep -v 127.0.0.1 | head -1")
    board_ip = board_ip.split()[-1] if board_ip.strip() else None
    if not board_ip:
        sys.exit("the board has no IPv4 address")
    host_ip = args.host_ip or local_ip_towards(board_ip)
    url = f"http://{host_ip}:{args.port}"

    server = serve(host_ip, args.port, files)
    t0 = time.monotonic()
    try:
        if args.full:
            print(f"writing sdcard.img ({img_size / 1e6:.0f} MB) to {board_ip}:/dev/sda")
            write_full(board, url, img_size, md5)
        else:
            print(f"updating BOOT partition on {board_ip}")
            update_boot(board, url, images)
    finally:
        server.shutdown()
    print(f"done in {time.monotonic() - t0:.0f} s, checksums OK; reboot to use it")


if __name__ == "__main__":
    main()
