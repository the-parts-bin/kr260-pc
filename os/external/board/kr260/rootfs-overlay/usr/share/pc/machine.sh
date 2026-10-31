# Machines of the emulated PC, sourced by S80pl, S92pc and pc-machine.
#
# A machine is a profile, /usr/share/pc/machines/ID.conf or
# /data/pc/machines/ID.conf (which replaces the image's of the same ID), in
# shell syntax:
#   PC_NAME          what the menu shows
#   PC_BITSTREAM     the PL bitstream (empty: the image's own)
#   PC_ROMS          ROM images, FILE@ADDRESS ($R is /usr/share/pc)
#   PC_MACHINE_OPTS  pc-run options of the machine, e.g. its switches
#   PC_CMOS          yes: the machine has CMOS RAM (an AT), kept in
#                    /data/pc/cmos/ID.bin (pc-run --cmos)
#   PC_MEMORY        an AT's installed RAM in KB (pc-run --memory; the
#                    bitstreams have up to 16256); unset: all of it
#   PC_KEYBOARD      its keyboard's scancodes (pc-run --keyboard): xt, the
#                    83-key keyboard; set1, the 101-key one (E0h for the
#                    arrows and the rest of the extra keys); unset: set1 for
#                    an AT (PC_CMOS), xt otherwise
# The selected machine's ID is in /data/pc/machine (default: xt-cga).
# Each machine's hard disk is in /data/pc/disks/ID (an image path, or
# "none"; pc-disk use), else pc.conf's PC_HD0. Floppies and the monitor
# stay in /data/pc/pc.conf.

MACHINE_SEL=/data/pc/machine
MACHINE_DEFAULT=xt-cga

# The profile of machine $1
machine_conf() {
	for d in /data/pc/machines /usr/share/pc/machines; do
		if [ -f "$d/$1.conf" ]; then
			echo "$d/$1.conf"
			return 0
		fi
	done
	return 1
}

machine_ids() {
	for f in /usr/share/pc/machines/*.conf /data/pc/machines/*.conf; do
		[ -f "$f" ] || continue
		f=${f##*/}
		echo "${f%.conf}"
	done | sort -u
}

# Sets the PC_* variables of machine $1
machine_load() {
	R=/usr/share/pc
	PC_NAME=$1
	PC_BITSTREAM=
	PC_ROMS=
	PC_MACHINE_OPTS=
	PC_CMOS=
	PC_MEMORY=
	PC_KEYBOARD=
	. "$(machine_conf "$1")"
}

# After machine_load: prints the first of its files that is missing
machine_missing() {
	if [ -n "$PC_BITSTREAM" ] && [ ! -f "$PC_BITSTREAM" ]; then
		echo "$PC_BITSTREAM"
		return 0
	fi
	for r in $PC_ROMS; do
		if [ ! -f "${r%@*}" ]; then
			echo "${r%@*}"
			return 0
		fi
	done
	return 1
}

# The selected machine, or the default when it is unknown or incomplete
machine_selected() {
	id=$(cat "$MACHINE_SEL" 2>/dev/null)
	if [ -n "$id" ] && machine_conf "$id" >/dev/null &&
	   ! (machine_load "$id"; machine_missing >/dev/null); then
		echo "$id"
	else
		echo "$MACHINE_DEFAULT"
	fi
}

DISKS_DIR=/data/pc/disks

# The hard disk image of machine $1 (empty: none); PC_HD0 is pc.conf's
machine_hd0() {
	if [ -f "$DISKS_DIR/$1" ]; then
		d=$(cat "$DISKS_DIR/$1")
		[ "$d" = none ] || echo "$d"
	else
		echo "$PC_HD0"
	fi
}
