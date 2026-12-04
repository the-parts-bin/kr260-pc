# Verilator simulations.
#
# The machine testbenches (xt/tb_xt.cpp, behind xt/tb_xt.sv or at/tb_at.sv)
# take --save MS FILE / --restore FILE (snapshots: start a test after the
# POST, snap/ is for them), --trace N@MS (bus cycles from MS on), --mouse MS
# (serial mouse movement) and print port E9h lines ("e9: ...").
#
#   make serial      the COM port (rtl/serial/uart8250.sv) and the serial mouse
#   make sb          the Sound Blaster Pro and 16 (rtl/audio/sb_pro.sv)
#   make net         the NE2000 (rtl/io/ne2000.sv) on pc-run's looped-back wire
#   make pnp         ISA Plug and Play (rtl/io/isapnp.sv) with pc-run's cards
#   make l2          the second-level cache (rtl/mem/l2_cache.sv), random accesses
#   make shell       platform shell: test card -> capture -> DDR -> scanout,
#                    with the shell's own test card (out/shell/tc) and with
#                    an external raster in another clock domain
#                    (out/shell/ext), and that interlaced, woven by the
#                    capture (out/shell/ilace); writes PNGs of the DP output
#                    frames and the frame buffers
#   make cpu8088 [OPS="00 01 ..."] [N=200]
#                    SingleStepTests 8088 suite on MCL86 (register level),
#                    N tests per opcode (all opcodes if OPS is not given)
#   make xt [MS=2000] [XTFLAGS=--warm] [HD=disk.img]
#                    XT machine with GLaBIOS and the XTIDE Universal BIOS,
#                    booting HD (default: a boot sector that prints a line);
#                    video frames in out/xt (--warm skips the memory test)
#   make xt-freedos [FD_MS=20000]
#                    the same with a FreeDOS disk (tools/dosimg)
#   make xt-freedos-floppy [FD_MS=20000]
#                    FreeDOS from a 360K floppy (controller and DMA)
#   make composite   CGA composite decoder against its reference model
#   make ega [EGA_FLAGS="--seed 2 --batches 500"]
#                    the EGA's CPU side (rtl/video/ega) against MartyPC's EGA
#                    and 86Box's memory mapping: random register and memory
#                    operations (docs/M3.md)
#   make vga [VGA_FLAGS="--seed 2"]
#                    the VGA's CPU side (rtl/video/ega, VGA=1) against 86Box's
#                    VGA memory paths, its registers and DAC
#   make vga-display the VGA's picture against MartyPC's in modes 13h, 12h and
#                    3 (out/vga)
#   make et-display the ET4000's picture in the Tseng BIOS's SVGA modes (640x480
#                    and 800x600 256 colours, 800x600 High Color, 1024x768
#                    interlaced) dot for dot, idle and under CPU accesses
#   make ega-display the EGA's picture against MartyPC's in modes 10h, 0Dh,
#                    4 and 3
#   make xt-ega      the XT machine with the EGA (HAS_EGA): GLaBIOS runs a test
#                    ROM at C0000 (ega/egatest.asm) that draws through the
#                    EGA's write and read modes (out/xte)
#   make at-test     the AT machine (machines/at, SPK286) runs a test ROM
#                    (at/attest.asm): RAM, byte lanes, stack and interrupts,
#                    286 instructions, protected mode; POST 55 when all pass
#   make at-sb       the same machine with the SB16 runs at/sbtest.asm: the
#                    card as DOOM's DMX drives it
#   make at-dos [AT_MS=20000]
#                    the AT with GLaBIOS (an XT BIOS, until an AT one), the
#                    Bochs VGABIOS, the XTIDE BIOS, FreeDOS on the disk
#                    (out/atd; tb_xt.cpp with the AT behind tb_at.sv)
#   make sst286-timing [SST286_N=200]
#                    SPK286's profiled variant (Intel's instruction clocks)
#                    on SingleStepTests 80286: its clocks per instruction
#                    against the hardware's, per opcode (out/sst286_timing.txt)
#   make z386-l1diff [L1DIFF_CYCLES=2000000]
#                    our z386 L1 caches (rtl/cpu/z386, RAM arrays Vivado
#                    infers) against upstream's on the same random traffic,
#                    every output compared on every clock (z386/tb_l1_diff.sv)
#   make pit-cwread  KF8253 (the AT-class PIT): a read after a control word
#                    keeps the count; new counts still load (pit/)
#   make z386-netlist
#                    z386's microcode ROM and decoder as Vivado synthesises
#                    them for the K26 against their RTL (needs Vivado): every
#                    microcode address; a random instruction stream through
#                    the decoder (z386/tb_ucode_diff.sv, tb_decoder_diff.sv)
#   make at386 [AT386_MS=20000] [AT_BIOS=...]
#                    the AT board with z386 (CPU=386, docs/M5.md): the IBM
#                    5170 BIOS (roms/pc, user-supplied), the Bochs VGABIOS
#                    (out/at386)
#   make at486 [AT486_MS=20000] [AT486_BIOS=...] [AT486_ARGS="--hd IMG ..."]
#                    the AT board with z486 (CPU=486, docs/M6.md): the
#                    Phoenix BIOS, the XTIDE BIOS, the Bochs VGABIOS
#                    (out/at486)
#   make xt-vga [VGA_MS=12000]
#                    the XT with the VGA (HAS_VGA) and the Bochs VGABIOS
#                    (LGPL, from MartyPC), booting FreeDOS (out/xtv)
#                    (out/ega: rtl_*.ppm, marty_*.ppm)
#   make sst-xtce [SST_OPS="00 01 ..."] [SST_N=200]
#                    SingleStepTests 8088 (MOO) on XTCE-Blue, the M2 golden
#                    model, every bus cycle compared
#   make ucode       the 8088 microcode ROMs for the RTL core (out/ucode)
#   make i8088 [SST_OPS=...] [SST_N=...] [I8088FLAGS=-d]
#                    the RTL cycle-exact 8088 on the same tests (-d: diff
#                    against XTCE-Blue's core at the first failure)
#   make i8088-netlist [SST_N=...]
#                    the same tests on the 8088 as Vivado synthesises it for
#                    the board (the core project, EXACT=1; needs Vivado):
#                    catches synthesis that differs from the RTL
#   make i8088-xt [LOCK_CYCLES=20000000]
#                    the RTL 8088 in lockstep with XTCE-Blue's core in its XT
#                    (BIOS POST and on: interrupts, DMA refresh, waits)

ROOT     := ..
VERILATOR ?= verilator
# The C++ of the models: Verilator's default is -Os (the exact XT runs 27%
# faster with this)
VOPT     ?= -MAKEFLAGS "OPT_FAST=-O2\ -march=native OPT_GLOBAL=-O2\ -march=native"
VFLAGS   := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
            -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
            -Wno-PINCONNECTEMPTY $(VOPT)

# The machine testbenches (xt/tb_xt.cpp) can save and restore snapshots
# (--save MS FILE, --restore FILE); not the lockstep build
TB_SNAP  := --savable -CFLAGS -DVM_SAVABLE_SNAPSHOTS

SHELL_RTL := $(ROOT)/rtl/common/cdc.sv \
             $(ROOT)/rtl/video/monitor/vmon_pkg.sv \
             $(ROOT)/rtl/video/monitor/vmon_capture.sv \
             $(ROOT)/rtl/video/monitor/vmon_scanout.sv \
             $(ROOT)/rtl/video/monitor/raster_cdc.sv \
             $(ROOT)/rtl/common/async_fifo.sv \
             $(ROOT)/rtl/io/host_chan.sv \
             $(ROOT)/rtl/io/blk_mailbox.sv \
             $(ROOT)/rtl/audio/dp_audio_out.sv \
             $(ROOT)/rtl/video/testcard/testcard.sv \
             $(ROOT)/core/rtl/shell_regs.sv \
             $(ROOT)/core/rtl/pc_shell.v $(ROOT)/rtl/mem/ddr_port.sv \
             $(ROOT)/core/rtl/video_pattern.v \
             shell/sim_prims.v shell/blk_tester.sv shell/tb_shell.sv

CACHE    ?= $(or $(PC_CACHE),$(abspath $(ROOT)/cache))
PCXT     := $(CACHE)/pcxt/rtl
MCL86    := $(addprefix $(PCXT)/8088/,mcl86_adder.sv mcl86_ucode.sv mcl86_eu_core.sv \
            mcl86_biu_max.sv wrappers/i8088.sv)

.PHONY: voodoo-w voodoo-up voodoo-card s3-mirror s3-vio pic-mask mem-perf et-display serial sb net pnp l2 at-test at-sb at-dos at386 at486 pci sst286-timing z386-l1diff pit-cwread x87p5-pipe z386-netlist i8088-netlist shell composite ega vga vga-display xt-vga ega-display xt-ega sst-xtce ucode i8088 i8088-xt xt-lockstep cpu8088 xt xt-freedos xt-freedos-floppy clean

obj/shell/Vtb_shell: $(SHELL_RTL) shell/tb_shell.cpp
	mkdir -p obj/shell
	$(VERILATOR) $(VFLAGS) --top-module tb_shell -Mdir obj/shell \
		$(SHELL_RTL) shell/tb_shell.cpp -o Vtb_shell

shell: obj/shell/Vtb_shell
	for t in tc ext ilace; do \
		mkdir -p out/shell/$$t && obj/shell/Vtb_shell $$t $$([ $$t = ilace ] && echo 10 || echo 4) out/shell/$$t || exit 1; \
		for f in out/shell/$$t/*.ppm; do convert "$$f" "$${f%.ppm}.png" && rm "$$f"; done; \
	done

# CGA composite decoder against its reference model (scripts/cga_composite.py)
COMPOSITE_RTL := ../rtl/video/cga/cga_composite.sv ../rtl/video/cga/cga_composite_tables.svh

obj/cga/Vtb_composite: $(COMPOSITE_RTL) cga/tb_composite.sv
	mkdir -p obj/cga
	$(VERILATOR) --binary --timing -j 0 -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -I../rtl/video/cga \
		--top-module tb_composite -Mdir obj/cga cga/tb_composite.sv ../rtl/video/cga/cga_composite.sv \
		-o Vtb_composite

composite: obj/cga/Vtb_composite
	cd obj/cga && python3 -I ../../cga/check_composite.py Vtb_composite

# MartyPC (the M3 golden model) through a C interface (sim/marty), built
# with MartyPC's Cargo.lock
MARTY_LIB := obj/marty/release/libmarty_shim.a

$(MARTY_LIB): marty/Cargo.toml marty/src/lib.rs
	$(ROOT)/scripts/fetch.sh martypc
	cp $(CACHE)/martypc/Cargo.lock marty/Cargo.lock
	cd marty && CARGO_TARGET_DIR=$(abspath obj/marty) cargo build --release

obj/ega/Vega: $(ROOT)/rtl/video/ega/ega.sv ega/tb_ega.cpp $(MARTY_LIB)
	mkdir -p obj/ega
	$(VERILATOR) $(VFLAGS) --top-module ega -Mdir obj/ega $(ROOT)/rtl/video/ega/ega.sv \
		ega/tb_ega.cpp $(abspath $(MARTY_LIB)) -LDFLAGS "-lbz2 -lpthread -ldl -lm" -o Vega

# The COM port and the serial mouse (rtl/serial)
SERIAL_RTL := $(ROOT)/rtl/serial/uart8250.sv $(ROOT)/rtl/serial/serial_mouse.sv
obj/serial/Vtb_serial: $(SERIAL_RTL) serial/tb_serial.sv serial/tb_serial.cpp
	mkdir -p obj/serial
	$(VERILATOR) $(VFLAGS) --top-module tb_serial -Mdir obj/serial $(SERIAL_RTL) \
		serial/tb_serial.sv serial/tb_serial.cpp -o Vtb_serial

serial: obj/serial/Vtb_serial
	obj/serial/Vtb_serial

# The Sound Blaster Pro (rtl/audio/sb_pro.sv)
SB_RTL := $(ROOT)/rtl/audio/sb_pro.sv
obj/sb/Vtb_sb: $(SB_RTL) sb/tb_sb.sv sb/tb_sb.cpp
	mkdir -p obj/sb
	$(VERILATOR) $(VFLAGS) --top-module tb_sb -Mdir obj/sb $(SB_RTL) \
		sb/tb_sb.sv sb/tb_sb.cpp -o Vtb_sb
# (the SB16: the same, its expectations)
obj/sb16/Vtb_sb: $(SB_RTL) sb/tb_sb.sv sb/tb_sb.cpp
	mkdir -p obj/sb16
	$(VERILATOR) $(VFLAGS) --top-module tb_sb -GSB16=1 -CFLAGS -DTB_SB16 -Mdir obj/sb16 $(SB_RTL) \
		sb/tb_sb.sv sb/tb_sb.cpp -o Vtb_sb

sb: obj/sb/Vtb_sb obj/sb16/Vtb_sb
	obj/sb/Vtb_sb
	obj/sb16/Vtb_sb

# The NE2000 (rtl/io/ne2000.sv), its wire pc-run's NetService
obj/net/Vne2000: $(ROOT)/rtl/io/ne2000.sv net/tb_ne2000.cpp $(ROOT)/sw/pc-run/net.cpp $(ROOT)/sw/pc-run/net.h
	mkdir -p obj/net
	$(VERILATOR) $(VFLAGS) --top-module ne2000 -Mdir obj/net -CFLAGS "-std=c++17 -I$(abspath $(ROOT)/sw/pc-run)" \
		$(ROOT)/rtl/io/ne2000.sv net/tb_ne2000.cpp $(abspath $(ROOT)/sw/pc-run/net.cpp) -o Vne2000

net: obj/net/Vne2000
	obj/net/Vne2000

# ISA Plug and Play (rtl/io/isapnp.sv) with the cards pc-run describes
obj/pnp/Visapnp: $(ROOT)/rtl/io/isapnp.sv pnp/tb_isapnp.cpp $(ROOT)/sw/pc-run/isapnp.cpp $(ROOT)/sw/pc-run/isapnp.h
	mkdir -p obj/pnp
	$(VERILATOR) $(VFLAGS) --top-module isapnp -Mdir obj/pnp -CFLAGS "-std=c++17 -I$(abspath $(ROOT)/sw/pc-run)" \
		$(ROOT)/rtl/io/isapnp.sv pnp/tb_isapnp.cpp $(abspath $(ROOT)/sw/pc-run/isapnp.cpp) -o Visapnp

pnp: obj/pnp/Visapnp
	obj/pnp/Visapnp

# The second-level cache (rtl/mem/l2_cache.sv), small (16 sets) for conflicts
obj/l2/Vl2_cache: $(ROOT)/rtl/mem/l2_cache.sv l2/tb_l2.cpp
	mkdir -p obj/l2
	$(VERILATOR) $(VFLAGS) --top-module l2_cache -GSETS=16 -Mdir obj/l2 \
		$(ROOT)/rtl/mem/l2_cache.sv l2/tb_l2.cpp -o Vl2_cache

l2: obj/l2/Vl2_cache obj/l2u/Vl2_cache
	obj/l2/Vl2_cache
	obj/l2u/Vl2_cache

# ... and as the Pentium-like machines have it: the data in UltraRAM, a
# register more, the victim buffer
obj/l2u/Vl2_cache: $(ROOT)/rtl/mem/l2_cache.sv l2/tb_l2.cpp
	mkdir -p obj/l2u
	$(VERILATOR) $(VFLAGS) --top-module l2_cache -GSETS=16 -GULTRA=1 -GVICTIM=1 -CFLAGS -DHIT_CLOCKS=3 -Mdir obj/l2u \
		$(ROOT)/rtl/mem/l2_cache.sv l2/tb_l2.cpp -o Vl2_cache

ega: obj/ega/Vega
	obj/ega/Vega $(EGA_FLAGS)

obj/vga/Vega: $(ROOT)/rtl/video/ega/ega.sv ega/tb_vga.cpp
	mkdir -p obj/vga
	$(VERILATOR) $(VFLAGS) -GVGA=1 --top-module ega -Mdir obj/vga $(ROOT)/rtl/video/ega/ega.sv \
		ega/tb_vga.cpp -o Vega

vga: obj/vga/Vega
	obj/vga/Vega $(VGA_FLAGS)

obj/vgad/Vega: $(ROOT)/rtl/video/ega/ega.sv ega/tb_vga_disp.cpp $(MARTY_LIB)
	mkdir -p obj/vgad
	$(VERILATOR) $(VFLAGS) -GVGA=1 --top-module ega -Mdir obj/vgad $(ROOT)/rtl/video/ega/ega.sv \
		ega/tb_vga_disp.cpp $(abspath $(MARTY_LIB)) -LDFLAGS "-lbz2 -lpthread -ldl -lm" -o Vega

vga-display: obj/vgad/Vega $(FONT)
	mkdir -p out/vga
	obj/vgad/Vega --mode 13 --out out/vga
	obj/vgad/Vega --mode 12 --out out/vga
	obj/vgad/Vega --mode 3 --font $(FONT) --out out/vga

obj/etd/Vega: $(ROOT)/rtl/video/ega/ega.sv ega/tb_et_disp.cpp
	mkdir -p obj/etd
	$(VERILATOR) $(VFLAGS) -GVGA=1 -GET4000=1 --top-module ega -Mdir obj/etd $(ROOT)/rtl/video/ega/ega.sv \
		ega/tb_et_disp.cpp -o Vega

et-display: obj/etd/Vega
	mkdir -p out/et
	for m in 2e 30 30hi 38; do obj/etd/Vega --mode $$m --out out/et || exit 1; done

obj/egad/Vega: $(ROOT)/rtl/video/ega/ega.sv ega/tb_ega_disp.cpp $(MARTY_LIB)
	mkdir -p obj/egad
	$(VERILATOR) $(VFLAGS) --top-module ega -Mdir obj/egad $(ROOT)/rtl/video/ega/ega.sv \
		ega/tb_ega_disp.cpp $(abspath $(MARTY_LIB)) -LDFLAGS "-lbz2 -lpthread -ldl -lm" -o Vega

ega-display: obj/egad/Vega $(FONT)
	mkdir -p out/ega
	obj/egad/Vega --mode 10 --out out/ega
	obj/egad/Vega --mode d --out out/ega
	obj/egad/Vega --mode 4 --out out/ega
	obj/egad/Vega --mode 3 --font $(FONT) --out out/ega

# XTCE-Blue's cycle-exact 8088 (the M2 golden model) on SingleStepTests in
# their MOO format, every bus cycle compared:  make sst-xtce [SST_N=100]
XTCEB    := $(CACHE)/xtceblue/src
SST_MOO  := $(CACHE)/singlestep/8088_moo
SST_N    ?= 0
SST_OPS  ?= 00 01 88 89 8A A4 AA E8 F6.6 F7.7

$(XTCEB)/core/interpreted_808X/Cpu.h:
	$(ROOT)/scripts/fetch.sh xtceblue

obj/xtce/sst_xtce: xtce/sst_xtce.cpp $(XTCEB)/core/interpreted_808X/Cpu.h
	mkdir -p obj/xtce
	$(CXX) -std=c++23 -O2 -w -DMOO_USE_ZLIB -Ixtce/shim -I$(XTCEB)/.. -I$(XTCEB) -I$(XTCEB)/core -I$(XTCEB)/frontend \
		-I$(XTCEB)/moo -o $@ xtce/sst_xtce.cpp $(XTCEB)/frontend/TestRunner.cpp \
		$(XTCEB)/core/Logger.cpp $(XTCEB)/core/CycleLogMicrocode.cpp \
		$(XTCEB)/core/generated_808X/microcode_tables.cpp \
		$(XTCEB)/core/generated_VX0/GeneratedCpu.cpp $(XTCEB)/core/generated_VX0/microcode_tables.cpp -lz

# The 8088 microcode ROMs as XTCE-Blue decodes them, for the RTL core
# ($readmemh files; Intel's ROM contents, so generated, never committed)
UCODE_MEM := out/ucode/cpu8088_ucode.mem
# ... and the translation ROM as a function (Vivado gets it wrong as a
# $readmemh array, see rtl/cpu/cpu8088)
UCODE    := $(UCODE_MEM) out/ucode/cpu8088_translation.svh
# The RTL 8088 for Verilator, with its generated include
CPU8088_SRC := -I$(abspath out/ucode) $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv

obj/xtce/ucode_dump: xtce/ucode_dump.cpp $(XTCEB)/core/interpreted_808X/Cpu.h
	mkdir -p obj/xtce
	$(CXX) -std=c++23 -O1 -w -Ixtce/shim -I$(XTCEB)/.. -I$(XTCEB) -I$(XTCEB)/core -o $@ \
		xtce/ucode_dump.cpp $(XTCEB)/core/Logger.cpp $(XTCEB)/core/CycleLogMicrocode.cpp \
		$(XTCEB)/core/generated_808X/microcode_tables.cpp

$(UCODE_MEM): obj/xtce/ucode_dump
	mkdir -p out/ucode
	obj/xtce/ucode_dump out/ucode

out/ucode/cpu8088_translation.svh: $(UCODE_MEM) $(ROOT)/scripts/mkromfn.py
	python3 -I $(ROOT)/scripts/mkromfn.py rom_translation 8 16 out/ucode/cpu8088_translation.mem $@

ucode: $(UCODE)

# The RTL 8088 (rtl/cpu/cpu8088) on the same tests, cycle by cycle:
#   make i8088 [SST_OPS="00 01 ..."] [SST_N=200] [I8088FLAGS=-d]
I8088_INC := -I$(XTCEB)/.. -I$(XTCEB) -I$(XTCEB)/core -I$(XTCEB)/frontend -I$(XTCEB)/moo \
	-I$(abspath xtce/shim)

obj/cpu8088x/Vcpu8088: $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv cpu8088x/tb_i8088.cpp $(UCODE)
	mkdir -p obj/cpu8088x
	$(VERILATOR) --cc --exe --build -j 0 -O3 -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND \
		-GUCODE_DIR='"$(abspath out/ucode)"' --top-module cpu8088 -Mdir obj/cpu8088x \
		-CFLAGS "-std=c++23 -O2 -w -DMOO_USE_ZLIB $(I8088_INC)" -LDFLAGS "-lz" \
		$(CPU8088_SRC) cpu8088x/tb_i8088.cpp \
		$(XTCEB)/core/Logger.cpp $(XTCEB)/core/CycleLogMicrocode.cpp \
		$(XTCEB)/core/generated_808X/microcode_tables.cpp -o Vcpu8088

# Lockstep against XTCE-Blue's core in XTCE-Blue's XT (BIOS, PIT, PIC, DMA,
# CGA):  make i8088-xt [LOCK_CYCLES=20000000]
LOCK_CYCLES ?= 20000000

obj/cpu8088x_xt/Vcpu8088_xt: $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv cpu8088x/lockstep_xt.cpp $(UCODE)
	mkdir -p obj/cpu8088x_xt
	$(VERILATOR) --cc --exe --build -j 0 -O3 -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND \
		-GUCODE_DIR='"$(abspath out/ucode)"' --top-module cpu8088 -Mdir obj/cpu8088x_xt \
		-CFLAGS "-std=c++23 -O2 -w $(I8088_INC)" \
		$(CPU8088_SRC) cpu8088x/lockstep_xt.cpp \
		$(XTCEB)/core/Logger.cpp $(XTCEB)/core/CycleLogMicrocode.cpp $(XTCEB)/core/Cga.cpp \
		$(XTCEB)/core/Crtc.cpp $(XTCEB)/core/generated_808X/microcode_tables.cpp -o Vcpu8088_xt

i8088-xt: obj/cpu8088x_xt/Vcpu8088_xt
	obj/cpu8088x_xt/Vcpu8088_xt -c $(LOCK_CYCLES)

i8088: obj/cpu8088x/Vcpu8088
	python3 -I cpu/singlestep.py fetch 8088_moo $(SST_OPS)
	obj/cpu8088x/Vcpu8088 -n $(SST_N) $(I8088FLAGS) $(addprefix $(SST_MOO)/,$(addsuffix .MOO.gz,$(SST_OPS)))

# The synthesised 8088: Vivado's netlist (out of context, as in the board's
# build) with minimal primitive models (netlist/prims), behind the RTL's
# interface (netlist/mkwrap.py)
XILINX ?= $(HOME)/amd/2026.1
obj/cpunet/cpu8088_net.v: $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv $(UCODE) netlist/synth_cpu.tcl
	mkdir -p obj/cpunet
	$(MAKE) -C $(ROOT)/core project EXACT=1
	$(XILINX)/Vivado/bin/vivado -mode batch -nojournal -log obj/cpunet/vivado.log \
		-source netlist/synth_cpu.tcl -tclargs $(abspath $@)

obj/cpunet/v/Vcpu8088: obj/cpunet/cpu8088_net.v netlist/mkwrap.py $(wildcard netlist/prims/*.v) cpu8088x/tb_i8088.cpp
	python3 -I netlist/mkwrap.py cpu8088 $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv $< \
		obj/cpunet/cpu8088_net_r.v obj/cpunet/cpu8088_wrap.sv
	$(VERILATOR) --cc --exe --build -j 0 -O3 --no-timing -Wno-fatal -Wno-lint -Wno-style \
		-Wno-MULTIDRIVEN -Wno-UNOPTFLAT --top-module cpu8088 -Mdir obj/cpunet/v \
		-MAKEFLAGS "OPT_FAST=-O1 OPT_GLOBAL=-O1" \
		-CFLAGS "-std=c++23 -O2 -w -DMOO_USE_ZLIB $(I8088_INC)" -LDFLAGS "-lz" \
		obj/cpunet/cpu8088_wrap.sv obj/cpunet/cpu8088_net_r.v $(wildcard netlist/prims/*.v) \
		cpu8088x/tb_i8088.cpp $(XTCEB)/core/Logger.cpp $(XTCEB)/core/CycleLogMicrocode.cpp \
		$(XTCEB)/core/generated_808X/microcode_tables.cpp -o Vcpu8088

i8088-netlist: obj/cpunet/v/Vcpu8088
	python3 -I cpu/singlestep.py fetch 8088_moo $(SST_OPS)
	obj/cpunet/v/Vcpu8088 -n $(SST_N) $(I8088FLAGS) $(addprefix $(SST_MOO)/,$(addsuffix .MOO.gz,$(SST_OPS)))

sst-xtce: obj/xtce/sst_xtce
	python3 -I cpu/singlestep.py fetch 8088_moo $(SST_OPS)
	obj/xtce/sst_xtce -n $(SST_N) $(addprefix $(SST_MOO)/,$(addsuffix .MOO.gz,$(SST_OPS)))

clean:
	rm -rf obj out

# CPU harness. MCL86 comes from the fetch cache (scripts/fetch.sh); its
# microcode file is read from the working directory.
$(MCL86):
	$(ROOT)/scripts/fetch.sh pcxt

obj/mcl86/Vtb_mcl86: $(MCL86) cpu/tb_mcl86.sv cpu/tb_cpu.cpp
	mkdir -p obj/mcl86
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		--top-module tb_mcl86 -Mdir obj/mcl86 $(MCL86) cpu/tb_mcl86.sv cpu/tb_cpu.cpp \
		-o Vtb_mcl86
	cp $(PCXT)/8088/mcl86_ucode.mem obj/mcl86/

N   ?= 200
OPS ?= $(shell python3 -I cpu/singlestep.py list 8088)

cpu8088: obj/mcl86/Vtb_mcl86
	mkdir -p out/cpu8088
	@pass=0; fail=0; for op in $(OPS); do \
		python3 -I cpu/singlestep.py convert 8088 $$op out/cpu8088/$$op.sst -n $(N) 2>/dev/null || continue; \
		if (cd obj/mcl86 && ./Vtb_mcl86 ../../out/cpu8088/$$op.sst) > out/cpu8088/$$op.log 2>&1; \
		then pass=$$((pass+1)); else fail=$$((fail+1)); echo "$$op: $$(tail -1 out/cpu8088/$$op.log)"; fi; \
	done; echo "opcodes passed: $$pass, failed: $$fail"

# XT machine (machines/xt)
KF       := $(PCXT)/KFPC-XT/HDL
XT_RTL   := $(MCL86) \
            $(wildcard $(KF)/KF8259/HDL/*.svh) $(filter-out %_inst.sv,$(wildcard $(KF)/KF8259/HDL/*.sv)) \
            $(filter-out %_inst.sv,$(wildcard $(KF)/KF8253/HDL/*.sv)) \
            $(filter-out %_inst.sv,$(wildcard $(KF)/KF8255/HDL/*.sv)) \
            $(filter-out %_inst.sv,$(wildcard $(KF)/KF8237/HDL/*.sv)) \
            $(ROOT)/rtl/video/cga/crtc6845.sv $(ROOT)/rtl/video/cga/cga.sv \
            $(ROOT)/rtl/video/cga/cga_composite.sv $(ROOT)/rtl/video/cga/cgax.sv $(ROOT)/rtl/video/cga/cga_composite_tables.svh \
            $(ROOT)/rtl/video/mda/mda.sv $(ROOT)/rtl/video/ega/ega.sv \
            $(ROOT)/rtl/chipset/xt/xt_kbd.sv $(ROOT)/rtl/chipset/xt/pit8253x.sv \
            $(ROOT)/rtl/chipset/xt/xt_dma.sv $(ROOT)/rtl/chipset/xt/xt_ppi.sv \
            $(ROOT)/rtl/chipset/xt/pic8259x.sv $(ROOT)/rtl/chipset/xt/xt_kbdx.sv \
            $(ROOT)/rtl/storage/ata_disk.sv $(ROOT)/rtl/storage/xtide.sv \
            $(ROOT)/rtl/storage/fdc_bridge.sv $(ROOT)/rtl/io/blk_arb.sv \
            $(ROOT)/rtl/storage/floppy.v $(PCXT)/common/simple_fifo.v \
            $(ROOT)/rtl/serial/uart8250.sv $(ROOT)/rtl/serial/serial_mouse.sv \
            $(ROOT)/rtl/common/cdc.sv $(ROOT)/rtl/common/byte_ram.sv $(ROOT)/rtl/io/blk_mailbox.sv \
            $(ROOT)/rtl/audio/pcm_sampler.sv $(wildcard $(CACHE)/jtopl/hdl/*.v) \
            $(ROOT)/machines/xt/xt_machine.sv xt/tb_xt.sv
XT_INC   := -I$(ROOT)/rtl/video/cga -I$(KF)/KF8259/HDL -I$(KF)/KF8253/HDL -I$(KF)/KF8255/HDL -I$(KF)/KF8237/HDL
BIOS     := $(CACHE)/bios/GLABIOS_0.4.2_8X.ROM
FONT     := $(CACHE)/fonts/cga8x8.bin
MDAFONT  := $(CACHE)/fonts/mda8x14.bin

$(BIOS):
	$(ROOT)/scripts/fetch.sh bios/GLABIOS_0.4.2_8X.ROM

# XTIDE Universal BIOS, set to boot A: first as on the board (see
# os/external/package/pc-roms)
XUB      := $(abspath out/ide_xt.rom)

$(CACHE)/roms/ide_xt_r638.bin:
	$(ROOT)/scripts/fetch.sh roms/ide_xt_r638.bin

$(XUB): $(CACHE)/roms/ide_xt_r638.bin
	mkdir -p out
	python3 -I $(ROOT)/scripts/mkoptrom.py --set 49=00 $< $@

# Its AT build, for the AT's IDE port
XUB_AT   := $(abspath out/ide_at.rom)

$(CACHE)/roms/ide_at_r638.bin:
	$(ROOT)/scripts/fetch.sh roms/ide_at_r638.bin

$(XUB_AT): $(CACHE)/roms/ide_at_r638.bin
	mkdir -p out
	python3 -I $(ROOT)/scripts/mkoptrom.py --set 49=00 $< $@

# Test floppy: 360K with the same boot sector
out/hello360.img: xt/hello_mbr.asm
	mkdir -p out
	nasm -f bin -o out/hello_mbr.bin $<
	dd if=/dev/zero of=$@ bs=1k count=360 status=none
	dd if=out/hello_mbr.bin of=$@ conv=notrunc status=none

# Test disk: 4 MiB with a boot sector that prints a line
out/hello.img: xt/hello_mbr.asm
	mkdir -p out
	nasm -f bin -o out/hello_mbr.bin $<
	dd if=/dev/zero of=$@ bs=1M count=4 status=none
	dd if=out/hello_mbr.bin of=$@ conv=notrunc status=none

# Composite test disk: the 640x200 artifact colours (run with --composite)
out/composite.img: xt/comp_mbr.asm
	mkdir -p out
	nasm -f bin -o out/comp_mbr.bin $<
	dd if=/dev/zero of=$@ bs=1M count=4 status=none
	dd if=out/comp_mbr.bin of=$@ conv=notrunc status=none

# Sound test disk: AdLib detection, speaker tone, OPL2 note
out/sound.img: xt/sound_mbr.asm
	mkdir -p out
	nasm -f bin -o out/sound_mbr.bin $<
	dd if=/dev/zero of=$@ bs=1M count=4 status=none
	dd if=out/sound_mbr.bin of=$@ conv=notrunc status=none

$(FONT):
	$(ROOT)/scripts/fetch.sh fonts/int10_memory.cpp
	python3 -I $(ROOT)/scripts/mkfont.py $(CACHE)/fonts/int10_memory.cpp int10_font_08 $@

$(MDAFONT):
	$(ROOT)/scripts/fetch.sh fonts/int10_memory.cpp
	python3 -I $(ROOT)/scripts/mkfont.py $(CACHE)/fonts/int10_memory.cpp int10_font_14 $@ 16

obj/xt/Vtb_xt: $(XT_RTL) xt/tb_xt.cpp
	mkdir -p obj/xt
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		-Wno-PINMISSING -Wno-UNDRIVEN $(XT_INC) \
		$(TB_SNAP) --top-module tb_xt -Mdir obj/xt $(filter-out %.svh,$(XT_RTL)) xt/tb_xt.cpp -o Vtb_xt
	cp $(PCXT)/8088/mcl86_ucode.mem obj/xt/

# The XT with the EGA and a test option ROM in place of the EGA BIOS
obj/xte/Vtb_xt: $(XT_RTL) xt/tb_xt.cpp
	mkdir -p obj/xte
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		-Wno-PINMISSING -Wno-UNDRIVEN $(XT_INC) -GHAS_EGA=1 \
		$(TB_SNAP) --top-module tb_xt -Mdir obj/xte $(filter-out %.svh,$(XT_RTL)) xt/tb_xt.cpp -o Vtb_xt
	cp $(PCXT)/8088/mcl86_ucode.mem obj/xte/

out/egatest.rom: ega/egatest.asm $(ROOT)/scripts/mkoptrom.py
	mkdir -p out
	nasm -f bin -o out/egatest.bin $<
	python3 -I $(ROOT)/scripts/mkoptrom.py out/egatest.bin $@

# ... and with the cycle-exact CPU
obj/xtxe/Vtb_xt: $(XT_RTL) $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv xt/tb_xt.cpp $(UCODE)
	mkdir -p obj/xtxe
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		-Wno-PINMISSING -Wno-UNDRIVEN $(XT_INC) -GEXACT_CPU=1 -GUCODE_DIR='"$(abspath out/ucode)"' \
		-GHAS_EGA=1 $(TB_SNAP) --top-module tb_xt -Mdir obj/xtxe $(filter-out %.svh,$(XT_RTL)) \
		$(CPU8088_SRC) xt/tb_xt.cpp -o Vtb_xt

xt-ega: obj/xte/Vtb_xt obj/xtxe/Vtb_xt $(BIOS) $(FONT) out/egatest.rom
	mkdir -p out/xte out/xtxe
	cd obj/xte && ./Vtb_xt --rom $(BIOS)@fe000 --rom ../../out/egatest.rom@c0000 --font $(FONT) \
		--sw1 0c --warm --ms 1500 --frames ../../out/xte --every 10
	cd obj/xtxe && ./Vtb_xt --rom $(BIOS)@fe000 --rom ../../out/egatest.rom@c0000 --font $(FONT) \
		--sw1 0c --warm --ms 1500 --frames ../../out/xtxe --every 10

# The AT (docs/M4.md) with SPK286 (cache/spk286, MIT): its sources in its
# own order (scripts/rtl_sources.sh)
SPK286 := $(CACHE)/spk286
SPK286_RTL = $(SPK286)/microcode/generated/spk286_microcode_pkg.sv \
	$(SPK286)/microcode/generated/spk286_microcode_rom.sv \
	$(SPK286)/microcode/generated/spk286_microcode_sync_rom.sv \
	$(SPK286)/rtl/spk286_protected_pkg.sv $(SPK286)/rtl/spk286_tss_pkg.sv \
	$(filter-out %_pkg.sv,$(wildcard $(SPK286)/rtl/*.sv)) \
	$(wildcard $(SPK286)/rtl/timing/*.sv) $(wildcard $(SPK286)/rtl/timed/*.sv)
# The OPL3 (opl3_fpga as ao486_MiSTer carries it; scripts/patches/ao486), its
# package first
OPL3_DIR := $(CACHE)/ao486/rtl/soc/sound/opl3
OPL3_RTL = $(OPL3_DIR)/opl3_pkg.sv $(filter-out %/opl3_pkg.sv,$(wildcard $(OPL3_DIR)/*.sv)) \
	$(OPL3_DIR)/afifo.v $(CACHE)/ao486/rtl/common/synchronizer.sv
$(OPL3_DIR)/opl3_pkg.sv:
	$(ROOT)/scripts/fetch.sh ao486

# The AT harness's IDE drives: pc-run's (sw/pc-run/ide.h)
TB_AT_CPP := $(abspath $(ROOT)/sw/pc-run/ide.cpp $(ROOT)/sw/pc-run/cdimage.cpp $(ROOT)/sw/pc-run/disk.cpp $(ROOT)/sw/pc-run/net.cpp $(ROOT)/sw/pc-run/isapnp.cpp)

AT_RTL = $(SPK286_RTL) $(ROOT)/rtl/chipset/at/rtc146818.sv $(ROOT)/rtl/chipset/at/kbc8042.sv \
	$(ROOT)/rtl/audio/pcm_sampler.sv $(ROOT)/rtl/audio/sb_pro.sv $(ROOT)/rtl/common/word_ram.sv \
	$(ROOT)/rtl/mem/ddr_port.sv $(ROOT)/rtl/mem/l2_cache.sv $(ROOT)/sim/at/axi_mem.sv \
	$(wildcard $(KF)/KF8259/HDL/*.svh) $(filter-out %_inst.sv,$(wildcard $(KF)/KF8259/HDL/*.sv)) \
	$(filter-out %_inst.sv,$(wildcard $(KF)/KF8253/HDL/*.sv)) \
	$(filter-out %_inst.sv,$(wildcard $(KF)/KF8237/HDL/*.sv)) \
	$(ROOT)/rtl/video/ega/ega.sv $(ROOT)/rtl/video/s3/s3_trio64.sv $(ROOT)/rtl/video/s3/s3_accel.sv $(ROOT)/rtl/video/s3/s3_vram_mirror.sv $(ROOT)/rtl/video/s3/s3_scanout.sv $(ROOT)/rtl/mem/mem_perf.sv $(ROOT)/rtl/storage/ata_disk.sv $(ROOT)/rtl/storage/ide_chan.sv $(ROOT)/rtl/io/ne2000.sv $(ROOT)/rtl/io/isapnp.sv $(ROOT)/rtl/storage/xtide.sv \
	$(ROOT)/rtl/chipset/pci/pci_chipset.sv $(ROOT)/rtl/common/logic_analyzer.sv \
	$(ROOT)/rtl/storage/fdc_bridge.sv $(ROOT)/rtl/io/blk_arb.sv $(ROOT)/rtl/storage/floppy.v \
	$(PCXT)/common/simple_fifo.v $(ROOT)/rtl/serial/uart8250.sv $(ROOT)/rtl/serial/serial_mouse.sv \
	$(wildcard $(CACHE)/jtopl/hdl/*.v) $(OPL3_RTL) $(ROOT)/machines/at/at_machine.sv

$(SPK286)/rtl/spk286.sv:
	$(ROOT)/scripts/fetch.sh spk286

obj/at/Vat_machine: $(SPK286)/rtl/spk286.sv $(AT_RTL) at/tb_at.cpp $(ROOT)/sw/pc-run/la.cpp $(ROOT)/sw/pc-run/la.h
	mkdir -p obj/at
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE -Wno-PINMISSING \
		-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-SYNCASYNCNET -I$(SPK286)/rtl $(XT_INC) \
		-CFLAGS "-std=c++17 -I$(abspath $(ROOT)/sw/pc-run)" \
		--top-module at_machine -Mdir obj/at $(filter-out %.svh,$(AT_RTL)) at/tb_at.cpp \
		$(abspath $(ROOT)/sw/pc-run/la.cpp) -o Vat_machine

out/attest.bin: at/attest.asm
	mkdir -p out
	nasm -f bin -o $@ $<

AT_MS ?= 20000
obj/atd/Vtb_at: $(SPK286)/rtl/spk286.sv $(AT_RTL) $(XT_RTL) at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP)
	mkdir -p obj/atd
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE -Wno-PINMISSING \
		-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-SYNCASYNCNET -Wno-MULTITOP -I$(SPK286)/rtl $(XT_INC) \
		-CFLAGS "-std=c++23 -DTB_AT -I$(abspath $(ROOT)/sw/pc-run)" $(TB_SNAP) --top-module tb_at -Mdir obj/atd \
		$(filter-out %.svh,$(AT_RTL) $(XT_RTL)) at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) -o Vtb_at

at-dos: obj/atd/Vtb_at $(BIOS) $(FONT) $(XUB) $(VGABIOS) $(ROOT)/tools/dosimg/out/freedos.img
	mkdir -p out/atd
	cd obj/atd && ./Vtb_at --rom $(BIOS)@fe000 --rom $(XUB)@c8000 --rom $(VGABIOS)@c0000 \
		--font $(FONT) --sw1 0d --hd $(abspath $(ROOT)/tools/dosimg/out/freedos.img) --ms $(AT_MS) \
		--frames ../../out/atd --every 50

# SPK286's SingleStepTests runner, built on the profiled top with its
# instruction schedule on (one 286 clock per clock); it prints each case's
# clocks to retirement for at/sst286_timing.py
SST286_SRC := $(SPK286)/sim/verilator
SST286_N ?= 200
obj/sst286t/Vspk286_profiled: $(SPK286)/rtl/spk286.sv $(SPK286_RTL)
	mkdir -p obj/sst286t/src
	cp $(SST286_SRC)/*.h $(SST286_SRC)/*.cpp obj/sst286t/src/
	sed -i -e 's/Vspk286\b/Vspk286_profiled/g' obj/sst286t/src/*.h obj/sst286t/src/*.cpp
	sed -i -e 's|^    initialize_case(dut, test);|    dut.historical_enable = 1;\n    dut.cpu_boundary = 1;\n&|' \
		-e 's|^    if (trace != nullptr) {|    std::cout << "TIMING " << test.hash << " " << cycles << " " << !failed << "\\n";\n&|' \
		obj/sst286t/src/singlestep.cpp
	$(VERILATOR) --cc --exe --build -j 0 -O3 --trace -Wno-fatal -Wno-lint -Wno-style -Wno-MULTITOP \
		-I$(SPK286)/rtl -CFLAGS "-std=c++17" --top-module spk286_profiled -Mdir obj/sst286t \
		$(SPK286_RTL) $(abspath obj/sst286t/src/reset_smoke.cpp obj/sst286t/src/state_vector.cpp \
		obj/sst286t/src/singlestep.cpp) -o Vspk286_profiled

sst286-timing: obj/sst286t/Vspk286_profiled
	python3 -I at/sst286_timing.py --spk286 $(SPK286) --exe obj/sst286t/Vspk286_profiled \
		--repo $(CACHE)/singlestep/80286 --work obj/sst286t/batches -n $(SST286_N) | tee out/sst286_timing.txt

# z386 (docs/M5.md) needs a newer Verilator than the distribution's 5.032
# (scripts/fetch.sh verilator; built into cache/verilator/install)
Z386     := $(CACHE)/z386
VERILATOR_NEW := $(CACHE)/verilator/install/bin/verilator
$(VERILATOR_NEW):
	$(ROOT)/scripts/fetch.sh verilator
	cd $(CACHE)/verilator && autoconf && ./configure --prefix=$(CACHE)/verilator/install && \
		$(MAKE) verilator_exe && $(MAKE) installbin installredirect installdata
# (the binaries alone: Verilator's default target and install also make the
# man pages, which need help2man)

L1DIFF_CYCLES ?= 2000000
obj/l1diff/Vtb_l1_diff: z386/tb_l1_diff.sv $(ROOT)/rtl/cpu/z386/l1_cache.sv \
		$(ROOT)/rtl/cpu/z386/l1_icache.sv $(Z386)/l1_cache.sv $(Z386)/l1_icache.sv | $(VERILATOR_NEW)
	mkdir -p obj/l1diff
	sed 's/^module l1_cache\b/module l1_cache_ref/' $(Z386)/l1_cache.sv > obj/l1diff/l1_cache_ref.sv
	sed 's/^module l1_icache\b/module l1_icache_ref/' $(Z386)/l1_icache.sv > obj/l1diff/l1_icache_ref.sv
	$(VERILATOR_NEW) --binary --timing -j 0 -O3 -Wno-fatal -Wno-lint -Wno-style --top-module tb_l1_diff \
		-Mdir obj/l1diff z386/tb_l1_diff.sv obj/l1diff/l1_cache_ref.sv obj/l1diff/l1_icache_ref.sv \
		$(ROOT)/rtl/cpu/z386/l1_cache.sv $(ROOT)/rtl/cpu/z386/l1_icache.sv -o Vtb_l1_diff

z386-l1diff: obj/l1diff/Vtb_l1_diff
	obj/l1diff/Vtb_l1_diff +cycles=$(L1DIFF_CYCLES)

# KF8253 (the AT-class machines' PIT): a read right after a control word
# returns the count, not 0 (Second Reality's frame timer); the count loads
# after it
obj/pit/Vtb_kf8253_cw_read: pit/tb_kf8253_cw_read.sv $(filter-out %_inst.sv,$(wildcard $(KF)/KF8253/HDL/*.sv)) | $(VERILATOR_NEW)
	mkdir -p obj/pit
	$(VERILATOR_NEW) --binary --timing -j 0 -Wno-fatal -Wno-lint -Wno-style --top-module tb_kf8253_cw_read \
		-Mdir obj/pit -I$(KF)/KF8253/HDL $^ -o Vtb_kf8253_cw_read

pit-cwread: obj/pit/Vtb_kf8253_cw_read
	obj/pit/Vtb_kf8253_cw_read

# The P5 x87's arithmetic pipe (z486 x87/x87_p5_pipe.sv, docs/FPU-P5.md)
# against x87_executor's FAST path, bit for bit
X87P5_SRC := $(CACHE)/z486/x87/x87_pkg.sv $(CACHE)/z486/x87/x87_ucode_pkg.sv $(CACHE)/z486/x87/x87_ucode_rom.sv \
	$(CACHE)/z486/x87/x87_sequencer.sv $(CACHE)/z486/x87/x87_executor.sv $(CACHE)/z486/x87/x87_p5_pipe.sv
obj/x87p5/Vtb_x87_p5_pipe: x87p5/tb_x87_p5_pipe.sv $(X87P5_SRC) | $(VERILATOR_NEW)
	mkdir -p obj/x87p5
	cp $(CACHE)/z486/x87/*.mem obj/x87p5/ 2>/dev/null || cp $(CACHE)/z486/*.mem obj/x87p5/ 2>/dev/null || true
	$(VERILATOR_NEW) --binary --timing -j 0 -O3 -Wno-fatal -Wno-lint -Wno-style \
		--top-module tb_x87_p5_pipe -Mdir obj/x87p5 -I$(CACHE)/z486 -I$(CACHE)/z486/x87 \
		$(X87P5_SRC) x87p5/tb_x87_p5_pipe.sv -o Vtb_x87_p5_pipe

x87p5-pipe: obj/x87p5/Vtb_x87_p5_pipe
	cd obj/x87p5 && ./Vtb_x87_p5_pipe

# Two IDE channels on one disk mailbox (rtl/storage/ide_chan.sv, blk_arb,
# blk_mailbox) with a scripted Linux side: neither channel's data phase may
# hold up the other's commands (sim/ide/tb_ide_pair.sv)
IDE_PAIR_SRC := $(ROOT)/rtl/common/cdc.sv $(ROOT)/rtl/io/blk_mailbox.sv $(ROOT)/rtl/io/blk_arb.sv \
	$(ROOT)/rtl/storage/ide_chan.sv
obj/ide-pair/Vtb_ide_pair: ide/tb_ide_pair.sv $(IDE_PAIR_SRC) | $(VERILATOR_NEW)
	mkdir -p obj/ide-pair
	$(VERILATOR_NEW) --binary --timing -j 0 -O2 -Wno-fatal -Wno-lint -Wno-style \
		--top-module tb_ide_pair -Mdir obj/ide-pair $(IDE_PAIR_SRC) ide/tb_ide_pair.sv -o Vtb_ide_pair

ide-pair: obj/ide-pair/Vtb_ide_pair
	obj/ide-pair/Vtb_ide_pair

# z386's microcode ROM and decoder synthesised out of context (as in the
# whole core, the ROM is block RAM, the decoder's PLA logic), each against
# its RTL (renamed *_ref)
ZROM := obj/z386rom
$(ZROM)/ucode_rom_net.v $(ZROM)/decoder_net.v &: netlist/synth_z386_roms.tcl $(Z386)/ucode_rom.sv $(Z386)/decoder.sv
	mkdir -p $(ZROM)
	cp $(Z386)/*.hex $(ZROM)/
	cd $(ZROM) && $(XILINX)/Vivado/bin/vivado -mode batch -nojournal -log vivado.log \
		-source $(abspath netlist/synth_z386_roms.tcl) -tclargs $(Z386) $(abspath $(ZROM))

$(ZROM)/RAMB36E2.v: netlist/unisim.py
	mkdir -p $(ZROM)
	python3 -I netlist/unisim.py $(XILINX)/Vivado RAMB36E2 $@

ZNET_VFLAGS = --binary --timing -j 0 -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
	-Wno-UNOPTFLAT -Wno-MULTITOP -I$(Z386)
$(ZROM)/u/Vtb_ucode_diff: z386/tb_ucode_diff.sv $(ZROM)/ucode_rom_net.v $(ZROM)/RAMB36E2.v | $(VERILATOR_NEW)
	sed 's/^module ucode_rom\b/module ucode_rom_ref/' $(Z386)/ucode_rom.sv > $(ZROM)/ucode_rom_ref.sv
	$(VERILATOR_NEW) $(ZNET_VFLAGS) --top-module tb_ucode_diff -Mdir $(ZROM)/u $(Z386)/z386_pkg.sv $< \
		$(ZROM)/ucode_rom_ref.sv $(ZROM)/ucode_rom_net.v $(ZROM)/RAMB36E2.v $(wildcard netlist/prims/*.v)

$(ZROM)/d/Vtb_decoder_diff: z386/tb_decoder_diff.sv $(ZROM)/decoder_net.v netlist/mkwrap.py | $(VERILATOR_NEW)
	sed 's/^module decoder\b/module decoder_ref/' $(Z386)/decoder.sv > $(ZROM)/decoder_ref.sv
	python3 -I netlist/mkwrap.py decoder $(Z386)/decoder.sv $(ZROM)/decoder_net.v \
		$(ZROM)/decoder_net_r.v $(ZROM)/decoder_wrap.sv
	$(VERILATOR_NEW) $(ZNET_VFLAGS) --top-module tb_decoder_diff -Mdir $(ZROM)/d $(Z386)/z386_pkg.sv $< \
		$(ZROM)/decoder_ref.sv $(ZROM)/decoder_wrap.sv $(ZROM)/decoder_net_r.v $(wildcard netlist/prims/*.v)

# The AT board with z386 (built with the newer Verilator, as z386 needs)
Z386_RTL = $(Z386)/z386_pkg.sv $(ROOT)/rtl/cpu/z386/z386.sv $(Z386)/decoder.sv $(Z386)/alu.sv $(Z386)/biu.sv \
	$(Z386)/prefetch.sv $(Z386)/paging_unit.sv $(Z386)/paging_tlb.sv $(Z386)/paging_walker.sv \
	$(ROOT)/rtl/cpu/z386/l1_cache.sv $(ROOT)/rtl/cpu/z386/l1_icache.sv $(Z386)/dsp_mul.sv \
	$(Z386)/protection.sv $(Z386)/segmentation_unit.sv $(Z386)/ucode_rom.sv \
	$(ROOT)/machines/at/z386_atbus.sv
AT_BIOS ?= $(ROOT)/roms/pc/at-ibm5170-15nov85.rom
AT386_MS ?= 20000
obj/at386/Vtb_at: $(Z386_RTL) $(AT_RTL) $(XT_RTL) at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) | $(VERILATOR_NEW)
	mkdir -p obj/at386
	cp $(Z386)/ucode.hex obj/at386/
	$(VERILATOR_NEW) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE -Wno-PINMISSING \
		-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-SYNCASYNCNET -Wno-MULTITOP -Wno-fatal \
		-I$(SPK286)/rtl -I$(Z386) $(XT_INC) -GCPU=386 -GCPU_MHZ=16.0 -GDDR_KB=1024 \
		-CFLAGS "-std=c++23 -DTB_AT -I$(abspath $(ROOT)/sw/pc-run)" $(TB_SNAP) --top-module tb_at -Mdir obj/at386 \
		$(Z386)/z386_pkg.sv $(filter-out %.svh,$(AT_RTL) $(XT_RTL)) $(filter-out %z386_pkg.sv,$(Z386_RTL)) \
		at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) -o Vtb_at

at386: obj/at386/Vtb_at $(FONT) $(VGABIOS)
	mkdir -p out/at386
	cd obj/at386 && ./Vtb_at --rom $(AT_BIOS)@f0000 --rom $(VGABIOS)@c0000 \
		--font $(FONT) --ms $(AT386_MS) --frames ../../out/at386 --every 50

# The AT board with z486 (CPU=486, docs/M6.md): its sources as its own
# build lists them (boards/common/rtl_sources.f; module names as z386's,
# so never both), the Phoenix BIOS (the IBM one wants a 6-8 MHz 286)
Z486     := $(CACHE)/z486
Z486_RTL = $(addprefix $(Z486)/,$(filter-out boards/%,$(shell cat $(Z486)/boards/common/rtl_sources.f 2>/dev/null))) \
	$(ROOT)/machines/at/z386_atbus.sv
Z486_ROMS = $(Z486)/ucode.hex $(Z486)/ucode_pd.hex $(Z486)/pla_entry_rom.hex $(Z486)/pla_group_entry.hex \
	    $(Z486)/pla_entry_rom_p5.hex $(Z486)/pla_group_entry_p5.hex $(Z486)/ucode_x87.hex $(Z486)/x87/x87_ucode.mem
AT486_BIOS ?= $(abspath $(ROOT)/roms/pc/at-phoenix-a286-101.rom)
AT486_MS ?= 20000
$(Z486)/boards/common/rtl_sources.f:
	$(ROOT)/scripts/fetch.sh z486
obj/at486/Vtb_at: $(Z486)/boards/common/rtl_sources.f $(Z486_RTL) $(AT_RTL) $(XT_RTL) at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) | $(VERILATOR_NEW)
	mkdir -p obj/at486
	cp $(Z486_ROMS) obj/at486/
	$(VERILATOR_NEW) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE -Wno-PINMISSING \
		-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-SYNCASYNCNET -Wno-MULTITOP -Wno-fatal \
		-I$(SPK286)/rtl -I$(Z486) -I$(Z486)/x87 $(XT_INC) -GCPU=486 -GCPU_MHZ=16.0 -GDDR_KB=1024 -GET4000=1 \
		-CFLAGS "-std=c++23 -DTB_AT -I$(abspath $(ROOT)/sw/pc-run)" $(TB_SNAP) --top-module tb_at -Mdir obj/at486 \
		$(filter %_pkg.sv,$(Z486_RTL)) $(filter-out %.svh,$(AT_RTL) $(XT_RTL)) $(filter-out %_pkg.sv,$(Z486_RTL)) \
		at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) -o Vtb_at

at486: obj/at486/Vtb_at $(FONT) $(VGABIOS) $(XUB_AT)
	mkdir -p out/at486
	cd obj/at486 && ./Vtb_at --rom $(AT486_BIOS)@f0000 --rom $(XUB_AT)@c8000 --rom $(VGABIOS)@c0000 \
		--font $(FONT) --ms $(AT486_MS) --frames ../../out/at486 --every 50 $(AT486_ARGS)

# The PCI board (docs/M7.md) with z486: SeaBIOS (tools/seabios) at
# E0000-FFFFF, 16 MB (the DDR model's size), the S3 Trio64V+ with the
# Phoenix S3 BIOS (scripts/fetch.sh roms/s3-trio64vp-phoenix.rom) as its
# expansion ROM
PCI_BIOS ?= $(abspath $(ROOT)/tools/seabios/out/bios.bin)
S3_BIOS ?= $(CACHE)/roms/s3-trio64vp-phoenix.rom
PCI_MS ?= 20000
PCI_S3_MB ?= 4
PCI_OSC_DIV ?= 4
obj/pci/Vtb_at: $(Z486)/boards/common/rtl_sources.f $(Z486_RTL) $(AT_RTL) $(XT_RTL) at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) | $(VERILATOR_NEW)
	mkdir -p obj/pci
	cp $(Z486_ROMS) obj/pci/
	$(VERILATOR_NEW) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE -Wno-PINMISSING \
		-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-SYNCASYNCNET -Wno-MULTITOP -Wno-fatal \
		-I$(SPK286)/rtl -I$(Z486) -I$(Z486)/x87 $(XT_INC) -GCPU=486 -GCPU_MHZ=16.0 -GEXT_KB=0 -GDDR_KB=15360 \
		-GS3=1 -GS3_MB=$(PCI_S3_MB) -GOSC_DIV=$(PCI_OSC_DIV) -GPCI=1 \
		-CFLAGS "-std=c++23 -DTB_AT -DTB_OSC_DIV=$(PCI_OSC_DIV) -I$(abspath $(ROOT)/sw/pc-run)" $(TB_SNAP) --top-module tb_at -Mdir obj/pci \
		$(filter %_pkg.sv,$(Z486_RTL)) $(filter-out %.svh,$(AT_RTL) $(XT_RTL)) $(filter-out %_pkg.sv,$(Z486_RTL)) \
		at/tb_at.sv xt/tb_xt.cpp $(TB_AT_CPP) -o Vtb_at

$(PCI_BIOS):
	$(MAKE) -C $(ROOT)/tools/seabios

$(S3_BIOS):
	$(ROOT)/scripts/fetch.sh roms/s3-trio64vp-phoenix.rom

# (its sign-on waits seconds after the banner: here its flags byte, 43h,
# skips the wait, and the last byte keeps the checksum)
obj/pci/s3-bios.rom: $(S3_BIOS)
	mkdir -p obj/pci
	python3 -I -c 'import sys; d = bytearray(open(sys.argv[1], "rb").read()); \
		d[0x43] |= 8; d[-1] = (d[-1] - 8) & 0xff; open(sys.argv[2], "wb").write(d)' $< $@

pci: obj/pci/Vtb_at $(FONT) obj/pci/s3-bios.rom $(PCI_BIOS)
	mkdir -p out/pci
	cd obj/pci && ./Vtb_at --rom $(PCI_BIOS)@e0000 --rom s3-bios.rom@c0000 \
		--font $(FONT) --ms $(PCI_MS) --frames ../../out/pci --every 50 $(PCI_ARGS)

DECDIFF_CYCLES ?= 2000000
z386-netlist: $(ZROM)/u/Vtb_ucode_diff $(ZROM)/d/Vtb_decoder_diff
	cd $(ZROM) && ./u/Vtb_ucode_diff
	cd $(ZROM) && ./d/Vtb_decoder_diff +cycles=$(DECDIFF_CYCLES)

at-test: obj/at/Vat_machine out/attest.bin
	obj/at/Vat_machine --rom out/attest.bin --ms 400 --leds 2

# The SB16 as DOOM drives it (at/sbtest.asm), on the same machine with the
# SB16 in place of the Pro (without Plug and Play: active at 220h)
obj/atsb/Vat_machine: $(SPK286)/rtl/spk286.sv $(AT_RTL) at/tb_at.cpp $(ROOT)/sw/pc-run/la.cpp $(ROOT)/sw/pc-run/la.h
	mkdir -p obj/atsb
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE -Wno-PINMISSING \
		-Wno-UNDRIVEN -Wno-UNUSEDGENVAR -Wno-SYNCASYNCNET -I$(SPK286)/rtl $(XT_INC) -GSB16=1 -GPNP=0 \
		-CFLAGS "-std=c++17 -I$(abspath $(ROOT)/sw/pc-run)" \
		--top-module at_machine -Mdir obj/atsb $(filter-out %.svh,$(AT_RTL)) at/tb_at.cpp \
		$(abspath $(ROOT)/sw/pc-run/la.cpp) -o Vat_machine

out/sbtest.bin: at/sbtest.asm
	mkdir -p out
	nasm -f bin -o $@ $<

at-sb: obj/atsb/Vat_machine out/sbtest.bin
	obj/atsb/Vat_machine --rom out/sbtest.bin --ms 150

# The XT with the VGA
VGABIOS := $(CACHE)/martypc/install/media/roms/VGA/BOCHS-VGABIOS.bin
VGA_MS ?= 12000
obj/xtv/Vtb_xt: $(XT_RTL) xt/tb_xt.cpp
	mkdir -p obj/xtv
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		-Wno-PINMISSING -Wno-UNDRIVEN $(XT_INC) -GHAS_VGA=1 \
		$(TB_SNAP) --top-module tb_xt -Mdir obj/xtv $(filter-out %.svh,$(XT_RTL)) xt/tb_xt.cpp -o Vtb_xt
	cp $(PCXT)/8088/mcl86_ucode.mem obj/xtv/

$(VGABIOS):
	$(ROOT)/scripts/fetch.sh martypc

xt-vga: obj/xtv/Vtb_xt $(BIOS) $(FONT) $(XUB) $(VGABIOS) $(ROOT)/tools/dosimg/out/freedos.img
	mkdir -p out/xtv
	cd obj/xtv && ./Vtb_xt --rom $(BIOS)@fe000 --rom $(XUB)@c8000 --rom $(VGABIOS)@c0000 \
		--font $(FONT) --sw1 0c --warm --hd $(abspath $(ROOT)/tools/dosimg/out/freedos.img) --ms $(VGA_MS) \
		--frames ../../out/xtv --every 50

# Machine lockstep: the cycle-exact CPU's machine (with XTCE-Blue's RAM size)
# against XTCE-Blue's XT, compared every CPU clock (tb_xt.cpp, docs/M2.md):
#   make xt-lockstep [LOCK_MS=3000] [LOCK_FD0=floppy.img] [LOCK_CKPT=2000] [LOCK_RAM=655360]
# LOCK_CKPT: ms of machine time between snapshots for the replay of the
# clocks before a difference (0: none)
LOCK_MS ?= 3000
LOCK_CKPT ?= 2000
# LOCK_RAM: both machines' RAM in bytes (XTCE-Blue's default 753664: RAM up
# to the CGA at B8000; 655360 for a real XT's 640K)
LOCK_RAM ?= 753664
LOCK_OBJ ?= obj/xtl$(if $(filter-out 753664,$(LOCK_RAM)),-$(LOCK_RAM))
LOCK_OUT ?= out/xtl$(if $(filter-out 753664,$(LOCK_RAM)),-$(LOCK_RAM))
XTCE_BIOS := out/xtce_glabios.rom

$(XTCE_BIOS): $(XTCEB)/core/bios.h
	mkdir -p out
	python3 -I -c 'import re,sys; s=open(sys.argv[1]).read(); i=s.index("U18[]"); \
		b=s[s.index("{",i)+1:s.index("}",i)]; \
		open(sys.argv[2],"wb").write(bytes(int(x,0) for x in re.findall(r"0x[0-9a-fA-F]+|\d+",b)))' $< $@

$(LOCK_OBJ)/Vtb_xt: $(XT_RTL) $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv xt/tb_xt.cpp $(UCODE)
	mkdir -p $(LOCK_OBJ)
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		-Wno-PINMISSING -Wno-UNDRIVEN $(XT_INC) -GEXACT_CPU=1 -GUCODE_DIR='"$(abspath out/ucode)"' \
		-GRAM_BYTES=$(LOCK_RAM) -GHAS_MDA=0 +define+CGA_XTCE_STATUS \
		-CFLAGS "-std=c++23 -DXTCE_LOCKSTEP -DCONVENTIONAL_RAM_SIZE=$(LOCK_RAM) $(I8088_INC)" \
		--top-module tb_xt -Mdir $(LOCK_OBJ) $(filter-out %.svh,$(XT_RTL)) \
		$(CPU8088_SRC) xt/tb_xt.cpp \
		$(XTCEB)/core/Logger.cpp $(XTCEB)/core/CycleLogMicrocode.cpp $(XTCEB)/core/Cga.cpp \
		$(XTCEB)/core/Crtc.cpp $(XTCEB)/core/generated_808X/microcode_tables.cpp -o Vtb_xt

xt-lockstep: $(LOCK_OBJ)/Vtb_xt $(XTCE_BIOS) $(FONT)
	mkdir -p $(LOCK_OUT)
	cd $(LOCK_OBJ) && ./Vtb_xt --rom $(abspath $(XTCE_BIOS))@fe000 --font $(FONT) --sw1 6d --ms $(LOCK_MS) \
		--checkpoint $(LOCK_CKPT) --frames $(abspath $(LOCK_OUT)) --every 50 $(if $(LOCK_FD0),--fd0 $(abspath $(LOCK_FD0))) $(LOCK_FLAGS)

# The same machine with the cycle-exact CPU (EXACT_CPU)
obj/xtx/Vtb_xt: $(XT_RTL) $(ROOT)/rtl/cpu/cpu8088/cpu8088.sv xt/tb_xt.cpp $(UCODE)
	mkdir -p obj/xtx
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		-Wno-PINMISSING -Wno-UNDRIVEN $(XT_INC) -GEXACT_CPU=1 -GUCODE_DIR='"$(abspath out/ucode)"' \
		$(TB_SNAP) --top-module tb_xt -Mdir obj/xtx $(filter-out %.svh,$(XT_RTL)) \
		$(CPU8088_SRC) xt/tb_xt.cpp -o Vtb_xt

MS ?= 2000

HD ?= out/hello.img

xt: obj/xt/Vtb_xt $(BIOS) $(FONT) $(MDAFONT) $(XUB) $(HD)
	rm -rf out/xt && mkdir -p out/xt
	cd obj/xt && ./Vtb_xt --rom $(BIOS)@fe000 --rom $(XUB)@c8000 --font $(FONT) --mdafont $(MDAFONT) \
		--hd $(abspath $(HD)) --ms $(MS) --frames ../../out/xt --every 25 $(XTFLAGS)
	for f in out/xt/*.ppm; do convert "$$f" "$${f%.ppm}.png" && rm "$$f"; done

FREEDOS := $(ROOT)/tools/dosimg/out/freedos.img

$(FREEDOS):
	$(MAKE) -C $(ROOT)/tools/dosimg freedos

FD_MS ?= 20000

xt-freedos: $(FREEDOS)
	$(MAKE) xt HD=$(abspath $(FREEDOS)) MS=$(FD_MS) XTFLAGS=--warm

FREEDOS_FD := $(ROOT)/tools/dosimg/out/freedos360.img

$(FREEDOS_FD):
	$(MAKE) -C $(ROOT)/tools/dosimg freedos-floppy

# The same from a 360K floppy (the BIOS tries A: first)
xt-freedos-floppy: $(FREEDOS_FD)
	$(MAKE) xt MS=$(FD_MS) XTFLAGS="--warm --fd0 $(abspath $(FREEDOS_FD))"

# The Voodoo's W by chip (voodoo/tb_voodoo_w.sv): zSST's device alone
ZSST := $(CACHE)/zsst
ZSST_PKG := $(ZSST)/sst1_pkg.sv $(ZSST)/generated/sst1_regs_pkg.sv $(ZSST)/generated/sst1_tmu_tables_pkg.sv
ZSST_RTL := $(filter-out $(ZSST_PKG),$(wildcard $(ZSST)/*.sv $(ZSST)/frontend/*.sv $(ZSST)/fbi/*.sv $(ZSST)/tmu/*.sv $(ZSST)/video/*.sv))
obj/voodoo-w/Vtb_voodoo_w: voodoo/tb_voodoo_w.sv $(ZSST_PKG) $(ZSST_RTL) | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT --timescale 1ns/1ps \
		--top-module tb_voodoo_w --Mdir obj/voodoo-w -o Vtb_voodoo_w \
		$(ZSST_PKG) $(ZSST_RTL) voodoo/tb_voodoo_w.sv
voodoo-w: obj/voodoo-w/Vtb_voodoo_w
	obj/voodoo-w/Vtb_voodoo_w
obj/voodoo-up/Vtb_voodoo_up: voodoo/tb_voodoo_up.sv $(ZSST_PKG) $(ZSST_RTL) | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT --timescale 1ns/1ps \
		--top-module tb_voodoo_up --Mdir obj/voodoo-up -o Vtb_voodoo_up \
		$(ZSST_PKG) $(ZSST_RTL) voodoo/tb_voodoo_up.sv
voodoo-up: obj/voodoo-up/Vtb_voodoo_up
	obj/voodoo-up/Vtb_voodoo_up
# The Voodoo's AXI bridge: no read past a write to its line (z486_xl/0001)
ZXL_BRIDGE := $(CACHE)/z486_xl/platform/kv260/rtl/zsst/sst1_axi_bridge.sv
obj/voodoo-raw/Vtb_voodoo_raw: voodoo/tb_voodoo_raw.sv $(ZSST)/sst1_pkg.sv $(ZXL_BRIDGE) | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps \
		--top-module tb_voodoo_raw --Mdir obj/voodoo-raw -o Vtb_voodoo_raw \
		$(ZSST)/sst1_pkg.sv $(ZXL_BRIDGE) voodoo/tb_voodoo_raw.sv
voodoo-raw: obj/voodoo-raw/Vtb_voodoo_raw
	obj/voodoo-raw/Vtb_voodoo_raw
# The TMU's level of detail against the Voodoo's definition (zsst/0006)
obj/voodoo-lod/Vtb_voodoo_lod: voodoo/tb_voodoo_lod.sv $(ZSST_PKG) $(ZSST)/tmu/sst1_tmu_front_staged.sv | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps \
		--top-module tb_voodoo_lod --Mdir obj/voodoo-lod -o Vtb_voodoo_lod \
		$(ZSST_PKG) $(ZSST)/tmu/sst1_tmu_front_staged.sv voodoo/tb_voodoo_lod.sv
voodoo-lod: obj/voodoo-lod/Vtb_voodoo_lod
	obj/voodoo-lod/Vtb_voodoo_lod
# The card on its two clocks (voodoo/tb_voodoo_card.sv)
ZSST_BRIDGE := $(CACHE)/z486_xl/platform/kv260/rtl/zsst
obj/voodoo-card/Vtb_voodoo_card: voodoo/tb_voodoo_card.sv $(ROOT)/rtl/video/voodoo/voodoo_card.sv $(ZSST_PKG) $(ZSST_RTL) | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT --timescale 1ns/1ps \
		--top-module tb_voodoo_card --Mdir obj/voodoo-card -o Vtb_voodoo_card \
		$(ZSST_PKG) $(ZSST_RTL) $(ZSST_BRIDGE)/sst1_axi_bridge.sv $(ZSST_BRIDGE)/zsst_mem_request_fifo.sv \
		$(ZSST_BRIDGE)/zsst_reset_guard.sv $(ROOT)/rtl/common/async_fifo.sv $(ROOT)/rtl/common/cdc.sv \
		$(ROOT)/rtl/video/voodoo/voodoo_card.sv voodoo/tb_voodoo_card.sv
voodoo-card: obj/voodoo-card/Vtb_voodoo_card
	obj/voodoo-card/Vtb_voodoo_card
# The S3's video memory mirrored into DDR (voodoo/tb_s3_mirror.sv)
obj/s3-mirror/Vtb_s3_mirror: voodoo/tb_s3_mirror.sv $(ROOT)/rtl/video/s3/s3_vram_mirror.sv | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps \
		--top-module tb_s3_mirror --Mdir obj/s3-mirror -o Vtb_s3_mirror \
		$(ROOT)/rtl/video/s3/s3_vram_mirror.sv voodoo/tb_s3_mirror.sv
s3-mirror: obj/s3-mirror/Vtb_s3_mirror
	obj/s3-mirror/Vtb_s3_mirror
# The S3's VGA ports through its new MMIO (s3/tb_s3_vio.sv)
S3_VIO_SRC := $(ROOT)/rtl/common/cdc.sv $(ROOT)/rtl/video/ega/ega.sv $(ROOT)/rtl/video/s3/s3_accel.sv $(ROOT)/rtl/video/s3/s3_trio64.sv
obj/s3-vio/Vtb_s3_vio: s3/tb_s3_vio.sv $(S3_VIO_SRC) | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps \
		--top-module tb_s3_vio --Mdir obj/s3-vio -o Vtb_s3_vio $(S3_VIO_SRC) s3/tb_s3_vio.sv
s3-vio: obj/s3-vio/Vtb_s3_vio
	obj/s3-vio/Vtb_s3_vio
# The 8259's INT when its request is masked or withdrawn (pic/tb_pic_mask.sv)
PIC_SRC = $(filter-out %_inst.sv,$(wildcard $(KF)/KF8259/HDL/*.sv))
obj/pic-mask/Vtb_pic_mask: pic/tb_pic_mask.sv $(PIC_SRC) | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps -I$(KF)/KF8259/HDL \
		--top-module tb_pic_mask --Mdir obj/pic-mask -o Vtb_pic_mask $(PIC_SRC) pic/tb_pic_mask.sv
pic-mask: obj/pic-mask/Vtb_pic_mask
	obj/pic-mask/Vtb_pic_mask
# The memory's counters and the model of a larger L2 (l2/tb_mem_perf.sv)
obj/mem-perf/Vtb_mem_perf: l2/tb_mem_perf.sv $(ROOT)/rtl/mem/mem_perf.sv | $(VERILATOR_NEW)
	$(VERILATOR_NEW) --binary --timing -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ps \
		--top-module tb_mem_perf --Mdir obj/mem-perf -o Vtb_mem_perf \
		$(ROOT)/rtl/mem/mem_perf.sv l2/tb_mem_perf.sv
mem-perf: obj/mem-perf/Vtb_mem_perf
	obj/mem-perf/Vtb_mem_perf
