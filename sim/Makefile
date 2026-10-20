# Verilator simulations.
#   make shell       platform shell: test card -> capture -> DDR -> scanout;
#                    writes out/shell/*.png (DP output frames, frame buffers)

ROOT     := ..
VERILATOR ?= verilator
VFLAGS   := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
            -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
            -Wno-PINCONNECTEMPTY

SHELL_RTL := $(ROOT)/rtl/common/cdc.sv \
             $(ROOT)/rtl/video/monitor/vmon_pkg.sv \
             $(ROOT)/rtl/video/monitor/vmon_capture.sv \
             $(ROOT)/rtl/video/monitor/vmon_scanout.sv \
             $(ROOT)/rtl/video/testcard/testcard.sv \
             $(ROOT)/core/rtl/shell_regs.sv \
             $(ROOT)/core/rtl/pc_shell.v \
             $(ROOT)/core/rtl/video_pattern.v \
             shell/sim_prims.v shell/tb_shell.sv

.PHONY: shell clean

obj/shell/Vtb_shell: $(SHELL_RTL) shell/tb_shell.cpp
	mkdir -p obj/shell
	$(VERILATOR) $(VFLAGS) --top-module tb_shell -Mdir obj/shell \
		$(SHELL_RTL) shell/tb_shell.cpp -o Vtb_shell

shell: obj/shell/Vtb_shell
	mkdir -p out/shell
	obj/shell/Vtb_shell 4 out/shell
	for f in out/shell/*.ppm; do convert "$$f" "$${f%.ppm}.png" && rm "$$f"; done

clean:
	rm -rf obj out
