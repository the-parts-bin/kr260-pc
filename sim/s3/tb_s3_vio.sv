// The S3's VGA ports through its new MMIO (83B0h-83DFh at the BAR's base
// + 16 MB, CR53 bit 3), as Windows' DirectDraw driver uses them: the retrace
// bit of 83DAh must move (ones for ever hung it), the index and data written
// as a word, the DAC's reads advance once each.
`default_nettype none
module tb_s3_vio;
    logic clk = 0, rst = 1;
    always #5 clk = !clk;
    logic io_wr = 0, io_rd = 0, cfg_wr = 0, req = 0, we = 0;
    logic [9:0] io_a = 0;
    logic [7:0] io_wdata = 0, io_rdata, cfg_wdata = 0, cfg_a = 0;
    logic [31:0] mem_addr = 0, wdata = 0, rdata;
    logic [3:0] be = 0;
    logic io_sel, mem_hit, done;
    logic dce = 0;
    always @(posedge clk) dce <= !dce;

    s3_trio64 dut (
        .clk(clk), .rst(rst), .dce25(dce), .dce28(dce),
        .io_wr(io_wr), .io_rd(io_rd), .io_a(io_a), .io_wdata(io_wdata), .io_rdata(io_rdata), .io_sel(io_sel),
        .cfg_wr(cfg_wr), .cfg_a(cfg_a), .cfg_wdata(cfg_wdata), .cfg_q(),
        .is_io(1'b0), .mem_addr(mem_addr), .mem_hit(mem_hit), .rom_hit(),
        .req(req), .we(we), .be(be), .wdata(wdata), .done(done), .rdata(rdata), .irq(),
        .vm_go(), .vm_row(), .vm_be(), .vm_wd(), .vm_room(1'b1),
        .vr_req(), .vr_row(), .vr_q(64'd0), .vr_done(1'b0),
        .sc_go(), .sc_cur(), .sc_cur_line(), .sc_line(), .sc_beats(), .sc_bank(), .sc_start(),
        .sc_wr(1'b0), .sc_a(9'd0), .sc_cur_wr(1'b0), .sc_d(128'd0),
        .ce(), .hs(), .vs(), .blank(), .rgb(), .dbg_a(8'd0), .dbg_q()
    );
    int errors = 0;
    task check(string what, logic [31:0] got, logic [31:0] want);
        if (got !== want) begin
            errors++;
            $display("FAIL %s: %h, not %h", what, got, want);
        end
    endtask
    task iow(logic [9:0] a, logic [7:0] d);
        @(negedge clk); io_a = a; io_wdata = d; io_wr = 1;
        @(negedge clk); io_wr = 0;
    endtask
    task ior(logic [9:0] a, output logic [7:0] d);
        @(negedge clk); io_a = a; io_rd = 1;
        repeat (7) @(negedge clk);
        d = io_rdata; io_rd = 0;
        repeat (2) @(negedge clk);
    endtask
    task cfg(logic [7:0] a, logic [7:0] d);
        @(negedge clk); cfg_a = a; cfg_wdata = d; cfg_wr = 1;
        @(negedge clk); cfg_wr = 0;
    endtask
    task acc(logic w, logic [31:0] a, logic [3:0] b, logic [31:0] d);
        int n;
        @(negedge clk); mem_addr = a; be = b; wdata = d; we = w; req = 1;
        n = 0;
        do begin @(posedge clk); #1; n++; end while (!done && n < 200);
        if (n >= 200) begin errors++; $display("FAIL no answer at %h", a); end
        @(negedge clk); req = 0;
        repeat (2) @(negedge clk);
    endtask
    task crw(logic [7:0] i, logic [7:0] d);
        iow(10'h3d4, i); iow(10'h3d5, d);
    endtask

    localparam logic [31:0] M = 32'hf9000000;
    logic [7:0] q, a1, a2, a3;
    logic seen0, seen1;
    initial begin
        repeat (10) @(negedge clk);
        rst = 0;
        cfg(8'h04, 8'h07);
        iow(10'h3c3, 8'h01);
        iow(10'h3c2, 8'h63);
        crw(8'h38, 8'h48);
        crw(8'h39, 8'ha5);
        cfg(8'h13, 8'hf8);
        crw(8'h53, 8'h08);
        crw(8'h11, 8'h00);
        // A small raster: 16 characters, 8 lines
        crw(8'h00, 8'h0c); crw(8'h01, 8'h08); crw(8'h02, 8'h09); crw(8'h03, 8'h8b);
        crw(8'h04, 8'h09); crw(8'h05, 8'h0a); crw(8'h06, 8'h08); crw(8'h07, 8'h00);
        crw(8'h09, 8'h00); crw(8'h10, 8'h05); crw(8'h12, 8'h04); crw(8'h15, 8'h05); crw(8'h16, 8'h07);
        crw(8'h11, 8'h06); crw(8'h17, 8'ha3);
        iow(10'h3c4, 8'h00); iow(10'h3c5, 8'h03);
        iow(10'h3c4, 8'h01); iow(10'h3c5, 8'h01);
        mem_addr = M + 32'h83da;
        #1 check("decoded", 32'(mem_hit), 1);

        // The index and the data as a word (3D4h/3D5h, 3C4h/3C5h), read back
        // through the I/O port and through the MMIO
        acc(1, M + 32'h83d4, 4'b0011, 32'h0000_5a0e);
        ior(10'h3d4, q); check("3D4 index", 32'(q), 32'h0e);
        ior(10'h3d5, q); check("3D5 data", 32'(q), 32'h5a);
        acc(0, M + 32'h83d4, 4'b0011, 0);
        check("83D4 word", 32'(rdata[15:0]), 32'h5a0e);
        acc(1, M + 32'h83c4, 4'b0011, 32'h0000_0302);
        ior(10'h3c5, q); check("3C5 data", 32'(q), 32'h03);

        // The DAC: an entry written by I/O, read a byte at a time by MMIO
        iow(10'h3c8, 8'h10); iow(10'h3c9, 8'h11); iow(10'h3c9, 8'h22); iow(10'h3c9, 8'h33);
        acc(1, M + 32'h83c4, 4'b1000, 32'h10000000);
        acc(0, M + 32'h83c8, 4'b0010, 0); a1 = rdata[15:8];
        acc(0, M + 32'h83c8, 4'b0010, 0); a2 = rdata[15:8];
        acc(0, M + 32'h83c8, 4'b0010, 0); a3 = rdata[15:8];
        check("DAC red", 32'(a1), 32'h11);
        check("DAC green", 32'(a2), 32'h22);
        check("DAC blue", 32'(a3), 32'h33);

        // The retrace bit: both levels
        seen0 = 0; seen1 = 0;
        for (int i = 0; i < 4000 && !(seen0 && seen1); i++) begin
            acc(0, M + 32'h83d8, 4'b0100, 0);
            if (rdata[19]) seen1 = 1; else seen0 = 1;
        end
        check("83DA retrace off seen", 32'(seen0), 1);
        check("83DA retrace on seen", 32'(seen1), 1);

        // The engine's registers as before (GP_STAT at 9AE8h: idle)
        acc(0, M + 32'h9ae8, 4'b0011, 0);
        check("9AE8 busy bit", 32'(rdata[9]), 0);
        // ... and with the new MMIO off nothing is there
        crw(8'h53, 8'h00);
        @(negedge clk); mem_addr = M + 32'h83da;
        #1 check("off", 32'(mem_hit), 0);
        if (errors != 0) $fatal(1, "tb_s3_vio: FAIL, %0d errors", errors);
        $display("tb_s3_vio: PASS");
        $finish;
    end
endmodule
`default_nettype wire
