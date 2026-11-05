// Counters of the machine's memory, read through the peek port at 0400h-0412h
// (docs/M7.md), free-running 32 bits from the machine's reset: take differences,
// modulo 2^32, over less than the clock counter's 40 s.
//
// With them a model of a larger second-level cache: tags only, two ways, LRU,
// SETS x 2 x 16 bytes, seeing what the real one sees and the cycles to
// UltraRAM's base memory as well (conv_*, a line placed where nothing else is):
// what the cache would do with that memory moved into DDR behind it, without
// building it. Writes allocate, as in the real one. An event while it is busy
// (three clocks) is dropped and counted.
//
//   00 clocks                08 model: DDR hits
//   01 L2 read hits          09 model: DDR misses
//   02 L2 read misses        0A model: base memory hits
//   03 L2 write hits         0B model: base memory misses
//   04 L2 write misses       0C model: events dropped
//   05 L2 write-backs        0D S3: clocks with no room in the mirror's queue
//   06 L2 clocks in misses   0E S3: reads past 1 MB
//   07 base memory cycles    0F S3: clocks in those reads
//   10 S3: lines fetched     11 S3: fetches still going as their line began
//   12 S3: fetches asked for during another (a line lost)
`default_nettype none

module mem_perf #(
    parameter int AW = 26,
    parameter int SETS = 16384          // 512 KiB
) (
    input  wire          clk,
    input  wire          rst,

    input  wire          l2_look,       // a clock an access
    input  wire          l2_hit,
    input  wire          l2_we,
    input  wire [AW-1:4] l2_line,
    input  wire          l2_wb,         // a clock a write-back
    input  wire          l2_stall,

    input  wire          conv,          // a clock a cycle
    input  wire [AW-1:4] conv_line,

    input  wire          vm_noroom,
    input  wire          vr_req,
    input  wire          sc_go,
    input  wire          sc_start,      // a clock a line
    input  wire          sc_busy,
    input  wire          sc_over,

    input  wire    [4:0] a,
    output logic  [31:0] q
);
    localparam int IW = $clog2(SETS);
    localparam int TW = AW - 4 - IW;

    logic [31:0] c [0:18];
    always_ff @(posedge clk)
        q <= a <= 5'd18 ? c[a] : 32'd0;

    // The model: per set two {valid, tag}, then the way to replace next
    typedef enum logic [1:0] { M_IDLE, M_READ, M_LOOK } mstate_t;
    mstate_t st;
    (* ram_style = "block" *) logic [2 * (TW + 1):0] tags [SETS];
    initial
        for (int i = 0; i < SETS; i++)
            tags[i] = 0;
    logic [2 * (TW + 1):0] tq;
    logic          p_valid, p_conv;
    logic [AW-1:4] p_line;
    wire  [IW-1:0] p_idx = p_line[IW+3:4];
    wire  [TW-1:0] p_tag = p_line[AW-1:IW+4];

    wire           v0 = tq[2*TW+2], v1 = tq[TW+1], lru = tq[0];
    wire  [TW-1:0] t0 = tq[2*TW+1 -: TW], t1 = tq[TW -: TW];
    wire           hit0 = v0 && t0 == p_tag, hit1 = v1 && t1 == p_tag;
    wire           hit = hit0 || hit1;
    // (as the real one: an invalid way first, else the one due)
    wire           vict = !v0 ? 1'b0 : !v1 ? 1'b1 : lru;
    wire           way = hit ? hit1 : vict;

    wire           event_in = l2_look || conv;
    logic          vr_d;
    wire           done_now = st == M_LOOK;

    always_ff @(posedge clk) begin
        tq <= tags[p_idx];
        vr_d <= vr_req;
        if (rst) begin
            st <= M_IDLE;
            p_valid <= 0;
            for (int i = 0; i < 19; i++)
                c[i] <= 0;
        end else begin
            c[0] <= c[0] + 1'b1;
            if (l2_look && !l2_we && l2_hit)  c[1] <= c[1] + 1'b1;
            if (l2_look && !l2_we && !l2_hit) c[2] <= c[2] + 1'b1;
            if (l2_look && l2_we && l2_hit)   c[3] <= c[3] + 1'b1;
            if (l2_look && l2_we && !l2_hit)  c[4] <= c[4] + 1'b1;
            if (l2_wb)                        c[5] <= c[5] + 1'b1;
            if (l2_stall)                     c[6] <= c[6] + 1'b1;
            if (conv)                         c[7] <= c[7] + 1'b1;
            if (vm_noroom)                    c[13] <= c[13] + 1'b1;
            if (vr_req && !vr_d)              c[14] <= c[14] + 1'b1;
            if (vr_req)                       c[15] <= c[15] + 1'b1;
            if (sc_go)                        c[16] <= c[16] + 1'b1;
            if (sc_start && sc_busy)          c[17] <= c[17] + 1'b1;
            if (sc_over)                      c[18] <= c[18] + 1'b1;

            case (st)
            M_IDLE: if (p_valid) st <= M_READ;
            M_READ: st <= M_LOOK;
            default: begin
                logic [2 * (TW + 1):0] w;
                w = tq;
                if (way)
                    w[TW+1 -: TW+1] = {1'b1, p_tag};
                else
                    w[2*TW+2 -: TW+1] = {1'b1, p_tag};
                w[0] = !way;
                tags[p_idx] <= w;
                if (p_conv) begin
                    if (hit) c[10] <= c[10] + 1'b1;
                    else     c[11] <= c[11] + 1'b1;
                end else begin
                    if (hit) c[8] <= c[8] + 1'b1;
                    else     c[9] <= c[9] + 1'b1;
                end
                p_valid <= 0;
                st <= M_IDLE;
            end
            endcase
            // (a clock's two events can't both be: the bus is on one or the other)
            if (event_in) begin
                if (p_valid && !done_now)
                    c[12] <= c[12] + 1'b1;
                else begin
                    p_valid <= 1;
                    p_conv <= !l2_look;
                    p_line <= l2_look ? l2_line : conv_line;
                end
            end
        end
    end
endmodule

`default_nettype wire
