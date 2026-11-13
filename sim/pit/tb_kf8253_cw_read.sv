// KF8253: a read of a counter right after a control word returns the count it
// had, not 0 (Second Reality times a frame with "out 43h,36h; in 40h; in 40h").
// Also: the new count still loads after that (modes 3 and 2), and the latch
// command reads the same. make -C sim pit-cwread
`timescale 1ns/1ns
module tb_kf8253_cw_read;
    logic clk = 0, rst = 1;
    logic cs_n = 1, rd_n = 1, wr_n = 1;
    logic [1:0] a = 0;
    logic [7:0] din = 0, dout;
    logic pclk = 0;
    logic out0, out1, out2;
    always #5 clk = ~clk;
    always #40 pclk = ~pclk;            // the counters' clock, 1/8 of clk

    KF8253 dut (
        .clock(clk), .reset(rst), .chip_select_n(cs_n), .read_enable_n(rd_n),
        .write_enable_n(wr_n), .address(a), .data_bus_in(din), .data_bus_out(dout),
        .counter_0_clock(pclk), .counter_0_gate(1'b1), .counter_0_out(out0),
        .counter_1_clock(pclk), .counter_1_gate(1'b1), .counter_1_out(out1),
        .counter_2_clock(pclk), .counter_2_gate(1'b1), .counter_2_out(out2));

    task automatic wr(input [1:0] ad, input [7:0] d);
        @(posedge clk); a = ad; din = d; cs_n = 0; wr_n = 0;
        repeat (4) @(posedge clk);
        wr_n = 1; cs_n = 1;
        repeat (4) @(posedge clk);
    endtask
    task automatic rd(input [1:0] ad, output [7:0] d);
        @(posedge clk); a = ad; cs_n = 0; rd_n = 0;
        repeat (4) @(posedge clk);
        d = dout;
        rd_n = 1; cs_n = 1;
        repeat (4) @(posedge clk);
    endtask
    task automatic ticks(input int n);
        repeat (n) @(posedge pclk);
    endtask

    int errors = 0;
    task automatic check(input string what, input int got, input int lo, input int hi);
        if (got < lo || got > hi) begin
            $display("FAIL %s: %0d (0x%04x), expected %0d..%0d", what, got, got, lo, hi);
            errors++;
        end else
            $display("ok   %s: %0d (0x%04x)", what, got, got);
    endtask

    logic [7:0] l, h;
    int n, prev, pulses;
    initial begin
        repeat (4) @(posedge clk); rst = 0;
        // mode 3, count FFFF; 1000 counter clocks (mode 3 counts by 2)
        wr(3, 8'h36); wr(0, 8'hff); wr(0, 8'hff);
        ticks(1000);
        wr(3, 8'h36); rd(0, l); rd(0, h);
        check("read after a mode word", {h, l}, 65535 - 2*1010, 65535 - 2*990);
        // the same with the latch command
        wr(0, 8'hff); wr(0, 8'hff);
        ticks(1000);
        wr(3, 8'h06); rd(0, l); rd(0, h);
        check("read after the latch command", {h, l}, 65535 - 2*1010, 65535 - 2*990);
        // after the mode word, the new count loads and runs
        wr(3, 8'h36); wr(0, 8'hff); wr(0, 8'hff);
        ticks(100);
        wr(3, 8'h06); rd(0, l); rd(0, h);
        check("new count after a mode word", {h, l}, 65535 - 2*110, 65535 - 2*90);
        // mode 2, count 100: OUT pulses every 100 clocks
        wr(3, 8'h34); wr(0, 8'd100); wr(0, 8'd0);
        ticks(5);
        pulses = 0; prev = out0;
        for (n = 0; n < 1000; n++) begin
            @(posedge pclk); #1;
            if (prev && !out0) pulses++;
            prev = out0;
        end
        check("mode 2 pulses in 1000 clocks", pulses, 9, 11);
        if (errors == 0) $display("PIT CW READ PASS"); else $display("PIT CW READ FAIL");
        $finish;
    end
endmodule
