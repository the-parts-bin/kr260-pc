// z386's decoder as Vivado synthesises it against its RTL (decoder_ref, renamed
// by the build): its PLA entry ROM is loaded with $readmemh, the construct
// Vivado mis-synthesised in the exact XT (docs/M2.md). The same random
// instruction stream into both, every output compared on every clock.
//
//   make -C sim z386-decoder-netlist [DECDIFF_CYCLES=2000000]
`timescale 1ns/1ns

module tb_decoder_diff;
    import z386_pkg::*;

    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0;

    longint cycles = 2000000;
    int     errors = 0;
    longint pops = 0;

    reg [31:0] q_window = 0, q_window_next = 0;
    reg  [5:0] pf_count = 0;
    reg        D = 0, pe_enable = 0, q_flush = 0, i_pop = 0;

    wire [2:0] r_pop, n_pop;
    dec_entry_t r_bus, n_bus;
    wire r_empty, n_empty, r_jmp, n_jmp;

    decoder_ref r (
        .clk(clk), .reset_n(reset_n), .q_window(q_window), .q_window_next(q_window_next),
        .pf_count(pf_count), .pf_empty(pf_count == 0), .q_pop_bytes(r_pop), .D(D),
        .pe_enable(pe_enable), .q_flush(q_flush), .i_pop(i_pop), .i_bus(r_bus),
        .decq_empty(r_empty), .decq_has_jmp_call(r_jmp)
    );
    decoder n (
        .clk(clk), .reset_n(reset_n), .q_window(q_window), .q_window_next(q_window_next),
        .pf_count(pf_count), .pf_empty(pf_count == 0), .q_pop_bytes(n_pop), .D(D),
        .pe_enable(pe_enable), .q_flush(q_flush), .i_pop(i_pop), .i_bus(n_bus),
        .decq_empty(n_empty), .decq_has_jmp_call(n_jmp)
    );

    task automatic check(string what, logic [255:0] a, logic [255:0] b);
        if (a !== b) begin
            errors++;
            if (errors <= 20)
                $display("%0t: %s differs: RTL %0h, netlist %0h", $time, what, a, b);
        end
    endtask

    // A random instruction byte, weighted to prefixes and 0F now and then
    function automatic [7:0] rand_byte();
        case ($urandom % 16)
            0: rand_byte = 8'h0f;
            1: rand_byte = 8'h66;
            2: rand_byte = 8'h67;
            3: rand_byte = 8'hf3;
            default: rand_byte = 8'($urandom);
        endcase
    endfunction

    always @(negedge clk) if (reset_n) begin
        check("q_pop_bytes", 256'(r_pop), 256'(n_pop));
        check("decq_empty", 256'(r_empty), 256'(n_empty));
        check("decq_has_jmp_call", 256'(r_jmp), 256'(n_jmp));
        if (!r_empty)
            check("i_bus", 256'(r_bus), 256'(n_bus));

        // The queue: the window moves on by what the decoder pops
        q_window = q_window_next;
        q_window_next = {rand_byte(), rand_byte(), rand_byte(), rand_byte()};
        pf_count = $urandom % 8 == 0 ? 6'($urandom % 4) : 6'(4 + $urandom % 13);
        i_pop = !r_empty && $urandom % 2 == 0;
        q_flush = $urandom % 64 == 0;
        if ($urandom % 4096 == 0) D = !D;
        if ($urandom % 4096 == 0) pe_enable = !pe_enable;
        pops += i_pop;
    end

    initial begin
        void'($value$plusargs("cycles=%d", cycles));
        repeat (10) @(posedge clk);
        reset_n = 1;
        repeat (cycles) @(posedge clk);
        $display("%0d cycles: %0d instructions; %0d differences", cycles, pops, errors);
        if (errors == 0) $display("DECDIFF PASS"); else $display("DECDIFF FAIL");
        $finish;
    end
endmodule
