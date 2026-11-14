// Platform shell: everything between the PS and an emulated machine.
//   - registers (shell_regs) on M_AXI_HPM0_LPD at 0x8002_0000
//   - virtual monitor: captures the machine's raster into DDR over
//     S_AXI_HP1_FPD and scans it out, scaled, into the DP live video stream
//   - two byte channels between Linux and machine devices (keyboard, mouse)
//   - a disk mailbox through which Linux serves sectors of image files to
//     the machine's disk controllers
//   - machine control: reset, configuration words, a load port for ROMs
//   - audio: the machine's 48 kHz samples to the DP live audio input
//   - a test card that stands in for the machine's video card; with it off
//     (CTRL bit 2), the raster comes from the machine (m_vid_*, in the
//     video card's own clock domain)
//
// Verilog-2001 top level so it can be a block design module reference; the
// logic is in the SystemVerilog modules below it.
module pc_shell (
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi:m_axi_vid, ASSOCIATED_RESET resetn" *)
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
    input  wire         m_vid_clk,
    input  wire         m_vid_ce,
    input  wire         m_vid_hs,
    input  wire         m_vid_vs,
    input  wire         m_vid_blank,
    input  wire  [23:0] m_vid_rgb,

    // Byte channels to the machine's devices, in the machine's clock domain
    // (channel 0: keyboard, 1: mouse)
    input  wire         m_clk,
    output wire   [1:0] m_in_valid,
    output wire  [15:0] m_in_data,      // {channel 1, channel 0}
    input  wire   [1:0] m_in_ready,
    input  wire   [1:0] m_out_valid,
    input  wire  [15:0] m_out_data,
    output wire   [1:0] m_out_ready,

    // CD audio samples (CD_PCM) for the machine's sound card, m_clk domain:
    // {left, right} while m_cd_valid, m_cd_take takes one (m_cd_data follows
    // a clock later: a block RAM's read)
    output wire         m_cd_valid,
    output wire  [31:0] m_cd_data,
    input  wire         m_cd_take,

    // Disk mailbox, machine side (m_clk domain), see blk_mailbox
    input  wire         m_blk_req,
    input  wire         m_blk_write,
    input  wire   [1:0] m_blk_dev,
    input  wire   [3:0] m_blk_count,
    input  wire  [31:0] m_blk_lba,
    input  wire         m_blk_kind,
    input  wire  [63:0] m_blk_ext,
    output wire         m_blk_done,
    output wire         m_blk_err,
    output wire  [95:0] m_blk_resp,
    output wire         m_blk_idle,
    input  wire  [11:0] m_blk_addr,
    input  wire         m_blk_we,
    input  wire   [7:0] m_blk_wdata,
    output wire   [7:0] m_blk_rdata,

    // Machine control (m_clk domain): m_rst holds the machine in reset;
    // m_cfg0/1 are quasi-static configuration words; the load port writes
    // ROM and RAM bytes (while the machine is in reset) or display settings
    // such as fonts (any time)
    output wire         m_rst_o,
    output wire  [31:0] m_cfg0,
    output wire  [31:0] m_cfg1,
    output wire  [31:0] m_cfg2,
    output wire  [31:0] m_cfg3,
    output wire  [31:0] m_cfg4,
    input  wire   [7:0] m_post,
    output wire         m_ld_we,
    output wire         m_ld_font,
    output wire  [19:0] m_ld_addr,
    output wire   [7:0] m_ld_data,
    // Machine state the host reads (MACH_PEEK_*)
    output wire  [15:0] m_peek_addr,
    input  wire  [31:0] m_peek_data,
    output wire  [39:0] m_mem_base,     // guest RAM's base (the Voodoo's after it)

    // Guest RAM in DDR (m_clk domain): the machine's 16-byte lines (see
    // rtl/mem/ddr_port.sv) and their AXI master (to a PS HP port, in m_clk),
    // in the window at MEM_BASE
    input  wire         m_ddr_req,
    input  wire         m_ddr_we,
    input  wire  [25:4] m_ddr_line,
    input  wire  [15:0] m_ddr_wbe,
    input  wire [127:0] m_ddr_wdata,
    output wire         m_ddr_done,
    output wire [127:0] m_ddr_rdata,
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

    // Machine audio (m_clk domain): one stereo sample per pulse, 48 kHz
    input  wire         m_aud_valid,
    input  wire  [15:0] m_aud_l,
    input  wire  [15:0] m_aud_r,

    // DP live audio (S_AXIS_AUDIO of the PS), in the aud_clk domain: 24.576
    // MHz, which is also the DP audio clock (512 x 48 kHz)
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aud_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF m_axis_aud" *)
    input  wire         aud_clk,
    output wire  [31:0] m_axis_aud_tdata,
    output wire         m_axis_aud_tid,
    output wire         m_axis_aud_tvalid,
    input  wire         m_axis_aud_tready,

    // Interrupt to the PS: a disk request, a byte from the machine
    // (shell_regs IRQ_ENABLE)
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
    wire rst = !resetn;

    wire        cap_en, scan_en, tc_en;
    wire [39:0] fb_base;
    wire [11:0] out_x0, out_w;
    wire  [1:0] out_filter;
    wire [10:0] out_y0, out_h;
    wire [31:0] tc_dot;
    wire [11:0] tc_h_total, tc_h_active, tc_h_blank_start, tc_h_blank_end;
    wire [11:0] tc_h_sync_start, tc_h_sync_end;
    wire [10:0] tc_v_total, tc_v_active, tc_v_blank_start, tc_v_blank_end;
    wire [10:0] tc_v_sync_start, tc_v_sync_end;
    wire        tc_hs_neg, tc_vs_neg;
    wire [23:0] tc_border;

    wire        pub_toggle, pub_valid;
    wire  [1:0] pub_buf;
    wire [11:0] pub_w;
    wire [10:0] pub_h;
    wire        rd_toggle;
    wire  [1:0] rd_buf;
    wire        hs_pol, vs_pol;
    wire [11:0] m_htotal, m_hstart;
    wire [10:0] m_vtotal, m_vstart;
    wire [15:0] m_line_period;
    wire [23:0] m_frame_period;
    wire [31:0] m_frames, m_overruns, out_frames, out_underruns;

    wire        t_ce, t_hs, t_vs, t_blank;
    wire [23:0] t_rgb;

    wire  [1:0] chan_in_push, chan_out_pop, chan_out_valid;
    wire  [7:0] chan_in_data;
    wire [15:0] chan_in_free, chan_out_data;
    wire        cd_push;
    wire [31:0] cd_sample;
    wire [10:0] cd_count;
    wire [11:0] cd_room = 12'd1024 - {1'b0, cd_count};

    wire        mach_run, ld_push, ld_full;
    wire [31:0] mach_cfg0, mach_cfg1, mach_cfg2, mach_cfg3, mach_cfg4;
    wire [39:0] mem_base;
    wire [15:0] mach_peek_addr;
    wire [31:0] mach_peek_data;
    wire [20:0] ld_word;
    wire  [7:0] ld_byte, mach_post;

    wire        blk_pending, blk_write, blk_ack, blk_err, blk_we;
    wire  [1:0] blk_dev;
    wire  [3:0] blk_count;
    wire [31:0] blk_lba, blk_wdata, blk_rdata;
    wire        blk_kind;
    wire [63:0] blk_ext;
    wire [95:0] blk_resp;
    wire  [9:0] blk_addr;
    wire        x_ce, x_hs, x_vs, x_blank, x_overflow;
    wire [31:0] x_checked, x_bad;      // frames compared across the crossing, and differing
    wire [23:0] x_rgb;

    shell_regs regs (
        .clk(clk), .rst(rst),
        .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready), .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready), .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready), .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .cap_en(cap_en), .scan_en(scan_en), .tc_en(tc_en), .fb_base(fb_base),
        .mem_base(mem_base),
        .mach_peek_addr(mach_peek_addr), .mach_peek_data(mach_peek_data),
        .out_x0(out_x0), .out_w(out_w), .out_y0(out_y0), .out_h(out_h), .out_filter(out_filter),
        .tc_dot(tc_dot),
        .tc_h_total(tc_h_total), .tc_h_active(tc_h_active),
        .tc_h_blank_start(tc_h_blank_start), .tc_h_blank_end(tc_h_blank_end),
        .tc_h_sync_start(tc_h_sync_start), .tc_h_sync_end(tc_h_sync_end),
        .tc_v_total(tc_v_total), .tc_v_active(tc_v_active),
        .tc_v_blank_start(tc_v_blank_start), .tc_v_blank_end(tc_v_blank_end),
        .tc_v_sync_start(tc_v_sync_start), .tc_v_sync_end(tc_v_sync_end),
        .tc_hs_neg(tc_hs_neg), .tc_vs_neg(tc_vs_neg), .tc_border(tc_border),
        .sig_valid(pub_valid), .hs_pol(hs_pol), .vs_pol(vs_pol), .cap_buf(pub_buf),
        .raster_overflow(x_overflow), .raster_checked(x_checked), .raster_bad(x_bad),
        .cap_w(pub_w), .cap_h(pub_h),
        .m_htotal(m_htotal), .m_hstart(m_hstart), .m_vtotal(m_vtotal), .m_vstart(m_vstart),
        .m_line_period(m_line_period), .m_frame_period(m_frame_period),
        .m_frames(m_frames), .m_overruns(m_overruns),
        .out_frames(out_frames), .out_underruns(out_underruns),
        .chan_in_push(chan_in_push), .chan_in_data(chan_in_data), .chan_in_free(chan_in_free),
        .chan_out_pop(chan_out_pop), .chan_out_valid(chan_out_valid), .chan_out_data(chan_out_data),
        .cd_push(cd_push), .cd_sample(cd_sample), .cd_room(cd_room),
        .blk_pending(blk_pending), .blk_write(blk_write), .blk_dev(blk_dev),
        .blk_count(blk_count), .blk_lba(blk_lba), .blk_kind(blk_kind), .blk_ext(blk_ext),
        .blk_resp(blk_resp), .blk_ack(blk_ack), .blk_err(blk_err),
        .blk_addr(blk_addr), .blk_we(blk_we), .blk_wdata(blk_wdata), .blk_rdata(blk_rdata),
        .mach_run(mach_run), .mach_cfg0(mach_cfg0), .mach_cfg1(mach_cfg1),
        .mach_cfg2(mach_cfg2), .mach_cfg3(mach_cfg3), .mach_cfg4(mach_cfg4),
        .mach_post(mach_post),
        .ld_push(ld_push), .ld_word(ld_word), .ld_byte(ld_byte), .ld_full(ld_full),
        .irq(irq),
        .vid_axi({m_axi_vid_awvalid, m_axi_vid_awready, m_axi_vid_wvalid, m_axi_vid_wready,
                  m_axi_vid_bvalid, m_axi_vid_bready, m_axi_vid_arvalid, m_axi_vid_arready,
                  m_axi_vid_rvalid, m_axi_vid_rready})
    );

    // Machine control into the machine's clock domain
    wire m_run;
    cdc_sync run_sync (.clk(m_clk), .d(mach_run && !rst), .q(m_run));
    assign m_rst_o = !m_run;
    cdc_sync #(.W(160)) cfg_sync (.clk(m_clk), .d({mach_cfg4, mach_cfg3, mach_cfg2, mach_cfg1, mach_cfg0}),
                                  .q({m_cfg4, m_cfg3, m_cfg2, m_cfg1, m_cfg0}));
    cdc_sync #(.W(8)) post_sync (.clk(clk), .d(m_post), .q(mach_post));
    // (quasi-static both ways: software waits before reading the byte)
    cdc_sync #(.W(16)) peek_a_sync (.clk(m_clk), .d(mach_peek_addr), .q(m_peek_addr));
    cdc_sync #(.W(32)) peek_d_sync (.clk(clk), .d(m_peek_data), .q(mach_peek_data));

    // Guest RAM in DDR. The port is reset with the shell, not the machine
    // (an AXI transaction is never cut short); the machine's reset only
    // makes it forget the line it keeps.
    wire        m_srst;
    cdc_sync srst_sync (.clk(m_clk), .d(rst), .q(m_srst));
    cdc_sync #(.W(40)) mem_sync (.clk(m_clk), .d(mem_base), .q(m_mem_base));
    ddr_port ddr (
        .clk(m_clk), .rst(m_srst), .base(m_mem_base), .flush(m_rst_o),
        .req(m_ddr_req), .we(m_ddr_we), .line(m_ddr_line), .wbe(m_ddr_wbe),
        .wdata(m_ddr_wdata), .done(m_ddr_done), .rdata(m_ddr_rdata),
        .m_axi_awaddr(m_axi_mem_awaddr), .m_axi_awlen(m_axi_mem_awlen),
        .m_axi_awsize(m_axi_mem_awsize), .m_axi_awburst(m_axi_mem_awburst),
        .m_axi_awcache(m_axi_mem_awcache), .m_axi_awprot(m_axi_mem_awprot),
        .m_axi_awvalid(m_axi_mem_awvalid), .m_axi_awready(m_axi_mem_awready),
        .m_axi_wdata(m_axi_mem_wdata), .m_axi_wstrb(m_axi_mem_wstrb),
        .m_axi_wlast(m_axi_mem_wlast), .m_axi_wvalid(m_axi_mem_wvalid),
        .m_axi_wready(m_axi_mem_wready), .m_axi_bresp(m_axi_mem_bresp),
        .m_axi_bvalid(m_axi_mem_bvalid), .m_axi_bready(m_axi_mem_bready),
        .m_axi_araddr(m_axi_mem_araddr), .m_axi_arlen(m_axi_mem_arlen),
        .m_axi_arsize(m_axi_mem_arsize), .m_axi_arburst(m_axi_mem_arburst),
        .m_axi_arcache(m_axi_mem_arcache), .m_axi_arprot(m_axi_mem_arprot),
        .m_axi_arvalid(m_axi_mem_arvalid), .m_axi_arready(m_axi_mem_arready),
        .m_axi_rdata(m_axi_mem_rdata), .m_axi_rresp(m_axi_mem_rresp),
        .m_axi_rlast(m_axi_mem_rlast), .m_axi_rvalid(m_axi_mem_rvalid),
        .m_axi_rready(m_axi_mem_rready)
    );

    wire        ld_empty;
    wire [28:0] ld_q;
    async_fifo #(.W(29), .DEPTH_LOG2(4)) ld_fifo (
        .wr_clk(clk), .wr_rst(rst), .wr_en(ld_push), .wr_data({ld_word, ld_byte}),
        .wr_full(ld_full), .wr_count(),
        .rd_clk(m_clk), .rd_rst(1'b0), .rd_en(!ld_empty), .rd_data(ld_q), .rd_empty(ld_empty)
    );
    assign m_ld_we = !ld_empty;

    // Audio samples into the audio clock, then out as IEC60958 subframes
    wire        aud_empty, aud_take, aud_rst;
    wire [31:0] aud_q;
    cdc_sync #(.W(1), .INIT(1'b1)) aud_rst_sync (.clk(aud_clk), .d(rst), .q(aud_rst));
    async_fifo #(.W(32), .DEPTH_LOG2(4)) aud_fifo (
        .wr_clk(m_clk), .wr_rst(1'b0), .wr_en(m_aud_valid), .wr_data({m_aud_l, m_aud_r}),
        .wr_full(), .wr_count(),
        .rd_clk(aud_clk), .rd_rst(aud_rst), .rd_en(aud_take), .rd_data(aud_q), .rd_empty(aud_empty)
    );
    dp_audio_out dp_aud (
        .clk(aud_clk), .rst(aud_rst),
        .in_valid(!aud_empty), .in_l(aud_q[31:16]), .in_r(aud_q[15:0]), .in_take(aud_take),
        .m_axis_tdata(m_axis_aud_tdata), .m_axis_tid(m_axis_aud_tid),
        .m_axis_tvalid(m_axis_aud_tvalid), .m_axis_tready(m_axis_aud_tready)
    );
    assign {m_ld_font, m_ld_addr, m_ld_data} = ld_q;

    // Byte channels; the machine side is held in reset with the shell
    wire m_rst;
    cdc_sync #(.W(1), .INIT(1'b1)) m_rst_sync (.clk(m_clk), .d(rst), .q(m_rst));

    // CD audio: 1024 samples (23 ms at 44.1 kHz) in one block RAM; pc-run
    // keeps it filled, the machine takes a sample every 1/44100 s
    wire cd_empty;
    async_fifo #(.W(32), .DEPTH_LOG2(10), .SYNC_READ(1)) cd_fifo (
        .wr_clk(clk), .wr_rst(rst), .wr_en(cd_push), .wr_data(cd_sample),
        .wr_full(), .wr_count(cd_count),
        .rd_clk(m_clk), .rd_rst(m_rst), .rd_en(m_cd_take), .rd_data(m_cd_data), .rd_empty(cd_empty)
    );
    assign m_cd_valid = !cd_empty;

    blk_mailbox blk (
        .clk(clk), .rst(rst),
        .pending(blk_pending), .req_write(blk_write), .req_dev(blk_dev),
        .req_count(blk_count), .req_lba(blk_lba), .req_kind(blk_kind), .req_ext(blk_ext),
        .ack(blk_ack), .ack_err(blk_err), .resp(blk_resp),
        .h_addr(blk_addr), .h_we(blk_we), .h_wdata(blk_wdata), .h_rdata(blk_rdata),
        .m_clk(m_clk), .m_rst(m_rst),
        .m_req(m_blk_req), .m_write(m_blk_write), .m_dev(m_blk_dev),
        .m_count(m_blk_count), .m_lba(m_blk_lba), .m_kind(m_blk_kind), .m_ext(m_blk_ext),
        .m_done(m_blk_done), .m_err(m_blk_err), .m_resp(m_blk_resp), .m_idle(m_blk_idle),
        .m_addr(m_blk_addr), .m_we(m_blk_we), .m_wdata(m_blk_wdata), .m_rdata(m_blk_rdata)
    );

    genvar ch;
    generate
        for (ch = 0; ch < 2; ch = ch + 1) begin : chan
            wire [4:0] free;
            host_chan #(.DEPTH_LOG2(4)) hc (
                .clk(clk), .rst(rst),
                .in_push(chan_in_push[ch]), .in_data(chan_in_data), .in_free(free),
                .out_pop(chan_out_pop[ch]), .out_valid(chan_out_valid[ch]),
                .out_data(chan_out_data[8*ch +: 8]),
                .m_clk(m_clk), .m_rst(m_rst),
                .m_in_valid(m_in_valid[ch]), .m_in_data(m_in_data[8*ch +: 8]),
                .m_in_ready(m_in_ready[ch]),
                .m_out_valid(m_out_valid[ch]), .m_out_data(m_out_data[8*ch +: 8]),
                .m_out_ready(m_out_ready[ch])
            );
            assign chan_in_free[8*ch +: 8] = {3'd0, free};
        end
    endgenerate

    // Raster source: test card or machine

    raster_cdc mcdc (
        .src_clk(m_vid_clk), .src_ce(m_vid_ce), .src_hs(m_vid_hs), .src_vs(m_vid_vs),
        .src_blank(m_vid_blank), .src_rgb(m_vid_rgb),
        .clk(clk), .rst(rst || tc_en),
        .ce(x_ce), .hs(x_hs), .vs(x_vs), .blank(x_blank), .rgb(x_rgb),
        .overflow(x_overflow),
        .frames_checked(x_checked), .frames_bad(x_bad)
    );

    wire        r_ce    = tc_en ? t_ce    : x_ce;
    wire        r_hs    = tc_en ? t_hs    : x_hs;
    wire        r_vs    = tc_en ? t_vs    : x_vs;
    wire        r_blank = tc_en ? t_blank : x_blank;
    wire [23:0] r_rgb   = tc_en ? t_rgb   : x_rgb;

    testcard tc (
        .clk(clk), .rst(rst), .enable(tc_en),
        .dot_inc(tc_dot),
        .h_total(tc_h_total), .h_active(tc_h_active),
        .h_blank_start(tc_h_blank_start), .h_blank_end(tc_h_blank_end),
        .h_sync_start(tc_h_sync_start), .h_sync_end(tc_h_sync_end),
        .v_total(tc_v_total), .v_active(tc_v_active),
        .v_blank_start(tc_v_blank_start), .v_blank_end(tc_v_blank_end),
        .v_sync_start(tc_v_sync_start), .v_sync_end(tc_v_sync_end),
        .hs_neg(tc_hs_neg), .vs_neg(tc_vs_neg), .border(tc_border), .interlace(1'b0),
        .ce(t_ce), .hs(t_hs), .vs(t_vs), .blank(t_blank), .rgb(t_rgb)
    );

    vmon_capture cap (
        .clk(clk), .rst(rst), .enable(cap_en), .fb_base(fb_base),
        .ce(r_ce), .hs(r_hs), .vs(r_vs), .blank(r_blank), .rgb(r_rgb),
        .pub_toggle(pub_toggle), .pub_valid(pub_valid), .pub_buf(pub_buf),
        .pub_w(pub_w), .pub_h(pub_h),
        .rd_toggle(rd_toggle), .rd_buf(rd_buf),
        .hs_pol(hs_pol), .vs_pol(vs_pol),
        .m_htotal(m_htotal), .m_vtotal(m_vtotal), .m_hstart(m_hstart), .m_vstart(m_vstart),
        .m_line_period(m_line_period), .m_frame_period(m_frame_period),
        .m_frames(m_frames), .m_overruns(m_overruns),
        .m_axi_awaddr(m_axi_vid_awaddr), .m_axi_awlen(m_axi_vid_awlen),
        .m_axi_awvalid(m_axi_vid_awvalid), .m_axi_awready(m_axi_vid_awready),
        .m_axi_wdata(m_axi_vid_wdata), .m_axi_wlast(m_axi_vid_wlast),
        .m_axi_wvalid(m_axi_vid_wvalid), .m_axi_wready(m_axi_vid_wready),
        .m_axi_bvalid(m_axi_vid_bvalid), .m_axi_bready(m_axi_vid_bready)
    );

    vmon_scanout scan (
        .clk(clk), .rst(rst), .fb_base(fb_base), .m_late(out_underruns),
        .pub_toggle(pub_toggle), .pub_valid(pub_valid), .pub_buf(pub_buf),
        .pub_w(pub_w), .pub_h(pub_h),
        .rd_toggle(rd_toggle), .rd_buf(rd_buf),
        .m_axi_araddr(m_axi_vid_araddr), .m_axi_arlen(m_axi_vid_arlen),
        .m_axi_arvalid(m_axi_vid_arvalid), .m_axi_arready(m_axi_vid_arready),
        .m_axi_rdata(m_axi_vid_rdata), .m_axi_rvalid(m_axi_vid_rvalid),
        .m_axi_rready(m_axi_vid_rready),
        .vclk(vid_clk), .enable(scan_en), .filter(out_filter),
        .out_x0(out_x0), .out_w(out_w), .out_y0(out_y0), .out_h(out_h),
        .v_frames(out_frames),
        .hs_i(vid_hs_i), .vs_i(vid_vs_i), .de_i(vid_de_i), .pix_i(vid_pixel_i),
        .hs_o(vid_hs_o), .vs_o(vid_vs_o), .de_o(vid_de_o), .pix_o(vid_pixel_o)
    );

    // Fixed AXI attributes: 16-byte beats, incrementing bursts, normal
    // non-cacheable bufferable memory
    assign m_axi_vid_awsize  = 3'b100;
    assign m_axi_vid_awburst = 2'b01;
    assign m_axi_vid_awcache = 4'b0011;
    assign m_axi_vid_awprot  = 3'b000;
    assign m_axi_vid_wstrb   = 16'hffff;
    assign m_axi_vid_arsize  = 3'b100;
    assign m_axi_vid_arburst = 2'b01;
    assign m_axi_vid_arcache = 4'b0011;
    assign m_axi_vid_arprot  = 3'b000;
endmodule
