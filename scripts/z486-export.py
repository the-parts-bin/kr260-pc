#!/usr/bin/env python3
"""Export the z486 work repository's commits as scripts/patches/z486 patches.

The z486 changes are developed as commits on the `pc` branch of a working
clone (default ../z486-pc: upstream at the commit in fetch.manifest, tag
`upstream`, then one commit per patch). This writes every commit after the
last patch file as NNNN-<slug>.patch (its message, then its diff), applies
the new patches to cache/z486 as scripts/fetch.sh would, and updates the
cache's fetch stamp so fetch.sh stays a no-op.

    scripts/z486-export.py [--repo DIR] [--dry-run]

A commit's file name comes from a "Patch-Name: slug" line in its message,
else from its subject. Patch files already written are never rewritten: to
change an exported patch, add a new commit.
"""
import argparse
import hashlib
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PATCHES = ROOT / "scripts" / "patches" / "z486"
CACHE = ROOT / "cache" / "z486"


def git(repo, *args):
    return subprocess.run(["git", "-C", str(repo), *args], check=True,
                          capture_output=True, text=True).stdout


def slug_of(msg):
    m = re.search(r"^Patch-Name:\s*(\S+)\s*$", msg, re.M)
    if m:
        return m.group(1)
    subject = msg.strip().splitlines()[0].lower()
    s = re.sub(r"[^a-z0-9]+", "-", subject).strip("-")
    return "-".join(s.split("-")[:8])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", type=Path, default=ROOT.parent / "z486-pc")
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    commits = git(a.repo, "rev-list", "--reverse", "upstream..pc").split()
    have = sorted(PATCHES.glob("*.patch"))
    if len(commits) < len(have):
        raise SystemExit(f"{len(have)} patch files but only {len(commits)} commits")
    new = []
    for n, c in enumerate(commits[len(have):], start=len(have) + 1):
        msg = git(a.repo, "log", "-1", "--format=%B", c)
        body = re.sub(r"^Patch-Name:.*\n?", "", msg, flags=re.M).rstrip() + "\n\n"
        diff = git(a.repo, "diff", "--binary", f"{c}^", c)
        name = f"{n:04d}-{slug_of(msg)}.patch"
        print("export", name)
        new.append(PATCHES / name)
        if not a.dry_run:
            (PATCHES / name).write_text(body + diff)
    if a.dry_run or not new:
        return
    for p in new:
        print("cache: applying", p.name)
        subprocess.run(["git", "-C", str(CACHE), "apply", str(p)], check=True)
    stamp = hashlib.sha256(b"".join(p.read_bytes() for p in sorted(PATCHES.glob("*.patch"))))
    (CACHE / ".git" / "fetch-patches").write_text(stamp.hexdigest()[:16] + "\n")
    print("cache stamp", stamp.hexdigest()[:16])


if __name__ == "__main__":
    main()
