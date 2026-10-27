// Simulation top for the XT machine (tb_xt.cpp drives everything). The
// disk mailbox is the shell's (rtl/io/blk_mailbox.sv) with both sides on
// the machine clock; tb_xt.cpp serves it from an image file like pc-run.
`default_nettype none

module tb_xt #(
    parameter bit EXACT_CPU = 0,        // see xt_machine
    parameter string UCODE_DIR = "ucode",
    parameter int RAM_BYTES = 655360,
    parameter bit HAS_MDA = 1,
    parameter bit HAS_EGA = 0,
    parameter bit HAS_VGA = 0
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         ld_we,
    input  wire         ld_font,
    input  wire  [19:0] ld_addr,
    input  wire   [7:0] ld_data,
    input  wire   [7:0] sw1,
    input  wire         composite,
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output wire         kbd_ready,
    input  wire         mouse_valid,
    input  wire   [7:0] mouse_data,
    output wire         mouse_ready,
    output wire         e9_valid,
    output wire   [7:0] e9_data,
    input  wire  [27:0] hd_sectors,
    input  wire  [31:0] fd_media0,
    input  wire  [31:0] fd_media1,
    output wire         vid_ce,
    output wire         vid_hs,
    output wire         vid_vs,
    output wire         vid_blank,
    output wire  [23:0] vid_rgb,
    output wire         speaker,
    output wire         aud_valid,
    output wire  [15:0] aud_l,
    output wire  [15:0] aud_r,
    output wire   [7:0] post_code,
    output wire         dbg_cyc,
    output wire   [2:0] dbg_type,
    output wire  [19:0] dbg_addr,
    output wire   [7:0] dbg_data,
    output wire   [7:0] dbg_dma,
    output wire         dbg_cpu_ce,
    output wire  [55:0] dbg_cpu,
    output wire  [10:0] dbg_fdc,
    output wire  [63:0] dbg_cga,
    output wire  [63:0] dbg_cga2,
    output wire [143:0] dbg_crtc,

    // Disk mailbox, host side
    output wire         blk_pending,
    output wire         blk_write,
    output wire   [1:0] blk_dev,
    output wire   [3:0] blk_count,
    output wire  [31:0] blk_lba,
    input  wire         blk_ack,
    input  wire         blk_err,
    input  wire   [9:0] blk_addr,
    input  wire         blk_we,
    input  wire  [31:0] blk_wdata,
    output wire  [31:0] blk_rdata
);
    wire        m_blk_req, m_blk_write, m_blk_done, m_blk_err, m_blk_idle, m_blk_we;
    wire  [1:0] m_blk_dev;
    wire  [3:0] m_blk_count;
    wire [31:0] m_blk_lba;
    wire [11:0] m_blk_addr;
    wire  [7:0] m_blk_wdata, m_blk_rdata;

    // Reset through a register: logic that hangs combinationally off a
    // top-level input is evaluated again on every eval() (Verilator's input
    // region), much of the CPU through its reset. The machine leaves reset
    // one clock later.
    logic rst_q = 1;
    always_ff @(posedge clk)
        rst_q <= rst;

    xt_machine #(.EXACT_CPU(EXACT_CPU), .UCODE_DIR(UCODE_DIR), .RAM_BYTES(RAM_BYTES), .HAS_MDA(HAS_MDA),
                 .HAS_EGA(HAS_EGA), .HAS_VGA(HAS_VGA)) m (.*, .rst(rst_q));

    blk_mailbox mb (
        .clk(clk), .rst(rst),
        .pending(blk_pending), .req_write(blk_write), .req_dev(blk_dev),
        .req_count(blk_count), .req_lba(blk_lba), .req_kind(), .req_ext(),
        .ack(blk_ack), .ack_err(blk_err), .resp(96'd0),
        .h_addr(blk_addr), .h_we(blk_we), .h_wdata(blk_wdata), .h_rdata(blk_rdata),
        .m_clk(clk), .m_rst(rst),
        .m_req(m_blk_req), .m_write(m_blk_write), .m_dev(m_blk_dev),
        .m_count(m_blk_count), .m_lba(m_blk_lba), .m_kind(1'b0), .m_ext(64'd0),
        .m_done(m_blk_done), .m_err(m_blk_err), .m_resp(), .m_idle(m_blk_idle),
        .m_addr(m_blk_addr), .m_we(m_blk_we), .m_wdata(m_blk_wdata), .m_rdata(m_blk_rdata)
    );
endmodule

`default_nettype wire
