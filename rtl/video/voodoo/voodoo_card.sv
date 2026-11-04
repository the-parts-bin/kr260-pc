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
// CLUT. 640 x 480 runs at 85 Hz at 71.6 MHz.
`default_nettype none

module voodoo_card (
    input  wire         clk,
    input  wire         rst,

    // Configuration (the chipset's slot)
    input  wire         cfg_wr,
    input  wire   [7:0] cfg_a,
    input  wire   [7:0] cfg_wdata,
    output logic  [7:0] cfg_q,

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
    always_ff @(posedge clk)
        if (!aresetn)
            por <= por + 1'b1;

    logic device_reset_n, reset_busy;
    logic bridge_idle, bridge_writes_idle, request_fifo_empty;
    zsst_reset_guard reset_guard (
        .clk(clk), .reset_n(aresetn), .soft_reset(rst),
        .bus_idle(bridge_idle), .client_reset_n(device_reset_n), .reset_busy(reset_busy)
    );

    // ---------------------------------------------------------------------
    // The bus to the device: a write done once accepted (its FIFO's), a read
    // when answered

    typedef enum logic [1:0] { H_IDLE, H_REQ, H_RSP } hstate_t;
    hstate_t hst;

    sst1_host_req_t host_req;
    sst1_host_rsp_t host_rsp;
    logic host_req_valid, host_req_ready, host_rsp_valid;
    assign host_req_valid = hst == H_REQ;
    assign host_req.addr = 24'({mem_addr[23:2], 2'b00});
    assign host_req.wdata = wdata;
    assign host_req.be = be;
    assign host_req.write = we;

    logic [15:0] n_wr, n_rd;
    logic [31:0] n_wait, n_clk;
    logic [63:0] perf_data;
    logic        perf_a_snap, perf_a_clear;
    wire         perf_snap = perf_a == 16'h0380 && !perf_a_snap;
    wire         perf_clear = perf_a == 16'h0381 && !perf_a_clear;
    assign perf_q = perf_a[6:0] == 7'h7e ? n_wait : perf_a[6:0] == 7'h7f ? n_clk : perf_data[31:0];
    always_ff @(posedge clk) begin
        perf_a_snap <= perf_a == 16'h0380;
        perf_a_clear <= perf_a == 16'h0381;
        if (rst || perf_clear) begin
            n_wait <= 0;
            n_clk <= 0;
        end else begin
            n_clk <= n_clk + 1'b1;
            if (hst != H_IDLE)
                n_wait <= n_wait + 1'b1;
        end
    end
    always_ff @(posedge clk) begin
        done <= 0;
        if (rst) begin
            hst <= H_IDLE;
            n_wr <= 0;
            n_rd <= 0;
        end else
            case (hst)
            H_IDLE:
                if (req && !done) begin
                    if (be == 0 || !device_reset_n) begin
                        // (nothing to do; held in reset: nothing there)
                        rdata <= 32'hffffffff;
                        done <= 1;
                    end else
                        hst <= H_REQ;
                end
            H_REQ:
                if (host_req_ready) begin
                    if (we) begin
                        n_wr <= n_wr + 1'b1;
                        done <= 1;
                        hst <= H_IDLE;
                    end else begin
                        n_rd <= n_rd + 1'b1;
                        hst <= H_RSP;
                    end
                end
            default:
                if (host_rsp_valid) begin
                    rdata <= host_rsp.rdata;
                    done <= 1;
                    hst <= H_IDLE;
                end
            endcase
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

    wire [39:0] fbi_base = mem_base + FBI_OFFSET;
    wire [39:0] tmu_base = mem_base + TMU_OFFSET;

    logic        v_retrace;
    logic [11:0] v_count;
    logic [15:0] scan_rgb565;
    logic [23:0] scan_rgb888;
    logic [1:0]  displayed_buffer;
    logic [31:0] dimensions;
    logic [31:0] frame_count;

    sst1_device #(.PERF_COUNTER_BITS(32), .PERF_SNAPSHOT_WHILE_BUSY(1)) device (
        .clk(clk), .reset_n(device_reset_n),
        .init_write_enable(init_enable[0]), .init_remap_enable(init_enable[2]),
        .memory_enable(cmd[1]), .memory_writes_idle(memory_writes_idle),
        .fbi_memory_base(fbi_base), .fbi_memory_size(FBI_SIZE),
        .texture_memory_base(tmu_base), .texture_memory_size(TMU_SIZE),
        .v_retrace(v_retrace), .v_retrace_count(v_count),
        .scanout_rgb565(scan_rgb565), .scanout_rgb888(scan_rgb888),
        .displayed_buffer(displayed_buffer), .swaps_pending(), .swap_event(),
        .video_frame_count(frame_count), .video_hsync_register(), .video_vsync_register(),
        .video_backporch_register(), .video_dimensions_register(dimensions),
        .video_active(video_active), .perf_fbi_active(),
        .host_req_valid(host_req_valid), .host_req_ready(host_req_ready), .host_req(host_req),
        .host_rsp_valid(host_rsp_valid), .host_rsp_ready(1'b1), .host_rsp(host_rsp),
        .mem_req_valid(device_mem_req_valid), .mem_req_ready(device_mem_req_ready),
        .mem_req(device_mem_req),
        .mem_rsp_valid(bridge_rsp_valid && device_reset_n), .mem_rsp_ready(device_mem_rsp_ready),
        .mem_rsp(device_mem_rsp),
        .debug_host_event_valid(), .debug_host_event(), .fifo_free(), .busy(busy),
        .pixels_in(), .chroma_fail(), .zfunc_fail(), .afunc_fail(), .pixels_out(),
        .last_alpha(), .last_w(),
        .perf_snapshot(perf_snap), .perf_clear(perf_clear), .perf_read_index(perf_a[6:0]),
        .perf_read_data(perf_data), .perf_pending()
    );

    zsst_mem_request_fifo #(.DEPTH(4)) request_fifo (
        .clk(clk), .reset_n(device_reset_n),
        .in_valid(device_mem_req_valid), .in_ready(device_mem_req_ready),
        .in_req(device_mem_req), .empty(request_fifo_empty),
        .out_valid(queued_mem_req_valid), .out_ready(queued_mem_req_ready),
        .out_req(queued_mem_req)
    );

    sst1_axi_bridge memory_bridge (
        .aclk(clk), .aresetn(aresetn), .req_valid(queued_mem_req_valid && device_reset_n),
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
    always_ff @(posedge clk)
        if (!device_reset_n) begin
            stride <= 16'd1280;
            buffer_size <= 24'h10_0000;
        end else if (host_req_valid && host_req_ready && we && init_enable[0])
            case (host_req.addr)
            24'h000214: stride <= {5'd0, wdata[7:4], 7'd0};
            24'h000218: buffer_size <= {15'd0, wdata[19:11]} << 12;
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

    always_ff @(posedge clk) begin
        rd_q <= line_buf[rd_a];
        ph <= !ph;
        ce <= 0;
        if (rst) begin
            ph <= 0;
            hc <= 0;
            vc <= 0;
        end else if (!ph) begin
            // A dot: this one out (its line buffer's word read since the
            // last dot), on to the next
            ce <= 1;
            blank <= hc >= width || vc >= height;
            hs <= hc >= width + 11'd16 && hc < width + 11'd80;
            vs <= vc >= height + 11'd10 && vc < height + 11'd12;
            rgb <= scan_rgb888;
            hc <= next_h;
            vc <= next_v;
            rd_a <= {next_v[0], next_h[9:3]};
            rd_dot <= next_h[2:0];
        end
    end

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

    always_ff @(posedge clk) begin
        if (m_axi_s_rvalid) begin
            line_buf[{f_buf, f_word}] <= m_axi_s_rdata;
            f_word <= f_word + 1'b1;
        end
        // The front buffer, a frame at a time (swaps come at the retrace)
        if (vc == height + 11'd20)
            front <= fbi_base + (displayed_buffer[0] ? 40'(buffer_size) : 40'd0);
        if (rst)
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

    always_comb
        case (dbg_a)
        4'd0: dbg_q = {memory_error, busy, reset_busy, device_reset_n, video_active, hst == H_IDLE,
                       displayed_buffer};
        4'd1: dbg_q = n_wr[7:0];
        4'd2: dbg_q = n_wr[15:8];
        4'd3: dbg_q = n_rd[7:0];
        4'd4: dbg_q = n_rd[15:8];
        4'd5: dbg_q = frame_count[7:0];
        4'd6: dbg_q = dimensions[7:0];
        4'd7: dbg_q = {6'd0, dimensions[9:8]};
        4'd8: dbg_q = dimensions[23:16];
        4'd9: dbg_q = stride[7:0];
        4'd10: dbg_q = stride[15:8];
        4'd11: dbg_q = buffer_size[19:12];
        default: dbg_q = 8'h00;
        endcase
endmodule

`default_nettype wire
