// Simulation top: the 1080p60 output timing (video_pattern) feeding the
// platform shell, as in the block design. The C++ harness (tb_shell.cpp)
// drives the clocks, the register bus and the frame buffer memory.
module tb_shell (
    input  wire         clk,
    input  wire         resetn,
    input  wire         dp_ref_clk,

    input  wire  [11:0] s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output wire         s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [11:0] s_axi_araddr,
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
        .vid_clk(vid_clk),
        .vid_hs_i(p_hs), .vid_vs_i(p_vs), .vid_de_i(p_de), .vid_pixel_i(p_pixel),
        .vid_hs_o(vid_hs), .vid_vs_o(vid_vs), .vid_de_o(vid_de), .vid_pixel_o(vid_pixel)
    );
endmodule
