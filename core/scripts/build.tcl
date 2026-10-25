# Synthesizes, implements and writes the bitstream + XSA into out/.
#   vivado -mode batch -source scripts/build.tcl

set root [file normalize [file dirname [info script]]/..]
set jobs [expr {[info exists ::env(JOBS)] ? $::env(JOBS) : 8}]

open_project $root/build/core.xpr
# Block design module references do not notice changes to their sources
set refs [get_ips -quiet -filter {IPDEF =~ "*:module_ref:*"}]
if {[llength $refs]} {
    update_module_reference $refs
}
reset_run synth_1
# IMPL_STRATEGY: another implementation strategy, for a build that misses
# timing narrowly (e.g. Performance_ExplorePostRoutePhysOpt); set first, as
# it resets the steps' options
if {[info exists ::env(IMPL_STRATEGY)] && $::env(IMPL_STRATEGY) ne ""} {
    set_property strategy $::env(IMPL_STRATEGY) [get_runs impl_1]
} else {
    set_property strategy {Vivado Implementation Defaults} [get_runs impl_1]
}
# Also write a .bin, the format the Linux FPGA manager loads
set_property STEPS.WRITE_BITSTREAM.ARGS.BIN_FILE true [get_runs impl_1]
launch_runs impl_1 -to_step write_bitstream -jobs $jobs
wait_on_run impl_1

if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "Implementation failed, see $root/build/core.runs/impl_1"
}

file mkdir $root/out
open_run impl_1
report_timing_summary -file $root/out/timing_summary.rpt
report_utilization    -file $root/out/utilization.rpt
file copy -force [glob $root/build/core.runs/impl_1/*.bit] $root/out/core.bit
file copy -force [glob $root/build/core.runs/impl_1/*.bin] $root/out/core.bin
write_hw_platform -fixed -include_bit -force $root/out/core.xsa
close_project
