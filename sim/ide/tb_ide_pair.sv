// Two IDE channels (rtl/storage/ide_chan.sv) on one disk mailbox
// (rtl/io/blk_mailbox.sv, both sides on one clock) through blk_arb, with a
// scripted Linux side that answers their events and checks the data.
//
// The order that hung Windows 98 copying from the CD-ROM to the hard disk:
// a write command on the primary channel whose data phase stays open while
// the secondary channel's CD-ROM runs a whole packet command (the packet out,
// 2 KiB in). The channels must not wait for each other. Then the write's
// data, a DEVICE RESET in the middle of an ATAPI data phase, and a read.
//
//   make -C sim ide-pair
`timescale 1ns/1ps
`default_nettype none

module tb_ide_pair;
    logic clk = 0;
    always #5 clk = !clk;
    logic rst = 1;

    // ---- the channels' cables
    logic        cs1 [2], cs3 [2], rd_n [2], wr_n [2];
    logic  [2:0] a [2];
    logic [15:0] wdata [2], rdata [2];
    logic        irq [2];

    // ---- the mailbox, through the arbiter
    logic  [1:0] c_lock, c_req, c_write, c_done, c_idle, c_we, c_kind;
    logic  [1:0] c_dev [2];
    logic  [3:0] c_count [2];
    logic [31:0] c_lba [2];
    logic [63:0] c_ext [2];
    logic [11:0] c_addr [2];
    logic  [7:0] c_wdata [2];
    logic        m_req, m_write, m_kind, m_done, m_err, m_idle, m_we;
    logic  [1:0] m_dev;
    logic  [3:0] m_count;
    logic [31:0] m_lba;
    logic [63:0] m_ext;
    logic [95:0] m_resp;
    logic [11:0] m_addr;
    logic  [7:0] m_wdata, m_rdata;

    for (genvar c = 0; c < 2; c++) begin : chan
        ide_chan #(.CHAN(c)) ide (
            .clk(clk), .rst(rst), .present(2'b01),
            .cs1(cs1[c]), .cs3(cs3[c]), .a(a[c]), .rd_n(rd_n[c]), .wr_n(wr_n[c]),
            .wdata(wdata[c]), .rdata(rdata[c]), .irq(irq[c]),
            .m_lock(c_lock[c]), .m_req(c_req[c]), .m_write(c_write[c]), .m_dev(c_dev[c]),
            .m_count(c_count[c]), .m_lba(c_lba[c]), .m_kind(c_kind[c]), .m_ext(c_ext[c]),
            .m_done(c_done[c]), .m_idle(c_idle[c]), .m_resp(m_resp), .m_addr(c_addr[c]),
            .m_we(c_we[c]), .m_wdata(c_wdata[c]), .m_rdata(m_rdata)
        );
    end

    blk_arb #(.N(2)) arb (
        .clk(clk), .rst(rst),
        .c_lock(c_lock), .c_req(c_req), .c_write(c_write), .c_dev(c_dev), .c_count(c_count),
        .c_lba(c_lba), .c_kind(c_kind), .c_ext(c_ext),
        .c_done(c_done), .c_idle(c_idle), .c_addr(c_addr), .c_we(c_we), .c_wdata(c_wdata),
        .m_req(m_req), .m_write(m_write), .m_dev(m_dev), .m_count(m_count),
        .m_lba(m_lba), .m_kind(m_kind), .m_ext(m_ext), .m_done(m_done), .m_idle(m_idle),
        .m_addr(m_addr), .m_we(m_we), .m_wdata(m_wdata)
    );

    // ---- Linux's side of the mailbox
    logic        pending, req_write, req_kind, ack, ack_err, h_we;
    logic  [1:0] req_dev;
    logic  [3:0] req_count;
    logic [31:0] req_lba;
    logic [63:0] req_ext;
    logic [95:0] resp;
    logic  [9:0] h_addr;
    logic [31:0] h_wdata, h_rdata;

    blk_mailbox mbox (
        .clk(clk), .rst(rst), .pending(pending), .req_write(req_write), .req_dev(req_dev),
        .req_count(req_count), .req_lba(req_lba), .req_kind(req_kind), .req_ext(req_ext),
        .ack(ack), .ack_err(ack_err), .resp(resp), .h_addr(h_addr), .h_we(h_we),
        .h_wdata(h_wdata), .h_rdata(h_rdata),
        .m_clk(clk), .m_rst(rst), .m_req(m_req), .m_write(m_write), .m_dev(m_dev),
        .m_count(m_count), .m_lba(m_lba), .m_kind(m_kind), .m_ext(m_ext), .m_done(m_done),
        .m_err(m_err), .m_resp(m_resp), .m_idle(m_idle), .m_addr(m_addr), .m_we(m_we),
        .m_wdata(m_wdata), .m_rdata(m_rdata)
    );

    int errors = 0;
    task automatic fail(input string s);
        $display("FAIL: %s (at %0t)", s, $time);
        errors++;
    endtask

    // The test data: a byte of pattern p at offset i
    function automatic logic [7:0] pat(input int p, input int i);
        return 8'((i * 7 + p * 31 + (i >> 8)) ^ (p << 4));
    endfunction

    localparam logic [1:0] EV_COMMAND = 0, EV_OUT = 1, EV_IN = 2, EV_RESET = 3;
    // A response: status, phase (0 done, 1 in, 2 out), interrupt, ATAPI,
    // the phase's bytes and DRQ block
    function automatic logic [95:0] response(input logic [7:0] status, input logic [1:0] phase,
                                             input logic irq_, input logic atapi,
                                             input int n, input int blk);
        logic [95:0] r = '0;
        r[7:0] = status;
        r[49:48] = phase;
        r[50] = irq_;
        r[51] = atapi;
        r[76:64] = 13'(n);
        r[92:80] = 13'(blk);
        return r;
    endfunction

    int saw_reset_cmd = 0;
    int out_checked [2] = '{0, 0};
    initial begin : linux
        ack = 0; ack_err = 0; h_we = 0; h_addr = 0; h_wdata = 0; resp = '0;
        forever begin
            logic [1:0] ev;
            logic       ch;
            logic [7:0] cmd;
            @(posedge clk);
            if (!pending)
                continue;
            ev = req_ext[1:0];
            ch = req_ext[3];
            cmd = req_ext[15:8];
            // (Linux takes its time)
            repeat ($urandom_range(20, 400)) @(posedge clk);
            case (ev)
            EV_RESET: resp <= response(8'h50, 0, 0, 0, 0, 0);
            EV_COMMAND:
                case (cmd)
                8'h30: resp <= response(8'h50, 2, 0, 0, 512, 512);     // WRITE SECTORS: 512 out
                8'h20: begin                                            // READ SECTORS: 512 in
                    for (int w = 0; w < 128; w++) begin
                        h_addr <= 10'(w);
                        h_we <= 1;
                        h_wdata <= {pat(3, 4*w+3), pat(3, 4*w+2), pat(3, 4*w+1), pat(3, 4*w)};
                        @(posedge clk);
                    end
                    h_we <= 0;
                    resp <= response(8'h50, 1, 1, 0, 512, 512);
                end
                8'ha0: resp <= response(8'h50, 2, 0, 1, 12, 12);       // PACKET: 12 out
                8'h08: begin                                            // DEVICE RESET
                    saw_reset_cmd++;
                    resp <= response(8'h00, 0, 0, 0, 0, 0);
                end
                default: begin
                    fail($sformatf("unexpected command %h on channel %0d", cmd, ch));
                    resp <= response(8'h51, 0, 1, 0, 0, 0);
                end
                endcase
            EV_OUT: begin
                // the phase's bytes, from the mailbox's buffer
                int n, p;
                n = ch ? 12 : 512;
                p = ch ? 1 : 0;
                for (int i = 0; i < n; i += 4) begin
                    h_addr <= 10'(i / 4);
                    @(posedge clk);
                    @(posedge clk);
                    for (int b = 0; b < 4 && i + b < n; b++)
                        if (h_rdata[8*b +: 8] !== pat(p, i + b))
                            fail($sformatf("channel %0d OUT byte %0d: %h, not %h", ch, i + b,
                                           h_rdata[8*b +: 8], pat(p, i + b)));
                end
                out_checked[ch]++;
                if (ch) begin
                    // the packet's answer: 2 KiB in, in two 1 KiB DRQ blocks
                    for (int w = 0; w < 512; w++) begin
                        h_addr <= 10'(w);
                        h_we <= 1;
                        h_wdata <= {pat(2, 4*w+3), pat(2, 4*w+2), pat(2, 4*w+1), pat(2, 4*w)};
                        @(posedge clk);
                    end
                    h_we <= 0;
                    resp <= response(8'h50, 1, 1, 1, 2048, 1024);
                end else
                    resp <= response(8'h50, 0, 1, 0, 0, 0);
            end
            EV_IN: resp <= response(8'h50, 0, 1, ch, 0, 0);
            endcase
            @(posedge clk);
            ack <= 1;
            @(posedge clk);
            ack <= 0;
            wait (!pending);
        end
    end

    // ---- the host's port cycles (as the machine's 8-clock sub-cycles)
    task automatic port_write(input int c, input logic [2:0] r, input logic [15:0] d,
                              input logic ctl = 0);
        @(posedge clk);
        cs1[c] <= !ctl; cs3[c] <= ctl; a[c] <= r; wdata[c] <= d; wr_n[c] <= 0;
        repeat (7) @(posedge clk);
        wr_n[c] <= 1;
        @(posedge clk);
        cs1[c] <= 0; cs3[c] <= 0;
    endtask
    task automatic port_read(input int c, input logic [2:0] r, output logic [15:0] d);
        @(posedge clk);
        cs1[c] <= 1; a[c] <= r; rd_n[c] <= 0;
        repeat (7) @(posedge clk);
        d = rdata[c];
        rd_n[c] <= 1;
        @(posedge clk);
        cs1[c] <= 0;
    endtask
    // Status until (status & mask) == want, or fail
    task automatic wait_status(input int c, input logic [7:0] mask, input logic [7:0] want,
                               input string what);
        logic [15:0] s;
        for (int i = 0; i < 20000; i++) begin
            port_read(c, 3'd7, s);
            if ((s[7:0] & mask) == want)
                return;
        end
        fail($sformatf("channel %0d: %s (status %h)", c, what, s[7:0]));
        $display("%0d errors", errors);
        $finish;
    endtask

    // While step 5 polls status back to back, each disk interrupt lasts its
    // minimum width (the 8259 must see it)
    logic check_width = 0;
    int   irq_up;
    always @(posedge clk) begin
        if (irq[0])
            irq_up++;
        else begin
            if (check_width && irq_up > 0 && irq_up < 250)
                fail($sformatf("disk interrupt only %0d clocks wide", irq_up));
            irq_up = 0;
        end
    end

    localparam logic [7:0] BSY = 8'h80, DRQ = 8'h08;
    initial begin : host
        logic [15:0] d;
        for (int c = 0; c < 2; c++) begin
            cs1[c] = 0; cs3[c] = 0; a[c] = 0; rd_n[c] = 1; wr_n[c] = 1; wdata[c] = 0;
        end
        repeat (10) @(posedge clk);
        rst <= 0;
        // the drives' reset events
        wait_status(0, BSY, 8'h00, "the disk's reset");
        wait_status(1, BSY, 8'h00, "the CD-ROM's reset");

        // 1. The disk: WRITE SECTORS, to its data phase
        port_write(0, 3'd6, 16'he0);
        port_write(0, 3'd2, 16'd1);
        port_write(0, 3'd7, 16'h30);
        wait_status(0, BSY | DRQ, DRQ, "WRITE SECTORS' DRQ");

        // 2. Meanwhile the CD-ROM: PACKET, the packet out, 2 KiB in
        port_write(1, 3'd6, 16'ha0);
        port_write(1, 3'd4, 16'h00);
        port_write(1, 3'd5, 16'h08);
        port_write(1, 3'd7, 16'ha0);
        wait_status(1, BSY | DRQ, DRQ, "PACKET's DRQ (it waited for the disk's channel)");
        for (int i = 0; i < 12; i += 2)
            port_write(1, 3'd0, {pat(1, i + 1), pat(1, i)});
        for (int blk = 0; blk < 2; blk++) begin
            wait_status(1, BSY | DRQ, DRQ, "the CD-ROM's data in");
            port_read(1, 3'd7, d);      // (as an interrupt handler: clears it)
            begin : cdblk
            logic was;
            was = irq[1];
            for (int i = 0; i < 1024; i += 2) begin
                port_read(1, 3'd0, d);
                if (d !== {pat(2, 1024*blk + i + 1), pat(2, 1024*blk + i)})
                    fail($sformatf("CD-ROM word at %0d: %h", 1024*blk + i, d));
                // (no interrupt between a block's words: one per DRQ block)
                if (i < 1022 && irq[1] && !was)
                    fail($sformatf("CD-ROM interrupt within a block, after word %0d", 1024*blk + i));
                was = irq[1];
            end
            end
        end
        wait_status(1, BSY | DRQ, 8'h00, "the packet command's end");

        // 3. The disk's write data, then its end
        for (int i = 0; i < 512; i += 2)
            port_write(0, 3'd0, {pat(0, i + 1), pat(0, i)});
        wait_status(0, BSY | DRQ, 8'h00, "WRITE SECTORS' end");
        if (out_checked[0] != 1)
            fail("Linux did not see the disk's write data");

        // 4. DEVICE RESET in the middle of an ATAPI data phase
        port_write(1, 3'd7, 16'ha0);
        wait_status(1, BSY | DRQ, DRQ, "the second PACKET's DRQ");
        port_write(1, 3'd0, {pat(1, 1), pat(1, 0)});
        port_write(1, 3'd7, 16'h08);
        wait_status(1, BSY, 8'h00, "DEVICE RESET's end");
        if (saw_reset_cmd != 1)
            fail("Linux did not get the DEVICE RESET");

        // 5. A read on the disk, its status polled throughout: a status read
        // already under way when the interrupt rises must leave it pending
        // (ESDI_506's IDENTIFY), the next one clears it
        port_write(0, 3'd7, 16'h20);
        check_width = 1;
        begin
            logic irq_at_start, seen;
            seen = 0;
            for (int i = 0; i < 200000 && !seen; i++) begin
                irq_at_start = irq[0];
                port_read(0, 3'd7, d);
                if ((d[7:0] & (BSY | DRQ)) == DRQ) begin
                    seen = 1;
                    if (!irq_at_start && !irq[0])
                        fail("the status read under way as DRQ rose cleared the interrupt");
                end
            end
            if (!seen)
                fail("READ SECTORS' DRQ");
            port_read(0, 3'd7, d);
            // (it clears once the interrupt has been up its minimum width)
            repeat (300) @(posedge clk);
            if (irq[0])
                fail("a status read after the interrupt did not clear it");
        end
        port_read(0, 3'd7, d);          // (as an interrupt handler: clears it)
        begin : dkblk
        logic was;
        was = irq[0];
        for (int i = 0; i < 512; i += 2) begin
            port_read(0, 3'd0, d);
            if (d !== {pat(3, i + 1), pat(3, i)})
                fail($sformatf("disk word at %0d: %h", i, d));
            if (i < 510 && irq[0] && !was)
                fail($sformatf("disk interrupt within the block, after word %0d", i));
            was = irq[0];
        end
        end
        wait_status(0, BSY | DRQ, 8'h00, "READ SECTORS' end");
        repeat (300) @(posedge clk);
        check_width = 0;

        if (errors == 0)
            $display("ide-pair PASS");
        else
            $display("ide-pair FAIL: %0d errors", errors);
        $finish;
    end
endmodule

`default_nettype wire
