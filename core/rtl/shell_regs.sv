// Platform shell registers (AXI4-Lite, 32 bit), at 0x8002_0000. Software
// sees them through the pcshell kernel driver (UIO map 0). Only 32-bit
// accesses are supported (byte enables are ignored).
//
//   0x000 ID            'PCSH' (0x50435348)
//   0x004 VERSION
//   0x008 CTRL          [0] capture  [1] scanout  [2] test card
//   0x00C STATUS        [0] signal present  [1] hsync active low
//                       [2] vsync active low  [5:4] last captured buffer
//   0x010 FB_BASE_LO    frame buffer base (physical, 8 KiB aligned; three
//   0x014 FB_BASE_HI    8 MiB buffers, see vmon_pkg)
//   0x018 SCRATCH
//   0x020 CAP_SIZE      [11:0] width  [26:16] height     (last frame)
//   0x024 CAP_TOTAL     [11:0] pixels/line  [26:16] lines/frame
//   0x028 CAP_ORIGIN    [11:0] first pixel  [26:16] first line
//   0x02C CAP_LINE      clocks per line
//   0x030 CAP_FRAME     clocks per frame
//   0x034 CAP_FRAMES    frames captured
//   0x038 CAP_OVERRUNS  lines dropped
//   0x040 OUT_H         [11:0] x0  [27:16] width        (scanout window)
//   0x044 OUT_V         [10:0] y0  [26:16] height
//   0x048 OUT_FRAMES    output frames
//   0x04C OUT_UNDERRUNS line fetches dropped
//   0x060 TC_DOT        test card dot clock: clk * TC_DOT / 2^32
//   0x064 TC_H0         [11:0] total  [27:16] active
//   0x068 TC_H1         [11:0] blank start  [27:16] blank end
//   0x06C TC_H2         [11:0] sync start  [27:16] sync end
//   0x070 TC_V0..V2     same for lines (11 bits)
//   0x07C TC_MISC       [0] hsync active low  [1] vsync active low
//                       [31:8] border colour
//
// Clocks are the 100 MHz AXI clock. The test card defaults to IBM CGA
// 80-column timing (14.318 MHz dot clock, 912 x 262).
`default_nettype none

module shell_regs #(
    parameter logic [31:0] VERSION = 32'h0000_0001
) (
    input  wire         clk,
    input  wire         rst,

    input  wire  [11:0] s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output logic        s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire   [3:0] s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output logic        s_axi_wready,
    output logic  [1:0] s_axi_bresp,
    output logic        s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [11:0] s_axi_araddr,
    input  wire         s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic  [1:0] s_axi_rresp,
    output logic        s_axi_rvalid,
    input  wire         s_axi_rready,

    // Control
    output logic        cap_en,
    output logic        scan_en,
    output logic        tc_en,
    output logic [39:0] fb_base,
    output logic [11:0] out_x0, out_w,
    output logic [10:0] out_y0, out_h,
    output logic [31:0] tc_dot,
    output logic [11:0] tc_h_total, tc_h_active, tc_h_blank_start, tc_h_blank_end,
    output logic [11:0] tc_h_sync_start, tc_h_sync_end,
    output logic [10:0] tc_v_total, tc_v_active, tc_v_blank_start, tc_v_blank_end,
    output logic [10:0] tc_v_sync_start, tc_v_sync_end,
    output logic        tc_hs_neg, tc_vs_neg,
    output logic [23:0] tc_border,

    // Status
    input  wire         sig_valid,
    input  wire         hs_pol, vs_pol,
    input  wire   [1:0] cap_buf,
    input  wire  [11:0] cap_w,
    input  wire  [10:0] cap_h,
    input  wire  [11:0] m_htotal, m_hstart,
    input  wire  [10:0] m_vtotal, m_vstart,
    input  wire  [15:0] m_line_period,
    input  wire  [23:0] m_frame_period,
    input  wire  [31:0] m_frames, m_overruns,
    input  wire  [31:0] out_frames,             // other clock domain, debug only
    input  wire  [31:0] out_underruns
);
    logic [31:0] scratch;

    // Write: take address and data together
    wire wr = s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid;
    assign s_axi_awready = wr;
    assign s_axi_wready  = wr;
    assign s_axi_bresp   = 2'b00;
    assign s_axi_rresp   = 2'b00;

    always_ff @(posedge clk) begin
        if (s_axi_bvalid && s_axi_bready)
            s_axi_bvalid <= 0;
        if (wr) begin
            s_axi_bvalid <= 1;
            case (s_axi_awaddr[11:2])
            10'h002: {tc_en, scan_en, cap_en} <= s_axi_wdata[2:0];
            10'h004: fb_base[31:0] <= s_axi_wdata & ~32'h1fff;
            10'h005: fb_base[39:32] <= s_axi_wdata[7:0];
            10'h006: scratch <= s_axi_wdata;
            10'h010: {out_w, out_x0} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h011: {out_h, out_y0} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h018: tc_dot <= s_axi_wdata;
            10'h019: {tc_h_active, tc_h_total} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h01a: {tc_h_blank_end, tc_h_blank_start} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h01b: {tc_h_sync_end, tc_h_sync_start} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h01c: {tc_v_active, tc_v_total} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h01d: {tc_v_blank_end, tc_v_blank_start} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h01e: {tc_v_sync_end, tc_v_sync_start} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h01f: {tc_border, tc_vs_neg, tc_hs_neg} <= {s_axi_wdata[31:8], s_axi_wdata[1:0]};
            default: ;
            endcase
        end

        if (rst) begin
            s_axi_bvalid <= 0;
            cap_en <= 0;
            scan_en <= 0;
            tc_en <= 0;
            fb_base <= 0;
            scratch <= 0;
            // 4:3 window centred in 1920x1080
            out_x0 <= 240;
            out_w <= 1440;
            out_y0 <= 0;
            out_h <= 1080;
            // IBM CGA, 80 columns: 14.31818 MHz, 912 x 262, 640 x 200
            // active with a 56-pixel/24-line border around it
            tc_dot <= 32'd614959217;    // 14.31818 / 100 * 2^32
            tc_h_total <= 912;
            tc_h_active <= 640;
            tc_h_blank_start <= 696;
            tc_h_blank_end <= 856;
            tc_h_sync_start <= 720;
            tc_h_sync_end <= 784;
            tc_v_total <= 262;
            tc_v_active <= 200;
            tc_v_blank_start <= 224;
            tc_v_blank_end <= 238;
            tc_v_sync_start <= 224;
            tc_v_sync_end <= 227;
            tc_hs_neg <= 0;
            tc_vs_neg <= 0;
            tc_border <= 24'h0000aa;
        end
    end

    // Read
    assign s_axi_arready = !s_axi_rvalid;
    always_ff @(posedge clk) begin
        if (s_axi_rvalid && s_axi_rready)
            s_axi_rvalid <= 0;
        if (s_axi_arvalid && s_axi_arready) begin
            s_axi_rvalid <= 1;
            case (s_axi_araddr[11:2])
            10'h000: s_axi_rdata <= 32'h50435348;
            10'h001: s_axi_rdata <= VERSION;
            10'h002: s_axi_rdata <= {29'd0, tc_en, scan_en, cap_en};
            10'h003: s_axi_rdata <= {26'd0, cap_buf, 1'b0, vs_pol, hs_pol, sig_valid};
            10'h004: s_axi_rdata <= fb_base[31:0];
            10'h005: s_axi_rdata <= {24'd0, fb_base[39:32]};
            10'h006: s_axi_rdata <= scratch;
            10'h008: s_axi_rdata <= {5'd0, cap_h, 4'd0, cap_w};
            10'h009: s_axi_rdata <= {5'd0, m_vtotal, 4'd0, m_htotal};
            10'h00a: s_axi_rdata <= {5'd0, m_vstart, 4'd0, m_hstart};
            10'h00b: s_axi_rdata <= {16'd0, m_line_period};
            10'h00c: s_axi_rdata <= {8'd0, m_frame_period};
            10'h00d: s_axi_rdata <= m_frames;
            10'h00e: s_axi_rdata <= m_overruns;
            10'h010: s_axi_rdata <= {4'd0, out_w, 4'd0, out_x0};
            10'h011: s_axi_rdata <= {5'd0, out_h, 5'd0, out_y0};
            10'h012: s_axi_rdata <= out_frames;
            10'h013: s_axi_rdata <= out_underruns;
            10'h018: s_axi_rdata <= tc_dot;
            10'h019: s_axi_rdata <= {4'd0, tc_h_active, 4'd0, tc_h_total};
            10'h01a: s_axi_rdata <= {4'd0, tc_h_blank_end, 4'd0, tc_h_blank_start};
            10'h01b: s_axi_rdata <= {4'd0, tc_h_sync_end, 4'd0, tc_h_sync_start};
            10'h01c: s_axi_rdata <= {5'd0, tc_v_active, 5'd0, tc_v_total};
            10'h01d: s_axi_rdata <= {5'd0, tc_v_blank_end, 5'd0, tc_v_blank_start};
            10'h01e: s_axi_rdata <= {5'd0, tc_v_sync_end, 5'd0, tc_v_sync_start};
            10'h01f: s_axi_rdata <= {tc_border, 6'd0, tc_vs_neg, tc_hs_neg};
            default: s_axi_rdata <= 0;
            endcase
        end
        if (rst)
            s_axi_rvalid <= 0;
    end
endmodule

`default_nettype wire
