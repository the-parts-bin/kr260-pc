#!/bin/sh
# On the board: a measuring session (docs/BOARD-SESSION.md). Results stay in
# /data/pc/session/res, so a crash loses nothing, until `bs.sh send`.
#
#   bs.sh install             bitstreams, profiles, test floppies from the host
#   bs.sh use ID              that machine (s85, s100: 4 MB; c85: 1 MB), checks
#                             the port widths, starts the sampler
#   bs.sh disk ID IMAGE       the machine's hard disk
#   bs.sh suite NAME          the test floppies, unattended, a few minutes
#   bs.sh test NAME           one of them (hi show bench vbe mem vd)
#   bs.sh mark LABEL          from now on the samples are LABEL's
#   bs.sh grab NAME           the screen, to the host
#   bs.sh vram NAME           the DDR copy of the S3's memory, to the host
#   bs.sh state               what was found: ports, IOMMU, machine, disk space
#   bs.sh send                everything so far to the host
#
# BS_DROP=DIR: a folder both sides see in place of HTTP, for a host the board
# can't reach but which can reach it (pc-disk share, /run/pc-share/mnt/NAME): the
# kit is read from it, results go to DIR/res.
HOST=${HOST:-192.168.17.181}
DROP=${BS_DROP:-}
ROOT=${BS_ROOT:-}             # (a dry run elsewhere)
D=$ROOT/data/pc/session
RES=$D/res
BUF=0x6fe00000                  # the shell's buffer (grab.sh); guest RAM at +32 MB
VRAM=$((BUF + 0x7000000))       # guest RAM + 80 MB
SAMPLES=$RES/samples.txt
SEC=${SEC:-10}
mkdir -p "$RES"

note() { echo "$(date +%T) $*" | tee -a "$RES/session.log"; }

post() {                        # post FILE NAME
	if [ -n "$DROP" ]; then
		cp "$1" "$DROP/res/$2" || note "copy of $2 failed: stays in $1"
		sync
		return
	fi
	base64 "$1" > /tmp/bs.b64
	wget -q -O - --post-file=/tmp/bs.b64 "http://$HOST:8766/$2" >/dev/null || note "post of $2 failed: stays in $1"
}

get() {
	if [ -n "$DROP" ]; then
		cp "$DROP/$1" "$1"
	else
		wget -q -O "$1" "http://$HOST:8765/$1"
	fi
}

# A peek, past pc-run's polling of the same register (tools/board/peek.sh)
peek() {
	i=0
	while [ $i -lt 200 ]; do
		pcctl poke 0xe0 "$1"
		x=$(pcctl peek 0xe0); y=$(pcctl peek 0xe4); z=$(pcctl peek 0xe0)
		if [ "$x" = "$z" ] && [ $((x)) = $(($1)) ]; then
			echo "$y"
			return 0
		fi
		i=$((i + 1))
	done
	echo "?"
}

sampler() {
	while :; do
		l=$(cat $ROOT/run/bs-label 2>/dev/null)
		s="$(date +%s) ${l:-none}"
		n=0
		while [ $n -le 18 ]; do
			s="$s $(peek $((0x400 + n)))"
			n=$((n + 1))
		done
		echo "$s" >> "$SAMPLES"
		sync
		sleep "$SEC"
	done
}

sampler_stop() {
	[ -f $ROOT/run/bs-sampler ] && kill "$(cat $ROOT/run/bs-sampler)" 2>/dev/null
	: > $ROOT/run/bs-sampler
}

# S_AXI_HPC0, HPC1 (AFIFM0, 1): the read and write widths, 0 is 128 bits. The
# board's overlay may be older than core.dtso, so set here if need be.
ports() {
	ok=0
	for a in 0xfd360000 0xfd360014 0xfd370000 0xfd370014; do
		v=$(devmem $a 32)
		note "AFI $a = $v"
		if [ $((v & 3)) != 0 ]; then
			devmem $a 32 $((v & ~3))
			note "AFI $a set to 128 bits"
			ok=1
		fi
	done
	return $ok
}

state() {
	note "machine: $(cat /data/pc/machine 2>/dev/null), bitstream: $(cat /run/pc-bitstream 2>/dev/null)"
	note "iommu: $(ls /sys/class/iommu 2>/dev/null | tr '\n' ' ')"
	note "disk: $(df -h /data | tail -1)"
	ls -la /data/pc/images >> "$RES/session.log"
	tail -3 /var/log/pc-run.log >> "$RES/session.log"
}

test_one() {                    # test_one NAME IMG SECONDS PATTERN
	echo "$1" > $ROOT/run/bs-label
	note "test $1"
	if pc-test -t "$3" "$D/$2" "$4" > "$RES/$TAG$1.txt" 2>&1; then
		note "  done: $(tr '\n' ' ' < "$RES/$TAG$1.txt" | cut -c1-200)"
	else
		note "  TIMED OUT: $(tail -3 "$RES/$TAG$1.txt" | tr '\n' ' ' | cut -c1-200)"
	fi
	echo idle > $ROOT/run/bs-label
}

run_test() {
	case $1 in
	hi)    test_one s3hi vt-s3hi.img 60 '^END' ;;
	show)  test_one s3show vt-s3show.img 60 '^END'; sleep 2; "$0" grab "${TAG}s3show" ;;
	bench) test_one s3bench vt-s3bench.img 60 '^END' ;;
	vbe)   test_one s3vbe vt-s3vbe.img 90 '^END'; sleep 2; "$0" grab "${TAG}s3vbe" ;;
	mem)   test_one membench membench.img 60 '^END' ;;
	vd)    test_one vdtest vt-vdtest.img 60 '^END'; sleep 2; "$0" grab "${TAG}vdtest" ;;
	*)     echo "bs.sh: no test $1" >&2; return 2 ;;
	esac
}

case $1 in
install)
	mkdir -p "$D" $ROOT/data/pc/machines $ROOT/data/pc/bitstreams
	cd "$D" || exit 1
	get MANIFEST || { echo "no host at $HOST:8765"; exit 1; }
	while read -r sum name; do
		if [ -f "$name" ] && [ "$(md5sum < "$name" | cut -d' ' -f1)" = "$sum" ]; then
			continue
		fi
		get "$name" || note "fetch of $name failed"
		[ "$(md5sum < "$name" | cut -d' ' -f1)" = "$sum" ] || note "$name: wrong checksum"
	done < MANIFEST
	cp -f ./*.bin $ROOT/data/pc/bitstreams/
	cp -f ./*.conf $ROOT/data/pc/machines/
	chmod +x bs.sh
	sync
	pc-machine | grep -E 's85|s100|c85'
	state
	;;
use)
	sampler_stop
	note "machine $2"
	pc-machine "$2" || exit 1
	sleep 3
	ports || pc-run --send reset >/dev/null
	state
	echo idle > $ROOT/run/bs-label
	# (this script again, detached: the console is free for the rest)
	nohup "$0" sampler >/dev/null 2>&1 &
	echo $! > $ROOT/run/bs-sampler
	;;
sampler) sampler ;;
disk)
	mkdir -p $ROOT/data/pc/disks
	echo "$3" > "$ROOT/data/pc/disks/$2"
	sync
	;;
mark)
	echo "$2" > $ROOT/run/bs-label
	note "mark $2"
	;;
test) run_test "$2" ;;
suite)
	note "suite $2"
	TAG=$2-
	for t in hi show bench mem vbe vd; do
		run_test $t
	done
	"$0" send
	;;
grab)
	dd if=/dev/mem bs=1M skip=$((BUF >> 20)) count=32 2>/dev/null | gzip -1 > /tmp/fb.gz
	post /tmp/fb.gz "$2.fb.gz"
	;;
vram)
	dd if=/dev/mem bs=1M skip=$((VRAM >> 20)) count=4 2>/dev/null | gzip -1 > /tmp/vram.gz
	post /tmp/vram.gz "$2.vram.gz"
	;;
state) state ;;
send)
	tar cf - -C "$RES" . | gzip > /tmp/res.tgz
	post /tmp/res.tgz "session-$(date +%H%M%S).tgz"
	note "sent"
	;;
*)
	sed -n '2,20p' "$0"
	;;
esac
