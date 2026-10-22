// IBM Color Graphics Adapter: 16 KiB video RAM, MC6845 CRTC, text modes
// (40/80 columns, 8x8 font), 320x200x4 and 640x200x2 graphics. The picture
// is that of an RGBI monitor (IBM 5153) or, with `composite`, of a colour
// TV on the composite output (cga_composite).
//
// Timing follows the card: everything runs from the 14.31818 MHz dot clock
// enable `dce`. The character clock is dce/8 in 80-column text, else
// dce/16. At each character the card fetches the word at ma*2 (graphics:
// bank ra[0], offset ma*2) and shows it during the next character, so
// display enable and the syncs are delayed by one character to match.
//
// Registers: 3D0-3D7 CRTC (even: index, odd: data), 3D8 mode, 3D9 colour
// select, 3DA status, 3DB/3DC light pen latch clear/set.
//
// Not modelled yet (later, for cycle exactness, see docs/PLAN.md M2): CPU
// wait states and snow, the exact blanking and sync widths of the card.
`default_nettype none

module cga (
    input  wire         clk,
    input  wire         rst,
    input  wire         dce,            // 14.31818 MHz dot clock enable
    input  wire         composite,      // monitor: composite (TV), else RGBI
    input  wire         comp_k_wr,      // composite picture settings, see
    input  wire   [4:0] comp_k_a,       // cga_composite
    input  wire   [7:0] comp_k_wdata,

    // I/O ports 3D0-3DF (a = port[3:0])
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [3:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata,

    // Video memory B8000-BFFFF (16 KiB, mirrored)
    input  wire         mem_wr,
    input  wire  [13:0] mem_a,
    input  wire   [7:0] mem_wdata,
    output logic  [7:0] mem_rdata,      // one cycle after mem_a

    // Character generator (8x8, 256 characters), loaded by the host
    input  wire         font_wr,
    input  wire  [10:0] font_a,
    input  wire   [7:0] font_wdata,

    // Raster
    output logic        ce,
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb
);
    // ---------------------------------------------------------------------
    // Registers

    logic [5:0] mode;           // 3D8
    logic [5:0] color;          // 3D9
    logic       lpen_trig;

    wire hres    = mode[0];     // 80-column text
    wire gfx     = mode[1];
    wire bw      = mode[2];
    wire vid_en  = mode[3];
    wire hres_gfx = mode[4];    // 640x200
    wire blink_en = mode[5];

    logic [7:0] crtc_rdata;
    logic       crtc_de, crtc_hs, crtc_vs, crtc_cursor, crtc_frame;
    logic [13:0] ma;
    logic [4:0]  ra;

    wire crtc_sel = io_a[3] == 1'b0;

    always_ff @(posedge clk) begin
        if (io_wr) begin
            case (io_a)
            4'h8: mode <= io_wdata[5:0];
            4'h9: color <= io_wdata[5:0];
            4'hb: lpen_trig <= 0;
            4'hc: lpen_trig <= 1;
            default: ;
            endcase
        end
        if (rst) begin
            mode <= 0;
            color <= 0;
            lpen_trig <= 0;
        end
    end

    // Status: [0] display inactive (memory can be accessed without snow),
    // [1] light pen triggered, [2] light pen switch (open), [3] vsync
    logic disp_d, vs_d;
    always_comb begin
        if (crtc_sel)
            io_rdata = io_a[0] ? crtc_rdata : 8'hff;
        else if (io_a == 4'ha)
            io_rdata = {4'hf, vs_d, 1'b1, lpen_trig, !disp_d};
        else
            io_rdata = 8'hff;
    end

    // ---------------------------------------------------------------------
    // Character clock: every 8 dots in 80-column text, else every 16

    logic [3:0] dot;            // dot within the character
    wire last_dot = hres ? dot[2:0] == 3'd7 : dot == 4'd15;
    wire cce = dce && last_dot;

    always_ff @(posedge clk) begin
        if (dce)
            dot <= last_dot ? 4'd0 : dot + 1'b1;
        if (rst)
            dot <= 0;
    end

    crtc6845 crtc (
        .clk(clk), .rst(rst), .cce(cce),
        .wr(io_wr && crtc_sel), .rd(io_rd && crtc_sel), .a0(io_a[0]),
        .wdata(io_wdata), .rdata(crtc_rdata), .lpen(io_wr && io_a == 4'hc),
        .ma(ma), .ra(ra), .de(crtc_de), .hsync(crtc_hs), .vsync(crtc_vs),
        .cursor(crtc_cursor), .frame(crtc_frame)
    );

    // ---------------------------------------------------------------------
    // Video memory: even and odd byte lanes of 8K x 8

    logic [7:0] vram_even [0:8191];
    logic [7:0] vram_odd  [0:8191];
    logic [7:0] cpu_even, cpu_odd;
    logic       cpu_odd_sel;

    always_ff @(posedge clk) begin
        if (mem_wr && !mem_a[0])
            vram_even[mem_a[13:1]] <= mem_wdata;
        if (mem_wr && mem_a[0])
            vram_odd[mem_a[13:1]] <= mem_wdata;
        cpu_even <= vram_even[mem_a[13:1]];
        cpu_odd <= vram_odd[mem_a[13:1]];
        cpu_odd_sel <= mem_a[0];
    end
    assign mem_rdata = cpu_odd_sel ? cpu_odd : cpu_even;

    // Fetch for the character being displayed: text ma*2, graphics
    // bank ra[0] at ma*2
    wire [12:0] fetch_word = gfx ? {ra[0], ma[11:0]} : ma[12:0];
    logic [7:0] f_even, f_odd;
    always_ff @(posedge clk) begin
        f_even <= vram_even[fetch_word];
        f_odd <= vram_odd[fetch_word];
    end

    logic [7:0] font [0:2047];
    always_ff @(posedge clk)
        if (font_wr)
            font[font_a] <= font_wdata;

    // ---------------------------------------------------------------------
    // Pixel pipeline. At each character clock the fetched word and the
    // CRTC outputs for that character are latched; they are shown during
    // the next character.

    logic [7:0]  c_chr, c_attr;        // or graphics bytes 0 and 1
    logic        c_de, c_hs, c_vs, c_cursor;
    logic [2:0]  c_ra;
    logic [7:0]  glyph;
    logic [4:0]  blink_cnt;

    always_ff @(posedge clk) begin
        if (cce) begin
            c_chr <= f_even;
            c_attr <= f_odd;
            c_de <= crtc_de;
            c_hs <= crtc_hs;
            c_vs <= crtc_vs;
            c_cursor <= crtc_cursor;
            c_ra <= ra[2:0];
        end
        if (crtc_frame)
            blink_cnt <= blink_cnt + 1'b1;
        if (rst)
            blink_cnt <= 0;
    end

    // Font row of the latched character (ready one cycle after cce, long
    // before the first dot of the character)
    always_ff @(posedge clk)
        glyph <= font[{c_chr, c_ra}];

    // The pixel at the current dot of the displayed character
    wire  [3:0] pdot = dot;
    logic [3:0] px;             // RGBI
    logic [2:0] bit_i;          // text: glyph bit
    logic       fg_on;
    logic       b;              // 640: pixel bit
    logic [1:0] p;              // 320: pixel value
    logic [2:0] pi;             // 320: pixel within the word
    always_comb begin
        // Text: 80 columns one dot per glyph bit, 40 columns two
        bit_i = hres ? 3'd7 - pdot[2:0] : 3'd7 - pdot[3:1];
        fg_on = glyph[bit_i];
        if (blink_en && c_attr[7] && !blink_cnt[4])
            fg_on = 0;
        if (c_cursor)
            fg_on = 1;

        // 640x200: one bit per dot, foreground from the colour register
        b = pdot[3] ? c_attr[3'd7 - pdot[2:0]] : c_chr[3'd7 - pdot[2:0]];

        // 320x200: two bits per pixel, two dots per pixel
        pi = pdot[3:1];
        p = pi[2] ? c_attr[3'd7 - {pi[1:0], 1'b0} -: 2] : c_chr[3'd7 - {pi[1:0], 1'b0} -: 2];

        if (!gfx)
            px = fg_on ? c_attr[3:0] : (blink_en ? {1'b0, c_attr[6:4]} : c_attr[7:4]);
        else if (hres_gfx)
            px = b ? color[3:0] : 4'd0;
        // Palette 0: green/red/brown, 1: cyan/magenta/white, with the
        // colour burst off (B/W) and palette 0: cyan/red/white
        else if (p == 0)
            px = color[3:0];
        else
            px = {color[4], p[1], p[0], color[5] ? 1'b1 : bw && p[0]};
    end

    // RGBI to 24-bit, with the 5153 monitor's brown
    function automatic logic [23:0] rgbi(logic [3:0] c);
        logic [7:0] lo;
        lo = c[3] ? 8'h55 : 8'h00;
        if (c == 4'd6)
            return 24'haa5500;
        return {c[2] ? 8'haa + lo : lo, c[1] ? 8'haa + lo : lo, c[0] ? 8'haa + lo : lo};
    endfunction

    // The colour of the current dot: picture, border (none in 640x200,
    // where the colour register sets the foreground) or blank
    logic [3:0] out_c;
    always_comb begin
        if (!vid_en || c_hs || c_vs)
            out_c = 0;
        else if (c_de)
            out_c = px;
        else
            out_c = hres_gfx && gfx ? 4'd0 : color[3:0];
    end

    // Composite colour burst. The card's sync circuit makes the burst only
    // when the CRTC's hsync lasts 7 LCLKs (112 dots): with the BIOS's width
    // of 10 characters that holds in 40-column and graphics modes, not in
    // 80-column text (8088 MPH sets the width to 16 there). A border colour
    // with chroma also gives the TV something to lock to (reenigne).
    logic [7:0] hs_len;
    logic       hs_prev, hs_burst;
    always_ff @(posedge clk) begin
        if (dce) begin
            hs_prev <= c_hs;
            if (c_hs)
                hs_len <= hs_len == 8'hff ? hs_len : hs_len + 1'b1;
            else
                hs_len <= 0;
            if (hs_prev && !c_hs)
                hs_burst <= hs_len >= 8'd112;
        end
    end
    wire burst = hs_burst || color[3:0] != 4'd0;

    // Composite: the decoder's picture lags by its latency, so the syncs
    // are delayed to match
    // cga_composite LATENCY, plus the dot rgb takes it here
    localparam int CL = 11;
    logic [23:0] comp_rgb;
    logic [CL-1:0] hs_d, vs_d2, blank_d;
    cga_composite comp (
        .clk(clk), .dce(dce), .rgbi(out_c), .phase(dot[1:0]),
        .bw(bw), .text80(hres && !gfx), .burst(burst),
        .k_wr(comp_k_wr), .k_a(comp_k_a), .k_wdata(comp_k_wdata), .rgb(comp_rgb)
    );

    always_ff @(posedge clk) begin
        ce <= dce;
        if (dce) begin
            hs_d <= {hs_d[CL-2:0], c_hs};
            vs_d2 <= {vs_d2[CL-2:0], c_vs};
            blank_d <= {blank_d[CL-2:0], c_hs || c_vs};
            disp_d <= c_de;
            vs_d <= c_vs;
            if (composite) begin
                hs <= hs_d[CL-1];
                vs <= vs_d2[CL-1];
                blank <= blank_d[CL-1];
                rgb <= comp_rgb;
            end else begin
                hs <= c_hs;
                vs <= c_vs;
                blank <= c_hs || c_vs;
                rgb <= rgbi(out_c);
            end
        end
    end
endmodule

`default_nettype wire
