#!/bin/sh
# Checks that this PC can build kr260-pc, and says how to fix what it finds
# missing (docs/guide/build.md). Changes nothing, except with --fix-ncurses,
# which creates the two library links Vivado 2026.1 needs on recent Linux
# distributions.
#
#   scripts/doctor.sh
#   scripts/doctor.sh --fix-ncurses
#
# XILINX: the Vivado installation (default ~/amd/2026.1, as core/Makefile).

ROOT=$(cd "$(dirname "$0")/.." && pwd)
XILINX=${XILINX:-$HOME/amd/2026.1}
CACHE=${PC_CACHE:-$ROOT/cache}
bad=0
ok()   { printf '  ok    %s\n' "$1"; }
warn() { printf '  warn  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; bad=1; }

echo "Host"
. /etc/os-release 2>/dev/null && ok "$PRETTY_NAME"
mem=$(awk '/MemTotal/ { print int($2 / 1048576) }' /proc/meminfo)
if [ "$mem" -ge 32 ]; then ok "${mem} GB of RAM"
elif [ "$mem" -ge 16 ]; then warn "${mem} GB of RAM: the PCI machines may not route in it; 32 GB or more"
else fail "${mem} GB of RAM: 32 GB or more is needed for Vivado"; fi
disk=$(df -Pk "$ROOT" | awk 'NR == 2 { print int($4 / 1048576) }')
if [ "$disk" -ge 100 ]; then ok "${disk} GB free on $(df -P "$ROOT" | awk 'NR == 2 { print $6 }')"
else warn "${disk} GB free: a full build (sources, Buildroot, every bitstream) takes about 100 GB"; fi

echo "Tools"
for t in git make gcc g++ python3 nasm perl patch rsync cpio unzip wget bc file \
	 bzip2 gzip tar autoconf flex bison; do
	if command -v "$t" >/dev/null 2>&1; then ok "$t"
	else fail "$t missing (Debian/Ubuntu: sudo apt install $t)"; fi
done
for t in cabextract 7z dosbox; do
	case $t in 7z) pkg=p7zip-full ;; *) pkg=$t ;; esac
	if command -v "$t" >/dev/null 2>&1; then ok "$t (the MS-DOS, Windows and games disk images)"
	else warn "$t missing: only needed for the MS-DOS, Windows and games disk images (sudo apt install $pkg)"; fi
done
if echo 'int main(void){return 0;}' | gcc -m32 -x c -o /dev/null - 2>/dev/null; then ok "gcc -m32 (SeaBIOS)"
else fail "gcc cannot build 32-bit code, which SeaBIOS needs (sudo apt install gcc-multilib)"; fi

echo "Vivado"
viv=$XILINX/Vivado/bin/vivado
if [ ! -x "$viv" ]; then
	fail "no Vivado at $XILINX: install Vivado 2026.1 (the free edition covers the K26) or set XILINX"
else
	case $XILINX in
	*2026.1*) ok "Vivado 2026.1 at $XILINX" ;;
	*) warn "Vivado at $XILINX: this project is built with 2026.1; other versions may not build it" ;;
	esac
	lib=$XILINX/Vivado/lib/lnx64.o
	if [ -e "$lib/libtinfo.so.5" ] && [ -e "$lib/libncurses.so.5" ]; then
		ok "libtinfo.so.5 and libncurses.so.5 for Vivado"
	elif [ "$1" = "--fix-ncurses" ] && [ -e "$lib/SuSE/libtinfo.so.5" ]; then
		ln -sf SuSE/libtinfo.so.5 "$lib/libtinfo.so.5"
		ln -sf SuSE/libncurses.so.5 "$lib/libncurses.so.5"
		ok "linked libtinfo.so.5 and libncurses.so.5 to Vivado's SuSE copies"
	else
		fail "Vivado's tools need libtinfo.so.5 and libncurses.so.5: run scripts/doctor.sh --fix-ncurses"
	fi
fi

echo "Sources"
if [ -f "$ROOT/os/buildroot/Makefile" ]; then ok "Buildroot (submodule)"
else fail "os/buildroot is empty: git submodule update --init"; fi
if "$ROOT/scripts/fetch.sh" --check >/dev/null 2>&1; then ok "third-party sources in $CACHE"
else warn "third-party sources missing or out of date: make fetch"; fi

if [ $bad -eq 0 ]; then echo "Ready to build."; else echo "Fix the FAIL lines above first."; fi
exit $bad
