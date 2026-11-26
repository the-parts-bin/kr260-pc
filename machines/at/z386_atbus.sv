// z386's bus (32-bit, byte enables, bursts, valid/ready with a read response
// strobe; I/O and interrupt acknowledge as flags) onto the AT board's
// normalised 286 bus (32-bit address, of which the AT board decodes 24;
// 16-bit data with BHE, status, valid until READY), as a 386SX would see
// it: each doubleword is one or two 16-bit cycles, by its byte enables
// (the low half first); a burst is doublewords at consecutive addresses.
// An interrupt acknowledge is one INTA cycle (the 386 microcode makes the
// pair), the vector in the low byte.
//
// z386 has no HOLD: the bridge takes HOLD from the DMA controller and gives
// HLDA between transactions.
//
// z386 counts a write done when the bridge accepts it, a read when its data
// comes back (resp_valid, one per doubleword). The bridge accepts one request
// at a time and finishes it before the next.
//
// With WIDE, a memory doubleword is also offered whole (bus_wide, bus_be,
// data_out32; bus_next: a burst's later doubleword) alongside its first
// half's cycle: the board may answer it at once (wide_ack with ready, the
// read in din32), as a 386DX or 486 board's own memory does on the local
// bus; if it does not (an 8- or 16-bit card's memory, a ROM), the halves go
// as 16-bit cycles as before.
//
// With LINE, a cache-line read (a burst of four) also offers the whole line
// (bus_line, on its first doubleword): the board may answer it at once
// (line_ack with wide_ack and ready, the line in din128), and the CPU gets its
// four doublewords on the next four clocks (S_BEATS: the CPU's own burst
// response, so its whole-line path stays unused); if it does not, the
// doublewords follow as before.
`default_nettype none

module z386_atbus #(
    parameter bit WIDE = 0,
    parameter bit LINE = 0
) (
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
    output logic [31:0] address,
    output logic [15:0] data_out,
    output logic        bus_valid,
    output logic        bus_write,
    output logic        bus_bhe_n,
    output logic  [3:0] bus_status,
    input  wire         ready,
    input  wire  [15:0] din,
    input  wire         hold_request,
    output logic        hlda,

    // The whole doubleword (WIDE)
    output logic        bus_wide,
    output logic  [3:0] bus_be,
    output logic [31:0] data_out32,
    output logic        bus_next,
    input  wire         wide_ack,
    input  wire  [31:0] din32,
    // The whole line (LINE)
    output logic        bus_line,
    input  wire         line_ack,
    input  wire [127:0] din128
);
    localparam logic [3:0] ST_INTA = 4'h0, ST_MEMR = 4'h5, ST_MEMW = 4'h6,
                           ST_IOR = 4'h9, ST_IOW = 4'ha;

    typedef enum logic [2:0] { S_IDLE, S_ACCEPT, S_CYCLE, S_NEXT, S_BEATS } state_t;
    state_t      st;
    logic [127:0] line_q;               // the line (LINE), its doublewords out in turn
    logic  [1:0] beat;
    logic [31:2] a;
    logic  [3:0] be;
    logic  [7:0] left;                  // doublewords still to do
    logic [31:0] wdata, rdata;
    logic        wr, io, inta;
    logic        half;                  // the cycle on the high 16 bits
    logic        later;                 // a burst's doubleword after its first

    // A half's byte enables: 01 the even byte, 10 the odd byte, 11 the word
    wire [1:0] lo_be = be[1:0];
    wire [1:0] hi_be = be[3:2];

    // Start the cycle for a half
    task automatic start(input logic h);
        logic [1:0] hbe;
        hbe = h ? hi_be : lo_be;
        half <= h;
        bus_valid <= 1;
        address <= {a[31:2], h, hbe == 2'b10};
        bus_bhe_n <= !hbe[1];
        data_out <= h ? wdata[31:16] : wdata[15:0];
        bus_write <= wr && !inta;
        bus_status <= inta ? ST_INTA : io ? (wr ? ST_IOW : ST_IOR) : (wr ? ST_MEMW : ST_MEMR);
        // The first half of a memory doubleword offers the whole
        bus_wide <= WIDE && !io && !inta && (h ? lo_be == 0 : 1'b1);
        bus_be <= be;
        data_out32 <= wdata;
        bus_next <= later;
    endtask

    always_ff @(posedge clk) begin
        z_ready <= 0;
        z_resp_valid <= 0;
        if (rst) begin
            st <= S_IDLE;
            bus_valid <= 0;
            bus_wide <= 0;
            bus_line <= 0;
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
                    later <= 0;
                    st <= S_ACCEPT;
                    if (WIDE && !z_io && !z_inta) begin
                        // A memory doubleword: on the bus at once (as
                        // start(), from the request)
                        half <= z_be[1:0] == 0;
                        bus_valid <= 1;
                        address <= {z_addr[31:2], z_be[1:0] == 0,
                                    z_be[1:0] == 0 ? z_be[3:2] == 2'b10 : z_be[1:0] == 2'b10};
                        bus_bhe_n <= z_be[1:0] == 0 ? !z_be[3] : !z_be[1];
                        data_out <= z_be[1:0] == 0 ? z_dout[31:16] : z_dout[15:0];
                        bus_write <= z_write;
                        bus_status <= z_write ? ST_MEMW : ST_MEMR;
                        bus_wide <= 1;
                        bus_be <= z_be;
                        data_out32 <= z_dout;
                        bus_next <= 0;
                        bus_line <= LINE && !z_write && z_burstcount == 8'd4;
                        st <= S_CYCLE;
                    end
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
                if (LINE && ready && bus_wide && wide_ack && line_ack) begin
                    // The board did the whole line: back as one response
                    bus_valid <= 0;
                    bus_wide <= 0;
                    bus_line <= 0;
                    line_q <= din128;
                    beat <= a[3:2];
                    left <= 8'd4;
                    st <= S_BEATS;
                end else if (ready && bus_wide && wide_ack && !wr && left > 1) begin
                    // The board did the whole doubleword of a burst: its
                    // data back, and the next one on the bus at once
                    z_resp_valid <= 1;
                    z_din <= din32;
                    left <= left - 1'b1;
                    a <= a + 1'b1;
                    be <= 4'hf;
                    later <= 1;
                    half <= 0;
                    address <= {a[31:2] + 1'b1, 2'b00};
                    bus_bhe_n <= 0;
                    bus_wide <= 1;
                    bus_be <= 4'hf;
                    bus_next <= 1;
                    bus_line <= 0;
                end else if (ready && bus_wide && wide_ack) begin
                    // The board did the whole doubleword, the last: its
                    // data back, ready for the next request
                    bus_valid <= 0;
                    bus_wide <= 0;
                    if (!wr) begin
                        z_resp_valid <= 1;
                        z_din <= din32;
                    end
                    st <= S_IDLE;
                end else if (ready) begin
                    bus_valid <= 0;
                    bus_wide <= 0;
                    bus_line <= 0;
                    if (half)
                        rdata[31:16] <= din;
                    else
                        rdata[15:0] <= din;
                    if (!half && hi_be != 0)
                        start(1);
                    else
                        st <= S_NEXT;
                end
            S_BEATS: begin
                // The line's doublewords, one a clock, from the one asked for
                z_resp_valid <= 1;
                z_din <= line_q[32 * beat +: 32];
                beat <= beat + 1'b1;
                left <= left - 1'b1;
                if (left == 8'd1)
                    st <= S_IDLE;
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
                    later <= 1;
                    st <= S_ACCEPT;
                end else
                    st <= S_IDLE;
            end
            endcase
    end
endmodule

`default_nettype wire
