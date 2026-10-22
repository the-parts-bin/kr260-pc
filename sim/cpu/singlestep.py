#!/usr/bin/env python3
"""SingleStepTests (hardware-generated CPU tests) for the CPU harness.

Downloads opcode files of a suite at a pinned commit into the cache and
converts them into the binary format tb_cpu.cpp reads:

    singlestep.py fetch 8088 [OPCODE...]        download (all if none given)
    singlestep.py fetch 8088_moo [OPCODE...]    the same in the MOO format
    singlestep.py convert 8088 OPCODE OUT [-n N]  first N tests of an opcode

OPCODE is the file stem, e.g. "00", "F6.6". The cache is $PC_CACHE or
<repo>/cache, under singlestep/<suite>/.

Binary format (little endian), "SST2" then per test:
    u16 name length, name
    u16 instruction length (bytes, prefixes included)
    u16 initial regs[14]   (ax bx cx dx cs ss ds es sp bp si di ip flags)
    u32 n, n x (u32 address, u8 value)       initial memory
    u16 final regs[14]     (unchanged ones copied from the initial state)
    u16 flags mask         (1 = defined, compare)
    u32 n, n x (u32 address, u8 value)       final memory (changed bytes)
"""

import gzip
import json
import os
import struct
import sys
import urllib.error
import urllib.request
from pathlib import Path

SUITES = {
    # suite: (repository, commit, directory)
    "8088": ("SingleStepTests/8088", "aea84484abc79d09639d855b7b0ab32bc9e4dbeb", "v2"),
    # The same tests in the binary MOO format (XTCE-Blue's runner reads it)
    "8088_moo": ("SingleStepTests/8088", "aea84484abc79d09639d855b7b0ab32bc9e4dbeb", "v2_binary"),
}

REGS = ["ax", "bx", "cx", "dx", "cs", "ss", "ds", "es", "sp", "bp", "si", "di", "ip", "flags"]

ROOT = Path(__file__).resolve().parents[2]


def cache_dir(suite):
    base = Path(os.environ.get("PC_CACHE", ROOT / "cache"))
    return base / "singlestep" / suite


def url(suite, name):
    repo, commit, sub = SUITES[suite]
    return f"https://raw.githubusercontent.com/{repo}/{commit}/{sub}/{name}"


def fetch_file(suite, name):
    path = cache_dir(suite) / name
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        print(f"downloading {name}", file=sys.stderr)
        tmp = path.with_suffix(path.suffix + ".part")
        with urllib.request.urlopen(url(suite, name)) as r, open(tmp, "wb") as f:
            f.write(r.read())
        tmp.rename(path)
    return path


def metadata(suite):
    # The MOO directory has no metadata of its own; the tests are the same
    suite = suite.removesuffix("_moo")
    with open(fetch_file(suite, "metadata.json")) as f:
        return json.load(f)


# Statuses with test files (prefixes are tested with the instructions they
# prefix; undefined forms are in a separate set)
TESTED = ("normal", "alias", "undocumented", "fpu")


def opcode_list(suite):
    meta = metadata(suite)["opcodes"]
    names = []
    for op, info in sorted(meta.items()):
        if "reg" in info:
            names += [f"{op}.{r}" for r, i in sorted(info["reg"].items()) if i["status"] in TESTED]
        elif info["status"] in TESTED:
            names.append(op)
    return names


def flags_mask(meta, opcode):
    op, _, reg = opcode.partition(".")
    info = meta["opcodes"].get(op, {})
    if reg:
        info = info.get("reg", {}).get(reg, {})
    return info.get("flags-mask", 0xFFFF)


def convert(suite, opcode, out, limit):
    meta = metadata(suite)
    mask = flags_mask(meta, opcode)
    with gzip.open(fetch_file(suite, f"{opcode}.json.gz")) as f:
        tests = json.load(f)
    if limit:
        tests = tests[:limit]
    with open(out, "wb") as o:
        o.write(b"SST2")
        for t in tests:
            name = t["name"].encode()
            o.write(struct.pack("<H", len(name)) + name)
            o.write(struct.pack("<H", len(t["bytes"])))
            ini, fin = t["initial"], t["final"]
            iregs = [ini["regs"][r] for r in REGS]
            fregs = [fin["regs"].get(r, ini["regs"][r]) for r in REGS]
            o.write(struct.pack("<14H", *iregs))
            o.write(struct.pack("<I", len(ini["ram"])))
            for a, v in ini["ram"]:
                o.write(struct.pack("<IB", a, v))
            o.write(struct.pack("<14H", *fregs))
            o.write(struct.pack("<H", mask))
            o.write(struct.pack("<I", len(fin["ram"])))
            for a, v in fin["ram"]:
                o.write(struct.pack("<IB", a, v))
    return len(tests)


def main(argv):
    if len(argv) < 2 or argv[0] not in ("fetch", "convert", "list") or argv[1] not in SUITES:
        print(__doc__, file=sys.stderr)
        return 2
    cmd, suite = argv[0], argv[1]
    if cmd == "list":
        print(" ".join(opcode_list(suite)))
    elif cmd == "fetch":
        ext = ".MOO.gz" if suite.endswith("_moo") else ".json.gz"
        for op in argv[2:] or opcode_list(suite):
            try:
                fetch_file(suite, f"{op}{ext}")
            except urllib.error.HTTPError as e:
                print(f"{op}: {e}", file=sys.stderr)
    else:
        limit = 0
        args = argv[2:]
        if "-n" in args:
            i = args.index("-n")
            limit = int(args[i + 1])
            del args[i:i + 2]
        n = convert(suite, args[0], args[1], limit)
        print(f"{args[0]}: {n} tests", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
