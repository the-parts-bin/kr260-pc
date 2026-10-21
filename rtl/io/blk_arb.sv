// Shares one disk mailbox (machine side, see blk_mailbox) between two
// clients, e.g. the hard disk and the floppy controller. A client owns the
// mailbox, request and buffer, from its request until it drops it; the
// other waits (its m_idle stays low). Between requests the buffer stays with
// the last owner, which may still be reading it (the hard disk keeps its
// sectors there while the CPU reads them out). The machine's disk accesses
// are sequential, so the two never need the buffer at the same time.
`default_nettype none

module blk_arb (
    input  wire         clk,
    input  wire         rst,

    // Clients
    input  wire   [1:0] c_req,
    input  wire   [1:0] c_write,
    input  wire   [1:0] c_dev [2],
    input  wire   [3:0] c_count [2],
    input  wire  [31:0] c_lba [2],
    output logic  [1:0] c_done,
    output logic  [1:0] c_idle,
    input  wire  [11:0] c_addr [2],
    input  wire   [1:0] c_we,
    input  wire   [7:0] c_wdata [2],

    // Mailbox
    output logic        m_req,
    output logic        m_write,
    output logic  [1:0] m_dev,
    output logic  [3:0] m_count,
    output logic [31:0] m_lba,
    input  wire         m_done,
    input  wire         m_idle,
    output logic [11:0] m_addr,
    output logic        m_we,
    output logic  [7:0] m_wdata
);
    logic owner;        // client using (or last using) the mailbox
    logic busy;         // owner's request in progress

    always_ff @(posedge clk) begin
        if (!busy) begin
            if (c_req[0] && m_idle) begin
                owner <= 0;
                busy <= 1;
            end else if (c_req[1] && m_idle) begin
                owner <= 1;
                busy <= 1;
            end
        end else if (!c_req[owner]) begin
            busy <= 0;
        end
        if (rst) begin
            owner <= 0;
            busy <= 0;
        end
    end

    assign m_req   = busy && c_req[owner];
    assign m_write = c_write[owner];
    assign m_dev   = c_dev[owner];
    assign m_count = c_count[owner];
    assign m_lba   = c_lba[owner];
    assign m_addr  = c_addr[owner];
    assign m_we    = c_we[owner];
    assign m_wdata = c_wdata[owner];

    always_comb begin
        c_done = 0;
        c_done[owner] = m_done;
        // A client may raise its request when the mailbox is free and no
        // one else holds it
        c_idle[0] = m_idle && (!busy || owner == 0) && !(busy && owner == 1);
        c_idle[1] = m_idle && (!busy || owner == 1) && !(busy && owner == 0);
    end
endmodule

`default_nettype wire
