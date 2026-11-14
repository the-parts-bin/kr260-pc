// Simulation top: the 1080p60 output timing (video_pattern) feeding the
// platform shell, as in the block design. The C++ harness (tb_shell.cpp)
// drives the clocks, the register bus and the frame buffer memory.
//
// A second test card in its own clock domain (m_clk) stands in for the
// machine's video card: VGA 640x480 timing at 25.175 MHz. The byte
// channels are looped back in the machine domain: channel 0 returns each
// byte plus one, channel 1 its complement. blk_tester drives the disk
// mailbox from the machine side.
module tb_shell (
    input  wire         clk,
    input  wire         resetn,
    input  wire         dp_ref_clk,
    input  wire         m_clk,
    input  wire         m_ilace,        // the machine's test card interlaced

    input  wire  [12:0] s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output wire         s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [12:0] s_axi_araddr,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire  [31:0] s_axi_rdata,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready,

    output wire  [39:0] m_axi_awaddr,
    output wire   [7:0] m_axi_awlen,
    output wire         m_axi_awvalid,
    input  wire         m_axi_awready,
    output wire [127:0] m_axi_wdata,
    output wire         m_axi_wlast,
    output wire         m_axi_wvalid,
    input  wire         m_axi_wready,
    input  wire         m_axi_bvalid,
    output wire         m_axi_bready,
    output wire  [39:0] m_axi_araddr,
    output wire   [7:0] m_axi_arlen,
    output wire         m_axi_arvalid,
    input  wire         m_axi_arready,
    input  wire [127:0] m_axi_rdata,
    input  wire         m_axi_rlast,
    input  wire         m_axi_rvalid,
    output wire         m_axi_rready,

    output wire         blk_pass,
    output wire         blk_fail,
    output logic [15:0] cd_got,         // CD samples the machine side took
    output logic [15:0] cd_bad,         // ...not {n, ~n}
    output wire         irq,

    output wire         vid_clk,
    output wire         vid_hs,
    output wire         vid_vs,
    output wire         vid_de,
    output wire  [35:0] vid_pixel
);
    wire        p_hs, p_vs, p_de;
    wire [35:0] p_pixel;

    video_pattern vpg (
        .ref_clk(dp_ref_clk), .vid_clk(vid_clk),
        .hsync(p_hs), .vsync(p_vs), .de(p_de), .pixel(p_pixel),
        .ctrl(32'hFFFFFF40), .status()
    );

    wire        m_ce, m_hs, m_vs, m_blank;
    wire [23:0] m_rgb;
    testcard mtc (
        .clk(m_clk), .rst(!resetn), .enable(1'b1),
        .dot_inc(32'(longint'(25.175 / 57.272727 * 4294967296.0))),
        .h_total(800), .h_active(640), .h_blank_start(648), .h_blank_end(792),
        .h_sync_start(656), .h_sync_end(752),
        .v_total(525), .v_active(480), .v_blank_start(488), .v_blank_end(517),
        .v_sync_start(490), .v_sync_end(492),
        .hs_neg(1'b1), .vs_neg(1'b1), .border(24'haa0000), .interlace(m_ilace),
        .ce(m_ce), .hs(m_hs), .vs(m_vs), .blank(m_blank), .rgb(m_rgb)
    );

    wire  [1:0] m_in_valid, m_out_ready;
    wire [15:0] m_in_data;
    wire  [1:0] loop = m_in_valid & m_out_ready;

    wire        b_req, b_write, b_done, b_err, b_idle, b_we;
    wire  [3:0] b_count;
    wire [31:0] b_lba;
    wire [11:0] b_addr;
    wire  [7:0] b_wdata, b_rdata;

    blk_tester bt (
        .clk(m_clk), .rst(!resetn),
        .req(b_req), .write(b_write), .count(b_count), .lba(b_lba),
        .done(b_done), .err(b_err), .idle(b_idle),
        .addr(b_addr), .we(b_we), .wdata(b_wdata), .rdata(b_rdata),
        .pass(blk_pass), .fail(blk_fail)
    );

    // CD audio: a sample taken every 8 clocks while there is one, checked
    // against {n, ~n} a clock later (the FIFO's block RAM read)
    wire        cd_valid;
    wire [31:0] cd_data;
    logic       cd_take, cd_took;
    logic [2:0] cd_div;
    always_ff @(posedge m_clk) begin
        cd_div <= cd_div + 1'b1;
        cd_take <= cd_div == 0 && cd_valid && !cd_take;
        cd_took <= cd_take;
        if (cd_took) begin
            cd_got <= cd_got + 1'b1;
            if (cd_data != {cd_got, ~cd_got})
                cd_bad <= cd_bad + 1'b1;
        end
        if (!resetn) begin
            cd_div <= 0;
            cd_take <= 0;
            cd_took <= 0;
            cd_got <= 0;
            cd_bad <= 0;
        end
    end

    pc_shell shell (
        .clk(clk), .resetn(resetn),
        .s_axi_awaddr(s_axi_awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready), .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(4'hf),
        .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready), .s_axi_bresp(),
        .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready), .s_axi_rdata(s_axi_rdata), .s_axi_rresp(),
        .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .m_axi_vid_awaddr(m_axi_awaddr), .m_axi_vid_awlen(m_axi_awlen),
        .m_axi_vid_awsize(), .m_axi_vid_awburst(), .m_axi_vid_awcache(), .m_axi_vid_awprot(),
        .m_axi_vid_awvalid(m_axi_awvalid), .m_axi_vid_awready(m_axi_awready),
        .m_axi_vid_wdata(m_axi_wdata), .m_axi_vid_wstrb(), .m_axi_vid_wlast(m_axi_wlast),
        .m_axi_vid_wvalid(m_axi_wvalid), .m_axi_vid_wready(m_axi_wready),
        .m_axi_vid_bresp(2'd0), .m_axi_vid_bvalid(m_axi_bvalid), .m_axi_vid_bready(m_axi_bready),
        .m_axi_vid_araddr(m_axi_araddr), .m_axi_vid_arlen(m_axi_arlen),
        .m_axi_vid_arsize(), .m_axi_vid_arburst(), .m_axi_vid_arcache(), .m_axi_vid_arprot(),
        .m_axi_vid_arvalid(m_axi_arvalid), .m_axi_vid_arready(m_axi_arready),
        .m_axi_vid_rdata(m_axi_rdata), .m_axi_vid_rresp(2'd0), .m_axi_vid_rlast(m_axi_rlast),
        .m_axi_vid_rvalid(m_axi_rvalid), .m_axi_vid_rready(m_axi_rready),
        .m_vid_clk(m_clk), .m_vid_ce(m_ce), .m_vid_hs(m_hs), .m_vid_vs(m_vs),
        .m_vid_blank(m_blank), .m_vid_rgb(m_rgb),
        .m_clk(m_clk), .m_in_valid(m_in_valid), .m_in_data(m_in_data), .m_in_ready(loop),
        .m_out_valid(loop), .m_out_data({~m_in_data[15:8], m_in_data[7:0] + 8'd1}),
        .m_out_ready(m_out_ready),
        .m_cd_valid(cd_valid), .m_cd_data(cd_data), .m_cd_take(cd_take),
        .m_blk_req(b_req), .m_blk_write(b_write), .m_blk_dev(2'd1), .m_blk_count(b_count),
        .m_blk_lba(b_lba), .m_blk_kind(1'b0), .m_blk_ext(64'd0), .m_blk_resp(),
        .m_blk_done(b_done), .m_blk_err(b_err), .m_blk_idle(b_idle),
        .m_blk_addr(b_addr), .m_blk_we(b_we), .m_blk_wdata(b_wdata), .m_blk_rdata(b_rdata),
        .irq(irq),
        .m_rst_o(), .m_cfg0(), .m_cfg1(), .m_cfg2(), .m_cfg3(), .m_cfg4(), .m_post(8'd0),
        .m_ld_we(), .m_ld_font(), .m_ld_addr(), .m_ld_data(),
        .m_aud_valid(1'b0), .m_aud_l(16'd0), .m_aud_r(16'd0),
        .aud_clk(clk), .m_axis_aud_tdata(), .m_axis_aud_tid(), .m_axis_aud_tvalid(),
        .m_axis_aud_tready(1'b1),
        .vid_clk(vid_clk),
        .vid_hs_i(p_hs), .vid_vs_i(p_vs), .vid_de_i(p_de), .vid_pixel_i(p_pixel),
        .vid_hs_o(vid_hs), .vid_vs_o(vid_vs), .vid_de_o(vid_de), .vid_pixel_o(vid_pixel)
    );
endmodule
