// Shares one disk mailbox (machine side, see blk_mailbox) between N
// clients, e.g. the hard disk, the floppy controller and the CD-ROM (the
// lowest numbered first). A client locks the
// mailbox, request and buffer, for a whole operation (c_lock: the hard disk
// from a command until the CPU has moved the last word, which spans its
// requests; the floppy from a sector until it is in the controller or on
// the disk), and only touches the buffer once it has it (c_idle); the other
// waits meanwhile. Under Windows 95 the two do overlap: the floppy's 32-bit
// driver runs while the real-mode BIOS is in the middle of a hard disk
// transfer, and a floppy sector read into the shared buffer then went to
// the hard disk as its data.
`default_nettype none

module blk_arb #(
    parameter int N = 2
) (
    input  wire         clk,
    input  wire         rst,

    // Clients
    input  wire [N-1:0] c_lock,         // wants or has the mailbox (an operation)
    input  wire [N-1:0] c_req,
    input  wire [N-1:0] c_write,
    input  wire   [1:0] c_dev [N],
    input  wire   [3:0] c_count [N],
    input  wire  [31:0] c_lba [N],
    input  wire [N-1:0] c_kind,         // an IDE event (blk_mailbox)
    input  wire  [63:0] c_ext [N],
    output logic [N-1:0] c_done,
    output logic [N-1:0] c_idle,
    input  wire  [11:0] c_addr [N],
    input  wire [N-1:0] c_we,
    input  wire   [7:0] c_wdata [N],

    // Mailbox
    output logic        m_req,
    output logic        m_write,
    output logic  [1:0] m_dev,
    output logic  [3:0] m_count,
    output logic [31:0] m_lba,
    output logic        m_kind,
    output logic [63:0] m_ext,
    input  wire         m_done,
    input  wire         m_idle,
    output logic [11:0] m_addr,
    output logic        m_we,
    output logic  [7:0] m_wdata
);
    logic [$clog2(N)-1:0] owner;    // client with the mailbox (or the last one)
    logic locked;                   // owner has it

    always_ff @(posedge clk) begin
        if (!locked) begin
            for (int i = N - 1; i >= 0; i--)
                if (c_lock[i]) begin
                    owner <= $clog2(N)'(i);
                    locked <= 1;
                end
        end else if (!c_lock[owner]) begin
            locked <= 0;
        end
        if (rst) begin
            owner <= 0;
            locked <= 0;
        end
    end

    assign m_req   = locked && c_req[owner];
    assign m_write = c_write[owner];
    assign m_dev   = c_dev[owner];
    assign m_count = c_count[owner];
    assign m_lba   = c_lba[owner];
    assign m_kind  = c_kind[owner];
    assign m_ext   = c_ext[owner];
    assign m_addr  = c_addr[owner];
    assign m_we    = locked && c_we[owner];
    assign m_wdata = c_wdata[owner];

    always_comb begin
        c_done = 0;
        c_done[owner] = m_done;
        // A client may use the buffer and raise a request once it has the
        // mailbox (and the mailbox is idle)
        c_idle = 0;
        c_idle[owner] = locked && m_idle;
    end
endmodule

`default_nettype wire
