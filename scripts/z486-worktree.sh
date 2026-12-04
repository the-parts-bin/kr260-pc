#!/bin/sh
# z486-worktree.sh NAME [REF]: a git worktree of the z486 work repository
# (../z486-pc, branch pc by default) laid out as a PC_CACHE directory:
# ../z486-wt/NAME/z486 plus a verilator link, so that
#   PC_CACHE=../z486-wt/NAME scripts/test-z486.sh   (or scripts/x87_chains.py)
# runs on it. Nothing else sits beside z486/ there (Verilator would pick up
# stray .sv files from tests/../../). Remove with
#   git -C ../z486-pc worktree remove ../z486-wt/NAME/z486
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
repo=$root/../z486-pc
name=$1; ref=${2:-pc}
[ -n "$name" ] || { echo "usage: $0 NAME [REF]" >&2; exit 1; }
dir=$root/../z486-wt/$name
mkdir -p "$dir"
git -C "$repo" worktree add -q --detach "$dir/z486" "$ref"
ln -sfn "$root/cache/verilator" "$dir/verilator"
echo "PC_CACHE=$(cd "$dir" && pwd)"
