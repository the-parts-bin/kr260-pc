// The Sound Blaster Pro or 16 (rtl/audio/sb_pro.sv) for tb_sb.cpp, which
// plays the 8237s' part of the DMA
`default_nettype none

module tb_sb #(
    parameter bit SB16 = 0
) (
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
    output wire         drq16,
    input  wire         dack16,
    input  wire         dma16_done,
    input  wire  [15:0] dma16_rdata,
    output wire  [15:0] dma16_wdata,
    input  wire  signed [15:0] fm_l,
    input  wire  signed [15:0] fm_r,
    input  wire  signed [15:0] cd_l,
    input  wire  signed [15:0] cd_r,
    output wire  signed [15:0] out_l,
    output wire  signed [15:0] out_r
);
    sb_pro #(.SB16(SB16)) sb (.*);
endmodule

`default_nettype wire
