# Synthesises cpu8088 out of context in the core project (as the board build
# does) and writes its netlist for simulation:
#   vivado -mode batch -source synth_cpu.tcl -tclargs OUT.v
open_project -read_only [file normalize [file dirname [info script]]/../../core/build/core.xpr]
synth_design -top cpu8088 -part [get_property PART [current_project]] -mode out_of_context \
    -generic UCODE_DIR=\"\"
write_verilog -force -mode funcsim [lindex $argv 0]
