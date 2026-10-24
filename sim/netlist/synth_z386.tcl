# Synthesises z386 out of context for the K26 at the machine clock (57.27
# MHz), places and routes it, reports its size and timing, and writes its
# netlist for simulation (docs/M4.md, the 386):
#   vivado -mode batch -source synth_z386.tcl -tclargs Z386_DIR OUT_DIR
# Run from OUT_DIR: z386 loads its ROM images by relative path.
lassign $argv z386 out
set part xck26-sfvc784-2LV-c
# Our L1 caches (rtl/cpu/z386: RAM arrays Vivado infers), upstream's rest
set ours [file normalize [file dirname [info script]]/../../rtl/cpu/z386]
read_verilog -sv [list $z386/z386_pkg.sv $z386/z386.sv $z386/decoder.sv $z386/alu.sv \
    $z386/biu.sv $z386/prefetch.sv $z386/paging_unit.sv $z386/paging_tlb.sv \
    $z386/paging_walker.sv $ours/l1_cache.sv $ours/l1_icache.sv $z386/dsp_mul.sv \
    $z386/protection.sv $z386/segmentation_unit.sv $z386/ucode_rom.sv]
set_property include_dirs [list $z386] [current_fileset]
synth_design -top z386 -part $part -mode out_of_context
create_clock -name clk -period 17.461 [get_ports clk]
report_utilization -file $out/z386_synth_util.rpt
write_verilog -force -mode funcsim $out/z386_net.v
opt_design
place_design
route_design
report_utilization -file $out/z386_util.rpt
report_utilization -hierarchical -file $out/z386_util_hier.rpt
report_timing_summary -file $out/z386_timing.rpt
