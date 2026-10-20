# Verilator simulations.
#   make shell       platform shell: test card -> capture -> DDR -> scanout,
#                    with the shell's own test card (out/shell/tc) and with
#                    an external raster in another clock domain
#                    (out/shell/ext); writes PNGs of the DP output frames and
#                    the frame buffers
#   make cpu8088 [OPS="00 01 ..."] [N=200]
#                    SingleStepTests 8088 suite on MCL86 (register level),
#                    N tests per opcode (all opcodes if OPS is not given)

ROOT     := ..
VERILATOR ?= verilator
VFLAGS   := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
            -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
            -Wno-PINCONNECTEMPTY

SHELL_RTL := $(ROOT)/rtl/common/cdc.sv \
             $(ROOT)/rtl/video/monitor/vmon_pkg.sv \
             $(ROOT)/rtl/video/monitor/vmon_capture.sv \
             $(ROOT)/rtl/video/monitor/vmon_scanout.sv \
             $(ROOT)/rtl/video/monitor/raster_cdc.sv \
             $(ROOT)/rtl/common/async_fifo.sv \
             $(ROOT)/rtl/io/host_chan.sv \
             $(ROOT)/rtl/io/blk_mailbox.sv \
             $(ROOT)/rtl/video/testcard/testcard.sv \
             $(ROOT)/core/rtl/shell_regs.sv \
             $(ROOT)/core/rtl/pc_shell.v \
             $(ROOT)/core/rtl/video_pattern.v \
             shell/sim_prims.v shell/blk_tester.sv shell/tb_shell.sv

CACHE    ?= $(or $(PC_CACHE),$(abspath $(ROOT)/cache))
MCL86    := $(addprefix $(CACHE)/mcl86/,mcl86_adder.sv mcl86_ucode.sv mcl86_eu_core.sv \
            mcl86_biu_max.sv i8088.sv)

.PHONY: shell cpu8088 clean

obj/shell/Vtb_shell: $(SHELL_RTL) shell/tb_shell.cpp
	mkdir -p obj/shell
	$(VERILATOR) $(VFLAGS) --top-module tb_shell -Mdir obj/shell \
		$(SHELL_RTL) shell/tb_shell.cpp -o Vtb_shell

shell: obj/shell/Vtb_shell
	for t in tc ext; do \
		mkdir -p out/shell/$$t && obj/shell/Vtb_shell $$t 4 out/shell/$$t || exit 1; \
		for f in out/shell/$$t/*.ppm; do convert "$$f" "$${f%.ppm}.png" && rm "$$f"; done; \
	done

clean:
	rm -rf obj out

# CPU harness. MCL86 comes from the fetch cache (scripts/fetch.sh); its
# microcode file is read from the working directory.
$(MCL86):
	$(ROOT)/scripts/fetch.sh $(subst $(CACHE)/,,$@)

obj/mcl86/Vtb_mcl86: $(MCL86) cpu/tb_mcl86.sv cpu/tb_cpu.cpp
	mkdir -p obj/mcl86
	$(VERILATOR) $(VFLAGS) -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-CASEINCOMPLETE \
		--top-module tb_mcl86 -Mdir obj/mcl86 $(MCL86) cpu/tb_mcl86.sv cpu/tb_cpu.cpp \
		-o Vtb_mcl86
	cp $(CACHE)/mcl86/mcl86_ucode.mem obj/mcl86/

N   ?= 200
OPS ?= $(shell python3 -I cpu/singlestep.py list 8088)

cpu8088: obj/mcl86/Vtb_mcl86
	mkdir -p out/cpu8088
	@pass=0; fail=0; for op in $(OPS); do \
		python3 -I cpu/singlestep.py convert 8088 $$op out/cpu8088/$$op.sst -n $(N) 2>/dev/null || continue; \
		if (cd obj/mcl86 && ./Vtb_mcl86 ../../out/cpu8088/$$op.sst) > out/cpu8088/$$op.log 2>&1; \
		then pass=$$((pass+1)); else fail=$$((fail+1)); echo "$$op: $$(tail -1 out/cpu8088/$$op.log)"; fi; \
	done; echo "opcodes passed: $$pass, failed: $$fail"
