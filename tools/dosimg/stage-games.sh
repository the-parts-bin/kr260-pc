#!/bin/sh
# Lays out the games disk's files in a directory: MS-DOS 6.22 with HIMEM.SYS
# and no EMM386 (Ultima VII's own memory manager wants the machine to
# itself), the user's DOS games, System Shock from a Steam install, the
# shareware DOOM and Descent and a few demos (scripts/fetch.manifest,
# cache/sources) installed as their installers would, sound set for the
# machines' Sound Blaster (220h, IRQ 5, DMA 1, high DMA 5; master and FM
# at their most: an SB16 starts at -14 dB, and FM music is far under the
# effects there).
#
#   stage-games.sh CACHE DOS622 DOSGAMES SS1 OUT
#
# DOS622: MS-DOS staged by the Makefile (out/dos622). DOSGAMES: a directory
# of installed games, each copied to C:\GAMES (8.3 names). SS1: Steam's
# "SS1" folder (System Shock: Classic). OUT is recreated. Needs DOSBox
# (headless) for two DOS-only steps: MS-DOS's EXPAND and Descent's 4GWBIND.
set -eu

cache=$1 dos=$2 dosgames=$3 ss1=$4 out=$(realpath -m "$5")
src=$cache/sources
tmp=$out.tmp

rm -rf "$out" "$tmp"
mkdir -p "$out" "$tmp"

# Runs DOS commands in DOSBox with C: at $1
dosbox_run() {
	dir=$1
	shift
	set -- -c "mount c $dir" -c "c:" "$@" -c exit
	SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout 300 dosbox -noconsole "$@" >/dev/null 2>&1
}

# MS-DOS, its compressed files (KWAJ, which only MS-DOS's EXPAND reads)
# expanded (HIMEM.SYS stays Windows 3.11's)
cp -r "$dos/." "$out/"
chmod -R u+w "$out"
python3 -I - "$out/DOS" > "$out/DOS/X.BAT" <<'EOF'
import os, sys
# the extensions' last letters, for headers without the name (MS-DOS's)
EXT = {'38': '386', 'BI': 'BIN', 'CO': 'COM', 'CP': 'CPI', 'DL': 'DLL',
       'EX': 'EXE', 'GR': 'GRP', 'HL': 'HLP', 'IN': 'INF', 'LS': 'LST',
       'OV': 'OVL', 'PR': 'PRO', 'SY': 'SYS', 'TX': 'TXT'}
d = sys.argv[1]
for f in sorted(os.listdir(d)):
    base, _, ext = f.rpartition('.')
    if not ext.endswith('_') or ext[:-1] not in EXT:
        continue
    if open(os.path.join(d, f), 'rb').read(4) != b'KWAJ':
        continue
    full = base + '.' + EXT[ext[:-1]]
    if not os.path.exists(os.path.join(d, full)):
        print(f'EXPAND {f} {full}\r')
    print(f'DEL {f}\r')
EOF
dosbox_run "$out/DOS" -c "call x.bat"
rm "$out/DOS/X.BAT"

# SBMIX (sbmix/sbmix.asm): the mixer's volumes, set in AUTOEXEC
nasm -f bin -o "$out/DOS/SBMIX.COM" "$(dirname "$0")/sbmix/sbmix.asm"

# The CD-ROM: UDVD2 (ATAPI, PIO) and MSCDEX, for the boot menu's CD entry
unzip -qoj "$src/udvd2.zip" BIN/UDVD2.SYS -d "$out/DOS"

# Boot menu: the SB16 (486) or the SB Pro (386 and AT), with or without the
# CD-ROM (MSCDEX takes conventional memory Ultima VII wants)
printf '%s\r\n' \
	'[MENU]' \
	'MENUITEM=SB16, 486: Sound Blaster 16' \
	'MENUITEM=SB16CD, 486: Sound Blaster 16 and the CD-ROM' \
	'MENUITEM=SBPRO, 386 and AT: Sound Blaster Pro' \
	'MENUDEFAULT=SB16, 5' \
	'[COMMON]' \
	'DEVICE=C:\DOS\HIMEM.SYS' \
	'DOS=HIGH' \
	'FILES=40' \
	'BUFFERS=20' \
	'[SB16]' \
	'[SBPRO]' \
	'[SB16CD]' \
	'DEVICE=C:\DOS\UDVD2.SYS /D:CDROM1' \
	'LASTDRIVE=Z' > "$out/CONFIG.SYS"
printf '%s\r\n' \
	'@ECHO OFF' \
	'PROMPT $P$G' \
	'PATH C:\DOS' \
	'SET TEMP=C:\DOS' \
	'SET BLASTER=A220 I5 D1 H5 T6' \
	'IF "%CONFIG%"=="SBPRO" SET BLASTER=A220 I5 D1 T4' \
	'C:\DOS\SBMIX M=15 F=15' \
	'IF "%CONFIG%"=="SB16CD" C:\DOS\MSCDEX.EXE /D:CDROM1 /L:D' \
	'C:\DOS\CTMOUSE.EXE' \
	'TYPE C:\GAMES.TXT' > "$out/AUTOEXEC.BAT"

# The user's games, if any: each directory in DOSGAMES as C:\GAMES\NAME
mkdir -p "$out/GAMES" "$out/DEMOS"
user_games=
if [ -d "$dosgames" ]; then
	for g in "$dosgames"/*/; do
		[ -d "$g" ] || continue
		n=$(basename "$g" | tr a-z A-Z)
		cp -r "$g" "$out/GAMES/$n"
		user_games="$user_games $n"
	done
fi

# System Shock: Classic, if SS1 has it (Steam's copy): both versions (SSHOCK,
# the floppy one; CDSHOCK, the CD one, its "CD" data read from the disk),
# English only
if [ -d "$ss1/SSHOCK" ]; then
	mkdir -p "$out/GAMES/SSHOCK"
	(cd "$ss1/SSHOCK" && cp -r CDSHOCK.EXE SSHOCK.EXE CYB.CFG README.SS INSTALL.EXE GEN SOUND DATA "$out/GAMES/SSHOCK/")
	chmod -R u+w "$out/GAMES"
	(cd "$out/GAMES/SSHOCK/DATA" && rm -f FRN* GER* LOFR* LOGE* SVFR* SVGE* MFDFRN.RES MFDGER.RES)
	sed -i 's/^cd_data_dir_path .*/cd_data_dir_path C:\\GAMES\\SSHOCK\\DATA\r/' "$out/GAMES/SSHOCK/CYB.CFG"
fi

# DOOM shareware 1.9: DEICE's archive is the two volumes joined (a zip);
# DEFAULT.CFG with the Sound Blaster for effects and music (OPL)
unzip -qo "$src/doom19s.zip" 'DOOMS_19.*' -d "$tmp"
cat "$tmp/DOOMS_19.1" "$tmp/DOOMS_19.2" > "$tmp/doom.zip"
unzip -qoj "$tmp/doom.zip" -d "$out/GAMES/DOOM"
printf '%s\n' 'snd_musicdevice 3' 'snd_sfxdevice 3' 'snd_sbport 544' \
	'snd_sbirq 5' 'snd_sbdma 1' 'snd_channels 8' 'use_mouse 1' > "$out/GAMES/DOOM/DEFAULT.CFG"

# Descent shareware 1.4: the installer's two ARJ volumes; the game and its
# setup bound to DOS/4GW as INSTALL does (DESCENT.BAT runs DCNTSHR.EXE)
mkdir -p "$out/GAMES/DESCENT" "$tmp/descent"
unzip -qo "$src/desc14sw.zip" -d "$tmp/descent"
(cd "$tmp/descent" && for v in DESCENT1.SOW DESCENT2.SOW; do
	7z x -y -bd -o"$out/GAMES/DESCENT" $v >/dev/null; done)
dosbox_run "$out/GAMES/DESCENT" -c "4gwbind 4gwpro.exe descent.ubn dcntshr.exe -q" \
	-c "4gwbind 4gwpro.exe setup.ubn setup.exe -q"
(cd "$out/GAMES/DESCENT" && test -f DCNTSHR.EXE && test -f SETUP.EXE &&
	rm DESCENT.UBN SETUP.UBN 4GWBIND.EXE)
unzip -qoj "$src/desc14sw.zip" LICENCE.TXT -d "$out/GAMES/DESCENT"

# Demos
demo() {
	dir=$1 zip=$2
	mkdir -p "$out/DEMOS/$dir"
	unzip -qoj "$src/$zip" -x 'scene.org*' -d "$out/DEMOS/$dir"
}
demo JUICE juice11.zip
demo 2NDREAL 2nd_real.zip
demo UNREAL unreal11.zip
demo CD2 cd2-trn.zip
demo HEARTQ heartq.zip
demo VERSES emf_vrs2.zip
demo STARS nooonstf.zip

# The menu: the known games when they are there, the user's others by name
{
	printf '\r\n'
	for n in $user_games; do
		case $n in
		ULTIMA7) printf ' C:\\GAMES\\ULTIMA7  ULTIMA7    Ultima VII: The Black Gate\r\n' ;;
		SERPENT) printf ' C:\\GAMES\\SERPENT  SERPENT    Ultima VII Part Two: Serpent Isle\r\n' ;;
		*) printf ' C:\\GAMES\\%s\r\n' "$n" ;;
		esac
	done
	if [ -d "$out/GAMES/SSHOCK" ]; then
		printf ' C:\\GAMES\\SSHOCK   CDSHOCK    System Shock (CD; SSHOCK: floppy version)\r\n'
	fi
} > "$out/GAMES.TXT"
printf '%s\r\n' \
	' C:\GAMES\DOOM     DOOM       DOOM shareware 1.9 (SETUP: settings)' \
	' C:\GAMES\DESCENT  DESCENT    Descent shareware 1.4 (SETUP first)' \
	' C:\DEMOS\JUICE    JUICE      Juice, Psychic Link 1995' \
	' C:\DEMOS\2NDREAL  SECOND     Second Reality, Future Crew 1993' \
	' C:\DEMOS\UNREAL   UNREAL     Unreal, Future Crew 1992' \
	' C:\DEMOS\CD2      CD2        Crystal Dream 2, Triton 1993' \
	' C:\DEMOS\HEARTQ   HEARTQ     Heartquake, Iguana 1994' \
	' C:\DEMOS\VERSES   VERSES     Verses, EMF 1994' \
	' C:\DEMOS\STARS    STARS      Stars: Wonders of the World, NoooN 1995' \
	'' >> "$out/GAMES.TXT"

rm -rf "$tmp"
