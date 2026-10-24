// IBM PC/AT (5170) class machine (docs/M4.md): the SPK286 80286 core
// (cache/spk286, MIT) on a 16-bit system bus.
//
// Stage B of the bring-up: the CPU, RAM, the BIOS ROM, and the AT system
// board's chips: two 8259s in cascade (KF8259; master 20h, slave A0h on its
// IRQ2), the 8254 timer (KF8253 at 40h; counter 0 IRQ0, 1 the refresh
// request, 2 the speaker), port 61h (speaker, the refresh toggle the BIOS
// times with), the MC146818 RTC with CMOS RAM at 70h/71h (its periodic
// interrupt on IRQ8; 70h bit 7 is the NMI mask), the 8042 keyboard
// controller at 60h/64h (IRQ1, the A20 gate, the CPU reset), port 80h for
// POST codes. DMA, the disks and video come next (docs/M4.md).
//
// Memory map (24-bit physical addresses, A20 gated by the 8042): 00000-9FFFF
// RAM (RAM_BYTES), F0000-FFFFF the system BIOS (64K), also at FF0000-FFFFFF
// where the 286 starts (CS base FF0000, IP FFF0). The host loads the ROM
// through the load port (ld_*, a physical address in F0000-FFFFF) while the
// machine is in reset.
//
// Bus: SPK286's normalised 80286 bus; a cycle stays valid until READY.
// Memory on the board is 16 bits wide. The 8-bit devices sit behind the AT's
// bus conversion: each byte is a sub-cycle on the device's lane (a word
// access is two: the even byte, then the odd one), the byte at an even
// address on D7-0, at an odd one on D15-8. Interrupt acknowledge is the
// 286's two INTA cycles to both 8259s; the slave answers the second when
// the master names it on the cascade lines.
`default_nettype none

module at_machine #(
    parameter int OSC_DIV = 4,          // clk = OSC_DIV x 14.31818 MHz
    parameter int RAM_BYTES = 655360
) (
    input  wire         clk,
    input  wire         rst,

    // Host load port (the BIOS ROM)
    input  wire         ld_we,
    input  wire  [23:0] ld_addr,
    input  wire   [7:0] ld_data,

    // Keyboard scancodes from the host (set 1)
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output logic        kbd_ready,

    output logic        speaker,
    output logic  [7:0] post_code,
    output logic        halted,

    // Debug: one pulse per completed bus cycle
    output logic        dbg_cyc,
    output logic  [3:0] dbg_status,
    output logic [23:0] dbg_addr,
    output logic [15:0] dbg_data,
    output logic        dbg_bhe_n
);
    // =====================================================================
    // Clock enables: osc 14.31818 MHz; the 8254's 1.19318 MHz as a clock
    // (osc / 12, a square wave); 32.768 kHz and 1 Hz for the RTC

    logic [3:0] divo;
    logic [2:0] div6;
    logic       osc_ce, timer_clk;
    always_ff @(posedge clk) begin
        divo <= divo == 4'(OSC_DIV - 1) ? 4'd0 : divo + 1'b1;
        osc_ce <= divo == 4'(OSC_DIV - 2);
        if (osc_ce) begin
            div6 <= div6 == 3'd5 ? 3'd0 : div6 + 1'b1;
            if (div6 == 3'd5)
                timer_clk <= !timer_clk;
        end
        if (rst) begin
            div6 <= 0;
            timer_clk <= 0;
        end
    end

    localparam logic [31:0] KHZ32_INC = 32'(longint'(32768.0 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] k32_phase;
    logic        khz32, sec_tick;
    logic [14:0] k32_count;
    always_ff @(posedge clk) begin
        {khz32, k32_phase} <= {1'b0, k32_phase} + {1'b0, KHZ32_INC};
        sec_tick <= 0;
        if (khz32) begin
            k32_count <= k32_count + 1'b1;
            if (k32_count == '1)
                sec_tick <= 1;
        end
    end

    // =====================================================================
    // CPU (reset by the board, or alone by the 8042)

    logic [23:0] address;
    logic [15:0] data_out, din;
    logic        data_oe, bus_valid, bus_write, bus_bhe_n, bus_lock, ready;
    logic  [3:0] bus_status;
    logic        intr;
    logic        kbc_reset, a20;
    logic  [4:0] cpu_rst_cnt;
    wire         cpu_rst = rst || cpu_rst_cnt != 0;

    always_ff @(posedge clk)
        if (rst)
            cpu_rst_cnt <= 0;
        else if (kbc_reset)
            cpu_rst_cnt <= '1;
        else if (cpu_rst_cnt != 0)
            cpu_rst_cnt <= cpu_rst_cnt - 1'b1;

    spk286 cpu (
        .clk(clk), .reset(cpu_rst), .ready(ready), .data_in(din),
        .execute_enable(1'b1), .timing_policy_request(2'd0),
        .intr(intr), .nmi(1'b0), .hold_request(1'b0),
        .halted(halted), .shutdown(), .event_completed(),
        .debug_event_vector(), .debug_event_kind(), .debug_event_error_valid(),
        .debug_event_error_code(), .debug_fault_vector(), .debug_fault_error_code(),
        .debug_instruction_ip(), .debug_nmi_pending(), .debug_nmi_blocked(), .debug_sti_shadow(),
        .gpr_read_a_index(3'd0), .gpr_read_b_index(3'd0), .gpr_read_a_byte(1'b0),
        .gpr_read_b_byte(1'b0), .gpr_read_a_data(), .gpr_read_b_data(),
        .gpr_write_en(1'b0), .gpr_write_byte(1'b0), .gpr_write_index(3'd0), .gpr_write_data(16'd0),
        .ip_write_en(1'b0), .ip_write_data(16'd0),
        .flags_write_en(1'b0), .flags_write_data(16'd0), .flags_write_mask(16'd0),
        .segment_load_en(1'b0), .segment_load_index(2'd0), .segment_load_selector(16'd0),
        .segment_read_index(2'd0), .segment_offset(16'd0),
        .segment_selector(), .segment_base(), .segment_limit(), .segment_access(),
        .segment_address(), .redirect(1'b0), .control_error(), .unsupported_opcode(),
        .debug_opcode(), .instruction_retired(), .microcode_fault(), .operand_blocked(),
        .debug_modrm(), .debug_displacement(), .debug_effective_offset(), .debug_operand_segment(),
        .fetch_request(1'b0), .fetch_request_ready(), .fetch_ready(1'b0), .fetch_valid(),
        .fetch_data(), .fetch_ip(), .fetch_blocked(),
        .address(address), .data_out(data_out), .data_oe(data_oe), .bus_valid(bus_valid),
        .bus_write(bus_write), .bus_bhe_n(bus_bhe_n), .bus_status(bus_status),
        .bus_lock(bus_lock), .hlda()
    );

    localparam logic [3:0] ST_INTA = 4'h0, ST_HALT = 4'h4, ST_MEMR = 4'h5, ST_MEMW = 4'h6,
                           ST_IOR = 4'h9, ST_IOW = 4'ha, ST_CODE = 4'hd;

    // =====================================================================
    // Decode

    wire [23:0] maddr = {address[23:21], address[20] && a20, address[19:0]};
    wire is_io   = bus_status == ST_IOR || bus_status == ST_IOW;
    wire is_mem  = bus_status == ST_MEMR || bus_status == ST_MEMW || bus_status == ST_CODE;
    wire is_inta = bus_status == ST_INTA;
    wire sel_ram = is_mem && maddr < 24'(RAM_BYTES);
    wire sel_rom = is_mem && (maddr[23:16] == 8'h0f || maddr[23:16] == 8'hff);
    wire lo_en = !address[0];           // D7-0: an even address
    wire hi_en = !bus_bhe_n;            // D15-8

    // =====================================================================
    // Memory: words, a byte RAM per lane

    localparam int WORDS = RAM_BYTES / 2;
    logic [7:0] ram_lo [0:WORDS-1];
    logic [7:0] ram_hi [0:WORDS-1];
    logic [7:0] rom_lo [0:32767];
    logic [7:0] rom_hi [0:32767];
    logic [15:0] ram_q, rom_q;
    wire  [$clog2(WORDS)-1:0] ram_w = maddr[$clog2(WORDS):1];

    initial
        for (int i = 0; i < 32768; i++) begin
            rom_lo[i] = 8'hff;
            rom_hi[i] = 8'hff;
        end

    // =====================================================================
    // The bus: 16-bit memory cycles, or byte sub-cycles to the 8-bit
    // devices (and the 8259s for INTA)

    typedef enum logic [1:0] { B_IDLE, B_MEM, B_SUB, B_DONE } bstate_t;
    bstate_t     bs;
    logic  [4:0] cnt;
    logic        second;                // the word's second (odd) byte
    logic        two;                   // a word: two sub-cycles
    logic [15:0] rd_word;
    logic        wr_now;                // a memory write happens now

    // The current sub-cycle: port, byte lane, strobes
    wire        sub_hi  = two ? second : address[0];
    wire [15:0] port    = {address[15:1], two ? second : address[0]};
    wire  [7:0] wr_byte = sub_hi ? data_out[15:8] : data_out[7:0];
    logic       io_rd, io_wr, io_we_n, inta_n;
    logic [7:0] io_q;                   // the device's byte

    always_ff @(posedge clk) begin
        ready <= 0;
        dbg_cyc <= 0;
        wr_now <= 0;
        if (cpu_rst) begin
            bs <= B_IDLE;
            io_rd <= 0;
            io_wr <= 0;
            io_we_n <= 1;
            inta_n <= 1;
        end else
            case (bs)
            B_IDLE:
                if (bus_valid && bus_status != ST_HALT) begin
                    second <= 0;
                    two <= (is_io && lo_en && hi_en);
                    if (is_io || is_inta) begin
                        bs <= B_SUB;
                        cnt <= 5'd12;
                        io_rd <= bus_status == ST_IOR;
                        io_wr <= bus_status == ST_IOW;
                        io_we_n <= bus_status != ST_IOW;
                        inta_n <= !is_inta;
                    end else begin
                        bs <= B_MEM;
                        cnt <= 5'd2;
                        wr_now <= bus_write;
                    end
                end
            B_MEM:
                if (cnt != 0)
                    cnt <= cnt - 1'b1;
                else begin
                    rd_word <= din;
                    bs <= B_DONE;
                    ready <= 1;
                end
            B_SUB: begin
                cnt <= cnt - 1'b1;
                if (cnt == 5'd4)
                    io_we_n <= 1;       // the KF chips latch writes on this edge
                if (cnt == 5'd1) begin
                    // The byte read: onto its lane
                    if (sub_hi)
                        rd_word[15:8] <= io_q;
                    else
                        rd_word[7:0] <= io_q;
                    io_rd <= 0;
                    io_wr <= 0;
                    inta_n <= 1;
                end
                if (cnt == 0) begin
                    if (two && !second) begin
                        second <= 1;
                        cnt <= 5'd12;
                        io_rd <= bus_status == ST_IOR;
                        io_wr <= bus_status == ST_IOW;
                        io_we_n <= bus_status != ST_IOW;
                    end else begin
                        bs <= B_DONE;
                        ready <= 1;
                    end
                end
            end
            default: begin              // the cycle's READY was given
                bs <= B_IDLE;
            end
            endcase
        if (ready) begin
            dbg_cyc <= 1;
            dbg_status <= bus_status;
            dbg_addr <= address;
            dbg_bhe_n <= bus_bhe_n;
            dbg_data <= bus_write ? data_out : din;
        end
    end

    // RAM and ROM: reads registered from the cycle's address, writes once
    always_ff @(posedge clk) begin
        if (wr_now && sel_ram) begin
            if (lo_en) ram_lo[ram_w] <= data_out[7:0];
            if (hi_en) ram_hi[ram_w] <= data_out[15:8];
        end
        ram_q <= {ram_hi[ram_w], ram_lo[ram_w]};
        if (ld_we && ld_addr[23:16] == 8'h0f) begin
            if (ld_addr[0]) rom_hi[ld_addr[15:1]] <= ld_data;
            else rom_lo[ld_addr[15:1]] <= ld_data;
        end
        rom_q <= {rom_hi[maddr[15:1]], rom_lo[maddr[15:1]]};
    end

    always_comb begin
        din = 16'hffff;
        if (bs == B_SUB || bs == B_DONE && (is_io || is_inta))
            din = rd_word;
        else if (sel_ram)
            din = ram_q;
        else if (sel_rom)
            din = rom_q;
    end

    // =====================================================================
    // The system board's I/O (the AT decodes ports below 100h on the board)

    wire sel_pic1 = port[15:1] == 15'h0010;     // 20-21
    wire sel_pic2 = port[15:1] == 15'h0050;     // A0-A1
    wire sel_pit  = port[15:2] == 14'h0010;     // 40-43
    wire sel_kbc  = port == 16'h0060 || port == 16'h0064;
    wire sel_p61  = port == 16'h0061;
    wire sel_rtc  = port[15:1] == 15'h0038;     // 70-71

    // 8259s
    logic [7:0] pic1_q, pic2_q, irq1v, irq2v;
    logic [2:0] cas;
    logic       pic2_int, pic2_io, pit_irq, kbd_irq, rtc_irq;
    KF8259 pic1 (
        .clock(clk), .reset(rst),
        .chip_select_n(!(sel_pic1 && (io_rd || io_wr))), .read_enable_n(!io_rd),
        .write_enable_n(io_we_n), .address(port[0]),
        .data_bus_in(wr_byte), .data_bus_out(pic1_q), .data_bus_io(),
        .cascade_in(3'd0), .cascade_out(cas), .cascade_io(),
        .slave_program_n(1'b1), .buffer_enable(), .slave_program_or_enable_buffer(),
        .interrupt_acknowledge_n(inta_n), .interrupt_to_cpu(intr),
        .interrupt_request(irq1v)
    );
    KF8259 pic2 (
        .clock(clk), .reset(rst),
        .chip_select_n(!(sel_pic2 && (io_rd || io_wr))), .read_enable_n(!io_rd),
        .write_enable_n(io_we_n), .address(port[0]),
        .data_bus_in(wr_byte), .data_bus_out(pic2_q), .data_bus_io(pic2_io),
        .cascade_in(cas), .cascade_out(), .cascade_io(),
        .slave_program_n(1'b0), .buffer_enable(), .slave_program_or_enable_buffer(),
        .interrupt_acknowledge_n(inta_n), .interrupt_to_cpu(pic2_int),
        .interrupt_request(irq2v)
    );
    assign irq1v = {5'd0, pic2_int, kbd_irq, pit_irq};
    assign irq2v = {7'd0, rtc_irq};

    // 8254
    logic [7:0] pit_q;
    logic [2:0] pit_out;
    logic [3:0] p61;                    // port 61h: gate 2, speaker data, parity enables
    KF8253 pit (
        .clock(clk), .reset(rst),
        .chip_select_n(!(sel_pit && (io_rd || io_wr))), .read_enable_n(!io_rd),
        .write_enable_n(io_we_n), .address(port[1:0]),
        .data_bus_in(wr_byte), .data_bus_out(pit_q),
        .counter_0_clock(timer_clk), .counter_0_gate(1'b1), .counter_0_out(pit_out[0]),
        .counter_1_clock(timer_clk), .counter_1_gate(1'b1), .counter_1_out(pit_out[1]),
        .counter_2_clock(timer_clk), .counter_2_gate(p61[0]), .counter_2_out(pit_out[2])
    );
    assign pit_irq = pit_out[0];
    assign speaker = pit_out[2] && p61[1];

    // Port 61h, the refresh toggle (bit 4: each refresh request, counter 1)
    logic refresh_t, out1_d, nmi_mask;
    logic io_wr_d;
    always_ff @(posedge clk) begin
        out1_d <= pit_out[1];
        io_wr_d <= io_wr;
        if (pit_out[1] && !out1_d)
            refresh_t <= !refresh_t;
        if (io_wr && !io_wr_d && sel_p61)
            p61 <= wr_byte[3:0];
        if (io_wr && !io_wr_d && port == 16'h0070)
            nmi_mask <= wr_byte[7];
        if (io_wr && !io_wr_d && port == 16'h0080)
            post_code <= wr_byte;
        if (rst) begin
            p61 <= 0;
            refresh_t <= 0;
            nmi_mask <= 1;
            post_code <= 0;
        end
    end

    // MC146818
    logic [7:0] rtc_q;
    rtc146818 rtc (
        .clk(clk), .rst(rst), .khz32(khz32), .sec_tick(sec_tick),
        .wr(io_wr && !io_wr_d && sel_rtc), .rd(io_rd && sel_rtc), .a0(port[0]),
        .wdata(wr_byte), .rdata(rtc_q),
        .ld_we(1'b0), .ld_addr(6'd0), .ld_data(8'd0),
        .irq(rtc_irq)
    );

    // 8042
    logic [7:0] kbc_q;
    kbc8042 kbc (
        .clk(clk), .rst(rst),
        .wr(io_wr && !io_wr_d && sel_kbc), .rd(io_rd && sel_kbc), .a2(port[2]),
        .wdata(wr_byte), .rdata(kbc_q),
        .kbd_valid(kbd_valid), .kbd_data(kbd_data), .kbd_ready(kbd_ready),
        .irq1(kbd_irq), .a20(a20), .cpu_reset(kbc_reset)
    );

    // The byte from the device of this sub-cycle (INTA: the slave's vector
    // when it drives the bus, else the master's)
    always_comb begin
        io_q = 8'hff;
        if (!inta_n)
            io_q = !pic2_io ? pic2_q : pic1_q;
        else if (sel_pic1) io_q = pic1_q;
        else if (sel_pic2) io_q = pic2_q;
        else if (sel_pit)  io_q = pit_q;
        else if (sel_kbc)  io_q = kbc_q;
        else if (sel_p61)  io_q = {2'b00, pit_out[2], refresh_t, p61};
        else if (sel_rtc)  io_q = rtc_q;
    end
endmodule

`default_nettype wire
