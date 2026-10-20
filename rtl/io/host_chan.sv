// Byte channel between the host (Linux, through the shell registers) and a
// device in the machine, e.g. keyboard scancodes in and keyboard commands
// out, or mouse packets. One asynchronous FIFO per direction.
`default_nettype none

module host_chan #(
    parameter int DEPTH_LOG2 = 4
) (
    // Host side (shell register clock)
    input  wire        clk,
    input  wire        rst,
    input  wire        in_push,         // host -> machine
    input  wire  [7:0] in_data,
    output logic [DEPTH_LOG2:0] in_free,
    input  wire        out_pop,         // machine -> host
    output logic       out_valid,
    output logic [7:0] out_data,

    // Machine side
    input  wire        m_clk,
    input  wire        m_rst,
    output logic       m_in_valid,
    output logic [7:0] m_in_data,
    input  wire        m_in_ready,      // takes m_in_data
    input  wire        m_out_valid,     // pushes m_out_data
    input  wire  [7:0] m_out_data,
    output logic       m_out_ready      // room for a byte
);
    logic [DEPTH_LOG2:0] in_count;
    logic in_empty, out_full, out_empty;

    async_fifo #(.W(8), .DEPTH_LOG2(DEPTH_LOG2)) in_fifo (
        .wr_clk(clk), .wr_rst(rst), .wr_en(in_push), .wr_data(in_data),
        .wr_full(), .wr_count(in_count),
        .rd_clk(m_clk), .rd_rst(m_rst), .rd_en(m_in_ready), .rd_data(m_in_data),
        .rd_empty(in_empty)
    );
    assign in_free = (DEPTH_LOG2 + 1)'(1 << DEPTH_LOG2) - in_count;
    assign m_in_valid = !in_empty;

    async_fifo #(.W(8), .DEPTH_LOG2(DEPTH_LOG2)) out_fifo (
        .wr_clk(m_clk), .wr_rst(m_rst), .wr_en(m_out_valid), .wr_data(m_out_data),
        .wr_full(out_full), .wr_count(),
        .rd_clk(clk), .rd_rst(rst), .rd_en(out_pop), .rd_data(out_data),
        .rd_empty(out_empty)
    );
    assign m_out_ready = !out_full;
    assign out_valid = !out_empty;
endmodule

`default_nettype wire
