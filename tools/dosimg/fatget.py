#!/usr/bin/env python3
"""Copies a file out of a FAT12/16 disk image (the first partition of a
hard disk image, or a floppy image), read only:

    fatget.py IMG 'DIR\\FILE' OUT
    fatget.py IMG 'DIR' --list
"""
import struct
import sys


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    img, path, out = sys.argv[1:]
    f = open(img, 'rb')

    def rd(off, n):
        f.seek(off)
        return f.read(n)

    mbr = rd(0, 512)
    base = 0
    if mbr[0x1fe:0x200] == b'\x55\xaa' and mbr[0x1be + 4] in (1, 4, 6, 0xe):
        base = struct.unpack_from('<I', mbr, 0x1be + 8)[0] * 512
    bs = rd(base, 512)
    bps, spc, res, nfat, nroot, tot16, _, spf = struct.unpack_from('<HBHBHHBH', bs, 11)
    fat_off = base + res * bps
    root_off = fat_off + nfat * spf * bps
    data_off = root_off + nroot * 32
    clus = bps * spc
    fat = rd(fat_off, spf * bps)
    total = tot16 or struct.unpack_from('<I', bs, 32)[0]
    fat12 = (total - (data_off - base) // bps) // spc < 4085

    def nxt(c):
        if fat12:
            v = struct.unpack_from('<H', fat, c * 3 // 2)[0]
            return v >> 4 if c & 1 else v & 0xfff
        return struct.unpack_from('<H', fat, c * 2)[0]

    def chain(c):
        while 2 <= c < (0xff8 if fat12 else 0xfff8):
            yield c
            c = nxt(c)

    def entries(data):
        for i in range(0, len(data), 32):
            e = data[i:i + 32]
            if e[0] == 0:
                break
            if e[0] == 0xe5 or e[11] == 0x0f or e[11] & 8:
                continue
            name = e[0:8].decode('latin1').rstrip()
            ext = e[8:11].decode('latin1').rstrip()
            yield (name + ('.' + ext if ext else '')).upper(), e[11], \
                struct.unpack_from('<H', e, 26)[0], struct.unpack_from('<I', e, 28)[0]

    data = rd(root_off, nroot * 32)
    parts = [p for p in path.upper().split('\\') if p]
    for p in parts:
        hit = [e for e in entries(data) if e[0] == p]
        if not hit:
            sys.exit('not found: ' + path)
        _, attr, c, size = hit[0]
        data = b''.join(rd(data_off + (x - 2) * clus, clus) for x in chain(c))
        if not attr & 0x10:
            data = data[:size]
    if out == '--list':
        for name, attr, _, size in entries(data):
            print(f'{name:12} {"<DIR>" if attr & 0x10 else size}')
    else:
        open(out, 'wb').write(data)
        print(out, len(data))


if __name__ == '__main__':
    main()
