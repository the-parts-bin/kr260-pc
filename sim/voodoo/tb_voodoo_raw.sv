// The Voodoo's AXI bridge (z486 XL's sst1_axi_bridge, scripts/patches/z486_xl)
// on a memory that reorders as the ZynqMP's HP port may: a write lands LAND
// clocks after it is accepted (then its B response), a read is answered at
// once from what has landed. Random 16-byte writes and 64-byte line reads over
// a few lines, every read checked against a reference memory that takes the
// writes in order: a read that passed a write to its line reads old data.
// make -C sim voodoo-raw
`timescale 1ns/1ps

module tb_voodoo_raw;
    import sst1_pkg::*;
    localparam int LAND = 40;
    localparam int LINES = 8;               // 64-byte lines used: conflicts

    logic clk = 0, rst_n = 0;
    always #5 clk = !clk;

    logic req_valid = 0, req_ready, rsp_valid;
    sst1_mem_req_t req;
    sst1_mem_rsp_t rsp;
    logic [3:0] awid, arid, bid = 0, rid = 0;
    logic [39:0] awaddr, araddr;
    logic [7:0] awlen, arlen;
    logic awvalid, wvalid, wlast, bready, arvalid, rready;
    logic [127:0] wdata, rdata = 0;
    logic [15:0] wstrb;
    logic bvalid = 0, rvalid = 0, rlast = 0;

    sst1_axi_bridge dut (
        .aclk(clk), .aresetn(rst_n), .req_valid(req_valid), .req_ready(req_ready), .req(req),
        .rsp_valid(rsp_valid), .rsp_ready(1'b1), .rsp(rsp), .read_requests(), .read_beats(),
        .write_requests(), .write_beats(), .outstanding_reads(), .writes_idle(), .idle(),
        .sticky_error(),
        .m_axi_awid(awid), .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(),
        .m_axi_awburst(), .m_axi_awlock(), .m_axi_awcache(), .m_axi_awprot(), .m_axi_awqos(),
        .m_axi_awvalid(awvalid), .m_axi_awready(1'b1), .m_axi_wdata(wdata), .m_axi_wstrb(wstrb),
        .m_axi_wlast(wlast), .m_axi_wvalid(wvalid), .m_axi_wready(1'b1), .m_axi_bid(bid),
        .m_axi_bresp(2'b00), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_arid(arid), .m_axi_araddr(araddr), .m_axi_arlen(arlen), .m_axi_arsize(),
        .m_axi_arburst(), .m_axi_arlock(), .m_axi_arcache(), .m_axi_arprot(), .m_axi_arqos(),
        .m_axi_arvalid(arvalid), .m_axi_arready(1'b1), .m_axi_rid(rid), .m_axi_rdata(rdata),
        .m_axi_rresp(2'b00), .m_axi_rlast(rlast), .m_axi_rvalid(rvalid), .m_axi_rready(rready));

    // The memory: 16-byte rows; writes land late, reads see only what landed
    logic [127:0] mem [LINES * 4];
    typedef struct { int t; int row; logic [127:0] d; logic [15:0] s; } pend_t;
    pend_t pend [$];
    int now = 0;
    int b_owed = 0;
    always_ff @(posedge clk) begin
        now <= now + 1;
        if (awvalid && wvalid)              // (both ready at once: taken together)
            pend.push_back('{now + LAND, int'(awaddr[39:4]) % (LINES * 4), wdata, wstrb});
        while (pend.size() != 0 && pend[0].t <= now) begin
            for (int i = 0; i < 16; i++)
                if (pend[0].s[i])
                    mem[pend[0].row][8*i +: 8] = pend[0].d[8*i +: 8];
            void'(pend.pop_front());
            b_owed = b_owed + 1;
        end
        bvalid <= bvalid && !bready;
        if ((!bvalid || bready) && b_owed != 0) begin
            bvalid <= 1;
            b_owed = b_owed - 1;
        end
    end
    // Reads: four beats from the address, one a clock, in order
    int r_row [$], r_left [$];
    logic [3:0] r_id [$];
    always_ff @(posedge clk) begin
        if (arvalid) begin
            r_row.push_back(int'(araddr[39:4]) % (LINES * 4));
            r_left.push_back(int'(arlen) + 1);
            r_id.push_back(arid);
        end
        if (rvalid && rready)
            rvalid <= 0;
        if ((!rvalid || rready) && r_row.size() != 0) begin
            rdata <= mem[r_row[0]];
            rid <= r_id[0];
            rvalid <= 1;
            rlast <= r_left[0] == 1;
            r_row[0] = (r_row[0] + 1) % (LINES * 4);
            r_left[0] = r_left[0] - 1;
            if (r_left[0] == 0) begin
                void'(r_row.pop_front());
                void'(r_left.pop_front());
                void'(r_id.pop_front());
            end
        end
    end

    // The reference, and the reads' expected lines (by tag)
    logic [127:0] ref_mem [LINES * 4];
    logic [127:0] want [256][4];
    int got_beat [256];
    int errors = 0, reads = 0, writes = 0;
    always_ff @(posedge clk)
        if (rsp_valid) begin
            int b;
            b = got_beat[rsp.tag];
            if (rsp.rdata !== want[rsp.tag][b]) begin
                if (errors < 5)
                    $display("FAIL read tag %0d beat %0d: %h, expected %h", rsp.tag, b,
                             rsp.rdata, want[rsp.tag][b]);
                errors++;
            end
            got_beat[rsp.tag] = b + 1;
        end

    task automatic issue(input logic w, input int row, input logic [127:0] d,
                         input logic [15:0] s, input logic [7:0] tag);
        req_valid <= 1;
        req.addr <= 40'h1000_0000 + 40'(row * 16);
        req.wdata <= d;
        req.wstrb <= s;
        req.beats <= w ? 8'd1 : 8'd4;
        req.tag <= tag;
        req.source <= sst1_mem_source_t'(0);
        req.order_class <= SST1_ORDER_RELAXED;
        req.write <= w;
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;
    endtask

    initial begin
        int line, row;
        logic [127:0] d;
        logic [15:0] s;
        logic [7:0] tag;
        for (int i = 0; i < LINES * 4; i++) begin
            mem[i] = 0;
            ref_mem[i] = 0;
        end
        repeat (4) @(posedge clk);
        rst_n <= 1;
        @(posedge clk);
        for (int n = 0; n < 4000; n++) begin
            line = $urandom % LINES;
            if ($urandom % 3 != 0) begin
                // a write to one row of the line
                row = line * 4 + $urandom % 4;
                d = {$urandom, $urandom, $urandom, $urandom};
                s = 16'($urandom) | 16'h0001;
                for (int i = 0; i < 16; i++)
                    if (s[i])
                        ref_mem[row][8*i +: 8] = d[8*i +: 8];
                issue(1, row, d, s, 8'd0);
                writes++;
            end else begin
                tag = 8'(reads % 200 + 1);
                for (int b = 0; b < 4; b++)
                    want[tag][b] = ref_mem[line * 4 + b];
                got_beat[tag] = 0;
                issue(0, line * 4, 0, 0, tag);
                reads++;
            end
        end
        repeat (LAND * 4) @(posedge clk);
        $display("%0d writes, %0d line reads, %0d wrong beats", writes, reads, errors);
        if (errors == 0) $display("PASS");
        else $display("FAILED");
        $finish;
    end
endmodule
