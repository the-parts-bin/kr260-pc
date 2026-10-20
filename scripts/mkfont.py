#!/usr/bin/env python3
"""Extracts a character generator ROM image from DOSBox-X's video BIOS font
tables (fetched by scripts/fetch.sh as fonts/int10_memory.cpp).

    mkfont.py INT10_MEMORY_CPP TABLE OUT [PAD]   e.g. TABLE = int10_font_08

The output is the table's bytes: 256 characters x rows, row 0 first. With
PAD, each character is padded with zero rows to PAD bytes (the MDA's 8x14
font is stored with 16 bytes per character).
"""

import re
import sys


def main(argv):
    if len(argv) not in (3, 4):
        print(__doc__, file=sys.stderr)
        return 2
    src, table, out = argv[:3]
    pad = int(argv[3]) if len(argv) == 4 else 0
    text = open(src, encoding="latin-1").read()
    m = re.search(r"\b%s\s*\[[^]]*\]\s*=\s*\{(.*?)\};" % re.escape(table), text, re.S)
    if not m:
        print(f"{table} not found in {src}", file=sys.stderr)
        return 1
    body = re.sub(r"/\*.*?\*/|//[^\n]*", "", m.group(1), flags=re.S)
    data = bytes(int(v, 0) for v in re.findall(r"0x[0-9a-fA-F]+|\b\d+\b", body))
    if pad:
        rows = len(data) // 256
        data = b"".join(data[i * rows:(i + 1) * rows].ljust(pad, b"\0") for i in range(256))
    with open(out, "wb") as f:
        f.write(data)
    print(f"{out}: {len(data)} bytes", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
