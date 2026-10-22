// Intel 8259 interrupt controller, as XTCE-Blue models it
// (cache/xtceblue/src/core/Pic.h, MIT). For the cycle-exact XT (docs/M2.md).
//
// Per CPU clock edge (ce), in the reference's order: the CPU's access in
// that clock (a port write at its T4, a read or an interrupt acknowledge
// ending at its T3/Tw) and IRQ lines that this access drops (irq_clr_now,
// as the keyboard clear does), then interruptPending() - whose result is
// the CPU's interrupt line for that clock (int_now) - then the IRQ line
// changes of the board's tick (irq, levels; a change is a setIRQLine()).
// rdata is what a read (or acknowledge) of the current kind returns now.
`default_nettype none

module pic8259x (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,
    input  wire         wr,
    input  wire         rd,
    input  wire         inta,           // an interrupt acknowledge read ends
    input  wire         addr,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,          // for rd (port addr) or inta
    output logic        int_now,
    input  wire   [7:0] irq_clr_now,
    input  wire   [7:0] irq
);
    localparam logic [1:0] INIT_NONE = 0, INIT_ICW2 = 1, INIT_ICW3 = 2, INIT_ICW4 = 3;

    typedef struct packed {
        logic       selection_dirty;
        logic       interrupt_pending;
        logic [2:0] interrupt_;
        logic [7:0] irr, imr, isr;
        logic [7:0] icw1, icw2, icw3, icw4, ocw3;
        logic [7:0] lines;
        logic [1:0] acknowledged_bytes;
        logic [2:0] priority_;
        logic       special_mask_mode;
        logic       rotate_aeoi;
        logic [1:0] init_state;
        logic [7:0] ret;                // function results
        logic       found;
    } st_t;

    st_t s, n;

    function automatic logic cascade_mode(st_t x);   return !x.icw1[1]; endfunction
    function automatic logic level_triggered(st_t x); return x.icw1[3]; endfunction
    function automatic logic i86_mode(st_t x);       return x.icw4[0]; endfunction
    function automatic logic auto_eoi(st_t x);       return x.icw4[1]; endfunction
    function automatic logic slave_on(st_t x, logic [2:0] ch);
        return cascade_mode(x) && x.icw4[7:6] == 2'b11 && x.icw3[ch];
    endfunction

    // findBestInterrupt(): .found, the number in .ret; moves interrupt_ along
    function automatic st_t find_best(st_t x_in);
        st_t x = x_in;
        logic [2:0] k;
        logic sl, done;
        k = x.priority_;
        x.found = 0;
        done = 0;
        for (int i = 0; i < 8; i++) begin
            if (!done) begin
                sl = x.icw4[4] && slave_on(x, k);
                if (x.isr[k] && !x.special_mask_mode && !sl)
                    done = 1;
                else if (x.irr[k] && !x.imr[k] && (!x.isr[k] || sl)) begin
                    x.found = 1;
                    x.ret = {5'd0, k};
                    done = 1;
                end else if (x.isr[k] && !x.special_mask_mode && sl)
                    done = 1;
                else begin
                    k = k + 1'b1;
                    x.interrupt_ = k;
                end
            end
        end
        return x;
    endfunction

    // acknowledge()
    function automatic st_t acknowledge(st_t x_in);
        st_t x = x_in;
        logic [2:0] i;
        x.selection_dirty = 1;
        x = find_best(x);
        if (!x.found)
            x.interrupt_ = 7;
        else begin
            i = x.ret[2:0];
            x.isr[i] = 1;
            if (!level_triggered(x))
                x.irr[i] = 0;
        end
        return x;
    endfunction

    // nonSpecificEOI()
    function automatic st_t non_specific_eoi(st_t x_in, logic rotate);
        st_t x = x_in;
        logic [2:0] k;
        logic done;
        k = x.priority_;
        done = 0;
        for (int i = 0; i < 8; i++) begin
            if (!done) begin
                if (x.isr[k]) begin
                    x.isr[k] = 0;
                    if (rotate)
                        x.priority_ = k + 1'b1;
                    done = 1;
                end
                k = k + 1'b1;
            end
        end
        return x;
    endfunction

    function automatic st_t check_icw4(st_t x_in);
        st_t x = x_in;
        x.init_state = x.icw1[0] ? INIT_ICW4 : INIT_NONE;
        return x;
    endfunction

    // write()
    function automatic st_t pic_write(st_t x_in, logic a, logic [7:0] d);
        st_t x = x_in;
        x.selection_dirty = 1;
        if (!a) begin
            if (d[4]) begin
                x.icw1 = d;
                x.irr = level_triggered(x) ? x.lines : 8'd0;
                x.init_state = INIT_ICW2;
                x.imr = 0;
                x.isr = 0;
                x.icw2 = 0;
                x.icw3 = 0;
                x.icw4 = 0;
                x.ocw3 = 0;
                x.acknowledged_bytes = 0;
                x.priority_ = 0;
                x.rotate_aeoi = 0;
                x.special_mask_mode = 0;
                x.interrupt_ = 0;
                x.interrupt_pending = 0;
            end else if (!d[3]) begin
                case (d[7:5])
                3'd0: x.rotate_aeoi = 0;
                3'd1: x = non_specific_eoi(x, 0);
                3'd3: x.isr[d[2:0]] = 0;
                3'd4: x.rotate_aeoi = 1;
                3'd5: x = non_specific_eoi(x, 1);
                3'd6: x.priority_ = d[2:0] + 1'b1;
                3'd7: if (x.isr[d[2:0]]) begin
                    x.isr[d[2:0]] = 0;
                    x.priority_ = d[2:0] + 1'b1;
                end
                default: ;
                endcase
            end else begin
                x.ocw3 = d;
                if (d[6])
                    x.special_mask_mode = d[5];
            end
        end else begin
            case (x.init_state)
            INIT_ICW2: begin
                x.icw2 = d;
                if (cascade_mode(x))
                    x.init_state = INIT_ICW3;
                else
                    x = check_icw4(x);
            end
            INIT_ICW3: begin
                x.icw3 = d;
                x = check_icw4(x);
            end
            INIT_ICW4: begin
                x.icw4 = d;
                x.init_state = INIT_NONE;
            end
            default: x.imr = d;
            endcase
        end
        return x;
    endfunction

    // interruptPending()
    function automatic st_t interrupt_pending(st_t x_in);
        st_t x = x_in;
        if (x.selection_dirty) begin
            x = find_best(x);
            x.interrupt_pending = x.found;
            x.selection_dirty = 0;
        end
        return x;
    endfunction

    // read(): the value in .ret
    function automatic st_t pic_read(st_t x_in, logic a);
        st_t x = x_in;
        if (x.ocw3[2]) begin
            x = acknowledge(x);
            x = interrupt_pending(x);
            x.ret = (x.interrupt_pending ? 8'h80 : 8'h00) + {5'd0, x.interrupt_};
        end else if (!a)
            x.ret = x.ocw3[0] ? x.isr : x.irr;
        else
            x.ret = x.imr;
        return x;
    endfunction

    // interruptAcknowledge(): the value in .ret
    function automatic st_t pic_inta(st_t x_in);
        st_t x = x_in;
        x.selection_dirty = 1;
        if (x.acknowledged_bytes == 0) begin
            x = acknowledge(x);
            x.acknowledged_bytes = 1;
            x.ret = i86_mode(x) ? 8'hff : 8'hcd;
        end else if (i86_mode(x)) begin
            x.acknowledged_bytes = 0;
            if (auto_eoi(x))
                x = non_specific_eoi(x, x.rotate_aeoi);
            x.interrupt_pending = 0;
            x.ret = slave_on(x, x.interrupt_) ? 8'hff : {5'd0, x.interrupt_} + (x.icw2 & 8'hf8);
        end else if (x.acknowledged_bytes == 1) begin
            x.acknowledged_bytes = 2;
            if (slave_on(x, x.interrupt_))
                x.ret = 8'hff;
            else if (x.icw1[2])
                x.ret = ({5'd0, x.interrupt_} << 2) + (x.icw1 & 8'he0);
            else
                x.ret = ({5'd0, x.interrupt_} << 3) + (x.icw1 & 8'hc0);
        end else begin
            x.acknowledged_bytes = 0;
            if (auto_eoi(x))
                x = non_specific_eoi(x, x.rotate_aeoi);
            x.interrupt_pending = 0;
            x.ret = slave_on(x, x.interrupt_) ? 8'hff : x.icw2;
        end
        return x;
    endfunction

    // setIRQLine()
    function automatic st_t set_irq_line(st_t x_in, logic [2:0] line, logic state);
        st_t x = x_in;
        logic [7:0] old_irr, old_lines;
        old_irr = x.irr;
        old_lines = x.lines;
        if (state) begin
            if (level_triggered(x) || !x.lines[line])
                x.irr[line] = 1;
            x.lines[line] = 1;
        end else begin
            x.irr[line] = 0;
            x.lines[line] = 0;
        end
        if (x.irr != old_irr || x.lines != old_lines)
            x.selection_dirty = 1;
        return x;
    endfunction

    st_t a;     // after the CPU's access
    always_comb begin
        a = s;
        if (ce) begin
            if (wr)
                a = pic_write(a, addr, wdata);
            if (rd)
                a = pic_read(a, addr);
            if (inta)
                a = pic_inta(a);
            for (int i = 0; i < 8; i++)
                if (irq_clr_now[i])
                    a = set_irq_line(a, 3'(i), 0);
        end
        n = a;
        if (ce) begin
            n = interrupt_pending(n);
            for (int i = 0; i < 8; i++)
                if (irq[i] != n.lines[i])
                    n = set_irq_line(n, 3'(i), irq[i]);
        end
    end
    assign int_now = interrupt_pending(a).interrupt_pending;

    always_ff @(posedge clk) begin
        if (rst) begin
            s <= '0;
            s.selection_dirty <= 1;
        end else
            s <= n;
    end

    // The byte the CPU takes: computed on the current state, as the access
    // at this edge will return it
    st_t r;
    always_comb begin
        r = s;
        if (inta)
            r = pic_inta(r);
        else
            r = pic_read(r, addr);
    end
    assign rdata = r.ret;
endmodule

`default_nettype wire
