// The XT system board's 8255 and the logic around it, as XTCE-Blue models
// them (cache/xtceblue/src/core/Ppi.h and Bus.h's updatePPI() and speaker
// handling, MIT). For the cycle-exact XT (docs/M2.md); the IBM 5160 wiring:
//   A (in)  keyboard shift register      B (out) 0 timer 2 gate, 1 speaker,
//   C (in)  0-3 switch block 1 (PB3      3 switch half, 6 keyboard clock,
//           selects the half), 4 speaker 7 keyboard clear (and IRQ1)
//           output, 5 timer 2 output
// Only the 8255's mode 0 is modelled (the XT uses mode 99h).
//
// Everything happens at CPU clock edges (ce): the CPU's access in that clock,
// then the speaker delay and timer 2's output change (at PIT ticks), as in
// the reference's Bus::tick(). b_now and gate2_now are port B and timer 2's
// gate after this edge's access, for the PIT ticking at the same edge.
`default_nettype none

module xt_ppi (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,
    input  wire         wr,             // with ce: CPU write (its T4)
    input  wire         rd,             // with ce: CPU read ends
    input  wire   [1:0] addr,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,
    input  wire   [7:0] sw1,
    input  wire   [7:0] kbd_data,       // the keyboard shift register
    input  wire         pit_tick,
    input  wire         pit_out2,       // after this edge's tick
    output logic  [7:0] b_now,
    output logic        gate2_now,
    output logic  [7:0] port_b,
    output logic        speaker         // the speaker's output (timer 2 AND PB1)
);
    typedef struct packed {
        logic [7:0] mode;
        logic [7:0] a, b, c;
        logic [7:0] c_lines;
        logic       updated;            // updatePPI() has run (timer 2's gate)
        logic       counter2_output;
        logic       speaker_mask;
        logic       speaker_output;
        logic       next_speaker_output;
        logic [1:0] speaker_cycle;
    } st_t;

    st_t s, n;

    // setSpeakerOutput()
    function automatic st_t set_speaker_output(st_t x_in);
        st_t x = x_in;
        logic o;
        o = !(x.counter2_output && x.speaker_mask);
        if (x.next_speaker_output != o) begin
            if (x.speaker_output == o)
                x.speaker_cycle = 0;
            else
                x.speaker_cycle = o ? 2'd3 : 2'd2;
            x.next_speaker_output = o;
        end
        return x;
    endfunction

    // updatePPI() (the keyboard and IRQ1 parts are the keyboard's)
    function automatic st_t update_ppi(st_t x_in);
        st_t x = x_in;
        x.updated = 1;
        if (x.b[1] != x.speaker_mask) begin
            x.speaker_mask = x.b[1];
            x = set_speaker_output(x);
        end
        x.c_lines[3:0] = x.b[3] ? sw1[7:4] : sw1[3:0];
        return x;
    endfunction

    function automatic logic [7:0] read_value(st_t x, logic [1:0] a);
        logic [7:0] c;
        case (a)
        2'd0: return x.mode[4] ? kbd_data : x.a;        // mode 0
        2'd1: return x.mode[1] ? 8'hff : x.b;
        2'd2: begin
            c = x.c;
            if (x.mode[3])
                c = {x.c_lines[7:4], c[3:0]};
            if (x.mode[0])
                c = {c[7:4], x.c_lines[3:0]};
            return c & 8'h3f;
        end
        default: return x.mode;
        endcase
    endfunction

    always_comb begin
        n = s;
        if (ce) begin
            if (wr) begin
                case (addr)
                2'd0: n.a = wdata;
                2'd1: n.b = wdata;
                2'd2: n.c = wdata;
                default:
                    if (wdata[7]) begin
                        n.mode = wdata;
                        n.a = 0;
                        n.b = 0;
                        n.c = 0;
                    end else if (!wdata[0])
                        n.c[wdata[3:1]] = 0;
                    else
                        n.c[wdata[3:1]] = 1;
                endcase
                n = update_ppi(n);
            end
            if (rd)
                n = update_ppi(n);
        end
    end
    assign b_now = n.b;
    assign gate2_now = n.updated ? n.b[0] : 1'b1;

    // Bus::tick(): timer 2's output (at PIT ticks), the speaker delay
    st_t t;
    always_comb begin
        t = n;
        if (ce) begin
            if (pit_tick && pit_out2 != t.counter2_output) begin
                t.counter2_output = pit_out2;
                t = set_speaker_output(t);
                t.c_lines[5] = pit_out2;
                t = update_ppi(t);
            end
            if (t.speaker_cycle != 0) begin
                t.speaker_cycle = t.speaker_cycle - 1'b1;
                if (t.speaker_cycle == 0) begin
                    t.speaker_output = t.next_speaker_output;
                    t.c_lines[4] = t.speaker_output;
                    t = update_ppi(t);
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            s <= '0;
            s.mode <= 8'h99;
            s.c_lines <= 8'hff;
        end else
            s <= t;
    end

    assign rdata = read_value(s, addr);
    assign port_b = s.b;
    assign speaker = s.counter2_output && s.speaker_mask;
endmodule

`default_nettype wire
