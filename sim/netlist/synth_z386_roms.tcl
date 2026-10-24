# Synthesises z386's two ROM holders out of context (ucode_rom: the
# microcode; decoder: the PLA entry ROM), both loaded with $readmemh, the
# construct Vivado mis-synthesised in the exact XT (docs/M2.md), and writes
# their netlists for sim/z386/tb_rom_diff.sv:
#   vivado -mode batch -source synth_z386_roms.tcl -tclargs Z386_DIR OUT_DIR
# Run from OUT_DIR: z386 loads its ROM images by relative path.
lassign $argv z386 out
foreach top {ucode_rom decoder} {
    read_verilog -sv [list $z386/z386_pkg.sv $z386/$top.sv]
    set_property include_dirs [list $z386] [current_fileset]
    synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context
    write_verilog -force -mode funcsim $out/${top}_net.v
    report_utilization -file $out/${top}_util.rpt
    close_design
    remove_files [get_files]
}
