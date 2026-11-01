// The S3 Trio64V+ (86C765) as a PCI card (docs/M7.md): its VGA core (with
// the S3's extended registers) is rtl/video/ega with S3 = 1, 1 MB of video
// memory; here its PCI function, its decode of memory, the CPU's accesses
// a doubleword at a time.
//
// Configuration space (as 86Box's s3_pci_read/write for the Trio64V+):
// 5333:8811, revision 40h, class 030000h (a VGA); the command register's
// I/O, memory and palette snoop bits; BAR0 64 MB of memory, its top byte
// CR59 (one register: writes of either set both); the expansion ROM BAR,
// 64K (the machine's option ROM answers it: rom_hit); interrupt pin A.
//
// The memory it decodes (with the command register's memory bit):
//   A0000-BFFFF  the VGA's window (as the graphics controller maps it;
//                not while the linear framebuffer is on at more than 64K)
//   BAR0         the linear framebuffer (CR58 bit 4; its size CR58 bits
//                0-1: 64K (none: the window), 1, 2, 4 MB; 1 MB of memory
//                repeats in it), at the BAR's base
// A cycle (req until done) is up to four bytes (be), each through the
// VGA's graphics controller in turn; its I/O ports (3B0-3DF, with the I/O
// bit) are the board's byte sub-cycles, as for the ISA VGA.
`default_nettype none

module s3_trio64 #(
    parameter real CLK_HZ = 57.272727e6
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         dce25,
    input  wire         dce28,

    // I/O: the board's byte sub-cycles (3B0-3DF)
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [9:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata,
    output logic        io_sel,

    // Configuration space: the chipset's accesses of this function, a byte
    // each (cfg_wr a pulse)
    input  wire         cfg_wr,
    input  wire   [7:0] cfg_a,
    input  wire   [7:0] cfg_wdata,
    output logic  [7:0] cfg_q,

    // Memory: the cycle's address (mem_hit: the card's), the access
    input  wire  [31:0] mem_addr,
    output logic        mem_hit,
    output logic        rom_hit,        // the expansion ROM's
    input  wire         req,            // held until done
    input  wire         we,
    input  wire   [3:0] be,
    input  wire  [31:0] wdata,
    output logic        done,
    output logic [31:0] rdata,

    output logic        irq,

    // The raster
    output logic        ce,
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb,

    input  wire   [7:0] dbg_a,
    output logic  [7:0] dbg_q
);
    // ---------------------------------------------------------------------
    // Configuration space

    logic  [7:0] cmd;                   // command: I/O, memory, palette snoop
    logic [31:0] rom_bar;               // bit 0 enable, 31:16 the address
    logic  [7:0] int_line;
    logic [31:0] s3_map;                // CR59, CR5A, CR58, CR53
    wire   [7:0] cr59 = s3_map[31:24];

    always_comb
        case (cfg_a)
        8'h00: cfg_q = 8'h33;
        8'h01: cfg_q = 8'h53;
        8'h02: cfg_q = 8'h11;
        8'h03: cfg_q = 8'h88;
        8'h04: cfg_q = cmd;
        8'h06: cfg_q = 8'h00;
        8'h07: cfg_q = 8'h02;           // medium DEVSEL timing
        8'h08: cfg_q = 8'h40;
        8'h0b: cfg_q = 8'h03;           // display controller, VGA
        8'h13: cfg_q = cr59 & 8'hfc;    // BAR0: 64 MB, memory
        8'h30: cfg_q = {7'd0, rom_bar[0]};
        8'h32: cfg_q = rom_bar[23:16];
        8'h33: cfg_q = rom_bar[31:24];
        8'h3c: cfg_q = int_line;
        8'h3d: cfg_q = 8'h01;           // INTA#
        default: cfg_q = 8'h00;
        endcase

    always_ff @(posedge clk)
        if (rst) begin
            cmd <= 8'h00;
            rom_bar <= 0;
            int_line <= 0;
        end else if (cfg_wr)
            case (cfg_a)
            8'h04: cmd <= cfg_wdata & 8'h27;
            8'h30: rom_bar[0] <= cfg_wdata[0];
            8'h32: rom_bar[23:16] <= cfg_wdata;
            8'h33: rom_bar[31:24] <= cfg_wdata;
            8'h3c: int_line <= cfg_wdata;
            default: ;
            endcase

    // ---------------------------------------------------------------------
    // Decode

    wire  [7:0] cr58 = s3_map[15:8];
    wire        io_on = cmd[0];
    wire        mem_on = cmd[1];
    // The linear framebuffer: on at more than 64K, at the BAR's base
    wire        lfb_on = cr58[4] && cr58[1:0] != 0;
    logic [31:20] lfb_mask;
    always_comb
        case (cr58[1:0])
        2'd1:    lfb_mask = 12'hfff;    // 1 MB
        2'd2:    lfb_mask = 12'hffe;    // 2 MB
        default: lfb_mask = 12'hffc;    // 4 MB
        endcase
    wire        lfb_hit = mem_on && lfb_on && cr59[7:2] != 0 &&
                          (mem_addr[31:20] & lfb_mask) == {cr59[7:2], 6'd0};
    logic       win_sel;                // the VGA decodes the window's address
    wire        win_hit = mem_on && !lfb_on && mem_addr[31:20] == 0 && win_sel;
    assign mem_hit = lfb_hit || win_hit;
    assign rom_hit = mem_on && rom_bar[0] && mem_addr[31:16] == rom_bar[31:16];

    // ---------------------------------------------------------------------
    // The access, a byte at a time: a write a clock; a read held three
    // clocks (the VGA's latency), then a clock off

    typedef enum logic [1:0] { S_IDLE, S_BYTE, S_READ, S_DONE } state_t;
    state_t     st;
    logic [1:0] lane;
    logic [3:0] left;                   // the bytes still to do
    logic       c_we, c_lin;
    logic [31:0] c_wdata;
    logic [19:2] c_a;
    logic [2:0] rd_cnt;
    logic       v_wr, v_rd;
    logic [7:0] v_q;

    always_ff @(posedge clk) begin
        done <= 0;
        v_wr <= 0;
        if (rst) begin
            st <= S_IDLE;
            v_rd <= 0;
        end else
            case (st)
            S_IDLE:
                if (req && !done) begin
                    c_we <= we;
                    c_lin <= lfb_hit;
                    c_wdata <= wdata;
                    c_a <= mem_addr[19:2];
                    left <= be;
                    st <= be == 0 ? S_DONE : S_BYTE;
                end
            S_BYTE: begin
                // The lowest byte left
                logic [1:0] l;
                l = left[0] ? 2'd0 : left[1] ? 2'd1 : left[2] ? 2'd2 : 2'd3;
                lane <= l;
                left[l] <= 0;
                if (c_we) begin
                    v_wr <= 1;
                    if ((left & ~(4'b0001 << l)) == 0)
                        st <= S_DONE;
                end else begin
                    v_rd <= 1;
                    rd_cnt <= 0;
                    st <= S_READ;
                end
            end
            S_READ: begin
                rd_cnt <= rd_cnt + 1'b1;
                if (rd_cnt == 3'd3) begin
                    rdata[8 * lane +: 8] <= v_q;
                    v_rd <= 0;
                    st <= left == 0 ? S_DONE : S_BYTE;
                end
            end
            default: begin
                done <= 1;
                st <= S_IDLE;
            end
            endcase
    end

    logic v_io_sel;
    assign io_sel = v_io_sel && io_on;

    // The VGA's address: the cycle's while idle (its decode), then the byte's
    wire [19:0] v_a = st == S_IDLE ? mem_addr[19:0] : {c_a, lane};

    ega #(.VGA(1), .S3(1), .CLK_HZ(CLK_HZ)) vga (
        .clk(clk), .rst(rst), .dce14(1'b0), .dce16(1'b0), .dce25(dce25), .dce28(dce28),
        .io_wr(io_wr && io_on), .io_rd(io_rd && io_on), .io_a(io_a), .io_wdata(io_wdata),
        .io_rdata(io_rdata), .io_sel(v_io_sel), .vse46_wr(1'b0),
        .mem_wr(v_wr), .mem_rd(v_rd), .mem_lin(st == S_IDLE ? 1'b0 : c_lin), .mem_a(v_a),
        .mem_wdata(c_wdata[8 * lane +: 8]), .mem_rdata(v_q), .mem_sel(win_sel),
        .irq(), .s3_map(s3_map), .s3_bar_wr(cfg_wr && cfg_a == 8'h13), .s3_bar_d(cfg_wdata),
        .ce(ce), .hs(hs), .vs(vs), .blank(blank), .rgb(rgb),
        .test_en(1'b0), .test_a(16'd0), .test_q(),
        .dbg_a(dbg_a), .dbg_q(dbg_q)
    );
    assign irq = 0;
endmodule

`default_nettype wire
