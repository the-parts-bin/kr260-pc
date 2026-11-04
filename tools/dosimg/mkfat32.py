#!/usr/bin/env python3
"""Builds a bootable hard disk image with one FAT32 partition (type 0Ch, by
LBA), its boot sectors those of Windows 98's FORMAT.COM (not committed: taken
from the user's CD), files copied in as mkdosimg.py copies them.

    mkfat32.py OUT --size MB --heads N --mbr MBR.BIN --format FORMAT.COM FILE[=NAME] ...

The first file is placed first on the disk. IO.SYS and MSDOS.SYS in the root
get the hidden, system and read-only attributes.
"""

import argparse
import struct
import sys
import time

import mkdosimg

SECTOR = 512
SPT = 63
SPC = 8                                 # 4K clusters, as FORMAT's for 2-8 GB
RESERVED = 32
NFATS = 2
EOC = 0x0FFFFFFF


def boot_block(format_com):
    """The three sectors in FORMAT.COM: the boot sector (FAT32 in its BPB), the
    FSInfo sector, the boot code's second part"""
    d = format_com
    i = 0
    while True:
        i = d.find(b"MSWIN4.1", i)
        if i < 0:
            raise ValueError("no FAT32 boot sector in FORMAT.COM")
        o = i - 3
        if d[o + 0x52:o + 0x5A] == b"FAT32   ":
            b = bytearray(d[o:o + 3 * SECTOR])
            for k in range(3):
                if b[k * SECTOR + 510:k * SECTOR + 512] != b"\x55\xaa":
                    raise ValueError("FORMAT.COM's boot block is not three sectors")
            return b
        i += 1


def fat32_volume(total, heads, hidden, block, files):
    # The FAT's size by Microsoft's formula, as FORMAT has it: DOS rejects
    # another ("Invalid media type"), even one big enough
    per = (256 * SPC + NFATS) // 2
    fat_secs = (total - RESERVED + per - 1) // per
    clusters = (total - RESERVED - NFATS * fat_secs) // SPC
    if clusters < 65525:
        raise ValueError("too small for FAT32")
    data_start = RESERVED + NFATS * fat_secs
    cluster_bytes = SPC * SECTOR

    vol = bytearray(total * SECTOR)
    fat = [0] * (clusters + 2)
    fat[0], fat[1] = 0x0FFFFFF8, 0x0FFFFFFF
    next_free = [2]
    counts = [0, 0]

    def alloc(nbytes):
        n = (nbytes + cluster_bytes - 1) // cluster_bytes
        first = next_free[0]
        if first + n > clusters + 2:
            raise ValueError("disk full")
        for c in range(first, first + n):
            fat[c] = c + 1
        fat[first + n - 1] = EOC
        next_free[0] += n
        return first

    def cluster_offset(c):
        return (data_start + (c - 2) * SPC) * SECTOR

    def entry(name, attr, first, size, mtime):
        d, t = mkdosimg.dos_datetime(mtime)
        return struct.pack("<11sBBBHHHHHHHI", name, attr, 0, 0, t, d, d, first >> 16, t, d,
                           first & 0xFFFF, size)

    def place(nodes, self_cluster, parent_cluster):
        """Allocates the nodes of one directory; returns its entries"""
        entries = []
        if self_cluster is not None:
            entries.append(entry(b".          ", 0x10, self_cluster, 0, time.time()))
            entries.append(entry(b"..         ", 0x10, parent_cluster, 0, time.time()))
        names = set()
        ordered = [n for n in nodes if n[0] == "file"] + [n for n in nodes if n[0] == "dir"]
        for kind, name, content, mtime in ordered:
            if name in names:
                raise ValueError(f"{name.decode().strip()}: duplicate name")
            names.add(name)
            if kind == "file":
                first = alloc(len(content)) if content else 0
                if first:
                    off = cluster_offset(first)
                    vol[off:off + len(content)] = content
                attr = 0x20
                if self_cluster is None and name in (b"IO      SYS", b"MSDOS   SYS"):
                    attr = 0x07
                entries.append(entry(name, attr, first, len(content), mtime))
                counts[0] += 1
            else:
                first = alloc((len(content) + 2) * 32)
                sub = place(content, first, self_cluster or 0)
                off = cluster_offset(first)
                vol[off:off + len(sub)] = sub
                entries.append(entry(name, 0x10, first, 0, mtime))
                counts[1] += 1
        return b"".join(entries)

    # The root first, sized for its entries, so it is at cluster 2 and the
    # first file right after it
    root_cluster = alloc((len(files) + 1) * 32)
    root = place(files, None, None)
    off = cluster_offset(root_cluster)
    vol[off:off + len(root)] = root

    fat_bytes = struct.pack(f"<{len(fat)}I", *fat).ljust(fat_secs * SECTOR, b"\0")
    for k in range(NFATS):
        off = (RESERVED + k * fat_secs) * SECTOR
        vol[off:off + len(fat_bytes)] = fat_bytes

    # The boot sector's BPB
    bs = bytearray(block[0:SECTOR])
    struct.pack_into("<HBHBHHBHHHII", bs, 11, SECTOR, SPC, RESERVED, NFATS, 0, 0, 0xF8, 0,
                     SPT, heads, hidden, total)
    struct.pack_into("<IHHIHH", bs, 36, fat_secs, 0, 0, root_cluster, 1, 6)
    bs[52:64] = bytes(12)
    bs[64] = 0x80                       # the drive
    bs[65] = 0
    bs[66] = 0x29
    struct.pack_into("<I", bs, 67, int(time.time()) & 0xFFFFFFFF)
    bs[71:82] = b"NO NAME    "

    info = bytearray(block[SECTOR:2 * SECTOR])
    struct.pack_into("<I", info, 0, 0x41615252)
    struct.pack_into("<I", info, 484, 0x61417272)
    struct.pack_into("<II", info, 488, clusters + 2 - next_free[0], next_free[0])
    code = block[2 * SECTOR:3 * SECTOR]

    for base in (0, 6):
        vol[base * SECTOR:(base + 1) * SECTOR] = bs
        vol[(base + 1) * SECTOR:(base + 2) * SECTOR] = info
        vol[(base + 2) * SECTOR:(base + 3) * SECTOR] = code

    desc = (f"FAT32 {clusters} clusters of {cluster_bytes} bytes, {counts[0]} files, "
            f"{counts[1]} directories, {(next_free[0] - 2) * cluster_bytes // 1024} KiB used")
    return vol, desc


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("out")
    ap.add_argument("--size", type=int, required=True, help="disk size in MiB")
    ap.add_argument("--heads", type=int, required=True)
    ap.add_argument("--mbr", required=True)
    ap.add_argument("--format", required=True, help="Windows 98's FORMAT.COM")
    ap.add_argument("files", nargs="+")
    a = ap.parse_args(argv)
    mkdosimg.HEADS = a.heads

    total = a.size * 1024 * 1024 // SECTOR
    total -= total % (a.heads * SPT)    # whole cylinders
    part_start = SPT
    part_size = total - part_start

    files = [mkdosimg.node(spec) for spec in a.files]
    block = boot_block(open(a.format, "rb").read())
    vol, desc = fat32_volume(part_size, a.heads, part_start, block, files)

    mbr = open(a.mbr, "rb").read()
    if len(mbr) != SECTOR or mbr[510:512] != b"\x55\xaa":
        raise ValueError("MBR must be 512 bytes ending in 55AA")
    img = bytearray(total * SECTOR)
    img[0:SECTOR] = mbr
    img[446:462] = (bytes([0x80]) + mkdosimg.chs(part_start) + bytes([0x0C])
                    + mkdosimg.chs(total - 1) + struct.pack("<II", part_start, part_size))
    img[462:510] = bytes(48)
    img[part_start * SECTOR:] = vol
    with open(a.out, "wb") as f:
        f.write(img)
    print(f"{a.out}: {total} sectors, {desc}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
