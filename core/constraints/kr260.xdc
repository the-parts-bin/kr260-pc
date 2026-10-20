# KR260 carrier user LEDs, driven by AXI GPIO channel 1 (som240_1_d13 / som240_1_d14), see kr260_carrier board.xml
set_property PACKAGE_PIN F8 [get_ports {led[0]}]
set_property PACKAGE_PIN E8 [get_ports {led[1]}]
set_property IOSTANDARD LVCMOS18 [get_ports {led[*]}]


# DP video reference clock from the PS, used by video_pattern and looped back
# as the DP live video clock. Linux sets it to the mode's pixel clock
# (148.5 MHz for 1080p60); the PS IP does not constrain it.
create_clock -name dp_video_ref -period 6.734 [get_pins -hier -filter {NAME =~ *PS8_i/DPVIDEOREFCLK}]

