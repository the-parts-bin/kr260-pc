# Power-on resets the board over JTAG so it boots normally from QSPI/SD.
# (rst -system from the PSU target leaves the boot stuck in early boot.)
#   xsdb scripts/reboot.tcl

connect
targets -set -nocase -filter {name =~ "PS TAP"}
rst -por
puts "Board reset, booting from flash"
disconnect
