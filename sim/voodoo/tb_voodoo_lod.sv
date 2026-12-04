// The TMU's level of detail (zSST's sst1_tmu_front_staged), against the
// Voodoo's definition (MAME's voodoo_render.cpp): LOD = log2 of the larger
// texel gradient, |(dS/dx, dT/dx)| or |(dS/dy, dT/dy)|, in texels of the
// 256-wide level 0, plus -log2(1/W) with perspective. S and its gradients
// are 14.18, 1/W is 2.30; the LOD comes out as 8.8 (clamped to lodmin and
// lodmax). Unreal's textures were mipmapped levels too coarse at a distance.
// With exact_lod, the texel gradient itself: (d(S/W) - S d(1/W)) / (1/W),
// checked on a ground triangle of Unreal's (S near 2000 texels), where
// MAME's LOD is about five levels coarser (within 0.1 of a level: the
// exact LOD approximates a length as max + 3/8 min).
`timescale 1ns/1ps

module tb_voodoo_lod;
    logic clk = 0, reset_n = 0, start = 0;
    always #5 clk = ~clk;

    logic signed [63:0] s_over_w, t_over_w, one_over_w;
    logic signed [31:0] dsdx, dtdx, dsdy, dtdy;
    logic signed [63:0] dwdx = 0, dwdy = 0;
    logic exact_lod = 0;
    logic [31:0] texture_mode, tlod;
    logic busy, done, magnification, clamp_to_zero;
    logic signed [17:0] tex_s, tex_t;
    logic [11:0] lod;
    logic [3:0] lod_level;

    sst1_tmu_front_staged dut (
        .clk, .reset_n, .exact_lod, .start, .pixel_x(10'd0), .pixel_y(10'd0),
        .s_over_w, .t_over_w, .one_over_w, .dsdx, .dtdx, .dsdy, .dtdy, .dwdx, .dwdy,
        .texture_mode, .tlod, .busy, .done, .tex_s, .tex_t, .lod, .lod_level,
        .magnification, .clamp_to_zero);

    integer errors = 0;

    // One pixel: gradient g (14.18) in S along X, 1/W q (2.30), perspective
    // or not; the expected LOD in 8.8 within a table step.
    task automatic check(input string name, input logic persp,
                         input logic signed [31:0] g, input logic signed [63:0] q,
                         input integer expect_lod);
        integer got;
        @(negedge clk);
        texture_mode = persp ? 32'h1 : 32'h0;
        tlod = 32'(32) << 6;                // lodmin 0, lodmax 8.0, no bias
        dsdx = g; dtdx = 0; dsdy = 0; dtdy = 0;
        one_over_w = q;
        s_over_w = 64'sd0; t_over_w = 64'sd0;
        start = 1;
        @(negedge clk);
        start = 0;
        while (!done) @(negedge clk);
        got = lod;
        if (got < expect_lod - 8 || got > expect_lod + 8) begin
            $display("FAIL %s: LOD %0d.%02x, expected %0d.%02x", name,
                     got >> 8, got & 255, expect_lod >> 8, expect_lod & 255);
            errors++;
        end else
            $display("ok   %s: LOD %0d.%02x", name, got >> 8, got & 255);
    endtask

    // One pixel of a triangle: S/W, T/W (14.18), 1/W (2.30), the S/W and
    // T/W gradients, the 1/W gradients; perspective, no bias, lodmin
    // 0, lodmax 8
    task automatic check_tri(input string name, input logic exact,
                             input logic signed [63:0] sow, tow, q,
                             input logic signed [31:0] gsx, gtx, gsy, gty,
                             input logic signed [63:0] wx, wy,
                             input integer expect_lod, input integer tol);
        integer got;
        @(negedge clk);
        exact_lod = exact;
        texture_mode = 32'h1;
        tlod = 32'(32) << 6;
        s_over_w = sow; t_over_w = tow; one_over_w = q;
        dsdx = gsx; dtdx = gtx; dsdy = gsy; dtdy = gty;
        dwdx = wx; dwdy = wy;
        start = 1;
        @(negedge clk);
        start = 0;
        while (!done) @(negedge clk);
        got = lod;
        if (got < expect_lod - tol || got > expect_lod + tol) begin
            $display("FAIL %s: LOD %0d.%02x, expected %0d.%02x", name,
                     got >> 8, got & 255, expect_lod >> 8, expect_lod & 255);
            errors++;
        end else
            $display("ok   %s: LOD %0d.%02x", name, got >> 8, got & 255);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset_n = 1;
        // Without perspective: the gradient alone
        check("flat, 1 texel/pixel", 0, 32'sd1 <<< 18, 64'sd1 <<< 30, 0);
        check("flat, 2 texels/pixel", 0, 32'sd1 <<< 19, 64'sd1 <<< 30, 256);
        check("flat, 4 texels/pixel", 0, 32'sd1 <<< 20, 64'sd1 <<< 30, 512);
        check("flat, 16 texels/pixel", 0, 32'sd1 <<< 22, 64'sd1 <<< 30, 1024);
        // With perspective: the S/W gradient times W
        check("W=1, 4 texels/pixel", 1, 32'sd1 <<< 20, 64'sd1 <<< 30, 512);
        check("W=64, 1 texel/pixel", 1, 32'sd1 <<< 12, 64'sd1 <<< 24, 0);
        check("W=64, 4 texels/pixel", 1, 32'sd1 <<< 14, 64'sd1 <<< 24, 512);
        check("W=1024, 8 texels/pixel", 1, 32'sd1 <<< 11, 64'sd1 <<< 20, 768);
        check("W=1024, 1 texel/pixel", 1, 32'sd1 <<< 8, 64'sd1 <<< 20, 0);
        // The same with the exact LOD: no S, no W gradient, the same LOD
        exact_lod = 1;
        check("exact: W=64, 4 texels/pixel", 1, 32'sd1 <<< 14, 64'sd1 <<< 24, 512);
        check("exact: W=1024, 8 texels/pixel", 1, 32'sd1 <<< 11, 64'sd1 <<< 20, 768);
        exact_lod = 0;
        // Unreal's ground (NyLeve's plains, triangle 184 of a capture): its
        // far vertex and one 70 lines lower
        check_tri("Unreal far, MAME", 0, 496506, -747536, 767583,
                  152, 491, 31374, -54645, -3, 62729, 2048, 8);
        check_tri("Unreal far, exact", 1, 496506, -747536, 767583,
                  152, 491, 31374, -54645, -3, 62729, 1512, 26);
        check_tri("Unreal near, MAME", 0, 2745869, -4410624, 5161429,
                  152, 491, 31374, -54645, -3, 62729, 1445, 8);
        check_tri("Unreal near, exact", 1, 2745869, -4410624, 5161429,
                  152, 491, 31374, -54645, -3, 62729, 215, 26);
        if (errors == 0) $display("PASS");
        else $display("FAILED: %0d", errors);
        $finish;
    end
endmodule
