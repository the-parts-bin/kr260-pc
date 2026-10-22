// Unit test of rtl/video/cga/cga_composite.sv against the reference model
// (scripts/cga_composite.py, see sim/cga/check_composite.py): reads dots
// from in.hex ({bw, text80, 3'b0, burst, rgbi[3:0]} per dot, the carrier
// phase counting from 0 at the first dot), writes one RGB per dot to
// out.hex.
`timescale 1ns/1ps
`default_nettype none

module tb_composite;
    logic        clk = 0;
    logic        dce = 0;
    logic  [3:0] rgbi = 0;
    logic  [2:0] pad;
    logic        burst = 1;
    logic  [1:0] phase = 0;
    logic        bw = 0, text80 = 0;
    logic [23:0] rgb;

    wire         k_wr = 0;
    wire   [4:0] k_a = 0;
    wire   [7:0] k_wdata = 0;
    cga_composite dut (.*);

    always #8.73 clk = !clk;

    logic [9:0] dots [65536];
    int n, fo;
    initial begin
        for (int k = 0; k < 65536; k++) dots[k] = 'x;
        $readmemh("in.hex", dots);
        n = 0;
        while (n < 65536 && !$isunknown(dots[n])) n++;
        fo = $fopen("out.hex", "w");
        for (int k = 0; k < n + 16; k++) begin
            // Inputs change away from the rising edge the DUT samples on
            @(negedge clk);
            {bw, text80, pad, burst, rgbi} = k < n ? dots[k] : {dots[n - 1][9:4], 4'd0};
            phase = 2'(k);
            dce = 1;
            @(negedge clk) dce = 0;
            @(negedge clk);
            @(negedge clk);
            $fwrite(fo, "%06x\n", rgb);
        end
        $fclose(fo);
        $finish;
    end
endmodule
