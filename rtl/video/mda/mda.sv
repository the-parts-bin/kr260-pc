// IBM Monochrome Display Adapter with Hercules Graphics Card extensions:
// 4 KiB (MDA) or 64 KiB (Hercules) of video RAM at B0000, MC6845 CRTC,
// 80x25 text with 9-dot characters from an 8x14 font, and (Hercules)
// 720x348 graphics with two pages.
//
// Everything runs from the 16.257 MHz dot clock enable `dce`. In text mode
// the character clock is dce/9, in graphics mode dce/16 (two bytes, 16
// pixels per character). Like the CGA, the fetched word is shown during
// the next character, and display enable and the syncs are delayed to
// match.
//
// Registers: 3B0-3B7 CRTC (even: index, odd: data), 3B8 mode control,
// 3BA status, 3BF Hercules configuration.
//
// Attributes (MDA): xxxx0000 and xxxx1000 with bits 6-4 = 000 are
// invisible, bits 6-4 = 111 with 2-0 = 000 reverse video, 2-0 = 001
// underline (scan line 12); bit 3 intensity, bit 7 blink (or background
// intensity with blink off). In characters C0-DF the ninth dot repeats the
// eighth (line drawing), elsewhere it is background.
//
// Output levels: off 0, normal 0xAA, intense 0xFF (white; a monitor tint
// is up to the display path).
`default_nettype none

module mda #(
    parameter bit HERCULES = 1
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         dce,            // 16.257 MHz dot clock enable

    // I/O ports 3B0-3BF (a = port[3:0])
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [3:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata,

    // Video memory B0000-BFFFF (offset within B0000)
    input  wire         mem_wr,
    input  wire  [15:0] mem_a,
    input  wire   [7:0] mem_wdata,
    output logic  [7:0] mem_rdata,      // one cycle after mem_a
    output logic        mem_sel,        // mem_a is decoded by this card

    // Character generator (8x14, 256 characters, 16 bytes each), loaded
    // by the host
    input  wire         font_wr,
    input  wire  [11:0] font_a,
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

    logic [7:0] mode;           // 3B8
    logic [1:0] config_r;       // 3BF: [0] allow graphics, [1] allow page 2

    wire gfx      = HERCULES && mode[1] && config_r[0];
    wire vid_en   = mode[3];
    wire blink_en = mode[5];
    wire page     = HERCULES && mode[7] && config_r[1];

    logic [7:0] crtc_rdata;
    logic       crtc_de, crtc_hs, crtc_vs, crtc_cursor, crtc_frame;
    logic [13:0] ma;
    logic [4:0]  ra;

    wire crtc_sel = io_a[3] == 1'b0;

    always_ff @(posedge clk) begin
        if (io_wr) begin
            if (io_a == 4'h8)
                mode <= io_wdata;
            if (io_a == 4'hf && HERCULES)
                config_r <= io_wdata[1:0];
        end
        if (rst) begin
            mode <= 0;
            config_r <= 0;
        end
    end

    // Status 3BA: [0] horizontal drive, [3] video (dot) active, Hercules
    // [7] vertical retrace (low during retrace)
    logic hs_s, vs_s, dot_s;
    always_comb begin
        if (crtc_sel)
            io_rdata = io_a[0] ? crtc_rdata : 8'hff;
        else if (io_a == 4'ha)
            io_rdata = {HERCULES ? !vs_s : 1'b1, 3'b111, dot_s, 2'b00, hs_s};
        else
            io_rdata = 8'hff;
    end

    // ---------------------------------------------------------------------
    // Character clock: every 9 dots in text, 16 in graphics

    logic [3:0] dot;
    wire last_dot = gfx ? dot == 4'd15 : dot == 4'd8;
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
        .wdata(io_wdata), .rdata(crtc_rdata), .lpen(1'b0),
        .ma(ma), .ra(ra), .de(crtc_de), .hsync(crtc_hs), .vsync(crtc_vs),
        .cursor(crtc_cursor), .frame(crtc_frame)
    );

    // ---------------------------------------------------------------------
    // Video memory: even and odd byte lanes. MDA: 4 KiB mirrored over
    // B0000-B7FFF; Hercules: 64 KiB, B0000-BFFFF (the second page at B8000
    // only when enabled in 3BF).

    localparam int WORDS = HERCULES ? 32768 : 2048;
    localparam int AW = HERCULES ? 15 : 11;

    logic [7:0] vram_even [0:WORDS-1];
    logic [7:0] vram_odd  [0:WORDS-1];
    logic [7:0] cpu_even, cpu_odd;
    logic       cpu_odd_sel;

    assign mem_sel = HERCULES ? (!mem_a[15] || config_r[1]) : !mem_a[15];
    wire [AW-1:0] cpu_word = AW'(mem_a[15:1]);

    always_ff @(posedge clk) begin
        if (mem_wr && mem_sel && !mem_a[0])
            vram_even[cpu_word] <= mem_wdata;
        if (mem_wr && mem_sel && mem_a[0])
            vram_odd[cpu_word] <= mem_wdata;
        cpu_even <= vram_even[cpu_word];
        cpu_odd <= vram_odd[cpu_word];
        cpu_odd_sel <= mem_a[0];
    end
    assign mem_rdata = cpu_odd_sel ? cpu_odd : cpu_even;

    // Fetch: text ma*2; graphics page * 32K + bank ra[1:0] * 8K + ma*2
    wire [14:0] fetch_word = gfx ? {page, ra[1:0], ma[11:0]} : {4'd0, ma[10:0]};
    logic [7:0] f_even, f_odd;
    always_ff @(posedge clk) begin
        f_even <= vram_even[AW'(fetch_word)];
        f_odd <= vram_odd[AW'(fetch_word)];
    end

    logic [7:0] font [0:4095];
    always_ff @(posedge clk)
        if (font_wr)
            font[font_a] <= font_wdata;

    // ---------------------------------------------------------------------
    // Pixel pipeline

    logic [7:0] c_chr, c_attr;          // or graphics bytes 0 and 1
    logic       c_de, c_hs, c_vs, c_cursor;
    logic [3:0] c_ra;
    logic [7:0] glyph;
    logic [4:0] blink_cnt;

    always_ff @(posedge clk) begin
        if (cce) begin
            c_chr <= f_even;
            c_attr <= f_odd;
            c_de <= crtc_de;
            c_hs <= crtc_hs;
            c_vs <= crtc_vs;
            c_cursor <= crtc_cursor;
            c_ra <= ra[3:0];
        end
        if (crtc_frame)
            blink_cnt <= blink_cnt + 1'b1;
        if (rst)
            blink_cnt <= 0;
    end

    always_ff @(posedge clk)
        glyph <= font[{c_chr, c_ra}];

    // Pixel level: 0 off, 1 normal, 2 intense
    logic [1:0] lvl;
    logic       on, b9, invisible, reverse, underline, fg_int, bg_int, gbit;
    always_comb begin
        // Text: the glyph bit for this dot (the ninth dot repeats the
        // eighth in C0-DF)
        b9 = c_chr[7:5] == 3'b110 ? glyph[0] : 1'b0;
        on = dot == 4'd8 ? b9 : glyph[3'd7 - dot[2:0]];
        invisible = c_attr[6:4] == 3'b000 && c_attr[2:0] == 3'b000;
        reverse = c_attr[6:4] == 3'b111 && c_attr[2:0] == 3'b000;
        underline = c_attr[2:0] == 3'b001 && c_ra == 4'd12;
        fg_int = c_attr[3];
        bg_int = !blink_en && c_attr[7];
        if (blink_en && c_attr[7] && !blink_cnt[4])
            on = 0;
        if (underline || c_cursor)
            on = 1;
        if (invisible && !c_cursor)
            lvl = 0;
        else if (reverse)
            lvl = on ? 2'd0 : (bg_int ? 2'd2 : 2'd1);
        else
            lvl = on ? (fg_int ? 2'd2 : 2'd1) : 2'd0;

        // Graphics: one bit per dot, byte 0 then byte 1
        gbit = dot[3] ? c_attr[3'd7 - dot[2:0]] : c_chr[3'd7 - dot[2:0]];
        if (gfx)
            lvl = gbit ? 2'd2 : 2'd0;
    end

    always_ff @(posedge clk) begin
        ce <= dce;
        if (dce) begin
            hs <= c_hs;
            vs <= c_vs;
            blank <= c_hs || c_vs;
            hs_s <= c_hs;
            vs_s <= c_vs;
            dot_s <= c_de && lvl != 0;
            if (!vid_en || !c_de)
                rgb <= 0;
            else
                rgb <= lvl == 2 ? 24'hffffff : lvl == 1 ? 24'haaaaaa : 24'h000000;
        end
    end
endmodule

`default_nettype wire
