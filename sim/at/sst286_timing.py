#!/usr/bin/env python3
"""SPK286's clocks per instruction against the 80286's (docs/M4.md step 5).

Runs SPK286's profiled variant (make sst286-timing builds it from SPK286's
SingleStepTests runner) on a sample of each opcode of the SingleStepTests
80286 real-mode suite. Each case starts after a jump (an empty queue), as on
the hardware; the hardware's count is the length of the case's cycle trace,
which ends with the HALT that follows the instruction, the core's is the
clocks to retirement. Prints, per opcode, the cases, the mean clocks of
both, the mean difference and the share of cases within 2 clocks, then the
totals.

Uses SPK286's own case selection and batch writer (tools/ in --spk286).
"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

TIMING_RE = re.compile(r"^TIMING (\S+) (\d+) (\d)$", re.M)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--spk286", type=Path, required=True)
    ap.add_argument("--exe", type=Path, required=True)
    ap.add_argument("--repo", type=Path, required=True)
    ap.add_argument("--work", type=Path, required=True)
    ap.add_argument("-n", type=int, default=200, help="cases per opcode")
    ap.add_argument("ops", nargs="*", help="opcodes (default: all SPK286 runs)")
    args = ap.parse_args()

    sys.path.insert(0, str(args.spk286.resolve()))
    from tools import run_singlestep as rs
    from tools.singlestep import load_revocation_list, load_source, is_revoked
    from tools.singlestep_admission import prepare_population

    revoked = load_revocation_list(args.repo / "revocation_list.txt")
    args.work.mkdir(parents=True, exist_ok=True)
    ops = args.ops or list(rs.SUPPORTED_OPCODES)
    print(f"{'op':8} {'n':>5} {'hw':>7} {'core':>7} {'diff':>7} {'<=2':>5}  fail")
    tot_n = tot_hw = tot_core = tot_near = tot_fail = 0
    for op in ops:
        src = args.repo / "v1_real_mode" / f"{op}.MOO.gz"
        if not src.is_file():
            continue
        cases = [c for c in load_source(src) if not is_revoked(c, revoked)
                 and rs.scope_exclusion(c, op, True, True) is None][: args.n]
        cases, prepared, _ = prepare_population(
            cases, op, src, lambda c: rs.prepare_case(c, op, True, True))
        if not prepared:
            continue
        hw = {c.test_hash: len(c.cycles) for c in cases}
        batch = args.work / f"{op}.bin"
        rs.write_batch(batch, prepared)
        out = subprocess.run([str(args.exe.resolve()), "--singlestep-batch", str(batch.resolve())],
                             capture_output=True, text=True).stdout
        n = s_hw = s_core = near = fail = 0
        for h, clocks, ok in TIMING_RE.findall(out):
            if ok != "1" or h not in hw:
                fail += 1
                continue
            n += 1
            s_hw += hw[h]
            s_core += int(clocks)
            near += abs(int(clocks) - hw[h]) <= 2
        if n:
            print(f"{op:8} {n:5} {s_hw / n:7.1f} {s_core / n:7.1f} {(s_core - s_hw) / n:+7.1f} "
                  f"{100 * near // n:4}%  {fail or ''}", flush=True)
        tot_n += n
        tot_hw += s_hw
        tot_core += s_core
        tot_near += near
        tot_fail += fail
    if tot_n:
        print(f"{'all':8} {tot_n:5} {tot_hw / tot_n:7.1f} {tot_core / tot_n:7.1f} "
              f"{(tot_core - tot_hw) / tot_n:+7.1f} {100 * tot_near // tot_n:4}%  {tot_fail or ''}")
        print(f"core/hw clocks: {tot_core / tot_hw:.3f}")


if __name__ == "__main__":
    main()
