#!/usr/bin/env python3
"""Builds bootable DOS disk images, formatted from scratch, with files
copied into the root directory and a boot sector installed (its BPB is the
one computed here).

    mkdosimg.py OUT --size MB --mbr MBR.BIN --boot BOOT.BIN FILE[=NAME] ...
        hard disk: an MBR with one active FAT16 partition; geometry 16 heads,
        63 sectors per track (as rtl/storage/ata_disk.sv reports), the
        partition starting at sector 63
    mkdosimg.py OUT --floppy KB --boot BOOT.BIN FILE[=NAME] ...
        floppy (FAT12, no partition table): KB = 360, 720, 1200 or 1440

The first file is placed first on the disk (put the kernel first). Files go
into the root directory under their 8.3 names (NAME overrides).
"""

import argparse
import os
import struct
import sys
import time

SECTOR = 512
HEADS, SPT = 16, 63

# Standard floppy formats: sectors per track, heads, cylinders, media byte,
# sectors per cluster, root entries
FLOPPIES = {
    360: (9, 2, 40, 0xFD, 2, 112),
    720: (9, 2, 80, 0xF9, 2, 112),
    1200: (15, 2, 80, 0xF9, 1, 224),
    1440: (18, 2, 80, 0xF0, 1, 224),
}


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


def fat_volume(total, spc, root_entries, media, spt, heads, hidden, drive, fat12,
               boot, files):
    """Returns the bytes of a formatted FAT12/FAT16 volume of `total` sectors."""
    reserved, nfats = 1, 2
    root_secs = root_entries * 32 // SECTOR
    # FAT size: iterate, since it takes space from the data area
    fat_secs = 1
    while True:
        clusters = (total - reserved - nfats * fat_secs - root_secs) // spc
        need = ((clusters + 2) * 3 + 1) // 2 if fat12 else (clusters + 2) * 2
        need = (need + SECTOR - 1) // SECTOR
        if need <= fat_secs:
            break
        fat_secs = need
    if fat12 and clusters >= 4085 or not fat12 and not 4085 <= clusters <= 65524:
        raise ValueError("cluster count out of range for the FAT type")
    data_start = reserved + nfats * fat_secs + root_secs
    cluster_bytes = spc * SECTOR

    vol = bytearray(total * SECTOR)

    if len(boot) != SECTOR:
        raise ValueError("boot sector must be 512 bytes")
    bs = bytearray(boot)
    bpb = struct.pack("<3s8sHBHBHHBHHHII", bs[0:3], b"FRDOS5.1", SECTOR, spc, reserved,
                      nfats, root_entries, total if total < 65536 else 0, media, fat_secs,
                      spt, heads, hidden, total if total >= 65536 else 0)
    ext = struct.pack("<BBBI11s8s", drive, 0, 0x29, int(time.time()) & 0xFFFFFFFF,
                      b"NO NAME    ", b"FAT12   " if fat12 else b"FAT16   ")
    bs[0:len(bpb)] = bpb
    bs[len(bpb):len(bpb) + len(ext)] = ext
    bs[510:512] = b"\x55\xaa"
    vol[0:SECTOR] = bs

    # Files, contiguous from cluster 2
    fat = [0xF00 | media if fat12 else 0xFF00 | media, 0xFFF if fat12 else 0xFFFF]
    fat += [0] * clusters
    eoc = 0xFFF if fat12 else 0xFFFF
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
            fat[cluster + n - 1] = eoc
            off = (data_start + (cluster - 2) * spc) * SECTOR
            vol[off:off + len(data)] = data
            cluster += n
        d, t = dos_datetime(mtime)
        attr = 0x07 if name == b"KERNEL  SYS" else 0x20   # kernel hidden/system
        root[i * 32:(i + 1) * 32] = struct.pack("<11sBBBHHHHHHHI", name, attr, 0, 0, t, d, d,
                                                0, t, d, first, len(data))

    if fat12:
        fat_bytes = bytearray()
        for k in range(0, len(fat), 2):
            a = fat[k]
            b = fat[k + 1] if k + 1 < len(fat) else 0
            fat_bytes += bytes([a & 0xFF, (a >> 8) | ((b & 0xF) << 4), b >> 4])
    else:
        fat_bytes = bytearray(struct.pack(f"<{len(fat)}H", *fat))
    fat_bytes = fat_bytes.ljust(fat_secs * SECTOR, b"\0")
    for k in range(nfats):
        off = (reserved + k * fat_secs) * SECTOR
        vol[off:off + len(fat_bytes)] = fat_bytes
    off = (reserved + nfats * fat_secs) * SECTOR
    vol[off:off + len(root)] = root

    desc = (f"FAT{12 if fat12 else 16} {clusters} clusters of {cluster_bytes} bytes, "
            f"{len(files)} files")
    return vol, desc


def build_hd(out, size_mb, mbr, boot, files):
    total = size_mb * 1024 * 1024 // SECTOR
    total -= total % (HEADS * SPT)                  # whole cylinders
    part_start = SPT
    part_size = total - part_start

    # Smallest cluster size that gives a FAT16
    for spc in (4, 8, 16, 32, 64):
        try:
            vol, desc = fat_volume(part_size, spc, 512, 0xF8, SPT, HEADS, part_start, 0x80,
                                   False, boot, files)
            break
        except ValueError as e:
            if "disk full" in str(e):
                raise
    else:
        raise ValueError("size out of FAT16 range")

    img = bytearray(total * SECTOR)
    if len(mbr) != SECTOR or mbr[510:512] != b"\x55\xaa":
        raise ValueError("MBR must be 512 bytes ending in 55AA")
    img[0:SECTOR] = mbr
    ptype = 0x04 if part_size < 65536 else 0x06
    entry = (bytes([0x80]) + chs(part_start) + bytes([ptype]) + chs(total - 1)
             + struct.pack("<II", part_start, part_size))
    img[446:462] = entry
    img[462:510] = bytes(48)
    img[part_start * SECTOR:] = vol

    with open(out, "wb") as f:
        f.write(img)
    print(f"{out}: {total} sectors, {desc}", file=sys.stderr)


def build_floppy(out, kb, boot, files):
    spt, heads, cyls, media, spc, root = FLOPPIES[kb]
    vol, desc = fat_volume(spt * heads * cyls, spc, root, media, spt, heads, 0, 0x00, True,
                           boot, files)
    with open(out, "wb") as f:
        f.write(vol)
    print(f"{out}: {kb} KB floppy, {desc}", file=sys.stderr)


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("out")
    ap.add_argument("--size", type=int, default=32, help="hard disk size in MiB")
    ap.add_argument("--floppy", type=int, choices=sorted(FLOPPIES), help="floppy size in KB")
    ap.add_argument("--mbr", help="master boot record (hard disk)")
    ap.add_argument("--boot", required=True)
    ap.add_argument("files", nargs="*")
    a = ap.parse_args(argv)
    files = []
    for spec in a.files:
        path, _, name = spec.partition("=")
        with open(path, "rb") as f:
            data = f.read()
        files.append((data, dos_name(name or os.path.basename(path)), os.path.getmtime(path)))
    boot = open(a.boot, "rb").read()
    if a.floppy:
        build_floppy(a.out, a.floppy, boot, files)
    else:
        if not a.mbr:
            ap.error("--mbr is needed for a hard disk image")
        build_hd(a.out, a.size, open(a.mbr, "rb").read(), boot, files)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
