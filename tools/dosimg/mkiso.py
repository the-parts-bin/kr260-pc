#!/usr/bin/env python3
"""A minimal ISO 9660 image (level 1: 8.3 names, one root directory) from
files, for the 486's CD-ROM: mkiso.py OUT.iso [--label NAME] FILE...

Sector 16 the primary volume descriptor, 17 the terminator, 18-19 the
path tables (little and big endian), 20 the root directory, then the
files, each from a sector of its own."""
import argparse
import os
import struct
import sys
import time

SECTOR = 2048


def both16(v):
    return struct.pack('<H', v) + struct.pack('>H', v)


def both32(v):
    return struct.pack('<I', v) + struct.pack('>I', v)


def dir_record(name, lba, size, is_dir, when):
    """A directory record; name is bytes (b'\\0' this directory, b'\\1' parent)"""
    flags = 2 if is_dir else 0
    n = len(name)
    rec = struct.pack('<BB', 0, 0) + both32(lba) + both32(size) + when + \
        struct.pack('<BBB', flags, 0, 0) + both16(1) + struct.pack('<B', n) + name
    if len(rec) % 2:
        rec += b'\0'
    return bytes([len(rec)]) + rec[1:]


def iso_name(path):
    base = os.path.basename(path).upper()
    stem, _, ext = base.partition('.')
    if not stem or len(stem) > 8 or len(ext) > 3:
        sys.exit(f'{path}: not an 8.3 name')
    return (stem + ('.' + ext if ext else '') + ';1').encode('ascii')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('out')
    ap.add_argument('--label', default='KR260PC')
    ap.add_argument('files', nargs='*')
    args = ap.parse_args()

    t = time.gmtime()
    when = struct.pack('<7B', t.tm_year - 1900, t.tm_mon, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec, 0)
    files = sorted(args.files, key=lambda p: iso_name(p))
    datas = [open(p, 'rb').read() for p in files]

    root_lba = 20
    lba = root_lba + 1
    entries = []
    for p, d in zip(files, datas):
        entries.append((iso_name(p), lba, len(d)))
        lba += max(1, (len(d) + SECTOR - 1) // SECTOR)
    total = lba

    root = dir_record(b'\0', root_lba, SECTOR, True, when) + dir_record(b'\1', root_lba, SECTOR, True, when)
    for name, l, size in entries:
        rec = dir_record(name, l, size, False, when)
        if len(root) + len(rec) > SECTOR:
            sys.exit('too many files for one directory sector')
        root += rec
    root = root.ljust(SECTOR, b'\0')

    stamp = time.strftime('%Y%m%d%H%M%S00', t).encode('ascii') + b'\0'
    pvd = bytearray(SECTOR)
    pvd[0:8] = b'\x01CD001\x01\x00'
    pvd[8:40] = b' ' * 32
    pvd[40:72] = args.label.upper().encode('ascii')[:32].ljust(32)
    pvd[80:88] = both32(total)
    pvd[120:124] = both16(1)
    pvd[124:128] = both16(1)
    pvd[128:132] = both16(SECTOR)
    pvd[132:140] = both32(10)                       # path table size
    pvd[140:144] = struct.pack('<I', 18)
    pvd[148:152] = struct.pack('>I', 19)
    pvd[156:190] = dir_record(b'\0', root_lba, SECTOR, True, when)
    for off, n in ((190, 128), (318, 128), (446, 128), (574, 128), (702, 37), (739, 37), (776, 37)):
        pvd[off:off + n] = b' ' * n
    for off in (813, 830, 847, 864):
        pvd[off:off + 17] = stamp if off != 847 else b'0' * 16 + b'\0'
    pvd[881] = 1

    term = bytearray(SECTOR)
    term[0:7] = b'\xffCD001\x01'
    pt_le = (struct.pack('<BBIH', 1, 0, root_lba, 1) + b'\0\0').ljust(SECTOR, b'\0')
    pt_be = (struct.pack('>BBIH', 1, 0, root_lba, 1) + b'\0\0').ljust(SECTOR, b'\0')

    with open(args.out, 'wb') as f:
        f.write(bytes(16 * SECTOR))
        f.write(pvd)
        f.write(term)
        f.write(pt_le)
        f.write(pt_be)
        f.write(root)
        for (name, l, size), d in zip(entries, datas):
            f.write(d.ljust(max(1, (size + SECTOR - 1) // SECTOR) * SECTOR, b'\0'))
    print(f'{args.out}: {total} sectors, {len(files)} files')


if __name__ == '__main__':
    main()
