// IBM EGA (docs/M3.md), structured after its chips: sequencer, CRTC,
// graphics controller (two chips on the card, one unit here), attribute
// controller, with 256K of video RAM (four 64K planes).
//
// The CPU side: the I/O registers, and the CPU's reads and writes of video
// memory through the graphics controller (rotate, set/reset, logic
// function, bit mask, the latches, colour compare) and the sequencer (map
// mask, odd/even). The CPU address mapping is the hardware's as 86Box has
// it from the card's schematics: in chain odd/even mode CPU A0 picks the
// even or odd plane and is itself replaced by the inverted page bit
// (miscellaneous output bit 5), or by A16 with the 128K map. MartyPC (the
// golden model of the rest) keeps A0 there.
//
// The display: the dot clock (14.318 or 16.257 MHz) divided into
// characters of 8 or 9 dots (twice as long with the half dot clock) by the
// sequencer; the CRTC counts characters, scan lines and character rows and
// gives the memory address of each character; the fetch reads the four
// planes there (and in text modes the glyph row from plane 2); the
// serialiser and the attribute controller turn them into 6-bit colours. A
// character comes out two character clocks after its fetch, the display
// enable delayed by one plus the display enable skew (CRTC 3 bits 5-6, 1 in
// the standard modes) to match.
//
// Video RAM is one 64K x 32 RAM, a byte per plane: the CPU path on one port,
// the display fetch (all four planes at once) on the other.

module ega #(
    parameter logic [3:0] SWITCHES = 4'b1001    // EGA, enhanced colour monitor
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         dce14,          // 14.31818 MHz dot clock enable
    input  wire         dce16,          // 16.257 MHz dot clock enable

    // CPU I/O: ports 3B0-3DF. io_sel: the card answers a read of io_a.
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [9:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata,
    output logic        io_sel,

    // CPU memory, A0000-BFFFF. mem_sel: the card decodes mem_a (with the
    // RAM enabled); mem_rdata is valid two cycles after mem_rd.
    input  wire         mem_wr,
    input  wire         mem_rd,
    input  wire  [19:0] mem_a,
    input  wire   [7:0] mem_wdata,
    output logic  [7:0] mem_rdata,
    output logic        mem_sel,

    output logic        irq,            // vertical retrace interrupt (IRQ2)

    // The raster
    output logic        ce,             // dot clock enable
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb,

    // Test access to video RAM through the CPU port (the CPU idle):
    // test_q is the four planes at test_a one cycle later
    input  wire         test_en,
    input  wire  [15:0] test_a,
    output logic [31:0] test_q
);

    // ---------------------------------------------------------------------
    // Registers

    logic [7:0] misc;                   // miscellaneous output (3C2)
    logic [1:0] feature;                // feature control (3xA)
    logic [4:0] seq_a;                  // sequencer (3C4/3C5)
    logic [7:0] seq [0:4];
    logic [3:0] gc_a;                   // graphics controller (3CE/3CF)
    logic [7:0] gc [0:8];
    logic       ac_ff;                  // attribute controller: 0 address, 1 data
    logic [5:0] ac_a;                   // bit 5: palette address source
    logic [5:0] ac_pal [0:15];
    logic [7:0] ac_mode, ac_overscan, ac_plane_en, ac_pan;
    logic [4:0] crtc_a;                 // CRTC (3x4/3x5)
    logic [7:0] crtc [0:24];

    wire colour = misc[0];              // CRTC and status at 3Dx, else 3Bx
    wire [9:0] crtc_base = colour ? 10'h3d0 : 10'h3b0;

    wire [3:0] map_mask    = seq[2][3:0];
    wire       ext_mem     = seq[4][1]; // more than 64K installed
    wire       seq_oe      = !seq[4][2];// odd/even writes
    wire [3:0] set_reset   = gc[0][3:0];
    wire [3:0] en_set_reset= gc[1][3:0];
    wire [3:0] col_cmp     = gc[2][3:0];
    wire [2:0] rot_count   = gc[3][2:0];
    wire [1:0] rot_fn      = gc[3][4:3];
    wire [1:0] read_map    = gc[4][1:0];
    wire [1:0] write_mode  = gc[5][1:0];
    wire       read_mode   = gc[5][3];
    wire       gc_oe       = gc[5][4];  // odd/even reads
    wire       cga_shift   = gc[5][5];  // serialiser: CGA 2-bit pixels
    wire       chain_oe    = gc[6][1];
    wire [1:0] mem_map     = gc[6][3:2];
    wire [3:0] col_dc      = gc[7][3:0];
    wire [7:0] bit_mask    = gc[8];

    always_ff @(posedge clk) begin
        if (rst) begin
            misc <= 0;
            feature <= 0;
            seq_a <= 0;
            gc_a <= 0;
            ac_ff <= 0;
            ac_a <= 0;
            crtc_a <= 0;
            for (int i = 0; i < 5; i++)
                seq[i] <= 0;
            for (int i = 0; i < 9; i++)
                gc[i] <= 0;
            for (int i = 0; i < 25; i++)
                crtc[i] <= 0;
            ac_mode <= 0;
            ac_overscan <= 0;
            ac_plane_en <= 0;
            ac_pan <= 0;
        end else begin
            if (io_wr)
                casez (io_a)
                10'h3c0, 10'h3c1:
                    if (!ac_ff) begin
                        ac_a <= io_wdata[5:0];
                        ac_ff <= 1;
                    end else begin
                        if (ac_a[4:0] < 16) begin
                            if (!ac_a[5])
                                ac_pal[ac_a[3:0]] <= io_wdata[5:0];
                        end else
                            case (ac_a[4:0])
                            5'h10: ac_mode <= io_wdata;
                            5'h11: ac_overscan <= io_wdata;
                            5'h12: ac_plane_en <= io_wdata;
                            5'h13: ac_pan <= io_wdata;
                            default: ;
                            endcase
                        ac_ff <= 0;
                    end
                10'h3c2: misc <= io_wdata;
                10'h3c4: seq_a <= io_wdata[4:0];
                10'h3c5: if (seq_a < 5) seq[seq_a[2:0]] <= io_wdata;
                10'h3ce: gc_a <= io_wdata[3:0];
                10'h3cf: if (gc_a < 9) gc[gc_a] <= io_wdata;
                default:
                    if (io_a == crtc_base + 4)
                        crtc_a <= io_wdata[4:0];
                    else if (io_a == crtc_base + 5) begin
                        if (crtc_a < 25)
                            crtc[crtc_a] <= io_wdata;
                    end else if (io_a == crtc_base + 10)
                        feature <= io_wdata[1:0];
                endcase
            // Input status 1 resets the attribute controller's flip-flop
            if (io_rd && io_a == crtc_base + 10)
                ac_ff <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // CPU memory: the mapping

    logic [15:0] cpu_off;
    always_comb begin
        mem_sel = 0;
        case (mem_map)
        2'd0: mem_sel = mem_a[19:17] == 3'b101;         // A0000, 128K
        2'd1: mem_sel = mem_a[19:16] == 4'ha;           // A0000, 64K
        2'd2: mem_sel = mem_a[19:15] == 5'b10110;       // B0000, 32K
        2'd3: mem_sel = mem_a[19:15] == 5'b10111;       // B8000, 32K
        endcase
        mem_sel = mem_sel && misc[1];
        cpu_off = mem_map[1] ? {1'b0, mem_a[14:0]} : mem_a[15:0];
        if (chain_oe)
            cpu_off[0] = mem_map == 0 ? mem_a[16] : !misc[5];
        if (!ext_mem)
            cpu_off[15:14] = 0;
    end

    // Write data per plane (the graphics controller)
    function automatic logic [7:0] logic_fn(logic [7:0] d, logic [7:0] latch);
        case (rot_fn)
        2'd0: return (d & bit_mask) | (latch & ~bit_mask);
        2'd1: return (d | ~bit_mask) & latch;
        2'd2: return (d & bit_mask) | latch;
        default: return (d & bit_mask) ^ latch;
        endcase
    endfunction

    logic [7:0]  latch [0:3];
    logic [31:0] wr_q;
    logic [3:0]  wr_en;
    always_comb begin
        logic [7:0] rot;
        rot = 8'((({mem_wdata, mem_wdata}) >> rot_count));
        wr_en = map_mask & (seq_oe ? (4'b0101 << mem_a[0]) : 4'hf);
        for (int p = 0; p < 4; p++)
            case (write_mode)
            2'd0: wr_q[p*8 +: 8] = logic_fn(en_set_reset[p] ? {8{set_reset[p]}} : rot, latch[p]);
            2'd1: wr_q[p*8 +: 8] = latch[p];
            default: wr_q[p*8 +: 8] = logic_fn({8{mem_wdata[p]}}, latch[p]);
            endcase
        if (write_mode == 2'd3)
            wr_en = 0;
    end

    // ---------------------------------------------------------------------
    // Video RAM

    (* ram_style = "block" *) logic [31:0] vram [0:65535];
    logic [31:0] cpu_q, disp_q;
    logic [15:0] disp_a;
    wire  [15:0] cpu_ram_a = test_en ? test_a : cpu_off;
    always_ff @(posedge clk) begin
        if (mem_wr && mem_sel)
            for (int p = 0; p < 4; p++)
                if (wr_en[p])
                    vram[cpu_ram_a][p*8 +: 8] <= wr_q[p*8 +: 8];
        cpu_q <= vram[cpu_ram_a];
    end
    always_ff @(posedge clk)
        disp_q <= vram[disp_a];
    assign test_q = cpu_q;

    // Reads: the latches load from all planes, then read mode 0 returns one
    // plane (odd/even: the pair's plane by A0), read mode 1 the colour
    // compare
    logic       rd_d;
    logic       rd_a0;
    always_ff @(posedge clk) begin
        rd_d <= mem_rd && mem_sel;
        rd_a0 <= mem_a[0];
        if (rd_d) begin
            logic [7:0] diff;
            for (int p = 0; p < 4; p++)
                latch[p] <= cpu_q[p*8 +: 8];
            diff = 0;
            for (int p = 0; p < 4; p++)
                diff |= (cpu_q[p*8 +: 8] ^ {8{col_cmp[p]}}) & {8{col_dc[p]}};
            if (read_mode)
                mem_rdata <= ~diff;
            else
                mem_rdata <= cpu_q[{gc_oe ? {read_map[1], rd_a0} : read_map, 3'b000} +: 8];
        end
    end

    // ---------------------------------------------------------------------
    // Sequencer: dots and characters

    wire       dce     = misc[3:2] == 2'b01 ? dce16 : dce14;
    wire       dots8   = seq[1][0];     // else 9-dot characters
    wire       half    = seq[1][3];     // dot clock / 2
    logic      hph;                     // half clock phase
    logic [3:0] dot;                    // dot within the character
    wire       pce     = dce && (!half || hph);   // a pixel
    wire       cclk    = pce && dot == (dots8 ? 4'd7 : 4'd8);

    always_ff @(posedge clk)
        if (rst) begin
            hph <= 0;
            dot <= 0;
        end else if (dce) begin
            hph <= !hph;
            if (pce)
                dot <= cclk ? 4'd0 : dot + 1'b1;
        end

    // ---------------------------------------------------------------------
    // CRTC

    wire [8:0] vt  = {crtc[7][0], crtc[6]};
    wire [8:0] vde = {crtc[7][1], crtc[18]};
    wire [8:0] vrs = {crtc[7][2], crtc[16]};
    wire [8:0] svb = {crtc[7][3], crtc[21]};
    wire [8:0] lcmp = {crtc[7][4], crtc[24]};
    wire [1:0] hskew = crtc[5][6:5];    // horizontal retrace delay
    wire [1:0] deskew = crtc[3][6:5];   // display enable skew
    wire [15:0] start_a = {crtc[12], crtc[13]};
    wire [15:0] cursor_a = {crtc[14], crtc[15]};
    wire [7:0] mode_ctl = crtc[23];

    logic [7:0]  hc;                    // character in the line
    logic [8:0]  vc;                    // scan line
    logic [4:0]  rs;                    // row scan (line in the character row)
    logic [15:0] ma_row;                // memory address of the row
    logic [15:0] sa_latch;              // start address, latched at vertical retrace
    logic        hblank, hsync, vblank, vsync, vint;
    logic [4:0]  frame;                 // blink counter

    // EGA cursor rows (MartyPC's update_cursor_data): end is one past the
    // last row; start > end gives a split cursor
    function automatic logic cursor_row(logic [4:0] r);
        logic [4:0] cs, ce_;
        cs = crtc[10][4:0];
        ce_ = crtc[11][4:0];
        if (cs > crtc[9][4:0])
            return 0;
        if (cs == ce_)
            return r == cs;
        if (cs < ce_)
            return r >= cs && r < ce_;
        if (ce_[3:0] == cs[3:0])
            return r == cs;
        return 6'(r) + 6'd1 < 6'(ce_) || r >= cs;
    endfunction

    // The address of character n of the row
    function automatic logic [15:0] crtc_addr(logic [15:0] ma, logic [4:0] row);
        logic [15:0] a;
        a = ma;
        if (!mode_ctl[6])               // word mode
            a = {ma[14:0], mode_ctl[5] ? ma[15] : ma[13]};
        if (!mode_ctl[0])               // CGA: A13 from row scan bit 0
            a[13] = row[0];
        if (!mode_ctl[1])               // Hercules: A14 from row scan bit 1
            a[14] = row[1];
        return a;
    endfunction

    // Per character: the CRTC's outputs at its fetch
    typedef struct packed {
        logic de;                       // display enable (before the skew)
        logic blank;
        logic cursor;
    } cflags_t;

    cflags_t cf [0:4];                  // cf[0] the newest character
    logic [15:0] fetch_a;
    logic [4:0]  fetch_rs;

    always_ff @(posedge clk) begin
        if (rst) begin
            hc <= 0;
            vc <= 0;
            rs <= 0;
            ma_row <= 0;
            sa_latch <= 0;
            hblank <= 0;
            hsync <= 0;
            vblank <= 0;
            vsync <= 0;
            vint <= 0;
            frame <= 0;
        end else begin
            if (!crtc[17][4])            // 11h bit 4 clear: cleared
                vint <= 0;
            if (cclk) begin
                logic [7:0]  nhc;
                logic [8:0]  nvc;
                logic [4:0]  nrs;
                logic [15:0] nrow, ma;
                logic        nhb, nhs, nvb, nvs, line;
                nhc = hc;
                nvc = vc;
                nrs = rs;
                nrow = ma_row;
                nvb = vblank;
                nvs = vsync;
                line = hc == crtc[0] + 8'd1;
                nhc = line ? 8'd0 : hc + 1'b1;
                if (line) begin
                    if (vc == vt) begin
                        // A new frame
                        nvc = 0;
                        nrs = crtc[8][4:0];
                        nrow = sa_latch;
                        frame <= frame + 1'b1;
                    end else begin
                        nvc = vc + 1'b1;
                        if (rs == crtc[9][4:0]) begin
                            nrs = 0;
                            nrow = ma_row + {7'd0, crtc[19], 1'b0};
                        end else
                            nrs = rs + 1'b1;
                    end
                    if (nvc == lcmp) begin
                        nrow = 0;
                        nrs = 0;
                    end
                    if (nvc == svb)
                        nvb = 1;
                    else if (vblank && nvc[4:0] == crtc[22][4:0])
                        nvb = 0;
                    if (nvc == vrs) begin
                        nvs = 1;
                        sa_latch <= start_a;
                        if (!crtc[17][5] && crtc[17][4])
                            vint <= 1;
                    end else if (vsync && nvc[3:0] == crtc[17][3:0])
                        nvs = 0;
                end
                nhb = hblank;
                if (nhc == crtc[2])
                    nhb = 1;
                else if (hblank && nhc[4:0] == crtc[3][4:0])
                    nhb = 0;
                nhs = hsync;
                if (nhc == crtc[4] + 8'(hskew))
                    nhs = 1;
                else if (hsync && 5'(nhc - 8'(hskew)) == crtc[5][4:0])
                    nhs = 0;
                hc <= nhc;
                vc <= nvc;
                rs <= nrs;
                ma_row <= nrow;
                hblank <= nhb;
                hsync <= nhs;
                vblank <= nvb;
                vsync <= nvs;

                // This character's fetch
                ma = nrow + (mode_ctl[3] ? {9'd0, nhc[7:1]} : {8'd0, nhc});
                fetch_a <= crtc_addr(ma, nrs);
                fetch_rs <= nrs;
                for (int i = 4; i > 0; i--)
                    cf[i] <= cf[i-1];
                cf[0].de <= nhc <= crtc[1] && nvc <= vde;
                cf[0].blank <= nhb || nvb;
                cf[0].cursor <= !ac_mode[0] && ma == cursor_a + 16'(crtc[11][6:5]) &&
                                cursor_row(nrs) && frame[3];
            end
        end
    end

    // ---------------------------------------------------------------------
    // Fetch: the four planes at the character's address, then in text modes
    // the glyph row from plane 2

    logic [2:0]  fst;
    logic [31:0] f_planes;
    logic [7:0]  f_glyph;
    logic [4:0]  f_rs;
    wire  [1:0]  font_a = {seq[3][3:2]};
    wire  [1:0]  font_b = {seq[3][1:0]};

    always_ff @(posedge clk) begin
        if (rst)
            fst <= 0;
        else if (cclk)
            fst <= 1;                           // fetch_a is set now
        else
            case (fst)
            3'd1: begin
                disp_a <= fetch_a;
                fst <= 2;
            end
            3'd2: fst <= 3;                     // the RAM reads
            3'd3: begin
                logic [1:0] font;
                f_planes <= disp_q;
                f_rs <= fetch_rs;
                font = disp_q[11] && font_a != font_b ? font_a : font_b;
                disp_a <= {font, 1'b0, disp_q[7:0], fetch_rs};
                fst <= 4;
            end
            3'd4: fst <= 5;
            3'd5: begin
                f_glyph <= disp_q[23:16];
                fst <= 0;
            end
            default: fst <= 0;
            endcase
    end

    // ---------------------------------------------------------------------
    // Serialiser and attribute controller: per character, nine 6-bit dots

    logic [5:0] s_dots [0:8];           // the character being shifted out
    logic [5:0] n_dots [0:8];           // the next one (for pel panning)
    logic       text_blink;             // the blink phase for attribute bit 7

    always_comb text_blink = frame[4];

    function automatic logic [5:0] palette(logic [3:0] idx);
        return ac_a[5] ? ac_pal[idx] : 6'd0;
    endfunction

    always_ff @(posedge clk)
        if (cclk) begin
            logic [7:0] g, attr;
            logic [3:0] fg, bg, idx;
            logic       blink_mode, d8;
            for (int i = 0; i < 9; i++)
                s_dots[i] <= n_dots[i];
            if (!ac_mode[0]) begin
                // Text: glyph row, attribute, cursor, underline, blink
                attr = f_planes[15:8];
                g = f_glyph;
                blink_mode = ac_mode[3];
                fg = attr[3:0];
                bg = blink_mode ? {1'b0, attr[6:4]} : attr[7:4];
                if (ac_mode[1] && f_rs == crtc[20][4:0] && attr[2:0] == 3'b001)
                    g = 8'hff;
                if (blink_mode && attr[7] && !text_blink)
                    g = 0;
                if (cf[0].cursor)
                    g = 8'hff;
                d8 = ac_mode[2] && f_planes[7:5] == 3'b110 ? g[0] : 1'b0;
                for (int i = 0; i < 8; i++)
                    n_dots[i] <= palette(g[7-i] ? fg : bg);
                n_dots[8] <= palette(d8 ? fg : bg);
            end else begin
                // Graphics: 4-bit pixels from the planes, or 2-bit
                // CGA pixels (two bits from each of planes 0/1 and 2/3)
                for (int i = 0; i < 8; i++) begin
                    if (cga_shift) begin
                        logic [7:0] lo, hi;
                        lo = i < 4 ? f_planes[7:0] : f_planes[15:8];
                        hi = i < 4 ? f_planes[23:16] : f_planes[31:24];
                        idx = {hi[7 - (i % 4) * 2 -: 2], lo[7 - (i % 4) * 2 -: 2]};
                    end else
                        idx = {f_planes[24 + 7 - i], f_planes[16 + 7 - i],
                               f_planes[8 + 7 - i], f_planes[7 - i]};
                    n_dots[i] <= palette(idx & ac_plane_en[3:0]);
                    if (i == 7)
                        n_dots[8] <= palette(idx & ac_plane_en[3:0]);
                end
            end
        end

    // ---------------------------------------------------------------------
    // Output: the dot (pel panning across into the next character), the
    // border, blanking, the monitor's colours

    logic [3:0] pan;
    always_comb
        if (dots8)
            pan = {1'b0, ac_pan[2:0]};
        else
            pan = ac_pan[3:0] >= 8 ? 4'd0 : ac_pan[3:0] + 1'b1;

    logic [5:0] c6;
    cflags_t    of;                     // the output character's flags
    always_comb begin
        logic [4:0] k;
        logic [3:0] w;
        w = dots8 ? 4'd8 : 4'd9;
        k = 5'(dot) + 5'(pan);
        of = cf[1 + deskew];
        if (k < 5'(w))
            c6 = s_dots[k[3:0]];
        else
            c6 = n_dots[4'(k - 5'(w))];
        if (!of.de)
            c6 = ac_overscan[5:0];
    end

    // 350-line monitors take six colour bits; at 200 lines the monitor is
    // RGBI with intensity on bit 4 (and makes brown from dark yellow)
    function automatic logic [23:0] to_rgb(logic [5:0] c, logic six);
        logic [7:0] r, g, b;
        if (six) begin
            r = (c[2] ? 8'haa : 8'h00) + (c[5] ? 8'h55 : 8'h00);
            g = (c[1] ? 8'haa : 8'h00) + (c[4] ? 8'h55 : 8'h00);
            b = (c[0] ? 8'haa : 8'h00) + (c[3] ? 8'h55 : 8'h00);
        end else begin
            r = (c[2] ? 8'haa : 8'h00) + (c[4] ? 8'h55 : 8'h00);
            g = (c[1] ? 8'haa : 8'h00) + (c[4] ? 8'h55 : 8'h00);
            b = (c[0] ? 8'haa : 8'h00) + (c[4] ? 8'h55 : 8'h00);
            if (c[2:0] == 3'b110 && !c[4])
                g = 8'h55;
        end
        return {r, g, b};
    endfunction

    always_ff @(posedge clk) begin
        ce <= dce;
        if (dce) begin
            hs <= hsync;
            vs <= vsync;
            blank <= of.blank;
            rgb <= of.blank ? 24'd0 : to_rgb(c6, misc[7]);
        end
    end

    assign irq = vint;

    // ---------------------------------------------------------------------
    // Readable registers: input status 0 (switch sense, retrace), input
    // status 1 (display disabled, vertical retrace, the diagnostic colour
    // bits), CRTC start address, cursor location and light pen

    always_comb begin
        logic [1:0] diag;
        case (ac_plane_en[5:4])
        2'd0: diag = {c6[0], c6[2]};
        2'd1: diag = {c6[3], c6[5]};
        2'd2: diag = {c6[1], c6[4]};
        default: diag = 0;
        endcase
        io_sel = 0;
        io_rdata = 8'hff;
        if (io_a == 10'h3c2) begin
            io_sel = 1;
            io_rdata = {!vblank, feature, SWITCHES[3 - misc[3:2]], 4'hf};
        end else if (io_a == crtc_base + 10) begin
            io_sel = 1;
            io_rdata = {2'b00, diag, vsync, 2'b00, !of.de};
        end else if (io_a == crtc_base + 5 && crtc_a >= 5'h0c && crtc_a <= 5'h11) begin
            io_sel = 1;
            io_rdata = crtc[crtc_a];
        end
    end

endmodule
