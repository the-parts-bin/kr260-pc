#!/usr/bin/env python3
"""Builds a bootable DOS hard disk image: an MBR with one active FAT16
partition, formatted from scratch, with files copied into its root
directory and a boot sector installed (its BPB is the one computed here).

    mkdosimg.py OUT --size MB --mbr MBR.BIN --boot BOOT.BIN FILE[=NAME] ...

Geometry: 16 heads, 63 sectors per track (as rtl/storage/ata_disk.sv
reports), the partition starting at sector 63. The first file is placed
first on the disk (put the kernel first). Files go into the root directory
under their 8.3 names (NAME overrides).
"""

import argparse
import struct
import sys
import time

SECTOR = 512
HEADS, SPT = 16, 63


def chs(lba):
    c = lba // (HEADS * SPT)
    h = (lba // SPT) % HEADS
    s = lba % SPT + 1
    if c > 1023:
        c, h, s = 1023, HEADS - 1, SPT
    return bytes([h, ((c >> 2) & 0xC0) | s, c & 0xFF])


def dos_name(name):
    name = name.upper()
    base, _, ext = name.rpartition(".") if "." in name else (name, "", "")
    if len(base) > 8 or len(ext) > 3 or not base:
        raise ValueError(f"{name}: not an 8.3 name")
    return base.ljust(8).encode() + ext.ljust(3).encode()


def dos_datetime(t):
    lt = time.localtime(t)
    d = ((lt.tm_year - 1980) << 9) | (lt.tm_mon << 5) | lt.tm_mday
    tm = (lt.tm_hour << 11) | (lt.tm_min << 5) | (lt.tm_sec // 2)
    return d, tm


def build(out, size_mb, mbr, boot, files):
    total = size_mb * 1024 * 1024 // SECTOR
    total -= total % (HEADS * SPT)                  # whole cylinders
    part_start = SPT
    part_size = total - part_start

    # FAT16 parameters: smallest cluster size with at most 65524 clusters
    reserved, nfats, root_entries = 1, 2, 512
    root_secs = root_entries * 32 // SECTOR
    for spc in (4, 8, 16, 32, 64):
        clusters = part_size // spc
        fat_secs = (clusters + 2) * 2 // SECTOR + 1
        data_secs = part_size - reserved - nfats * fat_secs - root_secs
        clusters = data_secs // spc
        if 4085 <= clusters <= 65524:
            break
    else:
        raise ValueError("size out of FAT16 range")
    cluster_bytes = spc * SECTOR
    data_start = reserved + nfats * fat_secs + root_secs  # in the partition

    img = bytearray(total * SECTOR)

    # MBR and partition table
    if len(mbr) != SECTOR or mbr[510:512] != b"\x55\xaa":
        raise ValueError("MBR must be 512 bytes ending in 55AA")
    img[0:SECTOR] = mbr
    ptype = 0x04 if part_size < 65536 else 0x06
    entry = (bytes([0x80]) + chs(part_start) + bytes([ptype]) + chs(total - 1)
             + struct.pack("<II", part_start, part_size))
    img[446:462] = entry
    img[462:510] = bytes(48)

    # Boot sector: the loader's code with this BPB
    if len(boot) != SECTOR:
        raise ValueError("boot sector must be 512 bytes")
    bs = bytearray(boot)
    bpb = struct.pack("<3s8sHBHBHHBHHHII", bs[0:3], b"FRDOS5.1", SECTOR, spc, reserved,
                      nfats, root_entries, part_size if part_size < 65536 else 0,
                      0xF8, fat_secs, SPT, HEADS, part_start,
                      part_size if part_size >= 65536 else 0)
    ext = struct.pack("<BBBI11s8s", 0x80, 0, 0x29, int(time.time()) & 0xFFFFFFFF,
                      b"NO NAME    ", b"FAT16   ")
    bs[0:len(bpb)] = bpb
    bs[len(bpb):len(bpb) + len(ext)] = ext
    bs[510:512] = b"\x55\xaa"
    p0 = part_start * SECTOR
    img[p0:p0 + SECTOR] = bs

    # Files, contiguous from cluster 2
    fat = [0xFFF8, 0xFFFF] + [0] * clusters
    root = bytearray(root_secs * SECTOR)
    cluster = 2
    for i, (data, name, mtime) in enumerate(files):
        n = max(1, (len(data) + cluster_bytes - 1) // cluster_bytes)
        if cluster + n > clusters + 2:
            raise ValueError("disk full")
        first = cluster if data else 0
        if data:
            for c in range(cluster, cluster + n):
                fat[c] = c + 1
            fat[cluster + n - 1] = 0xFFFF
            off = p0 + (data_start + (cluster - 2) * spc) * SECTOR
            img[off:off + len(data)] = data
            cluster += n
        d, t = dos_datetime(mtime)
        attr = 0x07 if name in (b"KERNEL  SYS",) else 0x20  # system files hidden
        root[i * 32:(i + 1) * 32] = struct.pack("<11sBBBHHHHHHHI", name, attr, 0, 0, t, d, d,
                                                0, t, d, first, len(data))

    fat_bytes = struct.pack(f"<{len(fat)}H", *fat).ljust(fat_secs * SECTOR, b"\0")
    for k in range(nfats):
        off = p0 + (reserved + k * fat_secs) * SECTOR
        img[off:off + len(fat_bytes)] = fat_bytes
    off = p0 + (reserved + nfats * fat_secs) * SECTOR
    img[off:off + len(root)] = root

    with open(out, "wb") as f:
        f.write(img)
    print(f"{out}: {total} sectors, FAT16 {clusters} clusters of {cluster_bytes} bytes, "
          f"{len(files)} files", file=sys.stderr)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("out")
    ap.add_argument("--size", type=int, default=32, help="MiB")
    ap.add_argument("--mbr", required=True)
    ap.add_argument("--boot", required=True)
    ap.add_argument("files", nargs="*")
    a = ap.parse_args(argv)
    files = []
    import os
    for spec in a.files:
        path, _, name = spec.partition("=")
        with open(path, "rb") as f:
            data = f.read()
        files.append((data, dos_name(name or os.path.basename(path)), os.path.getmtime(path)))
    build(a.out, a.size, open(a.mbr, "rb").read(), open(a.boot, "rb").read(), files)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
