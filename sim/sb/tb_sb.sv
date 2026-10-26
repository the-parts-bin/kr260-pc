// The Sound Blaster Pro (rtl/audio/sb_pro.sv) for tb_sb.cpp, which plays
// the 8237's part of the DMA
`default_nettype none

module tb_sb (
    input  wire         clk,
    input  wire         rst,
    input  wire   [3:0] a,
    input  wire         rd,
    input  wire         wr,
    input  wire   [7:0] wdata,
    output wire   [7:0] rdata,
    output wire         irq,
    output wire         drq,
    input  wire         dack,
    input  wire         dma_done,
    input  wire   [7:0] dma_rdata,
    output wire   [7:0] dma_wdata,
    input  wire  signed [15:0] fm_l,
    input  wire  signed [15:0] fm_r,
    output wire  signed [15:0] out_l,
    output wire  signed [15:0] out_r
);
    sb_pro sb (.*);
endmodule

`default_nettype wire
