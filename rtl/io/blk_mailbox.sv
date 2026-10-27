// Block device mailbox: lets a disk controller in the machine (floppy, IDE,
// CD-ROM) read and write sectors of image files that Linux serves.
//
// The machine raises m_req with the request (device, LBA, 1-8 sectors of
// 512 bytes, direction) held stable. For a write, the sector data is in the
// buffer beforehand; for a read, Linux fills the buffer. Linux sees the
// request in the shell registers (BLK_*), moves the data through the
// buffer window and acknowledges; the machine gets m_done (one cycle, with
// m_err) and drops m_req. Four-phase handshake across the clock domains:
//
//   machine: m_req=1 -> host: pending -> host: ack -> machine: m_done,
//   m_req=0 -> host: ack cleared -> machine: m_idle, may request again
//
// The 4 KiB buffer is byte-addressed on the machine side (one cycle read
// latency) and word-addressed on the host side.
//
// A request of the other kind (m_kind, BLK_REQ bit 8) is an IDE event
// (rtl/storage/ide_chan.sv): m_ext describes it (its device, LBA and count
// unused), and Linux answers with a response (BLK_RESP0-2, written before
// the acknowledge), which the machine finds on m_resp with m_done. Linux
// moves the data through the buffer itself.
`default_nettype none

module blk_mailbox (
    // Host side (shell register clock)
    input  wire         clk,
    input  wire         rst,
    output logic        pending,
    output logic        req_write,
    output logic  [1:0] req_dev,
    output logic  [3:0] req_count,
    output logic [31:0] req_lba,
    output logic        req_kind,       // 1: an IDE event
    output logic [63:0] req_ext,        //  its description
    input  wire         ack,            // pulse: request handled
    input  wire         ack_err,
    input  wire  [95:0] resp,           // the IDE event's response (at ack)
    input  wire   [9:0] h_addr,         // buffer word
    input  wire         h_we,
    input  wire  [31:0] h_wdata,
    output logic [31:0] h_rdata,        // one cycle after h_addr

    // Machine side
    input  wire         m_clk,
    input  wire         m_rst,
    input  wire         m_req,
    input  wire         m_write,
    input  wire   [1:0] m_dev,
    input  wire   [3:0] m_count,        // sectors, 1..8
    input  wire  [31:0] m_lba,
    input  wire         m_kind,
    input  wire  [63:0] m_ext,
    output logic        m_done,
    output logic        m_err,
    output logic [95:0] m_resp,
    output logic        m_idle,         // m_req may be raised
    input  wire  [11:0] m_addr,         // buffer byte
    input  wire         m_we,
    input  wire   [7:0] m_wdata,
    output logic  [7:0] m_rdata         // one cycle after m_addr
);
    // Request into the host domain; its parameters are stable while m_req.
    // The request is taken a cycle after the parameters' synchronisers
    // have certainly caught up.
    logic req_s, req_h;
    cdc_sync req_sync (.clk(clk), .d(m_req), .q(req_s));
    always_ff @(posedge clk)
        req_h <= req_s && !rst;
    cdc_sync #(.W(1 + 2 + 4 + 32 + 1 + 64)) param_sync (
        .clk(clk), .d({m_write, m_dev, m_count, m_lba, m_kind, m_ext}),
        .q({req_write, req_dev, req_count, req_lba, req_kind, req_ext})
    );

    logic acked;            // host domain: held until the machine drops m_req
    logic err_h;
    logic [95:0] resp_h;
    assign pending = req_h && !acked;

    always_ff @(posedge clk) begin
        if (ack && pending) begin
            acked <= 1;
            err_h <= ack_err;
            resp_h <= resp;
        end else if (!req_h) begin
            acked <= 0;
        end
        if (rst) begin
            acked <= 0;
            err_h <= 0;
        end
    end

    // Acknowledge into the machine domain (m_done a cycle after it arrived:
    // the error and response, set with it, have settled by then)
    logic acked_m, acked_m_d, acked_m_dd;
    cdc_sync ack_sync (.clk(m_clk), .d(acked), .q(acked_m));
    cdc_sync err_sync (.clk(m_clk), .d(err_h), .q(m_err));
    cdc_sync #(.W(96)) resp_sync (.clk(m_clk), .d(resp_h), .q(m_resp));
    always_ff @(posedge m_clk) begin
        acked_m_d <= acked_m;
        acked_m_dd <= acked_m_d;
        m_done <= acked_m_d && !acked_m_dd && !m_rst;
    end
    assign m_idle = !acked_m && !acked_m_d && !m_req;

    // Sector buffer: four byte lanes of 1024 x 8 (so each maps onto a block
    // RAM without needing byte write enables)
    logic  [1:0] m_lane;
    always_ff @(posedge m_clk)
        m_lane <= m_addr[1:0];

    logic [7:0] m_q [4];
    for (genvar l = 0; l < 4; l++) begin : lane
        logic [7:0] mem [0:1023];

        always_ff @(posedge clk) begin
            if (h_we)
                mem[h_addr] <= h_wdata[8*l +: 8];
            h_rdata[8*l +: 8] <= mem[h_addr];
        end

        always_ff @(posedge m_clk) begin
            if (m_we && m_addr[1:0] == 2'(l))
                mem[m_addr[11:2]] <= m_wdata;
            m_q[l] <= mem[m_addr[11:2]];
        end
    end
    assign m_rdata = m_q[m_lane];
endmodule

`default_nettype wire
