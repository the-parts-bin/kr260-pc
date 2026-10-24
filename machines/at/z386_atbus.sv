// z386's bus (32-bit, byte enables, bursts, valid/ready with a read response
// strobe; I/O and interrupt acknowledge as flags) onto the AT board's
// normalised 286 bus (24-bit address, 16-bit data with BHE, status, valid
// until READY), as a 386SX would see it: each doubleword is one or two
// 16-bit cycles, by its byte enables (the low half first); a burst is
// doublewords at consecutive addresses. An interrupt acknowledge is one INTA
// cycle (the 386 microcode makes the pair), the vector in the low byte.
//
// z386 has no HOLD: the bridge takes HOLD from the DMA controller and gives
// HLDA between transactions.
//
// z386 counts a write done when the bridge accepts it, a read when its data
// comes back (resp_valid, one per doubleword). The bridge accepts one request
// at a time and finishes it before the next.
`default_nettype none

module z386_atbus (
    input  wire         clk,
    input  wire         rst,

    // z386
    input  wire  [31:2] z_addr,
    input  wire   [3:0] z_be,
    input  wire   [7:0] z_burstcount,
    input  wire  [31:0] z_dout,
    input  wire         z_valid,
    input  wire         z_write,
    input  wire         z_io,
    input  wire         z_inta,
    output logic        z_ready,
    output logic [31:0] z_din,
    output logic        z_resp_valid,

    // The board
    output logic [23:0] address,
    output logic [15:0] data_out,
    output logic        bus_valid,
    output logic        bus_write,
    output logic        bus_bhe_n,
    output logic  [3:0] bus_status,
    input  wire         ready,
    input  wire  [15:0] din,
    input  wire         hold_request,
    output logic        hlda
);
    localparam logic [3:0] ST_INTA = 4'h0, ST_MEMR = 4'h5, ST_MEMW = 4'h6,
                           ST_IOR = 4'h9, ST_IOW = 4'ha;

    typedef enum logic [1:0] { S_IDLE, S_ACCEPT, S_CYCLE, S_NEXT } state_t;
    state_t      st;
    logic [31:2] a;
    logic  [3:0] be;
    logic  [7:0] left;                  // doublewords still to do
    logic [31:0] wdata, rdata;
    logic        wr, io, inta;
    logic        half;                  // the cycle on the high 16 bits

    // A half's byte enables: 01 the even byte, 10 the odd byte, 11 the word
    wire [1:0] lo_be = be[1:0];
    wire [1:0] hi_be = be[3:2];

    // Start the cycle for a half
    task automatic start(input logic h);
        logic [1:0] hbe;
        hbe = h ? hi_be : lo_be;
        half <= h;
        bus_valid <= 1;
        address <= {a[23:2], h, hbe == 2'b10};
        bus_bhe_n <= !hbe[1];
        data_out <= h ? wdata[31:16] : wdata[15:0];
        bus_write <= wr && !inta;
        bus_status <= inta ? ST_INTA : io ? (wr ? ST_IOW : ST_IOR) : (wr ? ST_MEMW : ST_MEMR);
    endtask

    always_ff @(posedge clk) begin
        z_ready <= 0;
        z_resp_valid <= 0;
        if (rst) begin
            st <= S_IDLE;
            bus_valid <= 0;
            hlda <= 0;
        end else
            case (st)
            S_IDLE: begin
                hlda <= hold_request;
                if (!hold_request && !hlda && z_valid) begin
                    // Accept (z386 holds the request until it sees ready)
                    z_ready <= 1;
                    a <= z_addr;
                    be <= z_inta ? 4'b0001 : z_be;
                    left <= z_burstcount == 0 ? 8'd1 : z_burstcount;
                    wdata <= z_dout;
                    wr <= z_write;
                    io <= z_io;
                    inta <= z_inta;
                    rdata <= 0;
                    st <= S_ACCEPT;
                end
            end
            S_ACCEPT: begin
                if (lo_be != 0)
                    start(0);
                else
                    start(1);
                st <= S_CYCLE;
            end
            S_CYCLE:
                if (ready) begin
                    bus_valid <= 0;
                    if (half)
                        rdata[31:16] <= din;
                    else
                        rdata[15:0] <= din;
                    if (!half && hi_be != 0)
                        start(1);
                    else
                        st <= S_NEXT;
                end
            S_NEXT: begin
                // The doubleword is done: its data back, then the next one
                if (!wr || inta) begin
                    z_resp_valid <= 1;
                    z_din <= rdata;
                end
                if (left > 1) begin
                    left <= left - 1'b1;
                    a <= a + 1'b1;
                    be <= 4'hf;
                    st <= S_ACCEPT;
                end else
                    st <= S_IDLE;
            end
            endcase
    end
endmodule

`default_nettype wire
