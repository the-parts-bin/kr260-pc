// z386's microcode ROM (ucode_rom, loaded with $readmemh: the construct
// Vivado mis-synthesised in the exact XT, docs/M2.md) as Vivado synthesises
// it (block RAM) against its RTL (ucode_rom_ref, renamed by the build): every
// address, with random clock enables, every output compared on every clock.
//
//   make -C sim z386-ucode-netlist
`timescale 1ns/1ps

module tb_ucode_diff;
    reg clk = 0;
    always #5 clk = ~clk;

    int errors = 0;
    reg        ce = 0;
    reg [11:0] addr = 0;
    wire [50:0] r_early, r_q, n_early, n_q;
    wire  [5:0] r_src, r_alu, n_src, n_alu;
    wire  [6:0] r_op, n_op;

    ucode_rom_ref r (.clk(clk), .ce(ce), .addr(addr), .q_early(r_early), .q(r_q),
        .q_shift_source(r_src), .q_shift_alu_src(r_alu), .q_shift_aluop(r_op));
    ucode_rom n (.clk(clk), .ce(ce), .addr(addr), .q_early(n_early), .q(n_q),
        .q_shift_source(n_src), .q_shift_alu_src(n_alu), .q_shift_aluop(n_op));

    task automatic check(string what, logic [63:0] a, logic [63:0] b);
        if (a !== b) begin
            errors++;
            if (errors <= 20)
                $display("addr %03x: %s differs: RTL %0h, netlist %0h", addr, what, a, b);
        end
    endtask

    initial begin
        // Past the block RAMs' global reset (glbl), then every address twice:
        // in order, then in random order with random clock enables
        repeat (20) @(negedge clk);
        for (int pass = 0; pass < 2; pass++)
            for (int i = 0; i < 2560 * (pass + 1); i++) begin
                @(negedge clk);
                ce = pass == 0 || $urandom % 4 != 0;
                addr = pass == 0 ? 12'(i) : 12'($urandom % 2560);
                @(posedge clk);
                @(negedge clk);
                ce = 1;
                check("q_early", 64'(r_early), 64'(n_early));
                @(posedge clk);
                @(negedge clk);
                check("q", 64'(r_q), 64'(n_q));
                check("q_shift_source", 64'(r_src), 64'(n_src));
                check("q_shift_alu_src", 64'(r_alu), 64'(n_alu));
                check("q_shift_aluop", 64'(r_op), 64'(n_op));
            end
        $display("%0d differences", errors);
        if (errors == 0) $display("UCODEDIFF PASS"); else $display("UCODEDIFF FAIL");
        $finish;
    end
endmodule
