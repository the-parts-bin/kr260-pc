// mem_perf's model of a cache against a reference written apart from it: two
// ways, LRU, an invalid way first, on a stream of lines that fit, conflict and
// thrash. Then events faster than it takes them: all counted, seen or dropped.
// make -C sim mem-perf
`timescale 1ns/1ps

module tb_mem_perf;
    localparam int SETS = 64;
    localparam int AW = 26;
    logic clk = 0, rst = 1;
    always #5 clk = !clk;

    logic look = 0, hit = 0, we = 0, conv = 0;
    logic [AW-1:4] line = 0, cline = 0;
    logic [4:0] a = 0;
    logic [31:0] q;
    mem_perf #(.SETS(SETS)) dut (.clk(clk), .rst(rst), .l2_look(look), .l2_hit(hit), .l2_we(we),
        .l2_line(line), .l2_wb(1'b0), .l2_stall(1'b0), .conv(conv), .conv_line(cline),
        .vm_noroom(1'b0), .vr_req(1'b0), .sc_go(1'b0), .sc_start(1'b0), .sc_busy(1'b0), .sc_over(1'b0),
        .a(a), .q(q));

    // The reference: most recently used first in each set
    int unsigned r_tag [SETS][2];
    int r_n [SETS];
    int w_hit [2], w_miss [2];

    function automatic void ref_access(input logic [AW-1:4] l, input bit c);
        int s = int'(l) % SETS;
        int unsigned t = int'(l) / SETS;
        bit h = 0;
        for (int i = 0; i < r_n[s]; i++)
            if (r_tag[s][i] == t) begin
                h = 1;
                if (i == 1) begin
                    r_tag[s][1] = r_tag[s][0];
                    r_tag[s][0] = t;
                end
            end
        if (!h) begin
            r_tag[s][1] = r_tag[s][0];
            r_tag[s][0] = t;
            if (r_n[s] < 2)
                r_n[s]++;
        end
        if (h) w_hit[c]++; else w_miss[c]++;
    endfunction

    task automatic ev(input logic [AW-1:4] l, input bit c, input int gap);
        #1;
        if (c) begin conv = 1; cline = l; end
        else begin look = 1; line = l; end
        @(posedge clk);
        #1 conv = 0;
        look = 0;
        repeat (gap) @(posedge clk);
    endtask

    function automatic logic [AW-1:4] pick(input int mode);
        case (mode)
        0: return 22'($urandom % (SETS));                        // fits
        1: return 22'(($urandom % 3) * SETS + $urandom % 4);     // three in a set
        2: return 22'($urandom);                                 // anywhere
        default: return 22'($urandom % (SETS * 3));              // too big by half
        endcase
    endfunction

    int errors = 0;
    task automatic want(input int r, input int v, input string n);
        #1 a = 5'(r);
        repeat (2) @(posedge clk);
        #1;
        $display("  %-12s %0d", n, q);
        if (q != 32'(v)) begin
            $display("    wanted %0d", v);
            errors++;
        end
    endtask

    initial begin
        logic [AW-1:4] l;
        bit c;
        repeat (5) @(posedge clk);
        #1 rst = 0;
        for (int i = 0; i < 60000; i++) begin
            l = pick((i / 5000) % 4);
            c = $urandom % 4 == 0;
            ref_access(l, c);
            ev(l, c, 3 + $urandom % 3);
        end
        repeat (6) @(posedge clk);
        want(8, w_hit[0], "DDR hits");
        want(9, w_miss[0], "DDR misses");
        want(10, w_hit[1], "base hits");
        want(11, w_miss[1], "base misses");
        want(12, 0, "dropped");
        if (w_hit[0] < 1000 || w_miss[0] < 1000 || w_hit[1] < 1000 || w_miss[1] < 1000) begin
            $display("  a poor test: too few of one");
            errors++;
        end
        // Too fast: every event is either seen or dropped
        begin
            int seen0, drop;
            #1 a = 8;
            repeat (2) @(posedge clk);
            #1 seen0 = int'(q);
            a = 9;
            repeat (2) @(posedge clk);
            #1 seen0 += int'(q);
            for (int i = 0; i < 1000; i++)
                ev(pick(2), 0, 0);
            repeat (6) @(posedge clk);
            #1 a = 12;
            repeat (2) @(posedge clk);
            #1 drop = int'(q);
            a = 8;
            repeat (2) @(posedge clk);
            #1 seen0 = int'(q) - seen0;
            a = 9;
            repeat (2) @(posedge clk);
            #1 seen0 += int'(q);
            $display("  flood: %0d seen, %0d dropped", seen0, drop);
            if (seen0 + drop != 1000 || drop == 0)
                errors++;
        end
        if (errors == 0)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end
endmodule
