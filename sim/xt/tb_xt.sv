// Simulation top for the XT machine (tb_xt.cpp drives everything)
`default_nettype none

module tb_xt (
    input  wire         clk,
    input  wire         rst,
    input  wire         ld_we,
    input  wire         ld_font,
    input  wire  [19:0] ld_addr,
    input  wire   [7:0] ld_data,
    input  wire   [7:0] sw1,
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output wire         kbd_ready,
    output wire         vid_ce,
    output wire         vid_hs,
    output wire         vid_vs,
    output wire         vid_blank,
    output wire  [23:0] vid_rgb,
    output wire         speaker,
    output wire   [7:0] post_code,
    output wire         dbg_cyc,
    output wire   [2:0] dbg_type,
    output wire  [19:0] dbg_addr,
    output wire   [7:0] dbg_data
);
    xt_machine m (.*);
endmodule

`default_nettype wire
