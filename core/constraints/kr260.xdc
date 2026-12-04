# The KR260 carrier's LEDs on the PL, driven by AXI GPIO channel 1 (pc-run's
# disk lights, sw/pc-run/disk.cpp), from kr260_carrier and kr260_som's board
# files: 1-0 the user LEDs UF2-UF1 (som240_1_d14/d13), 3-2 the SFP cage's
# (som240_1_a13/a12), 6-4 GEM2's (som240_1_b5/b4/b1), 9-7 GEM3's
# (som240_2_b18/d22/d21): the PL Ethernet ports', which this design leaves
# unused
set_property PACKAGE_PIN F8 [get_ports {led[0]}]
set_property PACKAGE_PIN E8 [get_ports {led[1]}]
set_property PACKAGE_PIN G8 [get_ports {led[2]}]
set_property PACKAGE_PIN F7 [get_ports {led[3]}]
set_property PACKAGE_PIN C1 [get_ports {led[4]}]
set_property PACKAGE_PIN E4 [get_ports {led[5]}]
set_property PACKAGE_PIN E3 [get_ports {led[6]}]
set_property PACKAGE_PIN R7 [get_ports {led[7]}]
set_property PACKAGE_PIN T7 [get_ports {led[8]}]
set_property PACKAGE_PIN L1 [get_ports {led[9]}]
set_property IOSTANDARD LVCMOS18 [get_ports {led[*]}]


# DP video reference clock from the PS, used by video_pattern and looped back
# as the DP live video clock. Linux sets it to the mode's pixel clock
# (148.5 MHz for 1080p60); the PS IP does not constrain it.
create_clock -name dp_video_ref -period 6.734 [get_pins -hier -filter {NAME =~ *PS8_i/DPVIDEOREFCLK}]

