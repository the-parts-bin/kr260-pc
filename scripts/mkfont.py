#!/usr/bin/env python3
"""Extracts a character generator ROM image from DOSBox-X's video BIOS font
tables (fetched by scripts/fetch.sh as fonts/int10_memory.cpp).

    mkfont.py INT10_MEMORY_CPP TABLE OUT     e.g. TABLE = int10_font_08

The output is the table's bytes: 256 characters x rows, row 0 first.
"""

import re
import sys


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    src, table, out = argv
    text = open(src, encoding="latin-1").read()
    m = re.search(r"\b%s\s*\[[^]]*\]\s*=\s*\{(.*?)\};" % re.escape(table), text, re.S)
    if not m:
        print(f"{table} not found in {src}", file=sys.stderr)
        return 1
    body = re.sub(r"/\*.*?\*/|//[^\n]*", "", m.group(1), flags=re.S)
    data = bytes(int(v, 0) for v in re.findall(r"0x[0-9a-fA-F]+|\b\d+\b", body))
    with open(out, "wb") as f:
        f.write(data)
    print(f"{out}: {len(data)} bytes", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
