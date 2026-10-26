// Connects the ao486 floppy controller (cache/pcxt/rtl/common/floppy.v) to
// the disk mailbox, standing in for the MiSTer "management" side it was
// written for:
//   - writes each drive's media parameters (present, write protect,
//     cylinders, sectors per track, heads, sector count) into the
//     controller when they change;
//   - serves its sector requests: reads {drive, sector} at management
//     address 0, then moves the 512 bytes through the mailbox (devices 0 and
//     1) and the controller's FIFO at management address 15.
//
// Media word per drive (machine configuration, see pc-run):
//   [0] present  [1] write protected  [3:2] heads  [15:8] sectors per track
//   [23:16] cylinders
`default_nettype none

module fdc_bridge (
    input  wire         clk,
    input  wire         rst,

    input  wire  [31:0] media0,
    input  wire  [31:0] media1,

    // Floppy controller management port
    input  wire   [1:0] request,        // [0] read sector, [1] write sector
    output logic  [3:0] mgmt_address,
    output logic        mgmt_fddn,
    output logic        mgmt_write,
    output logic [15:0] mgmt_writedata,
    output logic        mgmt_read,
    input  wire  [15:0] mgmt_readdata,

    // Disk mailbox, machine side
    output logic        m_lock,         // the mailbox for a sector (blk_arb)
    output logic        m_req,
    output logic        m_write,
    output logic  [1:0] m_dev,
    output logic  [3:0] m_count,
    output logic [31:0] m_lba,
    input  wire         m_done,
    input  wire         m_err,
    input  wire         m_idle,
    output logic [11:0] m_addr,
    output logic        m_we,
    output logic  [7:0] m_wdata,
    input  wire   [7:0] m_rdata
);
    typedef enum logic [3:0] {
        S_IDLE, S_CFG, S_GET_SECTOR, S_GET_SECTOR2, S_RD_REQ, S_RD_WAIT, S_RD_COPY,
        S_WR_COPY, S_WR_REQ, S_WR_WAIT, S_DONE
    } state_t;
    state_t st;
    // The mailbox and its buffer, from a sector's request (or its copy in)
    // until it is in the controller (or out)
    assign m_lock = st == S_RD_REQ || st == S_RD_WAIT || st == S_RD_COPY ||
                    st == S_WR_COPY || st == S_WR_REQ || st == S_WR_WAIT;

    logic [31:0] media_d [2];       // last parameters written
    logic        cfg_drive;
    logic  [2:0] cfg_i;
    logic [15:0] sector;
    logic        drive;
    logic  [9:0] i;
    logic  [1:0] ph;

    function automatic logic [31:0] media(logic d);
        return d ? media1 : media0;
    endfunction

    function automatic logic [15:0] cfg_value(logic [31:0] m, logic [2:0] k);
        logic [15:0] count;
        count = 16'(m[23:16]) * 16'(m[15:8]) * 16'(m[3:2]);
        case (k)
        3'd0:    return {15'd0, m[0]};
        3'd1:    return {15'd0, m[1]};
        3'd2:    return {8'd0, m[23:16]};
        3'd3:    return {8'd0, m[15:8]};
        3'd4:    return count;
        default: return {14'd0, m[3:2]};
        endcase
    endfunction

    assign m_dev = {1'b0, drive};
    assign m_count = 1;

    always_ff @(posedge clk) begin
        mgmt_write <= 0;
        mgmt_read <= 0;
        m_we <= 0;

        case (st)
        S_IDLE:
            if (media0 != media_d[0] || media1 != media_d[1]) begin
                cfg_drive <= media0 == media_d[0];
                cfg_i <= 0;
                st <= S_CFG;
            end else if (request != 0) begin
                mgmt_address <= 0;
                st <= S_GET_SECTOR;
            end

        // Media parameters, registers 0-5 of the drive
        S_CFG: begin
            mgmt_address <= 4'(cfg_i);
            mgmt_fddn <= cfg_drive;
            mgmt_writedata <= cfg_value(media(cfg_drive), cfg_i);
            mgmt_write <= 1;
            cfg_i <= cfg_i + 1'b1;
            if (cfg_i == 3'd5) begin
                media_d[cfg_drive] <= media(cfg_drive);
                st <= S_IDLE;
            end
        end

        // {drive, sector} at address 0 (combinational in the controller)
        S_GET_SECTOR:
            st <= S_GET_SECTOR2;
        S_GET_SECTOR2: begin
            drive <= mgmt_readdata[15];
            sector <= {1'b0, mgmt_readdata[14:0]};
            mgmt_address <= 4'hf;
            i <= 0;
            ph <= 0;
            st <= request[1] ? S_WR_COPY : S_RD_REQ;
        end

        // Read: sector into the mailbox buffer, then into the FIFO
        S_RD_REQ:
            if (m_idle) begin
                m_req <= 1;
                m_write <= 0;
                m_lba <= 32'(sector);
                st <= S_RD_WAIT;
            end
        S_RD_WAIT:
            if (m_done) begin
                m_req <= 0;
                m_addr <= 0;
                i <= 0;
                st <= S_RD_COPY;
            end
        S_RD_COPY: begin
            // m_addr is registered and the buffer has a cycle of latency:
            // byte n arrives when i = n + 1
            m_addr <= m_addr + 1'b1;
            if (i >= 1) begin
                mgmt_writedata <= {8'd0, m_rdata};
                mgmt_write <= 1;
            end
            i <= i + 1'b1;
            if (i == 512)
                st <= S_DONE;
        end

        // Write: FIFO into the mailbox buffer (once the mailbox is ours), then out
        S_WR_COPY: if (m_idle || i != 0) begin
            // mgmt_readdata shows the FIFO's head (a cycle late); a read
            // pulse takes it, and the next head shows two cycles later
            if (ph == 0) begin
                m_we <= 1;
                m_addr <= 12'(i);
                m_wdata <= mgmt_readdata[7:0];
                mgmt_read <= 1;
                i <= i + 1'b1;
                if (i == 511)
                    st <= S_WR_REQ;
            end
            ph <= ph == 2 ? 2'd0 : ph + 1'b1;
        end
        S_WR_REQ:
            if (m_idle) begin
                m_req <= 1;
                m_write <= 1;
                m_lba <= 32'(sector);
                st <= S_WR_WAIT;
            end
        S_WR_WAIT:
            if (m_done) begin
                m_req <= 0;
                st <= S_DONE;
            end

        // Wait for the controller to move on before looking again
        S_DONE:
            if (request == 0)
                st <= S_IDLE;

        default: st <= S_IDLE;
        endcase

        if (rst) begin
            st <= S_IDLE;
            m_req <= 0;
            m_write <= 0;
            media_d[0] <= 0;
            media_d[1] <= 0;
            mgmt_fddn <= 0;
        end
    end
endmodule

`default_nettype wire
