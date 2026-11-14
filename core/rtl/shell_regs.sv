// Platform shell registers (AXI4-Lite, 32 bit), at 0x8002_0000. Software
// sees them through the pcshell kernel driver (UIO map 0). Only 32-bit
// accesses are supported (byte enables are ignored).
//
//   0x000 ID            'PCSH' (0x50435348)
//   0x004 VERSION
//   0x008 CTRL          [0] capture  [1] scanout
//                       [2] test card (else the machine's raster)
//   0x00C STATUS        [0] signal present  [1] hsync active low
//                       [2] vsync active low  [3] machine raster overflow
//                       [5:4] last captured buffer
//   0x010 FB_BASE_LO    frame buffer base (physical, 8 KiB aligned; three
//   0x014 FB_BASE_HI    8 MiB buffers, see vmon_pkg)
//   0x018 SCRATCH
//   0x020 CAP_SIZE      [11:0] width  [26:16] height     (last frame)
//   0x024 CAP_TOTAL     [11:0] pixels/line  [26:16] lines/frame
//   0x028 CAP_ORIGIN    [11:0] first pixel  [26:16] first line
//   0x02C CAP_LINE      clocks per line
//   0x030 CAP_FRAME     clocks per frame
//   0x034 CAP_FRAMES    frames captured
//   0x038 CAP_OVERRUNS  lines dropped
//   (0x110 CD_PCM, 0x114 CD_STATUS: below)
//   0x040 OUT_H         [11:0] x0  [27:16] width        (scanout window)
//   0x044 OUT_V         [10:0] y0  [26:16] height
//   0x048 OUT_FRAMES    output frames
//   0x04C OUT_UNDERRUNS line fetches dropped
//   0x060 TC_DOT        test card dot clock: clk * TC_DOT / 2^32
//   0x064 TC_H0         [11:0] total  [27:16] active
//   0x068 TC_H1         [11:0] blank start  [27:16] blank end
//   0x06C TC_H2         [11:0] sync start  [27:16] sync end
//   0x070 TC_V0..V2     same for lines (11 bits)
//   0x07C TC_MISC       [0] hsync active low  [1] vsync active low
//                       [31:8] border colour
//   0x080 IN0           write: byte to the machine, channel 0 (keyboard)
//   0x084 IN1           write: byte to the machine, channel 1 (mouse)
//   0x088 OUT0          read: [8] valid  [7:0] byte from the machine,
//   0x08C OUT1          channel 0/1 (the read takes it)
//   0x090 CHAN_STATUS   [7:0] room in IN0  [15:8] room in IN1 (bytes)
//   0x0A0 BLK_REQ       disk request: [0] pending  [1] write  [3:2] device
//                       [7:4] sectors (1-8)  [8] an IDE or network event
//                       (BLK_EXT)
//   0x0A4 BLK_LBA       its first sector
//   0x0A8 BLK_DONE      write: request handled, [0] error
//   0x0B0 MACH_CTRL     [0] machine running (0: held in reset)
//   0x0B4 MACH_CFG0     machine configuration word 0 (XT: [7:0] switches,
//                       [8] CGA composite monitor; AT: [31:16] extended
//                       memory in KB, 0 the most)
//   0x0B8 MACH_CFG1     machine configuration word 1 (XT: disk sectors)
//   0x0BC MACH_STATUS   [7:0] last POST code (port 80h)
//   0x0D0 MACH_CFG2     machine configuration word 2 (XT: floppy 0 media)
//   0x0D4 MACH_CFG3     machine configuration word 3 (XT: floppy 1 media)
//   0x0D8 MEM_BASE_LO   guest RAM in DDR (physical, 16-byte aligned; the
//   0x0DC MEM_BASE_HI   window of rtl/mem/ddr_port.sv)
//   0x0E0 MACH_PEEK_ADDR  machine state to read (AT: 00-3F the CMOS RAM,
//                       40 the keyboard's LEDs, 41-42 and 4000-FFFF the
//                       logic analyzer's, rtl/common/logic_analyzer.sv)
//   0x0E4 MACH_PEEK_DATA  its value (a byte, the analyzer's 32 bits; valid
//                       a few microseconds after the address was written)
//   0x0E8 MACH_CFG4     machine configuration word 4 (AT: [3:0] the IDE
//                       drives present: primary master, slave, secondary;
//                       [8] received frames wait for the NE2000; [9] show
//                       the VGA whatever the Voodoo does)
//   0x0F0 BLK_EXT0      an IDE event (rtl/storage/ide_chan.sv): bits 31-0
//   0x0F4 BLK_EXT1      and 63-32
//   0x0F8 BLK_RESP0     its response, written before BLK_DONE: bits 31-0,
//   0x0FC BLK_RESP1     63-32
//   0x100 BLK_RESP2     and 95-64
//   0x104 IRQ_ENABLE    the interrupt to the PS (irq) for: [0] a disk
//                       request pending (BLK_REQ [0])  [1] a byte from the
//                       machine (OUT0/OUT1 valid); a level, the OR of the
//                       enabled sources
//   0x108 IRQ_STATUS    the sources, enabled or not
//   0x10C VID_AXI       the frame buffer port's handshakes now (debug: which
//                       channel a stuck capture or scanout waits on): [9]
//                       awvalid [8] awready [7] wvalid [6] wready [5] bvalid
//                       [4] bready [3] arvalid [2] arready [1] rvalid
//                       [0] rready
//   0x0C0 LD_ADDR       load port: [19:0] address, [31] font
//   0x0C4 LD_DATA       write: byte to LD_ADDR, which then increments
//   0x0C8 LD_STATUS     [0] load FIFO full
//   0x1000-0x1FFF       sector buffer (see blk_mailbox)
//
// Clocks are the 100 MHz AXI clock. The test card defaults to IBM CGA
// 80-column timing (14.318 MHz dot clock, 912 x 262).
`default_nettype none

module shell_regs #(
    parameter logic [31:0] VERSION = 32'h0000_0001
) (
    input  wire         clk,
    input  wire         rst,

    input  wire  [12:0] s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output logic        s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire   [3:0] s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output logic        s_axi_wready,
    output logic  [1:0] s_axi_bresp,
    output logic        s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [12:0] s_axi_araddr,
    input  wire         s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic  [1:0] s_axi_rresp,
    output logic        s_axi_rvalid,
    input  wire         s_axi_rready,

    // Control
    output logic        cap_en,
    output logic        scan_en,
    output logic        tc_en,
    output logic [39:0] fb_base,
    output logic [39:0] mem_base,
    output logic [15:0] mach_peek_addr,
    input  wire  [31:0] mach_peek_data,
    output logic [11:0] out_x0, out_w,
    output logic [10:0] out_y0, out_h,
    output logic  [1:0] out_filter,         // 0 sharp bilinear, 1 bilinear, 2 nearest
    output logic [31:0] tc_dot,
    output logic [11:0] tc_h_total, tc_h_active, tc_h_blank_start, tc_h_blank_end,
    output logic [11:0] tc_h_sync_start, tc_h_sync_end,
    output logic [10:0] tc_v_total, tc_v_active, tc_v_blank_start, tc_v_blank_end,
    output logic [10:0] tc_v_sync_start, tc_v_sync_end,
    output logic        tc_hs_neg, tc_vs_neg,
    output logic [23:0] tc_border,

    // Status
    input  wire         sig_valid,
    input  wire         hs_pol, vs_pol,
    input  wire   [1:0] cap_buf,
    input  wire         raster_overflow,
    input  wire  [11:0] cap_w,
    input  wire  [10:0] cap_h,
    input  wire  [11:0] m_htotal, m_hstart,
    input  wire  [10:0] m_vtotal, m_vstart,
    input  wire  [15:0] m_line_period,
    input  wire  [23:0] m_frame_period,
    input  wire  [31:0] m_frames, m_overruns,
    input  wire  [31:0] out_frames,             // other clock domain, debug only
    input  wire  [31:0] out_underruns,
    input  wire  [31:0] raster_checked,    // frames checked across the machine's raster crossing
    input  wire  [31:0] raster_bad,        //  and those that differed

    // Host <-> machine byte channels
    output logic  [1:0] chan_in_push,
    output logic  [7:0] chan_in_data,
    input  wire  [15:0] chan_in_free,           // {channel 1, channel 0}

    // CD audio into the machine: 0x110 CD_PCM (write: a sample, left in
    // 31:16, right in 15:0), 0x114 CD_STATUS ([11:0] room, in samples)
    output logic        cd_push,
    output logic [31:0] cd_sample,
    input  wire  [11:0] cd_room,
    output logic  [1:0] chan_out_pop,
    input  wire   [1:0] chan_out_valid,
    input  wire  [15:0] chan_out_data,

    // Disk mailbox
    input  wire         blk_pending,
    input  wire         blk_write,
    input  wire   [1:0] blk_dev,
    input  wire   [3:0] blk_count,
    input  wire  [31:0] blk_lba,
    input  wire         blk_kind,
    input  wire  [63:0] blk_ext,
    output logic [95:0] blk_resp,
    output logic        blk_ack,
    output logic        blk_err,
    output logic  [9:0] blk_addr,
    output logic        blk_we,
    output logic [31:0] blk_wdata,
    input  wire  [31:0] blk_rdata,

    // Machine control
    output logic        mach_run,
    output logic [31:0] mach_cfg0,
    output logic [31:0] mach_cfg1,
    output logic [31:0] mach_cfg2,
    output logic [31:0] mach_cfg3,
    output logic [31:0] mach_cfg4,
    input  wire   [7:0] mach_post,
    output logic        ld_push,
    output logic [20:0] ld_word,        // {font, address}
    output logic  [7:0] ld_byte,
    input  wire         ld_full,

    // Interrupt to the PS
    output logic        irq,

    // Debug: the frame buffer port's handshakes
    input  wire   [9:0] vid_axi
);
    logic [19:0] ld_addr;
    logic  [1:0] irq_en;
    wire   [1:0] irq_src = {|chan_out_valid, blk_pending};
    always_ff @(posedge clk)
        irq <= |(irq_src & irq_en) && !rst;
    logic        ld_font;
    logic [31:0] scratch;

    // Write: take address and data together. The sector buffer has one
    // port for both directions: writes go first.
    wire wr = s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid;
    wire rd = s_axi_arvalid && s_axi_arready;
    logic rd_buf;           // buffer read in progress (data next cycle)

    assign blk_addr  = wr ? s_axi_awaddr[11:2] : s_axi_araddr[11:2];
    assign blk_we    = wr && s_axi_awaddr[12];
    assign blk_wdata = s_axi_wdata;
    assign s_axi_awready = wr;
    assign s_axi_wready  = wr;
    assign s_axi_bresp   = 2'b00;
    assign s_axi_rresp   = 2'b00;

    always_ff @(posedge clk) begin
        chan_in_push <= 0;
        blk_ack <= 0;
        ld_push <= 0;
        cd_push <= 0;
        if (s_axi_bvalid && s_axi_bready)
            s_axi_bvalid <= 0;
        if (wr) begin
            s_axi_bvalid <= 1;
            if (!s_axi_awaddr[12]) case (s_axi_awaddr[11:2])
            10'h02a: begin
                blk_ack <= 1;
                blk_err <= s_axi_wdata[0];
            end
            10'h02c: mach_run <= s_axi_wdata[0];
            10'h02d: mach_cfg0 <= s_axi_wdata;
            10'h02e: mach_cfg1 <= s_axi_wdata;
            10'h034: mach_cfg2 <= s_axi_wdata;
            10'h035: mach_cfg3 <= s_axi_wdata;
            10'h03a: mach_cfg4 <= s_axi_wdata;
            10'h041: irq_en <= s_axi_wdata[1:0];
            10'h044: begin
                cd_push <= 1;
                cd_sample <= s_axi_wdata;
            end
            10'h03e: blk_resp[31:0] <= s_axi_wdata;
            10'h03f: blk_resp[63:32] <= s_axi_wdata;
            10'h040: blk_resp[95:64] <= s_axi_wdata;
            10'h036: mem_base[31:0] <= s_axi_wdata & ~32'hf;
            10'h037: mem_base[39:32] <= s_axi_wdata[7:0];
            10'h038: mach_peek_addr <= s_axi_wdata[15:0];
            10'h030: {ld_font, ld_addr} <= {s_axi_wdata[31], s_axi_wdata[19:0]};
            10'h031: begin
                ld_push <= 1;
                ld_word <= {ld_font, ld_addr};
                ld_byte <= s_axi_wdata[7:0];
                ld_addr <= ld_addr + 1'b1;
            end
            10'h020, 10'h021: begin
                chan_in_push[s_axi_awaddr[2]] <= 1;
                chan_in_data <= s_axi_wdata[7:0];
            end
            10'h002: {tc_en, scan_en, cap_en} <= s_axi_wdata[2:0];
            10'h004: fb_base[31:0] <= s_axi_wdata & ~32'h1fff;
            10'h005: fb_base[39:32] <= s_axi_wdata[7:0];
            10'h006: scratch <= s_axi_wdata;
            10'h010: {out_w, out_x0} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h011: {out_h, out_y0} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h014: out_filter <= s_axi_wdata[1:0];
            10'h018: tc_dot <= s_axi_wdata;
            10'h019: {tc_h_active, tc_h_total} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h01a: {tc_h_blank_end, tc_h_blank_start} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h01b: {tc_h_sync_end, tc_h_sync_start} <= {s_axi_wdata[27:16], s_axi_wdata[11:0]};
            10'h01c: {tc_v_active, tc_v_total} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h01d: {tc_v_blank_end, tc_v_blank_start} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h01e: {tc_v_sync_end, tc_v_sync_start} <= {s_axi_wdata[26:16], s_axi_wdata[10:0]};
            10'h01f: {tc_border, tc_vs_neg, tc_hs_neg} <= {s_axi_wdata[31:8], s_axi_wdata[1:0]};
            default: ;
            endcase
        end

        if (rst) begin
            s_axi_bvalid <= 0;
            chan_in_push <= 0;
            cd_push <= 0;
            blk_ack <= 0;
            blk_err <= 0;
            blk_resp <= 0;
            ld_push <= 0;
            ld_addr <= 0;
            ld_font <= 0;
            mach_run <= 0;
            mach_cfg0 <= 0;
            mach_cfg1 <= 0;
            mach_cfg2 <= 0;
            mach_cfg3 <= 0;
            mach_cfg4 <= 0;
            irq_en <= 0;
            cap_en <= 0;
            scan_en <= 0;
            tc_en <= 0;
            fb_base <= 0;
            mem_base <= 0;
            mach_peek_addr <= 0;
            scratch <= 0;
            // 4:3 window centred in 1920x1080
            out_x0 <= 240;
            out_w <= 1440;
            out_y0 <= 0;
            out_h <= 1080;
            out_filter <= 0;
            // IBM CGA, 80 columns: 14.31818 MHz, 912 x 262, 640 x 200
            // active with a 56-pixel/24-line border around it
            tc_dot <= 32'd614959217;    // 14.31818 / 100 * 2^32
            tc_h_total <= 912;
            tc_h_active <= 640;
            tc_h_blank_start <= 696;
            tc_h_blank_end <= 856;
            tc_h_sync_start <= 720;
            tc_h_sync_end <= 784;
            tc_v_total <= 262;
            tc_v_active <= 200;
            tc_v_blank_start <= 224;
            tc_v_blank_end <= 238;
            tc_v_sync_start <= 224;
            tc_v_sync_end <= 227;
            tc_hs_neg <= 0;
            tc_vs_neg <= 0;
            tc_border <= 24'h0000aa;
        end
    end

    // Read
    assign s_axi_arready = !s_axi_rvalid && !rd_buf && !wr;
    always_ff @(posedge clk) begin
        chan_out_pop <= 0;
        rd_buf <= 0;
        if (s_axi_rvalid && s_axi_rready)
            s_axi_rvalid <= 0;
        if (rd_buf) begin
            s_axi_rvalid <= 1;
            s_axi_rdata <= blk_rdata;
        end
        if (rd && s_axi_araddr[12]) begin
            rd_buf <= 1;
        end else if (rd) begin
            s_axi_rvalid <= 1;
            case (s_axi_araddr[11:2])
            10'h000: s_axi_rdata <= 32'h50435348;
            10'h001: s_axi_rdata <= VERSION;
            10'h002: s_axi_rdata <= {29'd0, tc_en, scan_en, cap_en};
            10'h003: s_axi_rdata <= {26'd0, cap_buf, raster_overflow, vs_pol, hs_pol, sig_valid};
            10'h004: s_axi_rdata <= fb_base[31:0];
            10'h005: s_axi_rdata <= {24'd0, fb_base[39:32]};
            10'h006: s_axi_rdata <= scratch;
            10'h008: s_axi_rdata <= {5'd0, cap_h, 4'd0, cap_w};
            10'h009: s_axi_rdata <= {5'd0, m_vtotal, 4'd0, m_htotal};
            10'h00a: s_axi_rdata <= {5'd0, m_vstart, 4'd0, m_hstart};
            10'h00b: s_axi_rdata <= {16'd0, m_line_period};
            10'h00c: s_axi_rdata <= {8'd0, m_frame_period};
            10'h00d: s_axi_rdata <= m_frames;
            10'h00e: s_axi_rdata <= m_overruns;
            10'h010: s_axi_rdata <= {4'd0, out_w, 4'd0, out_x0};
            10'h011: s_axi_rdata <= {5'd0, out_h, 5'd0, out_y0};
            10'h012: s_axi_rdata <= out_frames;
            10'h013: s_axi_rdata <= out_underruns;
            10'h014: s_axi_rdata <= {30'd0, out_filter};
            10'h015: s_axi_rdata <= raster_checked;
            10'h016: s_axi_rdata <= raster_bad;
            10'h018: s_axi_rdata <= tc_dot;
            10'h019: s_axi_rdata <= {4'd0, tc_h_active, 4'd0, tc_h_total};
            10'h01a: s_axi_rdata <= {4'd0, tc_h_blank_end, 4'd0, tc_h_blank_start};
            10'h01b: s_axi_rdata <= {4'd0, tc_h_sync_end, 4'd0, tc_h_sync_start};
            10'h01c: s_axi_rdata <= {5'd0, tc_v_active, 5'd0, tc_v_total};
            10'h01d: s_axi_rdata <= {5'd0, tc_v_blank_end, 5'd0, tc_v_blank_start};
            10'h01e: s_axi_rdata <= {5'd0, tc_v_sync_end, 5'd0, tc_v_sync_start};
            10'h01f: s_axi_rdata <= {tc_border, 6'd0, tc_vs_neg, tc_hs_neg};
            10'h022, 10'h023: begin
                s_axi_rdata <= {23'd0, chan_out_valid[s_axi_araddr[2]], chan_out_data[8*s_axi_araddr[2] +: 8]};
                chan_out_pop[s_axi_araddr[2]] <= chan_out_valid[s_axi_araddr[2]];
            end
            10'h024: s_axi_rdata <= {16'd0, chan_in_free};
            10'h028: s_axi_rdata <= {23'd0, blk_kind, blk_count, blk_dev, blk_write, blk_pending};
            10'h03c: s_axi_rdata <= blk_ext[31:0];
            10'h03d: s_axi_rdata <= blk_ext[63:32];
            10'h03e: s_axi_rdata <= blk_resp[31:0];
            10'h03f: s_axi_rdata <= blk_resp[63:32];
            10'h040: s_axi_rdata <= blk_resp[95:64];
            10'h029: s_axi_rdata <= blk_lba;
            10'h02c: s_axi_rdata <= {31'd0, mach_run};
            10'h02d: s_axi_rdata <= mach_cfg0;
            10'h02e: s_axi_rdata <= mach_cfg1;
            10'h034: s_axi_rdata <= mach_cfg2;
            10'h035: s_axi_rdata <= mach_cfg3;
            10'h03a: s_axi_rdata <= mach_cfg4;
            10'h041: s_axi_rdata <= {30'd0, irq_en};
            10'h042: s_axi_rdata <= {30'd0, irq_src};
            10'h043: s_axi_rdata <= {22'd0, vid_axi};
            10'h045: s_axi_rdata <= {20'd0, cd_room};
            10'h036: s_axi_rdata <= mem_base[31:0];
            10'h037: s_axi_rdata <= {24'd0, mem_base[39:32]};
            10'h038: s_axi_rdata <= {16'd0, mach_peek_addr};
            10'h039: s_axi_rdata <= mach_peek_data;
            10'h02f: s_axi_rdata <= {24'd0, mach_post};
            10'h030: s_axi_rdata <= {ld_font, 11'd0, ld_addr};
            10'h032: s_axi_rdata <= {31'd0, ld_full};
            default: s_axi_rdata <= 0;
            endcase
        end
        if (rst) begin
            s_axi_rvalid <= 0;
            chan_out_pop <= 0;
            rd_buf <= 0;
        end
    end
endmodule

`default_nettype wire
