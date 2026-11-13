// x87_p5_pipe (z486, the P5 x87's arithmetic pipe) against x87_executor's
// FAST path, bit for bit: random normal operands, add/subtract/multiply,
// every precision and rounding mode; the executor one operation at a time,
// the pipe fed back to back with random gaps. make -C sim x87p5-pipe
`timescale 1ns/1ns
module tb_x87_p5_pipe
    import x87_pkg::*, x87_ucode_pkg::*;
;
    localparam int N = 200000;

    logic clk = 0, reset = 1;
    always #5 clk = ~clk;

    // the reference
    logic         r_start;
    x87_exec_op_t r_op;
    x87_reg_t     r_a, r_b;
    logic   [1:0] r_pc, r_rc;
    logic         r_busy, r_done, r_inexact, r_rup;
    logic   [2:0] r_commit;
    x87_reg_t     r_result;
    x87_executor #(.FAST(1)) ref_exec (
        .clk(clk), .reset(reset), .start(r_start), .exec_op(r_op), .integer_size(2'd0),
        .precision_control(r_pc), .rounding_mode(r_rc), .quiet_compare(1'b0),
        .trans_cosine(1'b0), .trans_atan2(1'b0), .operand(r_a), .operand_b(r_b),
        .transfer_in(64'h0), .busy(r_busy), .done(r_done), .commit_action(r_commit),
        .result(r_result), .transfer_out(), .invalid(), .inexact(r_inexact),
        .divide_by_zero(), .overflow(), .underflow(), .denormal_operand(),
        .range_incomplete(), .rounded_up(r_rup), .compare_unordered(),
        .compare_less(), .compare_equal(), .debug_uaddr());

    // the pipe
    logic         p_go, p_valid, p_inexact, p_rup;
    logic   [1:0] p_op, p_pc, p_rc;
    x87_reg_t     p_a, p_b, p_result;
    logic  [17:0] p_tag_in, p_tag_out;
    x87_p5_pipe #(.TW(18)) dut (
        .clk(clk), .reset(reset), .go(p_go), .op(p_op), .a(p_a), .b(p_b),
        .precision_control(p_pc), .rounding_mode(p_rc), .tag_in(p_tag_in),
        .valid(p_valid), .tag_out(p_tag_out), .result(p_result),
        .inexact(p_inexact), .rounded_up(p_rup));

    typedef struct packed {
        logic [1:0] op, pc, rc;
        x87_reg_t   a, b;
    } case_t;
    typedef struct packed {
        x87_reg_t result;
        logic     inexact, rup;
    } out_t;
    case_t cases [N];
    out_t  expect_out [N];

    function automatic x87_reg_t rnd_normal(input int unsigned exp_base);
        x87_reg_t v;
        v = '0;
        v.class_id = X87_NORMAL;
        v.sign = $urandom & 1;
        v.exp = 15'(exp_base + ($urandom % 80) - 40);
        v.sig = {1'b1, 20'($urandom), 32'($urandom)};
        v.guard_bit = $urandom & 1;
        v.round_bit = $urandom & 1;
        v.sticky_bit = $urandom & 1;
        return v;
    endfunction

    int errors = 0, got = 0;
    initial begin
        r_start = 0; p_go = 0;
        repeat (4) @(posedge clk);
        reset = 0;
        repeat (40) @(posedge clk);         // (the executor's reset sweep)
        // the cases, and the reference's answers one at a time
        for (int i = 0; i < N; i++) begin
            int unsigned base;
            base = ($urandom % 4 == 0) ? 15'h3fff + ($urandom % 2000) - 1000 : 15'h3fff;
            cases[i].op = 2'($urandom % 3);
            cases[i].pc = ($urandom % 4 == 1) ? 2'b10 : 2'($urandom % 4);
            cases[i].rc = 2'($urandom % 4);
            cases[i].a = rnd_normal(base);
            cases[i].b = rnd_normal(base);
            if ($urandom % 10 == 0) cases[i].a = x87_zero($urandom & 1);   // zeros
            if ($urandom % 10 == 0) cases[i].b = x87_zero($urandom & 1);
            if ($urandom % 8 == 0) begin       // equal exponents, near cancellation
                cases[i].b.exp = cases[i].a.exp;
                cases[i].b.sig = cases[i].a.sig ^ 53'(1 << ($urandom % 8));
            end
            @(negedge clk);
            r_op = (cases[i].op == 0) ? X87_ARITH_ADD : (cases[i].op == 1) ? X87_ARITH_SUB : X87_ARITH_MUL;
            r_a = cases[i].a; r_b = cases[i].b; r_pc = cases[i].pc; r_rc = cases[i].rc;
            r_start = 1;
            @(negedge clk);
            r_start = 0;
            while (!r_done) @(negedge clk);
            expect_out[i].result = r_result;
            expect_out[i].inexact = r_inexact;
            expect_out[i].rup = r_rup;
        end
        // the pipe, back to back with random gaps
        for (int i = 0; i < N; ) begin
            @(negedge clk);
            if ($urandom % 4 != 0) begin
                p_go = 1;
                p_op = cases[i].op; p_a = cases[i].a; p_b = cases[i].b;
                p_pc = cases[i].pc; p_rc = cases[i].rc; p_tag_in = 18'(i);
                i++;
            end else begin
                p_go = 0;
                p_a = '0; p_b = '0;             // garbage between operations
            end
        end
        @(negedge clk);
        p_go = 0;
        repeat (10) @(negedge clk);
        $display("%0d cases, %0d results, %0d differences", N, got, errors);
        if (errors == 0 && got == N) $display("X87 P5 PIPE PASS");
        else $display("X87 P5 PIPE FAIL");
        $finish;
    end

    always @(posedge clk)
        if (!reset && p_valid) begin
            int i;
            i = int'(p_tag_out);
            if (i != got) begin
                $display("out of order: tag %0d, expected %0d", i, got);
                errors++;
            end
            if (p_result !== expect_out[i].result || p_inexact !== expect_out[i].inexact ||
                p_rup !== expect_out[i].rup) begin
                if (errors < 10)
                    $display("case %0d op %0d pc %0d rc %0d: pipe %h i%0d u%0d, ref %h i%0d u%0d", i,
                             cases[i].op, cases[i].pc, cases[i].rc, p_result, p_inexact, p_rup,
                             expect_out[i].result, expect_out[i].inexact, expect_out[i].rup);
                errors++;
            end
            got++;
        end
endmodule
