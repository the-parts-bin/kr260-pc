// CGA composite output, as a colour TV shows it: generates the card's
// composite signal from the RGBI dots and decodes it to RGB. The model is
// reenigne's (see scripts/cga_composite.py, the reference this follows
// sample for sample), for the old CGA with default picture settings.
//
// One sample per dot (14.31818 MHz, four per colour carrier cycle): the
// level depends on the dot's colour, the previous dot's and the carrier
// phase. The decoder separates chroma (I, Q, from short FIR filters around
// the sample) from luma and turns them into RGB. Without a colour burst on
// the line (`burst`, see cga.sv) or with it turned off (mode register bit
// 2), a TV shows black and white: luma only.
//
// The YIQ to RGB coefficients (two sets: other modes, 80-column text) set
// the TV's saturation and hue; they start as the defaults and can be
// rewritten any time (k_wr: byte k_a[0] of coefficient k_a[4:1], 0-5 for
// other modes, 6-11 for 80-column text, ri rq gi gq bi bq each).
//
// Latency: the colour of dot n comes out LATENCY dots after the dot's
// RGBI went in.
`default_nettype none

module cga_composite (
    input  wire         clk,
    input  wire         dce,            // dot clock enable
    input  wire   [3:0] rgbi,           // this dot's colour (sampled at dce)
    input  wire   [1:0] phase,          // carrier phase of the dot
    input  wire         bw,             // mode: colour burst off
    input  wire         text80,         // mode: 80-column text
    input  wire         burst,          // the line had a colour burst
    input  wire         k_wr,
    input  wire   [4:0] k_a,
    input  wire   [7:0] k_wdata,
    output logic [23:0] rgb
);
    localparam int LATENCY = 10;

`include "cga_composite_tables.svh"

    logic signed [15:0] k [12];
    initial
        for (int i = 0; i < 6; i++) begin
            k[i] = 16'(COMP_K0[i]);
            k[i + 6] = 16'(COMP_K1[i]);
        end
    always_ff @(posedge clk)
        if (k_wr && k_a[4:1] < 4'd12) begin
            if (k_a[0])
                k[k_a[4:1]][15:8] <= k_wdata;
            else
                k[k_a[4:1]][7:0] <= k_wdata;
        end

    // ---------------------------------------------------------------------
    // Composite samples: s(n) = T[prev, cur, phase of the previous dot]

    logic        [3:0] prev;
    logic signed [9:0] t0_q, t1_q;
    logic        [1:0] ph_q;
    always_ff @(posedge clk) begin
        if (dce) begin
            prev <= rgbi;
            t0_q <= COMP_T0[{prev, rgbi, phase - 2'd1}];
            t1_q <= COMP_T1[{prev, rgbi, phase - 2'd1}];
            ph_q <= phase - 2'd1;
        end
    end

    // Window: w[k] is sample n-k, wph[k] its phase
    logic signed [9:0] w [10];
    logic        [1:0] wph [10];
    logic              mono;
    always_ff @(posedge clk) begin
        if (dce) begin
            w[0] <= bw ? t1_q : t0_q;
            wph[0] <= ph_q;
            for (int k = 1; k < 10; k++) begin
                w[k] <= w[k - 1];
                wph[k] <= wph[k - 1];
            end
            mono <= bw || !burst;
        end
    end

    // ---------------------------------------------------------------------
    // Chroma and luma. A (I-like) and L (luma) of sample n-4 from the window,
    // B (Q-like) and the luma-only value of sample j = n-5.

    logic signed [15:0] a_new, l_new;
    always_comb begin
        a_new = 16'(w[8]) - 16'((16'(w[6]) - 16'(w[4]) + 16'(w[2])) <<< 1) + 16'(w[0]);
        l_new = (16'(w[4]) <<< 3) - a_new;
    end

    logic signed [15:0] ar [3], lr [3], br;
    logic signed [24:0] ym;
    logic        [1:0]  phj;
    always_ff @(posedge clk) begin
        if (dce) begin
            ar[0] <= a_new;
            ar[1] <= ar[0];
            ar[2] <= ar[1];
            lr[0] <= l_new;
            lr[1] <= lr[0];
            lr[2] <= lr[1];
            br <= (16'(w[8]) - 16'(w[6]) + 16'(w[4]) - 16'(w[2])) <<< 1;
            ym <= ((25'(w[5]) <<< 4) + ((25'(w[6]) + 25'(w[4])) <<< 3)) <<< 8;
            phj <= wph[5];
        end
    end

    // ---------------------------------------------------------------------
    // Decode sample j: Y from the luma filter, I and Q rotated by the phase,
    // then the YIQ to RGB matrix

    logic signed [24:0] y, ymono;
    logic signed [15:0] ci, cq;
    logic               mono_d;
    always_ff @(posedge clk) begin
        if (dce) begin
            y <= (25'(lr[1] <<< 1) + 25'(lr[2]) + 25'(lr[0])) <<< 8;
            ymono <= ym;
            mono_d <= mono;
            case (phj)
            2'd0: begin ci <= ar[1];  cq <= br;     end
            2'd1: begin ci <= -br;    cq <= ar[1];  end
            2'd2: begin ci <= -ar[1]; cq <= -br;    end
            default: begin ci <= br;  cq <= -ar[1]; end
            endcase
        end
    end

    wire [3:0] ks = text80 ? 4'd6 : 4'd0;
    logic signed [27:0] r_s, g_s, b_s;
    logic signed [24:0] ym_d;
    logic               mono_dd;
    always_ff @(posedge clk) begin
        if (dce) begin
            r_s <= 28'(y) + 28'(k[ks + 0] * ci) + 28'(k[ks + 1] * cq);
            g_s <= 28'(y) + 28'(k[ks + 2] * ci) + 28'(k[ks + 3] * cq);
            b_s <= 28'(y) + 28'(k[ks + 4] * ci) + 28'(k[ks + 5] * cq);
            ym_d <= ymono;
            mono_dd <= mono_d;
        end
    end

    function automatic logic [7:0] clamp(logic signed [27:0] v);
        logic signed [27:0] s;
        s = v >>> 13;
        return s < 0 ? 8'd0 : s > 255 ? 8'd255 : s[7:0];
    endfunction

    always_ff @(posedge clk)
        if (dce)
            rgb <= mono_dd ? {3{clamp(28'(ym_d))}} : {clamp(r_s), clamp(g_s), clamp(b_s)};
endmodule

`default_nettype wire
