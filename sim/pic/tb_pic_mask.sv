// The 8259's INT: follows the request until its acknowledge. One masked (or
// withdrawn) before that must take INT down again: the IBM AT's POST unmasks
// and masks everything with interrupts off, then fails (101) on any interrupt.
`default_nettype none
module tb_pic_mask;
    logic clk = 0, rst = 1, cs_n = 1, rd_n = 1, wr_n = 1, a0 = 0, inta_n = 1, intr;
    logic [7:0] din = 0, dout, irq = 0;
    always #5 clk = !clk;
    KF8259 pic (
        .clock(clk), .reset(rst), .chip_select_n(cs_n), .read_enable_n(rd_n), .write_enable_n(wr_n),
        .address(a0), .data_bus_in(din), .data_bus_out(dout), .data_bus_io(),
        .cascade_in(3'd0), .cascade_out(), .cascade_io(), .slave_program_n(1'b1), .buffer_enable(),
        .slave_program_or_enable_buffer(), .interrupt_acknowledge_n(inta_n), .interrupt_to_cpu(intr),
        .interrupt_request(irq)
    );
    int errors = 0;
    task check(string what, logic [7:0] got, logic [7:0] want);
        if (got !== want) begin
            errors++;
            $display("FAIL %s: %h, not %h", what, got, want);
        end
    endtask
    task wr(logic a, logic [7:0] d);
        @(negedge clk); cs_n = 0; a0 = a; din = d; wr_n = 0;
        repeat (4) @(negedge clk); wr_n = 1;
        @(negedge clk); cs_n = 1;
        repeat (6) @(negedge clk);
    endtask
    task ack(output logic [7:0] v);
        @(negedge clk); inta_n = 0; repeat (6) @(negedge clk); inta_n = 1; repeat (6) @(negedge clk);
        inta_n = 0; repeat (5) @(negedge clk); v = dout; @(negedge clk); inta_n = 1;
        repeat (6) @(negedge clk);
    endtask
    logic [7:0] v;
    initial begin
        repeat (5) @(negedge clk); rst = 0;
        wr(0, 8'h13); wr(1, 8'h08); wr(1, 8'h09);      // single, edge, vector 8, 8086, buffered
        wr(1, 8'hff);
        irq[0] = 1; repeat (10) @(negedge clk);
        check("masked: no INT", 8'(intr), 0);
        wr(1, 8'h00); check("unmasked: INT", 8'(intr), 1);
        wr(1, 8'hff); check("masked again: no INT", 8'(intr), 0);
        wr(1, 8'h00); check("unmasked again: INT", 8'(intr), 1);
        ack(v); check("vector", v, 8'h08);
        check("acknowledged: no INT", 8'(intr), 0);
        wr(0, 8'h20); check("EOI, no new edge: no INT", 8'(intr), 0);
        irq[0] = 0; repeat (6) @(negedge clk);
        irq[4] = 1; repeat (6) @(negedge clk); check("IRQ4: INT", 8'(intr), 1);
        irq[0] = 1; repeat (6) @(negedge clk);
        ack(v); check("the higher one first", v, 8'h08);
        repeat (6) @(negedge clk); check("IRQ4 behind IRQ0's service", 8'(intr), 0);
        wr(0, 8'h20); check("IRQ4 after the EOI", 8'(intr), 1);
        ack(v); check("IRQ4's vector", v, 8'h0c);
        irq = 0; wr(0, 8'h20);
        irq[3] = 1; repeat (6) @(negedge clk); check("IRQ3: INT", 8'(intr), 1);
        irq[3] = 0; repeat (6) @(negedge clk); check("IRQ3 withdrawn: no INT", 8'(intr), 0);
        if (errors != 0) $fatal(1, "tb_pic_mask: FAIL, %0d errors", errors);
        $display("tb_pic_mask: PASS");
        $finish;
    end
endmodule
`default_nettype wire
