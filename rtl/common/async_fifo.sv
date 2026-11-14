// Asynchronous FIFO with Gray-coded pointers. First-word fall-through on the
// read side: rd_data is valid whenever !rd_empty, rd_en takes it. wr_count
// is the fill level seen from the write side (it may lag reads by a few
// cycles, so it never under-reports). SYNC_READ = 1 registers rd_data (a
// block RAM's read): it follows a take a clock later, for slow readers.
`default_nettype none

module async_fifo #(
    parameter int W = 8,
    parameter int DEPTH_LOG2 = 4,
    parameter bit SYNC_READ = 0
) (
    input  wire          wr_clk,
    input  wire          wr_rst,
    input  wire          wr_en,
    input  wire  [W-1:0] wr_data,
    output logic         wr_full,
    output logic   [DEPTH_LOG2:0] wr_count,

    input  wire          rd_clk,
    input  wire          rd_rst,
    input  wire          rd_en,
    output logic [W-1:0] rd_data,
    output logic         rd_empty
);
    localparam int N = DEPTH_LOG2;

    logic [W-1:0] mem [0:(1 << N) - 1];

    function automatic logic [N:0] bin2gray(logic [N:0] b);
        return b ^ (b >> 1);
    endfunction

    logic [N:0] wptr = 0, wgray = 0;       // write side
    logic [N:0] rptr = 0, rgray = 0;       // read side

    // Write side
    logic [N:0] rgray_w;
    cdc_sync #(.W(N + 1)) rsync (.clk(wr_clk), .d(rgray), .q(rgray_w));

    function automatic logic [N:0] gray2bin(logic [N:0] g);
        for (int i = N - 1; i >= 0; i--)
            g[i] = g[i] ^ g[i + 1];
        return g;
    endfunction

    wire [N:0] wptr_next = wptr + 1'b1;
    assign wr_full = wgray == {~rgray_w[N:N-1], rgray_w[N-2:0]};
    assign wr_count = wptr - gray2bin(rgray_w);

    always_ff @(posedge wr_clk) begin
        if (wr_en && !wr_full) begin
            mem[wptr[N-1:0]] <= wr_data;
            wptr <= wptr_next;
            wgray <= bin2gray(wptr_next);
        end
        if (wr_rst) begin
            wptr <= 0;
            wgray <= 0;
        end
    end

    // Read side
    logic [N:0] wgray_r;
    cdc_sync #(.W(N + 1)) wsync (.clk(rd_clk), .d(wgray), .q(wgray_r));

    wire [N:0] rptr_next = rptr + 1'b1;
    assign rd_empty = rgray == wgray_r;
    generate
        if (SYNC_READ) begin : g_sync
            always_ff @(posedge rd_clk)
                rd_data <= mem[rptr[N-1:0]];
        end else begin : g_async
            assign rd_data = mem[rptr[N-1:0]];
        end
    endgenerate

    always_ff @(posedge rd_clk) begin
        if (rd_en && !rd_empty) begin
            rptr <= rptr_next;
            rgray <= bin2gray(rptr_next);
        end
        if (rd_rst) begin
            rptr <= 0;
            rgray <= 0;
        end
    end
endmodule

`default_nettype wire
