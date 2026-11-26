// One IDE channel, master and slave, whose drives Linux implements: this
// side keeps the task files, BSY/DRQ, the data register and the interrupt,
// and hands every decision to Linux (pc-run's IdeService) as an IDE event
// through the shell's disk mailbox (rtl/io/blk_mailbox.sv). The channel has
// its own 4 KiB buffer for the data phases: a data-in phase's bytes are
// copied out of the mailbox's buffer when Linux answers, a data-out phase's
// into it before the OUT event. So the channel holds the mailbox (which the
// other channel, the floppy and the NE2000 share) only while Linux has an
// event and for those copies, never while the host moves data: with the
// mailbox's buffer as the data phase's, the CD-ROM's channel waited for the
// hard disk's write data while Windows waited for the CD-ROM's read first.
// Which drives exist, and what they are (a hard disk, a CD-ROM), is Linux's:
// present says where there is one.
//
// Register interface as on the IDE cable (as ata_disk's): cs1 the command
// block, cs3 the control block, a[2:0] the register, the data register 16
// bits wide (8 in byte mode), reads and writes taking effect as the strobe
// rises. Register writes go to both drives' task files; reads come from
// the selected drive's. With no drive on the channel everything reads FFh;
// an absent drive next to a present one reads 00h.
//
// Events (the mailbox locked from one until Linux's response, and its copy):
//   0 COMMAND    the command register was written (the drive BSY)
//   1 OUT        the host filled the buffer (a data-out phase's bytes)
//   2 IN         the host read the buffer (a data-in phase's bytes)
//   3 RESET      after a reset, a soft reset or a drive's arrival, once per
//                drive present (it is BSY meanwhile)
// m_ext: [1:0] event  [2] drive  [3] channel  [15:8] command  [23:16]
// features  [31:24] sector count  [39:32] sector  [47:40] cylinder low
// [55:48] cylinder high  [63:56] drive/head (the drive's task file).
//
// The response (m_resp, Linux's BLK_RESP0-2): [7:0] status  [15:8] error
// [23:16] sector count  [31:24] sector  [39:32] cylinder low  [47:40]
// cylinder high (the task file)  [49:48] phase: 0 done, 1 data in, 2 data
// out  [50] interrupt (done: now; a data phase: at its first DRQ block;
// later blocks always)  [51] ATAPI (each block's byte count into the
// cylinder registers)  [52] byte mode  [76:64] the phase's bytes in the
// buffer (1-4096)  [92:80] the DRQ block size. A phase that ends sends IN
// or OUT; done ends the command.
`default_nettype none

module ide_chan #(
    parameter bit CHAN = 0
) (
    input  wire         clk,
    input  wire         rst,

    input  wire   [1:0] present,        // [0] master, [1] slave

    input  wire         cs1,
    input  wire         cs3,
    input  wire   [2:0] a,
    input  wire         rd_n,
    input  wire         wr_n,
    input  wire  [15:0] wdata,
    output logic [15:0] rdata,
    output logic        irq,

    // Disk mailbox, machine side (IDE events)
    output logic        m_lock,
    output logic        m_req,
    output logic        m_write,
    output logic  [1:0] m_dev,
    output logic  [3:0] m_count,
    output logic [31:0] m_lba,
    output logic        m_kind,
    output logic [63:0] m_ext,
    input  wire         m_done,
    input  wire         m_idle,
    input  wire  [95:0] m_resp,
    output logic [11:0] m_addr,
    output logic        m_we,
    output logic  [7:0] m_wdata,
    input  wire   [7:0] m_rdata
);
    localparam logic [7:0] ST_BSY = 8'h80, ST_DRQ = 8'h08;
    localparam logic [1:0] EV_COMMAND = 2'd0, EV_OUT = 2'd1, EV_IN = 2'd2, EV_RESET = 2'd3;

    assign m_write = 0;
    assign m_dev = 0;
    assign m_count = 0;
    assign m_lba = 0;
    assign m_kind = 1;

    // Task files: written to both drives, read from the selected one
    logic [7:0] features, command, drvhead;
    logic [7:0] err [2], cnt [2], sec [2], cyl_lo [2], cyl_hi [2], stat [2];
    logic       nien, srst;
    wire        sel = drvhead[4];

    // ---------------------------------------------------------------------
    // Register reads

    logic [15:0] data_word;
    logic [7:0]  status_q;
    always_comb begin
        status_q = present == 0 ? 8'hff : present[sel] ? stat[sel] : 8'h00;
        rdata = 16'hffff;
        if (cs1 && present != 0) begin
            case (a)
            3'd0: rdata = data_word;
            3'd1: rdata = {8'h00, err[sel]};
            3'd2: rdata = {8'h00, cnt[sel]};
            3'd3: rdata = {8'h00, sec[sel]};
            3'd4: rdata = {8'h00, cyl_lo[sel]};
            3'd5: rdata = {8'h00, cyl_hi[sel]};
            3'd6: rdata = {8'h00, drvhead};
            3'd7: rdata = {8'h00, status_q};
            endcase
        end else if (cs3 && a == 3'd6) begin
            rdata = {8'h00, status_q};
        end
    end

    // ---------------------------------------------------------------------
    // Strobe edges

    logic rd_n_d, wr_n_d, cs1_d, cs3_d;
    logic [2:0] a_d;
    logic [15:0] wdata_d;
    always_ff @(posedge clk) begin
        rd_n_d <= rd_n;
        wr_n_d <= wr_n;
        if (!wr_n || !rd_n) begin
            a_d <= a;
            cs1_d <= cs1;
            cs3_d <= cs3;
        end
        if (!wr_n)
            wdata_d <= wdata;
    end
    wire rd_end = rd_n && !rd_n_d;
    wire wr_end = wr_n && !wr_n_d;
    wire data_rd = rd_end && cs1_d && a_d == 3'd0;
    wire data_wr = wr_end && cs1_d && a_d == 3'd0;
    // A status read clears the interrupt as it starts, as a drive does: one
    // already under way when the interrupt rises leaves it pending (Windows
    // 98's ESDI_506 polls status after IDENTIFY; clearing at the strobe's end
    // cut IRQ14 to 16 clocks, before the 8259 delivered it, and ESDI_506 then
    // left the hard disk to the BIOS: MS-DOS compatibility mode)
    wire status_rd = !rd_n && rd_n_d && cs1 && a == 3'd7;
    wire cmd_wr = wr_end && cs1_d && a_d == 3'd7;
    wire ctl_wr = wr_end && cs3_d && a_d == 3'd6;

    // ---------------------------------------------------------------------
    // Engine

    typedef enum logic [3:0] {
        IDLE,
        REQ,            // waiting for the mailbox, then the event
        WAIT,           // Linux's response
        BLOCK,          // a DRQ block starts
        PF0, PF1, PF2, PF3, // data_word from the buffer
        XFER_IN,        // the host reads (DRQ)
        XFER_OUT,       // the host writes (DRQ)
        OUT_HI,         // a written word's high byte
        CP_IN,          // a data-in phase's bytes: the mailbox's buffer to ours
        CP_OUT          // a data-out phase's bytes: ours to the mailbox's
    } state_t;
    state_t st;
    assign m_lock = st == REQ || st == WAIT || st == CP_IN || st == CP_OUT;

    // The channel's buffer (a block RAM): written a cycle after lb_we, read
    // two cycles after lb_ra is set (as the mailbox's from m_addr)
    logic [7:0]  lbuf [4096];
    logic [11:0] lb_ra, lb_wa;
    logic        lb_we;
    logic [7:0]  lb_wd, lb_q;
    always_ff @(posedge clk) begin
        if (lb_we)
            lbuf[lb_wa] <= lb_wd;
        lb_q <= lbuf[lb_ra];
    end
    logic [13:0] ci;            // the copy's byte

    logic [1:0]  ev;
    logic        ev_drive;
    logic [1:0]  reset_pend;    // drives owing a RESET event
    logic [1:0]  present_d;
    logic        abort;         // a soft reset while Linux has the event
    // The current phase
    logic        out;           // data out (else in)
    logic        first;         // its first block
    logic        r_irq, r_atapi, r_byte;
    logic        blk_irq;       // this DRQ block interrupts (with its DRQ)
    // The interrupt's minimum width: a status read clears it, but not before
    // it has been up IRQ_MIN clocks (a pending clear waits for that). A driver
    // polling status in a tight loop (ESDI_506 after IDENTIFY) otherwise
    // clears it within clocks, before the 8259 has raised INTR: on a real PC
    // a status read takes about a microsecond and the CPU takes the interrupt
    // between two of them.
    localparam logic [7:0] IRQ_MIN = 8'hff;
    logic  [7:0] irq_age;
    logic        irq_clr;
    always_ff @(posedge clk)
        irq_age <= !irq ? 8'd0 : irq_age == IRQ_MIN ? IRQ_MIN : irq_age + 1'b1;
    logic [12:0] n, blk, ptr, blk_end;

    task automatic event_(input logic [1:0] e, input logic d);
        ev <= e;
        ev_drive <= d;
        m_ext <= {drvhead, cyl_hi[d], cyl_lo[d], sec[d], cnt[d], features, command,
                  4'd0, 1'(CHAN), d, e};
        st <= REQ;
    endtask

    always_ff @(posedge clk) begin
        logic [12:0] np;
        m_we <= 0;
        lb_we <= 0;
        present_d <= present;
        // A drive that appears is reset (BSY until Linux answers)
        for (int d = 0; d < 2; d++)
            if (present[d] && !present_d[d]) begin
                reset_pend[d] <= 1;
                stat[d] <= ST_BSY;
            end

        // Register writes (to both task files)
        if (wr_end && cs1_d) begin
            case (a_d)
            3'd1: features <= wdata_d[7:0];
            3'd2: begin cnt[0] <= wdata_d[7:0]; cnt[1] <= wdata_d[7:0]; end
            3'd3: begin sec[0] <= wdata_d[7:0]; sec[1] <= wdata_d[7:0]; end
            3'd4: begin cyl_lo[0] <= wdata_d[7:0]; cyl_lo[1] <= wdata_d[7:0]; end
            3'd5: begin cyl_hi[0] <= wdata_d[7:0]; cyl_hi[1] <= wdata_d[7:0]; end
            3'd6: drvhead <= wdata_d[7:0];
            default: ;
            endcase
        end
        if (status_rd) begin
            if (irq_age == IRQ_MIN)
                irq <= 0;
            else
                irq_clr <= irq;
        end
        if (irq_clr && irq_age == IRQ_MIN) begin
            irq <= 0;
            irq_clr <= 0;
        end
        if (!irq)
            irq_clr <= 0;

        // Device control: a soft reset holds every drive BSY and abandons
        // the command; its end resets them
        if (ctl_wr) begin
            nien <= wdata_d[1];
            srst <= wdata_d[2];
            if (wdata_d[2]) begin
                stat[0] <= ST_BSY;
                stat[1] <= ST_BSY;
                irq <= 0;
            end else if (srst) begin
                reset_pend <= 2'b11;
            end
        end

        case (st)
        IDLE:
            if (srst) begin
                ;
            end else if (reset_pend[0] && present[0]) begin
                reset_pend[0] <= 0;
                event_(EV_RESET, 0);
            end else if (reset_pend[1] && present[1]) begin
                reset_pend[1] <= 0;
                event_(EV_RESET, 1);
            end else begin
                reset_pend <= reset_pend & present;
                // (DEVICE RESET even while BSY, as ATAPI drives take it)
                if (cmd_wr && present[sel] && (!stat[sel][7] || wdata_d[7:0] == 8'h08)) begin
                    command <= wdata_d[7:0];
                    stat[sel] <= ST_BSY;
                    irq <= 0;
                    ev <= EV_COMMAND;
                    ev_drive <= sel;
                    m_ext <= {drvhead, cyl_hi[sel], cyl_lo[sel], sec[sel], cnt[sel], features,
                              wdata_d[7:0], 4'd0, 1'(CHAN), sel, EV_COMMAND};
                    st <= REQ;
                end
            end

        REQ:
            if (srst) begin
                st <= IDLE;
            end else if (m_idle) begin
                if (ev == EV_OUT) begin
                    ci <= 0;
                    st <= CP_OUT;
                end else begin
                    m_req <= 1;
                    abort <= 0;
                    st <= WAIT;
                end
            end

        // lbuf[ci] in lb_q two cycles on, into the mailbox's buffer then
        CP_OUT:
            if (srst) begin
                st <= IDLE;
            end else begin
                lb_ra <= 12'(ci);
                if (ci >= 14'd2) begin
                    m_we <= 1;
                    m_addr <= 12'(ci - 14'd2);
                    m_wdata <= lb_q;
                end
                ci <= ci + 1'b1;
                if (ci == 14'(n) + 14'd1) begin
                    m_req <= 1;
                    abort <= 0;
                    st <= WAIT;
                end
            end

        WAIT:
            if (m_done) begin
                logic [1:0] phase;
                m_req <= 0;
                phase = m_resp[49:48];
                if (abort || srst) begin
                    st <= IDLE;
                end else begin
                    err[ev_drive] <= m_resp[15:8];
                    cnt[ev_drive] <= m_resp[23:16];
                    sec[ev_drive] <= m_resp[31:24];
                    cyl_lo[ev_drive] <= m_resp[39:32];
                    cyl_hi[ev_drive] <= m_resp[47:40];
                    r_irq <= m_resp[50];
                    r_atapi <= m_resp[51];
                    r_byte <= m_resp[52];
                    n <= m_resp[76:64];
                    blk <= m_resp[92:80];
                    ptr <= 0;
                    first <= 1;
                    out <= phase == 2'd2;
                    if (phase == 2'd0) begin
                        stat[ev_drive] <= m_resp[7:0];
                        if (m_resp[50])
                            irq <= !nien;
                        st <= IDLE;
                    end else begin
                        // BSY until DRQ (a host polling status must not
                        // see neither)
                        stat[ev_drive] <= (m_resp[7:0] | ST_BSY) & ~ST_DRQ;
                        ci <= 0;
                        st <= phase == 2'd2 ? BLOCK : CP_IN;
                    end
                end
            end

        // The mailbox's byte ci in m_rdata two cycles on, into lbuf then
        CP_IN:
            if (srst) begin
                st <= IDLE;
            end else begin
                if (ci < 14'(n))
                    m_addr <= 12'(ci);
                if (ci >= 14'd2) begin
                    lb_we <= 1;
                    lb_wa <= 12'(ci - 14'd2);
                    lb_wd <= m_rdata;
                end
                ci <= ci + 1'b1;
                if (ci == 14'(n) + 14'd1)
                    st <= BLOCK;
            end

        BLOCK: begin
            logic [12:0] e;
            e = ptr + blk;
            if (e > n || e < ptr)
                e = n;
            blk_end <= e;
            if (r_atapi) begin
                cyl_lo[ev_drive] <= 8'(e - ptr);
                cyl_hi[ev_drive] <= 8'((e - ptr) >> 8);
            end
            // (the interrupt with DRQ, as a drive raises them: a status read
            // between the two would clear it and then see DRQ)
            blk_irq <= !first || r_irq;
            first <= 0;
            if (out) begin
                stat[ev_drive] <= (stat[ev_drive] & ~ST_BSY) | ST_DRQ;
                if (!first || r_irq)
                    irq <= !nien;
                st <= XFER_OUT;
            end else
                st <= PF0;
        end

        // data_word <= lbuf[ptr + 1 : ptr] (lb_ra registered, one cycle of
        // read latency)
        PF0: begin
            lb_ra <= 12'(ptr);
            st <= PF1;
        end
        PF1: begin
            lb_ra <= 12'(ptr + 1'b1);
            st <= PF2;
        end
        PF2: begin
            data_word[7:0] <= lb_q;
            st <= PF3;
        end
        PF3: begin
            data_word[15:8] <= lb_q;
            stat[ev_drive] <= (stat[ev_drive] & ~ST_BSY) | ST_DRQ;
            // (once a block: PF0-PF3 also run between the block's words)
            if (blk_irq)
                irq <= !nien;
            blk_irq <= 0;
            st <= XFER_IN;
        end

        XFER_IN:
            if (data_rd) begin
                np = ptr + (r_byte ? 13'd1 : 13'd2);
                ptr <= np;
                if (np >= blk_end) begin
                    stat[ev_drive] <= (stat[ev_drive] & ~ST_DRQ) | ST_BSY;
                    if (np >= n)
                        event_(EV_IN, ev_drive);
                    else
                        st <= BLOCK;
                end else
                    st <= PF0;
            end

        XFER_OUT:
            if (data_wr) begin
                lb_we <= 1;
                lb_wa <= 12'(ptr);
                lb_wd <= wdata_d[7:0];
                if (r_byte) begin
                    np = ptr + 13'd1;
                    ptr <= np;
                    if (np >= blk_end) begin
                        stat[ev_drive] <= (stat[ev_drive] & ~ST_DRQ) | ST_BSY;
                        if (np >= n)
                            event_(EV_OUT, ev_drive);
                        else
                            st <= BLOCK;
                    end
                end else
                    st <= OUT_HI;
            end

        OUT_HI: begin
            lb_we <= 1;
            lb_wa <= 12'(ptr + 1'b1);
            lb_wd <= wdata_d[15:8];
            np = ptr + 13'd2;
            ptr <= np;
            if (np >= blk_end) begin
                stat[ev_drive] <= (stat[ev_drive] & ~ST_DRQ) | ST_BSY;
                if (np >= n)
                    event_(EV_OUT, ev_drive);
                else
                    st <= BLOCK;
            end else
                st <= XFER_OUT;
        end

        default: st <= IDLE;
        endcase

        // DEVICE RESET during a data phase abandons it (an ATAPI drive's
        // way out of a transfer the host gave up on)
        if (cmd_wr && present[sel] && wdata_d[7:0] == 8'h08 && !srst &&
            (st == BLOCK || st == PF0 || st == PF1 || st == PF2 || st == PF3 ||
             st == XFER_IN || st == XFER_OUT || st == OUT_HI)) begin
            command <= 8'h08;
            stat[sel] <= ST_BSY;
            irq <= 0;
            ev <= EV_COMMAND;
            ev_drive <= sel;
            m_ext <= {drvhead, cyl_hi[sel], cyl_lo[sel], sec[sel], cnt[sel], features,
                      8'h08, 4'd0, 1'(CHAN), sel, EV_COMMAND};
            st <= REQ;
        end

        // A soft reset abandons the command (Linux's event, if it has one,
        // completes and is dropped)
        if (ctl_wr && wdata_d[2]) begin
            if (st == WAIT)
                abort <= 1;
            else
                st <= IDLE;
        end

        if (rst) begin
            st <= IDLE;
            m_req <= 0;
            irq <= 0;
            nien <= 0;
            srst <= 0;
            abort <= 0;
            irq_clr <= 0;
            features <= 0;
            command <= 0;
            drvhead <= 8'ha0;
            reset_pend <= 2'b11;
            for (int d = 0; d < 2; d++) begin
                stat[d] <= ST_BSY;
                err[d] <= 8'h01;
                cnt[d] <= 1;
                sec[d] <= 1;
                cyl_lo[d] <= 0;
                cyl_hi[d] <= 0;
            end
        end
    end
endmodule

`default_nettype wire
