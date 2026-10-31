// A logic analyzer inside the machine: 64 probes (one of four sets, the
// machine's choice of signals) into a ring of 2^AW entries of 72 bits, the
// probes and the clocks since the previous entry (8 bits, saturating). An
// entry is stored each clock (EVERY) or only when the probes change, and at
// least every 255 clocks, so the time between entries is always known.
//
// Armed, it stores into the ring until the trigger: the probes equal MATCH
// where MASK has ones (a mask of zero: the first clock), or FORCE. The
// trigger's clock is always stored; then POST more entries, and it stops
// (done). What is before the trigger is the rest of the ring (all of it
// once it has wrapped).
//
// Configuration: bytes written (cfg_we, cfg_a, cfg_d):
//   00  control: bit 0 arm (restarts a capture), 1 force the trigger,
//       2 stop
//   01  bits 1:0 the probe set, bit 2 EVERY
//   02-03  POST (low byte first)
//   08-0F  MATCH, 10-17  MASK (bits 7:0 first)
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
    input  wire  [63:0] probe [4],

    input  wire         cfg_we,
    input  wire   [4:0] cfg_a,
    input  wire   [7:0] cfg_d,

    input  wire  [15:0] rd_a,
    output logic [31:0] rd_q
);
    logic  [7:0] cfg = 0;
    logic [15:0] post = 0;
    logic [63:0] match = 0, mask = 0;
    logic        armed = 0, triggered = 0, done = 0, wrapped = 0, force_t = 0;
    logic [AW-1:0] wp = 0, trig_at = 0;
    logic [15:0] left = 0;              // entries after the trigger still to store

    (* ram_style = "block" *)
    logic [71:0] mem [2**AW];

    // The probes a clock late (the set's mux off the machine's paths)
    logic [63:0] p, p_last;
    logic  [7:0] since;                 // clocks since the last entry
    always_ff @(posedge clk)
        p <= probe[cfg[1:0]];

    wire hit = ((p ^ match) & mask) == 0 || force_t;
    wire store = armed && (cfg[2] || p != p_last || since == 8'hff || !triggered && hit);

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
                    since <= 0;
                end
                force_t <= cfg_d[1];
                if (cfg_d[2])
                    armed <= 0;
            end
            5'h01: cfg <= cfg_d;
            5'h02: post[7:0] <= cfg_d;
            5'h03: post[15:8] <= cfg_d;
            default:
                if (cfg_a[4:3] == 2'b01)
                    match[8 * cfg_a[2:0] +: 8] <= cfg_d;
                else if (cfg_a[4:3] == 2'b10)
                    mask[8 * cfg_a[2:0] +: 8] <= cfg_d;
            endcase
        end else if (store) begin
            mem[wp] <= {since, p};
            p_last <= p;
            since <= 8'd1;
            wp <= wp + 1'b1;
            if (&wp)
                wrapped <= 1;
            if (!triggered) begin
                if (hit) begin
                    triggered <= 1;
                    force_t <= 0;
                    trig_at <= wp;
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
        end else if (since != 8'hff)
            since <= since + 1'b1;
    end

    // Reads
    logic [71:0] q;
    logic [15:0] rd_a_d;
    always_ff @(posedge clk) begin
        q <= mem[rd_a[AW-1:0]];
        rd_a_d <= rd_a;
    end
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
