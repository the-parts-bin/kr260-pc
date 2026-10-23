// IBM EGA (docs/M3.md), structured after its chips: sequencer, CRTC,
// graphics controller (two chips on the card, one unit here), attribute
// controller, with 256K of video RAM (four 64K planes).
//
// This is step 1, the CPU side: the I/O registers, and the CPU's reads and
// writes of video memory through the graphics controller (rotate,
// set/reset, logic function, bit mask, the latches, colour compare) and the
// sequencer (map mask, odd/even). The CPU address mapping is the
// hardware's as 86Box has it from the card's schematics: in chain odd/even
// mode CPU A0 picks the even or odd plane and is itself replaced by the
// inverted page bit (miscellaneous output bit 5), or by A16 with the 128K
// map. MartyPC (the golden model of the rest) keeps A0 there.
//
// Video RAM is one 64K x 32 RAM, a byte per plane: the CPU path on one port,
// the display fetch (all four planes at once) on the other.

module ega (
    input  wire         clk,
    input  wire         rst,

    // CPU I/O: ports 3B0-3DF. io_sel: the card answers a read of io_a.
    input  wire         io_wr,
    input  wire         io_rd,
    input  wire   [9:0] io_a,
    input  wire   [7:0] io_wdata,
    output logic  [7:0] io_rdata,
    output logic        io_sel,

    // CPU memory, A0000-BFFFF. mem_sel: the card decodes mem_a (with the
    // RAM enabled); mem_rdata is valid two cycles after mem_rd.
    input  wire         mem_wr,
    input  wire         mem_rd,
    input  wire  [19:0] mem_a,
    input  wire   [7:0] mem_wdata,
    output logic  [7:0] mem_rdata,
    output logic        mem_sel,

    // Display fetch (the CRTC side, step 2): all four planes at disp_a
    input  wire  [15:0] disp_a,
    output logic [31:0] disp_q
);

    // ---------------------------------------------------------------------
    // Registers

    logic [7:0] misc;                   // miscellaneous output (3C2)
    logic [1:0] feature;                // feature control (3xA)
    logic [4:0] seq_a;                  // sequencer (3C4/3C5)
    logic [7:0] seq [0:4];
    logic [3:0] gc_a;                   // graphics controller (3CE/3CF)
    logic [7:0] gc [0:8];
    logic       ac_ff;                  // attribute controller: 0 address, 1 data
    logic [5:0] ac_a;                   // bit 5: palette address source
    logic [5:0] ac_pal [0:15];
    logic [7:0] ac_mode, ac_overscan, ac_plane_en, ac_pan;
    logic [4:0] crtc_a;                 // CRTC (3x4/3x5)
    logic [7:0] crtc [0:24];

    wire colour = misc[0];              // CRTC and status at 3Dx, else 3Bx
    wire [9:0] crtc_base = colour ? 10'h3d0 : 10'h3b0;

    wire [3:0] map_mask    = seq[2][3:0];
    wire       ext_mem     = seq[4][1]; // more than 64K installed
    wire       seq_oe      = !seq[4][2];// odd/even writes
    wire [3:0] set_reset   = gc[0][3:0];
    wire [3:0] en_set_reset= gc[1][3:0];
    wire [3:0] col_cmp     = gc[2][3:0];
    wire [2:0] rot_count   = gc[3][2:0];
    wire [1:0] rot_fn      = gc[3][4:3];
    wire [1:0] read_map    = gc[4][1:0];
    wire [1:0] write_mode  = gc[5][1:0];
    wire       read_mode   = gc[5][3];
    wire       gc_oe       = gc[5][4];  // odd/even reads
    wire       chain_oe    = gc[6][1];
    wire [1:0] mem_map     = gc[6][3:2];
    wire [3:0] col_dc      = gc[7][3:0];
    wire [7:0] bit_mask    = gc[8];

    always_ff @(posedge clk) begin
        if (rst) begin
            misc <= 0;
            feature <= 0;
            seq_a <= 0;
            gc_a <= 0;
            ac_ff <= 0;
            ac_a <= 0;
            crtc_a <= 0;
            for (int i = 0; i < 5; i++)
                seq[i] <= 0;
            for (int i = 0; i < 9; i++)
                gc[i] <= 0;
        end else begin
            if (io_wr)
                casez (io_a)
                10'h3c0, 10'h3c1:
                    if (!ac_ff) begin
                        ac_a <= io_wdata[5:0];
                        ac_ff <= 1;
                    end else begin
                        if (ac_a[4:0] < 16) begin
                            if (!ac_a[5])
                                ac_pal[ac_a[3:0]] <= io_wdata[5:0];
                        end else
                            case (ac_a[4:0])
                            5'h10: ac_mode <= io_wdata;
                            5'h11: ac_overscan <= io_wdata;
                            5'h12: ac_plane_en <= io_wdata;
                            5'h13: ac_pan <= io_wdata;
                            default: ;
                            endcase
                        ac_ff <= 0;
                    end
                10'h3c2: misc <= io_wdata;
                10'h3c4: seq_a <= io_wdata[4:0];
                10'h3c5: if (seq_a < 5) seq[seq_a[2:0]] <= io_wdata;
                10'h3ce: gc_a <= io_wdata[3:0];
                10'h3cf: if (gc_a < 9) gc[gc_a] <= io_wdata;
                default:
                    if (io_a == crtc_base + 4)
                        crtc_a <= io_wdata[4:0];
                    else if (io_a == crtc_base + 5) begin
                        if (crtc_a < 25)
                            crtc[crtc_a] <= io_wdata;
                    end else if (io_a == crtc_base + 10)
                        feature <= io_wdata[1:0];
                endcase
            // Input status 1 resets the attribute controller's flip-flop
            if (io_rd && io_a == crtc_base + 10)
                ac_ff <= 0;
        end
    end

    // Readable registers: input status 0 and 1, CRTC start address, cursor
    // location and light pen (step 2 fills in the status bits)
    always_comb begin
        io_sel = 0;
        io_rdata = 8'hff;
        if (io_a == 10'h3c2) begin
            io_sel = 1;
            io_rdata = {1'b1, 2'b00, 1'b0, 4'hf};
        end else if (io_a == crtc_base + 10) begin
            io_sel = 1;
            io_rdata = 8'h00;
        end else if (io_a == crtc_base + 5 && crtc_a >= 5'h0c && crtc_a <= 5'h11) begin
            io_sel = 1;
            io_rdata = crtc[crtc_a];
        end
    end

    // ---------------------------------------------------------------------
    // CPU memory: the mapping

    logic [15:0] cpu_off;
    always_comb begin
        mem_sel = 0;
        case (mem_map)
        2'd0: mem_sel = mem_a[19:17] == 3'b101;         // A0000, 128K
        2'd1: mem_sel = mem_a[19:16] == 4'ha;           // A0000, 64K
        2'd2: mem_sel = mem_a[19:15] == 5'b10110;       // B0000, 32K
        2'd3: mem_sel = mem_a[19:15] == 5'b10111;       // B8000, 32K
        endcase
        mem_sel = mem_sel && misc[1];
        cpu_off = mem_map[1] ? {1'b0, mem_a[14:0]} : mem_a[15:0];
        if (chain_oe)
            cpu_off[0] = mem_map == 0 ? mem_a[16] : !misc[5];
        if (!ext_mem)
            cpu_off[15:14] = 0;
    end

    // Write data per plane (the graphics controller)
    function automatic logic [7:0] logic_fn(logic [7:0] d, logic [7:0] latch);
        case (rot_fn)
        2'd0: return (d & bit_mask) | (latch & ~bit_mask);
        2'd1: return (d | ~bit_mask) & latch;
        2'd2: return (d & bit_mask) | latch;
        default: return (d & bit_mask) ^ latch;
        endcase
    endfunction

    logic [7:0]  latch [0:3];
    logic [31:0] wr_q;
    logic [3:0]  wr_en;
    always_comb begin
        logic [7:0] rot;
        rot = 8'((({mem_wdata, mem_wdata}) >> rot_count));
        wr_en = map_mask & (seq_oe ? (4'b0101 << mem_a[0]) : 4'hf);
        for (int p = 0; p < 4; p++)
            case (write_mode)
            2'd0: wr_q[p*8 +: 8] = logic_fn(en_set_reset[p] ? {8{set_reset[p]}} : rot, latch[p]);
            2'd1: wr_q[p*8 +: 8] = latch[p];
            default: wr_q[p*8 +: 8] = logic_fn({8{mem_wdata[p]}}, latch[p]);
            endcase
        if (write_mode == 2'd3)
            wr_en = 0;
    end

    // ---------------------------------------------------------------------
    // Video RAM

    (* ram_style = "block" *) logic [31:0] vram [0:65535];
    logic [31:0] cpu_q;
    always_ff @(posedge clk) begin
        if (mem_wr && mem_sel)
            for (int p = 0; p < 4; p++)
                if (wr_en[p])
                    vram[cpu_off][p*8 +: 8] <= wr_q[p*8 +: 8];
        cpu_q <= vram[cpu_off];
    end
    always_ff @(posedge clk)
        disp_q <= vram[disp_a];

    // Reads: the latches load from all planes, then read mode 0 returns one
    // plane (odd/even: the pair's plane by A0), read mode 1 the colour
    // compare
    logic       rd_d;
    logic       rd_a0;
    always_ff @(posedge clk) begin
        rd_d <= mem_rd && mem_sel;
        rd_a0 <= mem_a[0];
        if (rd_d) begin
            logic [7:0] diff;
            for (int p = 0; p < 4; p++)
                latch[p] <= cpu_q[p*8 +: 8];
            diff = 0;
            for (int p = 0; p < 4; p++)
                diff |= (cpu_q[p*8 +: 8] ^ {8{col_cmp[p]}}) & {8{col_dc[p]}};
            if (read_mode)
                mem_rdata <= ~diff;
            else
                mem_rdata <= cpu_q[{gc_oe ? {read_map[1], rd_a0} : read_map, 3'b000} +: 8];
        end
    end

endmodule
