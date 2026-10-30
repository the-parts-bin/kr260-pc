// NE2000 (ISA, 16-bit): a DP8390 with 16 KiB of packet memory at 4000h-
// 7FFFh and the address PROM at 0000h, which the CPU reaches through the
// remote DMA's data port. The wire is Linux's (pc-run's NetService, a TAP
// device): frames go through the shell's disk mailbox (rtl/io/
// blk_mailbox.sv) as network events.
//
// Ports (from base): 00-0F the DP8390's registers (three pages), 10-17 the
// data port (a word in word mode, DCR.WTS, on a 16-bit cycle), 18-1F reset
// (a read resets the card). As QEMU's ne2000 where real chips differ: a
// transmission happens as TXP is written, a remote DMA wraps at PSTOP,
// a zero-length remote DMA completes at once, the multicast hash is not
// applied (RCR.AM takes them all), loopback is not modelled.
//
// Events (m_ext [7:4] = 1, a network event; IDE events have 0 there):
//   0 TRANSMIT   the frame is in the buffer, [31:16] its length
//   1 RECEIVE    Linux puts a waiting frame into the buffer; the response's
//                [11:0] is its length (0: none)
// Linux raises rx_waiting while it has received frames; the card asks
// for one whenever it is started and its ring has room for a full frame.
`default_nettype none

module ne2000 #(
    parameter logic [47:0] MAC = 48'h02_4b_32_36_00_01
) (
    input  wire         clk,
    input  wire         rst,

    input  wire         cs,             // the card's 32 ports
    input  wire   [4:0] a,
    input  wire         rd_n,
    input  wire         wr_n,
    input  wire         wide,           // a 16-bit cycle (the data port)
    input  wire  [15:0] wdata,
    output logic [15:0] rdata,
    output logic        irq,

    // Debug: the last 256 accesses, for the host (the machine's peek port):
    // 000-3FF entry [9:2], byte [1:0]: data low, high, {write, 16-bit, port
    // offset}; 400 the next entry's index
    input  wire  [10:0] dbg_a,
    output logic  [7:0] dbg_q,

    input  wire         rx_waiting,

    // Disk mailbox, machine side (network events)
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
    localparam logic [7:0] ISR_PRX = 8'h01, ISR_PTX = 8'h02, ISR_RDC = 8'h40, ISR_RST = 8'h80;

    assign m_write = 0;
    assign m_dev = 0;
    assign m_count = 0;
    assign m_lba = 0;
    assign m_kind = 1;

    // ---------------------------------------------------------------------
    // Registers

    logic [7:0]  cr, isr, imr, dcr, tcr, rcr, tsr, rsr;
    logic [7:0]  pstart, pstop, bnry, curr, tpsr;
    logic [15:0] tbcr, rsar, rbcr;
    logic [7:0]  par [6], mar [8];
    wire  [1:0]  ps = cr[7:6];
    wire         running = cr[1] && !cr[0];

    assign irq = |(isr & imr & 8'h7f);

    // The PROM: 16 bytes, each read twice (the card's 16-bit wiring): the
    // address in bytes 0-5, 'WW' (an NE2000) in bytes 14 and 15 (read as
    // 1Ch-1Fh: there drivers look; Windows 95's gave Code 10 with it at 0Eh)
    function automatic logic [7:0] prom(input logic [4:0] i);
        if (i[4:1] < 4'd6)
            return MAC[8 * (5 - i[4:1]) +: 8];
        return i[4:1] == 4'd14 || i[4:1] == 4'd15 ? 8'h57 : 8'h00;
    endfunction

    // ---------------------------------------------------------------------
    // Packet memory: two byte lanes, port A the remote DMA (always reading
    // at RSAR), port B the frames' engine

    logic [7:0]  ram_lo [8192], ram_hi [8192];
    logic [15:0] qa, qb;
    logic [12:0] addr_b;
    logic [1:0]  we_a, we_b;
    logic [15:0] wd_a;
    logic [12:0] wa_a;          // a write's word (RSAR has moved on by then)
    logic [7:0]  wd_b;
    wire  [12:0] addr_a = we_a != 0 ? wa_a : rsar[13:1];

    always_ff @(posedge clk) begin
        if (we_a[0]) ram_lo[addr_a] <= wd_a[7:0];
        qa[7:0] <= ram_lo[addr_a];
    end
    always_ff @(posedge clk) begin
        if (we_a[1]) ram_hi[addr_a] <= wd_a[15:8];
        qa[15:8] <= ram_hi[addr_a];
    end
    always_ff @(posedge clk) begin
        if (we_b[0]) ram_lo[addr_b] <= wd_b;
        qb[7:0] <= ram_lo[addr_b];
    end
    always_ff @(posedge clk) begin
        if (we_b[1]) ram_hi[addr_b] <= wd_b;
        qb[15:8] <= ram_hi[addr_b];
    end

    // The word at RSAR (valid a cycle after it changes; the data port is
    // read many cycles later)
    logic [15:0] dma_word;
    always_comb begin
        if (rsar[15:14] == 2'b01)
            dma_word = qa;
        else if (rsar[15:5] == 0)
            dma_word = {prom({rsar[4:1], 1'b1}), prom({rsar[4:1], 1'b0})};
        else
            dma_word = 16'hffff;
    end

    // ---------------------------------------------------------------------
    // Register reads

    always_comb begin
        logic [7:0] r;
        r = 8'h00;
        case (ps)
        2'd0:
            case (a[3:0])
            4'h0: r = cr;
            4'h3: r = bnry;
            4'h4: r = tsr;
            4'h7: r = isr;
            4'h8: r = rsar[7:0];
            4'h9: r = rsar[15:8];
            4'hc: r = rsr;
            default: r = 8'h00;
            endcase
        2'd1:
            case (a[3:0])
            4'h0: r = cr;
            4'h1, 4'h2, 4'h3, 4'h4, 4'h5, 4'h6: r = par[3'(a[3:0] - 4'h1)];
            4'h7: r = curr;
            default: r = mar[a[2:0]];
            endcase
        default:
            case (a[3:0])
            4'h0: r = cr;
            4'h1: r = pstart;
            4'h2: r = pstop;
            4'h4: r = tpsr;
            4'hc: r = rcr;
            4'hd: r = tcr;
            4'he: r = dcr;
            4'hf: r = imr;
            default: r = 8'h00;
            endcase
        endcase
        rdata = 16'hffff;
        if (cs) begin
            if (a[4:3] == 2'b10)
                rdata = wide ? dma_word : {8'h00, rsar[0] ? dma_word[15:8] : dma_word[7:0]};
            else if (a[4:3] == 2'b11)
                rdata = 16'h00ff;
            else
                rdata = {8'h00, r};
        end
    end

    // ---------------------------------------------------------------------
    // Strobe edges

    logic rd_n_d, wr_n_d, cs_d, wide_d;
    logic [4:0] a_d;
    logic [15:0] wdata_d;
    always_ff @(posedge clk) begin
        rd_n_d <= rd_n;
        wr_n_d <= wr_n;
        if (!wr_n || !rd_n) begin
            a_d <= a;
            cs_d <= cs;
            wide_d <= wide;
        end
        if (!wr_n)
            wdata_d <= wdata;
    end
    wire rd_end = rd_n && !rd_n_d && cs_d;
    wire wr_end = wr_n && !wr_n_d && cs_d;
    wire [7:0] wb = wdata_d[7:0];

    // The access log: a read's data as the card returned it
    logic [15:0] rq;
    logic [23:0] dlog [256];
    logic  [7:0] dlog_n = 0;
    always_ff @(posedge clk) begin
        if (!rd_n && cs)
            rq <= rdata;
        if (rd_end || wr_end) begin
            dlog[dlog_n] <= {wr_end, wide_d, 1'b0, a_d, wr_end ? wdata_d : rq};
            dlog_n <= dlog_n + 1'b1;
        end
    end
    always_comb begin
        logic [23:0] e;
        e = dlog[dbg_a[9:2]];
        if (dbg_a[10])
            dbg_q = dlog_n;
        else
            unique case (dbg_a[1:0])
                2'd0: dbg_q = e[7:0];
                2'd1: dbg_q = e[15:8];
                2'd2: dbg_q = e[23:16];
                default: dbg_q = 8'h00;
            endcase
    end

    // ---------------------------------------------------------------------
    // The frames' engine

    typedef enum logic [3:0] {
        IDLE,
        TX_LOCK,        // the mailbox, then the frame into its buffer
        TX_A, TX_B, TX_C,
        TX_WAIT,        // Linux has sent it
        RX_LOCK,        // the mailbox, then ask for a frame
        RX_WAIT,
        RX_DA,          // its destination address, for the filter
        RX_FILT,
        RX_HDR,         // the ring header
        RX_A, RX_B, RX_C
    } state_t;
    state_t st;
    assign m_lock = st != IDLE;

    logic [11:0] i, n;          // the frame's byte, its length
    logic [15:0] src;           // packet memory byte (transmit)
    logic [15:0] ptr;           // ring byte (receive)
    logic [7:0]  next;          // the page after the frame
    logic [1:0]  hdr;
    logic [2:0]  da_i;
    logic [7:0]  da [6];
    logic [9:0]  rx_hold;       // after an empty answer, before asking again

    // Room in the ring (pages) for a frame at CURR
    wire  [7:0]  ring = pstop - pstart;
    wire  [7:0]  room = curr < bnry ? bnry - curr : ring - (curr - bnry);
    wire         rx_room = pstop > pstart && room >= 8'd7;

    // The ring's next byte
    function automatic logic [15:0] ring_inc(input logic [15:0] p);
        logic [15:0] q;
        q = p + 1'b1;
        return q == {pstop, 8'h00} ? {pstart, 8'h00} : q;
    endfunction

    // Remote DMA: the address moves on, the count down
    task automatic dma_step(input logic [15:0] len, inout logic [7:0] set);
        logic [15:0] r;
        r = rsar + len;
        rsar <= r == {pstop, 8'h00} ? {pstart, 8'h00} : r;
        if (rbcr <= len) begin
            rbcr <= 0;
            set |= ISR_RDC;
        end else
            rbcr <= rbcr - len;
    endtask

    always_ff @(posedge clk) begin
        logic accept, bcast;
        logic [7:0] iset, iclr;     // ISR bits set, cleared this cycle
        iset = 0;
        iclr = 0;
        we_a <= 0;
        we_b <= 0;
        m_we <= 0;
        if (rx_hold != 0)
            rx_hold <= rx_hold - 1'b1;

        // Register writes
        if (wr_end && !a_d[4]) begin
            if (a_d[3:0] == 4'h0) begin
                cr <= {wb[7:3], wb[2] || cr[2], wb[1:0]};
                if (wb[0])
                    iset |= ISR_RST;
                else begin
                    iclr |= ISR_RST;
                    if ((wb[5:3] == 3'd1 || wb[5:3] == 3'd2) && rbcr == 0)
                        iset |= ISR_RDC;
                end
            end else
                case (ps)
                2'd0:
                    case (a_d[3:0])
                    4'h1: pstart <= wb;
                    4'h2: pstop <= wb;
                    4'h3: bnry <= wb;
                    4'h4: tpsr <= wb;
                    4'h5: tbcr[7:0] <= wb;
                    4'h6: tbcr[15:8] <= wb;
                    4'h7: iclr |= wb & 8'h7f;
                    4'h8: rsar[7:0] <= wb;
                    4'h9: rsar[15:8] <= wb;
                    4'ha: rbcr[7:0] <= wb;
                    4'hb: rbcr[15:8] <= wb;
                    4'hc: rcr <= wb;
                    4'hd: tcr <= wb;
                    4'he: dcr <= wb;
                    4'hf: imr <= wb;
                    default: ;
                    endcase
                2'd1:
                    case (a_d[3:0])
                    4'h1, 4'h2, 4'h3, 4'h4, 4'h5, 4'h6: par[3'(a_d[3:0] - 4'h1)] <= wb;
                    4'h7: curr <= wb;
                    default: mar[a_d[2:0]] <= wb;
                    endcase
                default: ;
                endcase
        end

        // The data port: a byte or a word at RSAR
        if (rd_end && a_d[4:3] == 2'b10)
            dma_step(wide_d ? 16'd2 : 16'd1, iset);
        if (wr_end && a_d[4:3] == 2'b10) begin
            if (rsar[15:14] == 2'b01) begin
                wa_a <= rsar[13:1];
                if (wide_d) begin
                    we_a <= 2'b11;
                    wd_a <= wdata_d;
                end else begin
                    we_a <= rsar[0] ? 2'b10 : 2'b01;
                    wd_a <= {wb, wb};
                end
            end
            dma_step(wide_d ? 16'd2 : 16'd1, iset);
        end

        case (st)
        IDLE:
            if (cr[2] && !cr[0]) begin
                st <= TX_LOCK;
                n <= tbcr > 16'd2048 ? 12'd2048 : tbcr[11:0];
                src <= {tpsr, 8'h00};
                i <= 0;
            end else if (running && rx_waiting && rx_room && rx_hold == 0) begin
                st <= RX_LOCK;
            end

        TX_LOCK:
            if (m_idle)
                st <= n == 0 ? TX_WAIT : TX_A;

        TX_A: begin
            addr_b <= src[13:1];
            st <= TX_B;
        end
        TX_B:
            st <= TX_C;
        TX_C: begin
            m_we <= 1;
            m_addr <= i;
            m_wdata <= src[15:14] != 2'b01 ? 8'hff : src[0] ? qb[15:8] : qb[7:0];
            src <= src + 1'b1;
            i <= i + 1'b1;
            if (i + 1'b1 == n) begin
                m_ext <= {32'd0, 4'd0, n, 8'h00, 4'd1, 4'd0};
                m_req <= 1;
                st <= TX_WAIT;
            end else
                st <= TX_A;
        end
        TX_WAIT:
            if (n == 0 && !m_req) begin
                m_ext <= {32'd0, 16'd0, 8'h00, 4'd1, 4'd0};
                m_req <= 1;
            end else if (m_done) begin
                m_req <= 0;
                tsr <= 8'h01;
                iset |= ISR_PTX;
                cr[2] <= 0;
                st <= IDLE;
            end

        RX_LOCK:
            if (m_idle) begin
                m_ext <= {32'd0, 16'd0, 8'h00, 4'd1, 4'd1};
                m_req <= 1;
                st <= RX_WAIT;
            end
        RX_WAIT:
            if (m_done) begin
                m_req <= 0;
                n <= m_resp[11:0];
                i <= 0;
                da_i <= 0;
                if (m_resp[11:0] < 12'd6) begin
                    rx_hold <= '1;
                    st <= IDLE;
                end else
                    st <= RX_DA;
            end

        // The destination address: m_addr i, its byte two cycles later
        RX_DA: begin
            if (i < 12'd6) begin
                m_addr <= i;
                i <= i + 1'b1;
            end
            if (i >= 12'd2) begin
                da[da_i] <= m_rdata;
                da_i <= da_i + 1'b1;
                if (da_i == 3'd5)
                    st <= RX_FILT;
            end
        end

        RX_FILT: begin
            bcast = da[0] == 8'hff && da[1] == 8'hff && da[2] == 8'hff &&
                    da[3] == 8'hff && da[4] == 8'hff && da[5] == 8'hff;
            if (rcr[4])
                accept = 1;
            else if (bcast)
                accept = rcr[2];
            else if (da[0][0])
                accept = rcr[3];
            else
                accept = da[0] == par[0] && da[1] == par[1] && da[2] == par[2] &&
                         da[3] == par[3] && da[4] == par[4] && da[5] == par[5];
            begin
                logic [8:0] np;
                np = 9'(curr) + 9'((16'(n) + 16'd8 + 16'd255) >> 8);
                next <= np >= 9'(pstop) ? 8'(np - 9'(ring)) : 8'(np);
            end
            rsr <= da[0][0] ? 8'h21 : 8'h01;
            ptr <= {curr, 8'h00};
            hdr <= 0;
            i <= 0;
            st <= accept ? RX_HDR : IDLE;
        end

        // Status, next page, length (with the header)
        RX_HDR: begin
            logic [15:0] tot;
            tot = 16'(n) + 16'd4;
            addr_b <= ptr[13:1];
            we_b <= ptr[15:14] != 2'b01 ? 2'b00 : ptr[0] ? 2'b10 : 2'b01;
            case (hdr)
            2'd0: wd_b <= rsr;
            2'd1: wd_b <= next;
            2'd2: wd_b <= tot[7:0];
            2'd3: wd_b <= tot[15:8];
            endcase
            ptr <= ring_inc(ptr);
            hdr <= hdr + 1'b1;
            if (hdr == 2'd3)
                st <= RX_A;
        end

        // The frame's bytes from the buffer into the ring
        RX_A: begin
            m_addr <= i;
            st <= RX_B;
        end
        RX_B:
            st <= RX_C;
        RX_C: begin
            addr_b <= ptr[13:1];
            we_b <= ptr[15:14] != 2'b01 ? 2'b00 : ptr[0] ? 2'b10 : 2'b01;
            wd_b <= m_rdata;
            ptr <= ring_inc(ptr);
            i <= i + 1'b1;
            if (i + 1'b1 == n) begin
                curr <= next;
                iset |= ISR_PRX;
                st <= IDLE;
            end else
                st <= RX_A;
        end

        default: st <= IDLE;
        endcase

        isr <= (isr & ~iclr) | iset;
        // The reset port
        if (rd_end && a_d[4:3] == 2'b11) begin
            cr <= 8'h21;
            isr <= ISR_RST;
        end

        if (rst) begin
            st <= IDLE;
            m_req <= 0;
            rx_hold <= 0;
            cr <= 8'h21;
            isr <= ISR_RST;
            imr <= 0;
            dcr <= 0;
            tcr <= 0;
            rcr <= 0;
            tsr <= 0;
            rsr <= 0;
            pstart <= 8'h40;
            pstop <= 8'h80;
            bnry <= 8'h40;
            curr <= 8'h40;
            tpsr <= 8'h40;
            tbcr <= 0;
            rsar <= 0;
            rbcr <= 0;
            for (int k = 0; k < 6; k++)
                par[k] <= 0;
            for (int k = 0; k < 8; k++)
                mar[k] <= 0;
        end
    end
endmodule

`default_nettype wire
