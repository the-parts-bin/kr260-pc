// A second-level cache in front of the guest RAM in DDR (rtl/mem/ddr_port.sv),
// as a 386 or 486 board has one: two ways, write-back, write-allocate, the
// least recently used way replaced, 16-byte lines (the CPUs' and DDR's).
// It has ddr_port's interface on both sides (the machine asks for a line,
// req held until done, with byte enables for a write; done pulses, the
// machine drops req) and sits between the two: everything that reaches the
// guest RAM in DDR goes through it, the CPU's cycles and DMA alike, so it
// needs no snooping.
//
// A hit answers in two clocks. A miss writes the way it replaces back
// first if it is dirty, then reads the line; a write merges its bytes into
// the line and marks it dirty. flush (the machine's reset by the host)
// forgets every line, dirty ones too, as ddr_port forgets its line: the
// machine starts again, and the host may have changed its memory. A CPU
// reset alone does not touch it.
`default_nettype none

module l2_cache #(
    parameter int AW = 26,                  // the guest RAM window: 64 MiB
    parameter int SETS = 4096               // 2 x 4096 x 16 bytes: 128 KiB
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

    (* ram_style = "block" *) logic [127:0] data0 [SETS], data1 [SETS];
    logic [TW+1:0] tag0 [SETS], tag1 [SETS];
    logic          lru [SETS];

    initial
        for (int i = 0; i < SETS; i++) begin
            tag0[i] = 0;
            tag1[i] = 0;
            lru[i] = 0;
        end

    wire [IW-1:0] idx = line[IW+3:4];
    wire [TW-1:0] tag = line[AW-1:IW+4];

    // Reads: a clock after the index (block RAM)
    logic [127:0]  q0, q1;
    logic [TW+1:0] t0, t1;
    logic          lq;
    logic [IW-1:0] ridx;
    always_ff @(posedge clk) begin
        q0 <= data0[ridx];
        q1 <= data1[ridx];
        t0 <= tag0[ridx];
        t1 <= tag1[ridx];
        lq <= lru[ridx];
    end

    // Writes (one way at a time)
    logic          wd_en, wt_en, wl_en, w_way;
    logic [IW-1:0] w_idx;
    logic [127:0]  w_data;
    logic [TW+1:0] w_tag;
    logic          w_lru;
    always_ff @(posedge clk) begin
        if (wd_en && !w_way) data0[w_idx] <= w_data;
        if (wd_en && w_way)  data1[w_idx] <= w_data;
        if (wt_en && !w_way) tag0[w_idx] <= w_tag;
        if (wt_en && w_way)  tag1[w_idx] <= w_tag;
        if (wl_en)           lru[w_idx] <= w_lru;
    end

    function automatic logic [127:0] merge(logic [127:0] old, logic [127:0] d, logic [15:0] be);
        for (int i = 0; i < 16; i++)
            if (be[i])
                old[8*i +: 8] = d[8*i +: 8];
        return old;
    endfunction

    // ---------------------------------------------------------------------
    // The engine

    typedef enum logic [2:0] { S_SWEEP, S_IDLE, S_LOOK, S_WB, S_FILL, S_DONE } state_t;
    state_t        st;
    logic [IW-1:0] sweep;
    logic          way;                 // the way hit, or replaced
    logic [127:0]  vdata;               // the replaced way's line
    logic [TW-1:0] vtag;

    assign busy = st == S_SWEEP;
    assign ev_look = st == S_LOOK;
    assign ev_hit = t0[TW+1] && t0[TW-1:0] == tag || t1[TW+1] && t1[TW-1:0] == tag;
    assign ev_wb = st == S_WB && m_done;
    assign ev_stall = st == S_WB || st == S_FILL;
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
                if ((h ? t1[TW+1] : t0[TW+1]) && (h ? t1[TW] : t0[TW])) begin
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

        if (flush && st != S_SWEEP) begin
            st <= S_SWEEP;
            sweep <= 0;
            m_req <= 0;
        end
        if (rst) begin
            st <= S_SWEEP;
            sweep <= 0;
            m_req <= 0;
        end
    end
endmodule

`default_nettype wire
