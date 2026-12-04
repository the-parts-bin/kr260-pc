// The 3dfx Voodoo Graphics (SST-1) as a PCI card (docs/M7.md): zSST's portable
// device (cache/zsst, Apache-2.0), with the memory bridge of z486 XL
// (cache/z486_xl, Apache-2.0), its PCI function, and a scanout. Next to the S3
// as the real card sat next to a VGA: while video_active its picture replaces
// the VGA's (the card's pass-through).
//
// Configuration space: 121A:0001 revision 2, class 040000h; BAR0 16 MB of
// prefetchable memory; 40h initEnable (bit 0 the init registers' writes, bit 2
// their remap).
//
// Memory: mem_base on, the frame buffer's 8 MB, then the textures' 8 MB, by
// m_axi_r (rendering). The scanout reads by m_axi_s, a port of its own.
//
// The scanout: a raster of its own at a dot every two clocks, videoDimensions
// wide and high with fixed blanking (the capture is a multisync monitor; the
// registers' sync widths and the DAC's PLL are not looked at), lines read
// from the front buffer one ahead into two line buffers, through zSST's gamma
// CLUT. 640 x 480 runs at 119 Hz.
//
// Clocks: the bus and configuration space on the machine's clk, all else on
// gclk (100 MHz, the real chip's was 50): the CPU's cycles cross in an
// asynchronous FIFO, a write done once it is in there, a read when answered;
// the raster crosses back in another.
`default_nettype none

module voodoo_card (
    input  wire         clk,
    input  wire         rst,
    input  wire         gclk,

    // Configuration (the chipset's slot)
    input  wire         cfg_wr,
    input  wire   [7:0] cfg_a,
    input  wire   [7:0] cfg_wdata,
    output logic  [7:0] cfg_q,
    // The TMU's LOD from the texel gradient (1), or MAME's from the S/W
    // gradient (0): sst1_tmu_front_staged
    input  wire         exact_lod,

    // The bus: mem_hit its decode of mem_addr; req until done, a doubleword
    input  wire  [31:0] mem_addr,
    input  wire         is_mem,
    output logic        mem_hit,
    input  wire         req,
    input  wire         we,
    input  wire   [3:0] be,
    input  wire  [31:0] wdata,
    output logic        done,
    output logic [31:0] rdata,

    input  wire  [39:0] mem_base,

    // The raster, and whether it is on
    output logic        video_active,
    output logic        ce,
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb,

    // Rendering's memory
    output logic  [3:0] m_axi_r_awid,
    output logic [39:0] m_axi_r_awaddr,
    output logic  [7:0] m_axi_r_awlen,
    output logic  [2:0] m_axi_r_awsize,
    output logic  [1:0] m_axi_r_awburst,
    output logic        m_axi_r_awlock,
    output logic  [3:0] m_axi_r_awcache,
    output logic  [2:0] m_axi_r_awprot,
    output logic  [3:0] m_axi_r_awqos,
    output logic        m_axi_r_awvalid,
    input  wire         m_axi_r_awready,
    output logic [127:0] m_axi_r_wdata,
    output logic [15:0] m_axi_r_wstrb,
    output logic        m_axi_r_wlast,
    output logic        m_axi_r_wvalid,
    input  wire         m_axi_r_wready,
    input  wire   [3:0] m_axi_r_bid,
    input  wire   [1:0] m_axi_r_bresp,
    input  wire         m_axi_r_bvalid,
    output logic        m_axi_r_bready,
    output logic  [3:0] m_axi_r_arid,
    output logic [39:0] m_axi_r_araddr,
    output logic  [7:0] m_axi_r_arlen,
    output logic  [2:0] m_axi_r_arsize,
    output logic  [1:0] m_axi_r_arburst,
    output logic        m_axi_r_arlock,
    output logic  [3:0] m_axi_r_arcache,
    output logic  [2:0] m_axi_r_arprot,
    output logic  [3:0] m_axi_r_arqos,
    output logic        m_axi_r_arvalid,
    input  wire         m_axi_r_arready,
    input  wire   [3:0] m_axi_r_rid,
    input  wire [127:0] m_axi_r_rdata,
    input  wire   [1:0] m_axi_r_rresp,
    input  wire         m_axi_r_rlast,
    input  wire         m_axi_r_rvalid,
    output logic        m_axi_r_rready,

    // The scanout's memory (reads only)
    output logic [39:0] m_axi_s_araddr,
    output logic  [7:0] m_axi_s_arlen,
    output logic  [2:0] m_axi_s_arsize,
    output logic  [1:0] m_axi_s_arburst,
    output logic  [3:0] m_axi_s_arcache,
    output logic  [2:0] m_axi_s_arprot,
    output logic        m_axi_s_arvalid,
    input  wire         m_axi_s_arready,
    input  wire [127:0] m_axi_s_rdata,
    input  wire         m_axi_s_rlast,
    input  wire         m_axi_s_rvalid,
    output logic        m_axi_s_rready,

    // Debug: by index (the machine's peek): 0-3 the status bits, the
    // accepted writes and reads, the frames
    input  wire   [3:0] dbg_a,
    output logic  [7:0] dbg_q,

    // The counters (the machine's peek address): 300h-34Fh zSST's, as of the
    // last snapshot, a read of 380h taking one and of 381h clearing them;
    // 37Eh the clocks the bus has waited for the card, 37Fh all clocks
    input  wire  [15:0] perf_a,
    output logic [31:0] perf_q
);
    import sst1_pkg::*;

    localparam logic [39:0] FBI_OFFSET = 40'h0400_0000;     // after the guest's 64 MB
    localparam logic [23:0] FBI_SIZE = 24'h80_0000;
    localparam logic [39:0] TMU_OFFSET = 40'h0480_0000;
    localparam logic [23:0] TMU_SIZE = 24'h80_0000;

    // ---------------------------------------------------------------------
    // Configuration space

    logic  [7:0] cmd;
    logic  [7:0] bar;                   // BAR0's top byte
    logic  [7:0] int_line;
    logic [31:0] init_enable;

    always_comb
        case (cfg_a)
        8'h00: cfg_q = 8'h1a;
        8'h01: cfg_q = 8'h12;
        8'h02: cfg_q = 8'h01;
        8'h03: cfg_q = 8'h00;
        8'h04: cfg_q = cmd;
        8'h07: cfg_q = 8'h02;           // medium DEVSEL timing
        8'h08: cfg_q = 8'h02;
        8'h0b: cfg_q = 8'h04;           // multimedia, video
        8'h10: cfg_q = 8'h08;           // BAR0: prefetchable memory
        8'h13: cfg_q = bar;
        8'h3c: cfg_q = int_line;
        8'h40: cfg_q = init_enable[7:0];
        8'h41: cfg_q = init_enable[15:8];
        8'h42: cfg_q = init_enable[23:16];
        8'h43: cfg_q = init_enable[31:24];
        default: cfg_q = 8'h00;
        endcase

    always_ff @(posedge clk)
        if (rst) begin
            cmd <= 0;
            bar <= 0;
            int_line <= 0;
            init_enable <= 0;
        end else if (cfg_wr)
            case (cfg_a)
            8'h04: cmd <= cfg_wdata & 8'h06;
            8'h13: bar <= cfg_wdata;
            8'h3c: int_line <= cfg_wdata;
            8'h40: init_enable[7:0] <= cfg_wdata;
            8'h41: init_enable[15:8] <= cfg_wdata;
            8'h42: init_enable[23:16] <= cfg_wdata;
            8'h43: init_enable[31:24] <= cfg_wdata;
            default: ;
            endcase

    assign mem_hit = is_mem && cmd[1] && bar != 0 && mem_addr[31:24] == bar;

    // ---------------------------------------------------------------------
    // Resets: the bridge's only at power on (the machine's reset must not
    // cut AXI transactions short: zsst_reset_guard keeps the device down
    // until they have drained)

    logic [3:0] por = 0;
    wire        aresetn = &por;
    always_ff @(posedge gclk)
        if (!aresetn)
            por <= por + 1'b1;
    logic [3:0] por_m = 0;
    wire        m_ready = &por_m;
    always_ff @(posedge clk)
        if (!m_ready)
            por_m <= por_m + 1'b1;

    // The machine's to the card's clock (each set long before it matters)
    logic        g_rst, g_mem_on;
    logic [31:0] g_init;
    logic [39:0] g_base;
    logic [15:0] g_perf_a;
    cdc_sync #(.W(1), .INIT(1'b1)) rst_sync (.clk(gclk), .d(rst), .q(g_rst));
    cdc_sync #(.W(1)) mem_sync (.clk(gclk), .d(cmd[1]), .q(g_mem_on));
    cdc_sync #(.W(32)) init_sync (.clk(gclk), .d(init_enable), .q(g_init));
    cdc_sync #(.W(40)) base_sync (.clk(gclk), .d(mem_base), .q(g_base));
    cdc_sync #(.W(16)) perf_sync (.clk(gclk), .d(perf_a), .q(g_perf_a));
    logic        g_exact_lod;
    cdc_sync #(.W(1)) exact_sync (.clk(gclk), .d(exact_lod), .q(g_exact_lod));

    logic device_reset_n, reset_busy;
    logic bridge_idle, bridge_writes_idle, request_fifo_empty;
    zsst_reset_guard reset_guard (
        .clk(gclk), .reset_n(aresetn), .soft_reset(g_rst),
        .bus_idle(bridge_idle), .client_reset_n(device_reset_n), .reset_busy(reset_busy)
    );

    // ---------------------------------------------------------------------
    // The bus to the device, through the FIFOs: a write is done once in the
    // first, a read when its answer comes back in the second. A machine reset
    // leaves them: what is in there goes, and its answer is dropped.

    typedef enum logic { M_IDLE, M_READ } mstate_t;
    mstate_t mst;
    logic [60:0] h_q;
    logic        h_full, h_empty, h_pop;
    logic [31:0] a_q;
    logic        a_empty, a_push;
    logic [31:0] a_d;
    wire         m_take = mst == M_IDLE && req && !done && be != 0 && !h_full;

    async_fifo #(.W(61), .DEPTH_LOG2(4)) host_fifo (
        .wr_clk(clk), .wr_rst(!m_ready), .wr_en(m_take),
        .wr_data({mem_addr[23:2], 2'b00, wdata, be, we}),
        .wr_full(h_full), .wr_count(),
        .rd_clk(gclk), .rd_rst(!aresetn), .rd_en(h_pop), .rd_data(h_q), .rd_empty(h_empty)
    );
    async_fifo #(.W(32), .DEPTH_LOG2(2)) answer_fifo (
        .wr_clk(gclk), .wr_rst(!aresetn), .wr_en(a_push), .wr_data(a_d), .wr_full(), .wr_count(),
        .rd_clk(clk), .rd_rst(!m_ready), .rd_en(!a_empty), .rd_data(a_q), .rd_empty(a_empty)
    );

    logic [31:0] n_wait, n_clk;
    always_ff @(posedge clk) begin
        done <= 0;
        if (rst)
            mst <= M_IDLE;
        else if (mst == M_IDLE) begin
            if (req && !done && be == 0) begin
                rdata <= 32'hffffffff;
                done <= 1;
            end else if (m_take) begin
                if (we)
                    done <= 1;
                else
                    mst <= M_READ;
            end
        end else if (!a_empty) begin
            rdata <= a_q;
            done <= 1;
            mst <= M_IDLE;
        end
        // (an answer not waited for is taken and dropped)
        if (rst) begin
            n_wait <= 0;
            n_clk <= 0;
        end else begin
            n_clk <= n_clk + 1'b1;
            if (req && !done)
                n_wait <= n_wait + 1'b1;
        end
    end

    wire [23:0] h_addr = h_q[60:37];
    wire [31:0] h_data = h_q[36:5];
    wire  [3:0] h_be = h_q[4:1];
    wire        h_we = h_q[0];

    logic g_wait;                       // a read's answer
    sst1_host_req_t host_req;
    sst1_host_rsp_t host_rsp;
    logic host_req_valid, host_req_ready, host_rsp_valid;
    assign host_req_valid = !h_empty && !g_wait && device_reset_n;
    assign host_req.addr = h_addr;
    assign host_req.wdata = h_data;
    assign host_req.be = h_be;
    assign host_req.write = h_we;
    // (held in reset: nothing there, and reads answered at once)
    assign h_pop = !h_empty && !g_wait && (!device_reset_n || host_req_ready);
    assign a_push = g_wait && host_rsp_valid || !h_empty && !g_wait && !device_reset_n && !h_we;
    assign a_d = g_wait ? host_rsp.rdata : 32'hffffffff;

    logic [15:0] n_wr, n_rd;
    logic [63:0] perf_data;
    logic        perf_a_snap, perf_a_clear;
    wire         perf_snap = g_perf_a == 16'h0380 && !perf_a_snap;
    wire         perf_clear = g_perf_a == 16'h0381 && !perf_a_clear;
    always_ff @(posedge gclk) begin
        perf_a_snap <= g_perf_a == 16'h0380;
        perf_a_clear <= g_perf_a == 16'h0381;
        if (!aresetn || g_rst) begin
            g_wait <= 0;
            n_wr <= 0;
            n_rd <= 0;
        end else begin
            if (host_req_valid && host_req_ready) begin
                if (h_we)
                    n_wr <= n_wr + 1'b1;
                else begin
                    n_rd <= n_rd + 1'b1;
                    g_wait <= 1;
                end
            end
            if (g_wait && host_rsp_valid)
                g_wait <= 0;
        end
    end

    // ---------------------------------------------------------------------
    // The device

    sst1_mem_req_t device_mem_req, queued_mem_req;
    sst1_mem_rsp_t device_mem_rsp;
    logic device_mem_req_valid, device_mem_req_ready;
    logic device_mem_rsp_ready, bridge_rsp_valid;
    logic queued_mem_req_valid, queued_mem_req_ready;
    wire  memory_writes_idle = request_fifo_empty && bridge_writes_idle;
    logic memory_error, busy;

    wire [39:0] fbi_base = g_base + FBI_OFFSET;
    wire [39:0] tmu_base = g_base + TMU_OFFSET;

    logic        v_retrace;
    logic [11:0] v_count;
    logic [15:0] scan_rgb565;
    logic [23:0] scan_rgb888;
    logic [1:0]  displayed_buffer;
    logic [31:0] dimensions;
    logic [31:0] frame_count;

    sst1_device #(.PERF_COUNTER_BITS(32), .PERF_SNAPSHOT_WHILE_BUSY(1)) device (
        .clk(gclk), .reset_n(device_reset_n),
        .init_write_enable(g_init[0]), .init_remap_enable(g_init[2]),
        .exact_lod(g_exact_lod),
        .memory_enable(g_mem_on), .memory_writes_idle(memory_writes_idle),
        .fbi_memory_base(fbi_base), .fbi_memory_size(FBI_SIZE),
        .texture_memory_base(tmu_base), .texture_memory_size(TMU_SIZE),
        .v_retrace(v_retrace), .v_retrace_count(v_count),
        .scanout_rgb565(scan_rgb565), .scanout_rgb888(scan_rgb888),
        .displayed_buffer(displayed_buffer), .swaps_pending(), .swap_event(),
        .video_frame_count(frame_count), .video_hsync_register(), .video_vsync_register(),
        .video_backporch_register(), .video_dimensions_register(dimensions),
        .video_active(g_active), .perf_fbi_active(),
        .host_req_valid(host_req_valid), .host_req_ready(host_req_ready), .host_req(host_req),
        .host_rsp_valid(host_rsp_valid), .host_rsp_ready(1'b1), .host_rsp(host_rsp),
        .mem_req_valid(device_mem_req_valid), .mem_req_ready(device_mem_req_ready),
        .mem_req(device_mem_req),
        .mem_rsp_valid(bridge_rsp_valid && device_reset_n), .mem_rsp_ready(device_mem_rsp_ready),
        .mem_rsp(device_mem_rsp),
        .debug_host_event_valid(), .debug_host_event(), .fifo_free(), .busy(busy),
        .pixels_in(), .chroma_fail(), .zfunc_fail(), .afunc_fail(), .pixels_out(),
        .last_alpha(), .last_w(),
        .perf_snapshot(perf_snap), .perf_clear(perf_clear), .perf_read_index(g_perf_a[6:0]),
        .perf_read_data(perf_data), .perf_pending()
    );

    zsst_mem_request_fifo #(.DEPTH(4)) request_fifo (
        .clk(gclk), .reset_n(device_reset_n),
        .in_valid(device_mem_req_valid), .in_ready(device_mem_req_ready),
        .in_req(device_mem_req), .empty(request_fifo_empty),
        .out_valid(queued_mem_req_valid), .out_ready(queued_mem_req_ready),
        .out_req(queued_mem_req)
    );

    sst1_axi_bridge memory_bridge (
        .aclk(gclk), .aresetn(aresetn), .req_valid(queued_mem_req_valid && device_reset_n),
        .req_ready(queued_mem_req_ready), .req(queued_mem_req),
        .rsp_valid(bridge_rsp_valid), .rsp_ready(device_reset_n ? device_mem_rsp_ready : 1'b1),
        .rsp(device_mem_rsp), .read_requests(), .read_beats(), .write_requests(),
        .write_beats(), .outstanding_reads(), .writes_idle(bridge_writes_idle),
        .idle(bridge_idle), .sticky_error(memory_error),
        .m_axi_awid(m_axi_r_awid), .m_axi_awaddr(m_axi_r_awaddr), .m_axi_awlen(m_axi_r_awlen),
        .m_axi_awsize(m_axi_r_awsize), .m_axi_awburst(m_axi_r_awburst),
        .m_axi_awlock(m_axi_r_awlock), .m_axi_awcache(m_axi_r_awcache),
        .m_axi_awprot(m_axi_r_awprot), .m_axi_awqos(m_axi_r_awqos),
        .m_axi_awvalid(m_axi_r_awvalid), .m_axi_awready(m_axi_r_awready),
        .m_axi_wdata(m_axi_r_wdata), .m_axi_wstrb(m_axi_r_wstrb), .m_axi_wlast(m_axi_r_wlast),
        .m_axi_wvalid(m_axi_r_wvalid), .m_axi_wready(m_axi_r_wready),
        .m_axi_bid(m_axi_r_bid), .m_axi_bresp(m_axi_r_bresp), .m_axi_bvalid(m_axi_r_bvalid),
        .m_axi_bready(m_axi_r_bready),
        .m_axi_arid(m_axi_r_arid), .m_axi_araddr(m_axi_r_araddr), .m_axi_arlen(m_axi_r_arlen),
        .m_axi_arsize(m_axi_r_arsize), .m_axi_arburst(m_axi_r_arburst),
        .m_axi_arlock(m_axi_r_arlock), .m_axi_arcache(m_axi_r_arcache),
        .m_axi_arprot(m_axi_r_arprot), .m_axi_arqos(m_axi_r_arqos),
        .m_axi_arvalid(m_axi_r_arvalid), .m_axi_arready(m_axi_r_arready),
        .m_axi_rid(m_axi_r_rid), .m_axi_rdata(m_axi_r_rdata), .m_axi_rresp(m_axi_r_rresp),
        .m_axi_rlast(m_axi_r_rlast), .m_axi_rvalid(m_axi_r_rvalid), .m_axi_rready(m_axi_r_rready)
    );

    // ---------------------------------------------------------------------
    // The frame buffer's layout, as the guest programs it (z486 XL's mirror
    // of two init registers: fbiInit1's tiles, fbiInit2's buffer offset)

    logic [15:0] stride;
    logic [23:0] buffer_size;
    always_ff @(posedge gclk)
        if (!device_reset_n) begin
            stride <= 16'd1280;
            buffer_size <= 24'h10_0000;
        end else if (host_req_valid && host_req_ready && h_we && g_init[0])
            case (host_req.addr)
            24'h000214: stride <= {5'd0, h_data[7:4], 7'd0};
            24'h000218: buffer_size <= {15'd0, h_data[19:11]} << 12;
            default: ;
            endcase

    // ---------------------------------------------------------------------
    // The raster

    localparam logic [10:0] H_BLANK = 11'd160;
    localparam logic [10:0] V_BLANK = 11'd45;

    wire  [10:0] width = dimensions[21:0] == 0 ? 11'd640 : 11'(dimensions[9:0]) + 11'd1;
    wire  [10:0] height = dimensions[25:16] == 0 ? 11'd480 : 11'(dimensions[25:16]);
    wire  [10:0] h_last = width + H_BLANK - 11'd1;
    wire  [10:0] v_last = height + V_BLANK - 11'd1;

    logic        ph;
    logic [10:0] hc, vc;
    logic  [7:0] rd_a;                  // {the line's buffer, the 8 dots}
    logic  [2:0] rd_dot;
    logic [127:0] rd_q;
    logic [127:0] line_buf [0:255];

    wire [10:0] next_h = hc == h_last ? 11'd0 : hc + 1'b1;
    wire [10:0] next_v = hc != h_last ? vc : vc == v_last ? 11'd0 : vc + 1'b1;

    assign v_retrace = vc >= height;
    assign v_count = 12'(vc);
    assign scan_rgb565 = rd_q[16 * rd_dot +: 16];

    logic        r_ce, r_hs, r_vs, r_blank;
    logic [23:0] r_rgb;
    always_ff @(posedge gclk) begin
        rd_q <= line_buf[rd_a];
        ph <= !ph;
        r_ce <= 0;
        if (g_rst) begin
            ph <= 0;
            hc <= 0;
            vc <= 0;
        end else if (!ph) begin
            // A dot: this one out (its line buffer's word read since the
            // last dot), on to the next
            r_ce <= 1;
            r_blank <= hc >= width || vc >= height;
            r_hs <= hc >= width + 11'd16 && hc < width + 11'd80;
            r_vs <= vc >= height + 11'd10 && vc < height + 11'd12;
            r_rgb <= scan_rgb888;
            hc <= next_h;
            vc <= next_v;
            rd_a <= {next_v[0], next_h[9:3]};
            rd_dot <= next_h[2:0];
        end
    end

    // To the machine's clock, for the capture: a dot a clock while there are
    // any (50 MHz of them: the machine's clock must be faster)
    logic        v_empty;
    logic [26:0] v_q;
    async_fifo #(.W(27), .DEPTH_LOG2(4)) raster_fifo (
        .wr_clk(gclk), .wr_rst(!aresetn), .wr_en(r_ce),
        .wr_data({r_hs, r_vs, r_blank, r_rgb}), .wr_full(), .wr_count(),
        .rd_clk(clk), .rd_rst(!m_ready), .rd_en(!v_empty), .rd_data(v_q), .rd_empty(v_empty)
    );
    always_ff @(posedge clk) begin
        ce <= !v_empty;
        {hs, vs, blank, rgb} <= v_q;
    end
    logic g_active;
    cdc_sync #(.W(1)) active_sync (.clk(clk), .d(g_active), .q(video_active));

    // ---------------------------------------------------------------------
    // The line after this one into the other line buffer, at the start of
    // each line: 128-byte bursts (the stride's multiples: within 4K)

    typedef enum logic [1:0] { F_IDLE, F_AR, F_R } fstate_t;
    fstate_t fst;
    logic [39:0] f_addr;
    logic  [3:0] f_left;                // bursts of 8 words left, minus one
    logic  [6:0] f_word;
    logic        f_buf;
    logic [39:0] front;

    wire [10:0] f_line = vc == v_last ? 11'd0 : vc + 1'b1;
    wire [10:0] f_words = (width + 11'd7) >> 3;
    wire  [3:0] f_bursts = 4'((f_words - 11'd1) >> 3);

    assign m_axi_s_araddr = f_addr;
    assign m_axi_s_arlen = 8'd7;
    assign m_axi_s_arsize = 3'd4;
    assign m_axi_s_arburst = 2'b01;
    assign m_axi_s_arcache = 4'b0011;
    assign m_axi_s_arprot = 3'b000;
    assign m_axi_s_arvalid = fst == F_AR;
    assign m_axi_s_rready = 1'b1;

    // (only ever on the first dot's clock of a line: once a line)
    wire line_start = !ph && hc == 0;

    always_ff @(posedge gclk) begin
        if (m_axi_s_rvalid) begin
            line_buf[{f_buf, f_word}] <= m_axi_s_rdata;
            f_word <= f_word + 1'b1;
        end
        // The front buffer as zSST has it now: a swap synchronized with the
        // retrace comes then, but an unsynchronized one (swapbufferCMD bit 0
        // clear) comes mid-frame, and the real card showed the new buffer from
        // there on (a tear). Latched once a frame, the scanout kept showing
        // the old one while the game cleared it: black from that line down.
        front <= fbi_base + (displayed_buffer[0] ? 40'(buffer_size) : 40'd0);
        if (g_rst)
            fst <= F_IDLE;
        else
            case (fst)
            F_IDLE:
                if (line_start && f_line < height) begin
                    f_addr <= front + 40'(f_line) * 40'(stride);
                    f_left <= f_bursts;
                    f_word <= 0;
                    f_buf <= f_line[0];
                    fst <= F_AR;
                end
            F_AR:
                if (m_axi_s_arready)
                    fst <= F_R;
            default:
                if (m_axi_s_rvalid && m_axi_s_rlast) begin
                    if (f_left == 0)
                        fst <= F_IDLE;
                    else begin
                        f_left <= f_left - 1'b1;
                        f_addr <= f_addr + 40'd128;
                        fst <= F_AR;
                    end
                end
            endcase
    end

    // ---------------------------------------------------------------------
    // Debug

    logic  [7:0] g_dbg;
    wire   [3:0] dbg_a_g = g_perf_a[3:0];
    logic [31:0] g_perf;
    always_comb
        case (dbg_a_g)
        4'd0: g_dbg = {memory_error, busy, reset_busy, device_reset_n, g_active, !g_wait && h_empty,
                       displayed_buffer};
        4'd1: g_dbg = n_wr[7:0];
        4'd2: g_dbg = n_wr[15:8];
        4'd3: g_dbg = n_rd[7:0];
        4'd4: g_dbg = n_rd[15:8];
        4'd5: g_dbg = frame_count[7:0];
        4'd6: g_dbg = dimensions[7:0];
        4'd7: g_dbg = {6'd0, dimensions[9:8]};
        4'd8: g_dbg = dimensions[23:16];
        4'd9: g_dbg = stride[7:0];
        4'd10: g_dbg = stride[15:8];
        4'd11: g_dbg = buffer_size[19:12];
        default: g_dbg = 8'h00;
        endcase
    assign g_perf = perf_data[31:0];
    // (a counter that moves can read torn: they are read from a snapshot)
    logic [31:0] m_perf;
    cdc_sync #(.W(8)) dbg_sync (.clk(clk), .d(g_dbg), .q(dbg_q));
    cdc_sync #(.W(32)) perf_q_sync (.clk(clk), .d(g_perf), .q(m_perf));
    assign perf_q = perf_a[6:0] == 7'h7e ? n_wait : perf_a[6:0] == 7'h7f ? n_clk : m_perf;
endmodule

`default_nettype wire
