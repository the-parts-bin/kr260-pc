// Simulation top for the AT machine with tb_xt.cpp (built with -DTB_AT):
// the XT top's ports (tb_xt.sv), the disk mailbox's host side, the AT
// machine behind them. The load port's 20-bit address reaches the ROMs
// below 1M; the debug bus cycle is mapped to the XT's types.
`default_nettype none

module tb_at #(
    parameter int CPU = 286,            // 286: SPK286; 386: z386
    parameter real CPU_MHZ = 8.0,
    parameter int RAM_BYTES = 655360,
    parameter int EXT_KB = 1024,
    parameter int DDR_KB = 14208,       // to FE0000 (BIOSes leave the top 128K to the ROM), in a model of the DDR (axi_mem)
    parameter int EXT_LIMIT_KB = 0,     // extended memory the machine has (0: EXT_KB + DDR_KB)
    parameter bit ET4000 = 0,           // the VGA with the ET4000's extensions
    parameter bit S3 = 0,               // the PCI board's S3 Trio64V+ in its place
    parameter int S3_MB = 1,
    parameter int OSC_DIV = 4,
    parameter bit LOCAL_BUS = CPU >= 386,   // the 386's and 486's memory on the local bus
    parameter int L2_SETS = CPU >= 386 ? 4096 : 0,  // their second-level cache
    parameter bit PCI = 0               // the PCI board (docs/M7.md)
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         ld_we,
    input  wire         ld_font,
    input  wire  [19:0] ld_addr,
    input  wire   [7:0] ld_data,
    input  wire   [7:0] sw1,
    input  wire         composite,
    input  wire         kbd_valid,
    input  wire   [7:0] kbd_data,
    output wire         kbd_ready,
    input  wire         mouse_valid,
    input  wire   [7:0] mouse_data,
    output wire         mouse_ready,
    input  wire         mouse_ps2,
    output wire         e9_valid,
    output wire   [7:0] e9_data,
    input  wire  [27:0] hd_sectors,
    input  wire  [31:0] fd_media0,
    input  wire  [31:0] fd_media1,
    input  wire   [3:0] ide_present,    // (hd_sectors: the XT's)
    input  wire         net_rx,
    output wire         vid_ce,
    output wire         vid_hs,
    output wire         vid_vs,
    output wire         vid_blank,
    output wire  [23:0] vid_rgb,
    output wire         speaker,
    output wire         aud_valid,
    output wire  [15:0] aud_l,
    output wire  [15:0] aud_r,
    output wire   [7:0] post_code,
    output wire         dbg_cyc,
    output logic  [2:0] dbg_type,
    output wire  [19:0] dbg_addr,
    output wire   [7:0] dbg_data,
    output wire   [7:0] dbg_dma,
    output wire         dbg_cpu_ce,
    output wire  [55:0] dbg_cpu,
    output wire  [10:0] dbg_fdc,
    output wire  [63:0] dbg_cga,
    output wire  [63:0] dbg_cga2,
    output wire [143:0] dbg_crtc,

    output wire         blk_pending,
    output wire         blk_write,
    output wire   [1:0] blk_dev,
    output wire   [3:0] blk_count,
    output wire  [31:0] blk_lba,
    output wire         blk_kind,
    output wire  [63:0] blk_ext,
    input  wire         blk_ack,
    input  wire         blk_err,
    input  wire  [95:0] blk_resp,
    input  wire   [9:0] blk_addr,
    input  wire         blk_we,
    input  wire  [31:0] blk_wdata,
    output wire  [31:0] blk_rdata
);
    wire        m_blk_req, m_blk_write, m_blk_done, m_blk_err, m_blk_idle, m_blk_we;
    wire  [1:0] m_blk_dev;
    wire  [3:0] m_blk_count;
    wire [31:0] m_blk_lba;
    wire        m_blk_kind;
    wire [63:0] m_blk_ext;
    wire [95:0] m_blk_resp;
    wire [11:0] m_blk_addr;
    wire  [7:0] m_blk_wdata, m_blk_rdata;
    wire  [3:0] status;
    wire [23:0] addr24;
    wire [15:0] data16;
    wire        bhe_n, halted;
    wire        ddr_req, ddr_we, ddr_done;
    wire [25:4] ddr_line;
    wire [15:0] ddr_wbe;
    wire [127:0] ddr_wdata, ddr_rdata;
    wire        vm_go, vm_room;
    wire [18:0] vm_row, vr_row;
    wire        vr_req, vr_done;
    wire [63:0] vr_q;
    wire        sc_go, sc_cur, sc_bank, sc_wr, sc_cur_wr, sc_busy, sc_over;
    wire [21:4] sc_cur_line, sc_line;
    wire  [8:0] sc_beats, sc_a;
    wire [127:0] sc_d;
    wire  [7:0] vm_be;
    wire [63:0] vm_wd;

    // Reset through a register: logic that hangs combinationally off a
    // top-level input is evaluated again on every eval() (Verilator's input
    // region), most of the CPU through its reset: half the run time. The
    // machine leaves reset one clock later.
    logic rst_q = 1;
    always_ff @(posedge clk)
        rst_q <= rst;

    at_machine #(.OSC_DIV(OSC_DIV), .CPU(CPU), .CPU_MHZ(CPU_MHZ), .RAM_BYTES(RAM_BYTES), .EXT_KB(EXT_KB),
                 .DDR_KB(DDR_KB), .ET4000(ET4000), .S3(S3), .S3_MB(S3_MB), .LOCAL_BUS(LOCAL_BUS),
                 .L2_SETS(L2_SETS), .PCI(PCI),
                 // the PCI board's memory bus as on the board (core/rtl/pc_core.v)
                 .LB_MHZ(PCI ? 66.6667 : 33.0), .LB_FIRST(3), .LB_NEXT(PCI ? 1 : 2),
                 .LB_WRITE(PCI ? 1 : 2), .CARD_MHZ(33.0), .CARD_FIRST(3), .CARD_NEXT(2),
                 .CARD_WRITE(2)) m (
        .clk(clk), .rst(rst_q),
        .ld_we(ld_we), .ld_font(ld_font), .ld_addr({4'h0, ld_addr}), .ld_data(ld_data),
        .peek_addr(16'd0), .peek_data(),
        .sw1(sw1), .ext_kb(16'(EXT_LIMIT_KB)), .kbd_valid(kbd_valid), .kbd_data(kbd_data), .kbd_ready(kbd_ready),
        .mouse_valid(mouse_valid), .mouse_data(mouse_data), .mouse_ready(mouse_ready), .mouse_ps2(mouse_ps2), .e9_valid(e9_valid), .e9_data(e9_data),
        .vid_ce(vid_ce), .vid_hs(vid_hs), .vid_vs(vid_vs), .vid_blank(vid_blank), .vid_rgb(vid_rgb),
        .fd_media0(fd_media0), .fd_media1(fd_media1), .ide_present(ide_present), .net_rx(net_rx), .vga_only(1'b0),
        .m_blk_req(m_blk_req), .m_blk_write(m_blk_write), .m_blk_dev(m_blk_dev),
        .m_blk_count(m_blk_count), .m_blk_lba(m_blk_lba), .m_blk_done(m_blk_done),
        .m_blk_kind(m_blk_kind), .m_blk_ext(m_blk_ext), .m_blk_resp(m_blk_resp),
        .m_blk_err(m_blk_err), .m_blk_idle(m_blk_idle), .m_blk_addr(m_blk_addr),
        .m_blk_we(m_blk_we), .m_blk_wdata(m_blk_wdata), .m_blk_rdata(m_blk_rdata),
        .ddr_req(ddr_req), .ddr_we(ddr_we), .ddr_line(ddr_line), .ddr_wbe(ddr_wbe),
        .ddr_wdata(ddr_wdata), .ddr_done(ddr_done), .ddr_rdata(ddr_rdata),
        .vm_go(vm_go), .vm_row(vm_row), .vm_be(vm_be), .vm_wd(vm_wd), .vm_room(vm_room),
        .vr_req(vr_req), .vr_row(vr_row), .vr_q(vr_q), .vr_done(vr_done),
        .sc_go(sc_go), .sc_cur(sc_cur), .sc_cur_line(sc_cur_line), .sc_line(sc_line), .sc_beats(sc_beats),
        .sc_bank(sc_bank), .sc_busy(sc_busy), .sc_over(sc_over),
        .sc_wr(sc_wr), .sc_a(sc_a), .sc_cur_wr(sc_cur_wr), .sc_d(sc_d),
        .speaker(speaker), .post_code(post_code), .halted(halted),
        .dbg_cyc(dbg_cyc), .dbg_status(status), .dbg_addr(addr24), .dbg_data(data16),
        .dbg_bhe_n(bhe_n)
    );
    assign dbg_addr = addr24[19:0];
    assign dbg_data = addr24[0] ? data16[15:8] : data16[7:0];
    always_comb
        case (status)
        4'h0: dbg_type = 3'd0;          // INTA
        4'h9: dbg_type = 3'd1;          // IOR
        4'ha: dbg_type = 3'd2;          // IOW
        4'h4: dbg_type = 3'd3;          // HALT
        4'hd: dbg_type = 3'd4;          // CODE
        4'h5: dbg_type = 3'd5;          // MEMR
        4'h6: dbg_type = 3'd6;          // MEMW
        default: dbg_type = 3'd7;
        endcase
    assign aud_valid = 0;
    assign aud_l = 0;
    assign aud_r = 0;
    assign dbg_dma = 0;
    assign dbg_cpu_ce = 0;
    assign dbg_cpu = 0;
    assign dbg_fdc = 0;
    assign dbg_cga = 0;
    assign dbg_cga2 = 0;
    assign dbg_crtc = 0;

    // The DDR: the shell's port (rtl/mem/ddr_port.sv) on a memory model,
    // the window at 32 MiB as pc-run puts it
    wire [39:0] awaddr, araddr;
    wire [127:0] wdata, rdata;
    wire [15:0] wstrb;
    wire awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
    ddr_port ddr (
        .clk(clk), .rst(rst), .base(40'h0002000000), .flush(rst),
        .req(ddr_req), .we(ddr_we), .line(ddr_line), .wbe(ddr_wbe), .wdata(ddr_wdata),
        .done(ddr_done), .rdata(ddr_rdata),
        .m_axi_awaddr(awaddr), .m_axi_awlen(), .m_axi_awsize(), .m_axi_awburst(), .m_axi_awcache(),
        .m_axi_awprot(), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wlast(), .m_axi_wvalid(wvalid),
        .m_axi_wready(wready), .m_axi_bresp(2'b00), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_araddr(araddr), .m_axi_arlen(), .m_axi_arsize(), .m_axi_arburst(), .m_axi_arcache(),
        .m_axi_arprot(), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rdata(rdata), .m_axi_rresp(2'b00), .m_axi_rlast(1'b1), .m_axi_rvalid(rvalid),
        .m_axi_rready(rready)
    );
    // (the PCI board's shadow RAM after the extended memory: 256K more)
    axi_mem #(.BYTES(DDR_KB * 1024 + (PCI ? 262144 + 655360 : 0))) ddr_mem (   // (+ the shadow RAM, the base memory)
        .clk(clk), .rst(rst),
        .awaddr(awaddr - 40'h0002000000), .awvalid(awvalid), .awready(awready),
        .wdata(wdata), .wstrb(wstrb), .wvalid(wvalid), .wready(wready),
        .bvalid(bvalid), .bready(bready),
        .araddr(araddr - 40'h0002000000), .arvalid(arvalid), .arready(arready),
        .rdata(rdata), .rvalid(rvalid), .rready(rready)
    );

    // The S3's video memory in DDR: the mirror on a port and a memory of its
    // own, compared now and then, when it is idle, with the UltraRAM
    if (S3) begin : g_vm
        wire vm_idle;
        wire [39:0] v_awaddr, v_araddr;
        wire [127:0] v_wdata, v_rdata;
        wire v_arvalid, v_arready, v_rvalid, v_rready;
        wire [15:0] v_wstrb;
        wire v_awvalid, v_awready, v_wvalid, v_wready, v_bvalid, v_bready;
        s3_vram_mirror mirror (
            .clk(clk), .rst(rst), .w_valid(vm_go), .room(vm_room), .w_row(vm_row),
            .w_be(vm_be), .w_data(vm_wd), .idle(vm_idle), .base(40'h0007000000),
            .rd_req(vr_req), .rd_row(vr_row), .rd_q(vr_q), .rd_done(vr_done),
            .m_axi_awaddr(v_awaddr), .m_axi_awlen(), .m_axi_awsize(), .m_axi_awburst(), .m_axi_awcache(),
            .m_axi_awprot(), .m_axi_awvalid(v_awvalid), .m_axi_awready(v_awready),
            .m_axi_wdata(v_wdata), .m_axi_wstrb(v_wstrb), .m_axi_wlast(), .m_axi_wvalid(v_wvalid),
            .m_axi_wready(v_wready), .m_axi_bvalid(v_bvalid), .m_axi_bready(v_bready),
            .m_axi_araddr(v_araddr), .m_axi_arlen(), .m_axi_arsize(), .m_axi_arburst(), .m_axi_arcache(),
            .m_axi_arprot(), .m_axi_arvalid(v_arvalid), .m_axi_arready(v_arready),
            .m_axi_rdata(v_rdata), .m_axi_rvalid(v_rvalid), .m_axi_rready(v_rready)
        );
        axi_mem #(.BYTES(4 << 20), .LATENCY(24), .POSTED(1)) mem (
            .clk(clk), .rst(rst),
            .awaddr(v_awaddr - 40'h0007000000), .awvalid(v_awvalid), .awready(v_awready),
            .wdata(v_wdata), .wstrb(v_wstrb), .wvalid(v_wvalid), .wready(v_wready),
            .bvalid(v_bvalid), .bready(v_bready),
            .araddr(v_araddr - 40'h0007000000), .arvalid(v_arvalid), .arready(v_arready),
            .rdata(v_rdata), .rvalid(v_rvalid), .rready(v_rready)
        );

        // The scanout, its reads of the same memory: bursts, the first beat
        // LATENCY clocks after the address, then one a clock
        wire [39:0] s_araddr;
        wire  [7:0] s_arlen;
        wire        s_arvalid, s_rready;
        logic       s_arready = 1, s_rvalid = 0, s_rlast = 0;
        logic [127:0] s_rdata;
        logic [39:0] s_a;
        logic  [7:0] s_n;
        int          s_wait = 0;
        s3_scanout scan (
            .clk(clk), .rst(rst), .base(40'h0007000000),
            .go(sc_go), .cur(sc_cur), .cur_line(sc_cur_line), .line(sc_line), .beats(sc_beats),
            .bank(sc_bank), .lb_wr(sc_wr), .lb_a(sc_a), .cur_wr(sc_cur_wr), .data(sc_d), .busy(sc_busy), .over(sc_over),
            .m_axi_araddr(s_araddr), .m_axi_arlen(s_arlen), .m_axi_arsize(), .m_axi_arburst(),
            .m_axi_arcache(), .m_axi_arprot(), .m_axi_arvalid(s_arvalid), .m_axi_arready(s_arready),
            .m_axi_rdata(s_rdata), .m_axi_rlast(s_rlast), .m_axi_rvalid(s_rvalid), .m_axi_rready(s_rready)
        );
        always_ff @(posedge clk) begin
            if (s_arvalid && s_arready) begin
                s_a <= s_araddr - 40'h0007000000;
                s_n <= s_arlen;
                s_wait <= 24;
                s_arready <= 0;
            end else if (!s_arready) begin
                if (s_wait != 0)
                    s_wait <= s_wait - 1;
                else if (!s_rvalid || s_rready) begin
                    if (s_rvalid && s_rlast) begin
                        s_rvalid <= 0;
                        s_rlast <= 0;
                        s_arready <= 1;
                    end else begin
                        s_rdata <= mem.mem[s_a[21:4]];
                        s_a <= s_a + 40'd16;
                        s_rvalid <= 1;
                        s_rlast <= s_n == 0;
                        s_n <= s_n - 1'b1;
                    end
                end
            end
        end

        int vm_tick = 0, vm_full = 0, vm_writes = 0;
        always_ff @(posedge clk) begin
            vm_tick <= vm_tick + 1;
            if (!vm_room)
                vm_full <= vm_full + 1;
            if (vm_go)
                vm_writes <= vm_writes + 1;
            if (vm_tick >= (1 << 24) && vm_idle && !vm_go) begin
                int bad;
                logic [63:0] a, b;
                bad = 0;
                for (int r = 0; r < 131072; r++) begin
                    a = m.g_s3.vga.vga.g_vram_et.vram[r];
                    b = mem.mem[r / 2][64 * (r % 2) +: 64];
                    if (a !== b) begin
                        if (bad == 0)
                            $display("vm: row %h: %h in UltraRAM, %h in DDR", r, a, b);
                        bad++;
                    end
                end
                $display("vm: %0d writes, %0d clocks without room, %0d rows differ", vm_writes, vm_full, bad);
                $display("perf: L2 rd %0d/%0d wr %0d/%0d wb %0d stall %0d base %0d | model ddr %0d/%0d base %0d/%0d drop %0d | sc %0d late %0d over %0d",
                         m.g_perf.perf.c[1], m.g_perf.perf.c[2], m.g_perf.perf.c[3], m.g_perf.perf.c[4],
                         m.g_perf.perf.c[5], m.g_perf.perf.c[6], m.g_perf.perf.c[7],
                         m.g_perf.perf.c[8], m.g_perf.perf.c[9], m.g_perf.perf.c[10], m.g_perf.perf.c[11],
                         m.g_perf.perf.c[12], m.g_perf.perf.c[16], m.g_perf.perf.c[17], m.g_perf.perf.c[18]);
                vm_tick <= 0;
            end
        end
    end else begin : g_no_vm
        assign vm_room = 1;
        assign vr_done = 0;
        assign vr_q = 0;
        assign sc_wr = 0;
        assign sc_a = 0;
        assign sc_cur_wr = 0;
        assign sc_d = 0;
        assign sc_busy = 0;
        assign sc_over = 0;
    end

    // SECOND.EXE's trap frames (docs/BOARD-SESSION.md): flags at BD8Ah, then CS
    // at BD88h. On the board at 100.2 MHz one of these went elsewhere
    logic [31:0] w_last = 0, w_addr = 0;
    logic        w_seen = 0;
    int          w_frames = 0, w_stray = 0;
    wire         w_now = m.bus_valid && m.bus_write;
    always_ff @(posedge clk)
        if (w_now && m.address[31:0] != w_addr) begin
            w_addr <= m.address[31:0];
            if (w_addr[23:1] == 23'h5ec5) begin         // BD8Ah
                w_frames <= w_frames + 1;
                if (m.address[23:1] != 23'h5ec4 && w_stray < 40) begin
                    w_stray <= w_stray + 1;
                    $display("stray: frame %0d: after BD8A the write went to %h", w_frames, m.address);
                end
                if (w_frames % 100000 == 0)
                    $display("frames: %0d", w_frames);
            end
        end

    blk_mailbox mb (
        .clk(clk), .rst(rst),
        .pending(blk_pending), .req_write(blk_write), .req_dev(blk_dev),
        .req_count(blk_count), .req_lba(blk_lba), .req_kind(blk_kind), .req_ext(blk_ext),
        .ack(blk_ack), .ack_err(blk_err), .resp(blk_resp),
        .h_addr(blk_addr), .h_we(blk_we), .h_wdata(blk_wdata), .h_rdata(blk_rdata),
        .m_clk(clk), .m_rst(rst),
        .m_req(m_blk_req), .m_write(m_blk_write), .m_dev(m_blk_dev),
        .m_count(m_blk_count), .m_lba(m_blk_lba), .m_kind(m_blk_kind), .m_ext(m_blk_ext),
        .m_done(m_blk_done), .m_err(m_blk_err), .m_resp(m_blk_resp), .m_idle(m_blk_idle),
        .m_addr(m_blk_addr), .m_we(m_blk_we), .m_wdata(m_blk_wdata), .m_rdata(m_blk_rdata)
    );
endmodule

`default_nettype wire
