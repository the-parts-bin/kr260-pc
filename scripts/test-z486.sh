#!/bin/sh
# z486's own tests, on both of its CPUs: the 486 and the Pentium-like one
# (docs/M7.md 21). Builds the repository's Verilator (sim/Makefile) and the
# two testbenches in cache/z486/tests, runs every protected-mode test on each
# and fails unless all pass. About 10 minutes on a fast PC, most of it the
# first build.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CACHE=${PC_CACHE:-$ROOT/cache}
V=$CACHE/verilator/install/bin/verilator

[ -f "$CACHE/z486/tests/test_protected_mode.py" ] || "$ROOT/scripts/fetch.sh" z486
[ -x "$V" ] || { "$ROOT/scripts/fetch.sh" verilator; make -C "$ROOT/sim" "$V"; }

cd "$CACHE/z486/tests"
status=0
for cpu in x87 p5x; do
	make VERILATOR="$V -GDCACHE_LINE_WRAP=0" "obj_dir_$cpu/Vtb_protected_mode" -j"$(nproc)" \
		>"obj_dir_$cpu.build.log" 2>&1 || { echo "z486: the $cpu testbench did not build (see $PWD/obj_dir_$cpu.build.log)"; exit 1; }
	out=$(Z486_ENABLE_X87=1 Z486_TESTBENCH="$PWD/obj_dir_$cpu/Vtb_protected_mode" \
		./test_protected_mode.py 2>&1 | grep -E "FAIL|Summary" || true)
	name=$([ "$cpu" = x87 ] && echo "486" || echo "Pentium-like")
	echo "z486 ($name): $(echo "$out" | grep Summary)"
	echo "$out" | grep FAIL || true
	echo "$out" | grep -q "Summary: \([0-9]*\)/\1 tests passed" || status=1
done
exit $status
