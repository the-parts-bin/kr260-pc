#!/usr/bin/env python3
"""Decodes a logic analyzer capture of the AT machines (pc-run's "la dump",
sw/pc-run/la.h; the probe sets in machines/at/at_machine.sv) into events,
one a line: the time from the trigger (microseconds), what happened.

    ladecode.py DUMP [--mhz MHZ] [--raw] [--edges] [--from US] [--to US]

  --mhz    the machine's clock (default 57.27: OSC_DIV 4; 71.59 for 5)
  --raw    every entry: its time, the clocks since the one before, the
           probes in hex
  --edges  (isa, dma) also the DRQ, DACK and HRQ/HLDA changes, not only
           the I/O cycles, the transfers and the interrupts

Per set:
  cpu  each bus cycle as it completes (ready): the kind, the address, the
       data, the byte enables
  isa  each device sub-cycle (IOR with the device's byte, IOW with the
       byte written), the IRQ lines' changes
  pc   each change of CS:EIP, with the port of an I/O cycle
  dma  each transfer (MEMR#/MEMW# falling): the address, the byte; the
       IRQ5/6 changes
  cpu32  each bus cycle as it completes: read or write, the doubleword's
       address, the whole doubleword (no status or byte enables)
"""
import argparse
import struct
import sys

SETS = ['cpu', 'isa', 'pc', 'dma', 'cpu32']
STATUS = {0: 'INTA', 4: 'HALT', 5: 'MEMR', 6: 'MEMW', 9: 'IOR', 10: 'IOW', 13: 'CODE'}


def bits(v, lo, n):
    return v >> lo & ((1 << n) - 1)


def load(path):
    d = open(path, 'rb').read()
    if d[:4] != b'PCLA':
        sys.exit(f'{path}: not a capture')
    ver, pset, n, trig = struct.unpack_from('<4I', d, 4)
    if ver != 1:
        sys.exit(f'{path}: format {ver}')
    entries = []
    for i in range(n):
        lo, hi, dt = struct.unpack_from('<3I', d, 20 + 12 * i)
        entries.append((lo | hi << 32, dt))
    return pset, entries, trig


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('dump')
    ap.add_argument('--mhz', type=float, default=57.272727)
    ap.add_argument('--raw', action='store_true')
    ap.add_argument('--edges', action='store_true')
    ap.add_argument('--from', dest='t0', type=float, default=-1e18)
    ap.add_argument('--to', dest='t1', type=float, default=1e18)
    a = ap.parse_args()
    pset, entries, trig = load(a.dump)

    # Clocks from the first entry, then microseconds from the trigger (a gap
    # entry, clocks 0, holds its clocks in bits 31:0)
    clk = []
    c = 0
    for i, (p, dt) in enumerate(entries):
        if i:
            c += dt if dt else (p & 0xffffffff)
        clk.append(c)
    t_trig = clk[trig] if trig < len(entries) else 0
    us = [(x - t_trig) / a.mhz for x in clk]
    print(f'# {len(entries)} entries, set {SETS[pset]}, '
          f'{"trigger at entry %d" % trig if trig < len(entries) else "no trigger"}, '
          f'{us[0]:.3f} .. {us[-1]:.3f} us')

    def out(i, text):
        if a.t0 <= us[i] <= a.t1:
            mark = '>>' if i == trig else '  '
            print(f'{mark}{us[i]:12.3f}  {text}')

    # The samples, without the gaps
    samples = [i for i, (_, dt) in enumerate(entries) if dt or i == 0]
    if a.raw:
        for i, (p, dt) in enumerate(entries):
            out(i, f'+{dt:<3} {p:016x}' if dt or i == 0 else f'gap {p & 0xffffffff}')
        return
    prev = None
    for k, i in enumerate(samples):
        p, dt = entries[i]
        q = prev if prev is not None else p
        if pset == 4:
            if p & 1 and not (q & 1 and q == p and k):
                out(i, f'{"WR" if p & 2 else "RD"} {p & 0xfffffffc:08x} '
                       f'{"<-" if p & 2 else "->"} {p >> 32:08x}')
        elif pset == 0:
            valid, ready, wr, wide = bits(p, 56, 1), bits(p, 57, 1), bits(p, 58, 1), bits(p, 61, 1)
            if valid and ready and not (bits(q, 56, 1) and bits(q, 57, 1) and
                                        (q & 0xffffffff) == (p & 0xffffffff)):
                st = bits(p, 48, 4)
                be = bits(p, 52, 4)
                be_s = f'be={be:x}' if wide else ('BHE' if be & 2 == 0 else '') + (' A0' if be & 1 else '')
                out(i, f'{STATUS.get(st, "st%x" % st):5} {p & 0xffffffff:08x} '
                       f'{"<-" if wr else "->"} {bits(p, 32, 16):04x}  {be_s}')
            for b, name in ((59, 'INTR'), (60, 'HLDA')):
                if bits(p, b, 1) != bits(q, b, 1) and a.edges:
                    out(i, f'{name} {"rises" if bits(p, b, 1) else "falls"}')
        elif pset == 1:
            port, wbyte, qbyte = bits(p, 0, 16), bits(p, 16, 8), bits(p, 24, 8)
            ior, iow = bits(p, 32, 1), bits(p, 33, 1)
            # A cycle as its strobe ends (a read's byte settles during
            # it): the last entry with it. A filtered capture (only=) can
            # hold the next cycle's strobe right after: the same cycle only
            # if it follows closely, on the same port
            same = False
            if k + 1 < len(samples) and samples[k + 1] == i + 1:
                n, ndt = entries[i + 1]
                same = ndt < 32 and bits(n, 0, 16) == port and (not iow or bits(n, 16, 8) == wbyte)
                nxt = n if same else 0
            else:
                nxt = 0
            if ior and not bits(nxt, 32, 1):
                out(i, f'IOR  {port:04x} -> {qbyte:02x}')
            if iow and not bits(nxt, 33, 1):
                out(i, f'IOW  {port:04x} <- {wbyte:02x}')
            irq, qirq = bits(p, 34, 16), bits(q, 34, 16)
            for n in range(16):
                if (irq ^ qirq) >> n & 1:
                    out(i, f'IRQ{n} {"rises" if irq >> n & 1 else "falls"}')
            if a.edges:
                names = ['DACK%d' % n for n in range(8)] + ['DRQ1', 'DRQ2', 'DRQ5', 'HRQ', 'HLDA', 'INTR']
                for n, name in enumerate(names):
                    if bits(p, 50 + n, 1) != bits(q, 50 + n, 1):
                        out(i, f'{name} {"rises" if bits(p, 50 + n, 1) else "falls"}')
        elif pset == 2:
            if i == 0 or (p & 0xffffffffffff) != (q & 0xffffffffffff) or bits(p, 48, 16) != bits(q, 48, 16):
                port = bits(p, 48, 16)
                out(i, f'{bits(p, 32, 16):04x}:{p & 0xffffffff:08x}' +
                       (f'  I/O {port:04x}' if port != 0xffff else ''))
        else:
            addr = bits(p, 0, 24)
            mr, mw = bits(p, 48, 1), bits(p, 49, 1)
            if not mr and bits(q, 48, 1) or not mr and i == 0:
                out(i, f'DMA read  {addr:06x} -> {bits(p, 24, 8):02x}  (to the device)')
            if not mw and bits(q, 49, 1) or not mw and i == 0:
                out(i, f'DMA write {addr:06x} <- {bits(p, 32, 8):02x}  (from the device)')
            if not bits(p, 50, 1) and bits(q, 50, 1):
                out(i, 'EOP')
            for b, name in ((56, 'IRQ5'), (57, 'IRQ6')):
                if bits(p, b, 1) != bits(q, b, 1):
                    out(i, f'{name} {"rises" if bits(p, b, 1) else "falls"}')
            if a.edges:
                names = ['DACK%d' % n for n in range(8)]
                for n, name in enumerate(names):
                    if bits(p, 40 + n, 1) != bits(q, 40 + n, 1):
                        out(i, f'{name} {"rises" if bits(p, 40 + n, 1) else "falls"}')
                for b, name in ((51, 'DRQ1'), (52, 'DRQ2'), (53, 'DRQ5'), (54, 'HRQ'), (55, 'HLDA')):
                    if bits(p, b, 1) != bits(q, b, 1):
                        out(i, f'{name} {"rises" if bits(p, b, 1) else "falls"}')
        prev = p


if __name__ == '__main__':
    main()
