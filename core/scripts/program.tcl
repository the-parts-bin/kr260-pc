# Loads the bitstream over JTAG and initializes the PS so the PL clock and
# reset are running (Vivado's hardware manager alone does not run psu_init).
#   xsdb scripts/program.tcl

set root [file normalize [file dirname [info script]]/..]
set tmp  $root/build/xsa
file delete -force $tmp
file mkdir $tmp
exec unzip -o -q $root/out/core.xsa -d $tmp

connect
targets -set -nocase -filter {name =~ "*PSU*"}
rst -system
after 1000
fpga -file $root/out/core.bit
targets -set -nocase -filter {name =~ "*PSU*"}
source $tmp/psu_init.tcl
psu_init
after 500
psu_ps_pl_isolation_removal
psu_ps_pl_reset_config
puts "Programmed $root/out/core.bit"
disconnect
