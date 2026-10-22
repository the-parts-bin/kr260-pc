// Intel 8253 timer, as XTCE-Blue models it (cache/xtceblue/src/core/Pit.h,
// MIT; MartyPC's measured behaviour). For the cycle-exact XT (docs/M2.md).
//
// Everything happens at CPU clock edges (ce), in the reference's order:
// first the CPU's access in that clock (a write at its T4, the end of a
// read at its T3/Tw), then, every fourth CPU clock, the counters' tick
// (`tick`). A data write is only taken by the next tick, as on the chip.
// rdata is the byte a read of `addr` returns now.
`default_nettype none

module pit8253x (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,         // a CPU clock edge
    input  wire         tick,       // with ce: the counters' clock
    input  wire         wr,         // with ce: write wdata to addr
    input  wire         rd,         // with ce: a read of addr ends
    input  wire   [1:0] addr,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,
    input  wire   [2:0] gate,
    output logic  [2:0] out,
    output logic  [2:0] out_next    // after this edge (for logic acting on it now)
);
    // Counter states
    localparam logic [2:0] WAIT_COUNT = 0, COUNTING = 1, WAIT_GATE = 2, GATE_ROSE = 3,
                           LOAD_DELAY = 4, PULSING = 5;

    typedef struct packed {
        logic [15:0] count;
        logic [15:0] value;
        logic [15:0] latch;
        logic  [7:0] control;
        logic  [7:0] low_byte;
        logic        gate;
        logic        output_;
        logic        first_byte;
        logic        latched;
        logic  [2:0] state;
        logic  [7:0] write_byte;
        logic        have_write_byte;
    } ctr_t;

    ctr_t c [3], c_next [3];

    function automatic ctr_t ctr_reset(ctr_t x);
        x.value = 0;
        x.count = 0;
        x.first_byte = 1;
        x.latched = 0;
        x.output_ = 1;
        x.control = 8'h30;
        x.state = WAIT_COUNT;
        return x;              // gate is not reset (set at construction)
    endfunction

    // read(): returns the byte in .latch's place via rd_value
    function automatic logic [7:0] rd_value(ctr_t x);
        logic [15:0] l;
        l = x.latched ? x.latch : x.count;
        case (x.control[5:4])
        2'b01: return l[7:0];
        2'b10: return l[15:8];
        2'b11: return x.first_byte ? l[7:0] : l[15:8];
        default: return 8'h00;
        endcase
    endfunction

    function automatic ctr_t ctr_read(ctr_t x_in);
        ctr_t x = x_in;
        if (!x.latched)
            x.latch = x.count;
        case (x.control[5:4])
        2'b01, 2'b10: x.latched = 0;
        2'b11:
            if (x.first_byte)
                x.first_byte = 0;
            else begin
                x.first_byte = 1;
                x.latched = 0;
            end
        default: ;
        endcase
        return x;
    endfunction

    function automatic ctr_t count_down(ctr_t x_in);
        ctr_t x = x_in;
        if (!x.control[0])
            x.value = x.value - 16'd1;
        else if (x.value[3:0] != 0)
            x.value = x.value - 16'd1;
        else if (x.value[7:4] != 0)
            x.value = x.value - 16'(16'h10 - 16'd9);
        else if (x.value[11:8] != 0)
            x.value = x.value - 16'(16'h100 - 16'h99);
        else
            x.value = x.value - 16'(16'h1000 - 16'h999);
        return x;
    endfunction

    function automatic ctr_t load(ctr_t x_in, logic [15:0] n);
        ctr_t x = x_in;
        x.count = n;
        case (x.control[3:1])
        3'd0: begin x.state = LOAD_DELAY; x.output_ = 0; end                // mode 0
        3'd1: if (x.state != COUNTING) x.state = LOAD_DELAY;                // mode 1
        3'd2, 3'd6, 3'd3, 3'd7, 3'd4:                                       // modes 2, 3, 4
            if (x.state == WAIT_COUNT) x.state = LOAD_DELAY;
        3'd5: if (x.state != COUNTING) x.state = LOAD_DELAY;                // mode 5
        default: ;
        endcase
        return x;
    endfunction

    function automatic ctr_t control(ctr_t x_in, logic [7:0] d);
        ctr_t x = x_in;
        if (d[5:4] == 0) begin
            x.latch = x.value;
            x.latched = 1;
            return x;
        end
        x.control = d;
        x.first_byte = 1;
        x.latched = 0;
        x.state = WAIT_COUNT;
        x.output_ = d[3:1] != 0;    // mode 0: low, the others high
        return x;
    endfunction

    function automatic ctr_t set_gate(ctr_t x_in, logic g);
        ctr_t x = x_in;
        if (x.gate == g)
            return x;
        case (x.control[3:1])
        3'd1, 3'd5: if (g) x.state = GATE_ROSE;
        3'd2, 3'd6, 3'd3, 3'd7:
            if (!g) x.output_ = 1;
            else x.value = x.count;
        default: ;
        endcase
        x.gate = g;
        return x;
    endfunction

    function automatic ctr_t ctr_tick(ctr_t x_in);
        ctr_t x = x_in;
        case (x.control[3:1])
        3'd0: begin                                             // terminal count
            if (x.state == LOAD_DELAY) begin
                x.state = COUNTING;
                x.value = x.count;
            end else if (x.gate && x.state == COUNTING) begin
                x = count_down(x);
                if (x.value == 0)
                    x.output_ = 1;
            end
        end
        3'd1: begin                                             // one-shot
            if (x.state == LOAD_DELAY)
                x.state = WAIT_GATE;
            else begin
                if (x.state == GATE_ROSE) begin
                    x.output_ = 0;
                    x.value = x.count;
                    x.state = COUNTING;
                end
                x = count_down(x);
                if (x.value == 0) begin
                    x.output_ = 1;
                    x.state = WAIT_GATE;
                end
            end
        end
        3'd2, 3'd6: begin                                       // rate generator
            if (x.state == LOAD_DELAY) begin
                x.state = COUNTING;
                x.value = x.count;
            end else if (x.gate && x.state == COUNTING) begin
                x = count_down(x);
                if (x.value == 1)
                    x.output_ = 0;
                if (x.value == 0) begin
                    x.output_ = 1;
                    x.value = x.count;
                end
            end
        end
        3'd3, 3'd7: begin                                       // square wave
            if (x.state == LOAD_DELAY) begin
                x.state = COUNTING;
                x.value = x.count;
            end else if (x.gate && x.state == COUNTING) begin
                if (x.value[0]) begin
                    if (!x.output_) begin
                        x = count_down(x);
                        x = count_down(x);
                    end
                end else
                    x = count_down(x);
                x = count_down(x);
                if (x.value == 0) begin
                    x.output_ = !x.output_;
                    x.value = x.count;
                end
            end
        end
        3'd4: begin                                             // software strobe
            if (x.state == LOAD_DELAY) begin
                x.state = COUNTING;
                x.value = x.count;
            end else begin
                if (x.state == PULSING) begin
                    x.output_ = 1;
                    x.state = WAIT_COUNT;
                end
                if (x.gate && x.state == COUNTING) begin
                    x = count_down(x);
                    if (x.value == 0) begin
                        x.output_ = 0;
                        x.state = PULSING;
                    end
                end
            end
        end
        default: begin                                          // hardware strobe
            if (x.state == LOAD_DELAY)
                x.state = WAIT_GATE;
            else begin
                if (x.state == PULSING) begin
                    x.output_ = 1;
                    x.state = WAIT_COUNT;
                end
                if (x.state == GATE_ROSE) begin
                    x.output_ = 0;
                    x.value = x.count;
                    x.state = COUNTING;
                end
                if (x.state == COUNTING) begin
                    x = count_down(x);
                    if (x.value == 1)
                        x.output_ = 0;
                    if (x.value == 0) begin
                        x.output_ = 1;
                        x.state = WAIT_GATE;
                    end
                end
            end
        end
        endcase
        if (x.have_write_byte) begin
            x.have_write_byte = 0;
            case (x.control[5:4])
            2'b01: x = load(x, {8'h00, x.write_byte});
            2'b10: x = load(x, {x.write_byte, 8'h00});
            2'b11:
                if (x.first_byte) begin
                    x.low_byte = x.write_byte;
                    x.first_byte = 0;
                end else begin
                    x = load(x, {x.write_byte, x.low_byte});
                    x.first_byte = 1;
                end
            default: ;
            endcase
        end
        return x;
    endfunction

    always_comb begin
        for (int i = 0; i < 3; i++)
            c_next[i] = c[i];
        if (ce) begin
            // The bus (setGate) acts before the CPU's access
            for (int i = 0; i < 3; i++)
                c_next[i] = set_gate(c_next[i], gate[i]);
            if (wr) begin
                if (addr == 3) begin
                    if (wdata[7:6] != 2'b11)
                        c_next[wdata[7:6]] = control(c_next[wdata[7:6]], {2'b00, wdata[5:0]});
                end else begin
                    c_next[addr].write_byte = wdata;
                    c_next[addr].have_write_byte = 1;
                end
            end
            if (rd && addr != 3)
                c_next[addr] = ctr_read(c_next[addr]);
            if (tick)
                for (int i = 0; i < 3; i++)
                    c_next[i] = ctr_tick(c_next[i]);
        end
    end

    always_ff @(posedge clk) begin
        if (rst)
            for (int i = 0; i < 3; i++) begin
                c[i] <= ctr_reset('0);
                c[i].gate <= 1;
            end
        else
            for (int i = 0; i < 3; i++)
                c[i] <= c_next[i];
    end

    assign rdata = addr == 3 ? 8'hff : rd_value(c[addr]);
    always_comb
        for (int i = 0; i < 3; i++) begin
            out[i] = c[i].output_;
            out_next[i] = c_next[i].output_;
        end
endmodule

`default_nettype wire
