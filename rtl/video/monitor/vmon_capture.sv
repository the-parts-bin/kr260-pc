// Virtual monitor, capture side: behaves like a multisync CRT locking onto a
// raw raster (pixel clock enable, syncs, blanking, RGB) and records every
// pixel the beam would draw (everything outside blanking, so overscan and
// borders included) into a DDR frame buffer (see vmon_pkg).
//
// Each frame's capture window comes from the previous frame: the first and
// last unblanked pixel over all lines (horizontally, counted from the
// leading edge of hsync) and the first and last line with any unblanked
// pixel (counted from the leading edge of vsync). After a mode change the
// picture is therefore right from the second frame on.
//
// Sync polarities are detected like a monitor does: the active level of a
// sync is the one it spends less time in.
//
// Completed frames are published (pub_*) into four buffers: capture never
// writes the one scanout reports it is reading (rd_buf, from the scanout
// clock domain), the one last published, nor the one published before that:
// scanout takes the latest it has heard of at its vsync, and its report of
// taking the one before a new publication may still be on its way (with
// three buffers capture then wrote into the frame being shown: on a changing
// picture, wrong scanlines).
`default_nettype none

module vmon_capture
    import vmon_pkg::*;
#(
    parameter int AW = 40
) (
    input  wire           clk,
    input  wire           rst,
    input  wire           enable,
    input  wire  [AW-1:0] fb_base,

    // Raster input
    input  wire           ce,       // one pixel per enable
    input  wire           hs,
    input  wire           vs,
    input  wire           blank,
    input  wire    [23:0] rgb,

    // Published frame (pub_toggle changes after the others are stable)
    output logic          pub_toggle,
    output logic          pub_valid,
    output logic    [1:0] pub_buf,
    output logic   [11:0] pub_w,
    output logic   [10:0] pub_h,

    // Buffer being scanned out (from the scanout domain)
    input  wire           rd_toggle,
    input  wire     [1:0] rd_buf,

    // Measurements of the incoming signal
    output logic          hs_pol,           // 1: active low
    output logic          vs_pol,
    output logic   [11:0] m_htotal,         // pixels per line
    output logic   [10:0] m_vtotal,         // lines per frame
    output logic   [11:0] m_hstart,         // first captured pixel
    output logic   [10:0] m_vstart,         // first captured line
    output logic   [15:0] m_line_period,    // clk cycles per line
    output logic   [23:0] m_frame_period,   // clk cycles per frame
    output logic   [31:0] m_frames,
    output logic   [31:0] m_overruns,       // lines dropped (DMA busy)

    // AXI4 write channel (128 bit)
    output logic [AW-1:0] m_axi_awaddr,
    output logic    [7:0] m_axi_awlen,
    output logic          m_axi_awvalid,
    input  wire           m_axi_awready,
    output logic  [127:0] m_axi_wdata,
    output logic          m_axi_wlast,
    output logic          m_axi_wvalid,
    input  wire           m_axi_wready,
    input  wire           m_axi_bvalid,
    output logic          m_axi_bready
);
    // ---------------------------------------------------------------------
    // Sync polarity: compare the time high and low over one period (between
    // rising edges)

    logic        hs_d = 0, vs_d = 0;
    logic [15:0] h_hi, h_all;
    logic [23:0] v_hi, v_all;

    always_ff @(posedge clk) begin
        if (rst) begin
            hs_pol <= 0;
            vs_pol <= 0;
            h_hi <= 0; h_all <= 0;
            v_hi <= 0; v_all <= 0;
        end else if (ce) begin
            hs_d <= hs;
            vs_d <= vs;
            if (hs && !hs_d) begin
                hs_pol <= h_hi > h_all - h_hi;
                h_hi <= 1;
                h_all <= 1;
            end else begin
                if (h_all != '1) h_all <= h_all + 1'b1;
                if (hs && h_hi != '1) h_hi <= h_hi + 1'b1;
            end
            if (vs && !vs_d) begin
                vs_pol <= v_hi > v_all - v_hi;
                v_hi <= 1;
                v_all <= 1;
            end else begin
                if (v_all != '1) v_all <= v_all + 1'b1;
                if (vs && v_hi != '1) v_hi <= v_hi + 1'b1;
            end
        end
    end

    // Leading edges of the syncs, in their active polarity
    wire  hs_a = hs ^ hs_pol;
    wire  vs_a = vs ^ vs_pol;
    logic hs_a_d = 0, vs_a_d = 0;
    always_ff @(posedge clk)
        if (ce) begin
            hs_a_d <= hs_a;
            vs_a_d <= vs_a;
        end
    wire h_lead = ce && hs_a && !hs_a_d;
    wire v_lead = ce && vs_a && !vs_a_d;

    // ---------------------------------------------------------------------
    // Raster position and geometry measurement

    logic [11:0] hcnt;          // pixels since the hsync leading edge
    logic [10:0] vcnt;          // lines since the vsync leading edge
    logic        v_pending;     // vsync seen, frame ends at the next line

    // This line: unblanked span
    logic        l_any;
    logic [11:0] l_first, l_last;
    // This frame: union of the lines' spans, first/last unblanked line
    logic        f_any;
    logic [11:0] f_hmin, f_hmax;
    logic [10:0] f_vfirst, f_vlast;

    // Capture window for the current frame
    logic [11:0] win_h0, win_w;
    logic [10:0] win_v0, win_h;

    logic [15:0] line_clocks;
    logic [23:0] frame_clocks;

    // Frame end (at the first line start after the vsync leading edge)
    wire frame_end = h_lead && (v_pending || v_lead);

    // Interlace, as a monitor sees it: the vsync leading edge in mid-line
    // (between a quarter and three quarters of the line) every other field.
    // Field 1 (vsync mid-line) is the lower one: its lines go between field
    // 0's, into the same buffer, published once both are in.
    logic        vs_mid, vs_mid_prev;   // this and the last field's vsync mid-line
    logic        ilace;                 // the fields alternate
    logic        fld;                   // the field being captured
    wire  [11:0] q1 = m_htotal >> 2;
    wire  [11:0] q3 = m_htotal - (m_htotal >> 2);

    // ---------------------------------------------------------------------
    // Line buffer: two halves of WORDS x 128 bit, filled by the raster side
    // and drained by the AXI writer

    logic [127:0] lbuf [0:2*WORDS-1];
    logic         wsel;                 // half being filled
    logic   [8:0] wword;                // next word in it
    logic  [95:0] pack;                 // pixels 0..2 of the current word
    logic   [1:0] pack_n;

    wire  [11:0] hx = hcnt - win_h0;
    wire  [10:0] vy = vcnt - win_v0;
    wire         in_h = hcnt >= win_h0 && hx < win_w;
    wire         in_v = vcnt >= win_v0 && vy < win_h;
    wire         cap_line = enable && in_v;
    wire         cap_px = ce && !h_lead && cap_line && in_h;
    wire  [31:0] px = blank ? 32'd0 : {8'd0, rgb};

    // Line hand-over to the writer
    logic        dma_busy;
    logic        dma_start;
    logic        dma_sel;
    logic  [9:0] dma_line;
    logic  [9:0] dma_words;
    logic  [1:0] dma_buf;

    // Frame buffers
    logic  [1:0] wbuf;                  // being written
    logic  [1:0] rbuf;                  // being scanned out
    logic        publish;               // frame done, publish when writer idle
    logic  [1:0] done_buf;
    logic [11:0] done_w;
    logic [10:0] done_h;
    logic [10:0] lines_done;
    logic [24:0] idle_clocks;           // since the last frame end

    function automatic logic [1:0] free_buf(logic [1:0] a, logic [1:0] b, logic [1:0] c);
        for (int i = 0; i < NBUF; i++)
            if (2'(i) != a && 2'(i) != b && 2'(i) != c)
                return 2'(i);
        return 0;
    endfunction
    logic  [1:0] last_pub;              // the buffer published last

    // Scanout's buffer, from its clock domain
    logic rd_pulse;
    cdc_toggle rd_cdc (.clk(clk), .toggle(rd_toggle), .pulse(rd_pulse));

    always_ff @(posedge clk) begin
        dma_start <= 0;

        if (rd_pulse)
            rbuf <= rd_buf;

        if (line_clocks != '1)
            line_clocks <= line_clocks + 1'b1;
        if (frame_clocks != '1)
            frame_clocks <= frame_clocks + 1'b1;
        if (!idle_clocks[24])
            idle_clocks <= idle_clocks + 1'b1;

        if (ce && !h_lead) begin
            if (hcnt != '1)
                hcnt <= hcnt + 1'b1;
            if (!blank) begin
                if (!l_any)
                    l_first <= hcnt;
                l_any <= 1;
                l_last <= hcnt + 1'b1;
            end
        end

        if (v_lead) begin
            v_pending <= 1;
            vs_mid <= hcnt > q1 && hcnt < q3;
        end

        // Pack pixels into words
        if (cap_px) begin
            case (pack_n)
            2'd0: pack[31:0]  <= px;
            2'd1: pack[63:32] <= px;
            2'd2: pack[95:64] <= px;
            2'd3: begin
                lbuf[{wsel, wword}] <= {px, pack};
                wword <= wword + 1'b1;
            end
            endcase
            pack_n <= pack_n + 1'b1;
        end

        if (h_lead) begin
            // End of line. The leading edge pixel is pixel 0 of the next
            // line (it is in sync, so never captured).
            m_htotal <= hcnt;
            m_line_period <= line_clocks;
            line_clocks <= 1;
            hcnt <= 1;
            if (l_any) begin
                if (!f_any || l_first < f_hmin) f_hmin <= l_first;
                if (!f_any || l_last > f_hmax) f_hmax <= l_last;
                if (!f_any) f_vfirst <= vcnt;
                f_vlast <= vcnt + 1'b1;
                f_any <= 1;
            end
            l_any <= 0;

            if (cap_line && win_w != 0) begin
                // Flush a partial word, hand the line over
                if (pack_n != 0) begin
                    case (pack_n)
                    2'd1: lbuf[{wsel, wword}] <= {96'd0, pack[31:0]};
                    2'd2: lbuf[{wsel, wword}] <= {64'd0, pack[63:0]};
                    default: lbuf[{wsel, wword}] <= {32'd0, pack[95:0]};
                    endcase
                end
                // (A line with no pixel in the window, as right after a mode
                // change, goes nowhere: an empty burst announced 256 beats,
                // sent 32 and waited for ever on the write response, and
                // every line after it was dropped until a reset)
                if (wword == 0 && pack_n == 0) begin
                    ;
                end else if (dma_busy || dma_start) begin
                    m_overruns <= m_overruns + 1'b1;
                end else begin
                    dma_start <= 1;
                    dma_sel <= wsel;
                    dma_line <= ilace ? {vy[8:0], fld} : vy[9:0];
                    dma_words <= 10'(wword) + (pack_n != 0);
                    dma_buf <= wbuf;
                    wsel <= !wsel;
                    lines_done <= vy + 1'b1;
                end
            end
            wword <= 0;
            pack_n <= 0;

            if (vcnt != '1)
                vcnt <= vcnt + 1'b1;

            if (frame_end) begin
                // synthesis translate_off
                if ($test$plusargs("captrace"))
                    $display("CAP frame_end vs_mid=%0d ilace=%0d fld=%0d vcnt=%0d f_vfirst=%0d f_vlast=%0d win_v0=%0d lines_done=%0d",
                             vs_mid, ilace, fld, vcnt, f_vfirst, f_vlast, win_v0, lines_done);
                // synthesis translate_on
                v_pending <= 0;
                m_vtotal <= vcnt + 1'b1;
                m_frame_period <= frame_clocks;
                frame_clocks <= 1;
                vcnt <= 0;
                f_any <= 0;
                idle_clocks <= 0;

                // Window for the next frame
                if (f_any) begin
                    win_h0 <= f_hmin;
                    win_w  <= f_hmax - f_hmin > 12'(MAX_W - 1) ? 12'(MAX_W - 1) : f_hmax - f_hmin;
                    win_v0 <= f_vfirst;
                    win_h  <= f_vlast - f_vfirst > 11'(MAX_H) ? 11'(MAX_H) : f_vlast - f_vfirst;
                end else begin
                    win_w <= 0;
                    win_h <= 0;
                end
                m_hstart <= win_h0;
                m_vstart <= win_v0;

                // The next field: the vsync just seen tells which
                ilace <= vs_mid != vs_mid_prev;
                vs_mid_prev <= vs_mid;
                fld <= vs_mid;
                // Publish the finished frame (interlaced: once field 1 is
                // in, at twice the height), continue in a free buffer
                if (enable && win_w != 0 && lines_done != 0 && (!ilace || fld)) begin
                    publish  <= 1;
                    done_buf <= wbuf;
                    done_w   <= win_w;
                    done_h   <= ilace ? 11'(lines_done << 1) : lines_done;
                    wbuf     <= free_buf(wbuf, rbuf, last_pub);
                    last_pub <= wbuf;
                end
                lines_done <= 0;
            end
        end

        if (publish && !dma_busy && !dma_start) begin
            publish    <= 0;
            pub_valid  <= 1;
            pub_buf    <= done_buf;
            pub_w      <= done_w;
            pub_h      <= done_h;
            pub_toggle <= !pub_toggle;
            m_frames   <= m_frames + 1'b1;
        end else if ((idle_clocks[24] || !enable) && pub_valid) begin
            // No signal for ~170 ms at 100 MHz, or capture switched off
            pub_valid  <= 0;
            pub_toggle <= !pub_toggle;
        end

        if (rst) begin
            hcnt <= 0; vcnt <= 0; v_pending <= 0;
            l_any <= 0; f_any <= 0;
            win_h0 <= 0; win_w <= 0; win_v0 <= 0; win_h <= 0;
            wsel <= 0; wword <= 0; pack_n <= 0;
            wbuf <= 0; rbuf <= 2; last_pub <= 3; publish <= 0; lines_done <= 0;
            vs_mid <= 0; vs_mid_prev <= 0; ilace <= 0; fld <= 0;
            pub_toggle <= 0; pub_valid <= 0; pub_buf <= 0; pub_w <= 0; pub_h <= 0;
            m_htotal <= 0; m_vtotal <= 0; m_hstart <= 0; m_vstart <= 0;
            m_line_period <= 0; m_frame_period <= 0;
            m_frames <= 0; m_overruns <= 0;
            line_clocks <= 0; frame_clocks <= 0; idle_clocks <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // AXI writer: one line at a time, in bursts of up to BURST beats, one
    // burst in flight

    typedef enum logic [1:0] {W_IDLE, W_ADDR, W_DATA, W_RESP} wstate_t;
    wstate_t      ws;
    logic  [9:0]  rem;              // words left in the line
    logic  [4:0]  beats;            // beats left in this burst
    logic  [9:0]  ridx;             // next word to read from lbuf
    logic         rsel;
    logic [127:0] rdata;

    assign dma_busy = ws != W_IDLE;

    // Read ahead so the word for the next beat is ready when one is taken
    wire        wfire = m_axi_wvalid && m_axi_wready;
    wire  [9:0] ridx_next = wfire ? ridx + 1'b1 : ridx;
    always_ff @(posedge clk)
        rdata <= lbuf[{rsel, ridx_next[8:0]}];

    wire [4:0] burst_len = rem > 10'(BURST) ? 5'(BURST) : 5'(rem);

    assign m_axi_wdata  = rdata;
    assign m_axi_wvalid = ws == W_DATA;
    assign m_axi_wlast  = beats == 1;
    assign m_axi_bready = ws == W_RESP;

    always_ff @(posedge clk) begin
        if (wfire)
            ridx <= ridx + 1'b1;

        case (ws)
        W_IDLE:
            if (dma_start && dma_words != 0) begin
                m_axi_awaddr <= fb_base + AW'(line_offset(dma_buf, dma_line));
                rem  <= dma_words;
                rsel <= dma_sel;
                ridx <= 0;
                ws   <= W_ADDR;
            end
        W_ADDR: begin
            m_axi_awlen   <= 8'(burst_len - 1'b1);
            m_axi_awvalid <= 1;
            beats <= burst_len;
            if (m_axi_awvalid && m_axi_awready) begin
                m_axi_awvalid <= 0;
                ws <= W_DATA;
            end
        end
        W_DATA:
            if (wfire) begin
                beats <= beats - 1'b1;
                if (beats == 1)
                    ws <= W_RESP;
            end
        W_RESP:
            if (m_axi_bvalid) begin
                rem <= rem - 10'(m_axi_awlen) - 1'b1;
                m_axi_awaddr <= m_axi_awaddr + AW'((32'(m_axi_awlen) + 1) * 16);
                ws <= rem == 10'(m_axi_awlen) + 1'b1 ? W_IDLE : W_ADDR;
            end
        endcase

        if (rst) begin
            ws <= W_IDLE;
            m_axi_awvalid <= 0;
        end
    end
endmodule

`default_nettype wire
