// Virtual monitor, scanout side: shows the latest captured frame (see
// vmon_capture) in a window of the output video, scaled with nearest
// neighbour sampling.
//
// The output timing comes from an external source (in the vclk domain,
// e.g. the 1080p60 video_pattern generator), whose stream is passed through
// with a fixed 2-cycle delay. Inside the window its pixels are replaced by
// the picture, outside it by black; with no signal (or scanout disabled)
// the source's own pixels are shown.
//
// Two line buffers: while output line y is shown from buffer y&1, the source
// line for y+1 is fetched over AXI into the other one. The fetch for line 0
// is issued at the start of vsync.
`default_nettype none

module vmon_scanout
    import vmon_pkg::*;
#(
    parameter int AW = 40,
    // Positions of the components' MSBs in the 36-bit output pixel (8 of
    // 12 bits used per component)
    parameter int R_MSB = 35,
    parameter int G_MSB = 23,
    parameter int B_MSB = 11
) (
    // AXI side
    input  wire           clk,
    input  wire           rst,
    input  wire  [AW-1:0] fb_base,
    output logic   [31:0] m_underruns,      // fetches requested while busy

    // Published frames from the capture side (clk domain)
    input  wire           pub_toggle,
    input  wire           pub_valid,
    input  wire     [1:0] pub_buf,
    input  wire    [11:0] pub_w,
    input  wire    [10:0] pub_h,
    // Buffer being shown, to the capture side
    output logic          rd_toggle,
    output logic    [1:0] rd_buf,

    // AXI4 read channel (128 bit)
    output logic [AW-1:0] m_axi_araddr,
    output logic    [7:0] m_axi_arlen,
    output logic          m_axi_arvalid,
    input  wire           m_axi_arready,
    input  wire   [127:0] m_axi_rdata,
    input  wire           m_axi_rvalid,
    output logic          m_axi_rready,

    // Video side. Configuration is quasi-static (synchronised here).
    input  wire           vclk,
    input  wire           enable,
    input  wire    [11:0] out_x0,
    input  wire    [11:0] out_w,
    input  wire    [10:0] out_y0,
    input  wire    [10:0] out_h,
    output logic   [31:0] v_frames,         // output frames (vclk domain)

    input  wire           hs_i,
    input  wire           vs_i,
    input  wire           de_i,
    input  wire    [35:0] pix_i,
    output logic          hs_o,
    output logic          vs_o,
    output logic          de_o,
    output logic   [35:0] pix_o
);
    // =====================================================================
    // Video clock domain

    logic        en_v;
    logic [11:0] x0_v, w_v;
    logic [10:0] y0_v, h_v;
    cdc_sync #(.W(1 + 12 + 12 + 11 + 11)) cfg_sync (
        .clk(vclk),
        .d({enable, out_x0, out_w, out_y0, out_h}),
        .q({en_v, x0_v, w_v, y0_v, h_v})
    );

    // Latest published frame
    logic        pub_pulse;
    logic        nxt_valid = 0;
    logic  [1:0] nxt_buf = 0;
    logic [11:0] nxt_w = 0;
    logic [10:0] nxt_h = 0;
    cdc_toggle pub_cdc (.clk(vclk), .toggle(pub_toggle), .pulse(pub_pulse));
    always_ff @(posedge vclk)
        if (pub_pulse) begin
            nxt_valid <= pub_valid;
            nxt_buf <= pub_buf;
            nxt_w <= pub_w;
            nxt_h <= pub_h;
        end

    // Frame being shown, taken at the start of vsync
    logic        cur_valid = 0;
    logic  [1:0] cur_buf = 0;
    logic [11:0] cur_w = 0;
    logic [10:0] cur_h = 0;
    logic [31:0] step_x = 0, step_y = 0;   // 16.16 source pixels per output pixel

    logic vs_d = 0, de_d = 0;
    wire  frame_start = vs_i && !vs_d;
    wire  line_start = de_i && !de_d;
    wire  line_end = !de_i && de_d;

    // Scale factors: two sequential divisions at the start of each frame
    logic        div_start = 0;
    logic        div_busy;
    logic        div_done;
    logic        div_sel = 0;              // 0: x, 1: y
    logic [31:0] div_q;
    vmon_udiv div (
        .clk(vclk),
        .start(div_start),
        .num(div_sel ? {cur_h, 16'd0} : {cur_w, 16'd0}),
        .den(div_sel ? 12'(h_v) : w_v),
        .busy(div_busy),
        .done(div_done),
        .q(div_q)
    );

    // Line fetch requests, to the AXI side
    logic        req_toggle = 0;
    logic        req_lb = 0;               // line buffer
    logic  [1:0] req_buf = 0;
    logic  [9:0] req_line = 0;
    logic  [9:0] req_words = 0;

    logic [10:0] y = 0;                    // output line being shown
    logic [10:0] fy = 0;                   // next output line to fetch for
    logic [31:0] acc_y = 0;                // source line of fy, 16.16
    logic        fetch_go = 0;

    wire show = en_v && cur_valid && cur_w != 0;
    wire fy_in = fy >= y0_v && fy - y0_v < h_v;

    always_ff @(posedge vclk) begin
        vs_d <= vs_i;
        de_d <= de_i;
        div_start <= 0;
        fetch_go <= 0;

        if (frame_start) begin
            v_frames <= v_frames + 1'b1;
            cur_valid <= nxt_valid;
            cur_buf <= nxt_buf;
            cur_w <= nxt_w;
            cur_h <= nxt_h;
            if (nxt_valid) begin
                rd_buf <= nxt_buf;
                rd_toggle <= !rd_toggle;
            end
            y <= 0;
            fy <= 0;
            acc_y <= 0;
            div_sel <= 0;
            div_start <= 1;
        end
        if (div_done) begin
            if (!div_sel) begin
                step_x <= div_q;
                div_sel <= 1;
                div_start <= 1;
            end else begin
                step_y <= div_q;
                fetch_go <= 1;          // line 0
            end
        end

        if (line_start)
            fetch_go <= 1;              // line y + 1
        if (line_end)
            y <= y + 1'b1;

        // Issue the fetch for output line fy (if it is inside the window)
        if (fetch_go) begin
            fy <= fy + 1'b1;
            if (show && fy_in) begin
                req_lb <= fy[0];
                req_buf <= cur_buf;
                req_line <= acc_y[25:16] < 10'(cur_h) ? acc_y[25:16] : 10'(cur_h - 1'b1);
                req_words <= 10'((cur_w + 3) >> 2);
                req_toggle <= !req_toggle;
                acc_y <= acc_y + step_y;
            end
        end
    end

    // Line buffers: written on the AXI side, read here
    logic [127:0] lbuf [0:2*WORDS-1];
    logic [127:0] lq;

    // Pixel pipeline. Stage 0: position and line buffer address
    logic [11:0] x = 0;                    // output pixel within the line
    logic [31:0] acc_x = 0;                // its source pixel, 16.16
    wire  [10:0] sx = acc_x[26:16] < 11'(cur_w) ? acc_x[26:16] : 11'(cur_w - 1'b1);
    wire         x_in = x >= x0_v && x - x0_v < w_v;
    wire         y_in = y >= y0_v && y - y0_v < h_v;

    always_ff @(posedge vclk) begin
        if (de_i) begin
            x <= x + 1'b1;
            if (x_in)
                acc_x <= acc_x + step_x;
        end else begin
            x <= 0;
            acc_x <= 0;
        end
    end

    // Stage 1: line buffer read
    logic        s1_hs = 0, s1_vs = 0, s1_de = 0;
    logic [35:0] s1_pix = 0;
    logic        s1_pic = 0, s1_black = 0;
    logic  [1:0] s1_lane = 0;
    always_ff @(posedge vclk) begin
        lq <= lbuf[{y[0], sx[10:2]}];
        s1_hs <= hs_i;
        s1_vs <= vs_i;
        s1_de <= de_i;
        s1_pix <= pix_i;
        s1_pic <= show && x_in && y_in;
        s1_black <= show;
        s1_lane <= sx[1:0];
    end

    // Stage 2: output
    wire [31:0] lane_px = lq[32*s1_lane +: 32];
    always_ff @(posedge vclk) begin
        hs_o <= s1_hs;
        vs_o <= s1_vs;
        de_o <= s1_de;
        if (s1_pic) begin
            pix_o <= 0;
            pix_o[R_MSB -: 8] <= lane_px[23:16];
            pix_o[G_MSB -: 8] <= lane_px[15:8];
            pix_o[B_MSB -: 8] <= lane_px[7:0];
        end else if (s1_black) begin
            pix_o <= 0;
        end else begin
            pix_o <= s1_pix;
        end
    end

    // =====================================================================
    // AXI side: line fetcher. Issues all bursts of a line back to back and
    // stores the beats in order as they return.

    logic        req_pulse;
    cdc_toggle req_cdc (.clk(clk), .toggle(req_toggle), .pulse(req_pulse));

    logic        f_busy;            // bursts still to issue or data to receive
    logic        f_lb;
    logic  [9:0] ar_rem;            // words still to request
    logic  [9:0] r_rem;             // words still to receive
    logic  [8:0] r_idx;

    wire [4:0] ar_len = ar_rem > 10'(BURST) ? 5'(BURST) : 5'(ar_rem);

    assign m_axi_rready = 1;

    always_ff @(posedge clk) begin
        if (m_axi_rvalid) begin
            lbuf[{f_lb, r_idx}] <= m_axi_rdata;
            r_idx <= r_idx + 1'b1;
            r_rem <= r_rem - 1'b1;
            if (r_rem == 1)
                f_busy <= 0;
        end

        if (m_axi_arvalid && m_axi_arready) begin
            m_axi_arvalid <= 0;
            m_axi_araddr <= m_axi_araddr + AW'((32'(m_axi_arlen) + 1) * 16);
            ar_rem <= ar_rem - 10'(m_axi_arlen) - 1'b1;
        end else if (!m_axi_arvalid && ar_rem != 0) begin
            m_axi_arlen <= 8'(ar_len - 1'b1);
            m_axi_arvalid <= 1;
        end

        if (req_pulse) begin
            if (f_busy || ar_rem != 0) begin
                m_underruns <= m_underruns + 1'b1;
            end else if (req_words != 0) begin
                f_busy <= 1;
                f_lb <= req_lb;
                m_axi_araddr <= fb_base + AW'(line_offset(req_buf, req_line));
                ar_rem <= req_words;
                r_rem <= req_words;
                r_idx <= 0;
            end
        end

        if (rst) begin
            f_busy <= 0;
            ar_rem <= 0;
            r_rem <= 0;
            m_axi_arvalid <= 0;
            m_underruns <= 0;
        end
    end
endmodule

// Unsigned sequential division q = num / den (28-bit numerator, 12-bit
// denominator), one quotient bit per cycle. Division by zero gives all ones.
module vmon_udiv (
    input  wire         clk,
    input  wire         start,
    input  wire  [27:0] num,
    input  wire  [11:0] den,
    output logic        busy = 0,
    output logic        done = 0,
    output logic [31:0] q = 0
);
    logic [27:0] n;
    logic [12:0] r;
    logic [11:0] d;
    logic  [4:0] i;

    wire [12:0] r_sh = {r[11:0], n[27]};
    wire        ge = r_sh >= {1'b0, d};

    always_ff @(posedge clk) begin
        done <= 0;
        if (start) begin
            n <= num;
            d <= den;
            r <= 0;
            q <= 0;
            i <= 27;
            busy <= 1;
        end else if (busy) begin
            r <= ge ? r_sh - {1'b0, d} : r_sh;
            q <= {q[30:0], ge};
            n <= {n[26:0], 1'b0};
            i <= i - 1'b1;
            if (i == 0) begin
                busy <= 0;
                done <= 1;
            end
        end
    end
endmodule

`default_nettype wire
