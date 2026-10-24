// IBM PC/AT (5170) class machine (docs/M4.md): the SPK286 80286 core
// (cache/spk286, MIT) on a 16-bit system bus.
//
// Stage A of the bring-up: the CPU, RAM, the BIOS ROM and the POST code port.
// The AT chipset (8259 pair, 8254, 8237 pair, 8042, MC146818, port 61h) and
// the cards come next (docs/M4.md, step 2).
//
// Memory map (24-bit physical addresses): 00000-9FFFF RAM (RAM_BYTES),
// F0000-FFFFF the system BIOS (64K), also at FF0000-FFFFFF where the 286
// starts (CS base FF0000, IP FFF0). The host loads the ROM through the load
// port (ld_*, a physical address in F0000-FFFFF) while the machine is in
// reset.
//
// Bus: SPK286's normalised 80286 bus. A cycle stays valid until READY; we
// give READY after a fixed number of machine clocks by the kind of cycle.
// Data lanes are the 286's: the byte at an even address on D7-0, at an odd
// address on D15-8; a word at an even address uses both (BHE low).
`default_nettype none

module at_machine #(
    parameter int RAM_BYTES = 655360
) (
    input  wire         clk,
    input  wire         rst,

    // Host load port (the BIOS ROM)
    input  wire         ld_we,
    input  wire  [23:0] ld_addr,
    input  wire   [7:0] ld_data,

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
    // CPU

    logic [23:0] address;
    logic [15:0] data_out, din;
    logic        data_oe, bus_valid, bus_write, bus_bhe_n, bus_lock, ready;
    logic  [3:0] bus_status;
    logic        intr;

    spk286 cpu (
        .clk(clk), .reset(rst), .ready(ready), .data_in(din),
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
    assign intr = 1'b0;

    localparam logic [3:0] ST_INTA = 4'h0, ST_HALT = 4'h4, ST_MEMR = 4'h5, ST_MEMW = 4'h6,
                           ST_IOR = 4'h9, ST_IOW = 4'ha, ST_CODE = 4'hd;

    // =====================================================================
    // Decode

    wire is_io  = bus_status == ST_IOR || bus_status == ST_IOW;
    wire is_mem = bus_status == ST_MEMR || bus_status == ST_MEMW || bus_status == ST_CODE;
    wire sel_ram = is_mem && address < 24'(RAM_BYTES);
    wire sel_rom = is_mem && (address[23:16] == 8'h0f || address[23:16] == 8'hff);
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
    wire  [$clog2(WORDS)-1:0] ram_w = address[$clog2(WORDS):1];

    initial
        for (int i = 0; i < 32768; i++) begin
            rom_lo[i] = 8'hff;
            rom_hi[i] = 8'hff;
        end

    // =====================================================================
    // Bus cycles: READY after a number of machine clocks by the kind of
    // cycle (functional for now; the AT's wait states are step 5)

    logic [3:0] wait_cnt;
    logic       busy;
    logic       wr_now;                 // the cycle's write happens now

    always_ff @(posedge clk) begin
        ready <= 0;
        dbg_cyc <= 0;
        wr_now <= 0;
        if (rst) begin
            busy <= 0;
            post_code <= 0;
        end else if (!busy) begin
            if (bus_valid && bus_status != ST_HALT) begin
                busy <= 1;
                wait_cnt <= is_io ? 4'd6 : 4'd2;
                wr_now <= bus_write;
            end
        end else if (wait_cnt != 0)
            wait_cnt <= wait_cnt - 1'b1;
        else if (!ready) begin
            ready <= 1;
            dbg_cyc <= 1;
            dbg_status <= bus_status;
            dbg_addr <= address;
            dbg_bhe_n <= bus_bhe_n;
            dbg_data <= bus_write ? data_out : din;
            if (bus_status == ST_IOW && address[15:0] == 16'h0080 && lo_en)
                post_code <= data_out[7:0];
        end else
            busy <= 0;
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
        rom_q <= {rom_hi[address[15:1]], rom_lo[address[15:1]]};
    end

    always_comb begin
        din = 16'hffff;
        if (sel_ram)
            din = ram_q;
        else if (sel_rom)
            din = rom_q;
    end
endmodule

`default_nettype wire
