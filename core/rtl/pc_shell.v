// Platform shell: everything between the PS and an emulated machine.
//   - registers (shell_regs) on M_AXI_HPM0_LPD at 0x8002_0000
//   - virtual monitor: captures the machine's raster into DDR over
//     S_AXI_HP1_FPD and scans it out, scaled, into the DP live video stream
//   - a test card that stands in for the machine's video card
//
// Verilog-2001 top level so it can be a block design module reference; the
// logic is in the SystemVerilog modules below it.
module pc_shell (
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi:m_axi_vid, ASSOCIATED_RESET resetn" *)
    input  wire         clk,
    input  wire         resetn,

    // Registers
    input  wire  [11:0] s_axi_awaddr,
    input  wire   [2:0] s_axi_awprot,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire   [3:0] s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output wire   [1:0] s_axi_bresp,
    output wire         s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [11:0] s_axi_araddr,
    input  wire   [2:0] s_axi_arprot,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire  [31:0] s_axi_rdata,
    output wire   [1:0] s_axi_rresp,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready,

    // Frame buffer memory (AXI4, 128 bit)
    output wire  [39:0] m_axi_vid_awaddr,
    output wire   [7:0] m_axi_vid_awlen,
    output wire   [2:0] m_axi_vid_awsize,
    output wire   [1:0] m_axi_vid_awburst,
    output wire   [3:0] m_axi_vid_awcache,
    output wire   [2:0] m_axi_vid_awprot,
    output wire         m_axi_vid_awvalid,
    input  wire         m_axi_vid_awready,
    output wire [127:0] m_axi_vid_wdata,
    output wire  [15:0] m_axi_vid_wstrb,
    output wire         m_axi_vid_wlast,
    output wire         m_axi_vid_wvalid,
    input  wire         m_axi_vid_wready,
    input  wire   [1:0] m_axi_vid_bresp,
    input  wire         m_axi_vid_bvalid,
    output wire         m_axi_vid_bready,
    output wire  [39:0] m_axi_vid_araddr,
    output wire   [7:0] m_axi_vid_arlen,
    output wire   [2:0] m_axi_vid_arsize,
    output wire   [1:0] m_axi_vid_arburst,
    output wire   [3:0] m_axi_vid_arcache,
    output wire   [2:0] m_axi_vid_arprot,
    output wire         m_axi_vid_arvalid,
    input  wire         m_axi_vid_arready,
    input  wire [127:0] m_axi_vid_rdata,
    input  wire   [1:0] m_axi_vid_rresp,
    input  wire         m_axi_vid_rlast,
    input  wire         m_axi_vid_rvalid,
    output wire         m_axi_vid_rready,

    // Video: the output timing source (video_pattern) in, DP live video out
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 vid_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "FREQ_HZ 148500000" *)
    input  wire         vid_clk,
    input  wire         vid_hs_i,
    input  wire         vid_vs_i,
    input  wire         vid_de_i,
    input  wire  [35:0] vid_pixel_i,
    output wire         vid_hs_o,
    output wire         vid_vs_o,
    output wire         vid_de_o,
    output wire  [35:0] vid_pixel_o
);
    wire rst = !resetn;

    wire        cap_en, scan_en, tc_en;
    wire [39:0] fb_base;
    wire [11:0] out_x0, out_w;
    wire [10:0] out_y0, out_h;
    wire [31:0] tc_dot;
    wire [11:0] tc_h_total, tc_h_active, tc_h_blank_start, tc_h_blank_end;
    wire [11:0] tc_h_sync_start, tc_h_sync_end;
    wire [10:0] tc_v_total, tc_v_active, tc_v_blank_start, tc_v_blank_end;
    wire [10:0] tc_v_sync_start, tc_v_sync_end;
    wire        tc_hs_neg, tc_vs_neg;
    wire [23:0] tc_border;

    wire        pub_toggle, pub_valid;
    wire  [1:0] pub_buf;
    wire [11:0] pub_w;
    wire [10:0] pub_h;
    wire        rd_toggle;
    wire  [1:0] rd_buf;
    wire        hs_pol, vs_pol;
    wire [11:0] m_htotal, m_hstart;
    wire [10:0] m_vtotal, m_vstart;
    wire [15:0] m_line_period;
    wire [23:0] m_frame_period;
    wire [31:0] m_frames, m_overruns, out_frames, out_underruns;

    shell_regs regs (
        .clk(clk), .rst(rst),
        .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready), .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready), .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready), .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .cap_en(cap_en), .scan_en(scan_en), .tc_en(tc_en), .fb_base(fb_base),
        .out_x0(out_x0), .out_w(out_w), .out_y0(out_y0), .out_h(out_h),
        .tc_dot(tc_dot),
        .tc_h_total(tc_h_total), .tc_h_active(tc_h_active),
        .tc_h_blank_start(tc_h_blank_start), .tc_h_blank_end(tc_h_blank_end),
        .tc_h_sync_start(tc_h_sync_start), .tc_h_sync_end(tc_h_sync_end),
        .tc_v_total(tc_v_total), .tc_v_active(tc_v_active),
        .tc_v_blank_start(tc_v_blank_start), .tc_v_blank_end(tc_v_blank_end),
        .tc_v_sync_start(tc_v_sync_start), .tc_v_sync_end(tc_v_sync_end),
        .tc_hs_neg(tc_hs_neg), .tc_vs_neg(tc_vs_neg), .tc_border(tc_border),
        .sig_valid(pub_valid), .hs_pol(hs_pol), .vs_pol(vs_pol), .cap_buf(pub_buf),
        .cap_w(pub_w), .cap_h(pub_h),
        .m_htotal(m_htotal), .m_hstart(m_hstart), .m_vtotal(m_vtotal), .m_vstart(m_vstart),
        .m_line_period(m_line_period), .m_frame_period(m_frame_period),
        .m_frames(m_frames), .m_overruns(m_overruns),
        .out_frames(out_frames), .out_underruns(out_underruns)
    );

    // Raster source (only the test card for now)
    wire        r_ce, r_hs, r_vs, r_blank;
    wire [23:0] r_rgb;

    testcard tc (
        .clk(clk), .rst(rst), .enable(tc_en),
        .dot_inc(tc_dot),
        .h_total(tc_h_total), .h_active(tc_h_active),
        .h_blank_start(tc_h_blank_start), .h_blank_end(tc_h_blank_end),
        .h_sync_start(tc_h_sync_start), .h_sync_end(tc_h_sync_end),
        .v_total(tc_v_total), .v_active(tc_v_active),
        .v_blank_start(tc_v_blank_start), .v_blank_end(tc_v_blank_end),
        .v_sync_start(tc_v_sync_start), .v_sync_end(tc_v_sync_end),
        .hs_neg(tc_hs_neg), .vs_neg(tc_vs_neg), .border(tc_border),
        .ce(r_ce), .hs(r_hs), .vs(r_vs), .blank(r_blank), .rgb(r_rgb)
    );

    vmon_capture cap (
        .clk(clk), .rst(rst), .enable(cap_en), .fb_base(fb_base),
        .ce(r_ce), .hs(r_hs), .vs(r_vs), .blank(r_blank), .rgb(r_rgb),
        .pub_toggle(pub_toggle), .pub_valid(pub_valid), .pub_buf(pub_buf),
        .pub_w(pub_w), .pub_h(pub_h),
        .rd_toggle(rd_toggle), .rd_buf(rd_buf),
        .hs_pol(hs_pol), .vs_pol(vs_pol),
        .m_htotal(m_htotal), .m_vtotal(m_vtotal), .m_hstart(m_hstart), .m_vstart(m_vstart),
        .m_line_period(m_line_period), .m_frame_period(m_frame_period),
        .m_frames(m_frames), .m_overruns(m_overruns),
        .m_axi_awaddr(m_axi_vid_awaddr), .m_axi_awlen(m_axi_vid_awlen),
        .m_axi_awvalid(m_axi_vid_awvalid), .m_axi_awready(m_axi_vid_awready),
        .m_axi_wdata(m_axi_vid_wdata), .m_axi_wlast(m_axi_vid_wlast),
        .m_axi_wvalid(m_axi_vid_wvalid), .m_axi_wready(m_axi_vid_wready),
        .m_axi_bvalid(m_axi_vid_bvalid), .m_axi_bready(m_axi_vid_bready)
    );

    vmon_scanout scan (
        .clk(clk), .rst(rst), .fb_base(fb_base), .m_underruns(out_underruns),
        .pub_toggle(pub_toggle), .pub_valid(pub_valid), .pub_buf(pub_buf),
        .pub_w(pub_w), .pub_h(pub_h),
        .rd_toggle(rd_toggle), .rd_buf(rd_buf),
        .m_axi_araddr(m_axi_vid_araddr), .m_axi_arlen(m_axi_vid_arlen),
        .m_axi_arvalid(m_axi_vid_arvalid), .m_axi_arready(m_axi_vid_arready),
        .m_axi_rdata(m_axi_vid_rdata), .m_axi_rvalid(m_axi_vid_rvalid),
        .m_axi_rready(m_axi_vid_rready),
        .vclk(vid_clk), .enable(scan_en),
        .out_x0(out_x0), .out_w(out_w), .out_y0(out_y0), .out_h(out_h),
        .v_frames(out_frames),
        .hs_i(vid_hs_i), .vs_i(vid_vs_i), .de_i(vid_de_i), .pix_i(vid_pixel_i),
        .hs_o(vid_hs_o), .vs_o(vid_vs_o), .de_o(vid_de_o), .pix_o(vid_pixel_o)
    );

    // Fixed AXI attributes: 16-byte beats, incrementing bursts, normal
    // non-cacheable bufferable memory
    assign m_axi_vid_awsize  = 3'b100;
    assign m_axi_vid_awburst = 2'b01;
    assign m_axi_vid_awcache = 4'b0011;
    assign m_axi_vid_awprot  = 3'b000;
    assign m_axi_vid_wstrb   = 16'hffff;
    assign m_axi_vid_arsize  = 3'b100;
    assign m_axi_vid_arburst = 2'b01;
    assign m_axi_vid_arcache = 4'b0011;
    assign m_axi_vid_arprot  = 3'b000;
endmodule
