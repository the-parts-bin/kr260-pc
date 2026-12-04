// IBM PC/AT (5170) class machine (docs/M4.md): the SPK286 80286 core
// (cache/spk286, MIT) on a 16-bit system bus; or (CPU=386, docs/M5.md) z386
// (cache/z386, rtl/cpu/z386; Apache-2.0) on the same board, as a 386SX:
// its doublewords as 16-bit cycles through machines/at/z386_atbus.sv; or
// (CPU=486, docs/M6.md) z486 (cache/z486, Apache-2.0), whose bus is z386's,
// through the same bridge.
//
// The CPU, RAM, the ROMs, and the AT system board's chips: two 8259s in
// cascade (KF8259; master 20h, slave A0h on its IRQ2), the 8254 timer
// (KF8253 at 40h, with the 8254's read-back; counter 0 IRQ0, 1 the refresh request, 2 the speaker),
// port 61h (speaker, the refresh toggle the BIOS times with), the MC146818
// RTC with CMOS RAM at 70h/71h (its periodic interrupt on IRQ8; 70h bit 7 is
// the NMI mask), the 8042 keyboard controller at 60h/64h (IRQ1, the A20
// gate, the CPU reset), the first 8237 (KF8237 at 00h, the 8-bit channels,
// pages at 80h-8Fh; it takes the bus through the 286's HOLD), the second
// 8237 (C0h-DEh, its registers on even ports; the 16-bit channels have no
// devices yet, so only its registers), port 80h for
// POST codes. The cards: the VGA (rtl/video/ega, VGA mode; its vertical
// interrupt on IRQ9, the AT's IRQ2), the floppy controller (ao486's, 3F0h,
// DMA 2, IRQ6), the hard disk on the AT's IDE port (1F0h-1F7h and 3F6h,
// IRQ14, 16-bit data transfers) and, the same disk, through an XT-IDE
// adapter (300h, for the XTIDE Universal BIOS's XT build), the AdLib (388h:
// an OPL2, on the 386 and 486 an OPL3) and COM1 (3F8h, IRQ4, a Microsoft
// serial mouse on it) as on the XT, a Sound Blaster Pro (rtl/audio/sb_pro.sv:
// 220h, IRQ5, DMA 1; its FM is the same chip, also at 220h-223h and
// 228h-229h: with the OPL2 without the Pro's second chip, with the OPL3 as
// a Pro 2), the disks'
// sectors through the disk mailbox, an NE2000 (340h, IRQ3; its frames
// through the same mailbox); DMA to and from DDR as well. Not yet:
// transfers on the 16-bit DMA channels.
//
// Memory map (24-bit physical addresses, A20 gated by the 8042): 00000-9FFFF
// RAM (RAM_BYTES), from 100000 extended memory (EXT_KB; in the same
// UltraRAM, after the base memory), then DDR_KB more in DDR (ddr_*: 16-byte
// lines through rtl/mem/ddr_port.sv; the bus waits for it; not for DMA yet);
// ext_kb limits the two at run time (the host sets it with the machine in
// reset, and writes the CMOS RAM to match); the CMOS RAM's defaults report
// both, A0000-BFFFF the VGA, C0000-DFFFF option ROMs (128K: the
// VGA BIOS at C0000, the XTIDE BIOS at C8000), F0000-FFFFF the system BIOS
// (64K), also at FF0000-FFFFFF where the 286 starts (CS base FF0000, IP
// FFF0). The host loads the ROMs through the load port (ld_*, a physical
// address) while the machine is in reset; with ld_font it writes the CMOS
// RAM (3000-303F), which it reads back through peek_* (00-3F; the
// battery: pc-run keeps it in a file).
//
// Bus: SPK286's normalised 80286 bus; a cycle stays valid until READY.
// Memory on the board is 16 bits wide. The 8-bit devices sit behind the AT's
// bus conversion: each byte is a sub-cycle on the device's lane (a word
// access is two: the even byte, then the odd one), the byte at an even
// address on D7-0, at an odd one on D15-8. Interrupt acknowledge is the
// 286's two INTA cycles to both 8259s; the slave answers the second when
// the master names it on the cascade lines.
//
// Timing: a bus cycle lasts at least what it does on the 5170: 2 clocks,
// plus 1 wait state for memory, 4 for each byte on the 8-bit bus; memory
// cycles in the CPU's clocks (cpu_tick at CPU_MHZ), the slots' and I/O
// cycles in the ISA bus's (isa_tick at BUS_MHZ: the 5170's bus runs with
// its 286; a 386 board's stays near 8 MHz, and the IBM BIOS's loops that
// wait on the refresh toggle need it). The core's instruction budgets (Intel's counts)
// assume zero wait states and a full queue, so the clocks the CPU really
// stalls are charged to it (timing_read_wait_event): a read's wait states,
// and all of a code fetch made with the queue empty (after a jump).
`default_nettype none

module at_machine #(
    parameter int OSC_DIV = 4,          // clk = OSC_DIV x 14.31818 MHz
    parameter int CPU = 286,            // 286: SPK286; 386: z386; 486: z486
    parameter real CPU_MHZ = 8.0,       // the CPU's bus clock (the 5170: 6 or 8)
    parameter real BUS_MHZ = 8.0,       // the ISA bus clock (I/O, the cards)
    parameter int RAM_BYTES = 655360,
    parameter int EXT_KB = 1024,        // extended memory from 1M (UltraRAM)
    parameter int DDR_KB = 0,           // then extended memory in DDR
    // CMOS 10h, the floppy drives: the controller model behaves as an 80-track
    // drive, which PhoenixBIOS detects (a 1.44M drive, 40h); the IBM 5170 BIOS
    // (1985) knows no 3.5" drives (360K, 10h)
    parameter logic [7:0] FLOPPY_TYPES = CPU >= 386 ? 8'h40 : 8'h10,
    // The FM chip: an OPL3 (opl3_fpga: AdLib at 388-38B, the Sound Blaster's
    // 2x0-2x3 as a Pro 2's) on the 386 and 486, else an OPL2 (jtopl: 388-389,
    // the Pro's left chip at 2x0-2x1 and both at 2x8-2x9)
    parameter bit OPL3 = CPU >= 386,
    // The VGA with the ET4000AX's extensions (rtl/video/ega; docs/M6.md):
    // for the Tseng video BIOS
    parameter bit ET4000 = 0,
    // An EGA in place of the VGA (the 286 AT: make MACHINE=at EGA=1), with an
    // EGA BIOS at C0000 (the IBM one or a compatible card's)
    parameter bit EGA = 0,
    // The PCI board's display: an S3 Trio64V+ on its PCI bus (rtl/video/s3;
    // docs/M7.md) in place of the ISA VGA; its BIOS the expansion ROM (the
    // option ROM the host loads at C0000, there only through its ROM BAR)
    parameter bit S3 = 0,
    parameter int S3_MB = 1,            // its memory (4: past 1 MB in DDR, vm_*, vr_*)
    // A Sound Blaster 16 in place of the Pro (rtl/audio/sb_pro.sv), its
    // 16-bit DMA on channel 5 (the second 8237): on the 486
    parameter bit SB16 = CPU >= 486,
    // The 486's x87 (z486's): its errors on IRQ13, port F0h to go on past
    // them (the AT's coprocessor logic)
    parameter bit X87 = CPU >= 486,
    // An NE2000 (rtl/io/ne2000.sv; 340h, IRQ3), its wire Linux's
    parameter bit NE2000 = 1,
    // The 386's and 486's memory on their own 32-bit local bus, as on a
    // 386DX or 486 board (not the AT's 16-bit bus): LB_MHZ the bus clock, a
    // doubleword taking LB_FIRST of its clocks, a burst's later ones
    // LB_NEXT (a board with a second-level cache: 3-2-2-2)
    parameter bit LOCAL_BUS = CPU >= 386,
    parameter real LB_MHZ = 33.0,
    parameter int LB_FIRST = 3,
    parameter int LB_NEXT = 2,
    parameter int LB_WRITE = 2,         // a write: zero wait states (posted)
    // The PCI cards' cycles on the local bus keep the PCI bus's own clock
    // and timing when the memory's differ (the PCI board's 66 MHz memory)
    parameter real CARD_MHZ = LB_MHZ,
    parameter int CARD_FIRST = LB_FIRST,
    parameter int CARD_NEXT = LB_NEXT,
    parameter int CARD_WRITE = LB_WRITE,
    // ISA Plug and Play (rtl/io/isapnp.sv) for the SB16 and the NE2000: their
    // descriptions from the host (load port 4000h), their activate bits
    // gating their decode
    parameter bit PNP = SB16,
    // A second-level cache (rtl/mem/l2_cache.sv: two ways, write-back) in
    // front of the memory in DDR, as on 386 and 486 boards: L2_SETS x 2 x 16
    // bytes (0: none)
    parameter int L2_SETS = CPU >= 386 ? 4096 : 0,
    // The PCI board (docs/M7.md): a 430HX and a PIIX3 (rtl/chipset/pci) in
    // place of the AT's bus logic, 32-bit addresses, RAM to DDR_KB past 1 MB,
    // shadow RAM at C0000-FFFFF (the PAM registers), a 128K BIOS ROM at
    // E0000-FFFFF and at the top of 4 GB; the ISA world behind the PIIX3 as
    // on the AT board
    parameter bit PCI = 0,
    // z486 with the Pentium's additions (CPUID, RDTSC, the MSRs, EFLAGS.ID, what
    // comes after them); 0: a 486, on either board
    parameter bit P5 = PCI,
    // The Voodoo Graphics on the PCI board's second slot, by the S3
    // (rtl/video/voodoo, docs/M7.md): its memory through m_axi_r, the
    // scanout's through m_axi_s, from vd_base on
    parameter bit VOODOO = 0
) (
    input  wire         clk,
    input  wire         rst,

    // Host load port (the BIOS ROM)
    input  wire         ld_we,
    input  wire         ld_font,        // the other space: 3000-303F the CMOS RAM
                                        // (the XT's fonts are at 0000-1FFF)
    input  wire  [23:0] ld_addr,
    input  wire   [7:0] ld_data,
    // The host reads machine state: 00-3F the CMOS RAM, 40 the keyboard's
    // LEDs, 41-42 and 4000-FFFF the logic analyzer (a clock later)
    input  wire  [15:0] peek_addr,
    output logic [31:0] peek_data,

    // The XT's configuration switches, for an XT BIOS on this machine (see
    // port 62h below)
    input  wire   [7:0] sw1,

    // Extended memory the machine has, in KB (0: EXT_KB + DDR_KB, the most);
    // changed with the machine in reset
    input  wire  [15:0] ext_kb,

    // Keyboard scancodes from the host (set 1)
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output logic        kbd_ready,

    // Microsoft serial mouse packets from the host (COM1)
    input  wire         mouse_valid,
    input  wire   [7:0] mouse_data,
    output logic        mouse_ready,
    input  wire         mouse_ps2,      // the mouse is on the 8042's aux port (IRQ12), not COM1

    // Bytes written to port E9h (the Bochs debug port): test programs'
    // output to the host
    output logic        e9_valid,
    output logic  [7:0] e9_data,

    // The Voodoo's clock (100 MHz) and memory
    input  wire         vd_clk,
    input  wire  [39:0] vd_base,
    output logic [3:0]  m_axi_r_awid,
    output logic [39:0]  m_axi_r_awaddr,
    output logic [7:0]  m_axi_r_awlen,
    output logic [2:0]  m_axi_r_awsize,
    output logic [1:0]  m_axi_r_awburst,
    output logic  m_axi_r_awlock,
    output logic [3:0]  m_axi_r_awcache,
    output logic [2:0]  m_axi_r_awprot,
    output logic [3:0]  m_axi_r_awqos,
    output logic  m_axi_r_awvalid,
    input  wire  m_axi_r_awready,
    output logic [127:0]  m_axi_r_wdata,
    output logic [15:0]  m_axi_r_wstrb,
    output logic  m_axi_r_wlast,
    output logic  m_axi_r_wvalid,
    input  wire  m_axi_r_wready,
    input  wire [3:0]  m_axi_r_bid,
    input  wire [1:0]  m_axi_r_bresp,
    input  wire  m_axi_r_bvalid,
    output logic  m_axi_r_bready,
    output logic [3:0]  m_axi_r_arid,
    output logic [39:0]  m_axi_r_araddr,
    output logic [7:0]  m_axi_r_arlen,
    output logic [2:0]  m_axi_r_arsize,
    output logic [1:0]  m_axi_r_arburst,
    output logic  m_axi_r_arlock,
    output logic [3:0]  m_axi_r_arcache,
    output logic [2:0]  m_axi_r_arprot,
    output logic [3:0]  m_axi_r_arqos,
    output logic  m_axi_r_arvalid,
    input  wire  m_axi_r_arready,
    input  wire [3:0]  m_axi_r_rid,
    input  wire [127:0]  m_axi_r_rdata,
    input  wire [1:0]  m_axi_r_rresp,
    input  wire  m_axi_r_rlast,
    input  wire  m_axi_r_rvalid,
    output logic  m_axi_r_rready,
    output logic [39:0]  m_axi_s_araddr,
    output logic [7:0]  m_axi_s_arlen,
    output logic [2:0]  m_axi_s_arsize,
    output logic [1:0]  m_axi_s_arburst,
    output logic [3:0]  m_axi_s_arcache,
    output logic [2:0]  m_axi_s_arprot,
    output logic  m_axi_s_arvalid,
    input  wire  m_axi_s_arready,
    input  wire [127:0]  m_axi_s_rdata,
    input  wire  m_axi_s_rlast,
    input  wire  m_axi_s_rvalid,
    output logic  m_axi_s_rready,

    // Raster (the VGA's dot clock enable)
    output logic        vid_ce,
    output logic        vid_hs,
    output logic        vid_vs,
    output logic        vid_blank,
    output logic [23:0] vid_rgb,

    // Disk mailbox, machine side (rtl/io/blk_mailbox.sv), as on the XT
    input  wire  [31:0] fd_media0,
    input  wire  [31:0] fd_media1,
    // The IDE drives present (primary master, slave, secondary master,
    // slave), which Linux implements (rtl/storage/ide_chan.sv)
    input  wire   [3:0] ide_present,
    input  wire         net_rx,         // Linux has received frames for the NE2000
    input  wire         vga_only,       // show the VGA, even when the Voodoo is on
    output logic        m_blk_req,
    output logic        m_blk_write,
    output logic  [1:0] m_blk_dev,
    output logic  [3:0] m_blk_count,
    output logic [31:0] m_blk_lba,
    output logic        m_blk_kind,
    output logic [63:0] m_blk_ext,
    input  wire         m_blk_done,
    input  wire         m_blk_err,
    input  wire  [95:0] m_blk_resp,
    input  wire         m_blk_idle,
    output logic [11:0] m_blk_addr,
    output logic        m_blk_we,
    output logic  [7:0] m_blk_wdata,
    input  wire   [7:0] m_blk_rdata,

    // The S3's video memory, its writes for the copy in DDR
    // (rtl/video/s3/s3_vram_mirror.sv)
    output logic        vm_go,
    output logic [18:0] vm_row,
    output logic  [7:0] vm_be,
    output logic [63:0] vm_wd,
    input  wire         vm_room,
    output logic        vr_req,
    output logic [18:0] vr_row,
    input  wire  [63:0] vr_q,
    input  wire         vr_done,
    // S3: the display past 1 MB (s3_scanout)
    output logic        sc_go,
    output logic        sc_cur,
    output logic [21:4] sc_cur_line,
    output logic [21:4] sc_line,
    output logic  [8:0] sc_beats,
    output logic        sc_bank,
    input  wire         sc_busy,
    input  wire         sc_over,
    input  wire         sc_wr,
    input  wire   [8:0] sc_a,
    input  wire         sc_cur_wr,
    input  wire [127:0] sc_d,

    // Extended memory in DDR (DDR_KB), 16-byte lines (rtl/mem/ddr_port.sv)
    output logic        ddr_req,
    output logic        ddr_we,
    output logic [25:4] ddr_line,
    output logic [15:0] ddr_wbe,
    output logic [127:0] ddr_wdata,
    input  wire         ddr_done,
    input  wire [127:0] ddr_rdata,

    output logic        speaker,
    output logic        aud_valid,      // 48 kHz stereo samples
    output logic [15:0] aud_l,
    output logic [15:0] aud_r,
    // CD audio for the sound card (pc-run's, through the shell's FIFO):
    // {left, right} while cd_valid; cd_take takes one, cd_data follows a
    // clock later
    input  wire         cd_valid,
    input  wire  [31:0] cd_data,
    output logic        cd_take,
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
    logic [1:0] div3;
    logic       osc_ce, timer_clk, dma_ce_pos, dma_ce_neg;
    always_ff @(posedge clk) begin
        divo <= divo == 4'(OSC_DIV - 1) ? 4'd0 : divo + 1'b1;
        osc_ce <= divo == 4'(OSC_DIV - 2);
        dma_ce_pos <= 0;
        dma_ce_neg <= 0;
        if (osc_ce) begin
            div6 <= div6 == 3'd5 ? 3'd0 : div6 + 1'b1;
            if (div6 == 3'd5)
                timer_clk <= !timer_clk;
            // The 8237's clock: osc / 3 (4.77 MHz, the XT's; the AT's is 4)
            div3 <= div3 == 2'd2 ? 2'd0 : div3 + 1'b1;
            dma_ce_pos <= div3 == 2'd2;
            dma_ce_neg <= div3 == 2'd0;
        end
        if (rst) begin
            div6 <= 0;
            div3 <= 0;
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
    //
    // SPK286's profiled variant: each instruction takes at least its Intel
    // documented clock count, counted in the 286's clocks (cpu_tick at
    // CPU_MHZ); the AT BIOS measures the CPU against the refresh toggle and
    // stops (POST 11h) on a machine outside 6-8 MHz.
    //
    // z386 runs on the machine clock, from its caches; its bus cycles take
    // the board's time (cpu_tick at CPU_MHZ). DMA writes to memory are
    // snooped into its caches.

    localparam logic [31:0] CPU_INC = 32'(longint'(CPU_MHZ * 1e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] cpu_phase;
    logic        cpu_tick;
    always_ff @(posedge clk)
        {cpu_tick, cpu_phase} <= {1'b0, cpu_phase} + {1'b0, CPU_INC};

    localparam logic [31:0] BUS_INC = 32'(longint'(BUS_MHZ * 1e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] isa_phase;
    logic        isa_tick;
    always_ff @(posedge clk)
        {isa_tick, isa_phase} <= {1'b0, isa_phase} + {1'b0, BUS_INC};

    logic [31:0] address;
    logic [15:0] data_out, din;
    logic        data_oe, bus_valid, bus_write, bus_bhe_n, bus_lock, ready;
    // A whole memory doubleword on the local bus (the bridge's WIDE)
    logic        bus_wide, bus_next, wide_ack;
    logic  [3:0] bus_be;
    logic [31:0] data_out32, din32;
    // ... and a whole cache line (the bridge's LINE: the Pentium-like CPU's
    // line fills from DDR in one cycle, as soon as the L2 has the line)
    logic        bus_line, line_ack;
    logic [127:0] din128;
    // Posted writes to DDR (the Pentium-like CPU's): a queue of PW_N lines,
    // the CPU's READY in the clock it offers the write while there is room
    // (pw_fast), a write to the last queued line merged into it; drained a
    // line at a time (pw_go, the head on the DDR port) when the port is
    // free, a CPU read going first unless its line is queued. Other DDR
    // cycles, and the DMA's bus, wait for the queue to empty.
    localparam int PW_N = 4;
    logic        pw_go, pw_fast;
    logic [25:4] pw_qline [PW_N];
    logic [15:0] pw_qwbe [PW_N];
    logic [127:0] pw_qdata [PW_N];
    logic  [1:0] pw_head, pw_tail;
    logic [PW_N-1:0] pw_qvalid;
    logic  [2:0] pw_count;
    wire         pw_req = pw_count != 0;    // something queued
    wire  [25:4] pw_line = pw_qline[pw_head];
    wire  [15:0] pw_wbe = pw_qwbe[pw_head];
    wire [127:0] pw_wdata = pw_qdata[pw_head];
    logic        ready_q, wide_ack_q;
    logic        ddr_rd_early;
    logic        l2_accept;             // the L2 takes a request now
    assign ready = ready_q || pw_fast;
    assign wide_ack = wide_ack_q || pw_fast;
    logic  [3:0] bus_status;
    logic        intr;
    logic  [3:0] queue_count;
    logic        stall_tick;
    logic        kbc_reset, a20_kbc;
    // A20 as the CPU and the decode see it: the gate (the keyboard
    // controller's), held open from a CPU reset to the first memory cycle
    // below 1 MB (after the BIOS's far jump from the reset vector), as
    // chipsets do. The reset vector is at the top of memory (FFFFF0), and a
    // reset by the keyboard controller (Windows' restart) leaves the gate as
    // it was: masked, the CPU would start at EFFFF0, in RAM.
    logic        a20_hold;
    logic        a20_pci;               // the PCI board's port 92h
    wire         a20 = a20_kbc || a20_hold || a20_pci;
    logic        dma_hrq, dma_hlda;
    // The coprocessor's error (FERR#) and the AT's answer to it (IGNNE#)
    logic        fpu_ferr, fpu_ignne;
    logic [23:0] dma_waddr;
    logic        dma_mem_we;
    logic  [4:0] cpu_rst_cnt;
    logic        cpu_shutdown;      // a triple fault: resets the CPU, as the AT's logic did
    logic [15:0] dbg_cs;            // where the CPU is (z386 and z486; the logic analyzer's)
    logic [31:0] dbg_eip;
    logic [15:0] dbg_x87_cw = 16'hffff; // the x87's control word (z486; the logic analyzer's)
    wire         cpu_rst = rst || cpu_rst_cnt != 0;

    // synthesis translate_off
    logic cpu_rst_d;
    always @(posedge clk) begin
        cpu_rst_d <= cpu_rst;
        if (kbc_reset)
            $display("%0t: CPU RESET by the keyboard controller", $time);
        if (cpu_shutdown)
            $display("%0t: CPU RESET by a shutdown", $time);
        if (cpu_rst_d && !cpu_rst && !rst)
            $display("%0t: CPU RESET over", $time);
    end
    // synthesis translate_on
    always_ff @(posedge clk)
        if (rst)
            cpu_rst_cnt <= 0;
        else if (kbc_reset || cpu_shutdown || pci_reset)
            cpu_rst_cnt <= '1;
        else if (cpu_rst_cnt != 0)
            cpu_rst_cnt <= cpu_rst_cnt - 1'b1;

    generate
    if (CPU == 486) begin : g_486
        wire [31:2] z_addr;
        wire  [3:0] z_be;
        wire  [7:0] z_burst;
        wire [31:0] z_dout, z_din;
        wire        z_valid, z_ready, z_write, z_io, z_inta, z_resp;
        wire [15:0] z_cs;
        wire [31:0] z_eip;
        wire        z_pe, z_vm;
        // Lines come as bursts of words (with P5, a line from DDR in one
        // cycle, its words then on consecutive clocks)
        // (C0000-FFFFF: on the AT board ROM, the CPU drops writes there
        // itself; on the PCI board the PAM registers decide)
        // (the Pentium-like CPU's first-level caches: 32 KB of data, eight
        // ways of 4 KB (the index stays in the page offset), 16 KB of code)
        z486 #(.PROTECT_UMA_ROM(!PCI), .ENABLE_X87(X87), .P5(P5),
               .DCACHE_SET_BITS(P5 ? 8 : 7), .DCACHE_WAYS(P5 ? 8 : 4),
               .ICACHE_SET_BITS(P5 ? 8 : 7)) cpu (
            .clk(clk), .reset_n(!cpu_rst),
            .device_mmio_enable(1'b0), .device_mmio_base(32'd0),
            .addr(z_addr), .be(z_be), .burstcount(z_burst), .line_read(),
            .din(z_din), .line_din(128'd0), .dout(z_dout),
            .valid(z_valid), .ready(z_ready), .write(z_write), .io(z_io),
            .resp_valid(z_resp), .line_resp_valid(1'b0),
            .intr(intr), .nmi(1'b0), .inta(z_inta), .x87_ferr(fpu_ferr), .x87_ignne(fpu_ignne),
            .dbg_x87_cw(dbg_x87_cw),
            .snoop_addr({8'd0, dma_waddr}), .snoop_valid(dma_mem_we),
            .a20_enable(a20), .cpu_speed_sel(3'd0),
            .fast_off_req(1'b0), .cache_off_req(1'b0), .x87_off_req(1'b0),
            .single_step(1'b0),
            .dbg_CS(z_cs), .dbg_EIP(z_eip), .dbg_CS_base(), .dbg_pe(z_pe), .dbg_vm(z_vm), .dbg_x87_state(),
            .triple_fault_reset(cpu_shutdown)
        );
        // synthesis translate_off
        // Where the CPU is, every 2^20 clocks (about 18 ms)
        logic [19:0] z_sample;
        always_ff @(posedge clk) begin
            z_sample <= z_sample + 1'b1;
            if (z_sample == 0)
                $display("CPU CS:EIP=%04x:%08x pe=%0d vm=%0d bus: valid=%0d ready=%0d addr=%08x be=%x io=%0d wr=%0d inta=%0d burst=%0d",
                         z_cs, z_eip, z_pe, z_vm, z_valid, z_ready, {z_addr, 2'b00}, z_be, z_io, z_write, z_inta, z_burst);
        end
        // synthesis translate_on
        z386_atbus #(.WIDE(LOCAL_BUS), .LINE(LOCAL_BUS && P5)) bridge (
            .clk(clk), .rst(cpu_rst),
            .z_addr(z_addr), .z_be(z_be), .z_burstcount(z_burst), .z_dout(z_dout),
            .z_valid(z_valid), .z_write(z_write), .z_io(z_io), .z_inta(z_inta),
            .z_ready(z_ready), .z_din(z_din), .z_resp_valid(z_resp),
            .address(address), .data_out(data_out), .bus_valid(bus_valid), .bus_write(bus_write),
            .bus_bhe_n(bus_bhe_n), .bus_status(bus_status), .ready(ready), .din(din),
            .hold_request(dma_hrq && !pw_req && !pw_go), .hlda(dma_hlda),
            .bus_wide(bus_wide), .bus_be(bus_be), .data_out32(data_out32), .bus_next(bus_next),
            .wide_ack(wide_ack), .din32(din32),
            .bus_line(bus_line), .line_ack(line_ack), .din128(din128)
        );
        assign halted = 0;
        assign dbg_cs = z_cs;
        assign dbg_eip = z_eip;
        assign queue_count = 4'd1;
        assign data_oe = bus_write;
        assign bus_lock = 0;
    end else if (CPU == 386) begin : g_386
        assign fpu_ferr = 1'b0;
        wire [31:2] z_addr;
        wire  [3:0] z_be;
        wire  [7:0] z_burst;
        wire [31:0] z_dout, z_din;
        wire        z_valid, z_ready, z_write, z_io, z_inta, z_resp;
        wire [15:0] z_cs;
        wire [31:0] z_eip;
        wire        z_pe, z_vm;
        z386 #(.PROTECT_UMA_ROM(1)) cpu (
            .clk(clk), .reset_n(!cpu_rst),
            .addr(z_addr), .be(z_be), .burstcount(z_burst), .din(z_din), .dout(z_dout),
            .valid(z_valid), .ready(z_ready), .write(z_write), .io(z_io), .resp_valid(z_resp),
            .intr(intr), .nmi(1'b0), .inta(z_inta),
            .snoop_addr({8'd0, dma_waddr}), .snoop_valid(dma_mem_we),
            .a20m(!a20), .single_step(1'b0), .shutdown(cpu_shutdown),
            .dbg_CS(z_cs), .dbg_EIP(z_eip), .dbg_CS_base(), .dbg_pe(z_pe), .dbg_vm(z_vm)
        );
        // synthesis translate_off
        // Where the CPU is, every 2^20 clocks (about 18 ms), as on the 486
        logic [19:0] z_sample;
        always_ff @(posedge clk) begin
            z_sample <= z_sample + 1'b1;
            if (z_sample == 0)
                $display("CPU CS:EIP=%04x:%08x pe=%0d vm=%0d bus: valid=%0d ready=%0d addr=%08x be=%x io=%0d wr=%0d inta=%0d burst=%0d",
                         z_cs, z_eip, z_pe, z_vm, z_valid, z_ready, {z_addr, 2'b00}, z_be, z_io,
                         z_write, z_inta, z_burst);
        end
        // synthesis translate_on
        z386_atbus #(.WIDE(LOCAL_BUS)) bridge (
            .clk(clk), .rst(cpu_rst),
            .z_addr(z_addr), .z_be(z_be), .z_burstcount(z_burst), .z_dout(z_dout),
            .z_valid(z_valid), .z_write(z_write), .z_io(z_io), .z_inta(z_inta),
            .z_ready(z_ready), .z_din(z_din), .z_resp_valid(z_resp),
            .address(address), .data_out(data_out), .bus_valid(bus_valid), .bus_write(bus_write),
            .bus_bhe_n(bus_bhe_n), .bus_status(bus_status), .ready(ready), .din(din),
            .hold_request(dma_hrq), .hlda(dma_hlda),
            .bus_wide(bus_wide), .bus_be(bus_be), .data_out32(data_out32), .bus_next(bus_next),
            .wide_ack(wide_ack), .din32(din32),
            .bus_line(bus_line), .line_ack(1'b0), .din128(128'd0)
        );
        assign halted = 0;
        assign dbg_cs = z_cs;
        assign dbg_eip = z_eip;
        assign queue_count = 4'd1;      // no stalls to charge
        assign data_oe = bus_write;
        assign bus_lock = 0;
    end else begin : g_286
        assign fpu_ferr = 1'b0;
        assign dbg_cs = 0;
        assign dbg_eip = 0;
        assign address[31:24] = 0;
        assign bus_wide = 0;
        assign bus_be = 0;
        assign data_out32 = 0;
        assign bus_next = 0;
        assign bus_line = 0;
        spk286_profiled cpu (
            .clk(clk), .reset(cpu_rst), .ready(ready), .data_in(din),
            .historical_enable(1'b1), .cpu_boundary(cpu_tick), .timing_read_wait_event(stall_tick),
            .execute_enable(1'b1), .timing_policy_request(2'd0),
            .intr(intr), .nmi(1'b0), .hold_request(dma_hrq),
            .halted(halted), .shutdown(cpu_shutdown), .event_completed(),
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
            .debug_prefetch_count(queue_count),
            .debug_opcode(), .instruction_retired(), .microcode_fault(), .operand_blocked(),
            .debug_modrm(), .debug_displacement(), .debug_effective_offset(), .debug_operand_segment(),
            .fetch_request(1'b0), .fetch_request_ready(), .fetch_ready(1'b0), .fetch_valid(),
            .fetch_data(), .fetch_ip(), .fetch_blocked(),
            .address(address[23:0]), .data_out(data_out), .data_oe(data_oe), .bus_valid(bus_valid),
            .bus_write(bus_write), .bus_bhe_n(bus_bhe_n), .bus_status(bus_status),
            .bus_lock(bus_lock), .hlda(dma_hlda)
        );
    end
    endgenerate

    localparam logic [3:0] ST_INTA = 4'h0, ST_HALT = 4'h4, ST_MEMR = 4'h5, ST_MEMW = 4'h6,
                           ST_IOR = 4'h9, ST_IOW = 4'ha, ST_CODE = 4'hd;

    // =====================================================================
    // Decode

    // The address the board decodes: A20 gated; 24 bits on the AT's bus, 32
    // on the PCI board's
    wire [31:0] maddr = {PCI ? address[31:24] : 8'h00, address[23:21], address[20] && a20,
                         address[19:0]};
    wire is_io   = bus_status == ST_IOR || bus_status == ST_IOW;
    wire is_mem  = bus_status == ST_MEMR || bus_status == ST_MEMW || bus_status == ST_CODE;
    wire is_inta = bus_status == ST_INTA;
    always_ff @(posedge clk)
        if (cpu_rst)
            a20_hold <= 1;
        else if (bus_valid && is_mem && (PCI ? address[31:20] : 12'(address[23:20])) == 0)
            a20_hold <= 0;
    logic vga_mem_sel;
    localparam int EXT_BYTES = EXT_KB * 1024;
    localparam int EXT_MAX_KB = EXT_KB + DDR_KB;
    // Where extended memory ends (ext_kb, registered: quasi-static)
    logic [31:0] ext_end;
    always_ff @(posedge clk)
        ext_end <= 32'h100000 + 32'(ext_kb == 0 || 32'(ext_kb) > EXT_MAX_KB ?
                                   EXT_MAX_KB : 32'(ext_kb)) * 32'd1024;
    wire ext_ok = maddr < 32'h100000 || maddr < ext_end;
    wire lo16m = maddr[31:24] == 0;     // the ISA bus's 16 MB
    // The Pentium-like machines keep the base memory in DDR as well, behind
    // the L2 (at BASE_OFF, past the shadow RAM): its UltraRAMs go to a 512 KB
    // L2 (L2_N sets), in UltraRAM too
    localparam bit BASE_DDR = P5;
    localparam int L2_N = P5 ? 16384 : L2_SETS;
    localparam int BASE_OFF = DDR_KB * 1024 + 262144;
    // RAM at a physical address (UltraRAM's): the base memory, then extended
    // memory
    function automatic logic in_ram(logic [23:0] a);
        return (!BASE_DDR && a < 24'(RAM_BYTES)) ||
               (a >= 24'h100000 && a < 24'(32'h100000 + EXT_BYTES));
    endfunction
    function automatic logic [23:0] ram_offset(logic [23:0] a);
        return a < 24'h100000 ? a : a - 24'h100000 + 24'(RAM_BYTES);
    endfunction
    // The PCI board's C0000-FFFFF: per segment (the PAM registers) reads
    // and writes to the shadow RAM (in DDR, after extended memory) or to
    // the bus (the ISA cards' ROMs, the BIOS ROM); its BIOS ROM also at
    // the top of 4 GB
    logic [1:0] pam [0:12];
    // The IDE channels the PCI board's PIIX3 decodes (primary, secondary)
    logic [1:0] ide_en;
    wire  [1:0] ide_on = PCI ? ide_en : 2'b11;
    wire       in_shadow = PCI && maddr[31:18] == 14'h0003;     // C0000-FFFFF
    wire [1:0] seg_pam = pam[maddr[17:16] == 2'b11 ? 4'd12 : maddr[17:14]];
    wire       shadow_ram = in_shadow && (bus_write ? seg_pam[1] : seg_pam[0]);
    wire       rom_top = PCI && maddr[31:17] == 15'h7fff;      // FFFE0000-FFFFFFFF
    wire sel_ram = is_mem && lo16m && in_ram(maddr[23:0]) && ext_ok;
    wire sel_rom = is_mem && (PCI ? (maddr[31:17] == 15'h0007 && !shadow_ram) || rom_top :   // E0000-FFFFF
                                    maddr[23:16] == 8'h0f || maddr[23:16] == 8'hff);
    wire sel_opt = is_mem && lo16m && maddr[23:17] == 7'b0000110 && !shadow_ram && !S3;    // C0000-DFFFF
    wire sel_vga = is_mem && vga_mem_sel && maddr[31:20] == 0;     // an 8-bit card
    // The PCI card (S3): its memory (the window, the framebuffer, the
    // engine's MMIO), its engine's I/O ports, its expansion ROM (the option
    // ROM's contents)
    logic card_hit, card_rom_hit, vd_hit;
    wire sel_card = S3 && (is_mem && (card_hit || vd_hit) && !rom_top && !sel_ram && !sel_ddr || is_io && card_hit);
    wire sel_rombar = S3 && is_mem && card_rom_hit && !sel_ram && !sel_ddr;
    wire lo_en = !address[0];           // D7-0: an even address
    wire hi_en = !bus_bhe_n;            // D15-8
    // DDR after the UltraRAM's extended memory
    localparam logic [31:0] DDR_START = 32'h100000 + EXT_BYTES;
    localparam logic [31:0] DDR_END = 32'h100000 + EXT_BYTES + DDR_KB * 1024;
    // (the ROM's copy at FF0000 comes first: a 16 MB machine's last 64K)
    wire        base_ddr = BASE_DDR && maddr < 32'(RAM_BYTES);
    wire        sel_ddr = is_mem && DDR_KB != 0 && (maddr >= DDR_START && maddr < DDR_END &&
                          ext_ok && !sel_rom || shadow_ram || base_ddr);
    wire [25:0] ddr_off = shadow_ram ? 26'(DDR_KB * 1024) + 26'(maddr[17:0]) :
                          base_ddr ? 26'(BASE_OFF) + 26'(maddr[19:0]) : 26'(maddr - DDR_START);
    // The port is the CPU's, or the DMA's while it has the bus (the CPU's
    // bus cycles are then idle): a byte a cycle (below)
    // The machine's side of the DDR port: through the second-level cache
    logic        c_ddr_req, c_ddr_we, c_ddr_done;
    logic [25:4] c_ddr_line;
    logic [15:0] c_ddr_wbe;
    logic [127:0] c_ddr_wdata, c_ddr_rdata;
    logic        l2_look, l2_hit, l2_wb, l2_stall;
    logic        sc_start;
    logic        ram_ev;                // a cycle to the base memory
    logic [19:4] ram_ev_a;
    logic [31:0] mp_q;                  // the memory's counters (peek 0400h)
    if (PCI) begin : g_perf
        // (the base memory as a line in the top of the window, past the
        // shadow RAM, for the model)
        mem_perf perf (
            .clk(clk), .rst(rst),
            .l2_look(l2_look), .l2_hit(l2_hit), .l2_we(c_ddr_we), .l2_line(c_ddr_line),
            .l2_wb(l2_wb), .l2_stall(l2_stall),
            .conv(ram_ev), .conv_line(22'h3f4000 + 22'(ram_ev_a)),
            .vm_noroom(!vm_room), .vr_req(vr_req), .sc_go(sc_go), .sc_start(sc_start),
            .sc_busy(sc_busy), .sc_over(sc_over), .a(peek_addr[4:0]), .q(mp_q)
        );
    end else begin : g_no_perf
        assign mp_q = 0;
    end
    if (L2_N != 0) begin : g_l2
        l2_cache #(.AW(26), .SETS(L2_N), .ULTRA(P5), .VICTIM(P5)) l2 (
            .clk(clk), .rst(rst), .flush(1'b0),
            .req(c_ddr_req), .we(c_ddr_we), .line(c_ddr_line), .wbe(c_ddr_wbe),
            .wdata(c_ddr_wdata), .done(c_ddr_done), .rdata(c_ddr_rdata),
            .m_req(ddr_req), .m_we(ddr_we), .m_line(ddr_line), .m_wbe(ddr_wbe),
            .m_wdata(ddr_wdata), .m_done(ddr_done), .m_rdata(ddr_rdata),
            .busy(), .accept(l2_accept), .ev_look(l2_look), .ev_hit(l2_hit), .ev_wb(l2_wb),
            .ev_stall(l2_stall)
        );
    end else begin : g_no_l2
        assign l2_accept = 1;
        assign l2_look = 0;
        assign l2_hit = 0;
        assign l2_wb = 0;
        assign l2_stall = 0;
        assign ddr_req = c_ddr_req;
        assign ddr_we = c_ddr_we;
        assign ddr_line = c_ddr_line;
        assign ddr_wbe = c_ddr_wbe;
        assign ddr_wdata = c_ddr_wdata;
        assign c_ddr_done = ddr_done;
        assign c_ddr_rdata = ddr_rdata;
    end
    logic        bus_ddr_req, dma_ddr_req, dma_ddr_we;
    logic        card_req, card_done;   // the PCI cards' cycle
    logic [31:0] card_rdata;
    logic        s3_done, vd_done;
    logic [31:0] s3_rdata, vd_rdata;
    logic        wide;                  // the bus cycle is a local-bus doubleword
    logic [25:0] dma_ddr_off;
    logic  [7:0] dma_ddr_wbyte;
    logic [15:0] dma_ddr_wword;
    logic        dma_ddr_word;
    assign c_ddr_req = bus_ddr_req || dma_ddr_req || pw_go || ddr_rd_early;
    assign c_ddr_we = dma_hlda ? dma_ddr_we : pw_go || bus_write;
    assign c_ddr_line = dma_hlda ? dma_ddr_off[25:4] : pw_go ? pw_line : ddr_off[25:4];
    assign c_ddr_wbe = dma_hlda ? (dma_ddr_word ? 16'd3 : 16'd1) << dma_ddr_off[3:0] :
                     pw_go ? pw_wbe :
                     wide ? 16'(bus_be) << {ddr_off[3:2], 2'b00} :
                     16'({hi_en, lo_en}) << {ddr_off[3:1], 1'b0};
    assign c_ddr_wdata = dma_hlda ? (dma_ddr_word ? {8{dma_ddr_wword}} : {16{dma_ddr_wbyte}}) :
                       pw_go ? pw_wdata :
                       wide ? {4{data_out32}} : {8{data_out}};

    // =====================================================================
    // Memory: 16-bit words in UltraRAM (word_ram)

    localparam int WORDS = (RAM_BYTES + EXT_BYTES) / 2;
    logic [15:0] ram_q, rom_q, opt_q;
    logic [31:0] ram_q32;
    // The RAM's address: the CPU's, the DMA's while it has the bus, the DMA
    // write's (latched) when it happens
    logic [23:0] dma_addr;
    logic  [7:0] dma_wbyte, dma_rbyte;
    logic [15:0] dma_wword, dma_rword;  // the second 8237's (16-bit) transfers
    logic        dma_wword_en;          // the write is a word
    // (a local-bus doubleword: its low word, then its high one)
    logic        w_ram, w_hi;
    wire  [23:0] cpu_ra = w_ram ? {maddr[23:2], w_hi, 1'b0} : maddr[23:0];
    wire  [23:0] ram_a = dma_mem_we ? dma_waddr : dma_hlda ? dma_addr : cpu_ra;
    wire  [23:0] ram_o = ram_offset(ram_a);
    wire  [$clog2(WORDS)-1:0] ram_w = ram_o[$clog2(WORDS):1];

    // =====================================================================
    // The bus: 16-bit memory cycles, or byte sub-cycles to the 8-bit
    // devices (and the 8259s for INTA)

    // B_W: a local-bus doubleword in UltraRAM (its two words), B_WT: the
    // rest of its local bus clocks; B_CARD: the PCI card's cycle
    typedef enum logic [3:0] { B_IDLE, B_MEM, B_DDR, B_SUB, B_TIME, B_DONE, B_W, B_WT, B_CARD } bstate_t;
    bstate_t     bs;
    logic  [4:0] cnt;
    logic  [4:0] bus_ticks, stall_ticks; // the cycle's clocks left; of them, CPU stalls
    logic        bus8_r;                // the cycle is on the ISA bus (counts isa_tick)
    logic        second;                // the word's second (odd) byte
    logic        two;                   // a word: two sub-cycles
    logic [15:0] rd_word;
    logic        wr_now;                // a memory write happens now
    logic  [1:0] w_cnt;                 // B_W's clock
    logic  [3:0] lb_left;               // its local bus clocks left
    logic        line_r;                // the cycle is a whole line from DDR (bus_line)

    // The local bus clock (LB_MHZ)
    localparam logic [31:0] LB_INC = 32'(longint'(LB_MHZ * 1e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] lb_phase;
    logic        lb_tick;
    always_ff @(posedge clk)
        {lb_tick, lb_phase} <= {1'b0, lb_phase} + {1'b0, LB_INC};
    // ... and the PCI cards' (CARD_MHZ)
    localparam logic [31:0] CARD_INC = 32'(longint'(CARD_MHZ * 1e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] card_phase;
    logic        card_tick;
    always_ff @(posedge clk)
        {card_tick, card_phase} <= {1'b0, card_phase} + {1'b0, CARD_INC};
    logic        lb_card;               // the cycle is a card's: its clock
    wire         lb_clk = lb_card ? card_tick : lb_tick;

    // The current sub-cycle: port, byte lane, strobes
    wire        sub_hi  = two ? second : address[0];
    wire [15:0] port    = {address[15:1], two ? second : address[0]};
    wire  [7:0] wr_byte = sub_hi ? data_out[15:8] : data_out[7:0];
    logic       io_rd, io_wr, io_we_n, inta_n;
    logic       mem8;                   // the sub-cycles go to an 8-bit card's memory
    logic       w16;                    // a 16-bit I/O cycle (io16)
    logic       w16_cd;                 //  the secondary channel's
    logic       w16_ne;                 //  the NE2000's
    logic [15:0] ide_rdata;             // the disk's data (word cycles take both bytes)
    logic [15:0] cd_rdata;              // the secondary channel's
    logic [15:0] ne_rdata;              // the NE2000's
    logic       m8_rd, m8_wr;
    logic [7:0] io_q;                   // the device's byte

    // The cycle's length and stall clocks, set as it starts
    wire       start  = bs == B_IDLE && bus_valid && bus_status != ST_HALT;
    // A word to an IDE data port (1F0h, the secondary channel's 170h) or
    // the NE2000's (350h) is one 16-bit cycle: the card answers IOCS16 for
    // it; every other I/O goes a byte at a time
    wire       io16_cd = ide_on[1] && is_io && address[15:1] == 15'h00b8 && lo_en && hi_en;
    wire       io16_ne = NE2000 && is_io && address[15:1] == 15'h01a8 && lo_en && hi_en;
    wire       io16   = ide_on[0] && is_io && address[15:1] == 15'h00f8 && lo_en && hi_en ||
                        io16_cd || io16_ne;
    wire       bus8   = (is_io && !sel_card || is_inta || sel_vga) && !io16;
    wire [4:0] ws     = io16 ? 5'd1 :
                        bus8 ? ((is_io || sel_vga) && lo_en && hi_en ? 5'd8 : 5'd4) : 5'd1;
    wire       a_read = bus_status == ST_MEMR || bus_status == ST_IOR || is_inta;
    wire       bus_tick = bus8_r ? isa_tick : cpu_tick;
    assign stall_tick = cpu_tick && stall_ticks != 0;
    always_ff @(posedge clk)
        if (cpu_rst) begin
            bus_ticks <= 0;
            stall_ticks <= 0;
            bus8_r <= 0;
        end else if (start) begin
            // (the Pentium-like CPU's I/O and ISA cycles: no bus time of
            // their own, only the sub-cycle's clocks)
            bus_ticks <= P5 ? 5'd0 : ws + 5'd2;
            bus8_r <= bus8;
            stall_ticks <= bus_status == ST_CODE ? (queue_count == 0 ? ws + 5'd2 : 5'd0) :
                           a_read ? ws : 5'd0;
        end else begin
            if (bus_tick && bus_ticks != 0)
                bus_ticks <= bus_ticks - 1'b1;
            if (cpu_tick && stall_ticks != 0)
                stall_ticks <= stall_ticks - 1'b1;
        end

    // The posted writes' queue (above): is the offered cycle's line queued;
    // may it be posted now (pw_fast: READY at once, in this clock)
    logic pw_match;
    always_comb begin
        pw_match = 0;
        for (int i = 0; i < PW_N; i++)
            if (pw_qvalid[i] && pw_qline[i] == ddr_off[25:4])
                pw_match = 1;
    end
    assign pw_fast = P5 && LOCAL_BUS && bs == B_IDLE && bus_valid && bus_write && bus_wide &&
                     sel_ddr && pw_count != 3'(PW_N);
    // A CPU read starting now (the head waits); DDR cycles that wait: a read
    // while the head is on the port or its line is queued, any other until
    // the queue is empty
    wire pw_read_first = bs == B_IDLE && bus_valid && !bus_write && sel_ddr && !pw_match;
    wire pw_wait = sel_ddr && (pw_go || pw_req && !(LOCAL_BUS && bus_wide && !bus_write && !pw_match));
    // The Pentium-like CPU's read of DDR (a line fill) asks the L2 in the
    // clock it is offered, not a clock later from B_DDR: exactly when B_IDLE
    // takes it there (a stray request would only be a harmless lookup)
    assign ddr_rd_early = P5 && LOCAL_BUS && l2_accept && bs == B_IDLE && bus_valid && bus_status != ST_HALT &&
                          !bus_write && bus_wide && sel_ddr && !sel_ram && !sel_card && !pw_wait;
    always_ff @(posedge clk) begin
        logic [1:0]   tl;
        logic         pop, merge, push;
        logic [15:0]  nwbe;
        logic [127:0] md;
        tl = pw_tail - 1'b1;
        nwbe = 16'(bus_be) << {ddr_off[3:2], 2'b00};
        pop = pw_go && c_ddr_done;
        merge = pw_fast && pw_qvalid[tl] && pw_qline[tl] == ddr_off[25:4] && !(pw_go && tl == pw_head);
        push = pw_fast && !merge;
        if (pop) begin
            pw_qvalid[pw_head] <= 0;
            pw_head <= pw_head + 1'b1;
            pw_go <= 0;
        end else if (!pw_go && pw_req && !bus_ddr_req && !dma_ddr_req && !dma_hlda && !pw_read_first)
            pw_go <= 1;
        if (merge) begin
            md = pw_qdata[tl];
            for (int i = 0; i < 16; i++)
                if (nwbe[i])
                    md[8*i +: 8] = data_out32[8*(i%4) +: 8];
            pw_qdata[tl] <= md;
            pw_qwbe[tl] <= pw_qwbe[tl] | nwbe;
        end
        if (push) begin
            pw_qline[pw_tail] <= ddr_off[25:4];
            pw_qwbe[pw_tail] <= nwbe;
            pw_qdata[pw_tail] <= {4{data_out32}};
            pw_qvalid[pw_tail] <= 1;
            pw_tail <= pw_tail + 1'b1;
        end
        pw_count <= pw_count + 3'(push) - 3'(pop);
        if (cpu_rst) begin
            pw_qvalid <= 0;
            pw_head <= 0;
            pw_tail <= 0;
            pw_count <= 0;
            pw_go <= 0;
        end
    end

    always_ff @(posedge clk) begin
        ready_q <= 0;
        wide_ack_q <= 0;
        line_ack <= 0;
        dbg_cyc <= 0;
        wr_now <= 0;
        ram_ev <= 0;
        if (lb_clk && lb_left != 0)
            lb_left <= lb_left - 1'b1;
        if (cpu_rst) begin
            bs <= B_IDLE;
            io_rd <= 0;
            io_wr <= 0;
            io_we_n <= 1;
            inta_n <= 1;
            m8_rd <= 0;
            m8_wr <= 0;
            bus_ddr_req <= 0;
            card_req <= 0;
        end else
            case (bs)
            B_IDLE:
                if (bus_valid && bus_status != ST_HALT && !pw_fast && !pw_wait) begin
                    ram_ev <= sel_ram || is_mem && base_ddr;
                    ram_ev_a <= maddr[19:4];
                    second <= 0;
                    two <= (is_io || sel_vga) && lo_en && hi_en && !io16;
                    w16 <= io16;
                    w16_cd <= io16_cd;
                    w16_ne <= io16_ne;
                    mem8 <= sel_vga;
                    wide <= 0;
                    line_r <= 0;
                    if (LOCAL_BUS && bus_wide && (sel_ram || sel_ddr || sel_card)) begin
                        // The 386's or 486's own memory: the doubleword
                        // whole, in the local bus's time
                        wide <= 1;
                        lb_card <= sel_card;
                        // (the Pentium-like CPU's memory and PCI cards: no
                        // bus time of their own, as fast as they answer)
                        lb_left <= P5 ? 4'd0 :
                                   sel_card ? 4'(bus_write ? CARD_WRITE : bus_next ? CARD_NEXT : CARD_FIRST) :
                                   4'(bus_write ? LB_WRITE : bus_next ? LB_NEXT : LB_FIRST);
                        w_cnt <= 0;
                        if (sel_ram) begin
                            bs <= B_W;
                        end else if (sel_card) begin
                            bs <= B_CARD;
                            card_req <= 1;
                        end else begin
                            bs <= B_DDR;
                            bus_ddr_req <= 1;
                            // A whole line (the CPU's line fill): the
                            // burst's four doublewords' time, at once
                            if (bus_line && !bus_write) begin
                                line_r <= 1;
                                lb_left <= P5 ? 4'd0 : 4'(LB_FIRST + 3 * LB_NEXT);
                            end
                        end
                    end else if (sel_card) begin
                        bs <= B_CARD;
                        card_req <= 1;
                    end else if (sel_vga) begin
                        bs <= B_SUB;
                        cnt <= P5 ? 5'd8 : 5'd12;
                        m8_rd <= !bus_write;
                        m8_wr <= bus_write;
                    end else if (is_io || is_inta) begin
                        bs <= B_SUB;
                        cnt <= P5 ? 5'd8 : 5'd12;
                        io_rd <= bus_status == ST_IOR;
                        io_wr <= bus_status == ST_IOW;
                        io_we_n <= bus_status != ST_IOW;
                        inta_n <= !is_inta;
                    end else if (sel_ddr) begin
                        bs <= B_DDR;
                        bus_ddr_req <= 1;
                    end else begin
                        bs <= B_MEM;
                        cnt <= 5'd2;
                        wr_now <= bus_write;
                    end
                end
            B_CARD:                     // until the card has done it
                if (card_done) begin
                    card_req <= 0;
                    rd_word <= card_rdata[16 * address[1] +: 16];
                    din32 <= card_rdata;
                    bs <= wide ? B_WT : B_TIME;
                end
            B_DDR:                      // until the line is read or written
                if (c_ddr_done) begin
                    bus_ddr_req <= 0;
                    rd_word <= c_ddr_rdata[16 * ddr_off[3:1] +: 16];
                    din32 <= c_ddr_rdata[32 * ddr_off[3:2] +: 32];
                    din128 <= c_ddr_rdata;
                    if (P5 && wide) begin
                        // (the Pentium-like CPU's memory has no bus time:
                        // READY with the data)
                        bs <= B_DONE;
                        ready_q <= 1;
                        wide_ack_q <= 1;
                        line_ack <= line_r;
                    end else
                        bs <= wide ? B_WT : B_TIME;
                end
            // The doubleword: written a word a clock, read whole two clocks
            // after its address (word_ram)
            B_W: begin
                w_cnt <= w_cnt + 1'b1;
                if (bus_write ? w_cnt == 2'd1 : w_cnt == 2'd2) begin
                    din32 <= ram_q32;
                    bs <= B_WT;
                end
            end
            B_WT:
                if (lb_left == 0 || (lb_left == 1 && lb_clk)) begin
                    bs <= B_DONE;
                    ready_q <= 1;
                    wide_ack_q <= 1;
                    line_ack <= line_r;
                end
            B_MEM:
                if (cnt != 0)
                    cnt <= cnt - 1'b1;
                else begin
                    rd_word <= din;
                    bs <= B_TIME;
                end
            B_SUB: begin
                cnt <= cnt - 1'b1;
                if (cnt == 5'd4)
                    io_we_n <= 1;       // the KF chips latch writes on this edge
                if (cnt == 5'd1) begin
                    // The byte read: onto its lane (the word of a 16-bit
                    // cycle on both)
                    if (w16)
                        rd_word <= w16_cd ? cd_rdata : w16_ne ? ne_rdata : ide_rdata;
                    else if (sub_hi)
                        rd_word[15:8] <= io_q;
                    else
                        rd_word[7:0] <= io_q;
                    io_rd <= 0;
                    io_wr <= 0;
                    inta_n <= 1;
                    m8_rd <= 0;
                    m8_wr <= 0;
                end
                if (cnt == 0) begin
                    if (two && !second) begin
                        second <= 1;
                        cnt <= P5 ? 5'd8 : 5'd12;
                        if (mem8) begin
                            m8_rd <= !bus_write;
                            m8_wr <= bus_write;
                        end else begin
                            io_rd <= bus_status == ST_IOR;
                            io_wr <= bus_status == ST_IOW;
                            io_we_n <= bus_status != ST_IOW;
                        end
                    end else
                        bs <= B_TIME;
                end
            end
            B_TIME:                     // the rest of the cycle's clocks
                if (bus_ticks == 0 || (bus_ticks == 1 && bus_tick)) begin
                    bs <= B_DONE;
                    ready_q <= 1;
                end
            default: begin              // the cycle's READY was given
                bs <= B_IDLE;
            end
            endcase
        if (ready) begin
            dbg_cyc <= 1;
            dbg_status <= bus_status;
            dbg_addr <= address[23:0];
            dbg_bhe_n <= bus_bhe_n;
            dbg_data <= bus_write ? data_out : din;
        end
    end

    // RAM and ROM: reads 2 clocks from the cycle's address (the cycle waits
    // longer), writes once; the ROMs are written by the loader (empty ROM
    // space reads 00: UltraRAM takes no initial contents, and the option ROM
    // scan only looks for 55AA)
    wire       ram_dma_we = dma_mem_we && in_ram(dma_waddr);
    assign w_ram = bs == B_W;
    assign w_hi = w_ram && w_cnt != 0;
    wire [1:0] ram_we = ram_dma_we ? (dma_wword_en ? 2'b11 : {dma_waddr[0], !dma_waddr[0]}) :
                        w_ram && bus_write && w_cnt < 2 ? (w_hi ? bus_be[3:2] : bus_be[1:0]) :
                        wr_now && sel_ram ? {hi_en, lo_en} : 2'b00;
    if (!BASE_DDR || EXT_BYTES != 0) begin : g_ram
        word_ram #(.WORDS(WORDS)) ram (
            .clk(clk), .addr(ram_w), .we(ram_we),
            .wdata(ram_dma_we ? (dma_wword_en ? dma_wword : {2{dma_wbyte}}) :
                   w_ram ? (w_hi ? data_out32[31:16] : data_out32[15:0]) : data_out), .rdata(ram_q),
            .rdata32(ram_q32)
        );
    end else begin : g_no_ram           // (all of it in DDR)
        assign ram_q = 16'hffff;
        assign ram_q32 = 32'hffffffff;
    end
    // (the PCI board's BIOS ROM: 128K, E0000-FFFFF)
    localparam int ROM_AW = PCI ? 17 : 16;
    wire       ld_rom = ld_we && !ld_font && (PCI ? ld_addr[23:17] == 7'h07 : ld_addr[23:16] == 8'h0f);
    wire       ld_opt = ld_we && !ld_font && ld_addr[23:17] == 7'b0000110;
    wire [1:0] ld_be  = {ld_addr[0], !ld_addr[0]};
    word_ram #(.WORDS(2 ** (ROM_AW - 1))) rom (
        .clk(clk), .addr(ld_rom ? ld_addr[ROM_AW-1:1] : maddr[ROM_AW-1:1]), .we(ld_rom ? ld_be : 2'b00),
        .wdata({2{ld_data}}), .rdata(rom_q)
    );
    word_ram #(.WORDS(65536)) opt (
        .clk(clk), .addr(ld_opt ? ld_addr[16:1] : sel_rombar ? {1'b0, maddr[15:1]} : maddr[16:1]),
        .we(ld_opt ? ld_be : 2'b00),
        .wdata({2{ld_data}}), .rdata(opt_q)
    );

    always_comb begin
        din = 16'hffff;
        if (bs == B_SUB || (bs == B_TIME || bs == B_DONE) && (is_io || is_inta || mem8 || sel_ddr || sel_card))
            din = rd_word;
        else if (sel_ram)
            din = ram_q;
        else if (sel_rom)
            din = rom_q;
        else if (sel_opt || sel_rombar)
            din = opt_q;
    end

    // =====================================================================
    // The system board's I/O (the AT decodes ports below 100h on the board)

    wire sel_pic1 = port[15:1] == 15'h0010;     // 20-21
    wire sel_pic2 = port[15:1] == 15'h0050;     // A0-A1
    wire sel_pit  = port[15:2] == 14'h0010;     // 40-43
    wire sel_kbc  = port == 16'h0060 || port == 16'h0064;
    wire sel_p61  = port == 16'h0061;
    // Port 62h: not on the AT. For an XT BIOS (GLaBIOS, until an AT BIOS)
    // the XT's 8255 port C: the switch nibble port 61h bit 3 selects, timer
    // output 2 on bit 5.
    wire sel_p62  = port == 16'h0062;
    wire sel_rtc  = port[15:1] == 15'h0038;     // 70-71
    wire sel_dma  = port[15:4] == 12'h000;      // 00-0F
    wire sel_dma2 = port[15:5] == 11'h006 && !port[0];      // C0-DE, even
    wire sel_page = port[15:4] == 12'h008;      // 80-8F
    wire sel_vgai = port[15:4] >= 12'h03b && port[15:4] <= 12'h03d;
    wire sel_ide  = port[15:5] == 11'b00000011000;      // 300-31F
    // (on the PCI board, as the PIIX3's IDE function decodes them)
    wire sel_hd1  = ide_on[0] && port[15:3] == 13'h003e;        // 1F0-1F7
    wire sel_hd3  = ide_on[0] && port == 16'h03f6;  // 3F6 (3F7 is the floppy's)
    wire sel_fdc  = port[15:3] == 13'h007e && port != 16'h03f6;     // 3F0-3F7
    wire sel_cd1  = ide_on[1] && port[15:3] == 13'h002e;        // 170-177: the secondary IDE channel
    wire sel_cd3  = ide_on[1] && port == 16'h0376;  // 376
    // ISA Plug and Play: a card a software has deactivated decodes nothing
    logic [1:0] pnp_active;
    wire  [1:0] pnp_on = PNP ? pnp_active : 2'b11;
    wire sel_ne   = NE2000 && pnp_on[1] && port[15:5] == 11'h01a;       // 340-35F: the NE2000
    wire sel_com1 = port[15:3] == 13'h007f;     // 3F8-3FF
    wire sel_sb   = pnp_on[0] && port[15:4] == 12'h022;      // 220-22F: the Sound Blaster
    wire sb_fm    = port[3:2] == 2'b00 || port[3:1] == 3'b100;    // its FM: 2x0-3, 2x8-9
    wire sel_sbd  = sel_sb && !sb_fm;           // its DSP and mixer
    wire sel_opl  = pnp_on[0] && (OPL3 ? port[15:2] == 14'h00e2 : port[15:1] == 15'h01c4) ||  // 388-38B / 388-389
                    sel_sb && sb_fm;                                            // the SB's
    // Plug and Play: 279h and A79h (writes), its READ_DATA port
    logic       sel_pnp;
    logic [7:0] pnp_q;
    wire opl_wr   = sel_opl && !(!OPL3 && sel_sb && port[1]);  // (OPL2: not the Pro's right chip)
    // The OPL3's address: its bank in A1 (2x8-9 is bank 0)
    wire [1:0] opl_a = {port[1] && !(sel_sb && port[3]), port[0]};

    // 8259s
    logic [7:0] pic1_q, pic2_q, irq1v, irq2v;
    logic       com1_irq, hd_irq, sb_irq, cd_irq, ne_irq;

    logic       fpu_ign, fpu_irq;    // (the coprocessor's error, below)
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
    logic fdc_irq, vga_irq;
    assign irq1v = {1'b0, fdc_irq, sb_irq, com1_irq, ne_irq, pic2_int, kbd_irq, pit_irq};
    assign irq2v = {cd_irq, hd_irq, fpu_irq, aux_irq, 2'd0, vga_irq, rtc_irq};

    // 8254
    logic [7:0] pit_q;
    logic [2:0] pit_out;
    logic [3:0] p61;                    // port 61h: gate 2, speaker data, parity enables
    KF8253 #(.READ_BACK(1)) pit (           // an 8254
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
    logic [7:0] dma_page [16];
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
        if (io_wr && !io_wr_d && sel_page)
            dma_page[port[3:0]] <= wr_byte;
        if (rst) begin
            p61 <= 0;
            refresh_t <= 0;
            nmi_mask <= 1;
            post_code <= 0;
        end
    end

    if (PNP) begin : g_pnp
        isapnp #(.N(2)) pnp (
            .clk(clk), .rst(rst),
            .port(port), .wr(io_wr && !io_wr_d), .wdata(wr_byte), .rd(io_rd),
            .sel(sel_pnp), .rdata(pnp_q),
            .ld_we(ld_we && ld_font && ld_addr[23:12] == 12'h004), .ld_addr(ld_addr[11:0]),
            .ld_data(ld_data),
            .active(pnp_active)
        );
    end else begin : g_no_pnp
        assign sel_pnp = 0;
        assign pnp_q = 8'hff;
        assign pnp_active = 2'b11;
    end

    // The coprocessor's error: FERR# raises IRQ13; a write to port F0h (the
    // BIOS's INT 75h handler) drops it and asserts IGNNE#, so the next x87
    // instruction goes on, until the error is cleared (FNCLEX, FNINIT)
    always_ff @(posedge clk)
        if (rst || !fpu_ferr)
            fpu_ign <= 0;
        else if (io_wr && !io_wr_d && port == 16'h00f0)
            fpu_ign <= 1;
    assign fpu_ignne = fpu_ign;
    assign fpu_irq = fpu_ferr && !fpu_ign;

    // MC146818
    logic [7:0] rtc_q, rtc_peek;
    // 00-3F the RTC's RAM, 100-1FF the video card's registers (ega's dbg_*)
    logic [7:0] vga_dbg, vd_dbg;
    logic [31:0] vd_perf;
    // (1000-17FF the NE2000's access log, 40 the keyboard's LEDs, 41-42 and
    // 4000-FFFF the logic analyzer's)
    logic [7:0] ne_dbg;
    logic [2:0] kbd_leds;
    logic [31:0] la_q;
    assign peek_data = peek_addr[15:6] == 0 ? 32'(rtc_peek) : peek_addr[15:8] == 8'h01 ? 32'(vga_dbg) :
                       peek_addr[15:4] == 12'h020 ? 32'(vd_dbg) :
                       peek_addr[15:8] == 8'h03 ? vd_perf :
                       peek_addr[15:8] == 8'h04 ? mp_q :
                       peek_addr[15:11] == 5'b00010 ? 32'(ne_dbg) :
                       peek_addr == 16'h0040 ? 32'(kbd_leds) :
                       peek_addr[15:14] != 0 || peek_addr == 16'h0041 || peek_addr == 16'h0042 ?
                       la_q : 32'hff;
    rtc146818 #(.FLOPPY_TYPES(FLOPPY_TYPES), .BASE_KB(RAM_BYTES / 1024), .EXT_KB(EXT_MAX_KB)) rtc (
        .clk(clk), .rst(rst), .khz32(khz32), .sec_tick(sec_tick),
        .wr(io_wr && !io_wr_d && sel_rtc), .rd(io_rd && sel_rtc), .a0(port[0]),
        .wdata(wr_byte), .rdata(rtc_q),
        .ld_we(ld_we && ld_font && ld_addr[23:6] == 18'(24'h3000 >> 6)), .ld_addr(ld_addr[5:0]),
        .ld_data(ld_data), .h_addr(peek_addr[5:0]), .h_data(rtc_peek),
        .irq(rtc_irq)
    );

    // 8042
    logic [7:0] kbc_q;
    logic       aux_ready, aux_irq, serial_mouse_ready;
    kbc8042 #(.KBD_CLKS(int'(14318.18 * OSC_DIV))) kbc (      // 1 ms
        .clk(clk), .rst(rst),
        .wr(io_wr && !io_wr_d && sel_kbc), .rd(io_rd && sel_kbc), .a2(port[2]),
        .wdata(wr_byte), .rdata(kbc_q),
        .kbd_valid(kbd_valid), .kbd_data(kbd_data), .kbd_ready(kbd_ready),
        .aux_valid(mouse_valid && mouse_ps2), .aux_data(mouse_data), .aux_ready(aux_ready),
        .irq1(kbd_irq), .irq12(aux_irq), .leds(kbd_leds), .a20(a20_kbc), .cpu_reset(kbc_reset)
    );

    // =====================================================================
    // DMA: the first 8237 (8-bit channels; 1 the Sound Blaster, 2 the
    // floppy). Its memory cycles
    // take the bus through the 286's HOLD; a write at the end of its write
    // command, with the address and byte latched during it; a read's byte
    // for the device at the end of its read command.

    logic  [7:0] dma_q, fdc_dma_out, sb_dma_out;
    logic [15:0] sb_dma16_out;
    logic  [3:0] dma_ack, dma_ack_n, dma2_ack, dma2_ack_n;
    logic [15:0] dma_a16, dma2_a16;
    logic        dma_mr_n, dma_mw_n, dma_eop_n, dma_mr_n_d, dma_mw_n_d;
    logic        dma1_mr_n, dma1_mw_n, dma2_mr_n, dma2_mw_n;
    logic        fdc_drq, fdc_dma_done, fdc_tc_done, sb_drq, sb_drq16;
    assign dma_ack = ~dma_ack_n;
    assign dma2_ack = ~dma2_ack_n;
    // The two 8237s share the bus, the first's requests first (on the AT
    // the second's channel 4 cascades the first); dma_own2: the second's
    // turn. Its transfers are words: address {page 7-1, A15-A0, 0}.
    logic dma1_hrq, dma2_hrq, dma_own2;
    assign dma_hrq = dma1_hrq || dma2_hrq;
    always_ff @(posedge clk)
        if (rst)
            dma_own2 <= 0;
        else if (!dma_hlda || (dma_own2 ? !dma2_hrq : !dma1_hrq))
            dma_own2 <= !dma1_hrq && dma2_hrq;
    wire dma1_hlda = dma_hlda && !dma_own2;
    wire dma2_hlda = dma_hlda && dma_own2;
    assign dma_mr_n = dma_own2 ? dma2_mr_n : dma1_mr_n;
    assign dma_mw_n = dma_own2 ? dma2_mw_n : dma1_mw_n;
    always_comb begin
        dma_addr = {8'd0, dma_a16};
        if (dma_ack[2]) dma_addr[23:16] = dma_page[1];      // 81h
        if (dma_ack[3]) dma_addr[23:16] = dma_page[2];      // 82h
        if (dma_ack[1]) dma_addr[23:16] = dma_page[3];      // 83h
        if (dma_ack[0]) dma_addr[23:16] = dma_page[7];      // 87h
        if (dma_own2)
            dma_addr = {dma2_ack[1] ? dma_page[11][7:1] :   // 8Bh
                        dma2_ack[2] ? dma_page[9][7:1] :    // 89h
                        dma_page[10][7:1], dma2_a16, 1'b0}; // 8Ah
    end
    // DMA to and from DDR (extended memory past the UltraRAM's): when a
    // memory read or write command has been on for 16 clocks at such an
    // address (a write's byte from the device then settled: the UltraRAM
    // takes it as the command ends), a byte's line read or byte write on
    // the DDR port, the 8237 held in its wait state (READY low) until it is
    // done; a read's byte then comes from the line
    wire  [7:0] dma_dev_byte = dma_ack[2] ? fdc_dma_out : dma_ack[1] ? sb_dma_out : 8'hff;
    wire [15:0] dma_dev_word = dma2_ack[1] ? sb_dma16_out : 16'hffff;
    logic [15:0] dma_ddr_rword;
    wire        dma_base = BASE_DDR && dma_addr < 24'(RAM_BYTES);
    wire        dma_in_ddr = DDR_KB != 0 && (dma_addr >= DDR_START && {1'b0, dma_addr} < DDR_END || dma_base);
    logic       dma_ddr_busy, dma_ddr_done;     // this command's DDR access: under way, done
    logic [7:0] dma_ddr_rbyte;
    logic       dma_ddr_cmd;                    // the command was a DDR one (a read's byte)
    logic [3:0] dma_ddr_settle;                 // clocks of the command before the access
    wire        dma_ready = !(dma_hlda && (!dma_mr_n || !dma_mw_n) && dma_in_ddr && !dma_ddr_done);
    always_ff @(posedge clk) begin
        dma_mr_n_d <= dma_mr_n;
        dma_mw_n_d <= dma_mw_n;
        dma_mem_we <= dma_hlda && dma_mw_n && !dma_mw_n_d;
        if (!dma_mw_n) begin
            dma_waddr <= dma_addr;
            dma_wbyte <= dma_dev_byte;
            dma_wword <= dma_dev_word;
            dma_wword_en <= dma_own2;
        end
        if (dma_mr_n && !dma_mr_n_d) begin
            dma_rbyte <= dma_ddr_cmd ? dma_ddr_rbyte : dma_addr[0] ? ram_q[15:8] : ram_q[7:0];
            dma_rword <= dma_ddr_cmd ? dma_ddr_rword : ram_q;
        end

        if (rst) begin
            dma_ddr_req <= 0;
            dma_ddr_busy <= 0;
            dma_ddr_done <= 0;
            dma_ddr_cmd <= 0;
            dma_ddr_settle <= 0;
        end else if (dma_mr_n && dma_mw_n) begin
            dma_ddr_done <= 0;          // (between commands)
            dma_ddr_settle <= 0;
            if (dma_mr_n_d) dma_ddr_cmd <= 0;
        end else if (dma_hlda && dma_in_ddr && !dma_ddr_busy && !dma_ddr_done && dma_ddr_settle != 4'hf) begin
            dma_ddr_settle <= dma_ddr_settle + 1'b1;
        end else if (dma_hlda && dma_in_ddr && !dma_ddr_busy && !dma_ddr_done) begin
            dma_ddr_req <= 1;
            dma_ddr_busy <= 1;
            dma_ddr_cmd <= 1;
            dma_ddr_we <= !dma_mw_n;
            dma_ddr_off <= dma_base ? 26'(BASE_OFF) + 26'(dma_addr[19:0]) : 26'(dma_addr - DDR_START);
            dma_ddr_wbyte <= dma_dev_byte;
            dma_ddr_wword <= dma_dev_word;
            dma_ddr_word <= dma_own2;
        end else if (dma_ddr_busy && c_ddr_done) begin
            dma_ddr_req <= 0;
            dma_ddr_busy <= 0;
            dma_ddr_done <= 1;
            dma_ddr_rbyte <= c_ddr_rdata[8 * dma_ddr_off[3:0] +: 8];
            dma_ddr_rword <= c_ddr_rdata[8 * dma_ddr_off[3:0] +: 16];
        end
    end

    KF8237 dma (
        .clock(clk), .cpu_ce_posedge(dma_ce_pos), .cpu_ce_negedge(dma_ce_neg), .reset(rst),
        .chip_select_n(!(sel_dma && (io_rd || io_wr))), .ready(dma_ready), .hold_acknowledge(dma1_hlda),
        .dma_request({1'b0, fdc_drq, sb_drq, 1'b0}), .data_bus_in(wr_byte), .data_bus_out(dma_q),
        .io_read_n_in(!io_rd), .io_read_n_out(), .io_read_n_io(),
        .io_write_n_in(io_we_n), .io_write_n_out(), .io_write_n_io(),
        .end_of_process_n_in(1'b1), .end_of_process_n_out(dma_eop_n),
        .address_in(port[3:0]), .address_out(dma_a16), .output_highst_address(),
        .hold_request(dma1_hrq), .dma_acknowledge(dma_ack_n), .address_enable(), .address_strobe(),
        .memory_read_n(dma1_mr_n), .memory_write_n(dma1_mw_n)
    );

    // The second 8237 (16-bit channels 4-7): channel 5 the SB16's
    logic [7:0] dma2_q;
    KF8237 dma2 (
        .clock(clk), .cpu_ce_posedge(dma_ce_pos), .cpu_ce_negedge(dma_ce_neg), .reset(rst),
        .chip_select_n(!(sel_dma2 && (io_rd || io_wr))), .ready(dma_ready), .hold_acknowledge(dma2_hlda),
        .dma_request({2'b00, sb_drq16, 1'b0}), .data_bus_in(wr_byte), .data_bus_out(dma2_q),
        .io_read_n_in(!io_rd), .io_read_n_out(), .io_read_n_io(),
        .io_write_n_in(io_we_n), .io_write_n_out(), .io_write_n_io(),
        .end_of_process_n_in(1'b1), .end_of_process_n_out(),
        .address_in(port[4:1]), .address_out(dma2_a16), .output_highst_address(),
        .hold_request(dma2_hrq), .dma_acknowledge(dma2_ack_n), .address_enable(), .address_strobe(),
        .memory_read_n(dma2_mr_n), .memory_write_n(dma2_mw_n)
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

    // =====================================================================
    // The VGA (an 8-bit card): ports 3B0-3DF, A0000-BFFFF; on the PCI board
    // the S3 instead

    logic [7:0] vga_io_q, vga_mem_q;
    logic       vga_io_sel;
    localparam logic [31:0] VGA25_INC = 32'(longint'(25.175e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    localparam logic [31:0] VGA28_INC = 32'(longint'(28.322e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] vga25_phase, vga28_phase;
    logic        vga25_ce, vga28_ce;
    always_ff @(posedge clk) begin
        {vga25_ce, vga25_phase} <= {1'b0, vga25_phase} + {1'b0, VGA25_INC};
        {vga28_ce, vga28_phase} <= {1'b0, vga28_phase} + {1'b0, VGA28_INC};
    end
    // (the EGA: its 16.257 MHz dot clock the same way, 14.318 MHz from osc_ce)
    localparam logic [31:0] EGA16_INC = 32'(longint'(16.257e6 / (14.31818e6 * OSC_DIV) * 4294967296.0));
    logic [31:0] ega16_phase;
    logic        ega16_ce;
    always_ff @(posedge clk)
        {ega16_ce, ega16_phase} <= {1'b0, ega16_phase} + {1'b0, EGA16_INC};
    logic m8_wr_d;
    always_ff @(posedge clk)
        m8_wr_d <= m8_wr;
    // Its memory decode on the address of the cycle (the sub-cycle's byte)
    wire [19:0] m8_addr = {maddr[19:1], two ? second : maddr[0]};
    // The PCI card's configuration accesses (the chipset's slot)
    logic       slot_wr;
    logic [7:0] slot_a, slot_wdata, slot_q;
    logic       slot2_wr;
    logic [7:0] slot2_q;
    // (the raster: the VGA's, or the Voodoo's when it is on)
    logic        vga_ce, vga_hs, vga_vs, vga_blank;
    logic [23:0] vga_rgb;
    logic        vd_active, vd_ce, vd_hs, vd_vs, vd_blank;
    logic [23:0] vd_rgb;
    wire         vd_shown = vd_active && !vga_only;
    assign vid_ce = vd_shown ? vd_ce : vga_ce;
    assign vid_hs = vd_shown ? vd_hs : vga_hs;
    assign vid_vs = vd_shown ? vd_vs : vga_vs;
    assign vid_blank = vd_shown ? vd_blank : vga_blank;
    assign vid_rgb = vd_shown ? vd_rgb : vga_rgb;
    if (S3) begin : g_s3
        // The S3 Trio64V+: the cycle's bytes (a doubleword, or a word on
        // its half)
        wire [3:0] c_be = wide ? bus_be : address[1] ? {hi_en, lo_en, 2'b00} : {2'b00, hi_en, lo_en};
        s3_trio64 #(.CLK_HZ(14.31818e6 * OSC_DIV), .S3_MB(S3_MB)) vga (
            .clk(clk), .rst(rst), .dce25(vga25_ce), .dce28(vga28_ce),
            .io_wr(sel_vgai && io_wr && !io_wr_d), .io_rd(sel_vgai && io_rd),
            .io_a(port[9:0]), .io_wdata(wr_byte), .io_rdata(vga_io_q), .io_sel(vga_io_sel),
            .cfg_wr(slot_wr), .cfg_a(slot_a), .cfg_wdata(slot_wdata), .cfg_q(slot_q),
            .is_io(is_io), .mem_addr(maddr), .mem_hit(card_hit), .rom_hit(card_rom_hit),
            .req(card_req && !vd_hit), .we(bus_write), .be(c_be), .wdata(wide ? data_out32 : {2{data_out}}),
            .done(s3_done), .rdata(s3_rdata),
            .irq(vga_irq),
            .vm_go(vm_go), .vm_row(vm_row), .vm_be(vm_be), .vm_wd(vm_wd), .vm_room(vm_room),
            .vr_req(vr_req), .vr_row(vr_row), .vr_q(vr_q), .vr_done(vr_done),
            .sc_go(sc_go), .sc_cur(sc_cur), .sc_cur_line(sc_cur_line), .sc_line(sc_line), .sc_beats(sc_beats),
            .sc_bank(sc_bank), .sc_start(sc_start), .sc_wr(sc_wr), .sc_a(sc_a), .sc_cur_wr(sc_cur_wr), .sc_d(sc_d),
            .ce(vga_ce), .hs(vga_hs), .vs(vga_vs), .blank(vga_blank), .rgb(vga_rgb),
            .dbg_a(peek_addr[7:0]), .dbg_q(vga_dbg)
        );
        assign vga_mem_sel = 0;
        assign vga_mem_q = 8'hff;
        assign card_done = s3_done || vd_done;
        assign card_rdata = vd_hit ? vd_rdata : s3_rdata;
        if (VOODOO) begin : g_voodoo
            // The Voodoo's options (the load port's font space at 6000h,
            // pc-run's "voodoo"): bit 0 MAME's LOD, not the exact one
            logic vd_mame_lod = 1'b0;
            always_ff @(posedge clk)
                if (ld_we && ld_font && ld_addr == 24'h006000)
                    vd_mame_lod <= ld_data[0];
            voodoo_card voodoo (
                .clk(clk), .rst(rst), .gclk(vd_clk),
                .cfg_wr(slot2_wr), .cfg_a(slot_a), .cfg_wdata(slot_wdata), .cfg_q(slot2_q),
                .exact_lod(!vd_mame_lod),
                .mem_addr(maddr), .is_mem(is_mem), .mem_hit(vd_hit),
                .req(card_req && vd_hit), .we(bus_write), .be(c_be),
                .wdata(wide ? data_out32 : {2{data_out}}), .done(vd_done), .rdata(vd_rdata),
                .mem_base(vd_base), .video_active(vd_active),
                .ce(vd_ce), .hs(vd_hs), .vs(vd_vs), .blank(vd_blank), .rgb(vd_rgb),
                .m_axi_r_awid(m_axi_r_awid), .m_axi_r_awaddr(m_axi_r_awaddr), .m_axi_r_awlen(m_axi_r_awlen), 
                .m_axi_r_awsize(m_axi_r_awsize), .m_axi_r_awburst(m_axi_r_awburst), .m_axi_r_awlock(m_axi_r_awlock), 
                .m_axi_r_awcache(m_axi_r_awcache), .m_axi_r_awprot(m_axi_r_awprot), .m_axi_r_awqos(m_axi_r_awqos), 
                .m_axi_r_awvalid(m_axi_r_awvalid), .m_axi_r_awready(m_axi_r_awready), .m_axi_r_wdata(m_axi_r_wdata), 
                .m_axi_r_wstrb(m_axi_r_wstrb), .m_axi_r_wlast(m_axi_r_wlast), .m_axi_r_wvalid(m_axi_r_wvalid), 
                .m_axi_r_wready(m_axi_r_wready), .m_axi_r_bid(m_axi_r_bid), .m_axi_r_bresp(m_axi_r_bresp), 
                .m_axi_r_bvalid(m_axi_r_bvalid), .m_axi_r_bready(m_axi_r_bready), .m_axi_r_arid(m_axi_r_arid), 
                .m_axi_r_araddr(m_axi_r_araddr), .m_axi_r_arlen(m_axi_r_arlen), .m_axi_r_arsize(m_axi_r_arsize), 
                .m_axi_r_arburst(m_axi_r_arburst), .m_axi_r_arlock(m_axi_r_arlock), .m_axi_r_arcache(m_axi_r_arcache), 
                .m_axi_r_arprot(m_axi_r_arprot), .m_axi_r_arqos(m_axi_r_arqos), .m_axi_r_arvalid(m_axi_r_arvalid), 
                .m_axi_r_arready(m_axi_r_arready), .m_axi_r_rid(m_axi_r_rid), .m_axi_r_rdata(m_axi_r_rdata), 
                .m_axi_r_rresp(m_axi_r_rresp), .m_axi_r_rlast(m_axi_r_rlast), .m_axi_r_rvalid(m_axi_r_rvalid), 
                .m_axi_r_rready(m_axi_r_rready), .m_axi_s_araddr(m_axi_s_araddr), .m_axi_s_arlen(m_axi_s_arlen), 
                .m_axi_s_arsize(m_axi_s_arsize), .m_axi_s_arburst(m_axi_s_arburst), .m_axi_s_arcache(m_axi_s_arcache), 
                .m_axi_s_arprot(m_axi_s_arprot), .m_axi_s_arvalid(m_axi_s_arvalid), .m_axi_s_arready(m_axi_s_arready), 
                .m_axi_s_rdata(m_axi_s_rdata), .m_axi_s_rlast(m_axi_s_rlast), .m_axi_s_rvalid(m_axi_s_rvalid), 
                .m_axi_s_rready(m_axi_s_rready),
                .dbg_a(peek_addr[3:0]), .dbg_q(vd_dbg), .perf_a(peek_addr), .perf_q(vd_perf)
            );
        end else begin : g_no_voodoo
            assign vd_hit = 0;
            assign vd_done = 0;
            assign vd_rdata = 0;
            assign vd_active = 0;
            assign vd_ce = 0;
            assign vd_hs = 0;
            assign vd_vs = 0;
            assign vd_blank = 0;
            assign vd_rgb = 0;
            assign slot2_q = 8'hff;
            assign vd_dbg = 0;
            assign vd_perf = 0;
            assign m_axi_r_awid = 0;
            assign m_axi_r_awaddr = 0;
            assign m_axi_r_awlen = 0;
            assign m_axi_r_awsize = 0;
            assign m_axi_r_awburst = 0;
            assign m_axi_r_awlock = 0;
            assign m_axi_r_awcache = 0;
            assign m_axi_r_awprot = 0;
            assign m_axi_r_awqos = 0;
            assign m_axi_r_awvalid = 0;
            assign m_axi_r_wdata = 0;
            assign m_axi_r_wstrb = 0;
            assign m_axi_r_wlast = 0;
            assign m_axi_r_wvalid = 0;
            assign m_axi_r_bready = 0;
            assign m_axi_r_arid = 0;
            assign m_axi_r_araddr = 0;
            assign m_axi_r_arlen = 0;
            assign m_axi_r_arsize = 0;
            assign m_axi_r_arburst = 0;
            assign m_axi_r_arlock = 0;
            assign m_axi_r_arcache = 0;
            assign m_axi_r_arprot = 0;
            assign m_axi_r_arqos = 0;
            assign m_axi_r_arvalid = 0;
            assign m_axi_r_rready = 0;
            assign m_axi_s_araddr = 0;
            assign m_axi_s_arlen = 0;
            assign m_axi_s_arsize = 0;
            assign m_axi_s_arburst = 0;
            assign m_axi_s_arcache = 0;
            assign m_axi_s_arprot = 0;
            assign m_axi_s_arvalid = 0;
            assign m_axi_s_rready = 0;
        end
    end else begin : g_vga
        assign vm_go = 0;
        assign vm_row = 0;
        assign vm_be = 0;
        assign vm_wd = 0;
        assign vr_req = 0;
        assign vr_row = 0;
        assign sc_go = 0;
        assign sc_cur = 0;
        assign sc_cur_line = 0;
        assign sc_line = 0;
        assign sc_beats = 0;
        assign sc_bank = 0;
        assign sc_start = 0;
        ega #(.VGA(!EGA), .ET4000(ET4000), .CLK_HZ(14.31818e6 * OSC_DIV)) vga (
            .clk(clk), .rst(rst), .dce14(EGA && osc_ce), .dce16(EGA && ega16_ce),
            .dce25(vga25_ce), .dce28(vga28_ce),
            .io_wr(sel_vgai && io_wr && !io_wr_d), .io_rd(sel_vgai && io_rd),
            .io_a(port[9:0]), .io_wdata(wr_byte), .io_rdata(vga_io_q), .io_sel(vga_io_sel),
            .vse46_wr(port == 16'h46e8 && io_wr && !io_wr_d),
            .mem_wr(m8_wr && !m8_wr_d), .mem_rd(m8_rd), .mem_lin(1'b0), .mem_a(m8_addr), .mem_wdata(wr_byte),
            .mem_rdata(vga_mem_q), .mem_sel(vga_mem_sel),
            .irq(vga_irq), .s3_map(), .s3_cfg(), .s3_bar_wr(1'b0), .s3_bar_d(8'd0),
            .eng_go(1'b0), .mem_a_hi(2'd0), .vr_q(64'd0), .vr_done(1'b0), .sc_wr(1'b0), .sc_a(9'd0), .sc_cur_wr(1'b0), .sc_d(128'd0), .eng_row(19'd0), .eng_be(8'd0), .eng_wd(64'd0), .eng_q(),
            .ce(vga_ce), .hs(vga_hs), .vs(vga_vs), .blank(vga_blank), .rgb(vga_rgb),
            .test_en(1'b0), .test_a(16'd0), .test_q(),
            .dbg_a(peek_addr[7:0]), .dbg_q(vga_dbg)
        );
        assign card_hit = 0;
        assign card_rom_hit = 0;
        assign card_done = 0;
        assign card_rdata = 0;
        assign vd_hit = 0;
        assign vd_active = 0;
        assign vd_ce = 0;
        assign vd_hs = 0;
        assign vd_vs = 0;
        assign vd_blank = 0;
        assign vd_rgb = 0;
        assign slot2_q = 8'hff;
        assign vd_dbg = 0;
        assign vd_perf = 0;
        assign m_axi_r_awid = 0;
        assign m_axi_r_awaddr = 0;
        assign m_axi_r_awlen = 0;
        assign m_axi_r_awsize = 0;
        assign m_axi_r_awburst = 0;
        assign m_axi_r_awlock = 0;
        assign m_axi_r_awcache = 0;
        assign m_axi_r_awprot = 0;
        assign m_axi_r_awqos = 0;
        assign m_axi_r_awvalid = 0;
        assign m_axi_r_wdata = 0;
        assign m_axi_r_wstrb = 0;
        assign m_axi_r_wlast = 0;
        assign m_axi_r_wvalid = 0;
        assign m_axi_r_bready = 0;
        assign m_axi_r_arid = 0;
        assign m_axi_r_araddr = 0;
        assign m_axi_r_arlen = 0;
        assign m_axi_r_arsize = 0;
        assign m_axi_r_arburst = 0;
        assign m_axi_r_arlock = 0;
        assign m_axi_r_arcache = 0;
        assign m_axi_r_arprot = 0;
        assign m_axi_r_arqos = 0;
        assign m_axi_r_arvalid = 0;
        assign m_axi_r_rready = 0;
        assign m_axi_s_araddr = 0;
        assign m_axi_s_arlen = 0;
        assign m_axi_s_arsize = 0;
        assign m_axi_s_arburst = 0;
        assign m_axi_s_arcache = 0;
        assign m_axi_s_arprot = 0;
        assign m_axi_s_arvalid = 0;
        assign m_axi_s_rready = 0;
        assign slot_q = 8'hff;
    end

    // =====================================================================
    // XT-IDE, the floppy controller, the disk mailbox (as on the XT)

    logic [7:0]  ide_q;
    logic        ide_cs1, ide_cs3, ide_rd_n, ide_wr_n;
    logic [2:0]  ide_a;
    logic [15:0] ide_wdata;
    logic        x_cs1, x_cs3, x_rd_n, x_wr_n;
    logic  [2:0] x_a;
    logic [15:0] x_wdata;
    xtide xtide (
        .clk(clk), .rst(rst), .mode(2'd2),
        .cs(sel_ide && (io_rd || io_wr)), .a(port[4:0]),
        .ior_n(!(io_rd && sel_ide)), .iow_n(!(io_wr && !io_wr_d && sel_ide)),
        .wdata(wr_byte), .rdata(ide_q),
        .ide_cs1(x_cs1), .ide_cs3(x_cs3), .ide_a(x_a),
        .ide_rd_n(x_rd_n), .ide_wr_n(x_wr_n),
        .ide_wdata(x_wdata), .ide_rdata(ide_rdata)
    );

    // The AT's IDE port, or the XT-IDE adapter's cycles; the interrupt goes
    // to IRQ14 once software uses the AT port (the XT-IDE BIOS polls)
    wire at_hd = sel_hd1 || sel_hd3;
    logic hd_irq_on;
    always_comb begin
        if (at_hd) begin
            ide_cs1 = sel_hd1 && (io_rd || io_wr);
            ide_cs3 = sel_hd3 && (io_rd || io_wr);
            ide_a = port[2:0];
            ide_rd_n = !io_rd;
            ide_wr_n = !io_wr;
            ide_wdata = w16 ? data_out : {8'h00, wr_byte};
        end else begin
            ide_cs1 = x_cs1;
            ide_cs3 = x_cs3;
            ide_a = x_a;
            ide_rd_n = x_rd_n;
            ide_wr_n = x_wr_n;
            ide_wdata = x_wdata;
        end
    end
    logic ata_irq;
    always_ff @(posedge clk)
        if (rst)
            hd_irq_on <= 0;
        else if (at_hd && (io_rd || io_wr))
            hd_irq_on <= 1;
        else if (sel_ide && (io_rd || io_wr))
            hd_irq_on <= 0;
    assign hd_irq = ata_irq && hd_irq_on;

    // The mailbox's clients: the IDE channels, the floppy, the NE2000
    logic  [3:0] c_lock, c_req, c_write, c_done, c_idle, c_we;
    logic  [1:0] c_dev [4];
    logic  [3:0] c_count [4];
    logic [31:0] c_lba [4];
    logic [11:0] c_addr [4];
    logic  [7:0] c_wdata [4];
    logic  [3:0] c_kind;
    logic [63:0] c_ext [4];
    ide_chan #(.CHAN(0)) ide0 (
        .clk(clk), .rst(rst), .present(ide_present[1:0]),
        .cs1(ide_cs1), .cs3(ide_cs3), .a(ide_a), .rd_n(ide_rd_n), .wr_n(ide_wr_n),
        .wdata(ide_wdata), .rdata(ide_rdata), .irq(ata_irq),
        .m_lock(c_lock[0]), .m_req(c_req[0]), .m_write(c_write[0]), .m_dev(c_dev[0]),
        .m_count(c_count[0]), .m_lba(c_lba[0]), .m_kind(c_kind[0]), .m_ext(c_ext[0]),
        .m_done(c_done[0]), .m_idle(c_idle[0]), .m_resp(m_blk_resp), .m_addr(c_addr[0]),
        .m_we(c_we[0]), .m_wdata(c_wdata[0]), .m_rdata(m_blk_rdata)
    );

    logic  [7:0] fdc_q, fdc_rq;
    logic  [1:0] fdc_request;
    logic  [3:0] fdc_mgmt_addr;
    logic        fdc_mgmt_fddn, fdc_mgmt_wr, fdc_mgmt_rd;
    logic [15:0] fdc_mgmt_wdata, fdc_mgmt_rdata;
    logic        fdc_rd_d, fdc_rd_dd;
    // The register shows every cycle and a read of the data register moves
    // on: the byte right after the read pulse (as on the XT)
    always_ff @(posedge clk) begin
        fdc_rd_d <= io_rd && sel_fdc;
        fdc_rd_dd <= io_rd && sel_fdc && !fdc_rd_d;
        if (fdc_rd_dd)
            fdc_rq <= fdc_q;
    end
    floppy fdc (
        .clk(clk), .rst_n(!rst),
        .dma_req(fdc_drq), .dma_ack(fdc_dma_done), .dma_tc(fdc_tc_done),
        .dma_readdata(dma_rbyte), .dma_writedata(fdc_dma_out),
        .irq(fdc_irq),
        .io_address(port[2:0]),
        .io_read(io_rd && sel_fdc && !fdc_rd_d), .io_readdata(fdc_q),
        .io_write(io_wr && !io_wr_d && sel_fdc), .io_writedata(wr_byte),
        .fdd0_inserted(),
        .mgmt_address(fdc_mgmt_addr), .mgmt_fddn(fdc_mgmt_fddn), .mgmt_write(fdc_mgmt_wr),
        .mgmt_writedata(fdc_mgmt_wdata), .mgmt_read(fdc_mgmt_rd), .mgmt_readdata(fdc_mgmt_rdata),
        .wp(2'b00), .clock_rate(28'(int'(14318180.0 * OSC_DIV))),
        .request(fdc_request)
    );
    fdc_bridge fdc_mb (
        .clk(clk), .rst(rst), .media0(fd_media0), .media1(fd_media1),
        .request(fdc_request), .mgmt_address(fdc_mgmt_addr), .mgmt_fddn(fdc_mgmt_fddn),
        .mgmt_write(fdc_mgmt_wr), .mgmt_writedata(fdc_mgmt_wdata), .mgmt_read(fdc_mgmt_rd),
        .mgmt_readdata(fdc_mgmt_rdata),
        .m_lock(c_lock[1]), .m_req(c_req[1]), .m_write(c_write[1]), .m_dev(c_dev[1]), .m_count(c_count[1]),
        .m_lba(c_lba[1]), .m_done(c_done[1]), .m_err(m_blk_err), .m_idle(c_idle[1]),
        .m_addr(c_addr[1]), .m_we(c_we[1]), .m_wdata(c_wdata[1]), .m_rdata(m_blk_rdata)
    );
    // The secondary channel (170-177, 376, IRQ15)
    ide_chan #(.CHAN(1)) ide1 (
        .clk(clk), .rst(rst), .present(ide_present[3:2]),
        .cs1(sel_cd1 && (io_rd || io_wr)), .cs3(sel_cd3 && (io_rd || io_wr)), .a(port[2:0]),
        .rd_n(!io_rd), .wr_n(!io_wr), .wdata(w16 ? data_out : {8'h00, wr_byte}),
        .rdata(cd_rdata), .irq(cd_irq),
        .m_lock(c_lock[2]), .m_req(c_req[2]), .m_write(c_write[2]), .m_dev(c_dev[2]),
        .m_count(c_count[2]), .m_lba(c_lba[2]), .m_kind(c_kind[2]), .m_ext(c_ext[2]),
        .m_done(c_done[2]), .m_idle(c_idle[2]), .m_resp(m_blk_resp), .m_addr(c_addr[2]),
        .m_we(c_we[2]), .m_wdata(c_wdata[2]), .m_rdata(m_blk_rdata)
    );
    assign c_kind[1] = 0;
    assign c_ext[1] = 0;
    // The NE2000 (340-34F registers, 350-357 data, 358-35F reset)
    if (NE2000) begin : g_ne
        ne2000 ne (
            .clk(clk), .rst(rst),
            .cs(sel_ne && (io_rd || io_wr)), .a(port[4:0]), .rd_n(!io_rd), .wr_n(!io_wr),
            .wide(w16_ne), .wdata(w16 ? data_out : {8'h00, wr_byte}),
            .rdata(ne_rdata), .irq(ne_irq), .dbg_a(peek_addr[10:0]), .dbg_q(ne_dbg),
            .rx_waiting(net_rx),
            .m_lock(c_lock[3]), .m_req(c_req[3]), .m_write(c_write[3]), .m_dev(c_dev[3]),
            .m_count(c_count[3]), .m_lba(c_lba[3]), .m_kind(c_kind[3]), .m_ext(c_ext[3]),
            .m_done(c_done[3]), .m_idle(c_idle[3]), .m_resp(m_blk_resp), .m_addr(c_addr[3]),
            .m_we(c_we[3]), .m_wdata(c_wdata[3]), .m_rdata(m_blk_rdata)
        );
    end else begin : g_no_ne
        assign ne_rdata = 16'hffff;
        assign ne_irq = 0;
        assign ne_dbg = 8'hff;
        assign c_lock[3] = 0;
        assign c_req[3] = 0;
        assign c_write[3] = 0;
        assign c_dev[3] = 0;
        assign c_count[3] = 0;
        assign c_lba[3] = 0;
        assign c_kind[3] = 0;
        assign c_ext[3] = 0;
        assign c_addr[3] = 0;
        assign c_we[3] = 0;
        assign c_wdata[3] = 0;
    end
    blk_arb #(.N(4)) mb_arb (
        .clk(clk), .rst(rst),
        .c_lock(c_lock), .c_req(c_req), .c_write(c_write), .c_dev(c_dev), .c_count(c_count), .c_lba(c_lba),
        .c_kind(c_kind), .c_ext(c_ext),
        .c_done(c_done), .c_idle(c_idle), .c_addr(c_addr), .c_we(c_we), .c_wdata(c_wdata),
        .m_req(m_blk_req), .m_write(m_blk_write), .m_dev(m_blk_dev), .m_count(m_blk_count),
        .m_lba(m_blk_lba), .m_kind(m_blk_kind), .m_ext(m_blk_ext), .m_done(m_blk_done), .m_idle(m_blk_idle),
        .m_addr(m_blk_addr), .m_we(m_blk_we), .m_wdata(m_blk_wdata)
    );

    // The byte from the device of this sub-cycle (INTA: the slave's vector
    // when it drives the bus, else the master's)
    always_comb begin
        io_q = 8'hff;
        if (mem8)
            io_q = vga_mem_q;
        else if (!inta_n)
            io_q = !pic2_io ? pic2_q : pic1_q;
        else if (sel_pic1) io_q = pic1_q;
        else if (sel_pic2) io_q = pic2_q;
        else if (sel_pit)  io_q = pit_q;
        else if (sel_kbc)  io_q = kbc_q;
        else if (sel_p61)  io_q = {2'b00, pit_out[2], refresh_t, p61};
        else if (sel_p62)  io_q = {2'b00, pit_out[2], 1'b0, p61[3] ? sw1[7:4] : sw1[3:0]};
        else if (sel_rtc)  io_q = rtc_q;
        else if (sel_dma)  io_q = dma_q;
        else if (sel_dma2) io_q = dma2_q;
        else if (sel_page) io_q = dma_page[port[3:0]];
        else if (sel_vgai && vga_io_sel) io_q = vga_io_q;
        else if (sel_ide)  io_q = ide_q;
        else if (sel_hd1 || sel_hd3) io_q = ide_rdata[7:0];
        else if (sel_cd1 || sel_cd3) io_q = cd_rdata[7:0];
        else if (sel_ne)   io_q = ne_rdata[7:0];
        else if (sel_pnp)  io_q = pnp_q;
        else if (sel_fdc)  io_q = fdc_rq;
        else if (sel_com1) io_q = com1_q;
        else if (sel_opl)  io_q = opl_q;
        else if (sel_sbd)  io_q = sb_q;
        else if (pci_sel)  io_q = pci_q;
        else if (port == 16'h00e9) io_q = 8'he9;    // (Bochs's and QEMU's debug port reads back E9h)
    end
    // Port E9h: to the host
    always_ff @(posedge clk) begin
        e9_valid <= io_wr && !io_wr_d && port == 16'h00e9;
        e9_data <= wr_byte;
    end

    // The PCI board's chipset (rtl/chipset/pci): configuration space, the
    // PAM registers, ports 92h and CF9h, the ELCR
    logic       pci_sel, pci_reset;
    logic [7:0] pci_q;
    if (PCI) begin : g_pci
        pci_chipset #(.MEM_MB((DDR_KB + 1024) / 1024), .SLOT_ON(S3), .SLOT2_ON(VOODOO)) chipset (
            .clk(clk), .rst(rst),
            .port(port), .dword(is_io && bus_be == 4'hf), .wr(io_wr && !io_wr_d), .wdata(wr_byte),
            .sel(pci_sel), .q(pci_q), .ide_irq({cd_irq, ata_irq}),
            .pam(pam), .ide_en(ide_en), .elcr(), .a20(a20_pci), .reset_cpu(pci_reset),
            .slot_wr(slot_wr), .slot_a(slot_a), .slot_wdata(slot_wdata), .slot_q(slot_q),
            .slot2_wr(slot2_wr), .slot2_q(slot2_q)
        );
    end else begin : g_no_pci
        assign pci_sel = 0;
        assign pci_q = 8'hff;
        assign pci_reset = 0;
        assign a20_pci = 0;
        assign slot_wr = 0;
        assign slot_a = 0;
        assign slot_wdata = 0;
        assign ide_en = 2'b11;
        always_comb
            for (int i = 0; i < 13; i++)
                pam[i] = 2'b00;
    end

    // =====================================================================
    // COM1 and the mouse on it

    logic [7:0] com1_q, m_rx_data;
    logic       m_rx_valid, m_rx_ready, com1_dtr, com1_rts;
    uart8250 #(.CLK_HZ(14318180.0 * OSC_DIV)) com1 (
        .clk(clk), .rst(rst), .a(port[2:0]),
        .rd(io_rd && sel_com1), .wr(io_wr && !io_wr_d && sel_com1),
        .wdata(wr_byte), .rdata(com1_q), .irq(com1_irq),
        .rx_valid(m_rx_valid), .rx_data(m_rx_data), .rx_ready(m_rx_ready),
        .tx_valid(), .tx_data(),
        .dtr(com1_dtr), .rts(com1_rts), .cts(1'b0), .dsr(1'b0), .ri(1'b0), .dcd(1'b0)
    );
    serial_mouse #(.CLK_HZ(14318180.0 * OSC_DIV)) mouse (
        .clk(clk), .rst(rst),
        .in_valid(mouse_valid && !mouse_ps2), .in_data(mouse_data), .in_ready(serial_mouse_ready),
        .dtr(com1_dtr), .rts(com1_rts),
        .rx_valid(m_rx_valid), .rx_data(m_rx_data), .rx_ready(m_rx_ready)
    );

    assign mouse_ready = mouse_ps2 ? aux_ready : serial_mouse_ready;

    // =====================================================================
    // Audio: the speaker and the cards as 48 kHz samples

    // The FM chip: the OPL3 on the machine clock (it divides it by 1152 to
    // the chip's 49.7 kHz: cache/ao486, scripts/patches/ao486), or the OPL2
    // at 3.58 MHz (osc / 4)
    logic [7:0] opl_q;
    logic signed [15:0] opl_l, opl_r;
    generate
    if (OPL3) begin : g_opl3
        opl3 opl (
            .clk(clk), .clk_host(clk), .clk_dac(1'b0), .ic_n(!rst),
            .cs_n(!((io_rd || io_wr) && sel_opl)), .rd_n(!io_rd), .wr_n(!(io_wr && opl_wr)),
            .address(opl_a), .din(wr_byte), .dout(opl_q),
            .sample_valid(), .sample_l(opl_l), .sample_r(opl_r), .led(), .irq_n()
        );
    end else begin : g_opl2
        logic [$clog2(4 * OSC_DIV)-1:0] opl_div;
        logic       opl_cen;
        logic signed [15:0] opl_snd;
        always_ff @(posedge clk) begin
            opl_cen <= opl_div == 0;
            opl_div <= opl_div + 1'b1;
        end
        jtopl2 opl (
            .rst(rst), .clk(clk), .cen(opl_cen),
            .din(wr_byte), .addr(port[0]),
            .cs_n(!((io_rd || io_wr) && sel_opl)), .wr_n(!(io_wr && !io_wr_d && opl_wr)),
            .dout(opl_q), .irq_n(), .snd(opl_snd), .sample()
        );
        assign opl_l = opl_snd;
        assign opl_r = opl_snd;
    end
    endgenerate

    // The Sound Blaster Pro (or 16): its DMA transfers end a clock after
    // dack falls (the byte or word a read took is latched as it ends); the
    // FM through its mixer
    logic [7:0] sb_q;
    logic       dack1_d, dack1_dd, dack5_d, dack5_dd;
    logic signed [15:0] sb_l, sb_r;
    always_ff @(posedge clk) begin
        dack1_d <= dma_ack[1];
        dack1_dd <= dack1_d;
        dack5_d <= dma2_ack[1];
        dack5_dd <= dack5_d;
    end
    // The CD-ROM drive's audio: a sample every 1/44100 s from the FIFO (a
    // phase accumulator on clk), held; silence when it runs dry
    localparam int CD_STEP = int'(44100.0 * 2.0**32 / (14318180.0 * OSC_DIV));
    logic [31:0] cd_phase;
    logic        cd_tick, cd_got;
    logic signed [15:0] cd_l, cd_r;
    always_ff @(posedge clk) begin
        {cd_tick, cd_phase} <= {1'b0, cd_phase} + 33'(CD_STEP);
        cd_take <= cd_tick && cd_valid;
        cd_got <= cd_take;
        if (cd_tick && !cd_valid) begin
            cd_l <= 0;
            cd_r <= 0;
        end
        if (cd_got) begin                   // (the FIFO's read, a clock after the take)
            cd_l <= cd_data[31:16];
            cd_r <= cd_data[15:0];
        end
        if (rst) begin
            cd_phase <= 0;
            cd_take <= 0;
            cd_got <= 0;
            cd_l <= 0;
            cd_r <= 0;
        end
    end

    sb_pro #(.CLK_HZ(14318180.0 * OSC_DIV), .SB16(SB16)) sb (
        .clk(clk), .rst(rst), .a(port[3:0]),
        .rd(io_rd && sel_sbd), .wr(io_wr && !io_wr_d && sel_sbd),
        .wdata(wr_byte), .rdata(sb_q), .irq(sb_irq),
        .drq(sb_drq), .dack(dma_ack[1]), .dma_done(dack1_dd && !dack1_d),
        .dma_rdata(dma_rbyte), .dma_wdata(sb_dma_out),
        .drq16(sb_drq16), .dack16(dma2_ack[1]), .dma16_done(dack5_dd && !dack5_d),
        .dma16_rdata(dma_rword), .dma16_wdata(sb_dma16_out),
        .fm_l(opl_l), .fm_r(opl_r), .cd_l(cd_l), .cd_r(cd_r), .out_l(sb_l), .out_r(sb_r)
    );

    pcm_sampler #(.CLK_HZ(14318180.0 * OSC_DIV)) audio (
        .clk(clk), .rst(rst), .speaker(speaker), .snd_l(sb_l), .snd_r(sb_r),
        .valid(aud_valid), .left(aud_l), .right(aud_r)
    );
    // =====================================================================
    // The logic analyzer (rtl/common/logic_analyzer.sv): configured through
    // the load port's other space at 5000-501F, read through peek (41h its
    // status, 42h the trigger's entry, 4000-FFFF the entries). Its probe
    // sets, by number:
    //   0 cpu  the CPU's bus: 31:0 the address, 47:32 the data (a write's,
    //          or what the cycle reads), 51:48 the status (ST_*), 55:52 the
    //          byte enables (32-bit cycles; else BHE#, A0), 56 valid, 57
    //          ready, 58 a write, 59 INTR, 60 HLDA, 61 a 32-bit cycle
    //   1 isa  the device sub-cycles: 15:0 the port, 23:16 the byte written,
    //          31:24 the device's byte (between strobes: as the last one
    //          left them), 32 IOR, 33 IOW, 41:34 IRQ0-7 (the
    //          master's inputs), 49:42 IRQ8-15, 53:50 DACK0-3, 57:54
    //          DACK4-7, 58 DRQ1 (the SB), 59 DRQ2 (the floppy), 60 DRQ5,
    //          61 HRQ, 62 HLDA, 63 INTR
    //   2 pc   where the CPU is: 31:0 EIP, 47:32 CS, 63:48 the port of an
    //          I/O cycle (else FFFFh)
    //   3 dma  23:0 the 8237s' address, 31:24 the byte read for a device,
    //          39:32 the byte a device gave, 43:40 DACK0-3, 47:44 DACK4-7,
    //          48 MEMR#, 49 MEMW#, 50 EOP#, 51 DRQ1, 52 DRQ2, 53 DRQ5, 54 HRQ,
    //          55 HLDA, 56 IRQ5, 57 IRQ6, 58 the DMA's DDR access done
    //   4 cpu32  0 VALID&READY, 1 a write, 31:2 the address's 31:2, 63:32
    //          the doubleword written or read (a 16-bit cycle's word twice)
    //   5-7    nothing
    logic [63:0] la_probe [8];
    logic [31:0] la_io_held;
    wire  [31:0] la_io = io_rd || io_wr ? {io_q, wr_byte, port} : la_io_held;
    always_ff @(posedge clk)
        la_io_held <= la_io;
    assign la_probe[0] = {2'b00, bus_wide, dma_hlda, intr, bus_write, ready, bus_valid,
                          bus_wide ? bus_be : {2'b00, bus_bhe_n, address[0]}, bus_status,
                          bus_write ? data_out : din, address};
    assign la_probe[1] = {intr, dma_hlda, dma_hrq, sb_drq16, fdc_drq, sb_drq, dma2_ack, dma_ack,
                          irq2v, irq1v, io_wr, io_rd, la_io};
    assign la_probe[2] = {is_io && bus_valid ? address[15:0] : dbg_x87_cw, dbg_cs, dbg_eip};
    assign la_probe[3] = {5'd0, dma_ddr_done, irq1v[6], irq1v[5], dma_hlda, dma_hrq, sb_drq16,
                          fdc_drq, sb_drq, dma_eop_n, dma_mw_n, dma_mr_n, dma2_ack, dma_ack,
                          dma_wbyte, dma_rbyte, dma_addr};
    assign la_probe[4] = {bus_write ? (bus_wide ? data_out32 : {2{data_out}}) :
                                      (bus_wide ? din32 : {2{din}}),
                          address[31:2], bus_write, bus_valid && ready};
    assign la_probe[5] = '0;
    assign la_probe[6] = '0;
    assign la_probe[7] = '0;
    logic_analyzer la (
        .clk(clk), .probe(la_probe),
        .cfg_we(ld_we && ld_font && ld_addr[23:5] == 19'(24'h5000 >> 5)), .cfg_a(ld_addr[4:0]),
        .cfg_d(ld_data),
        .rd_a(peek_addr[15:14] != 0 ? peek_addr : {15'd0, peek_addr == 16'h0042}), .rd_q(la_q)
    );

endmodule

`default_nettype wire
