// s3_vram_mirror on a memory taking its lines at random, answering them in
// order after a random time: random row writes, bursts in a line, in lines
// close together and far apart, against a reference. Lines overwrite each
// other, so an order broken shows. Reads among them must see every write before
// them. The memory must end up the same, byte for byte, and more than one line
// must have been in flight.
// make -C sim s3-mirror
`timescale 1ns/1ps

module tb_s3_mirror;
    localparam int ROWS = 1 << 19;
    logic clk = 0, rst = 1;
    always #5 clk = !clk;

    logic w_valid = 0, room, idle;
    logic [21:3] w_row = 0;
    logic [7:0] w_be = 0;
    logic [63:0] w_data = 0;
    logic rd_req = 0, rd_done;
    logic [21:3] rd_row = 0;
    logic [63:0] rd_q;
    logic [39:0] araddr;
    logic arvalid, rready;
    logic arready = 0, rvalid = 0;
    logic [127:0] rdata = 0;
    logic [39:0] awaddr;
    logic awvalid, wvalid, bready;
    logic awready = 0, wready = 0, bvalid = 0;
    logic [127:0] axi_wd;
    logic [15:0] axi_ws;

    s3_vram_mirror dut (.clk(clk), .rst(rst), .w_valid(w_valid), .room(room),
        .w_row(w_row), .w_be(w_be), .w_data(w_data), .idle(idle), .base(40'h1000_0000),
        .rd_req(rd_req), .rd_row(rd_row), .rd_q(rd_q), .rd_done(rd_done),
        .m_axi_awaddr(awaddr), .m_axi_awlen(), .m_axi_awsize(), .m_axi_awburst(), .m_axi_awcache(),
        .m_axi_awprot(), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(axi_wd), .m_axi_wstrb(axi_ws), .m_axi_wlast(), .m_axi_wvalid(wvalid),
        .m_axi_wready(wready), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_araddr(araddr), .m_axi_arlen(), .m_axi_arsize(), .m_axi_arburst(), .m_axi_arcache(),
        .m_axi_arprot(), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rdata(rdata), .m_axi_rvalid(rvalid), .m_axi_rready(rready));

    // The memory: addresses and data apart, at random; responses in order,
    // each a random time after
    logic [7:0] mem [logic [21:0]];
    logic [7:0] ref_m [logic [21:0]];
    int writes = 0, lines = 0, most = 0;
    logic [39:0] qa [$];
    logic [143:0] qd [$];
    int qb [$];
    int now = 0;
    logic r_busy = 0;
    logic [127:0] r_line;
    int r_at = 0;
    always_ff @(posedge clk) begin
        now <= now + 1;
        awready <= $urandom % 3 != 0;
        wready <= $urandom % 3 != 0;
        if (awvalid && awready)
            qa.push_back(awaddr);
        if (wvalid && wready)
            qd.push_back({axi_ws, axi_wd});
        while (qa.size() != 0 && qd.size() != 0) begin
            logic [39:0] a;
            logic [143:0] d;
            a = qa.pop_front();
            d = qd.pop_front();
            for (int b = 0; b < 16; b++)
                if (d[128 + b])
                    mem[22'(a - 40'h1000_0000) + 22'(b)] = d[8 * b +: 8];
            lines <= lines + 1;
            qb.push_back(now + 10 + $urandom % 60);
        end
        if (int'(dut.in_flight) > most)
            most <= int'(dut.in_flight);
        // A read: from the memory as it is when its address is taken, after
        // a wait (a read that passes a write gets the old bytes)
        arready <= !r_busy && $urandom % 2 == 0;
        if (arvalid && arready) begin
            logic [127:0] l;
            for (int b = 0; b < 16; b++) begin
                logic [21:0] a;
                a = 22'(araddr - 40'h1000_0000) + 22'(b);
                l[8 * b +: 8] = mem.exists(a) ? mem[a] : 8'h00;
            end
            r_line <= l;
            r_busy <= 1;
            r_at <= now + 10 + $urandom % 30;
            arready <= 0;
        end
        if (rvalid && rready) begin
            rvalid <= 0;
            r_busy <= 0;
        end else if (r_busy && !rvalid && r_at <= now) begin
            rdata <= r_line;
            rvalid <= 1;
        end
        if (bvalid && bready)
            bvalid <= 0;
        else if (!bvalid && qb.size() != 0 && qb[0] <= now) begin
            void'(qb.pop_front());
            bvalid <= 1;
        end
    end

    task automatic wr(input logic [21:3] r, input logic [7:0] be, input logic [63:0] d);
        // (as the S3 does: room looked at, the write a clock or two on)
        while (!room) begin
            @(posedge clk);
            #1;
            stalls++;
        end
        if ($urandom % 2 == 0)
            @(posedge clk);
        #1 w_row = r;
        w_be = be;
        w_data = d;
        w_valid = 1;
        @(posedge clk);
        for (int b = 0; b < 8; b++)
            if (be[b])
                ref_m[{r, 3'(b)}] = d[8 * b +: 8];
        writes++;
        #1 w_valid = 0;
    endtask

    int errors = 0, stalls = 0, overflows = 0, reads = 0;

    task automatic rd(input logic [21:3] r);
        logic [63:0] want;
        #1 rd_row = r;
        rd_req = 1;
        do @(posedge clk); while (!rd_done);
        #1 rd_req = 0;
        for (int b = 0; b < 8; b++) begin
            logic [21:0] a;
            a = {r, 3'(b)};
            want[8 * b +: 8] = ref_m.exists(a) ? ref_m[a] : 8'h00;
        end
        if (rd_q !== want) begin
            if (errors < 5)
                $display("  read %h: %h, wanted %h", r, rd_q, want);
            errors++;
        end
        reads++;
    endtask

    always_ff @(posedge clk)
        if (dut.push && dut.q_full)
            overflows <= overflows + 1;
    initial begin
        logic [21:3] r;
        repeat (10) @(posedge clk);
        #1 rst = 0;
        for (int i = 0; i < 40000; i++) begin
            case ($urandom % 4)
            0: r = 19'($urandom);                       // anywhere
            1: r = r + 1'b1;                            // on in a line
            2: r = r;                                   // the same row
            default: r = 19'(r ^ 2);                    // close by
            endcase
            wr(r, 8'($urandom), {$urandom, $urandom});
            // (the first half without reads: they empty the queue, which then
            // never fills)
            if (i >= 20000 && $urandom % 8 == 0)
                rd($urandom % 2 == 0 ? r : 19'($urandom));  // (mostly the one just written)
            if ($urandom % 50 == 0)
                repeat ($urandom % 40) @(posedge clk);  // a pause: the line goes
        end
        @(posedge clk);
        while (!idle) @(posedge clk);
        repeat (10) @(posedge clk);
        foreach (ref_m[a])
            if (!mem.exists(a) || mem[a] !== ref_m[a]) begin
                if (errors < 5)
                    $display("  byte %h: %h, wanted %h", a, mem.exists(a) ? mem[a] : 8'hxx, ref_m[a]);
                errors++;
            end
        foreach (mem[a])
            if (!ref_m.exists(a)) begin
                if (errors < 5)
                    $display("  byte %h written, should not be", a);
                errors++;
            end
        $display("%0d reads, %0d writes, %0d lines, %0d bytes, %0d stalls, %0d in flight at most, %0d overflows, %0d errors",
                 reads, writes, lines, ref_m.size(), stalls, most, overflows, errors);
        if (errors == 0 && overflows == 0 && stalls > 0 && most > 1 && most <= 16 && lines < writes)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end

    initial begin
        #400ms;
        $display("FAIL: timed out");
        $finish;
    end
endmodule
