// A memory behind an AXI4 slave port for simulation (the PS's DDR as
// rtl/mem/ddr_port.sv uses it): 128-bit single beats, a read answered
// LATENCY clocks after its address, a write's response LATENCY clocks after
// its data. Addresses wrap at BYTES. POSTED: writes are taken as they come,
// each answered LATENCY clocks later, in order, several at a time.
`default_nettype none

module axi_mem #(
    parameter int BYTES = 16 << 20,
    parameter int LATENCY = 12,             // about 200 ns at 57 MHz
    parameter bit POSTED = 0
) (
    input  wire           clk,
    input  wire           rst,
    input  wire    [39:0] awaddr,
    input  wire           awvalid,
    output logic          awready,
    input  wire   [127:0] wdata,
    input  wire    [15:0] wstrb,
    input  wire           wvalid,
    output logic          wready,
    output logic          bvalid,
    input  wire           bready,
    input  wire    [39:0] araddr,
    input  wire           arvalid,
    output logic          arready,
    output logic  [127:0] rdata,
    output logic          rvalid,
    input  wire           rready
);
    localparam int LINES = BYTES / 16;
    logic [127:0] mem [LINES];

    logic        aw_got, w_got;
    logic [39:0] wa;
    logic [127:0] wd;
    logic  [15:0] ws;
    int          wcnt, rcnt;
    logic [39:0] ra;
    logic        r_busy;

    logic        p_room;
    logic        s_bvalid, p_bvalid;
    assign awready = POSTED ? p_room : !aw_got && !s_bvalid;
    assign wready = POSTED ? p_room : !w_got && !s_bvalid;
    assign bvalid = POSTED ? p_bvalid : s_bvalid;
    assign arready = !r_busy;

    always_ff @(posedge clk) begin
        if (rst) begin
            aw_got <= 0;
            w_got <= 0;
            s_bvalid <= 0;
            rvalid <= 0;
            r_busy <= 0;
        end else begin
            if (!POSTED && awvalid && awready) begin
                aw_got <= 1;
                wa <= awaddr;
            end
            if (!POSTED && wvalid && wready) begin
                w_got <= 1;
                wd <= wdata;
                ws <= wstrb;
                wcnt <= LATENCY;
            end
            if (aw_got && w_got && !s_bvalid) begin
                if (wcnt > 0)
                    wcnt <= wcnt - 1;
                else begin
                    for (int i = 0; i < 16; i++)
                        if (ws[i])
                            mem[wa[$clog2(BYTES)-1:4]][8*i +: 8] <= wd[8*i +: 8];
                    s_bvalid <= 1;
                end
            end
            if (s_bvalid && bready) begin
                s_bvalid <= 0;
                aw_got <= 0;
                w_got <= 0;
            end

            if (arvalid && arready) begin
                r_busy <= 1;
                ra <= araddr;
                rcnt <= LATENCY;
            end
            if (r_busy && !rvalid) begin
                if (rcnt > 0)
                    rcnt <= rcnt - 1;
                else begin
                    rdata <= mem[ra[$clog2(BYTES)-1:4]];
                    rvalid <= 1;
                end
            end
            if (rvalid && rready) begin
                rvalid <= 0;
                r_busy <= 0;
            end
        end
    end

    // POSTED: addresses and data matched up as they come, then the answers
    // (rings, not queues: the simulation's snapshots can't hold those)
    logic  [39:0] p_a [16];
    logic [143:0] p_d [16];
    longint       p_b [32];
    logic   [4:0] a_in = 0, a_out = 0, d_in = 0, d_out = 0;
    logic   [5:0] b_in = 0, b_out = 0;
    longint       now = 0;
    if (POSTED) begin : g_posted
        always_ff @(posedge clk)
            if (rst) begin
                p_room <= 0;
                p_bvalid <= 0;
            end else begin
                logic [4:0] ai, di, ao, dq;
                logic [5:0] bi, bo;
                ai = a_in;
                di = d_in;
                ao = a_out;
                dq = d_out;
                bi = b_in;
                bo = b_out;
                now <= now + 1;
                if (awvalid && awready) begin
                    p_a[ai[3:0]] = awaddr;
                    ai++;
                end
                if (wvalid && wready) begin
                    p_d[di[3:0]] = {wstrb, wdata};
                    di++;
                end
                while (ao != ai && dq != di) begin
                    logic  [39:0] a;
                    logic [143:0] d;
                    a = p_a[ao[3:0]];
                    d = p_d[dq[3:0]];
                    ao++;
                    dq++;
                    for (int i = 0; i < 16; i++)
                        if (d[128 + i])
                            mem[a[$clog2(BYTES)-1:4]][8*i +: 8] = d[8*i +: 8];
                    p_b[bi[4:0]] = now + LATENCY;
                    bi++;
                end
                p_room <= 5'(ai - ao) < 8 && 5'(di - dq) < 8 && 6'(bi - bo) < 24;
                if (p_bvalid && bready)
                    p_bvalid <= 0;
                else if (!p_bvalid && bo != bi && p_b[bo[4:0]] <= now) begin
                    bo++;
                    p_bvalid <= 1;
                end
                a_in <= ai;
                d_in <= di;
                a_out <= ao;
                d_out <= dq;
                b_in <= bi;
                b_out <= bo;
            end
    end else begin : g_single
        assign p_room = 0;
        assign p_bvalid = 0;
    end
endmodule

`default_nettype wire
