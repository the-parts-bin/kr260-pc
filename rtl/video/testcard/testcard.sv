// Programmable test raster, standing in for a video card while there is no
// machine: CRTC-style timing with border (overscan), blanking and syncs at
// an arbitrary dot clock, generated as a clock enable from clk by a phase
// accumulator (dot clock = clk * dot_inc / 2^32).
//
// Horizontal (and likewise vertical) layout, counted from the first active
// pixel:
//   0 .. h_active-1          active picture
//   h_active .. blank_start  right border
//   blank_start .. blank_end blanking (contains the sync, sync_start ..
//                            sync_end)
//   blank_end .. h_total-1   left border
//
// The picture: a white frame around the active area, colour bars in the top
// half, a checkerboard and a diagonal below, and a small square moving one
// pixel per frame (left to right, then down a row).
`default_nettype none

module testcard (
    input  wire         clk,
    input  wire         rst,
    input  wire         enable,

    input  wire  [31:0] dot_inc,
    input  wire  [11:0] h_total, h_active, h_blank_start, h_blank_end,
    input  wire  [11:0] h_sync_start, h_sync_end,
    input  wire  [10:0] v_total, v_active, v_blank_start, v_blank_end,
    input  wire  [10:0] v_sync_start, v_sync_end,
    input  wire         hs_neg,             // syncs active low
    input  wire         vs_neg,
    input  wire  [23:0] border,
    input  wire         interlace,          // fields of v_total lines, woven (a test of the capture's)

    output logic        ce,
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb
);
    logic [31:0] phase;
    logic        tick;
    always_ff @(posedge clk) begin
        {tick, phase} <= {1'b0, phase} + {1'b0, dot_inc};
        if (rst || !enable) begin
            phase <= 0;
            tick <= 0;
        end
    end

    logic [11:0] h;
    logic [10:0] v;
    logic  [3:0] bar;               // colour bar of h (16 across the line)
    logic  [7:0] bar_cnt;
    logic [11:0] sq_x;              // moving square
    logic [10:0] sq_y;
    logic        field;             // interlaced: field 1 draws the odd rows
    wire  [11:0] r = interlace ? {v, field} : {1'b0, v};       // the row drawn
    wire  [11:0] r_active = interlace ? {v_active, 1'b0} : {1'b0, v_active};

    wire h_end = h == h_total - 1'b1;
    always_ff @(posedge clk) begin
        if (tick) begin
            h <= h_end ? 0 : h + 1'b1;
            if (h_end || bar_cnt == 8'(h_active >> 4) - 1'b1) begin
                bar_cnt <= 0;
                bar <= h_end ? 0 : bar + 1'b1;
            end else begin
                bar_cnt <= bar_cnt + 1'b1;
            end
            if (h_end) begin
                if (v == v_total - 1'b1) begin
                    v <= 0;
                    field <= interlace && !field;
                    if (!interlace || field) begin
                        sq_x <= sq_x + 17 >= h_active ? 0 : sq_x + 1'b1;
                        if (sq_x + 17 >= h_active)
                            sq_y <= sq_y + 33 >= v_active ? 0 : sq_y + 16;
                    end
                end else begin
                    v <= v + 1'b1;
                end
            end
        end
        if (rst || !enable) begin
            h <= 0;
            v <= 0;
            bar <= 0;
            bar_cnt <= 0;
            sq_x <= 1;
            sq_y <= 1;
            field <= 0;
        end
    end

    // Colour of the current position
    wire h_act = h < h_active;
    wire v_act = v < v_active;
    wire h_blk = h >= h_blank_start && h < h_blank_end;
    wire v_blk = v >= v_blank_start && v < v_blank_end;

    logic [23:0] c;
    always_comb begin
        if (h == 0 || r == 0 || h == h_active - 1'b1 || r == r_active - 1'b1)
            c = 24'hffffff;
        else if (h >= sq_x && h < sq_x + 16 && r >= 12'(sq_y) && r < 12'(sq_y) + 16)
            c = 24'hff4000;
        else if (r < r_active / 2)
            // The 16 CGA colours: RGBI, brown instead of dark yellow
            c = bar == 6 ? 24'haa5500 :
                {bar[2] ? (bar[3] ? 8'hff : 8'haa) : (bar[3] ? 8'h55 : 8'h00),
                 bar[1] ? (bar[3] ? 8'hff : 8'haa) : (bar[3] ? 8'h55 : 8'h00),
                 bar[0] ? (bar[3] ? 8'hff : 8'haa) : (bar[3] ? 8'h55 : 8'h00)};
        else if (h == r - r_active / 2)
            c = 24'h00ff00;
        else
            c = (h[3] ^ r[3]) ? 24'h808080 : 24'h202020;
    end

    always_ff @(posedge clk) begin
        ce <= tick;
        if (tick) begin
            hs <= (h >= h_sync_start && h < h_sync_end) ^ hs_neg;
            // Interlaced: the vsync ending field 0 half a line late
            if (interlace && !field && h < h_total >> 1)
                vs <= (v > v_sync_start && v <= v_sync_end) ^ vs_neg;
            else
                vs <= (v >= v_sync_start && v < v_sync_end) ^ vs_neg;
            blank <= h_blk || v_blk;
            rgb <= (h_blk || v_blk) ? 24'd0 : (h_act && v_act) ? c : border;
        end
        if (rst)
            ce <= 0;
    end
endmodule

`default_nettype wire
