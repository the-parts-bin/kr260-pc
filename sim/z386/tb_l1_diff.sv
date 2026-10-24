// Differential test of our z386 L1 caches (rtl/cpu/z386: the arrays written
// from their own blocks, for Vivado) against upstream's (cache/z386, renamed
// l1_cache_ref / l1_icache_ref by the build): the same random traffic into
// both, every output compared on every clock. Small caches (SET_BITS=3) on a
// few pages, so hits, misses, evictions and write merges are frequent;
// random memory stalls and busy; random snoops (and store patches into the
// instruction cache).
//
//   make -C sim z386-l1diff [L1DIFF_CYCLES=2000000]
`timescale 1ns/1ns

// A memory behind one cache: bursts of reads, single writes; it accepts a
// request when not stalled (the stall pattern is shared, so both caches see
// the same timing)
module l1diff_mem (
    input             clk,
    input             stall,
    input      [31:0] mem_addr,
    input      [31:0] mem_din,
    input       [3:0] mem_be,
    input       [7:0] mem_burstcount,
    input             mem_valid,
    input             mem_write,
    output reg [31:0] mem_dout,
    output reg        mem_ready,
    output reg        mem_resp_valid
);
    reg [7:0]  mem [0:16383];
    reg [31:0] rd_addr;
    reg [7:0]  rd_left;

    initial begin
        for (int i = 0; i < 16384; i++)
            mem[i] = 8'(i * 37 + (i >> 8));
        rd_left = 0;
        mem_ready = 0;
        mem_resp_valid = 0;
        mem_dout = 0;
    end

    wire [13:0] a = mem_addr[13:0];
    always @(posedge clk) begin
        mem_ready <= 1'b0;
        mem_resp_valid <= 1'b0;
        if (rd_left != 0 && !stall) begin
            mem_resp_valid <= 1'b1;
            mem_dout <= {mem[rd_addr[13:0] + 3], mem[rd_addr[13:0] + 2],
                         mem[rd_addr[13:0] + 1], mem[rd_addr[13:0]]};
            rd_addr <= rd_addr + 32'd4;
            rd_left <= rd_left - 8'd1;
        end
        if (mem_valid && !mem_ready && rd_left == 0 && !stall) begin
            mem_ready <= 1'b1;
            if (mem_write) begin
                if (mem_be[0]) mem[a + 0] <= mem_din[7:0];
                if (mem_be[1]) mem[a + 1] <= mem_din[15:8];
                if (mem_be[2]) mem[a + 2] <= mem_din[23:16];
                if (mem_be[3]) mem[a + 3] <= mem_din[31:24];
            end else begin
                rd_addr <= mem_addr;
                rd_left <= mem_burstcount == 0 ? 8'd1 : mem_burstcount;
            end
        end
    end
endmodule

module tb_l1_diff;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;

    longint cycles = 2000000;
    int     errors = 0;
    longint reads = 0, writes = 0, fetches = 0;

    // The stimulus, shared
    reg  [31:0] d_addr, d_din, i_addr, snoop_addr, snoop_data;
    reg   [3:0] d_be, snoop_be;
    reg         d_valid, d_write, i_valid, snoop_valid, snoop_patch;
    reg         d_stall, i_stall, d_busy, i_busy;

    // A random word address within the memory model: in alternating phases of
    // 4096 clocks, anywhere on four pages, or on a few lines of two pages
    // (back-to-back accesses to one word, which reach the array forwarding)
    function automatic [31:0] rand_addr();
        if ($time / 40960 % 2 == 0)
            rand_addr = {18'd0, 2'($urandom), 8'($urandom >> 4), 4'($urandom) & 4'b1100};
        else
            rand_addr = {18'd0, 1'b0, 1'($urandom), 2'b0, 4'($urandom >> 4), 2'($urandom), 2'b00};
    endfunction

    // ---- data cache: reference and ours
    wire [31:0] dr_dout, dm_dout, dr_maddr, dm_maddr, dr_mdin, dm_mdin, dr_mdout, dm_mdout;
    wire  [3:0] dr_mbe, dm_mbe;
    wire  [7:0] dr_mburst, dm_mburst;
    wire        dr_ready, dm_ready, dr_resp, dm_resp, dr_mvalid, dm_mvalid, dr_mwrite, dm_mwrite;
    wire        dr_mready, dm_mready, dr_mresp, dm_mresp;

    l1_cache_ref #(.SET_BITS(3)) dref (
        .clk(clk), .reset(reset), .cpu_addr(d_addr), .cpu_din(d_din), .cpu_dout(dr_dout),
        .cpu_be(d_be), .cpu_valid(d_valid), .cpu_write(d_write), .cpu_ready(dr_ready),
        .cpu_resp_valid(dr_resp), .mem_addr(dr_maddr), .mem_din(dr_mdin), .mem_dout(dr_mdout),
        .mem_be(dr_mbe), .mem_burstcount(dr_mburst), .mem_busy(d_busy), .mem_valid(dr_mvalid),
        .mem_write(dr_mwrite), .mem_ready(dr_mready), .mem_resp_valid(dr_mresp),
        .snoop_addr(snoop_addr), .snoop_valid(snoop_valid && !snoop_patch), .cache_enable(1'b1)
    );
    l1_cache #(.SET_BITS(3)) dmod (
        .clk(clk), .reset(reset), .cpu_addr(d_addr), .cpu_din(d_din), .cpu_dout(dm_dout),
        .cpu_be(d_be), .cpu_valid(d_valid), .cpu_write(d_write), .cpu_ready(dm_ready),
        .cpu_resp_valid(dm_resp), .mem_addr(dm_maddr), .mem_din(dm_mdin), .mem_dout(dm_mdout),
        .mem_be(dm_mbe), .mem_burstcount(dm_mburst), .mem_busy(d_busy), .mem_valid(dm_mvalid),
        .mem_write(dm_mwrite), .mem_ready(dm_mready), .mem_resp_valid(dm_mresp),
        .snoop_addr(snoop_addr), .snoop_valid(snoop_valid && !snoop_patch), .cache_enable(1'b1)
    );
    l1diff_mem dr_mem (.clk(clk), .stall(d_stall), .mem_addr(dr_maddr), .mem_din(dr_mdin),
        .mem_be(dr_mbe), .mem_burstcount(dr_mburst), .mem_valid(dr_mvalid), .mem_write(dr_mwrite),
        .mem_dout(dr_mdout), .mem_ready(dr_mready), .mem_resp_valid(dr_mresp));
    l1diff_mem dm_mem (.clk(clk), .stall(d_stall), .mem_addr(dm_maddr), .mem_din(dm_mdin),
        .mem_be(dm_mbe), .mem_burstcount(dm_mburst), .mem_valid(dm_mvalid), .mem_write(dm_mwrite),
        .mem_dout(dm_mdout), .mem_ready(dm_mready), .mem_resp_valid(dm_mresp));

    // ---- instruction cache: reference and ours
    wire [127:0] ir_line, im_line;
    wire  [31:0] ir_maddr, im_maddr, ir_mdout, im_mdout;
    wire   [3:0] ir_mbe, im_mbe;
    wire   [7:0] ir_mburst, im_mburst;
    wire         ir_ready, im_ready, ir_resp, im_resp, ir_mvalid, im_mvalid;
    wire         ir_mready, im_mready, ir_mresp, im_mresp;

    l1_icache_ref #(.SET_BITS(3)) iref (
        .clk(clk), .reset(reset), .cpu_addr(i_addr), .cpu_line(ir_line), .cpu_valid(i_valid),
        .cpu_ready(ir_ready), .cpu_resp_valid(ir_resp), .mem_addr(ir_maddr), .mem_dout(ir_mdout),
        .mem_be(ir_mbe), .mem_burstcount(ir_mburst), .mem_busy(i_busy), .mem_valid(ir_mvalid),
        .mem_ready(ir_mready), .mem_resp_valid(ir_mresp), .snoop_addr(snoop_addr),
        .snoop_data(snoop_data), .snoop_be(snoop_be), .snoop_patch(snoop_patch),
        .snoop_valid(snoop_valid), .cache_enable(1'b1)
    );
    l1_icache #(.SET_BITS(3)) imod (
        .clk(clk), .reset(reset), .cpu_addr(i_addr), .cpu_line(im_line), .cpu_valid(i_valid),
        .cpu_ready(im_ready), .cpu_resp_valid(im_resp), .mem_addr(im_maddr), .mem_dout(im_mdout),
        .mem_be(im_mbe), .mem_burstcount(im_mburst), .mem_busy(i_busy), .mem_valid(im_mvalid),
        .mem_ready(im_mready), .mem_resp_valid(im_mresp), .snoop_addr(snoop_addr),
        .snoop_data(snoop_data), .snoop_be(snoop_be), .snoop_patch(snoop_patch),
        .snoop_valid(snoop_valid), .cache_enable(1'b1)
    );
    l1diff_mem ir_mem (.clk(clk), .stall(i_stall), .mem_addr(ir_maddr), .mem_din(32'd0),
        .mem_be(ir_mbe), .mem_burstcount(ir_mburst), .mem_valid(ir_mvalid), .mem_write(1'b0),
        .mem_dout(ir_mdout), .mem_ready(ir_mready), .mem_resp_valid(ir_mresp));
    l1diff_mem im_mem (.clk(clk), .stall(i_stall), .mem_addr(im_maddr), .mem_din(32'd0),
        .mem_be(im_mbe), .mem_burstcount(im_mburst), .mem_valid(im_mvalid), .mem_write(1'b0),
        .mem_dout(im_mdout), .mem_ready(im_mready), .mem_resp_valid(im_mresp));

    // ---- compare every output after every clock
    task automatic check(string what, logic [127:0] r, logic [127:0] m);
        if (r !== m) begin
            errors++;
            if (errors <= 20)
                $display("%0t: %s differs: reference %0h, ours %0h", $time, what, r, m);
        end
    endtask

    always @(negedge clk) if (!reset) begin
        check("dcache cpu_ready", 128'(dr_ready), 128'(dm_ready));
        check("dcache cpu_resp_valid", 128'(dr_resp), 128'(dm_resp));
        if (dr_resp) check("dcache cpu_dout", 128'(dr_dout), 128'(dm_dout));
        check("dcache mem_valid", 128'(dr_mvalid), 128'(dm_mvalid));
        if (dr_mvalid) begin
            check("dcache mem_addr", 128'(dr_maddr), 128'(dm_maddr));
            check("dcache mem_write", 128'(dr_mwrite), 128'(dm_mwrite));
            check("dcache mem_be", 128'(dr_mbe), 128'(dm_mbe));
            check("dcache mem_burstcount", 128'(dr_mburst), 128'(dm_mburst));
            if (dr_mwrite) check("dcache mem_din", 128'(dr_mdin), 128'(dm_mdin));
        end
        check("icache cpu_ready", 128'(ir_ready), 128'(im_ready));
        check("icache cpu_resp_valid", 128'(ir_resp), 128'(im_resp));
        if (ir_resp) check("icache cpu_line", ir_line, im_line);
        check("icache mem_valid", 128'(ir_mvalid), 128'(im_mvalid));
        if (ir_mvalid) begin
            check("icache mem_addr", 128'(ir_maddr), 128'(im_maddr));
            check("icache mem_burstcount", 128'(ir_mburst), 128'(im_mburst));
        end

        // The next stimulus: requests only when the reference is ready
        d_valid = dr_ready && $urandom % 3 != 0;
        d_write = $urandom % 3 == 0;
        d_addr = rand_addr();
        d_be = d_write ? 4'($urandom) | 4'b0001 << ($urandom % 4) : 4'hf;
        d_din = $urandom;
        i_valid = ir_ready && $urandom % 3 != 0;
        i_addr = rand_addr();
        snoop_valid = $urandom % 40 == 0;
        snoop_patch = $urandom % 2 == 0;
        snoop_addr = rand_addr();
        snoop_data = $urandom;
        snoop_be = 4'($urandom);
        d_stall = $urandom % 4 == 0;
        i_stall = $urandom % 4 == 0;
        d_busy = $urandom % 8 == 0;
        i_busy = $urandom % 8 == 0;
        reads += d_valid && !d_write;
        writes += d_valid && d_write;
        fetches += i_valid;
    end

    initial begin
        void'($value$plusargs("cycles=%d", cycles));
        {d_valid, d_write, i_valid, snoop_valid, snoop_patch} = 0;
        {d_stall, i_stall, d_busy, i_busy} = 0;
        {d_addr, d_din, i_addr, snoop_addr, snoop_data, d_be, snoop_be} = 0;
        repeat (20) @(posedge clk);
        reset = 0;
        // The caches clear their tags after reset
        repeat (cycles) @(posedge clk);
        $display("%0d cycles: %0d reads, %0d writes, %0d fetches; %0d differences",
                 cycles, reads, writes, fetches, errors);
        if (errors == 0) $display("L1DIFF PASS"); else $display("L1DIFF FAIL");
        $finish;
    end
endmodule
