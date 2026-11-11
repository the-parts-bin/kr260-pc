#!/usr/bin/env python3
"""Joins a 16-bit ROM's two EPROM images: the even one (the low byte of each
word, U27 on an IBM AT) and the odd one (the high byte, U47).

    mkinterleave.py EVEN ODD OUT
"""

import sys


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    even = open(argv[0], "rb").read()
    odd = open(argv[1], "rb").read()
    if len(even) != len(odd):
        print(f"mkinterleave: {argv[0]} and {argv[1]} differ in size", file=sys.stderr)
        return 1
    out = bytearray(2 * len(even))
    out[0::2] = even
    out[1::2] = odd
    open(argv[2], "wb").write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
