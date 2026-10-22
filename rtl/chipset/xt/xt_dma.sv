// The XT system board's DMA: an Intel 8237 and the board logic that hands
// it the bus, as XTCE-Blue models them (cache/xtceblue/src/core/Dmac.h and
// Bus.h, MIT; MartyPC's research). For the cycle-exact XT (docs/M2.md).
//
// Everything happens at CPU clock edges (ce), in the order of the
// reference's Bus::tick() after the CPU's clock: the CPU's access to the
// 8237 in that clock, then the refresh request from PIT counter 1, the
// floppy's request, and the arbitration state machine:
//
//   idle -> DREQ -> HRQ (waits for the CPU's bus to be passive, unlocked
//   and not in an I/O wait) -> AEN -> S0 -> S1 -> S2 (transfer) -> S3 ->
//   S4 -> delayed T1 -> T2 -> T3 -> idle
//
// READY to the CPU is low from S1 to delayed T2, and for on-board I/O until
// the 4th clock of the access (the board's I/O wait state). A CPU access can
// still complete in AEN and S0, so the RAM's address is the DMA's
// (mem_owner) only in S1 and S2; a channel 2 transfer happens at S2: memory
// to the floppy (fdc_ack with mem_rdata) or the floppy to memory (mem_we
// with fdc_wdata).
`default_nettype none

module xt_dma (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,             // CPU clock edge

    // The CPU's bus in the clock ending at this edge
    input  wire         cpu_t1,         // it executed T1: an access starts
    input  wire   [2:0] cpu_status,     // that access's type (S2-S0)
    input  wire  [19:0] cpu_address,
    input  wire         cpu_passive_or_halt,    // at the end of the clock
    input  wire         cpu_lock,
    input  wire         wr,             // an 8237 write (ports 00-0F) at T4
    input  wire         rd,             // an 8237 read ends
    input  wire   [3:0] addr,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,
    input  wire   [3:0] page [4],       // page registers per channel

    output logic        ready,          // READY for the next CPU clock

    // Requests: PIT counter 1 (after this edge's tick), the floppy
    input  wire         pit_tick,
    input  wire         pit_out1,
    input  wire         fdc_drq,

    // Transfers
    output logic        aen,
    output logic        mem_owner,      // the RAM's address is dma_addr (S1, S2)
    output logic [19:0] dma_addr,
    input  wire   [7:0] mem_rdata,
    output logic        mem_we,         // write mem_wdata at mem_waddr
    output logic [19:0] mem_waddr,
    output logic  [7:0] mem_wdata,
    output logic        fdc_ack,        // with fdc_rdata: a byte for the floppy
    output logic  [7:0] fdc_rdata,
    input  wire   [7:0] fdc_wdata,      // the floppy's byte for memory
    output logic        fdc_tc,
    output logic        dack0
);
    localparam logic [3:0] S_IDLE = 0, S_DREQ = 1, S_HRQ = 2, S_AEN = 3, S_0 = 4, S_1 = 5, S_2 = 6,
                           S_3 = 7, S_4 = 8, S_DT1 = 9, S_DT2 = 10, S_DT3 = 11, S_WAIT = 12;
    localparam logic [2:0] B_IOR = 1, B_IOW = 2;

    typedef struct packed {
        logic [15:0] base_address;
        logic [15:0] base_word_count;
        logic [15:0] current_address;
        logic [15:0] current_word_count;
        logic  [7:0] mode;
        logic        tc;
    } ch_t;

    typedef struct packed {
        logic [3:0][$bits(ch_t)-1:0] ch;
        logic  [7:0] status;
        logic  [7:0] command;
        logic  [7:0] temporary;
        logic  [7:0] mask;
        logic  [7:0] request;
        logic        flip_flop;
        logic        channel_on;        // channel_ != -1
        logic  [1:0] channel;
        logic  [1:0] priority_channel;
        // Board (Bus.h)
        logic  [3:0] state;
        logic        passive_or_halt;
        logic        previous_passive_or_halt;
        logic        last_non_dma_ready;
        logic        last_counter1;
        logic        last_fdc_drq;
        logic  [2:0] bus_status;
        logic [19:0] address;
        logic  [7:0] cycle;
        logic        lock;
    } st_t;

    st_t s, n;

    function automatic ch_t get_ch(st_t x, logic [1:0] i);
        return ch_t'(x.ch[i]);
    endfunction

    function automatic st_t put_ch(st_t x_in, logic [1:0] i, ch_t c);
        st_t x = x_in;
        x.ch[i] = c;
        return x;
    endfunction

    // setRequest()
    function automatic st_t set_request(st_t x_in, logic [1:0] line, logic active);
        st_t x = x_in;
        if (active) begin
            x.request[line] = 1;
            x.status[4 + line] = 1;
        end else begin
            x.request[line] = 0;
            x.status[4 + line] = 0;
        end
        return x;
    endfunction

    // setDMARequestLine()
    function automatic st_t set_dma_request_line(st_t x, logic [1:0] line, logic state);
        return set_request(x, line, state != x.command[6]);
    endfunction

    function automatic st_t dmac_reset(st_t x_in);
        st_t x = x_in;
        for (int i = 0; i < 4; i++)
            x.ch[i] = '0;
        x.status = 0;
        x.command = 0;
        x.temporary = 0;
        x.mask = 8'h0f;
        x.request = 0;
        x.flip_flop = 0;
        x.channel_on = 0;
        return x;
    endfunction

    // write()
    function automatic st_t dmac_write(st_t x_in, logic [3:0] a, logic [7:0] d);
        st_t x = x_in;
        ch_t c;
        c = get_ch(x, a[2:1]);
        case (a)
        4'h0, 4'h2, 4'h4, 4'h6: begin
            if (!x.flip_flop) begin
                c.base_address[7:0] = d;
                c.current_address[7:0] = d;
            end else begin
                c.base_address[15:8] = d;
                c.current_address[15:8] = d;
            end
            x = put_ch(x, a[2:1], c);
            x.flip_flop = !x.flip_flop;
        end
        4'h1, 4'h3, 4'h5, 4'h7: begin
            c.tc = 0;
            if (!x.flip_flop) begin
                c.base_word_count[7:0] = d;
                c.current_word_count[7:0] = d;
            end else begin
                c.base_word_count[15:8] = d;
                c.current_word_count[15:8] = d;
            end
            x = put_ch(x, a[2:1], c);
            x.flip_flop = !x.flip_flop;
        end
        4'h8: x.command = d;
        4'h9: x = set_request(x, d[1:0], d[2]);
        4'ha: if (d[2]) x.mask[d[1:0]] = 1; else x.mask[d[1:0]] = 0;
        4'hb: begin
            c = get_ch(x, d[1:0]);
            c.mode = d;
            x = put_ch(x, d[1:0], c);
        end
        4'hc: x.flip_flop = 0;
        4'hd: x = dmac_reset(x);
        4'he: x.mask = 0;
        default: x.mask = d;            // 0F
        endcase
        return x;
    endfunction

    // read(): the value
    function automatic logic [7:0] dmac_read_value(st_t x, logic [3:0] a);
        ch_t c;
        c = get_ch(x, a[2:1]);
        case (a)
        4'h0, 4'h2, 4'h4, 4'h6: return x.flip_flop ? c.current_address[15:8] : c.current_address[7:0];
        4'h1, 4'h3, 4'h5, 4'h7: return x.flip_flop ? c.current_word_count[15:8] : c.current_word_count[7:0];
        4'h8: return x.status;
        4'hd: return x.temporary;
        default: return 8'hff;
        endcase
    endfunction

    // read(): the effect
    function automatic st_t dmac_read(st_t x_in, logic [3:0] a);
        st_t x = x_in;
        if (a < 8)
            x.flip_flop = !x.flip_flop;
        return x;
    endfunction

    // getHoldRequestLine(): picks a channel; the result in .ret
    function automatic st_t get_hold_request(st_t x_in, output logic hrq);
        st_t x = x_in;
        logic [1:0] channel;
        hrq = 0;
        if (x.channel_on) begin
            hrq = 1;
            return x;
        end
        if (x.command[2])
            return x;
        for (int i = 0; i < 4; i++) begin
            channel = 2'(i);
            if (x.command[4])
                channel = channel + x.priority_channel;
            if (!hrq && x.request[channel]) begin
                x.channel_on = 1;
                x.channel = channel;
                x.priority_channel = channel + 1'b1;
                hrq = 1;
            end
        end
        return x;
    endfunction

    // service()
    function automatic st_t service(st_t x_in);
        st_t x = x_in;
        ch_t c;
        if (!x.channel_on)
            return x;
        c = get_ch(x, x.channel);
        if (!c.tc || c.mode[4]) begin
            // incrementAddress()
            if (!c.mode[5])
                c.current_address = c.current_address + 16'd1;
            else
                c.current_address = c.current_address - 16'd1;
            c.current_word_count = c.current_word_count - 16'd1;
            if (c.current_word_count == 16'hffff) begin
                c.tc = 1;
                if (c.mode[4]) begin
                    c.current_address = c.base_address;
                    c.current_word_count = c.base_word_count;
                end else
                    c.current_word_count = 0;
            end
        end
        if (c.tc)
            x.status[x.channel] = 1;
        x = put_ch(x, x.channel, c);
        return x;
    endfunction

    function automatic logic dma_ready(st_t x);
        return !(x.state inside {S_1, S_2, S_3, S_WAIT, S_4, S_DT1, S_DT2});
    endfunction

    function automatic logic non_dma_ready(st_t x);
        if (x.bus_status == B_IOR || x.bus_status == B_IOW)
            return x.cycle > 2;
        return 1;
    endfunction

    function automatic logic is_dack0(st_t x);
        return x.state inside {S_1, S_2, S_3, S_WAIT};
    endfunction

    // What happens at S2 for channel 2 (the floppy)
    logic       xfer_fdc, xfer_read;
    logic [19:0] cur_addr;

    always_comb begin
        logic hrq;
        ch_t c;
        hrq = 0;
        c = '0;
        n = s;
        xfer_fdc = 0;
        xfer_read = 0;
        if (ce) begin
            // The CPU's clock: its access to the 8237, its new bus cycle
            if (wr)
                n = dmac_write(n, addr, wdata);
            if (rd)
                n = dmac_read(n, addr);
            if (cpu_t1) begin
                n.bus_status = cpu_status;
                n.address = cpu_address;
                n.cycle = 0;
            end
            n.passive_or_halt = cpu_passive_or_halt;
            n.lock = cpu_lock;

            // Bus::tick()
            if (pit_tick) begin
                if (pit_out1 && !n.last_counter1 && !is_dack0(n))
                    n = set_dma_request_line(n, 2'd0, 1);
                n.last_counter1 = pit_out1;
            end
            if (fdc_drq != n.last_fdc_drq) begin
                n = set_dma_request_line(n, 2'd2, fdc_drq);
                n.last_fdc_drq = fdc_drq;
            end
            if (n.bus_status != B_IOW || (n.address[9:0] & 10'h3e0) != 0)
                n.last_non_dma_ready = non_dma_ready(n);
            case (n.state)
            S_IDLE: begin
                n = get_hold_request(n, hrq);
                if (hrq)
                    n.state = S_DREQ;
            end
            S_DREQ: n.state = S_HRQ;
            S_HRQ:
                if ((n.passive_or_halt || n.previous_passive_or_halt) && !n.lock && n.last_non_dma_ready)
                    n.state = S_AEN;
            S_AEN: n.state = S_0;
            S_0: begin
                n = set_dma_request_line(n, 2'd0, 0);
                n.state = S_1;
            end
            S_1: n.state = S_2;
            S_2: begin
                if (n.channel_on && n.channel == 2'd2) begin
                    c = get_ch(n, 2'd2);
                    xfer_fdc = c.mode[3:2] == 2'b10 || c.mode[3:2] == 2'b01;
                    xfer_read = c.mode[3:2] == 2'b10;
                end
                n = service(n);
                n.state = S_3;
            end
            S_3: n.state = S_4;
            S_4: begin
                n.state = S_DT1;
                n.channel_on = 0;       // dmaCompleted()
            end
            S_DT1: begin
                n.state = S_DT2;
                n.cycle = 0;
            end
            S_DT2: n.state = S_DT3;
            S_DT3: n.state = S_IDLE;
            default: ;
            endcase
            n.previous_passive_or_halt = n.passive_or_halt;
            n.last_non_dma_ready = non_dma_ready(n);
            n.cycle = n.cycle == 8'hff ? n.cycle : n.cycle + 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            s <= '0;
            s.mask <= 8'h0f;
            s.passive_or_halt <= 1;
            s.previous_passive_or_halt <= 1;
            s.last_non_dma_ready <= 1;
            s.last_counter1 <= 1;
            s.bus_status <= 3'd7;
            s.state <= S_IDLE;
        end else
            s <= n;
    end

    // Outputs
    assign rdata = dmac_read_value(s, addr);
    assign ready = dma_ready(s) && non_dma_ready(s);
    assign aen = s.state inside {S_AEN, S_0, S_1, S_2, S_3, S_WAIT, S_4};
    assign dack0 = is_dack0(s);
    assign mem_owner = s.state inside {S_1, S_2};
    always_comb begin
        ch_t c;
        c = get_ch(s, s.channel);
        cur_addr = {page[s.channel], c.current_address};
    end
    assign dma_addr = cur_addr;

    // Channel 2 at S2: the memory side at this edge (the address has been on
    // the RAM since AEN, so mem_rdata is the byte), the floppy side after it
    always_ff @(posedge clk) begin
        mem_we <= 0;
        fdc_ack <= 0;
        fdc_tc <= 0;
        if (ce && xfer_fdc) begin
            fdc_ack <= 1;
            fdc_tc <= get_ch(n, 2'd2).tc;
            if (xfer_read)
                fdc_rdata <= mem_rdata;
            else begin
                mem_we <= 1;
                mem_waddr <= cur_addr;      // before service() moved it
                mem_wdata <= fdc_wdata;
            end
        end
    end
endmodule

`default_nettype wire
