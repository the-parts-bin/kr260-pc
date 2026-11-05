#!/usr/bin/env python3
"""report.py samples.txt [--mhz=85.9]: the counters of a session
(docs/BOARD-SESSION.md), by what was running. A sample line: time, label, then
peeks 0400h-0412h. Differences modulo 2^32; an interval whose clocks don't fit
its seconds (a reset, a wrapped clock) is skipped.

stall is the share of clocks spent in L2 misses, proj that share with the
512 KB model's misses (the base memory's included) in place of today's, gain
the difference: about what a 512 KB L2 with the base memory behind it would
give, if a miss costs the same."""
import collections
import sys

N = 19
M = 1 << 32
NAMES = dict(clk=0, rh=1, rm=2, wh=3, wm=4, wb=5, stall=6, base=7, mdh=8, mdm=9, mbh=10, mbm=11,
             drop=12, noroom=13, vr=14, vrclk=15, sc=16, late=17, over=18)


def read(path):
    rows = []
    for line in open(path):
        w = line.split()
        if len(w) != N + 2 or '?' in w:
            continue
        rows.append((int(w[0]), w[1], [int(x, 0) for x in w[2:]]))
    return rows


def deltas(rows, mhz):
    """Per label the summed differences, and the seconds they cover"""
    tot = collections.defaultdict(lambda: [0] * N)
    secs = collections.Counter()
    skipped = 0
    for (t0, _, a), (t1, label, b) in zip(rows, rows[1:]):
        dt = t1 - t0
        d = [(y - x) % M for x, y in zip(a, b)]
        if dt <= 0 or abs(d[0] / (mhz * 1e6) - dt) > max(2, dt * 0.25):
            skipped += 1
            continue
        for i in range(N):
            tot[label][i] += d[i]
        secs[label] += dt
    return tot, secs, skipped


def pct(a, b):
    return 100.0 * a / b if b else 0.0


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    mhz = 85.9
    for a in sys.argv[1:]:
        if a.startswith('--mhz='):
            mhz = float(a[6:])
    tot, secs, skipped = deltas(read(args[0]), mhz)
    order = sorted(tot, key=lambda k: -secs[k])
    print(f"{'what':14} {'s':>5} {'L2 acc/s':>9} {'miss%':>6} {'base/s':>9} {'model miss%':>11} "
          f"{'drop%':>6} {'stall%':>7} {'proj%':>6} {'gain%':>6}")
    for label in order:
        g = {k: tot[label][v] for k, v in NAMES.items()}
        s = max(secs[label], 1)
        acc = g['rh'] + g['rm'] + g['wh'] + g['wm']
        miss = g['rm'] + g['wm']
        mev = g['mdh'] + g['mdm'] + g['mbh'] + g['mbm']
        mmiss = g['mdm'] + g['mbm']
        stall = pct(g['stall'], g['clk'])
        proj = stall * mmiss / miss if miss else 0.0
        print(f"{label:14} {secs[label]:5} {acc / s:9.0f} {pct(miss, acc):6.2f} {g['base'] / s:9.0f} "
              f"{pct(mmiss, mev):11.2f} {pct(g['drop'], mev + g['drop']):6.2f} {stall:7.2f} "
              f"{proj:6.2f} {stall - proj:6.2f}")
    print()
    print(f"{'what':14} {'lines/s':>8} {'late':>8} {'lost':>6} {'no room%':>9} {'hi reads/s':>11} {'clk/read':>9}")
    for label in order:
        g = {k: tot[label][v] for k, v in NAMES.items()}
        s = max(secs[label], 1)
        print(f"{label:14} {g['sc'] / s:8.0f} {g['late']:8} {g['over']:6} {pct(g['noroom'], g['clk']):9.2f} "
              f"{g['vr'] / s:11.0f} {g['vrclk'] / max(g['vr'], 1):9.1f}")
    if skipped:
        print(f"\n{skipped} intervals skipped (a reset, or the clocks did not fit the time)")


if __name__ == '__main__':
    main()
