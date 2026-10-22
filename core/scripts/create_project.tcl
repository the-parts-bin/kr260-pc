# Creates the Vivado project in build/ with a block design containing the
# Zynq UltraScale+ PS (KR260 board preset) and, on M_AXI_HPM0_LPD:
#   0x8000_0000  AXI GPIO for the R5s: channel 1 drives the two user LEDs,
#                channel 2 reads the pl_counter cycle counter
#   0x8001_0000  AXI GPIO: video_pattern control/status (R5 core 1)
#   0x8002_0000  pc_core (shell) registers (Linux, sw/kmod/pcshell.c)
# video_pattern generates the 1080p60 DisplayPort timing (clocked by
# dp_video_ref_clk) and a test pattern; pc_shell replaces the pattern with
# the captured picture (frame buffers in DDR through S_AXI_HP1_FPD) before
# it reaches the DP live video input, which Linux overlays with its graphics
# plane.
#   vivado -mode batch -source scripts/create_project.tcl

set root  [file normalize [file dirname [info script]]/..]
set proj  core
set build $root/build

create_project $proj $build -part xck26-sfvc784-2LV-c -force
set_property board_part xilinx.com:kr260_som:part0:2.0 [current_project]
set_property board_connections {som240_1_connector xilinx.com:kr260_carrier:som240_1_connector:2.0 som240_2_connector xilinx.com:kr260_carrier:som240_2_connector:2.0} [current_project]
set_property target_language Verilog [current_project]

set top [file normalize $root/..]
set cache [expr {[info exists ::env(PC_CACHE)] ? $::env(PC_CACHE) : "$top/cache"}]
set pcxt $cache/pcxt/rtl
if {![file exists $pcxt/8088/mcl86_ucode.mem]} {
    error "$pcxt missing: run scripts/fetch.sh pcxt"
}
set kf $pcxt/KFPC-XT/HDL
add_files -norecurse [concat [list \
    $root/rtl/pl_counter.v \
    $root/rtl/video_pattern.v \
    $root/rtl/pc_core.v \
    $root/rtl/pc_shell.v \
    $root/rtl/shell_regs.sv \
    $top/rtl/common/cdc.sv \
    $top/rtl/common/async_fifo.sv \
    $top/rtl/common/byte_ram.sv \
    $top/rtl/io/host_chan.sv \
    $top/rtl/io/blk_mailbox.sv \
    $top/rtl/video/monitor/raster_cdc.sv \
    $top/rtl/video/monitor/vmon_pkg.sv \
    $top/rtl/video/monitor/vmon_capture.sv \
    $top/rtl/video/monitor/vmon_scanout.sv \
    $top/rtl/video/testcard/testcard.sv \
    $top/rtl/audio/dp_audio_out.sv \
    $top/rtl/audio/pcm_sampler.sv \
    $top/rtl/video/cga/crtc6845.sv \
    $top/rtl/video/cga/cga.sv \
    $top/rtl/video/cga/cga_composite.sv \
    $top/rtl/video/cga/cgax.sv \
    $top/rtl/video/cga/cga_composite_tables.svh \
    $top/rtl/video/mda/mda.sv \
    $top/rtl/chipset/xt/xt_kbd.sv \
    $top/rtl/chipset/xt/pit8253x.sv \
    $top/rtl/chipset/xt/xt_dma.sv \
    $top/rtl/chipset/xt/xt_ppi.sv \
    $top/rtl/chipset/xt/pic8259x.sv \
    $top/rtl/chipset/xt/xt_kbdx.sv \
    $top/rtl/storage/ata_disk.sv \
    $top/rtl/storage/xtide.sv \
    $top/rtl/storage/fdc_bridge.sv \
    $top/rtl/io/blk_arb.sv \
    $pcxt/common/floppy.v \
    $pcxt/common/simple_fifo.v \
    $top/machines/xt/xt_machine.sv \
    $pcxt/8088/mcl86_adder.sv \
    $pcxt/8088/mcl86_ucode.sv \
    $pcxt/8088/mcl86_eu_core.sv \
    $pcxt/8088/mcl86_biu_max.sv \
    $pcxt/8088/wrappers/i8088.sv \
    $pcxt/8088/mcl86_ucode.mem \
] [glob $cache/jtopl/hdl/*.v] [lsearch -all -inline -not [glob $kf/KF8259/HDL/*.sv $kf/KF8253/HDL/*.sv \
    $kf/KF8255/HDL/*.sv $kf/KF8237/HDL/*.sv] *_inst.sv] [glob $kf/KF*/HDL/*.svh]]
set_property include_dirs [list $top/rtl/video/cga $kf/KF8259/HDL $kf/KF8253/HDL $kf/KF8255/HDL $kf/KF8237/HDL] \
    [current_fileset]
# Written for Quartus, which takes SystemVerilog constructs in .v files
set_property file_type SystemVerilog [get_files [list $pcxt/common/floppy.v \
    $pcxt/common/simple_fifo.v]]

add_files -fileset constrs_1 -norecurse [list $root/constraints/kr260.xdc $root/constraints/timing_impl.xdc]
set_property USED_IN_SYNTHESIS false [get_files timing_impl.xdc]

# Block design
create_bd_design system
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e zynq_ps
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e \
    -config {apply_board_preset 1} [get_bd_cells zynq_ps]
# Only the LPD master (M_AXI_HPM0_LPD), which the R5s reach with the lowest
# latency, and one 128-bit HP slave (S_AXI_HP1_FPD = GP3) for the frame
# buffers
set_property -dict [list \
    CONFIG.PSU__USE__M_AXI_GP0 0 \
    CONFIG.PSU__USE__M_AXI_GP1 0 \
    CONFIG.PSU__USE__M_AXI_GP2 1 \
    CONFIG.PSU__USE__S_AXI_GP3 1 \
    CONFIG.PSU__SAXIGP3__DATA_WIDTH 128 \
    CONFIG.PSU__USE__VIDEO 1 \
    CONFIG.PSU__USE__AUDIO 1 \
    CONFIG.PSU__CRF_APB__DP_VIDEO_REF_CTRL__FREQMHZ 148.5 \
    CONFIG.PSU__FPGA_PL0_ENABLE 1 \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ 100 \
] [get_bd_cells zynq_ps]

# Reset comes from proc_sys_reset's own power-on sequence after
# configuration, independent of whoever loads the bitstream (JTAG, FSBL or
# the Linux FPGA manager) and of the state of pl_resetn0.
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant rst_const
set_property CONFIG.CONST_VAL 1 [get_bd_cells rst_const]
create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset rst_pl
connect_bd_net [get_bd_pins zynq_ps/pl_clk0] [get_bd_pins rst_pl/slowest_sync_clk]
connect_bd_net [get_bd_pins rst_const/dout] [get_bd_pins rst_pl/ext_reset_in]

create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio gpio
set_property -dict [list \
    CONFIG.C_GPIO_WIDTH 2 \
    CONFIG.C_ALL_OUTPUTS 1 \
    CONFIG.C_IS_DUAL 1 \
    CONFIG.C_GPIO2_WIDTH 32 \
    CONFIG.C_ALL_INPUTS_2 1 \
] [get_bd_cells gpio]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config [list \
    Master /zynq_ps/M_AXI_HPM0_LPD Slave /gpio/S_AXI \
    Clk_master /zynq_ps/pl_clk0 Clk_slave /zynq_ps/pl_clk0 Clk_xbar /zynq_ps/pl_clk0 \
    intc_ip Auto master_apm 0] [get_bd_intf_pins gpio/S_AXI]
# (automation reuses rst_pl for the AXI resets since it is on pl_clk0)
set_property offset 0x80000000 [get_bd_addr_segs zynq_ps/Data/SEG_gpio_Reg]
set_property range 64K [get_bd_addr_segs zynq_ps/Data/SEG_gpio_Reg]

create_bd_cell -type module -reference pl_counter counter
connect_bd_net [get_bd_pins zynq_ps/pl_clk0] [get_bd_pins counter/clk]
connect_bd_net [get_bd_pins rst_pl/peripheral_aresetn] [get_bd_pins counter/resetn]
connect_bd_net [get_bd_pins counter/count] [get_bd_pins gpio/gpio2_io_i]

make_bd_pins_external -name led [get_bd_pins gpio/gpio_io_o]

# Live video into the DP subsystem through pc_shell; the pixel clock loops
# PS -> PL -> PS
create_bd_cell -type module -reference video_pattern vpg
create_bd_cell -type module -reference pc_core shell
connect_bd_net [get_bd_pins zynq_ps/dp_video_ref_clk] [get_bd_pins vpg/ref_clk]
connect_bd_net [get_bd_pins vpg/vid_clk] [get_bd_pins zynq_ps/dp_video_in_clk] [get_bd_pins shell/vid_clk]
connect_bd_net [get_bd_pins vpg/hsync] [get_bd_pins shell/vid_hs_i]
connect_bd_net [get_bd_pins vpg/vsync] [get_bd_pins shell/vid_vs_i]
connect_bd_net [get_bd_pins vpg/de] [get_bd_pins shell/vid_de_i]
connect_bd_net [get_bd_pins vpg/pixel] [get_bd_pins shell/vid_pixel_i]
connect_bd_net [get_bd_pins shell/vid_hs_o] [get_bd_pins zynq_ps/dp_live_video_in_hsync]
connect_bd_net [get_bd_pins shell/vid_vs_o] [get_bd_pins zynq_ps/dp_live_video_in_vsync]
connect_bd_net [get_bd_pins shell/vid_de_o] [get_bd_pins zynq_ps/dp_live_video_in_de]
connect_bd_net [get_bd_pins shell/vid_pixel_o] [get_bd_pins zynq_ps/dp_live_video_in_pixel1]

# Shell registers at 0x8002_0000, frame buffers through S_AXI_HP1_FPD
connect_bd_net [get_bd_pins zynq_ps/pl_clk0] [get_bd_pins shell/clk] [get_bd_pins zynq_ps/saxihp1_fpd_aclk]
# The machine clock: 4 x 14.31818 MHz = 57.2727 MHz from pl_clk0 (the
# wizard picks the MMCM settings; the result is within a few ppm)
create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz mclk
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ.VALUE_SRC PROPAGATED \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 57.272727 \
    CONFIG.CLKOUT2_USED true \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ 24.576 \
    CONFIG.USE_LOCKED false \
    CONFIG.USE_RESET false \
] [get_bd_cells mclk]
connect_bd_net [get_bd_pins zynq_ps/pl_clk0] [get_bd_pins mclk/clk_in1]
connect_bd_net [get_bd_pins mclk/clk_out1] [get_bd_pins shell/m_clk]
connect_bd_net [get_bd_pins rst_pl/peripheral_aresetn] [get_bd_pins shell/resetn]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config [list \
    Master /zynq_ps/M_AXI_HPM0_LPD Slave /shell/s_axi \
    Clk_master /zynq_ps/pl_clk0 Clk_slave /zynq_ps/pl_clk0 Clk_xbar /zynq_ps/pl_clk0 \
    intc_ip Auto master_apm 0] [get_bd_intf_pins shell/s_axi]
set_property offset 0x80020000 [get_bd_addr_segs zynq_ps/Data/SEG_shell_reg0]
set_property range 8K [get_bd_addr_segs zynq_ps/Data/SEG_shell_reg0]
connect_bd_intf_net [get_bd_intf_pins shell/m_axi_vid] [get_bd_intf_pins zynq_ps/S_AXI_HP1_FPD]
# Machine audio to the DP live audio input (paced by its TREADY)
connect_bd_intf_net [get_bd_intf_pins shell/m_axis_aud] [get_bd_intf_pins zynq_ps/S_AXIS_AUDIO]
# (the stream clock is also the DP audio clock: 512 x 48 kHz = 24.576 MHz,
# the wizard's second output; the PS takes at most 25 MHz there)
connect_bd_net [get_bd_pins mclk/clk_out2] [get_bd_pins zynq_ps/dp_s_axis_audio_clk] [get_bd_pins shell/aud_clk]
assign_bd_address -target_address_space /shell/m_axi_vid [get_bd_addr_segs zynq_ps/SAXIGP3/*]
# Video control/status at 0x8001_0000 (owned by R5 core 1):
#   channel 1 (0x00) status, channel 2 (0x08) control, see video_pattern.v
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio vpg_ctl
set_property -dict [list \
    CONFIG.C_GPIO_WIDTH 32 \
    CONFIG.C_ALL_INPUTS 1 \
    CONFIG.C_IS_DUAL 1 \
    CONFIG.C_GPIO2_WIDTH 32 \
    CONFIG.C_ALL_OUTPUTS_2 1 \
    CONFIG.C_DOUT_DEFAULT_2 0xFFFFFF40 \
] [get_bd_cells vpg_ctl]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config [list \
    Master /zynq_ps/M_AXI_HPM0_LPD Slave /vpg_ctl/S_AXI \
    Clk_master /zynq_ps/pl_clk0 Clk_slave /zynq_ps/pl_clk0 Clk_xbar /zynq_ps/pl_clk0 \
    intc_ip Auto master_apm 0] [get_bd_intf_pins vpg_ctl/S_AXI]
set_property offset 0x80010000 [get_bd_addr_segs zynq_ps/Data/SEG_vpg_ctl_Reg]
set_property range 64K [get_bd_addr_segs zynq_ps/Data/SEG_vpg_ctl_Reg]
connect_bd_net [get_bd_pins vpg/status] [get_bd_pins vpg_ctl/gpio_io_i]
connect_bd_net [get_bd_pins vpg_ctl/gpio2_io_o] [get_bd_pins vpg/ctrl]

# The live graphics input is unused (graphics come from memory)
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant gfx_zero
set_property -dict [list CONFIG.CONST_WIDTH 36 CONFIG.CONST_VAL 0] [get_bd_cells gfx_zero]
connect_bd_net [get_bd_pins gfx_zero/dout] [get_bd_pins zynq_ps/dp_live_gfx_pixel1_in]
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant alpha_zero
set_property -dict [list CONFIG.CONST_WIDTH 8 CONFIG.CONST_VAL 0] [get_bd_cells alpha_zero]
connect_bd_net [get_bd_pins alpha_zero/dout] [get_bd_pins zynq_ps/dp_live_gfx_alpha_in]

validate_bd_design
save_bd_design

set wrapper [make_wrapper -files [get_files system.bd] -top]
add_files -norecurse $wrapper
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1
close_project
