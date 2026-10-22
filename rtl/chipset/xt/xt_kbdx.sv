// The XT keyboard and its shift register on the system board, as XTCE-Blue
// models them (cache/xtceblue/src/core/Keyboard.h and Bus.h, MIT), for the
// cycle-exact XT (docs/M2.md). The keyboard's bytes come from the host
// (byte channel 0) instead of SDL.
//
// Per CPU clock edge (ce), in the reference's order:
//   - the CPU's PPI access (ppi_access, with port B as it now is): PB6 is the
//     keyboard's clock line - pulling it low arms a reset, and once it is
//     high again the keyboard answers AAh; PB7 clears the shift register and
//     IRQ1 (irq_clear_now, before the CPU's interrupt check of this clock);
//   - every 16384 CPU clocks the keyboard's slow tick: with PB6 high, IRQ1
//     low and PB7 low, the next byte (AAh after a reset, else the host's)
//     goes into the shift register and raises IRQ1.
`default_nettype none

module xt_kbdx (
    input  wire        clk,
    input  wire        rst,
    input  wire        ce,
    input  wire        ppi_access,      // with ce: the CPU accessed the PPI
    input  wire  [7:0] pb,              // port B after this clock's access
    output logic       irq_clear_now,   // with ce: PB7 clears IRQ1 now

    input  wire        host_valid,
    input  wire  [7:0] host_data,
    output logic       host_ready,

    output logic [7:0] data,            // the shift register (port A)
    output logic       irq              // IRQ1
);
    typedef struct packed {
        logic        clock_line;
        logic        last_kb_disabled;
        logic        send_reset;
        logic        resetting;
        logic [15:0] low_ticks;
        logic [15:0] high_ticks;
        logic [13:0] ticks;             // the bus's _ticks mod 16384
        logic  [7:0] a_lines;
        logic        irq;
        logic        have_code;         // a host byte waiting (scan_codes_)
        logic  [7:0] code;
    } st_t;

    st_t s, n;

    // setClockLineState()
    function automatic st_t set_clock_line(st_t x_in, logic state);
        st_t x = x_in;
        if (!state && x.clock_line) begin
            x.resetting = 1;
            x.low_ticks = 0;
        end else if (state && !x.clock_line) begin
            if (x.low_ticks >= 10)
                x.resetting = 1;
            x.high_ticks = 0;
        end
        x.clock_line = state;
        return x;
    endfunction

    always_comb begin
        n = s;
        irq_clear_now = 0;
        host_ready = 0;
        if (ce) begin
            // updatePPI() at the CPU's access
            if (ppi_access) begin
                if (!pb[6] != n.last_kb_disabled) begin
                    n = set_clock_line(n, pb[6]);
                    n.last_kb_disabled = !pb[6];
                end
                if (pb[7]) begin
                    irq_clear_now = 1;
                    n.irq = 0;
                    n.a_lines = 0;
                end
            end
            // Bus::tick()
            n.ticks = n.ticks + 1'b1;
            if (n.ticks == 0) begin
                // Keyboard::tick()
                if (!n.clock_line)
                    n.low_ticks = n.low_ticks == 16'hffff ? n.low_ticks : n.low_ticks + 1'b1;
                else begin
                    n.high_ticks = n.high_ticks == 16'hffff ? n.high_ticks : n.high_ticks + 1'b1;
                    if (n.resetting && n.high_ticks >= 1) begin
                        n.send_reset = 1;
                        n.resetting = 0;
                    end
                end
                // (the keyboard is IRQ1's only source: its level is the line)
                if (pb[6] && !n.irq && (n.send_reset || n.have_code)) begin
                    // getScanCode() takes the byte even while PB7 discards it
                    if (!pb[7]) begin
                        n.a_lines = n.send_reset ? 8'haa : n.code;
                        n.irq = 1;
                    end
                    if (n.send_reset)
                        n.send_reset = 0;
                    else
                        n.have_code = 0;
                end
            end
        end
        // Host bytes queue up (one held here; the channel's FIFO holds more)
        if (!n.have_code && host_valid) begin
            host_ready = 1;
            n.have_code = 1;
            n.code = host_data;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            s <= '0;
            s.last_kb_disabled <= 1;
        end else
            s <= n;
    end

    assign data = s.a_lines;
    assign irq = s.irq;
endmodule

`default_nettype wire
