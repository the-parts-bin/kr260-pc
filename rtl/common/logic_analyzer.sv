// A logic analyzer inside the machine: 64 probes (one of eight sets, the
// machine's choice of signals) into a ring of 2^AW entries of 72 bits: the
// probes and the clocks since the previous entry (8 bits). An entry is
// stored each clock (EVERY) or only when the probes change, and only while
// the storage qualifier holds: the probes equal QMATCH where QMASK has
// ones (a mask of zero: always). After 255 clocks or more without an entry,
// a gap entry (its clocks 0) goes first, the clocks in its bits 31:0
// (saturating). Entries go to the RAM through a short queue, one a clock
// (a gap and its sample are two; the gap's 255 quiet clocks drain them).
//
// Armed, it stores until the trigger: the probes equal MATCH where MASK
// has ones (a mask of zero: the first clock), or FORCE. The trigger's
// clock is always stored; then POST more entries, and it stops (done).
// What is before the trigger is the rest of the ring (all of it once it
// has wrapped).
//
// Configuration: bytes written (cfg_we, cfg_a, cfg_d):
//   00  control: bit 0 arm (restarts a capture), 1 force the trigger,
//       2 stop
//   01  bits 1:0 and 3 the probe set (bit 3 its bit 2), bit 2 EVERY
//   02-03  POST (low byte first)
//   08-0F  MATCH, 10-17  MASK, 18-1F  QMASK (bits 7:0 first); QMATCH is
//       MATCH's, so a qualified capture triggers on what it stores
// Reads (rd_a, rd_q, a clock late):
//   0000  status: bit 31 done, 30 triggered, 29 armed, 28 the ring has
//         wrapped, 27:24 AW - 10, 23:16 the configuration (01h's), 15:0
//         the next entry's index
//   0001  the trigger's entry index
//   4000-7FFF  entries (index in bits 13:0): probes 31:0; 8000-BFFF probes
//         63:32; C000-FFFF the clocks since the previous entry (7:0)
// None of it resets with the machine: a capture can span its reset.
`default_nettype none

module logic_analyzer #(
    parameter int AW = 14               // 2^AW entries (at most 14)
) (
    input  wire         clk,
    input  wire  [63:0] probe [8],

    input  wire         cfg_we,
    input  wire   [4:0] cfg_a,
    input  wire   [7:0] cfg_d,

    input  wire  [15:0] rd_a,
    output logic [31:0] rd_q
);
    logic  [7:0] cfg = 0;
    logic [15:0] post = 0;
    logic [63:0] match = 0, mask = 0, qmask = 0;
    logic        armed = 0, triggered = 0, done = 0, wrapped = 0, force_t = 0;
    logic [AW-1:0] wp = 0, trig_at = 0;    // wp: the next entry's index
    logic [15:0] left = 0;              // entries after the trigger still to store

    (* ram_style = "block" *)
    logic [71:0] mem [2**AW];

    // The probes a clock late (the set's mux off the machine's paths)
    logic [63:0] p, p_last;
    logic [31:0] since;                 // clocks since the last entry
    always_ff @(posedge clk)
        p <= probe[{cfg[3], cfg[1:0]}];

    wire hit = ((p ^ match) & mask) == 0 || force_t;
    wire qual = ((p ^ match) & qmask) == 0;
    wire store = armed && (qual && (cfg[2] || p != p_last) || !triggered && hit);
    wire gap = since > 32'd255;
    wire [AW-1:0] at = gap ? wp + 1'b1 : wp;       // the sample's entry
    wire do_store = store && !cfg_we;

    // The queue to the RAM: entries with their index
    logic [AW+71:0] qe [4];
    logic [1:0]     qh = 0, qt = 0;
    wire            qne = qh != qt;
    always_ff @(posedge clk) begin
        if (do_store) begin
            if (gap) begin
                qe[qt] <= {wp, 8'd0, 32'd0, since - 1'b1};
                qe[qt + 2'd1] <= {at, 8'd1, p};
                qt <= qt + 2'd2;
            end else begin
                qe[qt] <= {at, since[7:0], p};
                qt <= qt + 2'd1;
            end
        end
        if (qne)
            qh <= qh + 1'b1;
    end

    // One port: the queue's writes, else the host's reads
    logic [71:0] q;
    wire  [AW-1:0] ra = qne ? qe[qh][AW+71:72] : rd_a[AW-1:0];
    always_ff @(posedge clk) begin
        if (qne)
            mem[ra] <= qe[qh][71:0];
        q <= mem[ra];
    end

    always_ff @(posedge clk) begin
        if (cfg_we) begin
            case (cfg_a)
            5'h00: begin
                if (cfg_d[0]) begin
                    armed <= 1;
                    triggered <= 0;
                    done <= 0;
                    wrapped <= 0;
                    wp <= 0;
                    since <= 1;
                end
                force_t <= cfg_d[1];
                if (cfg_d[2])
                    armed <= 0;
            end
            5'h01: cfg <= cfg_d;
            5'h02: post[7:0] <= cfg_d;
            5'h03: post[15:8] <= cfg_d;
            default:
                case (cfg_a[4:3])
                2'b01: match[8 * cfg_a[2:0] +: 8] <= cfg_d;
                2'b10: mask[8 * cfg_a[2:0] +: 8] <= cfg_d;
                2'b11: qmask[8 * cfg_a[2:0] +: 8] <= cfg_d;
                default: ;
                endcase
            endcase
        end else if (do_store) begin
            p_last <= p;
            since <= 1;
            wp <= at + 1'b1;
            if (&at || gap && &wp)
                wrapped <= 1;
            if (!triggered) begin
                if (hit) begin
                    triggered <= 1;
                    force_t <= 0;
                    trig_at <= at;
                    left <= post;
                    if (post == 0) begin
                        armed <= 0;
                        done <= 1;
                    end
                end
            end else begin
                left <= left - 1'b1;
                if (left == 1) begin
                    armed <= 0;
                    done <= 1;
                end
            end
        end else if (!(&since))
            since <= since + 1'b1;
    end

    // Reads
    logic [15:0] rd_a_d;
    always_ff @(posedge clk)
        rd_a_d <= rd_a;
    always_comb
        case (rd_a_d[15:14])
        2'd0: rd_q = rd_a_d[0] ? 32'(trig_at) :
                     {done, triggered, armed, wrapped, 4'(AW - 10), cfg, 16'(wp)};
        2'd1: rd_q = q[31:0];
        2'd2: rd_q = q[63:32];
        default: rd_q = {24'd0, q[71:64]};
        endcase
endmodule

`default_nettype wire
