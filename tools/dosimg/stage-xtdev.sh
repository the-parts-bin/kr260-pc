#!/bin/sh
# Lays out the XT development disk's files in a directory, from the fetched
# archives (scripts/fetch.manifest, cache/sources): FreeDOS boot files, a few
# DOS tools, Turbo C++ 1.01 and Turbo C 2.01 installed as their installers
# would (C:\TC and C:\TC2), and the test programs in C:\TEST.
#
#   stage-xtdev.sh CACHE FDBOOT OUT
#
# FDBOOT holds KERNEL.SYS and COMMAND.COM. OUT is recreated.
set -eu

cache=$1 fdboot=$2 out=$3
src=$cache/sources
tmp=$out.tmp

rm -rf "$out" "$tmp"
mkdir -p "$out" "$tmp"

# Extracts members of a zip into a directory (-j: without their paths)
x() {
	dir=$1 zip=$2
	shift 2
	mkdir -p "$out/$dir"
	unzip -qoj "$zip" "$@" -d "$out/$dir"
}

# Boot files (small BUFFERS and environment: Area 5150 needs nearly all of
# 640K free, and FreeDOS's kernel is larger than MS-DOS's on an 8088)
cp "$fdboot/KERNEL.SYS" "$fdboot/COMMAND.COM" "$out/"
printf 'FILES=20\r\nBUFFERS=8\r\nSHELL=C:\\COMMAND.COM C:\\ /P /E:512\r\n' > "$out/CONFIG.SYS"
printf '%s\r\n' '@ECHO OFF' 'PROMPT $P$G' 'PATH C:\DOS;C:\TC\BIN' \
	'ECHO XT development disk: C:\TC (Turbo C++ 1.01), C:\TC2 (Turbo C 2.01),' \
	'ECHO C:\TEST (test programs), C:\DOS (tools). See C:\README.TXT' \
	> "$out/AUTOEXEC.BAT"

# DOS tools
x DOS "$src/debug.zip" BIN/DEBUG.COM
x DOS "$src/ctmouse.zip" BIN/CTMOUSE.EXE BIN/CTMOUSE/MOUSETST.COM BIN/CTMOUSE/PROTOCOL.COM \
	BIN/CTMOUSE/COMTEST.COM DOC/CTMOUSE/CTMOUSE.TXT
cp "$src/xtidecfg_r638.com" "$out/DOS/XTIDECFG.COM"
# FreeDOS's CTMOUSE uses 286 instructions (PUSHA/POPA) and hangs an 8088:
# the 8086 build of the same version
cp "$src/ctmouse86.exe" "$out/DOS/CTMOUSE.EXE"

# Turbo C++ 1.01: the distribution's zips, and the IDE and help in archives
# split over two disks (each part with a 4-byte header)
unzip -qo "$src/tcpp101.zip" -d "$tmp/tcpp"
t=$tmp/tcpp
for n in TC HELP; do
	{ tail -c +5 "$t/$n.CA1"; tail -c +5 "$t/$n.CA2"; } > "$t/$n.ZIP"
done
for z in TC HELP TCC BIN1 BIN2 TOUR; do x TC/BIN "$t/$z.ZIP"; done
x TC/INCLUDE "$t/INCLUDE.ZIP"
for z in SLIB CLIB MLIB LLIB HLIB XLIB; do x TC/LIB "$t/$z.ZIP"; done
x TC/LIB/STARTUP "$t/STARTUP.ZIP"
x TC/BGI "$t/BGI.ZIP"
x TC/CLASSLIB/INCLUDE "$t/CLASSINC.ZIP"
x TC/CLASSLIB/LIB "$t/CLASSLIB.ZIP"
x TC/CLASSLIB/SOURCE "$t/CLASSSRC.ZIP"
x TC/CLASSLIB/EXAMPLES "$t/CLASSEXM.ZIP"
x TC/EXAMPLES "$t/EXAMPLES.ZIP"
x TC/EXAMPLES/TCALC "$t/TCALC.ZIP"
x TC/DOC "$t/DOC.ZIP"
cp "$t/README" "$out/TC/README.TXT"
cp "$t/FILELIST.DOC" "$out/TC/"
printf -- '-IC:\\TC\\INCLUDE\r\n-LC:\\TC\\LIB\r\n' > "$out/TC/BIN/TURBOC.CFG"

# Turbo C 2.01: plain files on three disks; the .ARC archives (BGI drivers,
# examples, startup code) unpack in DOS with UNPACK.COM
unzip -qo "$src/tc201.zip" -d "$tmp/tc2"
t=$tmp/tc2
mkdir -p "$out/TC2/INCLUDE/SYS" "$out/TC2/LIB"
for f in "$t"/Disk*/*; do
	[ -f "$f" ] || continue
	case $f in
	*.H) cp "$f" "$out/TC2/INCLUDE/" ;;
	*.LIB | */C0?.OBJ) cp "$f" "$out/TC2/LIB/" ;;
	*/README) cp "$f" "$out/TC2/README.TXT" ;;
	*) cp "$f" "$out/TC2/" ;;
	esac
done
cp "$t"/Disk3/SYS/*.H "$out/TC2/INCLUDE/SYS/"
rm -f "$out/TC2/INSTALL.EXE" "$out/TC2/CINSTXFR.EXE"
printf -- '-IC:\\TC2\\INCLUDE\r\n-LC:\\TC2\\LIB\r\n' > "$out/TC2/TURBOC.CFG"

# Test programs
x TEST/TOPBENCH "$src/TOPBV38G.ZIP"
x TEST/AREA5150 "$src/area5150.zip"
x TEST/8088MPH "$src/8088MPH.ZIP" '8088MPH/8088MPH.*'
x TEST/IMD "$src/imd120.zip"

cat > "$out/README.TXT" <<'EOF'
XT development disk (tools/dosimg in the KR260 PC repository)

C:\TC         Turbo C++ 1.01 (Borland, free for personal use): TC is the IDE,
              TCC the command line compiler (TURBOC.CFG sets the include and
              library directories). C:\TC\BIN is on the PATH.
C:\TC2        Turbo C 2.01: TC, TCC (CD \TC2 first). The .ARC files hold the
              BGI drivers, examples and startup code: UNPACK BGI.ARC
C:\DOS        DEBUG (FreeDOS), CTMOUSE (CuteMouse mouse driver, its 8086
              build: CTMOUSE /S1 for the serial mouse on COM1), XTIDECFG
              (XTIDE Universal BIOS configuration), E9ECHO TEXT (writes TEXT
              to port E9h: pc-test on the board, the simulation's log)
C:\TEST       TOPBENCH  The Oldskool PC Benchmark: speed against a database
                        of real machines
              AREA5150  Area 5150 (CRTC+Hornet, 2022): CGA timing torture
              8088MPH   8088 MPH (Hornet+CRTC+DESiRE, 2015): CGA composite
                        and CPU timing torture
              IMD       ImageDisk (Dave Dunfield): floppy imaging, TESTFDC
              MOUSEPOS  the mouse as INT 33h reports it, for 3 seconds
EOF
sed -i 's/$/\r/' "$out/README.TXT"

rm -rf "$tmp"
