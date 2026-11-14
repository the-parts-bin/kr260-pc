# kr260-pc: the whole build from one place (README.md; docs/guide/build.md).
#
#   make fetch          third-party sources, pinned (scripts/fetch.sh)
#   make doctor         checks the host: tools, Vivado, disk, memory
#   make bitstreams     every machine in MACHINES, one after another, each with
#                       its known-good options, into core/out/bitstreams/
#   make bitstream-M    one machine (e.g. make bitstream-pci-voodoo)
#   make image          the SD card image with those bitstreams and the FreeDOS
#                       disks on its data partition: os/output/images/sdcard.img
#   make disks          the free disk images (FreeDOS) into tools/dosimg/out
#   make test           the quick tests: z486 on both CPUs, pc-run's unit
#                       tests, the third-party list up to date
#
# Vivado runs one build at a time on purpose: two at once need more than
# 64 GB of RAM. XILINX points at the Vivado installation (default
# ~/amd/2026.1, see core/Makefile).

MACHINES ?= xt xt-ega xt-vga xt-exact-cga xt-exact-ega at 386 486 pci pci-voodoo

# Each machine's build options (core/Makefile has what they mean); the names
# are those of the machine profiles in /usr/share/pc/machines
OPTS.xt           :=
OPTS.xt-ega       := EGA=1
OPTS.xt-vga       := VGA=1
OPTS.xt-exact-cga := EXACT=1
OPTS.xt-exact-ega := EXACT=1 EGA=1
OPTS.at           := MACHINE=at
OPTS.386          := MACHINE=386
OPTS.486          := MACHINE=486
OPTS.pci          := MACHINE=pci S3_MB=4
# (Congestion_SpreadLogic_high: at 89% of the LUTs its paths are mostly
# routing; Performance_ExplorePostRoutePhysOpt missed by 0.1-0.6 ns once
# z486 0045 and CD audio were in, this met timing at +0.057 ns)
OPTS.pci-voodoo   := MACHINE=pci-voodoo OSC_DIV=7 S3_MB=4 IMPL_STRATEGY=Congestion_SpreadLogic_high

BITS := core/out/bitstreams

# A machine is rebuilt when a source it may use changed since its bitstream
SRCS := $(shell git ls-files rtl machines core/rtl core/constraints core/scripts core/dts \
	scripts/patches 2>/dev/null) scripts/fetch.manifest

.PHONY: all fetch doctor bitstreams image disks test $(MACHINES:%=bitstream-%)

all: bitstreams image

fetch:
	scripts/fetch.sh

doctor:
	scripts/doctor.sh

bitstreams: $(MACHINES:%=$(BITS)/%.bin)

$(MACHINES:%=bitstream-%): bitstream-%: $(BITS)/%.bin

# (the core build is a single project: these must run one at a time)
.NOTPARALLEL:

$(BITS)/%.bin: $(SRCS)
	@test -n "$(filter $*,$(MACHINES))" || { echo "unknown machine $*"; exit 1; }
	$(MAKE) -C core $(OPTS.$*) bitstream
	mkdir -p $(BITS)
	cp core/out/core.bin $@

# (Buildroot copies a local package once: ask for the bitstreams and ROMs
# again each time)
image: $(MACHINES:%=$(BITS)/%.bin) disks
	$(MAKE) -C os pl-firmware-rebuild pc-roms-rebuild all

disks:
	$(MAKE) -C tools/dosimg freedos freedos-floppy

test:
	scripts/third_party.py --check
	$(MAKE) -C sw/pc-run test
	scripts/test-z486.sh
