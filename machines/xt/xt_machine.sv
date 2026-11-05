// IBM PC/XT (5160) compatible machine, bring-up version (docs/PLAN.md, M1):
// MCL86 8088, KFPC-XT chipset chips, CGA and Hercules (MDA) cards, XT
// keyboard interface, XT-IDE disk.
//
// Everything runs in one clock, clk = OSC_DIV x 14.31818 MHz (4: 57.27 MHz,
// 8: 114.5 MHz; MCL86 wants its core clock at 4x its pin clock or more),
// with clock enables:
//   osc  14.31818 MHz   (CGA dot clock)
//   CLK  4.77 MHz       osc / 3, 33% duty, as from the 8284 (the CPU's pin
//                       clock, edge-detected by MCL86)
//   PCLK 2.386 MHz      CLK / 2; the 8253 counts at PCLK / 2 = 1.193 MHz
//
// Memory map: 00000-9FFFF RAM, B8000-BFFFF CGA (16 KiB, mirrored),
// C8000-CFFFF option ROM (32 KiB), F0000-FFFFF system ROM (64 KiB);
// with HAS_EGA, the EGA instead of the CGA and its ROM at C0000-C3FFF; with
// HAS_VGA, the VGA and its ROM at C0000-C7FFF;
// B0000-B7FFF Hercules (B8000-BFFFF too when its second page is enabled).
// ROMs and the fonts are written by the host through the load port (ld_*):
//   ld_font = 0: ld_addr is a physical address in RAM or a ROM area
//   ld_font = 1: ld_addr[13:12] = 0: CGA font byte (character * 8 + row),
//                ld_addr[13:12] = 1: MDA font byte (character * 16 + row),
//                ld_addr[13] = 1: CGA composite picture settings (bytes 0-23,
//                see cga_composite), also while the machine runs
//
// Both display cards run; the one the switches name as the primary display
// (SW1 bits 5-4: 11 monochrome) drives the raster output.
//
// I/O: 00-0F 8237 DMA (channel 0 refresh, channel 2 floppy), 20-21 8259 PIC,
// 3B0-3BF Hercules,
// 40-43 8253 PIT, 60-63 8255 PPI, 80-83 DMA page registers, A0 NMI mask,
// 388-389 AdLib (OPL2, jtopl), 3F8-3FF COM1 (8250, IRQ 4) with a
// Microsoft serial mouse, 3F0-3F7 floppy controller (ao486's, two
// drives, DMA 2, IRQ 6), 300-31F XT-IDE (XT-CF layout, the XTIDE
// Universal BIOS default) with one
// ATA disk, 3D0-3DF CGA. The last value
// written to port 80h is on post_code.
//
// The disks' sectors come from the host through the disk mailbox (m_blk_*):
// devices 0 and 1 the floppy drives (fd_media*: geometry, see
// rtl/storage/fdc_bridge.sv), device 2 the hard disk (hd_sectors: its size,
// 0 = none).
//
// Bus: the 8088 runs in maximum mode; its S2-S0 status is decoded here like
// an 8288. No wait states yet, no DMA refresh (M2).
`default_nettype none

module xt_machine #(
    parameter int OSC_DIV = 4,
    // CPU: MCL86 (0), or the cycle-exact core (1), whose microcode ROM
    // images are in UCODE_DIR (make -C sim ucode)
    parameter bit EXACT_CPU = 0,
    parameter string UCODE_DIR = "ucode",
    // Conventional RAM from 0 (640K; XTCE-Blue's machine has 736K)
    parameter int RAM_BYTES = 655360,
    // The Hercules card next to the CGA (XTCE-Blue's machine has none)
    parameter bit HAS_MDA = 1,
    // An EGA (rtl/video/ega) in place of the CGA: ports 3B0-3DF, memory
    // A0000-BFFFF by its memory map, its ROM at C0000-C3FFF, IRQ2
    parameter bit HAS_EGA = 0,
    // The VGA (the same card, VGA mode) in place of the CGA, its ROM 32K
    parameter bit HAS_VGA = 0
) (
    input  wire         clk,
    input  wire         rst,

    // Host load port (ROMs, font)
    input  wire         ld_we,
    input  wire         ld_font,
    input  wire  [19:0] ld_addr,
    input  wire   [7:0] ld_data,

    input  wire   [7:0] sw1,            // configuration switch block 1
    input  wire         composite,      // CGA picture: composite (TV), else RGBI

    // Keyboard bytes from the host
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output logic        kbd_ready,

    // Microsoft serial mouse packets from the host (COM1)
    input  wire         mouse_valid,
    input  wire   [7:0] mouse_data,
    output logic        mouse_ready,

    // Bytes written to port E9h (the Bochs debug port): test programs'
    // output to the host
    output logic        e9_valid,
    output logic  [7:0] e9_data,

    // Raster (14.31818 MHz pixel enable)
    output logic        vid_ce,
    output logic        vid_hs,
    output logic        vid_vs,
    output logic        vid_blank,
    output logic [23:0] vid_rgb,

    // Disk mailbox, machine side (see rtl/io/blk_mailbox.sv)
    input  wire  [27:0] hd_sectors,
    input  wire  [31:0] fd_media0,
    input  wire  [31:0] fd_media1,
    output logic        m_blk_req,
    output logic        m_blk_write,
    output logic  [1:0] m_blk_dev,
    output logic  [3:0] m_blk_count,
    output logic [31:0] m_blk_lba,
    input  wire         m_blk_done,
    input  wire         m_blk_err,
    input  wire         m_blk_idle,
    output logic [11:0] m_blk_addr,
    output logic        m_blk_we,
    output logic  [7:0] m_blk_wdata,
    input  wire   [7:0] m_blk_rdata,

    output logic        speaker,
    output logic        aud_valid,      // 48 kHz stereo samples
    output logic [15:0] aud_l,
    output logic [15:0] aud_r,
    output logic  [7:0] post_code,

    // Debug: one pulse per completed bus cycle, with its type, address and
    // data (read: what the CPU got, write: what it wrote)
    output logic        dbg_cyc,
    output logic  [2:0] dbg_type,
    output logic [19:0] dbg_addr,
    output logic  [7:0] dbg_data,
    output logic  [7:0] dbg_dma,        // {fdc drq, hrq, hlda, mw_n, dack[3:0]}
    // EXACT_CPU: the CPU clock just executed, as cpu8088's cap_* outputs, with
    // dbg_cpu_ce for one clock after it: {phase, ale, address, bus status,
    // segment status, memory and I/O strobes, data valid, data, queue
    // status, queue byte}
    output logic        dbg_cpu_ce,
    output logic [55:0] dbg_cpu,
    // EXACT_CPU, at the CPU clock edge (with dbg_cpu_ce): {floppy IRQ6, DREQ2
    // as the board took them, a channel 2 byte written to memory, the byte}
    output logic [10:0] dbg_fdc,
    output logic [63:0] dbg_cga,        // EXACT_CPU: cgax's state (its dbg, dbg2)
    output logic [63:0] dbg_cga2,
    output logic [143:0] dbg_crtc
);
    // =====================================================================
    // Clock enables

    logic [3:0] divo;
    logic [1:0] div3;
    logic [2:0] div6;
    logic       osc_ce, cpu_clk, timer_clk;
    logic       cpu_ce_pos, cpu_ce_neg, pclk_ce;

    always_ff @(posedge clk) begin
        divo <= divo == 4'(OSC_DIV - 1) ? 4'd0 : divo + 1'b1;
        osc_ce <= divo == 4'(OSC_DIV - 2);
        cpu_ce_pos <= 0;
        cpu_ce_neg <= 0;
        pclk_ce <= 0;
        if (osc_ce) begin
            div3 <= div3 == 2'd2 ? 2'd0 : div3 + 1'b1;
            cpu_clk <= div3 == 2'd2;            // high for one osc in three
            cpu_ce_pos <= div3 == 2'd2;
            cpu_ce_neg <= div3 == 2'd0;
            div6 <= div6 == 3'd5 ? 3'd0 : div6 + 1'b1;
            pclk_ce <= div6 == 3'd5;
        end
        if (pclk_ce)
            timer_clk <= !timer_clk;
        if (rst) begin
            divo <= 0;
            div3 <= 0;
            div6 <= 0;
            cpu_clk <= 0;
            timer_clk <= 0;
        end
    end

    // =====================================================================
    // CPU

    logic        dma_hlda;          // the 8237 has the bus
    logic  [7:0] din;
    // EXACT_CPU, at the coming CPU clock edge: an I/O write in its T4
    // (wr_data_x), the end of an I/O read
    logic        x_io_wr, x_io_rd;
    logic  [7:0] wr_data_x;
    // EXACT_CPU, the system board (xt_dma, pit8253x): the CPU's T1 at the
    // coming edge, its bus at the end of that clock, READY for the next
    // clock, the PIT's tick and outputs after it
    logic        x_t1, x_passive_or_halt, x_lock, x_board_ready, x_pit_tick;
    logic  [2:0] x_t1_status, x_pit_out_next;
    logic        x_gate2;
    logic        x_inta;            // an interrupt acknowledge read ends
    logic  [7:0] x_pb_now;          // PPI port B after this clock's access
    logic        kbd_clr_now;       // PB7 drops IRQ1 in this clock
    logic        x_mem_wr;          // a memory write in its T4
    logic [19:0] x_t1_address;
    logic  [2:0] status;            // S2-S0 (passive between cycles)
    logic        intr;

    // =====================================================================
    // Bus cycles: what the devices see of the CPU's bus. A cycle of type
    // cyc_type at cyc_addr is active (cyc_active) from its start until just
    // after the CPU has taken the read data; a write is a strobe (wr_strobe,
    // wr_cnt counting 2, 1) with wr_data after the cycle.

    localparam logic [2:0] S_INTA = 3'd0, S_IOR = 3'd1, S_IOW = 3'd2, S_HALT = 3'd3,
                           S_CODE = 3'd4, S_MEMR = 3'd5, S_MEMW = 3'd6, S_PASV = 3'd7;

    logic  [2:0] status_d;
    logic  [2:0] cyc_type;
    logic [19:0] cyc_addr;
    logic        cyc_active;    // command active (8288 RD/WR/INTA)
    logic        cyc_ending;    // status passive: the command ends at T4
    logic  [2:0] end_cnt;
    logic        wr_strobe;     // write pulse after a write cycle
    logic  [7:0] wr_data;
    logic  [1:0] wr_cnt;

    generate
    if (!EXACT_CPU) begin : g_mcl86
        // MCL86 in maximum mode, its status decoded like an 8288
        logic [19:0] ad;
        logic  [7:0] dout;
        assign dbg_cpu_ce = 0;
        assign dbg_cpu = 0;
        assign x_io_wr = 0;
        assign x_io_rd = 0;
        assign wr_data_x = 0;
        assign x_t1 = 0;
        assign x_inta = 0;
        assign x_mem_wr = 0;
        assign x_t1_status = 0;
        assign x_t1_address = 0;
        assign x_passive_or_halt = 0;
        assign x_lock = 0;
        i8088 cpu (
            .CORE_CLK(clk), .CLK(cpu_clk), .RESET(rst),
            .READY(!dma_hlda), .INTR(intr), .NMI(1'b0),
            .ad_out(ad), .dout(dout), .din(din),
            .lock_n(), .s6_3_mux(), .s2_s0_out(status), .SEGMENT(), .biu_done(),
            .cycle_accrate(1'b1),
            .clock_cycle_counter_division_ratio(8'd0),
            .clock_cycle_counter_decrement_value(8'd1),
            .shift_read_timing(1'b0),
            .is8086(1'b0), .fake286_flags(1'b0),
            .word_read_request(), .word_write_request(), .data_bus_word_out(),
            .data_bus_word(16'd0), .word_access_possible(1'b0)
        );

        // The CPU takes read data at the first CLK rising edge after its status
        // goes passive (T3 -> T4); the command stays active a few clocks past
        // that edge, so the device's data (e.g. the 8253's LSB/MSB toggle on
        // the end of a read) does not change before it has been taken.
        always_ff @(posedge clk) begin
            status_d <= status;
            dbg_cyc <= 0;
            if (status != S_PASV && status != status_d) begin
                cyc_type <= status;
                cyc_addr <= ad;
                cyc_active <= 1;
                cyc_ending <= 0;
            end else if (status == S_PASV && status_d != S_PASV) begin
                cyc_ending <= 1;
                end_cnt <= 0;
                if (cyc_type == S_MEMW || cyc_type == S_IOW) begin
                    wr_data <= dout;
                    wr_cnt <= 2;
                end
            end else if (cyc_ending) begin
                if (cpu_ce_pos && end_cnt == 0)
                    end_cnt <= 1;
                else if (end_cnt != 0)
                    end_cnt <= end_cnt + 1'b1;
                if (end_cnt == 3'd4) begin
                    cyc_active <= 0;
                    cyc_ending <= 0;
                    dbg_cyc <= 1;
                    dbg_type <= cyc_type;
                    dbg_addr <= cyc_addr;
                    dbg_data <= cyc_type == S_MEMW || cyc_type == S_IOW ? wr_data : din;
                end
            end
            if (wr_cnt != 0)
                wr_cnt <= wr_cnt - 1'b1;
            if (rst) begin
                status_d <= S_PASV;
                cyc_type <= S_PASV;
                cyc_active <= 0;
                cyc_ending <= 0;
                wr_cnt <= 0;
            end
        end
    end else begin : g_cpu8088
        // The cycle-exact core (rtl/cpu/cpu8088, docs/M2.md). Its state says
        // what the next CPU clock does: bus_state T1 starts an access of type
        // bus_status at io_address; it takes read data when T3 ends (READY
        // high), after which bus_state is T4 and io_data holds a written byte.
        localparam logic [2:0] TI = 3'd0, T1 = 3'd1, T4 = 3'd4;
        logic  [2:0] c_state, c_state_d, c_status, c_last;
        logic [19:0] c_addr;
        logic  [7:0] c_data;
        logic  [2:0] end_cnt;

        // READY from the system board (xt_dma: DMA and the I/O wait state)
        wire cpu_ready = x_board_ready;
        assign x_t1 = c_state == T1;
        assign x_t1_status = c_status;
        assign x_t1_address = c_addr;
        assign x_io_wr = c_state == T4 && c_last == S_IOW;
        assign x_mem_wr = c_state == T4 && c_last == S_MEMW;
        assign x_io_rd = (c_state == 3'd3 || c_state == 3'd5) && cpu_ready && cyc_type == S_IOR;
        assign x_inta = (c_state == 3'd3 || c_state == 3'd5) && cpu_ready && cyc_type == S_INTA;
        assign wr_data_x = c_data;

        cpu8088 #(.UCODE_DIR(UCODE_DIR)) cpu (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos),
            .ready(cpu_ready), .din(din), .intr(intr),
            .bus_state(c_state), .bus_status(c_status), .last_bus_status(c_last),
            .io_address(c_addr), .io_data(c_data),
            .cap_phase(dbg_cpu[55:53]), .cap_ale(dbg_cpu[52]), .cap_address(dbg_cpu[51:32]),
            .cap_bus_status(dbg_cpu[31:29]), .cap_segment_status(dbg_cpu[28:26]),
            .cap_memory_status(dbg_cpu[25:23]), .cap_io_status(dbg_cpu[22:20]),
            .cap_data_valid(dbg_cpu[19]), .cap_data(dbg_cpu[18:11]),
            .cap_queue_status(dbg_cpu[10:9]), .cap_queue_byte(dbg_cpu[8:1]),
            .inst_boundary(), .inst_address(),
            .nxt_passive_or_halt(x_passive_or_halt), .nxt_bus_lock(x_lock),
            .ld_en(1'b0), .ld_reg(5'd0), .ld_value(16'd0), .ld_reg_we(1'b0),
            .ld_queue_byte(8'd0), .ld_queue_we(1'b0),
            .dbg_regs(), .dbg_queue_bytes(), .dbg_mc_ptr(), .dbg_mstate(), .dbg_loader_state(),
            .dbg_opcode()
        );
        assign status = c_state == TI && c_status == S_PASV ? S_PASV : c_status;
        assign dbg_cpu[0] = 0;
        always_ff @(posedge clk)
            dbg_cpu_ce <= cpu_ce_pos;

        always_ff @(posedge clk) begin
            c_state_d <= c_state;
            dbg_cyc <= 0;
            if (c_state == T1 && c_state_d != T1) begin
                cyc_type <= c_status;
                cyc_addr <= c_addr;
                cyc_active <= 1;
                cyc_ending <= 0;
            end else if (c_state == T4 && c_state_d != T4) begin
                // T3 is over: the CPU has the data, a write's byte is out
                cyc_ending <= 1;
                end_cnt <= 0;
                if (c_last == S_MEMW || c_last == S_IOW) begin
                    wr_data <= c_data;
                    wr_cnt <= 2;
                end
            end else if (cyc_ending) begin
                end_cnt <= end_cnt + 1'b1;
                if (end_cnt == 3'd3) begin
                    cyc_active <= 0;
                    cyc_ending <= 0;
                    dbg_cyc <= 1;
                    dbg_type <= cyc_type;
                    dbg_addr <= cyc_addr;
                    dbg_data <= cyc_type == S_MEMW || cyc_type == S_IOW ? wr_data : din;
                end
            end
            if (wr_cnt != 0)
                wr_cnt <= wr_cnt - 1'b1;
            if (rst) begin
                c_state_d <= TI;
                cyc_type <= S_PASV;
                cyc_active <= 0;
                cyc_ending <= 0;
                wr_cnt <= 0;
            end
        end
    end
    endgenerate
    assign wr_strobe = wr_cnt != 0;

    wire mem_cyc = cyc_type == S_MEMR || cyc_type == S_CODE || cyc_type == S_MEMW;
    wire io_cyc = cyc_type == S_IOR || cyc_type == S_IOW;
    wire io_rd = cyc_active && cyc_type == S_IOR;
    wire io_wr = wr_strobe && cyc_type == S_IOW;
    wire mem_wr = wr_strobe && cyc_type == S_MEMW && wr_cnt == 2;
    wire inta = cyc_active && cyc_type == S_INTA;
    wire [15:0] port = cyc_addr[15:0];

    // Memory decode
    wire sel_ram  = cyc_addr < 20'(RAM_BYTES);
    wire sel_b0   = cyc_addr[19:16] == 4'hb;            // B0000-BFFFF
    logic mda_mem_sel;                                  // Hercules claims it
    wire sel_mda  = HAS_MDA && sel_b0 && mda_mem_sel;
    logic ega_mem_sel, ega_io_sel;                      // the EGA claims it
    localparam bit EGAVGA = HAS_EGA || HAS_VGA;
    wire sel_ega  = EGAVGA && ega_mem_sel && !sel_mda;
    wire sel_cga  = !EGAVGA && cyc_addr[19:15] == 5'b10111 && !sel_mda; // B8000-BFFFF
    wire sel_rome = HAS_VGA ? cyc_addr[19:15] == 5'b11000                // C0000-C7FFF
                            : HAS_EGA && cyc_addr[19:14] == 6'b110000;  // C0000-C3FFF
    wire sel_romc = cyc_addr[19:15] == 5'b11001;        // C8000-CFFFF
    wire sel_romf = cyc_addr[19:16] == 4'hf;            // F0000-FFFFF

    // I/O decode (the XT decodes only A0-A9)
    wire sel_dma  = port[9:4] == 6'h00;
    wire sel_pic  = port[9:4] == 6'h02;
    wire sel_pit  = port[9:4] == 6'h04;
    wire sel_ppi  = port[9:4] == 6'h06;
    wire sel_page = port[9:4] == 6'h08;
    wire sel_nmi  = port[9:4] == 6'h0a;
    wire sel_cgai = !EGAVGA && port[9:4] == 6'h3d;
    wire sel_egai = EGAVGA && port[9:4] >= 6'h3b && port[9:4] <= 6'h3d;
    wire sel_mdai = HAS_MDA && port[9:4] == 6'h3b;
    wire sel_ide  = port[9:5] == 5'b11000;               // 300-31F
    wire sel_opl  = port[9:1] == 9'h1c4;                 // 388-389
    wire sel_fdc  = port[9:3] == 7'h7e;                  // 3F0-3F7
    wire sel_com1 = port[9:3] == 7'h7f;                  // 3F8-3FF

    // =====================================================================
    // Memory

    logic [7:0] rom_c [0:16'h7fff];
    logic [7:0] rom_f [0:16'hffff];
    logic [7:0] ram_q, romc_q, romf_q, rome_q;

    initial begin
        for (int i = 0; i < 32768; i++) rom_c[i] = 8'hff;
        for (int i = 0; i < 65536; i++) rom_f[i] = 8'hff;
    end

    // RAM: one port, shared with the host load port (used while the CPU is
    // held in reset)
    // held in reset) and with DMA (which has the bus while dma_hlda)
    wire ld_ram = ld_we && !ld_font && ld_addr < 20'(RAM_BYTES);
    logic        dma_mem_we;
    logic [19:0] dma_addr, dma_waddr;
    logic  [7:0] dma_wdata, dma_wbyte;
    byte_ram #(.BYTES(RAM_BYTES), .READ_LATENCY(2)) ram (
        .clk(clk),
        .addr(ld_ram ? ld_addr : dma_mem_we ? dma_waddr : dma_hlda ? dma_addr : cyc_addr),
        .we(ld_ram || (mem_wr && sel_ram) || (dma_mem_we && dma_waddr < 20'(RAM_BYTES))),
        .wdata(ld_ram ? ld_data : dma_mem_we ? dma_wbyte : wr_data),
        .rdata(ram_q)
    );

    always_ff @(posedge clk) begin
        if (ld_we && !ld_font && ld_addr[19:15] == 5'b11001)
            rom_c[ld_addr[14:0]] <= ld_data;
        if (ld_we && !ld_font && ld_addr[19:16] == 4'hf)
            rom_f[ld_addr[15:0]] <= ld_data;
        romc_q <= rom_c[cyc_addr[14:0]];
        romf_q <= rom_f[cyc_addr[15:0]];
    end

    // The EGA's ROM (16K at C0000) or the VGA's (32K)
    generate
    if (EGAVGA) begin : g_rome
        localparam int ROME = HAS_VGA ? 32768 : 16384;
        logic [7:0] rom_e [0:ROME-1];
        initial
            for (int i = 0; i < ROME; i++) rom_e[i] = 8'hff;
        always_ff @(posedge clk) begin
            if (ld_we && !ld_font && ld_addr[19:15] == 5'b11000 &&
                (HAS_VGA || !ld_addr[14]))
                rom_e[ld_addr[14:0] & 15'(ROME - 1)] <= ld_data;
            rome_q <= rom_e[cyc_addr[14:0] & 15'(ROME - 1)];
        end
    end else begin : g_no_rome
        assign rome_q = 8'hff;
    end
    endgenerate

    // =====================================================================
    // Chipset

    logic [7:0] pic_q, pit_q, ppi_q, dma_q, cga_io_q, cga_mem_q;
    logic [7:0] irq;
    logic [2:0] timer_out;
    logic [7:0] port_b_out, port_a_in, port_c_in, pb;
    logic       port_b_io;
    logic [7:0] kbd_byte;
    logic       kbd_irq;
    logic [3:0] dma_page [4];
    logic       nmi_mask;

    // KF chips latch a write on the rising edge of write_enable_n while
    // chip_select_n is low; cyc_addr (and so the selects) stays valid until
    // the next bus cycle.
    wire io_read_n = !io_rd;
    wire io_write_n = !io_wr;

    generate
    if (!EXACT_CPU) begin : g_pic
        KF8259 pic (
            .clock(clk), .reset(rst),
            .chip_select_n(!(io_cyc && sel_pic)), .read_enable_n(io_read_n),
            .write_enable_n(io_write_n), .address(port[0]),
            .data_bus_in(wr_data), .data_bus_out(pic_q), .data_bus_io(),
            .cascade_in(3'd0), .cascade_out(), .cascade_io(),
            .slave_program_n(1'b1), .buffer_enable(), .slave_program_or_enable_buffer(),
            .interrupt_acknowledge_n(!inta), .interrupt_to_cpu(intr),
            .interrupt_request(irq)
        );
    end else begin : g_picx
        // XTCE-Blue's 8259; IRQ0 is the PIT's output after this clock's tick
        pic8259x picx (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos),
            .wr(x_io_wr && sel_pic), .rd(x_io_rd && sel_pic), .inta(x_inta), .addr(port[0]),
            .wdata(wr_data_x), .rdata(pic_q), .int_now(intr),
            .irq_clr_now({6'd0, kbd_clr_now, 1'b0}), .irq({irq[7:1], x_pit_out_next[0]})
        );
    end
    endgenerate

    generate
    if (!EXACT_CPU) begin : g_pit
        KF8253 pit (
            .clock(clk), .reset(rst),
            .chip_select_n(!(io_cyc && sel_pit)), .read_enable_n(io_read_n),
            .write_enable_n(io_write_n), .address(port[1:0]),
            .data_bus_in(wr_data), .data_bus_out(pit_q),
            .counter_0_clock(timer_clk), .counter_0_gate(1'b1), .counter_0_out(timer_out[0]),
            .counter_1_clock(timer_clk), .counter_1_gate(1'b1), .counter_1_out(timer_out[1]),
            .counter_2_clock(timer_clk), .counter_2_gate(port_b_out[0] && !port_b_io),
            .counter_2_out(timer_out[2])
        );
        assign x_pit_tick = 0;
        assign x_pit_out_next = 0;
    end else begin : g_pitx
        // XTCE-Blue's 8253, clocked every fourth CPU clock (the bus's
        // pit_phase, 2 after reset), accessed in the CPU's clock. Counter 2's
        // gate is from the PPI (port B bit 0, after this clock's access).
        logic [1:0] pit_phase;
        always_ff @(posedge clk) begin
            if (cpu_ce_pos)
                pit_phase <= pit_phase == 2'd3 ? 2'd0 : pit_phase + 1'b1;
            if (rst)
                pit_phase <= 2'd2;
        end
        pit8253x pit (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos), .tick(pit_phase == 2'd3),
            .wr(x_io_wr && sel_pit), .rd(x_io_rd && sel_pit), .addr(port[1:0]), .wdata(wr_data_x),
            .rdata(pit_q), .gate({x_gate2, 2'b11}), .out(timer_out), .out_next(x_pit_out_next)
        );
        assign x_pit_tick = pit_phase == 2'd3;
    end
    endgenerate

    generate
    if (!EXACT_CPU) begin : g_ppi
        KF8255 ppi (
            .clock(clk), .reset(rst),
            .chip_select_n(!(io_cyc && sel_ppi)), .read_enable_n(io_read_n),
            .write_enable_n(io_write_n), .address(port[1:0]),
            .data_bus_in(wr_data), .data_bus_out(ppi_q),
            .port_a_in(port_a_in), .port_a_out(), .port_a_io(),
            .port_b_in(8'hff), .port_b_out(port_b_out), .port_b_io(port_b_io),
            .port_c_in(port_c_in), .port_c_out(), .port_c_io()
        );

        assign pb = port_b_io ? 8'h00 : port_b_out;

        // Port A: keyboard data, or the switches with PB7 set (as on the
        // 5150). Port C: switch nibble (PB3 selects high or low), timer 2
        // output, no parity errors.
        assign port_a_in = pb[7] ? sw1 : kbd_byte;
        assign port_c_in = {2'b00, timer_out[2], 1'b0, pb[3] ? sw1[7:4] : sw1[3:0]};
        assign speaker = timer_out[2] && pb[1];
        assign x_gate2 = 1;
        assign x_pb_now = pb;
    end else begin : g_ppix
        // XTCE-Blue's 8255 and its board logic (xt_ppi, the 5160's wiring)
        xt_ppi ppix (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos),
            .wr(x_io_wr && sel_ppi), .rd(x_io_rd && sel_ppi), .addr(port[1:0]), .wdata(wr_data_x),
            .rdata(ppi_q), .sw1(sw1), .kbd_data(kbd_byte),
            .pit_tick(x_pit_tick), .pit_out2(x_pit_out_next[2]),
            .b_now(x_pb_now), .gate2_now(x_gate2), .port_b(pb), .speaker(speaker)
        );
    end
    endgenerate

    // AdLib: OPL2 at 3.58 MHz (osc / 4)
    logic [1:0] opl_div;
    logic       opl_cen;
    logic [7:0] opl_q;
    logic signed [15:0] opl_snd;
    always_ff @(posedge clk) begin
        opl_cen <= osc_ce && opl_div == 2'd3;
        if (osc_ce)
            opl_div <= opl_div + 1'b1;
    end

    jtopl2 opl (
        .rst(rst), .clk(clk), .cen(opl_cen),
        .din(wr_data), .addr(port[0]),
        .cs_n(!(io_cyc && sel_opl)), .wr_n(!(io_wr && sel_opl && wr_cnt == 2)),
        .dout(opl_q), .irq_n(), .snd(opl_snd), .sample()
    );

    // Port E9h: to the host
    always_ff @(posedge clk) begin
        e9_valid <= io_wr && wr_cnt == 2 && port[9:0] == 10'h0e9;
        e9_data <= wr_data;
    end

    // COM1 and the mouse on it
    logic [7:0] com1_q, m_rx_data;
    logic       m_rx_valid, m_rx_ready, com1_dtr, com1_rts;
    uart8250 #(.CLK_HZ(14318180.0 * OSC_DIV)) com1 (
        .clk(clk), .rst(rst), .a(port[2:0]),
        .rd(io_rd && sel_com1), .wr(io_wr && sel_com1 && wr_cnt == 2),
        .wdata(wr_data), .rdata(com1_q), .irq(com1_irq),
        .rx_valid(m_rx_valid), .rx_data(m_rx_data), .rx_ready(m_rx_ready),
        .tx_valid(), .tx_data(),
        .dtr(com1_dtr), .rts(com1_rts), .cts(1'b0), .dsr(1'b0), .ri(1'b0), .dcd(1'b0)
    );
    serial_mouse #(.CLK_HZ(14318180.0 * OSC_DIV)) mouse (
        .clk(clk), .rst(rst),
        .in_valid(mouse_valid), .in_data(mouse_data), .in_ready(mouse_ready),
        .dtr(com1_dtr), .rts(com1_rts),
        .rx_valid(m_rx_valid), .rx_data(m_rx_data), .rx_ready(m_rx_ready)
    );

    pcm_sampler #(.CLK_HZ(14318180.0 * OSC_DIV)) audio (
        .clk(clk), .rst(rst), .speaker(speaker), .snd_l(opl_snd >>> 1), .snd_r(opl_snd >>> 1),
        .valid(aud_valid), .left(aud_l), .right(aud_r)
    );

    generate
    if (!EXACT_CPU) begin : g_kbd
        xt_kbd kbd (
            .clk(clk), .rst(rst), .osc_ce(osc_ce),
            .clk_line(pb[6]), .clear(pb[7]),
            .host_valid(kbd_valid), .host_data(kbd_data), .host_ready(kbd_ready),
            .data(kbd_byte), .irq(kbd_irq)
        );
        assign kbd_clr_now = 0;
    end else begin : g_kbdx
        // XTCE-Blue's keyboard model, serviced every 16384 CPU clocks
        xt_kbdx kbdx (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos),
            .ppi_access((x_io_wr || x_io_rd) && sel_ppi), .pb(x_pb_now),
            .irq_clear_now(kbd_clr_now),
            .host_valid(kbd_valid), .host_data(kbd_data), .host_ready(kbd_ready),
            .data(kbd_byte), .irq(kbd_irq)
        );
    end
    endgenerate

    logic fdc_irq;
    logic com1_irq;
    assign irq = {1'b0, fdc_irq, 1'b0, com1_irq, 1'b0, ega_irq, kbd_irq, timer_out[0]};

    // DMA controller. Channel 0 does the DRAM refresh: on the XT, PIT
    // channel 1 sets a flip-flop that requests it every 15 us, and DACK0
    // clears it (the BIOS checks that channel 0 counts). Channel 2 serves
    // the floppy controller.
    //
    // The 8237 gets the bus (HLDA) when the CPU is between bus cycles; a CPU
    // bus cycle that starts meanwhile waits (READY low) until it is done.
    // Its memory cycles use the RAM port at {page, address}; the device side
    // of a transfer is the one whose DACK is active.
    logic       fdc_drq, fdc_dma_done, fdc_tc_done;
    logic [7:0] dma_rbyte;
    logic [3:0] dma_ack;

    generate
    if (!EXACT_CPU) begin : g_dma
        logic [3:0] dma_ack, dma_ack_n;     // the 8237's DACK outputs are active low
        logic       dma_hrq, refresh_req, timer1_d;
        logic [15:0] dma_a16;
        logic       dma_mr_n, dma_mw_n, dma_ior_n, dma_iow_n, dma_eop_n;
        logic       dma_mr_n_d, dma_mw_n_d;

        always_ff @(posedge clk) begin
            if (!dma_hrq)
                dma_hlda <= 0;
            else if (cpu_ce_pos && status == S_PASV && !cyc_active && wr_cnt == 0)
                dma_hlda <= 1;
            if (rst)
                dma_hlda <= 0;
        end

        assign dma_ack = ~dma_ack_n;

        // Page registers: 81h channel 2, 82h channel 3, 83h channel 1
        always_comb begin
            dma_addr = {4'd0, dma_a16};
            if (dma_ack[2]) dma_addr[19:16] = dma_page[1];
            if (dma_ack[3]) dma_addr[19:16] = dma_page[2];
            if (dma_ack[1]) dma_addr[19:16] = dma_page[3];
        end

        // Memory write at the end of the 8237's write command, with the address
        // and data latched during it (DACK and the address may be gone by then);
        // memory data for the device latched at the end of its read command
        always_ff @(posedge clk) begin
            dma_mr_n_d <= dma_mr_n;
            dma_mw_n_d <= dma_mw_n;
            dma_mem_we <= dma_hlda && dma_mw_n && !dma_mw_n_d;
            if (!dma_mw_n) begin
                dma_waddr <= dma_addr;
                dma_wbyte <= dma_wdata;
            end
            if (dma_mr_n && !dma_mr_n_d)
                dma_rbyte <= ram_q;
        end
        always_ff @(posedge clk) begin
            timer1_d <= timer_out[1];
            if (timer_out[1] && !timer1_d)
                refresh_req <= 1;
            else if (dma_ack[0])
                refresh_req <= 0;
            if (rst)
                refresh_req <= 0;
        end

        KF8237 dma (
            .clock(clk), .cpu_ce_posedge(cpu_ce_pos), .cpu_ce_negedge(cpu_ce_neg), .reset(rst),
            .chip_select_n(!(io_cyc && sel_dma)), .ready(1'b1), .hold_acknowledge(dma_hlda),
            .dma_request({1'b0, fdc_drq, 1'b0, refresh_req}), .data_bus_in(wr_data),
            .data_bus_out(dma_q),
            .io_read_n_in(io_read_n), .io_read_n_out(dma_ior_n), .io_read_n_io(),
            .io_write_n_in(io_write_n), .io_write_n_out(dma_iow_n), .io_write_n_io(),
            .end_of_process_n_in(1'b1), .end_of_process_n_out(dma_eop_n),
            .address_in(port[3:0]), .address_out(dma_a16), .output_highst_address(),
            .hold_request(dma_hrq), .dma_acknowledge(dma_ack_n), .address_enable(), .address_strobe(),
            .memory_read_n(dma_mr_n), .memory_write_n(dma_mw_n)
        );


        // The floppy's side of a channel 2 transfer: its end, terminal count
        logic dack2_d, fdc_tc;
        always_ff @(posedge clk) begin
            dack2_d <= dma_ack[2];
            if (!dma_ack[2])
                fdc_tc <= 0;
            else if (!dma_eop_n)
                fdc_tc <= 1;
        end
        assign fdc_dma_done = dack2_d && !dma_ack[2];
        assign fdc_tc_done = fdc_tc && fdc_dma_done;
        assign dma_wdata = dma_ack[2] ? fdc_dma_out : 8'hff;
        assign dbg_dma = {fdc_drq, dma_hrq, dma_hlda, dma_mw_n, dma_ack};    // dack active high
    end else begin : g_dmax
        // XTCE-Blue's 8237 and board arbitration (xt_dma); dma_hlda means
        // the DMA has the RAM's address (S1, S2)
        logic [3:0] page [4];
        logic       dack0;
        assign page[0] = 0;             // 87h: not decoded here
        assign page[1] = dma_page[3];   // 83h
        assign page[2] = dma_page[1];   // 81h
        assign page[3] = dma_page[2];   // 82h
        xt_dma dmax (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos),
            .cpu_t1(x_t1), .cpu_status(x_t1_status), .cpu_address(x_t1_address),
            .cpu_passive_or_halt(x_passive_or_halt), .cpu_lock(x_lock),
            .wr(x_io_wr && sel_dma), .rd(x_io_rd && sel_dma), .addr(port[3:0]), .wdata(wr_data_x),
            .rdata(dma_q), .page(page), .ready(x_board_ready),
            .pit_tick(x_pit_tick), .pit_out1(x_pit_out_next[1]), .fdc_drq(fdc_drq),
            .aen(), .mem_owner(dma_hlda), .dma_addr(dma_addr), .mem_rdata(ram_q),
            .mem_we(dma_mem_we), .mem_waddr(dma_waddr), .mem_wdata(dma_wbyte),
            .fdc_ack(fdc_dma_done), .fdc_rdata(dma_rbyte), .fdc_wdata(fdc_dma_out),
            .fdc_tc(fdc_tc_done), .dack0(dack0)
        );
        assign dma_ack = {2'b00, 1'b0, dack0};
        assign dbg_dma = {fdc_drq, 2'b00, dma_hlda, 1'b1, dma_ack};
    end
    endgenerate

    always_ff @(posedge clk) begin
        if (io_wr && sel_page) begin
            dma_page[port[1:0]] <= wr_data[3:0];
            if (port[1:0] == 2'd0)
                post_code <= wr_data;
        end
        if (io_wr && sel_nmi)
            nmi_mask <= wr_data[7];
        if (rst) begin
            post_code <= 0;
            nmi_mask <= 0;
        end
    end

    // =====================================================================
    // Display cards

    // Hercules and EGA 16.257 MHz dot clock: 16.257 MHz from clk by a phase accumulator
    localparam logic [31:0] MDA_INC = 32'(longint'(16.257e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] mda_phase;
    logic        mda_ce;
    always_ff @(posedge clk)
        {mda_ce, mda_phase} <= {1'b0, mda_phase} + {1'b0, MDA_INC};

    // VGA dot clocks: 25.175 and 28.322 MHz, the same way
    localparam logic [31:0] VGA25_INC = 32'(longint'(25.175e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    localparam logic [31:0] VGA28_INC = 32'(longint'(28.322e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] vga25_phase, vga28_phase;
    logic        vga25_ce, vga28_ce;
    always_ff @(posedge clk) begin
        {vga25_ce, vga25_phase} <= {1'b0, vga25_phase} + {1'b0, VGA25_INC};
        {vga28_ce, vga28_phase} <= {1'b0, vga28_phase} + {1'b0, VGA28_INC};
    end

    logic        c_ce, c_hs, c_vs, c_blank, h_ce, h_hs, h_vs, h_blank;
    logic [23:0] c_rgb, h_rgb;
    logic  [7:0] mda_io_q, mda_mem_q, ega_io_q, ega_mem_q;
    logic        ega_irq;

    generate
    if (EGAVGA) begin : g_ega
        // Writes as one pulse (the attribute controller's flip-flop toggles
        // on each); reads as levels (loading the latches again from the
        // same address changes nothing)
        assign dbg_cga = 0;
        assign dbg_cga2 = 0;
        assign dbg_crtc = 0;
        assign cga_io_q = 8'hff;
        assign cga_mem_q = 8'hff;
        ega #(.VGA(HAS_VGA)) ega_card (
            .clk(clk), .rst(rst), .dce14(osc_ce), .dce16(mda_ce),
            .dce25(vga25_ce), .dce28(vga28_ce),
            .io_wr(sel_egai && (EXACT_CPU ? x_io_wr && cpu_ce_pos : io_wr && wr_cnt == 2)),
            .io_rd(sel_egai && (EXACT_CPU ? x_io_rd : io_rd)),
            .io_a(port[9:0]), .io_wdata(EXACT_CPU ? wr_data_x : wr_data),
            .io_rdata(ega_io_q), .io_sel(ega_io_sel), .vse46_wr(1'b0),
            .mem_wr(!sel_mda && (EXACT_CPU ? x_mem_wr && cpu_ce_pos : mem_wr)),
            .mem_rd(!sel_mda && cyc_active && (cyc_type == S_MEMR || cyc_type == S_CODE)),
            .mem_lin(1'b0), .mem_a(cyc_addr), .mem_wdata(EXACT_CPU ? wr_data_x : wr_data),
            .mem_rdata(ega_mem_q), .mem_sel(ega_mem_sel),
            .irq(ega_irq), .s3_map(), .s3_cfg(), .s3_bar_wr(1'b0), .s3_bar_d(8'd0),
            .eng_go(1'b0), .mem_a_hi(2'd0), .vr_q(64'd0), .vr_done(1'b0), .sc_wr(1'b0), .sc_a(9'd0), .sc_cur_wr(1'b0), .sc_d(128'd0), .eng_row(19'd0), .eng_be(8'd0), .eng_wd(64'd0), .eng_q(),
            .ce(c_ce), .hs(c_hs), .vs(c_vs), .blank(c_blank), .rgb(c_rgb),
            .test_en(1'b0), .test_a(16'd0), .test_q(), .dbg_a(8'd0), .dbg_q()
        );
    end else if (!EXACT_CPU) begin : g_cga
        assign ega_io_q = 8'hff;
        assign ega_mem_q = 8'hff;
        assign ega_io_sel = 0;
        assign ega_mem_sel = 0;
        assign ega_irq = 0;
        assign dbg_cga = 0;
        assign dbg_cga2 = 0;
        assign dbg_crtc = 0;
        cga cga_card (
            .clk(clk), .rst(rst), .dce(osc_ce), .composite(composite),
            .comp_k_wr(ld_we && ld_font && ld_addr[13]), .comp_k_a(ld_addr[4:0]),
            .comp_k_wdata(ld_data),
            .io_wr(io_wr && sel_cgai && wr_cnt == 2), .io_rd(io_rd && sel_cgai),
            .io_a(port[3:0]), .io_wdata(wr_data), .io_rdata(cga_io_q),
            .mem_wr(mem_wr && sel_cga), .mem_a(cyc_addr[13:0]), .mem_wdata(wr_data),
            .mem_rdata(cga_mem_q),
            .font_wr(ld_we && ld_font && ld_addr[13:12] == 2'd0), .font_a(ld_addr[10:0]),
            .font_wdata(ld_data),
            .ce(c_ce), .hs(c_hs), .vs(c_vs), .blank(c_blank), .rgb(c_rgb)
        );
    end else begin : g_cgax
        // XTCE-Blue's CGA (cgax): its timing, VRAM and picture
        assign ega_io_q = 8'hff;
        assign ega_mem_q = 8'hff;
        assign ega_io_sel = 0;
        assign ega_mem_sel = 0;
        assign ega_irq = 0;
        cgax cga_card (
            .clk(clk), .rst(rst), .ce(cpu_ce_pos), .dce(osc_ce), .composite(composite),
            .io_wr(x_io_wr && sel_cgai), .io_rd(x_io_rd && sel_cgai), .io_a(port[3:0]),
            .io_wdata(wr_data_x), .io_rdata(cga_io_q),
            .mem_wr(x_mem_wr && sel_cga), .mem_a(cyc_addr[13:0]), .mem_wdata(wr_data_x),
            .mem_rdata(cga_mem_q),
            .font_wr(ld_we && ld_font && ld_addr[13:12] == 2'd0), .font_a(ld_addr[10:0]),
            .font_wdata(ld_data),
            .comp_k_wr(ld_we && ld_font && ld_addr[13]), .comp_k_a(ld_addr[4:0]),
            .comp_k_wdata(ld_data),
            .dbg(dbg_cga), .dbg2(dbg_cga2), .dbg_regs(dbg_crtc),
            .ce_out(c_ce), .hs(c_hs), .vs(c_vs), .blank(c_blank), .rgb(c_rgb)
        );
    end
    endgenerate

    mda #(.HERCULES(1)) mda_card (
        .clk(clk), .rst(rst), .dce(mda_ce),
        .io_wr(io_wr && sel_mdai && wr_cnt == 2), .io_rd(io_rd && sel_mdai),
        .io_a(port[3:0]), .io_wdata(wr_data), .io_rdata(mda_io_q),
        .mem_wr(mem_wr && sel_mda), .mem_a(cyc_addr[15:0]), .mem_wdata(wr_data),
        .mem_rdata(mda_mem_q), .mem_sel(mda_mem_sel),
        .font_wr(ld_we && ld_font && ld_addr[13:12] == 2'd1), .font_a(ld_addr[11:0]),
        .font_wdata(ld_data),
        .ce(h_ce), .hs(h_hs), .vs(h_vs), .blank(h_blank), .rgb(h_rgb)
    );

    // The primary display (SW1 bits 5-4 = 11: monochrome)
    wire mono = sw1[5:4] == 2'b11;
    assign vid_ce    = mono ? h_ce    : c_ce;
    assign vid_hs    = mono ? h_hs    : c_hs;
    assign vid_vs    = mono ? h_vs    : c_vs;
    assign vid_blank = mono ? h_blank : c_blank;
    assign vid_rgb   = mono ? h_rgb   : c_rgb;

    // =====================================================================
    // XT-IDE and disk

    logic [7:0]  ide_q;
    logic        ide_cs1, ide_cs3, ide_rd_n, ide_wr_n;
    logic [2:0]  ide_a;
    logic [15:0] ide_wdata, ide_rdata;

    xtide xtide (
        .clk(clk), .rst(rst), .mode(2'd2),
        .cs(io_cyc && sel_ide), .a(port[4:0]),
        .ior_n(!(io_rd && sel_ide)), .iow_n(!(io_wr && sel_ide)),
        .wdata(wr_data), .rdata(ide_q),
        .ide_cs1(ide_cs1), .ide_cs3(ide_cs3), .ide_a(ide_a),
        .ide_rd_n(ide_rd_n), .ide_wr_n(ide_wr_n),
        .ide_wdata(ide_wdata), .ide_rdata(ide_rdata)
    );

    // Mailbox clients: 0 the hard disk, 1 the floppy controller
    logic  [1:0] c_lock, c_req, c_write, c_done, c_idle, c_we;
    logic  [1:0] c_dev [2];
    logic  [3:0] c_count [2];
    logic [31:0] c_lba [2];
    logic [11:0] c_addr [2];
    logic  [7:0] c_wdata [2];

    ata_disk #(.DEV(2'd2)) hd (
        .clk(clk), .rst(rst), .sectors(hd_sectors),
        .cs1(ide_cs1), .cs3(ide_cs3), .a(ide_a), .rd_n(ide_rd_n), .wr_n(ide_wr_n),
        .wdata(ide_wdata), .rdata(ide_rdata), .irq(),
        .m_lock(c_lock[0]), .m_req(c_req[0]), .m_write(c_write[0]), .m_dev(c_dev[0]),
        .m_count(c_count[0]), .m_lba(c_lba[0]), .m_done(c_done[0]),
        .m_err(m_blk_err), .m_idle(c_idle[0]), .m_addr(c_addr[0]),
        .m_we(c_we[0]), .m_wdata(c_wdata[0]), .m_rdata(m_blk_rdata)
    );

    // =====================================================================
    // Floppy controller (ao486), its sectors through fdc_bridge

    logic  [7:0] fdc_q, fdc_dma_out;
    logic  [1:0] fdc_request;
    logic  [3:0] fdc_mgmt_addr;
    logic        fdc_mgmt_fddn, fdc_mgmt_wr, fdc_mgmt_rd;
    logic [15:0] fdc_mgmt_wdata, fdc_mgmt_rdata;
    logic        io_rd_d, io_rd_dd;
    logic  [7:0] fdc_rq;            // read data, latched after the read pulse

    // The controller's read data shows the addressed register every cycle
    // and a read of the data register moves on to the next result byte, so
    // the byte is taken right after the read pulse, as on PCXT_MiSTer
    always_ff @(posedge clk) begin
        io_rd_d <= io_rd && sel_fdc;
        io_rd_dd <= io_rd && sel_fdc && !io_rd_d;
        if (io_rd_dd)
            fdc_rq <= fdc_q;
    end

    floppy fdc (
        .clk(clk), .rst_n(!rst),
        .dma_req(fdc_drq), .dma_ack(fdc_dma_done), .dma_tc(fdc_tc_done),
        .dma_readdata(dma_rbyte), .dma_writedata(fdc_dma_out),
        .irq(fdc_irq),
        .io_address(port[2:0]),
        .io_read(io_rd && sel_fdc && !io_rd_d), .io_readdata(fdc_q),
        .io_write(io_wr && sel_fdc && wr_cnt == 2), .io_writedata(wr_data),
        .fdd0_inserted(),
        .mgmt_address(fdc_mgmt_addr), .mgmt_fddn(fdc_mgmt_fddn), .mgmt_write(fdc_mgmt_wr),
        .mgmt_writedata(fdc_mgmt_wdata), .mgmt_read(fdc_mgmt_rd), .mgmt_readdata(fdc_mgmt_rdata),
        .wp(2'b00), .clock_rate(28'(int'(14318180.0 * OSC_DIV))),
        .request(fdc_request)
    );

    logic [1:0] fdc_lines_ce;
    always_ff @(posedge clk)
        if (cpu_ce_pos)
            fdc_lines_ce <= {fdc_irq, fdc_drq};
    assign dbg_fdc = {fdc_lines_ce, dma_mem_we, dma_wbyte};

    fdc_bridge fdc_mb (
        .clk(clk), .rst(rst), .media0(fd_media0), .media1(fd_media1),
        .request(fdc_request), .mgmt_address(fdc_mgmt_addr), .mgmt_fddn(fdc_mgmt_fddn),
        .mgmt_write(fdc_mgmt_wr), .mgmt_writedata(fdc_mgmt_wdata), .mgmt_read(fdc_mgmt_rd),
        .mgmt_readdata(fdc_mgmt_rdata),
        .m_lock(c_lock[1]), .m_req(c_req[1]), .m_write(c_write[1]), .m_dev(c_dev[1]), .m_count(c_count[1]),
        .m_lba(c_lba[1]), .m_done(c_done[1]), .m_err(m_blk_err), .m_idle(c_idle[1]),
        .m_addr(c_addr[1]), .m_we(c_we[1]), .m_wdata(c_wdata[1]), .m_rdata(m_blk_rdata)
    );

    blk_arb mb_arb (
        .clk(clk), .rst(rst),
        .c_lock(c_lock), .c_req(c_req), .c_write(c_write), .c_dev(c_dev), .c_count(c_count), .c_lba(c_lba),
        .c_kind(2'b00), .c_ext('{64'd0, 64'd0}),
        .c_done(c_done), .c_idle(c_idle), .c_addr(c_addr), .c_we(c_we), .c_wdata(c_wdata),
        .m_req(m_blk_req), .m_write(m_blk_write), .m_dev(m_blk_dev), .m_count(m_blk_count),
        .m_lba(m_blk_lba), .m_kind(), .m_ext(), .m_done(m_blk_done), .m_idle(m_blk_idle),
        .m_addr(m_blk_addr), .m_we(m_blk_we), .m_wdata(m_blk_wdata)
    );

    // =====================================================================
    // Read data to the CPU

    always_comb begin
        din = 8'hff;
        case (cyc_type)
        S_CODE, S_MEMR:
            if (sel_ram)       din = ram_q;
            else if (sel_mda)  din = mda_mem_q;
            else if (sel_ega)  din = ega_mem_q;
            else if (sel_cga)  din = cga_mem_q;
            else if (sel_rome) din = rome_q;
            else if (sel_romc) din = romc_q;
            else if (sel_romf) din = romf_q;
        S_IOR:
            if (sel_pic)       din = pic_q;
            else if (sel_pit)  din = pit_q;
            else if (sel_ppi)  din = ppi_q;
            else if (sel_dma)  din = dma_q;
            else if (sel_cgai) din = cga_io_q;
            else if (sel_egai && ega_io_sel) din = ega_io_q;
            else if (sel_mdai) din = mda_io_q;
            else if (sel_ide)  din = ide_q;
            else if (sel_opl)  din = opl_q;
            else if (sel_fdc)  din = fdc_rq;
            else if (sel_com1) din = com1_q;
        S_INTA:
            din = pic_q;
        default: ;
        endcase
    end
endmodule

`default_nettype wire
