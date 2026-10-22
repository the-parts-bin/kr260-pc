// IBM CGA timing, cycle-exact: XTCE-Blue's 6845 and the CGA's clocking
// (cache/xtceblue/src/core/Cga.h, Cga.cpp, Crtc.h, Crtc.cpp, MIT; MartyPC's
// research), for the cycle-exact XT (docs/M2.md). This is what the CPU sees
// of the card: the 6845's registers and counters, the status register, the
// light pen latches, and the character clock that paces them. VRAM and the
// picture are still cga.sv's, which gets the same register writes; making
// the picture from this state is the next step.
//
// The card runs on the 14.31818 MHz master clock, three ticks per CPU clock;
// a character is 8 ticks (80-column text) or 16. Everything happens at CPU
// clock edges (ce), in the reference's order: the CPU's access in that clock,
// then tick3(). A character boundary within those three ticks ticks the 6845
// and applies a pending clock change (only at a 16-tick boundary).
`default_nettype none

module cgax (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,             // CPU clock edge

    // CPU access in the clock ending at ce
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [3:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata        // for io_a, now
);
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
        logic        lp_latch;
        logic  [7:0] mode_byte;
        logic        clock_pending;
        logic        mode_hires_text;
    } cga_t;

    function automatic cga_t update_clock(cga_t x_in);
        cga_t x = x_in;
        if (x.clock_pending && x.ticks == 0) begin
            x.lchar = !x.mode_hires_text;
            x.clock_pending = 0;
        end
        return x;
    endfunction

    // updateMode(): the clock part (the palette and colours are the
    // picture's)
    function automatic cga_t update_mode(cga_t x_in);
        cga_t x = x_in;
        if (x.mode_hires_text != x.mode_byte[0])
            x.clock_pending = 1;
        x.mode_hires_text = x.mode_byte[0];
        return update_clock(x);
    endfunction

    // ---------------------------------------------------------------------
    // One CPU clock

    crtc_t cr, cr_n;
    cga_t  cg, cg_n;

    always_comb begin
        logic [3:0] mask, distance;
        mask = 0;
        distance = 0;
        cr_n = cr;
        cg_n = cg;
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
            distance = mask + 1'b1 - (cg_n.ticks & mask);
            if (distance <= 3) begin
                cg_n.ticks = cg_n.ticks + distance;
                cr_n = crtc_tick(cr_n);
                cg_n = update_clock(cg_n);
                cg_n.ticks = cg_n.ticks + (4'd3 - distance);
            end else
                cg_n.ticks = cg_n.ticks + 4'd3;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cr <= '0;
            cr.has_blink_rate <= 1;
            cg <= '0;
        end else begin
            cr <= cr_n;
            cg <= cg_n;
        end
    end

    always_comb begin
        case (io_a)
        4'h0, 4'h2, 4'h4: io_rdata = crtc_read(cr, 0);
        4'h1, 4'h3, 4'h5: io_rdata = crtc_read(cr, 1);
        4'ha: io_rdata = 8'hf0 | (cr.in_vsync ? 8'h08 : 8'h00) | (!den(cr) ? 8'h01 : 8'h00) |
                         (cg.lp_latch ? 8'h02 : 8'h00);
        default: io_rdata = 8'hff;
        endcase
    end
endmodule

`default_nettype wire
