// The FPGA application: the platform shell (pc_shell) and the emulated
// machine, here the PC/XT (machines/xt). The machine runs on m_clk,
// OSC_DIV x 14.31818 MHz (PC_OSC_DIV: 4, 57.2727 MHz, unless the build
// says otherwise; the XT machines need 4).
//
// Verilog-2001 top level for the block design module reference; the ports
// are pc_shell's, minus those between the shell and the machine.
`ifdef PC_S3_BIG
`define PC_S3_MB 4
`else
`define PC_S3_MB 1
`endif
`ifndef PC_OSC_DIV
`define PC_OSC_DIV 4
`endif

module pc_core (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 m_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF m_axi_mem:m_axi_vm:m_axi_vs" *)
    input  wire         m_clk,

    // The S3's memory (PC_S3_BIG: its copy to S_AXI_HPC0_FPD, the scanout to
    // S_AXI_HPC1_FPD), in the m_clk domain
    output wire [39:0]  m_axi_vm_awaddr,
    output wire [7:0]  m_axi_vm_awlen,
    output wire [2:0]  m_axi_vm_awsize,
    output wire [1:0]  m_axi_vm_awburst,
    output wire [3:0]  m_axi_vm_awcache,
    output wire [2:0]  m_axi_vm_awprot,
    output wire  m_axi_vm_awvalid,
    input  wire  m_axi_vm_awready,
    output wire [127:0]  m_axi_vm_wdata,
    output wire [15:0]  m_axi_vm_wstrb,
    output wire  m_axi_vm_wlast,
    output wire  m_axi_vm_wvalid,
    input  wire  m_axi_vm_wready,
    input  wire [1:0]  m_axi_vm_bresp,
    input  wire  m_axi_vm_bvalid,
    output wire  m_axi_vm_bready,
    output wire [39:0]  m_axi_vm_araddr,
    output wire [7:0]  m_axi_vm_arlen,
    output wire [2:0]  m_axi_vm_arsize,
    output wire [1:0]  m_axi_vm_arburst,
    output wire [3:0]  m_axi_vm_arcache,
    output wire [2:0]  m_axi_vm_arprot,
    output wire  m_axi_vm_arvalid,
    input  wire  m_axi_vm_arready,
    input  wire [127:0]  m_axi_vm_rdata,
    input  wire [1:0]  m_axi_vm_rresp,
    input  wire  m_axi_vm_rlast,
    input  wire  m_axi_vm_rvalid,
    output wire  m_axi_vm_rready,
    output wire [39:0]  m_axi_vs_araddr,
    output wire [7:0]  m_axi_vs_arlen,
    output wire [2:0]  m_axi_vs_arsize,
    output wire [1:0]  m_axi_vs_arburst,
    output wire [3:0]  m_axi_vs_arcache,
    output wire [2:0]  m_axi_vs_arprot,
    output wire  m_axi_vs_arvalid,
    input  wire  m_axi_vs_arready,
    input  wire [127:0]  m_axi_vs_rdata,
    input  wire [1:0]  m_axi_vs_rresp,
    input  wire  m_axi_vs_rlast,
    input  wire  m_axi_vs_rvalid,
    output wire  m_axi_vs_rready,

    // The Voodoo's memory (PC_VOODOO: rendering to S_AXI_HP2_FPD, the
    // scanout to S_AXI_HP3_FPD), in the clk domain
    output wire [3:0]  m_axi_gr_awid,
    output wire [39:0]  m_axi_gr_awaddr,
    output wire [7:0]  m_axi_gr_awlen,
    output wire [2:0]  m_axi_gr_awsize,
    output wire [1:0]  m_axi_gr_awburst,
    output wire  m_axi_gr_awlock,
    output wire [3:0]  m_axi_gr_awcache,
    output wire [2:0]  m_axi_gr_awprot,
    output wire [3:0]  m_axi_gr_awqos,
    output wire  m_axi_gr_awvalid,
    input  wire  m_axi_gr_awready,
    output wire [127:0]  m_axi_gr_wdata,
    output wire [15:0]  m_axi_gr_wstrb,
    output wire  m_axi_gr_wlast,
    output wire  m_axi_gr_wvalid,
    input  wire  m_axi_gr_wready,
    input  wire [3:0]  m_axi_gr_bid,
    input  wire [1:0]  m_axi_gr_bresp,
    input  wire  m_axi_gr_bvalid,
    output wire  m_axi_gr_bready,
    output wire [3:0]  m_axi_gr_arid,
    output wire [39:0]  m_axi_gr_araddr,
    output wire [7:0]  m_axi_gr_arlen,
    output wire [2:0]  m_axi_gr_arsize,
    output wire [1:0]  m_axi_gr_arburst,
    output wire  m_axi_gr_arlock,
    output wire [3:0]  m_axi_gr_arcache,
    output wire [2:0]  m_axi_gr_arprot,
    output wire [3:0]  m_axi_gr_arqos,
    output wire  m_axi_gr_arvalid,
    input  wire  m_axi_gr_arready,
    input  wire [3:0]  m_axi_gr_rid,
    input  wire [127:0]  m_axi_gr_rdata,
    input  wire [1:0]  m_axi_gr_rresp,
    input  wire  m_axi_gr_rlast,
    input  wire  m_axi_gr_rvalid,
    output wire  m_axi_gr_rready,
    output wire [39:0]  m_axi_gs_araddr,
    output wire [7:0]  m_axi_gs_arlen,
    output wire [2:0]  m_axi_gs_arsize,
    output wire [1:0]  m_axi_gs_arburst,
    output wire [3:0]  m_axi_gs_arcache,
    output wire [2:0]  m_axi_gs_arprot,
    output wire  m_axi_gs_arvalid,
    input  wire  m_axi_gs_arready,
    input  wire [127:0]  m_axi_gs_rdata,
    input  wire  m_axi_gs_rlast,
    input  wire  m_axi_gs_rvalid,
    output wire  m_axi_gs_rready,

    // Guest RAM in DDR (to S_AXI_HP0_FPD), in the m_clk domain
    output wire  [39:0] m_axi_mem_awaddr,
    output wire   [7:0] m_axi_mem_awlen,
    output wire   [2:0] m_axi_mem_awsize,
    output wire   [1:0] m_axi_mem_awburst,
    output wire   [3:0] m_axi_mem_awcache,
    output wire   [2:0] m_axi_mem_awprot,
    output wire         m_axi_mem_awvalid,
    input  wire         m_axi_mem_awready,
    output wire [127:0] m_axi_mem_wdata,
    output wire  [15:0] m_axi_mem_wstrb,
    output wire         m_axi_mem_wlast,
    output wire         m_axi_mem_wvalid,
    input  wire         m_axi_mem_wready,
    input  wire   [1:0] m_axi_mem_bresp,
    input  wire         m_axi_mem_bvalid,
    output wire         m_axi_mem_bready,
    output wire  [39:0] m_axi_mem_araddr,
    output wire   [7:0] m_axi_mem_arlen,
    output wire   [2:0] m_axi_mem_arsize,
    output wire   [1:0] m_axi_mem_arburst,
    output wire   [3:0] m_axi_mem_arcache,
    output wire   [2:0] m_axi_mem_arprot,
    output wire         m_axi_mem_arvalid,
    input  wire         m_axi_mem_arready,
    input  wire [127:0] m_axi_mem_rdata,
    input  wire   [1:0] m_axi_mem_rresp,
    input  wire         m_axi_mem_rlast,
    input  wire         m_axi_mem_rvalid,
    output wire         m_axi_mem_rready,

    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi:m_axi_vid:m_axi_gr:m_axi_gs, ASSOCIATED_RESET resetn" *)
    input  wire         clk,
    input  wire         resetn,

    // Registers
    input  wire  [12:0] s_axi_awaddr,
    input  wire   [2:0] s_axi_awprot,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire   [3:0] s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,
    output wire   [1:0] s_axi_bresp,
    output wire         s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [12:0] s_axi_araddr,
    input  wire   [2:0] s_axi_arprot,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,
    output wire  [31:0] s_axi_rdata,
    output wire   [1:0] s_axi_rresp,
    output wire         s_axi_rvalid,
    input  wire         s_axi_rready,

    // Frame buffer memory (AXI4, 128 bit)
    output wire  [39:0] m_axi_vid_awaddr,
    output wire   [7:0] m_axi_vid_awlen,
    output wire   [2:0] m_axi_vid_awsize,
    output wire   [1:0] m_axi_vid_awburst,
    output wire   [3:0] m_axi_vid_awcache,
    output wire   [2:0] m_axi_vid_awprot,
    output wire         m_axi_vid_awvalid,
    input  wire         m_axi_vid_awready,
    output wire [127:0] m_axi_vid_wdata,
    output wire  [15:0] m_axi_vid_wstrb,
    output wire         m_axi_vid_wlast,
    output wire         m_axi_vid_wvalid,
    input  wire         m_axi_vid_wready,
    input  wire   [1:0] m_axi_vid_bresp,
    input  wire         m_axi_vid_bvalid,
    output wire         m_axi_vid_bready,
    output wire  [39:0] m_axi_vid_araddr,
    output wire   [7:0] m_axi_vid_arlen,
    output wire   [2:0] m_axi_vid_arsize,
    output wire   [1:0] m_axi_vid_arburst,
    output wire   [3:0] m_axi_vid_arcache,
    output wire   [2:0] m_axi_vid_arprot,
    output wire         m_axi_vid_arvalid,
    input  wire         m_axi_vid_arready,
    input  wire [127:0] m_axi_vid_rdata,
    input  wire   [1:0] m_axi_vid_rresp,
    input  wire         m_axi_vid_rlast,
    input  wire         m_axi_vid_rvalid,
    output wire         m_axi_vid_rready,

    // Raster from the machine's video card, in its clock domain

    // Byte channels to the machine's devices, in the machine's clock domain
    // (channel 0: keyboard, 1: mouse)

    // Disk mailbox, machine side (m_clk domain), see blk_mailbox

    // Machine control (m_clk domain): m_rst holds the machine in reset;
    // m_cfg0/1 are quasi-static configuration words; the load port writes
    // ROM, RAM or font bytes (while the machine is in reset)

    // DP live audio (S_AXIS_AUDIO of the PS), aud_clk domain (<= 25 MHz)
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aud_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF m_axis_aud" *)
    input  wire         aud_clk,
    output wire  [31:0] m_axis_aud_tdata,
    output wire         m_axis_aud_tid,
    output wire         m_axis_aud_tvalid,
    input  wire         m_axis_aud_tready,

    // Interrupt to the PS: a disk request, a byte from the machine
    // (shell_regs IRQ_ENABLE): pl_ps_irq0[0], GIC SPI 89
    (* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 irq INTERRUPT" *)
    (* X_INTERFACE_PARAMETER = "SENSITIVITY LEVEL_HIGH" *)
    output wire         irq,

    // Video: the output timing source (video_pattern) in, DP live video out
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 vid_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "FREQ_HZ 148500000" *)
    input  wire         vid_clk,
    input  wire         vid_hs_i,
    input  wire         vid_vs_i,
    input  wire         vid_de_i,
    input  wire  [35:0] vid_pixel_i,
    output wire         vid_hs_o,
    output wire         vid_vs_o,
    output wire         vid_de_o,
    output wire  [35:0] vid_pixel_o
);
    wire        m_rst;
    wire [31:0] m_cfg0, m_cfg1, m_cfg2, m_cfg3, m_cfg4;
    wire  [7:0] m_post;
    wire        m_ld_we, m_ld_font;
    wire [19:0] m_ld_addr;
    wire  [7:0] m_ld_data;
    wire        m_vid_ce, m_vid_hs, m_vid_vs, m_vid_blank;
    wire [23:0] m_vid_rgb;
    wire  [1:0] m_in_valid, m_out_ready;
    wire [15:0] m_in_data;
    wire        kbd_ready, mouse_ready;
    wire        e9_valid;           // port E9h bytes, out on channel 1
    wire  [7:0] e9_data;
    wire        m_blk_req, m_blk_write, m_blk_done, m_blk_err, m_blk_idle, m_blk_we;
    wire  [1:0] m_blk_dev;
    wire  [3:0] m_blk_count;
    wire [31:0] m_blk_lba;
    wire        m_blk_kind;             // an IDE event (the AT's ide_chan)
    wire [63:0] m_blk_ext;
    wire [95:0] m_blk_resp;
    wire [11:0] m_blk_addr;
    wire  [7:0] m_blk_wdata, m_blk_rdata;
    wire        m_aud_valid;
    wire [15:0] m_aud_l, m_aud_r;
    wire        m_cd_valid, m_cd_take;      // CD audio from pc-run (the AT's sound card)
    wire [31:0] m_cd_data;
    wire        m_ddr_req, m_ddr_we, m_ddr_done;
    wire [39:0] m_mem_base;

    // The S3's memory in DDR: after the Voodoo's in the shell's buffer (guest
    // RAM + 80 MB). Reset with the shell: it outlives the machine's
    wire        vm_go, vr_req, sc_go, sc_cur, sc_bank;
    wire [18:0] vm_row, vr_row;
    wire  [7:0] vm_be;
    wire [63:0] vm_wd;
    wire [21:4] sc_cur_line, sc_line;
    wire  [8:0] sc_beats;
`ifdef PC_S3_BIG
    wire        vm_room, vr_done, sc_wr, sc_cur_wr, sc_busy, sc_over;
    wire [63:0] vr_q;
    wire  [8:0] sc_a;
    wire [127:0] sc_d;
    wire        vm_rst;
    cdc_sync vm_rst_sync (.clk(m_clk), .d(!resetn), .q(vm_rst));
    reg  [39:0] vm_base;
    always @(posedge m_clk)
        vm_base <= m_mem_base == 40'd0 ? 40'd0 : m_mem_base + 40'h0005000000;
    s3_vram_mirror vm_mirror (
        .clk(m_clk), .rst(vm_rst), .w_valid(vm_go), .room(vm_room), .w_row(vm_row),
        .w_be(vm_be), .w_data(vm_wd), .idle(),
        .rd_req(vr_req), .rd_row(vr_row), .rd_q(vr_q), .rd_done(vr_done), .base(vm_base),
        .m_axi_awaddr(m_axi_vm_awaddr), .m_axi_awlen(m_axi_vm_awlen), .m_axi_awsize(m_axi_vm_awsize),
        .m_axi_awburst(m_axi_vm_awburst), .m_axi_awcache(m_axi_vm_awcache), .m_axi_awprot(m_axi_vm_awprot),
        .m_axi_awvalid(m_axi_vm_awvalid), .m_axi_awready(m_axi_vm_awready),
        .m_axi_wdata(m_axi_vm_wdata), .m_axi_wstrb(m_axi_vm_wstrb), .m_axi_wlast(m_axi_vm_wlast),
        .m_axi_wvalid(m_axi_vm_wvalid), .m_axi_wready(m_axi_vm_wready),
        .m_axi_bvalid(m_axi_vm_bvalid), .m_axi_bready(m_axi_vm_bready),
        .m_axi_araddr(m_axi_vm_araddr), .m_axi_arlen(m_axi_vm_arlen), .m_axi_arsize(m_axi_vm_arsize),
        .m_axi_arburst(m_axi_vm_arburst), .m_axi_arcache(m_axi_vm_arcache), .m_axi_arprot(m_axi_vm_arprot),
        .m_axi_arvalid(m_axi_vm_arvalid), .m_axi_arready(m_axi_vm_arready),
        .m_axi_rdata(m_axi_vm_rdata), .m_axi_rvalid(m_axi_vm_rvalid), .m_axi_rready(m_axi_vm_rready)
    );
    s3_scanout vm_scanout (
        .clk(m_clk), .rst(vm_rst), .base(vm_base),
        .go(sc_go), .cur(sc_cur), .cur_line(sc_cur_line), .line(sc_line), .beats(sc_beats), .bank(sc_bank),
        .lb_wr(sc_wr), .lb_a(sc_a), .cur_wr(sc_cur_wr), .data(sc_d), .busy(sc_busy), .over(sc_over),
        .m_axi_araddr(m_axi_vs_araddr), .m_axi_arlen(m_axi_vs_arlen), .m_axi_arsize(m_axi_vs_arsize),
        .m_axi_arburst(m_axi_vs_arburst), .m_axi_arcache(m_axi_vs_arcache), .m_axi_arprot(m_axi_vs_arprot),
        .m_axi_arvalid(m_axi_vs_arvalid), .m_axi_arready(m_axi_vs_arready),
        .m_axi_rdata(m_axi_vs_rdata), .m_axi_rlast(m_axi_vs_rlast), .m_axi_rvalid(m_axi_vs_rvalid),
        .m_axi_rready(m_axi_vs_rready)
    );
`else
    wire        vm_room = 1'b1, vr_done = 1'b0, sc_wr = 1'b0, sc_cur_wr = 1'b0;
    wire        sc_busy = 1'b0, sc_over = 1'b0;
    wire [63:0] vr_q = 64'd0;
    wire  [8:0] sc_a = 9'd0;
    wire [127:0] sc_d = 128'd0;
`endif
    wire [15:0] m_peek_addr;
    wire [31:0] m_peek_data;
    wire [25:4] m_ddr_line;
    wire [15:0] m_ddr_wbe;
    wire [127:0] m_ddr_wdata, m_ddr_rdata;

    pc_shell shell (
        .clk(clk),
        .resetn(resetn),
        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awprot(s_axi_awprot),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr),
        .s_axi_arprot(s_axi_arprot),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready),
        .m_axi_vid_awaddr(m_axi_vid_awaddr),
        .m_axi_vid_awlen(m_axi_vid_awlen),
        .m_axi_vid_awsize(m_axi_vid_awsize),
        .m_axi_vid_awburst(m_axi_vid_awburst),
        .m_axi_vid_awcache(m_axi_vid_awcache),
        .m_axi_vid_awprot(m_axi_vid_awprot),
        .m_axi_vid_awvalid(m_axi_vid_awvalid),
        .m_axi_vid_awready(m_axi_vid_awready),
        .m_axi_vid_wdata(m_axi_vid_wdata),
        .m_axi_vid_wstrb(m_axi_vid_wstrb),
        .m_axi_vid_wlast(m_axi_vid_wlast),
        .m_axi_vid_wvalid(m_axi_vid_wvalid),
        .m_axi_vid_wready(m_axi_vid_wready),
        .m_axi_vid_bresp(m_axi_vid_bresp),
        .m_axi_vid_bvalid(m_axi_vid_bvalid),
        .m_axi_vid_bready(m_axi_vid_bready),
        .m_axi_vid_araddr(m_axi_vid_araddr),
        .m_axi_vid_arlen(m_axi_vid_arlen),
        .m_axi_vid_arsize(m_axi_vid_arsize),
        .m_axi_vid_arburst(m_axi_vid_arburst),
        .m_axi_vid_arcache(m_axi_vid_arcache),
        .m_axi_vid_arprot(m_axi_vid_arprot),
        .m_axi_vid_arvalid(m_axi_vid_arvalid),
        .m_axi_vid_arready(m_axi_vid_arready),
        .m_axi_vid_rdata(m_axi_vid_rdata),
        .m_axi_vid_rresp(m_axi_vid_rresp),
        .m_axi_vid_rlast(m_axi_vid_rlast),
        .m_axi_vid_rvalid(m_axi_vid_rvalid),
        .m_axi_vid_rready(m_axi_vid_rready),
        .irq(irq),
        .vid_clk(vid_clk),
        .vid_hs_i(vid_hs_i),
        .vid_vs_i(vid_vs_i),
        .vid_de_i(vid_de_i),
        .vid_pixel_i(vid_pixel_i),
        .vid_hs_o(vid_hs_o),
        .vid_vs_o(vid_vs_o),
        .vid_de_o(vid_de_o),
        .vid_pixel_o(vid_pixel_o),
        .m_vid_clk(m_clk), .m_vid_ce(m_vid_ce), .m_vid_hs(m_vid_hs), .m_vid_vs(m_vid_vs),
        .m_vid_blank(m_vid_blank), .m_vid_rgb(m_vid_rgb),
        .m_clk(m_clk), .m_in_valid(m_in_valid), .m_in_data(m_in_data),
        .m_in_ready({mouse_ready, kbd_ready}), .m_out_valid({e9_valid, 1'b0}), .m_out_data({e9_data, 8'h00}),
        .m_out_ready(m_out_ready),
        .m_cd_valid(m_cd_valid), .m_cd_data(m_cd_data), .m_cd_take(m_cd_take),
        .m_blk_req(m_blk_req), .m_blk_write(m_blk_write), .m_blk_dev(m_blk_dev),
        .m_blk_count(m_blk_count), .m_blk_lba(m_blk_lba), .m_blk_done(m_blk_done),
        .m_blk_kind(m_blk_kind), .m_blk_ext(m_blk_ext), .m_blk_resp(m_blk_resp),
        .m_blk_err(m_blk_err), .m_blk_idle(m_blk_idle), .m_blk_addr(m_blk_addr),
        .m_blk_we(m_blk_we), .m_blk_wdata(m_blk_wdata), .m_blk_rdata(m_blk_rdata),
        .m_rst_o(m_rst), .m_cfg0(m_cfg0), .m_cfg1(m_cfg1), .m_cfg2(m_cfg2), .m_cfg3(m_cfg3), .m_cfg4(m_cfg4),
        .m_post(m_post),
        .m_ld_we(m_ld_we), .m_ld_font(m_ld_font), .m_ld_addr(m_ld_addr), .m_ld_data(m_ld_data),
        .m_peek_addr(m_peek_addr), .m_peek_data(m_peek_data),
        .m_mem_base(m_mem_base),
        .m_ddr_req(m_ddr_req), .m_ddr_we(m_ddr_we), .m_ddr_line(m_ddr_line),
        .m_ddr_wbe(m_ddr_wbe), .m_ddr_wdata(m_ddr_wdata), .m_ddr_done(m_ddr_done),
        .m_ddr_rdata(m_ddr_rdata),
        .m_axi_mem_awaddr(m_axi_mem_awaddr),
        .m_axi_mem_awlen(m_axi_mem_awlen),
        .m_axi_mem_awsize(m_axi_mem_awsize),
        .m_axi_mem_awburst(m_axi_mem_awburst),
        .m_axi_mem_awcache(m_axi_mem_awcache),
        .m_axi_mem_awprot(m_axi_mem_awprot),
        .m_axi_mem_awvalid(m_axi_mem_awvalid),
        .m_axi_mem_awready(m_axi_mem_awready),
        .m_axi_mem_wdata(m_axi_mem_wdata),
        .m_axi_mem_wstrb(m_axi_mem_wstrb),
        .m_axi_mem_wlast(m_axi_mem_wlast),
        .m_axi_mem_wvalid(m_axi_mem_wvalid),
        .m_axi_mem_wready(m_axi_mem_wready),
        .m_axi_mem_bresp(m_axi_mem_bresp),
        .m_axi_mem_bvalid(m_axi_mem_bvalid),
        .m_axi_mem_bready(m_axi_mem_bready),
        .m_axi_mem_araddr(m_axi_mem_araddr),
        .m_axi_mem_arlen(m_axi_mem_arlen),
        .m_axi_mem_arsize(m_axi_mem_arsize),
        .m_axi_mem_arburst(m_axi_mem_arburst),
        .m_axi_mem_arcache(m_axi_mem_arcache),
        .m_axi_mem_arprot(m_axi_mem_arprot),
        .m_axi_mem_arvalid(m_axi_mem_arvalid),
        .m_axi_mem_arready(m_axi_mem_arready),
        .m_axi_mem_rdata(m_axi_mem_rdata),
        .m_axi_mem_rresp(m_axi_mem_rresp),
        .m_axi_mem_rlast(m_axi_mem_rlast),
        .m_axi_mem_rvalid(m_axi_mem_rvalid),
        .m_axi_mem_rready(m_axi_mem_rready),
        .m_aud_valid(m_aud_valid), .m_aud_l(m_aud_l), .m_aud_r(m_aud_r),
        .aud_clk(aud_clk),
        .m_axis_aud_tdata(m_axis_aud_tdata), .m_axis_aud_tid(m_axis_aud_tid),
        .m_axis_aud_tvalid(m_axis_aud_tvalid), .m_axis_aud_tready(m_axis_aud_tready)
    );

    // PC_AT (make MACHINE=at): the AT with SPK286 and the VGA (docs/M4.md),
    // with EGA=1 an EGA instead
    // PC_386 (make MACHINE=386): the same board with z386 (docs/M5.md)
    // PC_486 (make MACHINE=486): with z486 (docs/M6.md)
    // PC_EXACT_CPU (make EXACT=1): the cycle-exact XT (docs/M2.md), its
    // microcode images added to the project by name; a plain CGA machine,
    // no Hercules (the MCL86 XT has both)
    // PC_EGA / PC_VGA (make EGA=1 / VGA=1): the EGA or the VGA in place of
    // the CGA (docs/M3.md)
`ifdef PC_EGA
    localparam HAS_EGA = 1;
`else
    localparam HAS_EGA = 0;
`endif
`ifdef PC_VGA
    localparam HAS_VGA = 1;
`else
    localparam HAS_VGA = 0;
`endif
`ifdef PC_AT
`ifdef PC_386
    // 640K, 1 MB extended in UltraRAM, more in DDR to FE0000 (BIOSes leave
    // the top 128K to the ROM); MACH_CFG0[31:16] sets how much of it the
    // machine has (pc-run --memory)
    at_machine #(.OSC_DIV(`PC_OSC_DIV), .CPU(386), .CPU_MHZ(16.0), .DDR_KB(14208)) machine (
`elsif PC_PCI
`ifdef PC_NO_P5
`define PC_CPU_P5 0
`else
`define PC_CPU_P5 1
`endif
    // The PCI board's memory bus: a Pentium board's (a 430HX with pipeline
    // burst L2), 66 MHz, 3-1-1-1; the PCI cards at 33 MHz as before
`define PC_PCI_BUS .LB_MHZ(66.6667), .LB_FIRST(3), .LB_NEXT(1), .LB_WRITE(1), \
                   .CARD_MHZ(33.0), .CARD_FIRST(3), .CARD_NEXT(2), .CARD_WRITE(2)
    // The PCI board (docs/M7.md): 64 MB, all above 1 MB in DDR (and the
    // shadow RAM after it), the S3 Trio64V+ on its PCI bus (PC_PCI_ET: the
    // ET4000 on its ISA bus instead)
`ifdef PC_PCI_ET
    at_machine #(.OSC_DIV(`PC_OSC_DIV), .CPU(486), .CPU_MHZ(16.0), .EXT_KB(0), .DDR_KB(64512), .ET4000(1),
                 .PCI(1), .P5(`PC_CPU_P5), `PC_PCI_BUS) machine (
`elsif PC_VOODOO
    // (PC_VOODOO: the Voodoo Graphics by the S3)
    at_machine #(.OSC_DIV(`PC_OSC_DIV), .CPU(486), .CPU_MHZ(16.0), .EXT_KB(0), .DDR_KB(64512), .S3(1), .S3_MB(`PC_S3_MB),
                 .PCI(1), .P5(`PC_CPU_P5), `PC_PCI_BUS, .VOODOO(1)) machine (
`else
    at_machine #(.OSC_DIV(`PC_OSC_DIV), .CPU(486), .CPU_MHZ(16.0), .EXT_KB(0), .DDR_KB(64512), .S3(1), .S3_MB(`PC_S3_MB),
                 .PCI(1), .P5(`PC_CPU_P5), `PC_PCI_BUS) machine (
`endif
`elsif PC_486
    // All its extended memory in DDR, the UltraRAM going to the ET4000's
    // 1 MB of video memory
    at_machine #(.OSC_DIV(`PC_OSC_DIV), .CPU(486), .CPU_MHZ(16.0), .EXT_KB(0), .DDR_KB(15232), .ET4000(1)) machine (
`else
    at_machine #(.OSC_DIV(`PC_OSC_DIV), .DDR_KB(14208), .EGA(HAS_EGA)) machine (
`endif
        .clk(m_clk), .rst(m_rst),
`ifdef PC_PCI
        .vd_clk(clk), .vd_base(m_mem_base),
        .m_axi_r_awid(m_axi_gr_awid), .m_axi_r_awaddr(m_axi_gr_awaddr), .m_axi_r_awlen(m_axi_gr_awlen),
        .m_axi_r_awsize(m_axi_gr_awsize), .m_axi_r_awburst(m_axi_gr_awburst), .m_axi_r_awlock(m_axi_gr_awlock),
        .m_axi_r_awcache(m_axi_gr_awcache), .m_axi_r_awprot(m_axi_gr_awprot), .m_axi_r_awqos(m_axi_gr_awqos),
        .m_axi_r_awvalid(m_axi_gr_awvalid), .m_axi_r_awready(m_axi_gr_awready), .m_axi_r_wdata(m_axi_gr_wdata),
        .m_axi_r_wstrb(m_axi_gr_wstrb), .m_axi_r_wlast(m_axi_gr_wlast), .m_axi_r_wvalid(m_axi_gr_wvalid),
        .m_axi_r_wready(m_axi_gr_wready), .m_axi_r_bid(m_axi_gr_bid), .m_axi_r_bresp(m_axi_gr_bresp),
        .m_axi_r_bvalid(m_axi_gr_bvalid), .m_axi_r_bready(m_axi_gr_bready), .m_axi_r_arid(m_axi_gr_arid),
        .m_axi_r_araddr(m_axi_gr_araddr), .m_axi_r_arlen(m_axi_gr_arlen), .m_axi_r_arsize(m_axi_gr_arsize),
        .m_axi_r_arburst(m_axi_gr_arburst), .m_axi_r_arlock(m_axi_gr_arlock), .m_axi_r_arcache(m_axi_gr_arcache),
        .m_axi_r_arprot(m_axi_gr_arprot), .m_axi_r_arqos(m_axi_gr_arqos), .m_axi_r_arvalid(m_axi_gr_arvalid),
        .m_axi_r_arready(m_axi_gr_arready), .m_axi_r_rid(m_axi_gr_rid), .m_axi_r_rdata(m_axi_gr_rdata),
        .m_axi_r_rresp(m_axi_gr_rresp), .m_axi_r_rlast(m_axi_gr_rlast), .m_axi_r_rvalid(m_axi_gr_rvalid),
        .m_axi_r_rready(m_axi_gr_rready),
        .m_axi_s_araddr(m_axi_gs_araddr), .m_axi_s_arlen(m_axi_gs_arlen), .m_axi_s_arsize(m_axi_gs_arsize),
        .m_axi_s_arburst(m_axi_gs_arburst), .m_axi_s_arcache(m_axi_gs_arcache), .m_axi_s_arprot(m_axi_gs_arprot),
        .m_axi_s_arvalid(m_axi_gs_arvalid), .m_axi_s_arready(m_axi_gs_arready), .m_axi_s_rdata(m_axi_gs_rdata),
        .m_axi_s_rlast(m_axi_gs_rlast), .m_axi_s_rvalid(m_axi_gs_rvalid), .m_axi_s_rready(m_axi_gs_rready),
`endif
        .ld_we(m_ld_we), .ld_font(m_ld_font), .ld_addr({4'h0, m_ld_addr}), .ld_data(m_ld_data),
        .peek_addr(m_peek_addr), .peek_data(m_peek_data),
        .sw1(m_cfg0[7:0]), .ext_kb(m_cfg0[31:16]),
        .kbd_valid(m_in_valid[0]), .kbd_data(m_in_data[7:0]), .kbd_ready(kbd_ready),
        .mouse_valid(m_in_valid[1]), .mouse_data(m_in_data[15:8]), .mouse_ready(mouse_ready), .mouse_ps2(m_cfg0[9]),
        .e9_valid(e9_valid), .e9_data(e9_data),
        .vid_ce(m_vid_ce), .vid_hs(m_vid_hs), .vid_vs(m_vid_vs), .vid_blank(m_vid_blank),
        .vid_rgb(m_vid_rgb),
        .fd_media0(m_cfg2), .fd_media1(m_cfg3), .ide_present(m_cfg4[3:0]), .net_rx(m_cfg4[8]), .vga_only(m_cfg4[9]),
        .m_blk_req(m_blk_req), .m_blk_write(m_blk_write), .m_blk_dev(m_blk_dev),
        .m_blk_count(m_blk_count), .m_blk_lba(m_blk_lba), .m_blk_done(m_blk_done),
        .m_blk_kind(m_blk_kind), .m_blk_ext(m_blk_ext), .m_blk_resp(m_blk_resp),
        .m_blk_err(m_blk_err), .m_blk_idle(m_blk_idle), .m_blk_addr(m_blk_addr),
        .m_blk_we(m_blk_we), .m_blk_wdata(m_blk_wdata), .m_blk_rdata(m_blk_rdata),
        .vm_go(vm_go), .vm_row(vm_row), .vm_be(vm_be), .vm_wd(vm_wd), .vm_room(vm_room),
        .vr_req(vr_req), .vr_row(vr_row), .vr_q(vr_q), .vr_done(vr_done),
        .sc_go(sc_go), .sc_cur(sc_cur), .sc_cur_line(sc_cur_line), .sc_line(sc_line),
        .sc_beats(sc_beats), .sc_bank(sc_bank), .sc_busy(sc_busy), .sc_over(sc_over),
        .sc_wr(sc_wr), .sc_a(sc_a), .sc_cur_wr(sc_cur_wr), .sc_d(sc_d),
        .ddr_req(m_ddr_req), .ddr_we(m_ddr_we), .ddr_line(m_ddr_line), .ddr_wbe(m_ddr_wbe),
        .ddr_wdata(m_ddr_wdata), .ddr_done(m_ddr_done), .ddr_rdata(m_ddr_rdata),
        .speaker(), .aud_valid(m_aud_valid), .aud_l(m_aud_l), .aud_r(m_aud_r),
        .cd_valid(m_cd_valid), .cd_data(m_cd_data), .cd_take(m_cd_take),
        .post_code(m_post), .halted(),
        .dbg_cyc(), .dbg_status(), .dbg_addr(), .dbg_data(), .dbg_bhe_n()
    );
`else
    // (no memory in DDR, nothing to peek, block requests only; no CD audio)
    assign m_cd_take = 0;
    assign m_peek_data = 32'hff;
    assign m_blk_kind = 0;
    assign m_blk_ext = 0;
    assign m_ddr_req = 0;
    assign m_ddr_we = 0;
    assign m_ddr_line = 0;
    assign m_ddr_wbe = 0;
    assign m_ddr_wdata = 0;
`ifdef PC_EXACT_CPU
    xt_machine #(.OSC_DIV(4), .EXACT_CPU(1), .UCODE_DIR(""), .HAS_MDA(0), .HAS_EGA(HAS_EGA),
                 .HAS_VGA(HAS_VGA)) machine (
`else
    xt_machine #(.OSC_DIV(4), .HAS_EGA(HAS_EGA), .HAS_VGA(HAS_VGA)) machine (
`endif
        .clk(m_clk), .rst(m_rst),
        .ld_we(m_ld_we), .ld_font(m_ld_font), .ld_addr(m_ld_addr), .ld_data(m_ld_data),
        .sw1(m_cfg0[7:0]), .composite(m_cfg0[8]),
        .kbd_valid(m_in_valid[0]), .kbd_data(m_in_data[7:0]), .kbd_ready(kbd_ready),
        .mouse_valid(m_in_valid[1]), .mouse_data(m_in_data[15:8]), .mouse_ready(mouse_ready),
        .e9_valid(e9_valid), .e9_data(e9_data),
        .vid_ce(m_vid_ce), .vid_hs(m_vid_hs), .vid_vs(m_vid_vs), .vid_blank(m_vid_blank),
        .vid_rgb(m_vid_rgb),
        .hd_sectors(m_cfg1[27:0]), .fd_media0(m_cfg2), .fd_media1(m_cfg3),
        .m_blk_req(m_blk_req), .m_blk_write(m_blk_write), .m_blk_dev(m_blk_dev),
        .m_blk_count(m_blk_count), .m_blk_lba(m_blk_lba), .m_blk_done(m_blk_done),
        .m_blk_err(m_blk_err), .m_blk_idle(m_blk_idle), .m_blk_addr(m_blk_addr),
        .m_blk_we(m_blk_we), .m_blk_wdata(m_blk_wdata), .m_blk_rdata(m_blk_rdata),
        .speaker(), .aud_valid(m_aud_valid), .aud_l(m_aud_l), .aud_r(m_aud_r),
        .post_code(m_post),
        .dbg_cyc(), .dbg_type(), .dbg_addr(), .dbg_data(), .dbg_dma(), .dbg_cpu_ce(), .dbg_cpu(), .dbg_fdc(), .dbg_cga(), .dbg_cga2(), .dbg_crtc()
    );
`endif
endmodule
