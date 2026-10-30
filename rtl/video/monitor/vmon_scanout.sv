// Virtual monitor, scanout side: shows the latest captured frame (see
// vmon_capture) in a window of the output video, scaled with a filter:
// sharp bilinear (pixels stay crisp, only the output pixel on a source
// pixel's edge blends its two neighbours: even at a non-integer scale, as
// 800 x 600 into 1440 x 1080, every source pixel comes out the same size),
// bilinear, or nearest neighbour.
//
// The output timing comes from an external source (in the vclk domain,
// e.g. the 1080p60 video_pattern generator), whose stream is passed through
// with a fixed delay (DELAY cycles). Inside the window its pixels are
// replaced by the picture, outside it by black; with no signal (or scanout
// disabled) the source's own pixels are shown.
//
// Source lines go into a ring of four line buffers, each fetched once over
// AXI, up to three lines ahead of the one shown: the filter takes two
// neighbouring lines at a time, and a fetch the DDR delays has the rest of
// a line's time and more. (The former two buffers took a line's fetch per
// output line, one line ahead: one that came late showed an earlier line,
// as flashing wrong scanlines.) m_late counts output lines shown before
// their source lines had arrived.
//
// The line buffers by line parity (bank) and pixel parity: a bank's even
// pixels in one RAM, its odd ones in another (two of them a 64-bit word),
// so that a pixel and its right neighbour, of both lines, come out of the
// four RAMs in one cycle.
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
    output logic   [31:0] m_late,           // output lines without their source lines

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
    input  wire     [1:0] filter,           // 0 sharp bilinear, 1 bilinear, 2 nearest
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
    localparam int DELAY = 8;               // the pixel pipeline's stages

    // =====================================================================
    // Video clock domain

    logic        en_v;
    logic  [1:0] flt_v;
    logic [11:0] x0_v, w_v;
    logic [10:0] y0_v, h_v;
    cdc_sync #(.W(1 + 2 + 12 + 12 + 11 + 11)) cfg_sync (
        .clk(vclk),
        .d({enable, filter, out_x0, out_w, out_y0, out_h}),
        .q({en_v, flt_v, x0_v, w_v, y0_v, h_v})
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
    // 16.16: source pixels per output pixel (step), output pixels per
    // source pixel (scale, for the sharp filter's edges)
    logic [31:0] step_x = 0, step_y = 0, scale_x = 0, scale_y = 0;
    logic        steps_ok = 0;

    logic vs_d = 0, de_d = 0;
    wire  frame_start = vs_i && !vs_d;
    wire  line_start = de_i && !de_d;
    wire  line_end = !de_i && de_d;

    // The four ratios: sequential divisions at the start of each frame
    logic        div_start = 0;
    logic        div_busy;
    logic        div_done;
    logic  [1:0] div_sel = 0;              // step_x, step_y, scale_x, scale_y
    logic [31:0] div_q;
    logic [11:0] div_num, div_den;
    always_comb
        unique case (div_sel)
            2'd0: begin div_num = cur_w; div_den = w_v; end
            2'd1: begin div_num = 12'(cur_h); div_den = 12'(h_v); end
            2'd2: begin div_num = w_v; div_den = cur_w; end
            default: begin div_num = 12'(h_v); div_den = 12'(cur_h); end
        endcase
    vmon_udiv div (
        .clk(vclk),
        .start(div_start),
        .num({div_num, 16'd0}),
        .den(div_den),
        .busy(div_busy),
        .done(div_done),
        .q(div_q)
    );

    // The sharp filter's weight of the right (lower) neighbour, 0-256, from
    // the position's fraction: (f - 1/2) x scale + 1/2, clamped
    function automatic logic [8:0] weight(input logic [15:0] f, input logic [31:0] scale,
                                          input logic [1:0] flt);
        logic signed [16:0] fs;
        logic signed [33:0] p;
        logic [15:0] sc;
        sc = scale[31:24] != 0 ? 16'hffff : scale[23:8];       // 8.8, at most 255
        fs = 17'(f) - 17'sh8000;
        p = 34'(fs) * $signed({1'b0, sc}) + 34'sh80_0000;      // (16.16 x 8.8) + 1/2
        unique case (flt)
            2'd1: return 9'(f[15:8]);                          // bilinear
            2'd2: return f[15] ? 9'd256 : 9'd0;                // nearest
            default:
                if (p < 0)
                    return 9'd0;
                else if (p >= 34'sh100_0000)
                    return 9'd256;
                else
                    return 9'(p[23:16]);
        endcase
    endfunction

    // Source lines: requests to the AXI side, one at a time
    logic        req_toggle = 0;
    logic  [1:0] req_buf = 0;
    logic  [9:0] req_line = 0;
    logic  [9:0] req_words = 0;
    logic        done_pulse;
    logic        fetching = 0;             // a request out, its done to come
    logic        stale = 0;                // its line is the previous frame's
    logic [10:0] f_next = 0;               // the next source line to fetch
    logic [10:0] f_have = 0;               // lines below this one are in the ring

    // Output lines: the next one's parameters prepared a line ahead (after
    // the frame's divisions, and as each line starts)
    logic [10:0] nl = 0;                   // the next active output line
    logic        prep = 0;
    logic signed [32:0] acc_y = 0;         // the next window line's source line, 16.16
    logic        y_in = 0, y_in_n = 0;     // the line shown, the next: in the window
    logic  [9:0] ly = 0, ly_n = 0;         //  their upper source lines
    logic  [8:0] wy = 0, wy_n = 0;         //  and the lower ones' weights

    wire show = en_v && cur_valid && cur_w != 0 && steps_ok;
    wire nl_in = nl >= 11'(y0_v) && nl - 11'(y0_v) < h_v;

    always_ff @(posedge vclk) begin
        logic [9:0] l;
        logic [15:0] f;
        vs_d <= vs_i;
        de_d <= de_i;
        div_start <= 0;
        prep <= 0;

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
            nl <= 0;
            y_in <= 0;
            ly <= 0;
            wy <= 0;
            steps_ok <= 0;
            div_sel <= 0;
            div_start <= 1;
            f_next <= 0;
            f_have <= 0;
            stale <= fetching;
        end
        if (div_done) begin
            unique case (div_sel)
                2'd0: step_x <= div_q;
                2'd1: step_y <= div_q;
                2'd2: scale_x <= div_q;
                default: scale_y <= div_q;
            endcase
            div_sel <= div_sel + 1'b1;
            if (div_sel != 2'd3)
                div_start <= 1;
            else begin
                steps_ok <= 1;
                // The first window line's source position: the centre of
                // output line 0, (0 + 1/2) x step - 1/2
                acc_y <= 33'(step_y >> 1) - 33'sh8000;
                prep <= 1;
            end
        end

        // A line starts: it takes the prepared parameters; the next one's
        if (line_start) begin
            nl <= nl + 1'b1;
            prep <= 1;
            y_in <= y_in_n;
            ly <= ly_n;
            wy <= wy_n;
            // Its source lines not there yet
            if (show && y_in_n && 11'(ly_n) + 11'(wy_n != 0) >= f_have)
                m_late <= m_late + 1'b1;
        end
        if (prep) begin
            y_in_n <= nl_in;
            if (nl_in) begin
                if (acc_y < 0) begin
                    l = 0;
                    f = 0;
                end else begin
                    l = acc_y[25:16];
                    f = acc_y[15:0];
                end
                if (11'(l) >= cur_h - 1'b1) begin
                    l = 10'(cur_h - 1'b1);
                    f = 0;
                end
                ly_n <= l;
                wy_n <= weight(f, scale_y, flt_v);
                acc_y <= acc_y + 33'(step_y);
            end else if (nl < 11'(y0_v)) begin
                ly_n <= 0;
                wy_n <= 0;
            end
        end

        // Fetch: the next line while the ring has room (four lines, from
        // the one shown up)
        if (done_pulse) begin
            fetching <= 0;
            if (stale)
                stale <= 0;
            else
                f_have <= f_have + 1'b1;
        end
        if (show && !fetching && f_next < 11'(cur_h) && f_next <= 11'(ly) + 11'd3) begin
            fetching <= 1;
            req_buf <= cur_buf;
            req_line <= 10'(f_next);
            req_words <= 10'((cur_w + 3) >> 2);
            req_toggle <= !req_toggle;
            f_next <= f_next + 1'b1;
        end
    end

    // Line buffers: [bank: line parity][pixel parity], each two lines of
    // 512 words (two pixels each); written on the AXI side, read here
    (* ram_style = "block" *) logic [63:0] lb00 [1024], lb01 [1024], lb10 [1024], lb11 [1024];

    // Pixel pipeline. Stage 0: the output pixel's source position, the
    // centre of the output pixel: (x + 1/2) x step - 1/2
    logic [11:0] x = 0;                    // output pixel within the line
    logic signed [32:0] acc_x = 0;
    wire x_in = x >= x0_v && x - x0_v < w_v;

    logic [6:0] p_hs = 0, p_vs = 0, p_de = 0, p_pic = 0, p_blk = 0;
    logic [35:0] p_pix [DELAY - 1];

    always_ff @(posedge vclk) begin
        if (de_i) begin
            x <= x + 1'b1;
            if (x_in)
                acc_x <= acc_x + 33'(step_x);
        end else begin
            x <= 0;
            acc_x <= 33'(step_x >> 1) - 33'sh8000;
        end
    end

    // Stage 1: the left pixel and its fraction (clamped to the line)
    logic [10:0] s1_ix = 0;
    logic [15:0] s1_fx = 0;
    always_ff @(posedge vclk) begin
        logic [10:0] i;
        logic [15:0] f;
        if (acc_x < 0) begin
            i = 0;
            f = 0;
        end else begin
            i = acc_x[26:16];
            f = acc_x[15:0];
        end
        if (i >= cur_w - 1'b1) begin
            i = 11'(cur_w - 1'b1);
            f = 0;
        end
        s1_ix <= i;
        s1_fx <= f;
    end

    // Stage 2: the four RAMs' addresses; the weight
    logic [9:0] s2_a00, s2_a01, s2_a10, s2_a11;
    logic       s2_odd, s2_el, s2_ol;          // left pixel odd; even/odd lane
    logic       s2_top;                        // the upper line's bank
    logic [8:0] s2_wx;
    always_ff @(posedge vclk) begin
        logic [11:0] ex, ox;
        logic        st0, st1;                 // each bank's slot
        ex = 12'(s1_ix) + s1_ix[0];            // the pair's even pixel
        ox = 12'(s1_ix) | 12'd1;               //  and odd one
        // The upper line in bank ly[0], the lower in the other
        st0 = ly[0] ? 1'(10'(ly + 1'b1) >> 1) : ly[1];
        st1 = ly[0] ? ly[1] : 1'(10'(ly + 1'b1) >> 1);
        s2_a00 <= {st0, ex[10:2]};
        s2_a01 <= {st0, ox[10:2]};
        s2_a10 <= {st1, ex[10:2]};
        s2_a11 <= {st1, ox[10:2]};
        s2_odd <= s1_ix[0];
        s2_el <= ex[1];
        s2_ol <= ox[1];
        s2_top <= ly[0];
        s2_wx <= weight(s1_fx, scale_x, flt_v);
    end

    // Stage 3: read; stage 4: the RAMs' output register
    logic [63:0] s3_00, s3_01, s3_10, s3_11, s4_00, s4_01, s4_10, s4_11;
    logic       s3_odd, s3_el, s3_ol, s3_top, s4_odd, s4_el, s4_ol, s4_top;
    logic [8:0] s3_wx, s4_wx;
    always_ff @(posedge vclk) begin
        s3_00 <= lb00[s2_a00];
        s3_01 <= lb01[s2_a01];
        s3_10 <= lb10[s2_a10];
        s3_11 <= lb11[s2_a11];
        {s3_odd, s3_el, s3_ol, s3_top, s3_wx} <= {s2_odd, s2_el, s2_ol, s2_top, s2_wx};
        {s4_00, s4_01, s4_10, s4_11} <= {s3_00, s3_01, s3_10, s3_11};
        {s4_odd, s4_el, s4_ol, s4_top, s4_wx} <= {s3_odd, s3_el, s3_ol, s3_top, s3_wx};
    end

    // Stage 5: the four pixels: upper and lower line, left and right
    function automatic logic [23:0] lane(input logic [63:0] w, input logic l);
        return l ? w[55:32] : w[23:0];
    endfunction
    logic [23:0] s5_ul, s5_ur, s5_ll, s5_lr;
    logic [8:0]  s5_wx;
    always_ff @(posedge vclk) begin
        logic [23:0] e0, o0, e1, o1;
        e0 = lane(s4_00, s4_el);
        o0 = lane(s4_01, s4_ol);
        e1 = lane(s4_10, s4_el);
        o1 = lane(s4_11, s4_ol);
        // Bank 0 holds the upper line when ly is even
        s5_ul <= s4_top ? (s4_odd ? o1 : e1) : (s4_odd ? o0 : e0);
        s5_ur <= s4_top ? (s4_odd ? e1 : o1) : (s4_odd ? e0 : o0);
        s5_ll <= s4_top ? (s4_odd ? o0 : e0) : (s4_odd ? o1 : e1);
        s5_lr <= s4_top ? (s4_odd ? e0 : o0) : (s4_odd ? e1 : o1);
        s5_wx <= s4_wx;
    end

    // a + (b - a) x w / 256, per component
    function automatic logic [7:0] lerp(input logic [7:0] a, input logic [7:0] b,
                                        input logic [8:0] w);
        logic signed [8:0] d;
        logic signed [18:0] p;
        d = $signed({1'b0, b}) - $signed({1'b0, a});
        p = d * $signed({1'b0, w});
        return 8'($signed({1'b0, a}) + (p >>> 8));
    endfunction

    // Stage 6: across; stage 7: down
    logic [23:0] s6_u, s6_l, s7;
    logic [8:0]  s6_wy;
    always_ff @(posedge vclk) begin
        for (int c = 0; c < 3; c++) begin
            s6_u[8*c +: 8] <= lerp(s5_ul[8*c +: 8], s5_ur[8*c +: 8], s5_wx);
            s6_l[8*c +: 8] <= lerp(s5_ll[8*c +: 8], s5_lr[8*c +: 8], s5_wx);
            s7[8*c +: 8] <= lerp(s6_u[8*c +: 8], s6_l[8*c +: 8], s6_wy);
        end
        s6_wy <= wy;
    end

    // The stream alongside, and the output
    always_ff @(posedge vclk) begin
        p_hs <= {p_hs[5:0], hs_i};
        p_vs <= {p_vs[5:0], vs_i};
        p_de <= {p_de[5:0], de_i};
        p_pic <= {p_pic[5:0], show && x_in && y_in && de_i};
        p_blk <= {p_blk[5:0], show};
        p_pix[0] <= pix_i;
        for (int i = 1; i < DELAY - 1; i++)
            p_pix[i] <= p_pix[i - 1];
        hs_o <= p_hs[6];
        vs_o <= p_vs[6];
        de_o <= p_de[6];
        if (p_pic[6]) begin
            pix_o <= 0;
            pix_o[R_MSB -: 8] <= s7[23:16];
            pix_o[G_MSB -: 8] <= s7[15:8];
            pix_o[B_MSB -: 8] <= s7[7:0];
        end else if (p_blk[6]) begin
            pix_o <= 0;
        end else begin
            pix_o <= p_pix[6];
        end
    end

    // =====================================================================
    // AXI side: line fetcher. Issues a line's bursts back to back and
    // stores the beats in order as they return, into the line's bank (its
    // parity) and slot (bit 1).

    logic        req_pulse;
    cdc_toggle req_cdc (.clk(clk), .toggle(req_toggle), .pulse(req_pulse));
    logic        done_toggle = 0;
    cdc_toggle done_cdc (.clk(vclk), .toggle(done_toggle), .pulse(done_pulse));

    logic        f_bank, f_slot;
    logic  [9:0] ar_rem;            // words still to request
    logic  [9:0] r_rem;             // words still to receive
    logic  [8:0] r_idx;

    wire [4:0] ar_len = ar_rem > 10'(BURST) ? 5'(BURST) : 5'(ar_rem);

    assign m_axi_rready = 1;

    always_ff @(posedge clk) begin
        if (m_axi_rvalid && r_rem != 0) begin
            // Pixels 4k..4k+3: the even ones (0, 2) and the odd ones (1, 3)
            if (!f_bank) begin
                lb00[{f_slot, r_idx}] <= {8'd0, m_axi_rdata[87:64], 8'd0, m_axi_rdata[23:0]};
                lb01[{f_slot, r_idx}] <= {8'd0, m_axi_rdata[119:96], 8'd0, m_axi_rdata[55:32]};
            end else begin
                lb10[{f_slot, r_idx}] <= {8'd0, m_axi_rdata[87:64], 8'd0, m_axi_rdata[23:0]};
                lb11[{f_slot, r_idx}] <= {8'd0, m_axi_rdata[119:96], 8'd0, m_axi_rdata[55:32]};
            end
            r_idx <= r_idx + 1'b1;
            r_rem <= r_rem - 1'b1;
            if (r_rem == 1)
                done_toggle <= !done_toggle;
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
            f_bank <= req_line[0];
            f_slot <= req_line[1];
            m_axi_araddr <= fb_base + AW'(line_offset(req_buf, req_line));
            ar_rem <= req_words;
            r_rem <= req_words;
            r_idx <= 0;
            if (req_words == 0)
                done_toggle <= !done_toggle;
        end

        if (rst) begin
            ar_rem <= 0;
            r_rem <= 0;
            m_axi_arvalid <= 0;
        end
    end

    // m_late lives in vclk; the register side reads it as a slow counter
    initial m_late = 0;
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
