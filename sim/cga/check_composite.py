#!/usr/bin/env python3
"""Drives sim/cga/tb_composite with random dot lines in every decoder mode
and compares its output with the reference model (scripts/cga_composite.py).

    check_composite.py SIM_BINARY
"""

import os
import random
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../scripts"))
import cga_composite as model  # noqa: E402

LATENCY = 10
LINE = 96


def main(argv):
    sim = os.path.abspath(argv[0])
    random.seed(5150)
    cases = []
    for bw, text80, border in [(0, 0, 0), (0, 1, 1), (1, 0, 0), (0, 1, 0)]:
        for _ in range(6):
            line = [random.randrange(16) for _ in range(LINE)]
            if random.random() < 0.5:   # long runs, as in real pictures
                line = [line[k // 8 * 8] for k in range(LINE)]
            cases.append((bw, text80, border, line))
    dots = []
    for bw, text80, border, line in cases:
        dots += [(bw << 9) | (text80 << 8) | (border << 4) | c for c in line]
    with open("in.hex", "w") as f:
        f.write("\n".join(f"{d:03x}" for d in dots) + "\n")
    subprocess.run([sim], check=True, stdout=subprocess.DEVNULL)
    out = [int(v, 16) for v in open("out.hex").read().split()]

    # The lines run back to back, so compare where the model's filters
    # (up to five samples each side) stay inside one line
    bad = 0
    for c, (bw, text80, border, _) in enumerate(cases):
        base = c * LINE
        want = model.decode_line([d & 15 for d in dots], bw=bool(bw),
                                 mono=bool(bw) or (bool(text80) and border == 0),
                                 text80=bool(text80))
        for j in range(base + 8, base + LINE - 12):
            got = out[j + LATENCY]
            w = want[j]
            wv = (w[0] << 16) | (w[1] << 8) | w[2]
            if got != wv:
                if bad < 10:
                    print(f"case {c} dot {j - base}: got {got:06x}, want {wv:06x}")
                bad += 1
    total = len(cases) * (LINE - 20)
    print(f"{total - bad}/{total} dots match")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
