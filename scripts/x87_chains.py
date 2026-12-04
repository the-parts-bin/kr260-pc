#!/usr/bin/env python3
"""Random x87 instruction chains, the Pentium-like z486 against the 486.

Writes N test programs into z486's tests/programs (x87chain_NNN.asm/.json),
runs each on both testbenches (obj_dir_x87, the 486 and the reference, and
obj_dir_p5x) and compares what they write to the data port: after every
block of instructions the FNSAVE image (108 bytes) and the memory the chain
stored to. Any difference is printed with the chain's name and kept; the
programs of chains that agree are removed.

    scripts/x87_chains.py [-n 50] [--seed S] [--len 40] [--keep] [--extreme]

The chains use masked exceptions (FNINIT's control word, with FLDCW
choosing among the four rounding controls) and keep the stack
depth in range most of the time, with an occasional overflow or underflow
(a masked stack fault) on purpose. Integer instructions between them vary
the timing, so commands meet the x87 busy at different points. --extreme
also loads m80 values near both ends of the exponent range (overflow,
tiny and denormal results, which the P5 unit leaves to the slow engine).

The testbenches must be built (scripts/test-z486.sh does), and no other
suite may run at the same time (they share intermediate files).
"""
import argparse
import json
import os
import random
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTS = os.path.join(os.environ.get("PC_CACHE", os.path.join(ROOT, "cache")), "z486", "tests")
PROGS = os.path.join(TESTS, "programs")

HEADER = """; {name}.asm - a random x87 chain (scripts/x87_chains.py, seed {seed}):
; the FNSAVE image and the stored memory to the data port after each block
BITS 16
org 0
STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
BASE        equ 0x10000
SAVE        equ 0x30000
start:
    cli
    lgdt [cs:gdt_desc]
    mov eax, cr0
    or eax, 0x11
    mov cr0, eax
    jmp dword 0x08:pm_entry + BASE
BITS 32
pm_entry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x2f000
    fninit
"""

DUMP = """    fnsave [SAVE]
    mov esi, SAVE
    mov ecx, 27
    mov dx, DATA_PORT
dump_d{n}:
    lodsd
    out dx, eax
    loop dump_d{n}
    mov esi, out_area + BASE
    mov ecx, 8
dump_o{n}:
    lodsd
    out dx, eax
    loop dump_o{n}
    frstor [SAVE]
"""

TRAILER = """    mov al, 1
    mov dx, STATUS_PORT
    out dx, al
    hlt
align 8
gdt:
    dq 0
    dq 0x00CF9B000000FFFF
    dq 0x00CF93000000FFFF
gdt_end:
gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + BASE
align 16
vals64:
{vals64}
vals32:
{vals32}
ints32:
{ints32}
vals80:
{vals80}
cws:
    dw 0x037f, 0x077f, 0x0b7f, 0x0f7f
    dw 0x007f, 0x047f, 0x087f, 0x0c7f, 0x027f, 0x0e7f   ; precision 24 and 53 bits
out_area:
    times 32 db 0
"""

INT_FILLER = ["add eax, ebx", "mov ebx, ecx", "inc ecx", "xor ebx, eax",
              "lea eax, [eax+ecx*2]", "nop", "sub ecx, 3"]


def gen_values(rnd):
    v64 = []
    for _ in range(16):
        k = rnd.random()
        if k < 0.6:
            x = rnd.uniform(-1e4, 1e4)
        elif k < 0.8:
            x = rnd.uniform(-1, 1) * 10 ** rnd.randint(-30, 30)
        else:
            x = float(rnd.randint(-1000, 1000))
        v64.append(x)
    v64[rnd.randrange(16)] = 0.0                  # zeros, both signs
    v64[rnd.randrange(16)] = -0.0
    v32 = [rnd.uniform(-1000, 1000) for _ in range(8)]
    v32[rnd.randrange(8)] = 0.0
    v32[rnd.randrange(8)] = -0.0
    i32 = [rnd.randint(-100000, 100000) for _ in range(8)]
    i32[rnd.randrange(8)] = 0
    return v64, v32, i32


def gen_values80(rnd):
    """m80 values near both ends of the range: (significand, sign/exponent)"""
    v = []
    for _ in range(8):
        sig = (1 << 63) | (rnd.getrandbits(52) << 11)
        if rnd.random() < 0.5:
            e = rnd.randint(0x7ff0, 0x7ffe)               # near overflow
        else:
            e = rnd.randint(0x0001, 0x0040)               # near the denormals
        v.append((sig, (0x8000 if rnd.random() < 0.3 else 0) | e))
    v.append((1 << 63, 0x3fff - 0x3ff0))                  # 2^-16368: squares go tiny
    return v


def gen_chain(rnd, length, nblocks, extreme=False):
    """Returns the instruction lines; tracks the stack depth."""
    lines = []
    depth = 0
    for b in range(nblocks):
        for _ in range(length):
            if rnd.random() < 0.35:
                for _ in range(rnd.randint(1, 4)):
                    lines.append("    " + rnd.choice(INT_FILLER))
            ops = []
            # pushes: keep below 8 mostly (rarely overflow on purpose)
            if depth < 7 or rnd.random() < 0.02:
                ops += ["fld qword [vals64 + BASE + %d]" % (8 * rnd.randrange(16)),
                        "fld dword [vals32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fild dword [ints32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fild qword [ints32 + BASE + %d]" % (8 * rnd.randrange(4))]
                ops += ["fld1", "fldz"]
                if extreme:
                    ops += ["fld tword [vals80 + BASE + %d]" % (10 * rnd.randrange(9))] * 3
                if depth >= 1:
                    ops.append("fld st%d" % rnd.randrange(depth))
                ops *= 2 if depth < 3 else 1
            if depth >= 2 or rnd.random() < 0.02:
                i = rnd.randrange(1, max(2, depth))
                ops += ["fxch st%d" % i] * 4
                ops += ["fadd st0, st%d" % i, "fmul st0, st%d" % i,
                        "fsub st0, st%d" % i, "fsubr st0, st%d" % i,
                        "fadd st%d, st0" % i, "fmul st%d, st0" % i,
                        "fsub st%d, st0" % i,
                        "faddp st%d, st0" % i, "fmulp st%d, st0" % i,
                        "fsubrp st%d, st0" % i,
                        "fdiv st0, st%d" % i, "fdivr st0, st%d" % i, "fdiv st%d, st0" % i,
                        "fdivp st%d, st0" % i, "fdivrp st%d, st0" % i,
                        "fcom st%d" % i, "fcomp st%d" % i, "fucom st%d" % i, "fucomp st%d" % i]
                if depth >= 2:
                    ops += ["fcompp", "fucompp"]
            if depth >= 1 or rnd.random() < 0.02:
                ops += ["fadd qword [vals64 + BASE + %d]" % (8 * rnd.randrange(16)),
                        "fmul dword [vals32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fiadd dword [ints32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fimul word [ints32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fsubr dword [vals32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fsub qword [vals64 + BASE + %d]" % (8 * rnd.randrange(16)),
                        "fdiv dword [vals32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fdivr qword [vals64 + BASE + %d]" % (8 * rnd.randrange(16)),
                        "fidiv dword [ints32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fstp qword [out_area + BASE + %d]" % (8 * rnd.randrange(4)),
                        "fst dword [out_area + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fistp dword [out_area + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fist dword [out_area + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fist word [out_area + BASE + %d]" % (2 * rnd.randrange(16)),
                        "fistp word [out_area + BASE + %d]" % (2 * rnd.randrange(16)),
                        "fistp qword [out_area + BASE + %d]" % (8 * rnd.randrange(4)),
                        "fcom dword [vals32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fcomp qword [vals64 + BASE + %d]" % (8 * rnd.randrange(16)),
                        "ficom dword [ints32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "ficomp word [ints32 + BASE + %d]" % (4 * rnd.randrange(8)),
                        "fstp st%d" % rnd.randrange(max(1, depth)),
                        "fst st%d" % rnd.randrange(max(1, depth)),
                        "fchs", "fabs", "fxch st0", "frndint",
                        # the slow engine's programs (the P5 build runs their
                        # adds and multiplies in the unit's pipe)
                        "fsin", "fcos", "f2xm1", "fsqrt"]
                if depth < 7:
                    ops += ["fsincos", "fptan"]
                if depth >= 2:
                    ops += ["fpatan", "fyl2x", "fscale", "fprem", "fprem1"]
            # the rounding control (exceptions stay masked), and its read
            ops += ["fldcw [cws + BASE + %d]" % (2 * rnd.randrange(10)),
                    "fnstcw [out_area + BASE + %d]" % (2 * rnd.randrange(16))]
            op = rnd.choice(ops)
            lines.append("    " + op)
            m = op.split()[0]
            if m in ("fld", "fild", "fld1", "fldz"):
                depth = min(8, depth + 1)
            elif m in ("fstp", "fistp", "faddp", "fmulp", "fsubrp", "fdivp", "fdivrp", "fcomp",
                       "fucomp", "ficomp"):
                depth = max(0, depth - 1)
            elif m in ("fcompp", "fucompp"):
                depth = max(0, depth - 2)
            elif m in ("fsincos", "fptan"):
                depth = min(8, depth + 1)
            elif m in ("fpatan", "fyl2x"):
                depth = max(0, depth - 1)
        lines.append(DUMP.format(n=b))
    return lines


def write_program(name, seed, length, nblocks, extreme=False):
    rnd = random.Random(seed)
    v64, v32, i32 = gen_values(rnd)
    v80 = gen_values80(rnd) if extreme else []
    body = gen_chain(rnd, length, nblocks, extreme)
    asm = HEADER.format(name=name, seed=seed) + "\n".join(body) + "\n" + TRAILER.format(
        vals64="\n".join("    dq %r" % x for x in v64),
        vals32="\n".join("    dd %r" % x for x in v32),
        ints32="\n".join("    dd %d" % x for x in i32),
        vals80="\n".join("    dq 0x%016x\n    dw 0x%04x" % x for x in v80))
    with open(os.path.join(PROGS, name + ".asm"), "w") as f:
        f.write(asm)
    js = {"asm": name + ".asm", "requires_x87": True, "start_mode": "real",
          "cr0": 0, "cr3": 0, "eip": 0,
          "initial_selectors": {"DS": 0, "SS": 0, "ES": 0, "FS": 0, "GS": 0},
          "d_init": 0, "page_tables": [], "cycles": 3000000,
          "mem_latency": random.Random(seed + 1).choice([5, 20, 40])}
    with open(os.path.join(PROGS, name + ".json"), "w") as f:
        json.dump(js, f, indent=2)


def run(cpu, names):
    env = dict(os.environ, Z486_ENABLE_X87="1", Z486_PRINT_STDOUT="1",
               SIM_PLUSARGS="+trace_io",
               Z486_TESTBENCH=os.path.join(TESTS, "obj_dir_" + cpu, "Vtb_protected_mode"))
    out = {}
    for n in names:
        r = subprocess.run(["./test_protected_mode.py", n], cwd=TESTS, env=env,
                           capture_output=True, text=True)
        words = [l.split("data=")[1] for l in r.stdout.splitlines()
                 if "IO WR port=00e4" in l]
        ok = "PASS" in r.stdout
        out[n] = (ok, words)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-n", type=int, default=50)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--len", type=int, default=40)
    ap.add_argument("--blocks", type=int, default=3)
    ap.add_argument("--keep", action="store_true", help="keep every program")
    ap.add_argument("--extreme", action="store_true", help="m80 values near the range's ends too")
    a = ap.parse_args()
    names = []
    for k in range(a.n):
        name = "x87chain_%03d" % k
        write_program(name, a.seed * 1000 + k, a.len, a.blocks, a.extreme)
        names.append(name)
    ref = run("x87", names)
    p5 = run("p5x", names)
    bad = 0
    for n in names:
        (ok_r, w_r), (ok_p, w_p) = ref[n], p5[n]
        if not ok_r:
            print("%s: the 486 did not finish (chain kept)" % n)
            bad += 1
        elif not ok_p or w_r != w_p:
            first = next((i for i, (x, y) in enumerate(zip(w_r, w_p)) if x != y),
                         min(len(w_r), len(w_p)))
            print("%s: DIFFERENT (p5x %s; first at word %d: 486 %s, p5x %s)" % (
                n, "finished" if ok_p else "did not finish", first,
                w_r[first] if first < len(w_r) else "-",
                w_p[first] if first < len(w_p) else "-"))
            bad += 1
        elif not a.keep:
            for ext in (".asm", ".json", ".lst", ".hex"):
                p = os.path.join(PROGS, n + ext)
                if os.path.exists(p):
                    os.remove(p)
    print("%d chains, %d different" % (len(names), bad))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
