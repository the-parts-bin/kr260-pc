// The Voodoo card on its two clocks (rtl/video/voodoo/voodoo_card.sv): the
// machine's 71.6 MHz, the card's 100 MHz, a memory behind both AXI ports.
//   1  configuration space, a register written and read back
//   2  a burst of writes, then a read: it comes back after all of them
//   3  a machine reset with a read outstanding: the bus does not hang
//   4  a fast fill and the video on: the raster's dots, in its colour
// make -C sim voodoo-card
`timescale 1ns/1ps

module tb_voodoo_card;
    logic clk = 0, gclk = 0, rst = 1;
    always #6.98 clk = !clk;
    always #5 gclk = !gclk;

    logic cfg_wr = 0;
    logic [7:0] cfg_a = 0, cfg_wdata = 0, cfg_q;
    logic [31:0] mem_addr = 0, wdata = 0, rdata;
    logic mem_hit, req = 0, we = 0, done;
    logic [3:0] be = 4'hf;
    logic video_active, ce, hs, vs, blank;
    logic [23:0] rgb;

    // AXI: the memory, by 16-byte rows
    logic [3:0] awid, arid, bid = 0, rid = 0;
    logic [39:0] awaddr, araddr, s_araddr;
    logic [7:0] awlen, arlen, s_arlen;
    logic awvalid, arvalid, wvalid, wlast, bready, rready, s_arvalid, s_rready;
    logic [127:0] wd, rd = 0, s_rd = 0;
    logic [15:0] wstrb;
    logic awready = 1, wready = 1, bvalid = 0, arready = 1, rvalid = 0, rlast = 0;
    logic s_arready = 1, s_rvalid = 0, s_rlast = 0;

    voodoo_card dut (
        .clk(clk), .rst(rst), .gclk(gclk),
        .cfg_wr(cfg_wr), .cfg_a(cfg_a), .cfg_wdata(cfg_wdata), .cfg_q(cfg_q), .exact_lod(1'b1),
        .mem_addr(mem_addr), .is_mem(1'b1), .mem_hit(mem_hit), .req(req), .we(we), .be(be),
        .wdata(wdata), .done(done), .rdata(rdata), .mem_base(40'h1000_0000),
        .video_active(video_active), .ce(ce), .hs(hs), .vs(vs), .blank(blank), .rgb(rgb),
        .m_axi_r_awid(awid), .m_axi_r_awaddr(awaddr), .m_axi_r_awlen(awlen), .m_axi_r_awsize(),
        .m_axi_r_awburst(), .m_axi_r_awlock(), .m_axi_r_awcache(), .m_axi_r_awprot(),
        .m_axi_r_awqos(), .m_axi_r_awvalid(awvalid), .m_axi_r_awready(awready),
        .m_axi_r_wdata(wd), .m_axi_r_wstrb(wstrb), .m_axi_r_wlast(wlast), .m_axi_r_wvalid(wvalid),
        .m_axi_r_wready(wready), .m_axi_r_bid(bid), .m_axi_r_bresp(2'b00), .m_axi_r_bvalid(bvalid),
        .m_axi_r_bready(bready), .m_axi_r_arid(arid), .m_axi_r_araddr(araddr),
        .m_axi_r_arlen(arlen), .m_axi_r_arsize(), .m_axi_r_arburst(), .m_axi_r_arlock(),
        .m_axi_r_arcache(), .m_axi_r_arprot(), .m_axi_r_arqos(), .m_axi_r_arvalid(arvalid),
        .m_axi_r_arready(arready), .m_axi_r_rid(rid), .m_axi_r_rdata(rd), .m_axi_r_rresp(2'b00),
        .m_axi_r_rlast(rlast), .m_axi_r_rvalid(rvalid), .m_axi_r_rready(rready),
        .m_axi_s_araddr(s_araddr), .m_axi_s_arlen(s_arlen), .m_axi_s_arsize(), .m_axi_s_arburst(),
        .m_axi_s_arcache(), .m_axi_s_arprot(), .m_axi_s_arvalid(s_arvalid),
        .m_axi_s_arready(s_arready), .m_axi_s_rdata(s_rd), .m_axi_s_rlast(s_rlast),
        .m_axi_s_rvalid(s_rvalid), .m_axi_s_rready(s_rready),
        .dbg_a(4'd0), .dbg_q(), .perf_a(16'd0), .perf_q()
    );

    logic [127:0] mem [logic [35:0]];
    function automatic logic [127:0] row(input logic [39:0] a);
        return mem.exists(a[39:4]) ? mem[a[39:4]] : 128'd0;
    endfunction

    // Writes: the address, then its beats, then the response
    logic [39:0] w_addr [$];
    logic [3:0]  w_id [$];
    logic [39:0] w_cur;
    logic        w_have = 0;
    logic [3:0]  b_q [$];
    always_ff @(posedge gclk) begin
        bvalid <= bvalid && !bready;
        if (awvalid && awready) begin
            w_addr.push_back(awaddr);
            w_id.push_back(awid);
        end
        if (wvalid && wready) begin
            logic [39:0] a;
            logic [127:0] v;
            a = w_have ? w_cur : w_addr[0];
            v = row(a);
            for (int i = 0; i < 16; i++)
                if (wstrb[i])
                    v[8 * i +: 8] = wd[8 * i +: 8];
            mem[a[39:4]] = v;
            if (wlast) begin
                w_have <= 0;
                void'(w_addr.pop_front());
                b_q.push_back(w_id.pop_front());
            end else begin
                w_cur <= a + 16;
                w_have <= 1;
            end
        end
        if ((!bvalid || bready) && b_q.size() != 0) begin
            bid <= b_q.pop_front();
            bvalid <= 1;
        end
    end
    assign wready = w_addr.size() != 0;

    // Reads, in order, a beat a clock
    logic [39:0] r_addr [$], t_addr [$];
    int          r_beat [$], t_beat [$];
    logic [3:0]  r_id [$];
    always_ff @(posedge gclk) begin
        if (arvalid && arready) begin
            r_addr.push_back(araddr);
            r_beat.push_back(int'(arlen));
            r_id.push_back(arid);
        end
        if (rvalid && rready)
            rvalid <= 0;
        if ((!rvalid || rready) && r_addr.size() != 0) begin
            rd <= row(r_addr[0]);
            rid <= r_id[0];
            rvalid <= 1;
            rlast <= r_beat[0] == 0;
            if (r_beat[0] == 0) begin
                void'(r_addr.pop_front());
                void'(r_beat.pop_front());
                void'(r_id.pop_front());
            end else begin
                r_addr[0] = r_addr[0] + 16;
                r_beat[0] = r_beat[0] - 1;
            end
        end
        if (s_arvalid && s_arready) begin
            t_addr.push_back(s_araddr);
            t_beat.push_back(int'(s_arlen));
        end
        s_rvalid <= 0;
        if (t_addr.size() != 0) begin
            s_rd <= row(t_addr[0]);
            s_rvalid <= 1;
            s_rlast <= t_beat[0] == 0;
            if (t_beat[0] == 0) begin
                void'(t_addr.pop_front());
                void'(t_beat.pop_front());
            end else begin
                t_addr[0] = t_addr[0] + 16;
                t_beat[0] = t_beat[0] - 1;
            end
        end
    end

    int errors = 0;
    task automatic check(input string what, input logic [31:0] got, input logic [31:0] want);
        $display("%s: %h (wanted %h)", what, got, want);
        if (got != want)
            errors = errors + 1;
    endtask

    task automatic cfg(input logic [7:0] a, input logic [7:0] d);
        @(posedge clk);
        #1 cfg_a = a;
        cfg_wdata = d;
        cfg_wr = 1;
        @(posedge clk);
        #1 cfg_wr = 0;
    endtask

    task automatic cycle(input logic w, input logic [31:0] a, input logic [31:0] d);
        #1 mem_addr = a;
        wdata = d;
        we = w;
        req = 1;
        do @(posedge clk); while (!done);
        #1 req = 0;
        @(posedge clk);
    endtask

    localparam logic [31:0] BAR = 32'hfd00_0000;
    logic [31:0] v;
    int dots, bad;
    always_ff @(posedge clk)
        if (ce && !blank) begin
            dots <= dots + 1;
            if (rgb[7:0] < 8'hf0 || rgb[23:8] != 0)
                bad <= bad + 1;
        end

    initial begin
        repeat (40) @(posedge clk);
        #1 rst = 0;
        repeat (40) @(posedge clk);
        cfg(8'h13, 8'hfd);
        cfg(8'h04, 8'h02);
        cfg(8'h40, 8'h01);
        repeat (20) @(posedge clk);
        cfg_a = 8'h00;
        #1 check("vendor", 32'(cfg_q), 32'h1a);
        #1 mem_addr = BAR + 32'h214;
        #1 check("decode", 32'(mem_hit), 1);

        cycle(1, BAR + 32'h214, 32'h0a0);
        cycle(0, BAR + 32'h214, 0);
        check("fbiInit1 back", rdata, 32'h0a0);

        // A burst at the bus's full rate, then a read that must wait for it
        for (int i = 0; i < 600; i++)
            cycle(1, BAR + 32'h148, 32'(i));
        cycle(0, BAR + 32'h148, 0);
        check("the last of a burst", rdata, 32'd599);

        // A reset with a read outstanding
        #1 mem_addr = BAR + 32'h214;
        we = 0;
        req = 1;
        repeat (2) @(posedge clk);
        #1 rst = 1;
        req = 0;
        repeat (40) @(posedge clk);
        #1 rst = 0;
        repeat (200) @(posedge clk);
        cfg(8'h13, 8'hfd);
        cfg(8'h04, 8'h02);
        cfg(8'h40, 8'h01);
        repeat (20) @(posedge clk);
        cycle(1, BAR + 32'h214, 32'h0a0);
        cycle(0, BAR + 32'h214, 0);
        check("after a reset", rdata, 32'h0a0);

        // The picture
        cycle(1, BAR + 32'h20c, (32'd480 << 16) + 32'd639);
        cycle(1, BAR + 32'h218, 32'd150 << 11);
        cycle(1, BAR + 32'h118, 32'd640);
        cycle(1, BAR + 32'h11c, 32'd480);
        cycle(1, BAR + 32'h110, 32'h201);
        cycle(1, BAR + 32'h148, 32'h0000_00ff);
        cycle(1, BAR + 32'h124, 0);
        cycle(1, BAR + 32'h210, 32'd1);
        repeat (3000) @(posedge gclk);
        check("video on", 32'(video_active), 1);
        do begin
            cycle(0, BAR + 32'h0, 0);
        end while (rdata[7]);
        // A whole frame of dots: from one vsync to the next, then another
        @(posedge vs);
        @(negedge vs);
        @(posedge vs);
        dots = 0;
        bad = 0;
        @(negedge vs);
        @(posedge vs);
        check("a frame's dots", 32'(dots), 32'(640 * 480));
        check("dots not blue", 32'(bad), 0);

        if (errors == 0)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end

    initial begin
        #40ms;
        $display("FAIL: timed out");
        $finish;
    end
endmodule
