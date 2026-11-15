// IBM CGA, cycle-exact: XTCE-Blue's CGA and 6845 (cache/xtceblue/src/core/
// Cga.h, Cga.cpp, Crtc.h, Crtc.cpp, MIT; MartyPC's research), for the
// cycle-exact XT (docs/M2.md), where it takes cga.sv's place.
//
// The card runs on the 14.31818 MHz master clock, three ticks per CPU clock;
// a character is 8 ticks (80-column text) or 16. Everything happens at CPU
// clock edges (ce), in the reference's order: the CPU's access in that clock
// (6845 and card registers, status, light pen, a VRAM write), then tick3().
// A character boundary within those three ticks is a character step: draw
// the current character with the state before the 6845's tick, tick the
// 6845, fetch the next character's bytes, apply a pending clock change (only
// at a 16-tick boundary). The monitor's beam (its flyback after the 6845's
// syncs) decides when a frame is complete, which paces the cursor and text
// blinking.
//
// The picture: in the machine clocks after a character step, the next
// character's bytes and the drawn character's graphics bytes are read from
// VRAM (before the next CPU write, which lands at a CPU clock edge), and the
// character's 8 or 16 dots (RGBI) go into a FIFO that the dot clock (dce)
// empties, with the 6845's syncs: the raster output of cga.sv, through the
// same RGBI or composite (cga_composite) path.
`default_nettype none

module cgax (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,             // CPU clock edge
    input  wire         dce,            // dot clock enable (14.31818 MHz)
    input  wire         composite,      // monitor: composite (TV), else RGBI

    // CPU access in the clock ending at ce
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [3:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata,       // for io_a, now
    input  wire         mem_wr,         // with ce
    input  wire  [13:0] mem_a,          // also the read address
    input  wire   [7:0] mem_wdata,
    output logic  [7:0] mem_rdata,      // a machine clock after mem_a

    // Character generator from the load port
    input  wire         font_wr,
    input  wire  [10:0] font_a,
    input  wire   [7:0] font_wdata,

    // Composite picture settings (cga_composite)
    input  wire         comp_k_wr,
    input  wire   [4:0] comp_k_a,
    input  wire   [7:0] comp_k_wdata,

    // Debug (the lockstep compares it with XTCE-Blue's): ticks [57:54],
    // lchar 53, in_hsync 52, in_vsync 51, horizontal_de 50, vertical_de 49,
    // hsc [48:45], vsc [44:40], hcc [39:32], vlc [31:24], vcc [23:16],
    // vma [13:0]
    output logic [63:0] dbg,
    // vtac [61:56], in_vta 55, last_line 54, last_row 53, previous_last_line
    // 52, in_last_vblank_line 51, sel [50:46], vma_t [45:32], start address
    // latch [29:16], cursor_active 15
    output logic [63:0] dbg2,
    output logic [143:0] dbg_regs,      // the 6845's R0-R17

    output logic        ce_out,
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb
);
    localparam int XRES_MAX = 114 * 8;          // CGA_XRES_MAX
    localparam int MAX_CLOCK = XRES_MAX * 262;  // CGA_MAX_CLOCK
    localparam int VSYNC_MIN = 64;              // CGA_MONITOR_VSYNC_MIN
    // ---------------------------------------------------------------------
    // 6845 (Crtc6845)

    typedef struct packed {
        logic [17:0][7:0] r;
        logic  [4:0] sel;               // 18: invalid
        logic [15:0] start_address;
        logic [15:0] start_address_latch;
        logic [15:0] cursor_address;
        logic        cursor_enabled;
        logic  [7:0] cursor_start_line;
        logic        cursor_active;
        logic        blink_state;
        logic  [3:0] frames;            // only frames % 8 / % 16 matter
        logic        has_blink_rate;
        logic        slow_blink;        // rate 16, else 8
        logic  [7:0] hcc;
        logic  [7:0] vlc;
        logic  [7:0] vcc;
        logic  [7:0] vsc;
        logic  [3:0] hsc;
        logic  [7:0] vtac;
        logic        in_vta;
        logic        last_line;
        logic        last_row;
        logic        previous_last_line;
        logic [15:0] vma;
        logic [15:0] vma_t;
        logic        in_hsync;
        logic        in_vsync;
        logic        horizontal_de;
        logic        vertical_de;
        logic        in_last_vblank_line;
    } crtc_t;

    function automatic logic den(crtc_t x); return x.horizontal_de && x.vertical_de; endfunction

    function automatic logic cursor_immediate(crtc_t x);
        logic cur;
        cur = x.cursor_enabled && x.vma == x.cursor_address && x.cursor_active;
        if (x.has_blink_rate)
            cur = cur && x.blink_state;
        return cur;
    endfunction

    function automatic crtc_t crtc_select(crtc_t x_in, logic [7:0] d);
        crtc_t x = x_in;
        x.sel = d > 17 ? 5'd18 : 5'(d);
        return x;
    endfunction

    function automatic crtc_t crtc_write(crtc_t x_in, logic [7:0] d);
        crtc_t x = x_in;
        case (x.sel)
        5'd0, 5'd1, 5'd2, 5'd3: x.r[x.sel] = d;
        5'd4: x.r[4] = d & 8'h7f;
        5'd5: x.r[5] = d & 8'h1f;
        5'd6: x.r[6] = d & 8'h7f;
        5'd7: x.r[7] = d & 8'h7f;
        5'd8: x.r[8] = d & 8'h03;
        5'd9: x.r[9] = d & 8'h1f;
        5'd10: begin
            x.r[10] = d & 8'h7f;
            x.cursor_start_line = d & 8'h1f;
            case (d[6:5])
            2'b00: begin x.cursor_enabled = 1; x.has_blink_rate = 0; end
            2'b01: begin x.cursor_enabled = 0; x.has_blink_rate = 0; end
            2'b10: begin x.cursor_enabled = 1; x.has_blink_rate = 1; x.slow_blink = 0; end
            default: begin x.cursor_enabled = 1; x.has_blink_rate = 1; x.slow_blink = 1; end
            endcase
        end
        5'd11: x.r[11] = d & 8'h1f;
        5'd12: begin
            x.r[12] = d & 8'h3f;
            x.start_address = {x.r[12], x.r[13]};
        end
        5'd13: begin
            x.r[13] = d;
            x.start_address = {x.r[12], x.r[13]};
        end
        5'd14: begin
            x.r[14] = d & 8'h3f;
            x.cursor_address = {x.r[14], x.r[15]};
        end
        5'd15: begin
            x.r[15] = d;
            x.cursor_address = {x.r[14], x.r[15]};
        end
        default: ;
        endcase
        return x;
    endfunction

    function automatic logic [7:0] crtc_read(crtc_t x, logic a);
        if (!a)
            return 8'hff;
        if (x.sel >= 14 && x.sel <= 17)
            return x.r[x.sel];
        return 8'hff;
    endfunction

    function automatic crtc_t latch_lightpen(crtc_t x_in);
        crtc_t x = x_in;
        x.r[16] = {2'b00, x.vma[13:8]};
        x.r[17] = x.vma[7:0];
        return x;
    endfunction

    function automatic crtc_t start_of_frame(crtc_t x_in);
        crtc_t x = x_in;
        x.frames = x.frames + 1'b1;
        x.in_vta = 0;
        x.last_row = 0;
        x.last_line = 0;
        x.vtac = 0;
        x.vcc = 0;
        x.vlc = 0;
        x.start_address_latch = x.start_address;
        x.vma = x.start_address;
        x.vma_t = x.vma;
        x.horizontal_de = 1;
        x.vertical_de = 1;
        x.in_vsync = 0;
        return x;
    endfunction

    function automatic crtc_t last_line_(crtc_t x_in);
        crtc_t x = x_in;
        if (x.in_vta)
            return x;
        if (x.r[5] != 0) begin
            x.in_vta = 1;
            x.last_row = 0;
            x.last_line = 0;
        end else
            x = start_of_frame(x);
        return x;
    endfunction

    // tick()
    function automatic crtc_t crtc_tick(crtc_t x_in);
        crtc_t x = x_in;
        logic end_of_line, end_of_row, at_vt;
        end_of_line = x.hcc == x.r[0];
        end_of_row = x.vlc == x.r[9];
        at_vt = x.vcc == x.r[4];
        if (x.hcc == 0) begin
            if (x.vlc == x.cursor_start_line && !x.in_vta)
                x.cursor_active = 1;
            if (x.vcc == 0 && x.vlc == 0)
                x.vma = x.start_address_latch;
            if (at_vt) begin
                x.last_row = 1;
                x.last_line = end_of_row && !x.previous_last_line && !x.in_hsync;
                x.vtac = 0;
            end else
                x.last_line = 0;
        end
        x.hcc = x.hcc + 1'b1;
        if (x.hcc == 0) begin
            x.horizontal_de = 1;
            if (x.vcc == 0)
                x.vma = x.start_address_latch;
        end
        x.vma = x.vma + 1'b1;
        if (x.in_hsync) begin
            x.hsc = x.hsc - 1'b1;
            if (x.hsc == 0) begin
                x.previous_last_line = at_vt && end_of_row;
                if (x.in_vsync) begin
                    x.vsc = x.vsc + 1'b1;
                    if (x.vsc == 16) begin
                        x.in_last_vblank_line = 1;
                        x.vsc = 0;
                        x.in_vsync = 0;
                    end
                end
                x.in_hsync = 0;
            end
        end
        if (x.hcc == x.r[1]) begin
            if (end_of_row)
                x.vma_t = x.vma;
            x.horizontal_de = 0;
        end
        if (x.hcc == x.r[2]) begin
            x.hsc = x.r[3][3:0];
            x.in_hsync = 1;
        end
        if (end_of_line) begin
            if (x.vlc == x.r[11] && !x.in_vta)
                x.cursor_active = 0;
            if (x.in_last_vblank_line) begin
                x.in_last_vblank_line = 0;
                x.in_vsync = 0;
            end
            x.hcc = 0;
            x.horizontal_de = 1;
            x.vma = x.vma_t;
            if (end_of_row) begin
                x.vlc = 0;
                x.vcc = x.vcc + 1'b1;
                x.vma = x.vma_t;
                if (x.vcc == x.r[7]) begin
                    x.in_vsync = 1;
                    if (x.has_blink_rate &&
                        (x.slow_blink ? x.frames[3:0] == 0 : x.frames[2:0] == 0))
                        x.blink_state = !x.blink_state;
                end
                if (x.last_line)
                    x = last_line_(x);
            end else begin
                x.vlc = (x.vlc + 1'b1) & 8'h1f;
                if (x.vlc == x.cursor_start_line && !x.in_vta)
                    x.cursor_active = 1;
            end
            if (x.vcc == x.r[6])
                x.vertical_de = 0;
            if (x.in_vta) begin
                x.vtac = x.vtac + 1'b1;
                if (x.vtac > x.r[5])
                    x = start_of_frame(x);
            end
        end
        return x;
    endfunction

    // ---------------------------------------------------------------------
    // CGA (Cga.h)

    typedef struct packed {
        logic  [3:0] ticks;             // ticks_ mod 16
        logic        lchar;             // clock divisor 2 (16-tick characters)
        logic [15:0] vma;
        logic        lp_latch;
        logic  [4:0] blink_ticks;
        logic        cursor_blink_state;
        logic        text_blink_state;
        logic        text_blinking_enabled;
        logic  [7:0] mode_byte;
        logic        clock_pending;
        logic        mode_enable, mode_bw, mode_graphics, mode_blinking, mode_hires_gfx, mode_hires_text;
        logic  [7:0] cc_register_byte;
        logic  [3:0] cc_overscan_color;
        logic  [3:0] cc_alt_color;
        logic  [2:0] cc_palette;
        logic  [3:0] cur_fg, cur_bg;
        logic  [7:0] cur_char;
        logic  [3:0] monitor_hsync_countdown;
        logic        monitor_vsync_pending;
        logic [10:0] beam_x;
        logic  [9:0] beam_y;
        logic [17:0] rba;
    } cga_t;

    function automatic cga_t update_palette(cga_t x_in);
        cga_t x = x_in;
        if (x.mode_bw && x.mode_graphics && !x.mode_hires_gfx)
            x.cc_palette = 4;
        else if (x.cc_register_byte[5])
            x.cc_palette = 2;
        else
            x.cc_palette = 0;
        if (x.cc_register_byte[4])
            x.cc_palette = x.cc_palette + 1'b1;
        x.cc_alt_color = x.cc_register_byte[3:0];
        if (!x.mode_hires_gfx)
            x.cc_overscan_color = x.cc_alt_color;
        return x;
    endfunction

    function automatic cga_t update_clock(cga_t x_in);
        cga_t x = x_in;
        if (x.clock_pending && x.ticks == 0) begin
            x.lchar = !x.mode_hires_text;
            x.clock_pending = 0;
        end
        return x;
    endfunction

    function automatic cga_t update_mode(cga_t x_in);
        cga_t x = x_in;
        if (x.mode_hires_text != x.mode_byte[0])
            x.clock_pending = 1;
        x.mode_hires_text = x.mode_byte[0];
        x.mode_graphics = x.mode_byte[1];
        x.mode_bw = x.mode_byte[2];
        x.mode_enable = x.mode_byte[3];
        x.mode_hires_gfx = x.mode_byte[4];
        x.mode_blinking = x.mode_byte[5];
        x.cc_overscan_color = x.mode_hires_gfx ? 4'd0 : x.cc_alt_color;
        x = update_palette(x);
        return update_clock(x);
    endfunction

    // updateCursorBlink()
    function automatic cga_t update_cursor_blink(cga_t x_in);
        cga_t x = x_in;
        x.blink_ticks = x.blink_ticks + 1'b1;
        if (x.blink_ticks[2:0] == 0)
            x.cursor_blink_state = !x.cursor_blink_state;
        if (x.blink_ticks[3:0] == 0)
            x.text_blink_state = !x.text_blink_state;
        return x;
    endfunction

    // The monitor: hsync(), vsync()
    function automatic cga_t mon_hsync(cga_t x_in);
        cga_t x = x_in;
        if (x.beam_x > 0)
            x.beam_y = x.beam_y + 1'b1;
        x.beam_x = 0;
        x.rba = 18'(XRES_MAX * int'(x.beam_y));
        return x;
    endfunction

    function automatic cga_t mon_vsync(cga_t x_in);
        cga_t x = x_in;
        if (x.beam_y > VSYNC_MIN) begin
            x.beam_x = 0;
            x.beam_y = 0;
            x.rba = 0;
            x = update_cursor_blink(x);
        end
        return x;
    endfunction

    // ---------------------------------------------------------------------
    // One CPU clock

    crtc_t cr, cr_n;
    cga_t  cg, cg_n;

    // A character step's draw (taken at the edge): the state it uses
    typedef struct packed {
        logic        lchar;
        logic        den;
        logic        cursor;            // isCursorActive()
        logic  [2:0] row;               // vlc
        logic [15:0] vma;               // the CGA's vma (graphics address)
        logic        mode_enable, mode_graphics, mode_hires_gfx;
        logic  [3:0] fg, bg, overscan, alt;
        logic  [2:0] palette;
        logic  [7:0] char_;
        logic        text_blank;        // text blinking off: background only
        logic        hs, vs;            // the 6845's syncs during it
    } draw_t;

    draw_t draw_n;
    logic  step_n;

    always_comb begin
        logic [3:0] mask, width, mon_width;
        logic [4:0] distance;           // up to 16
        logic was_hsync, was_vsync;
        mask = 0;
        distance = 0;
        width = 0;
        mon_width = 0;
        was_hsync = 0;
        was_vsync = 0;
        cr_n = cr;
        cg_n = cg;
        draw_n = '0;
        step_n = 0;
        if (ce) begin
            // The CPU's access
            if (io_wr)
                case (io_a)
                4'h0, 4'h2, 4'h4: cr_n = crtc_select(cr_n, io_wdata);
                4'h1, 4'h3, 4'h5: cr_n = crtc_write(cr_n, io_wdata);
                4'h8: begin
                    cg_n.mode_byte = io_wdata;
                    cg_n = update_mode(cg_n);
                end
                4'h9: begin
                    cg_n.cc_register_byte = io_wdata;
                    cg_n = update_palette(cg_n);
                end
                default: ;
                endcase
            if ((io_wr || io_rd) && io_a == 4'hb)
                cg_n.lp_latch = 0;
            if ((io_wr || io_rd) && io_a == 4'hc) begin
                if (!cg_n.lp_latch)
                    cr_n = latch_lightpen(cr_n);
                cg_n.lp_latch = 1;
            end

            // tick3(): at most one character boundary in three ticks
            mask = cg_n.lchar ? 4'hf : 4'h7;
            distance = {1'b0, mask} + 1'b1 - {1'b0, cg_n.ticks & mask};
            if (distance <= 3) begin
                cg_n.ticks = cg_n.ticks + distance[3:0];
                // tickCharacter(): tick_lchar()/tick_hchar(), the draw
                step_n = 1;
                draw_n.lchar = cg_n.lchar;
                draw_n.den = den(cr_n);
                draw_n.cursor = cursor_immediate(cr_n) && cg_n.cursor_blink_state;
                draw_n.row = cr_n.vlc[2:0];
                draw_n.vma = cg_n.vma;
                draw_n.mode_enable = cg_n.mode_enable;
                draw_n.mode_graphics = cg_n.mode_graphics;
                draw_n.mode_hires_gfx = cg_n.mode_hires_gfx;
                draw_n.fg = cg_n.cur_fg;
                draw_n.bg = cg_n.cur_bg;
                draw_n.overscan = cg_n.cc_overscan_color;
                draw_n.alt = cg_n.cc_alt_color;
                draw_n.palette = cg_n.cc_palette;
                draw_n.char_ = cg_n.cur_char;
                draw_n.text_blank = cg_n.text_blinking_enabled && cg_n.text_blink_state;
                draw_n.hs = cr_n.in_hsync;
                draw_n.vs = cr_n.in_vsync;
                if (cg_n.rba < 18'(MAX_CLOCK - (cg_n.lchar ? 16 : 8))) begin
                    cg_n.beam_x = cg_n.beam_x + (cg_n.lchar ? 11'd16 : 11'd8);
                    cg_n.rba = cg_n.rba + (cg_n.lchar ? 18'd16 : 18'd8);
                    if (cg_n.beam_x >= 11'(XRES_MAX)) begin
                        cg_n.beam_x = 0;
                        cg_n.beam_y = cg_n.beam_y + 1'b1;
                        cg_n.rba = 18'(XRES_MAX * int'(cg_n.beam_y));
                    end
                end
                was_hsync = cr_n.in_hsync;
                was_vsync = cr_n.in_vsync;
                cr_n = crtc_tick(cr_n);
                cg_n.vma = cr_n.vma;
                if (was_vsync && !cr_n.in_vsync)
                    cg_n.monitor_vsync_pending = 1;
                if (cg_n.monitor_hsync_countdown != 0) begin
                    cg_n.monitor_hsync_countdown = cg_n.monitor_hsync_countdown - 1'b1;
                    if (cg_n.monitor_hsync_countdown == 0) begin
                        if (cg_n.monitor_vsync_pending) begin
                            cg_n.monitor_vsync_pending = 0;
                            cg_n = mon_vsync(cg_n);
                        end
                        cg_n = mon_hsync(cg_n);
                    end
                end
                if (!was_hsync && cr_n.in_hsync) begin
                    width = cr_n.r[3][3:0];
                    mon_width = cg_n.lchar ? 4'd5 : 4'd10;
                    cg_n.monitor_hsync_countdown = width == 0 ? mon_width :
                        width < mon_width ? width : mon_width;
                end
                // fetch_char(): the bytes come from VRAM after this edge
                cg_n = update_clock(cg_n);
                cg_n.ticks = cg_n.ticks + (4'd3 - distance[3:0]);
            end else
                cg_n.ticks = cg_n.ticks + 4'd3;
        end
    end

    // ---------------------------------------------------------------------
    // VRAM and font

    logic [7:0] vram_even [0:8191];
    logic [7:0] vram_odd  [0:8191];
    logic [7:0] font [0:2047];
    always_ff @(posedge clk)
        if (font_wr)
            font[font_a] <= font_wdata;

    logic       cpu_odd;
    logic [7:0] cpu_even_q, cpu_odd_q;
    always_ff @(posedge clk) begin
        if (ce && mem_wr) begin
            if (mem_a[0])
                vram_odd[mem_a[13:1]] <= mem_wdata;
            else
                vram_even[mem_a[13:1]] <= mem_wdata;
        end
        cpu_even_q <= vram_even[mem_a[13:1]];
        cpu_odd_q <= vram_odd[mem_a[13:1]];
        cpu_odd <= mem_a[0];
    end
    assign mem_rdata = cpu_odd ? cpu_odd_q : cpu_even_q;

    // After a step: the next character's bytes (fetch_char(), text address)
    // and the drawn character's graphics bytes
    draw_t      d;                      // the step being drawn
    logic [2:0] fstep;
    logic [12:0] a_text, a_gfx;
    logic [7:0] f_char, f_attr, g0, g1, glyph;
    logic       drawn;                  // d's dots are ready (one clock)
    always_ff @(posedge clk) begin
        drawn <= 0;
        if (step_n) begin
            d <= draw_n;
            fstep <= 1;
            a_text <= cg_n.vma[12:0];                       // (vma & 1FFF) << 1, as words
            a_gfx <= {draw_n.row[0], draw_n.vma[11:0]};     // (vma & FFF | row << 12) << 1
        end else begin
            case (fstep)
            3'd1: begin
                f_char <= vram_even[a_text];
                f_attr <= vram_odd[a_text];
                fstep <= 2;
            end
            3'd2: begin
                g0 <= vram_even[a_gfx];
                g1 <= vram_odd[a_gfx];
                glyph <= font[{d.char_, d.row}];
                fstep <= 3;
            end
            3'd3: begin
                drawn <= 1;
                fstep <= 0;
            end
            default: ;
            endcase
        end
        if (rst)
            fstep <= 0;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cr <= '0;
            cr.has_blink_rate <= 1;
            cg <= '0;
        end else begin
            cr <= cr_n;
            cg <= cg_n;
            if (fstep == 3'd3) begin
                // fetch_char()
                cg.cur_char <= f_char;
                cg.cur_fg <= f_attr[3:0];
                if (cg.mode_blinking) begin
                    cg.cur_bg <= {1'b0, f_attr[6:4]};
                    cg.text_blinking_enabled <= f_attr[7];
                end else begin
                    cg.cur_bg <= f_attr[7:4];
                    cg.text_blinking_enabled <= 0;
                end
            end
        end
    end

    always_comb begin
        dbg = '0;
        dbg[57:54] = cg.ticks;
        dbg[53] = cg.lchar;
        dbg[52] = cr.in_hsync;
        dbg[51] = cr.in_vsync;
        dbg[50] = cr.horizontal_de;
        dbg[49] = cr.vertical_de;
        dbg[48:45] = cr.hsc;
        dbg[44:40] = cr.vsc[4:0];
        dbg[39:32] = cr.hcc;
        dbg[31:24] = cr.vlc;
        dbg[23:16] = cr.vcc;
        dbg[13:0] = cr.vma[13:0];
        dbg2 = '0;
        dbg2[61:56] = cr.vtac[5:0];
        dbg2[55] = cr.in_vta;
        dbg2[54] = cr.last_line;
        dbg2[53] = cr.last_row;
        dbg2[52] = cr.previous_last_line;
        dbg2[51] = cr.in_last_vblank_line;
        dbg2[50:46] = cr.sel;
        dbg2[45:32] = cr.vma_t[13:0];
        dbg2[29:16] = cr.start_address_latch[13:0];
        dbg2[15] = cr.cursor_active;
        dbg_regs = cr.r;
    end

    // Status and register reads. On the IBM card (Technical Reference,
    // logic diagrams sheets 2 and 5) status bit 0 is the 6845's display
    // enable through one inverter, and bit 3 is VSYNC through U21, an LS174
    // clocked by HCLK (every 8 ticks). The 6845 changes its outputs up to
    // 250 ns (3.6 ticks) after its clock edge (tDTD, tVSD). So a read sees
    // display enable as it was before the last character step for 3 ticks,
    // and vertical retrace for 8 (in 80 columns, a whole character).
    // XTCE-Blue reports both at the step; CGA_XTCE_STATUS keeps that (the
    // lockstep against it). Area 5150's lockstep needs the 6845's delay:
    // with none, two of its four CPU/CGA phases start the elephant scene a
    // scanline off.
`ifdef CGA_XTCE_STATUS
    localparam int ST_DE_TICKS = 0, ST_VS_TICKS = 0;
`else
    localparam int ST_DE_TICKS = 3, ST_VS_TICKS = 8;
`endif
    always_comb begin
        case (io_a)
        4'h0, 4'h2, 4'h4: io_rdata = crtc_read(cr, 0);
        4'h1, 4'h3, 4'h5: io_rdata = crtc_read(cr, 1);
        // (inline: a named signal would change the Verilator snapshot layout)
        4'ha: io_rdata = 8'hf0 | (cg.lp_latch ? 8'h02 : 8'h00) |
                         (((int'(cg.ticks & (cg.lchar ? 4'hf : 4'h7)) < ST_VS_TICKS) ? d.vs : cr.in_vsync)
                            ? 8'h08 : 8'h00) |
                         (((int'(cg.ticks & (cg.lchar ? 4'hf : 4'h7)) < ST_DE_TICKS) ? !d.den : !den(cr))
                            ? 8'h01 : 8'h00);
        default: io_rdata = 8'hff;
        endcase
    end

    // ---------------------------------------------------------------------
    // The character's dots: draw_text_mode_*, draw_*_gfx_mode_char,
    // draw_solid_*

    function automatic logic [3:0] pal(logic [2:0] p, logic [1:0] v);
        case (p)
        3'd0: return v == 1 ? 4'd2 : v == 2 ? 4'd4 : 4'd6;
        3'd1: return v == 1 ? 4'd10 : v == 2 ? 4'd12 : 4'd14;
        3'd2: return v == 1 ? 4'd3 : v == 2 ? 4'd5 : 4'd7;
        3'd3: return v == 1 ? 4'd11 : v == 2 ? 4'd13 : 4'd15;
        3'd4: return v == 1 ? 4'd3 : v == 2 ? 4'd4 : 4'd7;
        default: return v == 1 ? 4'd11 : v == 2 ? 4'd12 : 4'd15;
        endcase
    endfunction

    logic [15:0][3:0] dots;
    always_comb begin
        logic [7:0] b;
        logic [1:0] v;
        for (int k = 0; k < 16; k++) begin
            dots[k] = d.overscan;
            b = k < 8 ? g0 : g1;
            v = b[3'd7 - 3'(((k % 8) / 2) * 2) -: 2];
            if (d.den) begin
                if (!d.mode_graphics) begin
                    if (d.cursor)
                        dots[k] = d.fg;
                    else if (!d.mode_enable)
                        dots[k] = 0;
                    else if (d.text_blank)
                        dots[k] = d.bg;
                    else
                        dots[k] = glyph[3'd7 - 3'(d.lchar ? k / 2 : k)] ? d.fg : d.bg;
                end else if (!d.lchar)
                    dots[k] = d.mode_hires_gfx ? 4'd0 : d.overscan;
                else if (d.mode_hires_gfx)
                    dots[k] = !d.mode_enable ? 4'd0 : b[3'd7 - 3'(k % 8)] ? d.alt : 4'd0;
                else
                    dots[k] = !d.mode_enable ? d.alt : v == 0 ? d.alt : pal(d.palette, v);
            end
        end
    end

    // ---------------------------------------------------------------------
    // Dot FIFO and raster output

    localparam int FD = 64;
    logic [5:0] wp, rp;
    logic [6:0] count;
    logic [7:0] fifo [FD];              // {hs, vs, carrier phase, RGBI}
    logic       running;
    logic [3:0] out_c;
    logic [1:0] out_ph;
    logic       out_hs, out_vs;
    logic [4:0] push_i;                 // dots of d still to push
    always_ff @(posedge clk) begin
        logic pop, push;
        pop = dce && running && count != 0;
        push = push_i != 0;
        if (drawn)
            push_i <= d.lchar ? 5'd16 : 5'd8;
        else if (push)
            push_i <= push_i - 1'b1;
        if (push) begin
            // a character starts at a tick multiple of 8: dot k's carrier
            // phase is k mod 4
            fifo[wp] <= {d.hs, d.vs, 2'((d.lchar ? 5'd16 : 5'd8) - push_i),
                         dots[(d.lchar ? 5'd16 : 5'd8) - push_i]};
            wp <= wp + 1'b1;
        end
        if (pop) begin
            {out_hs, out_vs, out_ph, out_c} <= fifo[rp];
            rp <= rp + 1'b1;
        end
        count <= count + 7'(push) - 7'(pop);
        if (count >= 24)
            running <= 1;
        if (rst) begin
            wp <= 0;
            rp <= 0;
            count <= 0;
            push_i <= 0;
            running <= 0;
        end
    end

    // RGBI with the 5153's brown, or composite (as cga.sv)
    function automatic logic [23:0] rgbi(logic [3:0] c);
        logic [7:0] lo;
        lo = c[3] ? 8'h55 : 8'h00;
        if (c == 4'd6)
            return 24'haa5500;
        return {c[2] ? 8'haa + lo : lo, c[1] ? 8'haa + lo : lo, c[0] ? 8'haa + lo : lo};
    endfunction

    logic [7:0] hs_len;
    logic       hs_prev, hs_burst;
    localparam int CL = 11;
    logic [CL-1:0] hs_d, vs_d;
    logic [23:0] comp_rgb;
    logic [3:0]  out_blanked;
    assign out_blanked = out_hs || out_vs ? 4'd0 : out_c;

    always_ff @(posedge clk) begin
        if (dce) begin
            hs_prev <= out_hs;
            if (out_hs)
                hs_len <= hs_len == 8'hff ? hs_len : hs_len + 1'b1;
            else
                hs_len <= 0;
            if (hs_prev && !out_hs)
                hs_burst <= hs_len >= 8'd112;
        end
    end

    cga_composite comp (
        .clk(clk), .dce(dce), .rgbi(out_blanked), .phase(out_ph),
        .bw(cg.mode_bw), .text80(cg.mode_hires_text && !cg.mode_graphics),
        .burst(hs_burst || cg.cc_alt_color != 4'd0),
        .k_wr(comp_k_wr), .k_a(comp_k_a), .k_wdata(comp_k_wdata), .rgb(comp_rgb)
    );

    always_ff @(posedge clk) begin
        ce_out <= dce;
        if (dce) begin
            hs_d <= {hs_d[CL-2:0], out_hs};
            vs_d <= {vs_d[CL-2:0], out_vs};
            if (composite) begin
                hs <= hs_d[CL-1];
                vs <= vs_d[CL-1];
                blank <= hs_d[CL-1] || vs_d[CL-1];
                rgb <= comp_rgb;
            end else begin
                hs <= out_hs;
                vs <= out_vs;
                blank <= out_hs || out_vs;
                rgb <= rgbi(out_blanked);
            end
        end
    end
endmodule

`default_nettype wire
