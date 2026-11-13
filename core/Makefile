XILINX ?= $(HOME)/amd/2026.1
VIVADO := $(XILINX)/Vivado/bin/vivado -mode batch -nojournal -log build/vivado.log
XSDB   := $(XILINX)/Vivado/bin/xsdb

.PHONY: all project bitstream program reboot clean

all: bitstream

# IMPL_STRATEGY=...: see scripts/build.tcl.
# MACHINE=at: the AT with SPK286 and the VGA (docs/M4.md); MACHINE=386:
# the same board with z386 (docs/M5.md); MACHINE=486: with z486
# (docs/M6.md); MACHINE=pci: z486 on the PCI board with the S3 (docs/M7.md),
# MACHINE=pci-et: with the ET4000 instead (its ISA VGA until the S3);
# MACHINE=pci-voodoo: the S3 and the Voodoo Graphics; otherwise
# the XT: EXACT=1, the cycle-exact XT (docs/M2.md); EGA=1 or VGA=1: the EGA
# or the VGA in place of the CGA (docs/M3.md). P5=0: the PCI machines with a
# 486, not the Pentium-like z486 (MACHINE=486 is always a 486). OSC_DIV: the machine clock in
# multiples of 14.31818 MHz (4; the AT machines take 5, 71.6 MHz). S3_MB: the
# S3's memory, 4 past the UltraRAM's in DDR (MACHINE=pci, pci-voodoo), or 1.
# Changing any (IMPL_STRATEGY too) recreates the project.
MACHINE ?= xt
OSC_DIV ?= 4
S3_MB ?= 4
EXACT ?= 0
EGA ?= 0
VGA ?= 0
P5 ?= 1
IMPL_STRATEGY ?=
CFG := build/.cfg-$(MACHINE)-exact$(EXACT)-ega$(EGA)-vga$(VGA)-osc$(OSC_DIV)-s3$(S3_MB)-p5$(P5)-impl$(or $(IMPL_STRATEGY),default)
$(CFG):
	rm -f build/.cfg-* build/.exact-*
	mkdir -p build
	touch $@

ifeq ($(EXACT),1)
UCODE_FILES := ../sim/out/ucode/cpu8088_ucode.mem ../sim/out/ucode/cpu8088_translation.svh
$(UCODE_FILES):
	$(MAKE) -C ../sim ucode
endif

# (the project lists the sources: made again when a fetched file list changes)
build/core.xpr: scripts/create_project.tcl $(CFG) $(UCODE_FILES) $(wildcard ../cache/z486/boards/common/rtl_sources.f)
	mkdir -p build
	PC_AT=$(if $(filter at 386 486 pci pci-et pci-voodoo,$(MACHINE)),1,0) PC_386=$(if $(filter 386,$(MACHINE)),1,0) PC_486=$(if $(filter 486 pci pci-et pci-voodoo,$(MACHINE)),1,0) PC_PCI=$(if $(filter pci pci-et pci-voodoo,$(MACHINE)),1,0) PC_NO_P5=$(if $(filter 0,$(P5)),1,0) PC_PCI_ET=$(if $(filter pci-et,$(MACHINE)),1,0) PC_VOODOO=$(if $(filter pci-voodoo,$(MACHINE)),1,0) PC_S3_BIG=$(if $(and $(filter pci pci-voodoo,$(MACHINE)),$(filter 4,$(S3_MB))),1,0) PC_EXACT_CPU=$(EXACT) PC_EGA=$(EGA) PC_VGA=$(VGA) PC_OSC_DIV=$(OSC_DIV) \
		$(VIVADO) -source $<

project: build/core.xpr

RTL := $(wildcard rtl/*.v rtl/*.sv) $(wildcard ../rtl/*/*.sv ../rtl/*/*/*.sv ../rtl/*/*/*.svh ../machines/*/*.sv) \
	$(wildcard ../cache/z386/*.sv ../cache/z486/*.sv ../cache/z486/x87/*.sv ../cache/z486/*.hex) \
	$(wildcard ../cache/zsst/*.sv ../cache/zsst/*/*.sv) \
	$(wildcard ../cache/pcxt/rtl/KFPC-XT/HDL/*/HDL/*.sv ../cache/pcxt/rtl/KFPC-XT/HDL/*/HDL/*.svh \
		../cache/pcxt/rtl/KFPC-XT/HDL/*.sv ../cache/pcxt/rtl/8088/*.sv ../cache/pcxt/rtl/8088/*.mem \
		../cache/pcxt/rtl/8088/wrappers/*.sv ../cache/pcxt/rtl/common/*.v ../cache/pcxt/rtl/common/*.sv) \
	$(wildcard ../cache/spk286/rtl/*.sv ../cache/spk286/rtl/*.svh ../cache/jtopl/hdl/*.v \
		../cache/ao486/rtl/soc/sound/opl3/*.v ../cache/ao486/rtl/soc/sound/opl3/*.sv \
		../cache/z486_xl/platform/kv260/rtl/zsst/*.sv ../cache/z486_xl/platform/kv260/rtl/zsst/*.v)

out/core.bit: build/core.xpr $(RTL) constraints/kr260.xdc constraints/timing_impl.xdc scripts/build.tcl
	$(VIVADO) -source scripts/build.tcl

bitstream: out/core.bit

program: out/core.bit
	$(XSDB) scripts/program.tcl

reboot:
	$(XSDB) scripts/reboot.tcl

clean:
	rm -rf build out .Xil
