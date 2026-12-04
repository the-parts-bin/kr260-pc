// A second-level cache in front of the guest RAM in DDR (rtl/mem/ddr_port.sv),
// as a 386 or 486 board has one: two ways, write-back, write-allocate, the
// least recently used way replaced, 16-byte lines (the CPUs' and DDR's).
// It has ddr_port's interface on both sides (the machine asks for a line,
// req held until done, with byte enables for a write; done pulses, the
// machine drops req) and sits between the two: everything that reaches the
// guest RAM in DDR goes through it, the CPU's cycles and DMA alike, so it
// needs no snooping.
//
// A hit answers in two clocks (three with ULTRA: the data in UltraRAM, read
// through one more register, as four cascaded UltraRAMs need at 100 MHz;
// the tags in block RAM). With VICTIM a dirty line it replaces goes to a
// one-line victim buffer and the fill goes first; the buffer is written back
// behind it, while hits go on (a miss waits for it: also the victim's own
// line, so DDR is current before a fill reads it). Otherwise a miss writes
// the way it replaces back
// first if it is dirty, then reads the line; a write merges its bytes into
// the line and marks it dirty. flush (the machine's reset by the host)
// forgets every line, dirty ones too, as ddr_port forgets its line: the
// machine starts again, and the host may have changed its memory. A CPU
// reset alone does not touch it.
`default_nettype none

module l2_cache #(
    parameter int AW = 26,                  // the guest RAM window: 64 MiB
    parameter int SETS = 4096,              // 2 x 4096 x 16 bytes: 128 KiB
    parameter bit ULTRA = 0,                // the data in UltraRAM (above)
    parameter bit VICTIM = 0                // the victim buffer (above)
) (
    input  wire           clk,
    input  wire           rst,
    input  wire           flush,

    // The machine's side
    input  wire           req,
    input  wire           we,
    input  wire  [AW-1:4] line,
    input  wire    [15:0] wbe,
    input  wire   [127:0] wdata,
    output logic          done,
    output logic  [127:0] rdata,

    // The DDR's side (ddr_port)
    output logic          m_req,
    output logic          m_we,
    output logic [AW-1:4] m_line,
    output logic   [15:0] m_wbe,
    output logic  [127:0] m_wdata,
    input  wire           m_done,
    input  wire   [127:0] m_rdata,

    output logic          busy,             // sweeping (after flush)
    // A request raised now is taken (idle): after done the machine must drop
    // req for a clock before it is seen again, so an early request (one
    // not waiting for that) is raised only while this is set
    output logic          accept,

    // For the counters (mem_perf): a clock an access, was it a hit; a clock a
    // write-back; waiting for DDR
    output logic          ev_look,
    output logic          ev_hit,
    output logic          ev_wb,
    output logic          ev_stall
);
    localparam int IW = $clog2(SETS);
    localparam int TW = AW - 4 - IW;

    // ---------------------------------------------------------------------
    // Storage: per way the data and a tag word {valid, dirty, tag}; per set
    // the way to replace next

    wire [IW-1:0] idx = line[IW+3:4];
    wire [TW-1:0] tag = line[AW-1:IW+4];

    // Reads: a clock after the index (two with ULTRA); writes one way at a
    // time
    logic [127:0]  q0, q1;
    logic [TW+1:0] t0, t1;
    logic          lq;
    logic [IW-1:0] ridx;
    logic          wd_en, wt_en, wl_en, w_way;
    logic [IW-1:0] w_idx;
    logic [127:0]  w_data;
    logic [TW+1:0] w_tag;
    logic          w_lru;

    if (!ULTRA) begin : g_block
        (* ram_style = "block" *) logic [127:0] data0 [SETS], data1 [SETS];
        logic [TW+1:0] tag0 [SETS], tag1 [SETS];
        logic          lru [SETS];
        initial
            for (int i = 0; i < SETS; i++) begin
                tag0[i] = 0;
                tag1[i] = 0;
                lru[i] = 0;
            end
        always_ff @(posedge clk) begin
            q0 <= data0[ridx];
            q1 <= data1[ridx];
            t0 <= tag0[ridx];
            t1 <= tag1[ridx];
            lq <= lru[ridx];
        end
        always_ff @(posedge clk) begin
            if (wd_en && !w_way) data0[w_idx] <= w_data;
            if (wd_en && w_way)  data1[w_idx] <= w_data;
            if (wt_en && !w_way) tag0[w_idx] <= w_tag;
            if (wt_en && w_way)  tag1[w_idx] <= w_tag;
            if (wl_en)           lru[w_idx] <= w_lru;
        end
    end else begin : g_ultra
        (* ram_style = "ultra" *) logic [127:0] data0 [SETS], data1 [SETS];
        (* ram_style = "block" *) logic [TW+1:0] tag0 [SETS], tag1 [SETS];
        (* ram_style = "block" *) logic          lru [SETS];
        logic [127:0]  p0, p1;
        logic [TW+1:0] pt0, pt1;
        logic          pl;
        initial
            for (int i = 0; i < SETS; i++) begin
                tag0[i] = 0;
                tag1[i] = 0;
                lru[i] = 0;
            end
        // (all of a set through the same two registers, so that the tags
        // and the data stay together)
        always_ff @(posedge clk) begin
            p0 <= data0[ridx];
            p1 <= data1[ridx];
            pt0 <= tag0[ridx];
            pt1 <= tag1[ridx];
            pl <= lru[ridx];
            q0 <= p0;
            q1 <= p1;
            t0 <= pt0;
            t1 <= pt1;
            lq <= pl;
        end
        always_ff @(posedge clk) begin
            if (wd_en && !w_way) data0[w_idx] <= w_data;
            if (wd_en && w_way)  data1[w_idx] <= w_data;
            if (wt_en && !w_way) tag0[w_idx] <= w_tag;
            if (wt_en && w_way)  tag1[w_idx] <= w_tag;
            if (wl_en)           lru[w_idx] <= w_lru;
        end
    end

    function automatic logic [127:0] merge(logic [127:0] old, logic [127:0] d, logic [15:0] be);
        for (int i = 0; i < 16; i++)
            if (be[i])
                old[8*i +: 8] = d[8*i +: 8];
        return old;
    endfunction

    // ---------------------------------------------------------------------
    // The engine

    typedef enum logic [3:0] { S_SWEEP, S_IDLE, S_WAIT, S_LOOK, S_WB, S_FILL, S_DONE, S_VWB } state_t;
    state_t        st;
    logic [IW-1:0] sweep;
    logic          way;                 // the way hit, or replaced
    logic [127:0]  vdata;               // the replaced way's line
    logic [TW-1:0] vtag;
    logic          vdirty;              // ... and whether it is dirty
    // The victim buffer (VICTIM): a dirty line on its way back to DDR; bwb,
    // its write-back under way behind the engine
    logic          vb_valid, bwb;
    logic [AW-1:4] vb_line;
    logic [127:0]  vb_data;

    assign busy = st == S_SWEEP;
    assign accept = st == S_IDLE;
    assign ev_look = st == S_LOOK;
    assign ev_hit = t0[TW+1] && t0[TW-1:0] == tag || t1[TW+1] && t1[TW-1:0] == tag;
    assign ev_wb = m_done && m_we && m_req;
    assign ev_stall = st == S_WB || st == S_FILL || st == S_VWB;
    assign ridx = idx;

    always_ff @(posedge clk) begin
        done <= 0;
        wd_en <= 0;
        wt_en <= 0;
        wl_en <= 0;
        case (st)
        S_SWEEP: begin                  // every tag invalid, both ways
            w_idx <= sweep;
            w_tag <= 0;
            wt_en <= 1;
            w_way <= 0;
            wl_en <= 1;
            w_lru <= 0;
            if (wt_en && !w_way) begin  // then the other way
                w_way <= 1;
                w_idx <= sweep;
                sweep <= sweep + 1'b1;
                if (sweep == IW'(SETS - 1))
                    st <= S_IDLE;
            end
        end

        S_IDLE:
            if (req && !done)           // (ridx is the line's: q*/t* next clock)
                st <= ULTRA ? S_WAIT : S_LOOK;

        S_WAIT:                         // (ULTRA: the second read register)
            st <= S_LOOK;

        S_LOOK: begin
            logic hit0, hit1, h;
            hit0 = t0[TW+1] && t0[TW-1:0] == tag;
            hit1 = t1[TW+1] && t1[TW-1:0] == tag;
            if (hit0 || hit1) begin
                h = hit1;
                way <= h;
                rdata <= h ? q1 : q0;
                if (we) begin
                    w_idx <= idx;
                    w_way <= h;
                    w_data <= merge(h ? q1 : q0, wdata, wbe);
                    wd_en <= 1;
                    w_tag <= {2'b11, tag};
                    wt_en <= 1;
                end
                w_idx <= idx;
                w_lru <= !h;            // the other way goes next
                wl_en <= 1;
                done <= 1;
                st <= S_DONE;
            end else begin
                // Replace an invalid way if there is one, else the LRU one
                h = !t0[TW+1] ? 1'b0 : !t1[TW+1] ? 1'b1 : lq;
                way <= h;
                vdata <= h ? q1 : q0;
                vtag <= h ? t1[TW-1:0] : t0[TW-1:0];
                vdirty <= (h ? t1[TW+1] : t0[TW+1]) && (h ? t1[TW] : t0[TW]);
                if (VICTIM) begin
                    st <= S_VWB;        // (the buffer first, then the fill)
                end else if ((h ? t1[TW+1] : t0[TW+1]) && (h ? t1[TW] : t0[TW])) begin
                    m_req <= 1;         // dirty: back to DDR first
                    m_we <= 1;
                    m_line <= {h ? t1[TW-1:0] : t0[TW-1:0], idx};
                    m_wbe <= '1;
                    m_wdata <= h ? q1 : q0;
                    st <= S_WB;
                end else begin
                    m_req <= 1;
                    m_we <= 0;
                    m_line <= line;
                    st <= S_FILL;
                end
            end
        end

        // VICTIM: the buffer written back if it holds a line (its write-back
        // may be under way already), then this miss's victim into it, then
        // the fill
        S_VWB:
            if (bwb) begin
                ;
            end else if (vb_valid && !m_req && !m_done) begin
                m_req <= 1;
                m_we <= 1;
                m_line <= vb_line;
                m_wbe <= '1;
                m_wdata <= vb_data;
            end else if (m_req && m_done) begin
                m_req <= 0;
                vb_valid <= 0;
            end else if (!vb_valid && !m_req && !m_done) begin
                if (vdirty) begin
                    vb_valid <= 1;
                    vb_line <= {vtag, idx};
                    vb_data <= vdata;
                end
                st <= S_FILL;           // (it asks for the line next clock)
            end

        S_WB:
            if (m_done) begin
                m_req <= 0;
                st <= S_FILL;
            end else if (!m_req) begin
                ;
            end

        S_FILL:
            if (!m_req && !m_done) begin    // (after a write back: req again)
                m_req <= 1;
                m_we <= 0;
                m_line <= line;
            end else if (m_req && m_done) begin
                logic [127:0] l;
                m_req <= 0;
                l = we ? merge(m_rdata, wdata, wbe) : m_rdata;
                rdata <= m_rdata;
                w_idx <= idx;
                w_way <= way;
                w_data <= l;
                wd_en <= 1;
                w_tag <= {1'b1, we, tag};
                wt_en <= 1;
                w_lru <= !way;
                wl_en <= 1;
                done <= 1;
                st <= S_DONE;
            end

        default:                        // the machine drops req after done
            if (!req)
                st <= S_IDLE;
        endcase

        // VICTIM: the buffer's write-back while the engine needs no DDR (idle,
        // or done; a hit may go on meanwhile)
        if (VICTIM) begin
            if (bwb && m_done) begin
                bwb <= 0;
                m_req <= 0;
                vb_valid <= 0;
            end else if (!bwb && vb_valid && !m_req && !m_done &&
                         (st == S_DONE || st == S_IDLE && !(req && !done))) begin
                bwb <= 1;
                m_req <= 1;
                m_we <= 1;
                m_line <= vb_line;
                m_wbe <= '1;
                m_wdata <= vb_data;
            end
        end

        if (flush && st != S_SWEEP) begin
            st <= S_SWEEP;
            sweep <= 0;
            m_req <= 0;
            vb_valid <= 0;
            bwb <= 0;
        end
        if (rst) begin
            st <= S_SWEEP;
            sweep <= 0;
            m_req <= 0;
            vb_valid <= 0;
            bwb <= 0;
        end
    end
endmodule

`default_nettype wire
