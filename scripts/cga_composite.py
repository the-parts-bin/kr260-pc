#!/usr/bin/env python3
"""IBM CGA composite output: reference model and table generator.

The model is reenigne's (from his DOSBox patch, as in 86Box's
vid_cga_comp.c, GPL-2.0-or-later), for the old (1981) CGA with the default
picture settings, restated as a stream of samples at the 14.31818 MHz dot
clock, as rtl/video/cga/cga_composite.sv computes it:

  - The card's composite level for a dot depends on its RGBI colour, the
    previous dot's colour (the chroma multiplexer's delay) and the colour
    carrier phase (dot clock / 4): s[n] = T[prev, cur, phase].
  - A TV-like decoder separates chroma from luma with short FIR filters
    around each sample and turns Y, I, Q into RGB.

    cga_composite.py svh OUT.svh     tables for the RTL
    cga_composite.py check           the 640x200 artifact colours
"""

import math
import sys

TAU = 6.28318531

CHROMA_MULTIPLEXER = [
    2, 2, 2, 2, 114, 174, 4, 3, 2, 1, 133, 135, 2, 113, 150, 4,
    133, 2, 1, 99, 151, 152, 2, 1, 3, 2, 96, 136, 151, 152, 151, 152,
    2, 56, 62, 4, 111, 250, 118, 4, 0, 51, 207, 137, 1, 171, 209, 5,
    140, 50, 54, 100, 133, 202, 57, 4, 2, 50, 153, 149, 128, 198, 198, 135,
    32, 1, 36, 81, 147, 158, 1, 42, 33, 1, 210, 254, 34, 109, 169, 77,
    177, 2, 0, 165, 189, 154, 3, 44, 33, 0, 91, 197, 178, 142, 144, 192,
    4, 2, 61, 67, 117, 151, 112, 83, 4, 0, 249, 255, 3, 107, 249, 117,
    147, 1, 50, 162, 143, 141, 52, 54, 3, 0, 145, 206, 124, 123, 192, 193,
    72, 78, 2, 0, 159, 208, 4, 0, 53, 58, 164, 159, 37, 159, 171, 1,
    248, 117, 4, 98, 212, 218, 5, 2, 54, 59, 93, 121, 176, 181, 134, 130,
    1, 61, 31, 0, 160, 255, 34, 1, 1, 58, 197, 166, 0, 177, 194, 2,
    162, 111, 34, 96, 205, 253, 32, 1, 1, 57, 123, 125, 119, 188, 150, 112,
    78, 4, 0, 75, 166, 180, 20, 38, 78, 1, 143, 246, 42, 113, 156, 37,
    252, 4, 1, 188, 175, 129, 1, 37, 118, 4, 88, 249, 202, 150, 145, 200,
    61, 59, 60, 60, 228, 252, 117, 77, 60, 58, 248, 251, 81, 212, 254, 107,
    198, 59, 58, 169, 250, 251, 81, 80, 100, 58, 154, 250, 251, 252, 252, 252,
]
INTENSITY = [77.175381, 88.654656, 166.564623, 174.228438]


def table(bw):
    """Composite level T[(prev << 6) | (cur << 2) | phase], -1..258"""
    min_v = CHROMA_MULTIPLEXER[0] + INTENSITY[0]
    max_v = CHROMA_MULTIPLEXER[255] + INTENSITY[3]
    contrast = 256 / (max_v - min_v)
    brightness = -min_v * contrast
    t = []
    for x in range(1024):
        phase, right, left = x & 3, (x >> 2) & 15, (x >> 6) & 15
        rc, lc = right, left
        if bw:
            rc = (right & 8) | (7 if right & 7 else 0)
            lc = (left & 8) | (7 if left & 7 else 0)
        c = CHROMA_MULTIPLEXER[((lc & 7) << 5) | ((rc & 7) << 2) | phase]
        i = INTENSITY[(left >> 3) | ((right >> 2) & 2)]
        t.append(int((c + i) * contrast + brightness))
    return t


def coefficients(text80):
    """(ri, rq, gi, gq, bi, bq) of the decoder; the hue differs in 80-column
    text mode"""
    t = table(False)
    mode_hue = 14 if text80 else 4
    i = t[6 * 68] - t[6 * 68 + 2]
    q = t[6 * 68 + 1] - t[6 * 68 + 3]
    a = TAU * (33 + 90 + mode_hue) / 360.0
    c, s = math.cos(a), math.sin(a)
    r = 256 * 2.9 / math.sqrt(i * i + q * q)
    iq_i = -(i * c + q * s) * r
    iq_q = (q * c - i * s) * r
    m = [(0.9563, 0.6210), (-0.2721, -0.6474), (-1.1069, 1.7046)]
    out = []
    for xi, xq in m:
        out += [int(xi * iq_i + xq * iq_q), int(-xi * iq_q + xq * iq_i)]
    return out


def clamp(v):
    v >>= 13
    return 0 if v < 0 else 255 if v > 255 else v


def decode_line(rgbi, phase0=0, bw=False, mono=False, text80=False):
    """RGB for a line of RGBI dots; phase0 is the carrier phase of dot 0.
    Dot n is shown from sample n, T[rgbi[n-1], rgbi[n], phase of n - 1]
    (dots before the line are black); out[n] is the colour at sample n."""
    t = table(bw)
    ri, rq, gi, gq, bi, bq = coefficients(text80)
    n = len(rgbi)
    s = [t[((rgbi[k - 1] if k else 0) << 6) | (rgbi[k] << 2) | ((phase0 + k - 1) & 3)]
         for k in range(n)]
    S = lambda k: s[k] if 0 <= k < n else s[0] if k < 0 else s[-1]  # noqa: E731
    A = lambda j: S(j - 4) - 2 * (S(j - 2) - S(j) + S(j + 2)) + S(j + 4)  # noqa: E731
    B = lambda j: 2 * (S(j - 3) - S(j - 1) + S(j + 1) - S(j + 3))  # noqa: E731
    out = []
    for j in range(n):
        if mono:
            c, d = 16 * S(j), 8 * (S(j - 1) + S(j + 1))
            y = clamp(256 * (c + d))
            out.append((y, y, y))
            continue
        L = lambda k: 8 * S(k) - A(k)  # noqa: E731
        c, d = 2 * L(j), L(j - 1) + L(j + 1)
        y = 256 * (c + d)
        a, b = A(j), B(j)
        I, Q = [(a, b), (-b, a), (-a, -b), (b, -a)][(phase0 + j - 1) & 3]
        out.append((clamp(y + ri * I + rq * Q), clamp(y + gi * I + gq * Q),
                    clamp(y + bi * I + bq * Q)))
    return out


def check():
    """The 16 colours of 640x200 white-on-black with repeated 4-dot patterns,
    as listed for the old CGA (Wikipedia, "Color Graphics Adapter")"""
    want = ["000000", "006e31", "3109ff", "008aff", "a70031", "767676", "ec11ff", "bb92ff",
            "315a00", "00db00", "767676", "45f7bb", "ec6300", "bce300", "ff7dbb", "ffffff"]
    worst = 0
    for p in range(16):
        dots = [15 if p & (8 >> (k & 3)) else 0 for k in range(64)]
        r, g, b = decode_line(dots)[32]
        got = f"{r:02x}{g:02x}{b:02x}"
        w = [int(want[p][k:k + 2], 16) for k in (0, 2, 4)]
        err = max(abs(r - w[0]), abs(g - w[1]), abs(b - w[2]))
        worst = max(worst, err)
        print(f"{p:04b}  got {got}  want {want[p]}  {'ok' if err <= 8 else 'DIFF'}")
    return 0 if worst <= 8 else 1


def svh(path):
    lines = ["// Generated by scripts/cga_composite.py: CGA composite tables (old CGA,",
             "// default picture settings). Do not edit.", ""]
    for bw in (0, 1):
        t = table(bw)
        lines.append(f"localparam logic signed [9:0] COMP_T{bw} [1024] = '{{")
        for k in range(0, 1024, 16):
            sep = "," if k + 16 < 1024 else ""
            lines.append("    " + ", ".join(str(v) for v in t[k:k + 16]) + sep)
        lines.append("};")
    for text80 in (0, 1):
        c = coefficients(bool(text80))
        lines.append(f"localparam int COMP_K{text80} [6] = '{{" +
                     ", ".join(str(v) for v in c) + "};   // ri rq gi gq bi bq")
    open(path, "w").write("\n".join(lines) + "\n")


def main(argv):
    if argv[:1] == ["check"]:
        return check()
    if len(argv) == 2 and argv[0] == "svh":
        svh(argv[1])
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
