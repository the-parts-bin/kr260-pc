XILINX ?= $(HOME)/amd/2026.1
VIVADO := $(XILINX)/Vivado/bin/vivado -mode batch -nojournal -log build/vivado.log
XSDB   := $(XILINX)/Vivado/bin/xsdb

.PHONY: all project bitstream program reboot clean

all: bitstream

# EXACT=1: the cycle-exact XT (docs/M2.md); changing it recreates the project
EXACT ?= 0
build/.exact-$(EXACT):
	rm -f build/.exact-*
	mkdir -p build
	touch $@

ifeq ($(EXACT),1)
UCODE_FILES := ../sim/out/ucode/cpu8088_ucode.mem
$(UCODE_FILES):
	$(MAKE) -C ../sim ucode
endif

build/core.xpr: scripts/create_project.tcl build/.exact-$(EXACT) $(UCODE_FILES)
	mkdir -p build
	PC_EXACT_CPU=$(EXACT) $(VIVADO) -source $<

project: build/core.xpr

RTL := $(wildcard rtl/*.v rtl/*.sv) $(wildcard ../rtl/*/*.sv ../rtl/*/*/*.sv ../rtl/*/*/*.svh ../machines/*/*.sv)

out/core.bit: build/core.xpr $(RTL) constraints/kr260.xdc constraints/timing_impl.xdc scripts/build.tcl
	$(VIVADO) -source scripts/build.tcl

bitstream: out/core.bit

program: out/core.bit
	$(XSDB) scripts/program.tcl

reboot:
	$(XSDB) scripts/reboot.tcl

clean:
	rm -rf build out .Xil
