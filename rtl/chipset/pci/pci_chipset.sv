// The PCI machine's chipset as software sees it (docs/M7.md): an Intel
// 430HX, the 82439HX host bridge (TXC, PCI 0:0.0, 8086:1250) and the
// 82371SB PIIX3 (PCI 0:7, function 0 the ISA bridge 8086:7000, function 1
// the IDE controller 8086:7010), behind configuration mechanism #1.
//
// The board's I/O ports here:
//   CF8h-CFBh  CONFIG_ADDRESS, a doubleword (a byte access passes on)
//   CFCh-CFFh  CONFIG_DATA, the register CONFIG_ADDRESS names (bus 0; an
//              absent device reads FFh)
//   CF9h       the PIIX3's reset control (bit 2 0->1: reset; bit 1 hard)
//   92h        port A: bit 0 0->1 the CPU's fast reset, bit 1 A20
//   4D0h-4D1h  the ELCR (edge/level per IRQ; the 8259s are edge only yet)
//
// Registers with a meaning to the board: the PAM registers (59h-5Fh: per
// segment of C0000-FFFFF, bit 0 reads and bit 1 writes go to RAM, else to
// the bus: the ISA cards' ROMs, the BIOS ROM), the PIIX3's IDE decode
// enables (IDETIM 40h/42h bit 15). The rest is storage for the BIOS and
// drivers (the DRAM row boundaries, the PIRQ routes, XBCS, ...).
//
// The IDE function's bus master registers at BMIBA (16 ports, with its I/O
// space enabled), per channel at +0 and +8: command (bits 0 and 3 kept),
// status (never active, never simplex; error and interrupt cleared by
// writing 1, interrupt set as the channel's IRQ rises; the drives' DMA
// capable bits kept), the PRD table address. There is no DMA behind them:
// they make a sane controller for drivers (Windows 98's ESDI_506 left the
// primary channel to the BIOS when they read FFh: simplex, active, error).
//
// A card's function at device SLOT (with SLOT_ON): its configuration
// accesses go out (slot_wr a pulse per byte written, slot_a the register),
// its byte comes back in slot_q. A second card the same at SLOT2 (with
// SLOT2_ON).
//
// I/O as the board's byte sub-cycles: port, the byte written (a pulse per
// write), the byte read; dword: the CPU's access is a doubleword (its byte
// enables), which CONFIG_ADDRESS needs. A hard reset (CF9h) also resets
// these registers (the PAM back to the ROM); reset_cpu pulses for both.
`default_nettype none

module pci_chipset #(
    parameter int MEM_MB = 64,          // the DRB's top of memory
    parameter bit SLOT_ON = 0,
    parameter logic [4:0] SLOT = 5'd15, // (the card's device number: any)
    parameter bit SLOT2_ON = 0,
    parameter logic [4:0] SLOT2 = 5'd16
) (
    input  wire         clk,
    input  wire         rst,

    input  wire  [15:0] port,
    input  wire         dword,
    input  wire         wr,             // a pulse per byte written
    input  wire   [7:0] wdata,
    output logic        sel,            // the port is the chipset's
    output logic  [7:0] q,
    input  wire   [1:0] ide_irq,        // the IDE channels' interrupts (primary, secondary)

    output logic  [1:0] pam [0:12],     // C0000-EFFFF by 16K (0-11), F0000-FFFFF
                                        // (12): bit 0 reads, bit 1 writes to RAM
    output logic  [1:0] ide_en,         // the IDE channels decoded (primary, secondary)
    output logic [15:0] elcr,
    output logic        a20,            // port 92h's
    output logic        reset_cpu,      // a pulse: CF9h or port 92h

    output logic        slot_wr,
    output logic  [7:0] slot_a,
    output logic  [7:0] slot_wdata,
    input  wire   [7:0] slot_q,
    output logic        slot2_wr,
    input  wire   [7:0] slot2_q
);
    localparam logic [7:0] DRB = 8'(MEM_MB / 4);

    logic [31:0] cfg_addr;
    logic  [7:0] host [64];             // 82439HX 40h-7Fh
    logic  [7:0] isa [128];             // PIIX3 function 0, 40h-BFh
    logic  [7:0] ide [8];               // PIIX3 function 1, 40h-47h
    logic [15:0] host_cmd, isa_cmd, ide_cmd;
    logic  [7:0] host_lat;
    logic [31:0] ide_bmiba;
    logic  [7:0] rc, p92;
    logic  [7:0] bm_cmd [2], bm_sts [2];
    logic [31:0] bm_prd [2];
    logic  [1:0] ide_irq_d;
    logic        hard;                  // a hard reset (CF9h) pending its pulse

    // The function CONFIG_ADDRESS names (bus 0)
    wire       cfg_on = cfg_addr[31] && cfg_addr[23:16] == 0;
    wire [4:0] cfg_dev = cfg_addr[15:11];
    wire [2:0] cfg_fn = cfg_addr[10:8];
    wire       f_host = cfg_on && cfg_dev == 0 && cfg_fn == 0;
    wire       f_isa = cfg_on && cfg_dev == 7 && cfg_fn == 0;
    wire       f_ide = cfg_on && cfg_dev == 7 && cfg_fn == 1;
    wire       f_slot = SLOT_ON && cfg_on && cfg_dev == SLOT && cfg_fn == 0;
    wire       f_slot2 = SLOT2_ON && cfg_on && cfg_dev == SLOT2 && cfg_fn == 0;
    wire [7:0] reg_a = {cfg_addr[7:2], port[1:0]};

    wire p_addr = port[15:2] == 14'h033e && dword;      // CF8-CFB
    wire p_data = port[15:2] == 14'h033f;               // CFC-CFF
    wire p_rc   = port == 16'h0cf9 && !dword;
    wire p_92   = port == 16'h0092;
    wire p_elcr = port[15:1] == 15'h0268;               // 4D0-4D1
    wire p_bm   = ide_cmd[0] && ide_bmiba[15:4] != 0 && port[15:4] == ide_bmiba[15:4];
    wire bm_ch  = port[3];
    assign sel = p_addr || p_data || p_rc || p_92 || p_elcr || p_bm;

    // The common header: ID, command/status, class, header type
    function automatic logic [7:0] header(input logic [7:0] r, input logic [15:0] did,
                                          input logic [15:0] cmd, input logic [23:0] cls,
                                          input logic [7:0] rev, input logic [7:0] htype,
                                          input logic [15:0] sts);
        case (r)
        8'h00: return 8'h86;
        8'h01: return 8'h80;
        8'h02: return did[7:0];
        8'h03: return did[15:8];
        8'h04: return cmd[7:0];
        8'h05: return cmd[15:8];
        8'h06: return sts[7:0];
        8'h07: return sts[15:8];
        8'h08: return rev;
        8'h09: return cls[7:0];
        8'h0a: return cls[15:8];
        8'h0b: return cls[23:16];
        8'h0e: return htype;
        default: return 8'h00;
        endcase
    endfunction

    // The register read
    logic [7:0] cfg_q;
    always_comb begin
        cfg_q = 8'hff;
        if (f_host)
            cfg_q = reg_a >= 8'h40 && reg_a < 8'h80 ? host[reg_a[5:0]] :
                    reg_a == 8'h0d ? host_lat :
                    header(reg_a, 16'h1250, host_cmd, 24'h060000, 8'h03, 8'h00, 16'h0200);
        else if (f_isa)
            cfg_q = reg_a >= 8'h40 && reg_a < 8'hc0 ? isa[reg_a[6:0] - 7'h40] :
                    header(reg_a, 16'h7000, isa_cmd, 24'h060100, 8'h01, 8'h80, 16'h0200);
        else if (f_ide)
            cfg_q = reg_a >= 8'h40 && reg_a < 8'h48 ? ide[reg_a[2:0]] :
                    reg_a[7:2] == 6'h08 ? (reg_a[1:0] == 0 ? ide_bmiba[7:0] | 8'h01 :
                                           ide_bmiba[8 * reg_a[1:0] +: 8]) :
                    header(reg_a, 16'h7010, ide_cmd, 24'h010180, 8'h00, 8'h00, 16'h0280);
        else if (f_slot)
            cfg_q = slot_q;
        else if (f_slot2)
            cfg_q = slot2_q;
    end
    assign slot_wr = wr && p_data && f_slot && !rst && !hard;
    assign slot2_wr = wr && p_data && f_slot2 && !rst && !hard;
    assign slot_a = reg_a;
    assign slot_wdata = wdata;

    always_comb begin
        q = 8'hff;
        if (p_addr)      q = cfg_addr[8 * port[1:0] +: 8];
        else if (p_data) q = cfg_q;
        else if (p_rc)   q = rc;
        else if (p_92)   q = p92;
        else if (p_elcr) q = elcr[8 * port[0] +: 8];
        else if (p_bm)
            case (port[2:0])
            3'd0: q = bm_cmd[bm_ch];
            3'd2: q = bm_sts[bm_ch];
            3'd4, 3'd5, 3'd6, 3'd7: q = bm_prd[bm_ch][8 * port[1:0] +: 8];
            default: q = 8'h00;
            endcase
    end

    // The registers' defaults (the 430HX's and the PIIX3's datasheets)
    task automatic defaults();
        for (int i = 0; i < 64; i++)
            host[i] <= 0;
        for (int i = 0; i < 8; i++)
            host[6'h20 + i] <= DRB;     // 60-67: all rows below the top
        host[6'h32] <= 8'h02;           // 72: SMRAM
        for (int i = 0; i < 128; i++)
            isa[i] <= 0;
        isa[7'h0c] <= 8'h4d;            // 4C: ISA recovery timer
        isa[7'h0e] <= 8'h03;            // 4E: XBCS (RTC, keyboard controller)
        for (int i = 0; i < 4; i++)
            isa[7'h20 + i] <= 8'h80;    // 60-63: PIRQ routes disabled
        isa[7'h29] <= 8'h02;            // 69: top of memory
        isa[7'h30] <= 8'h80;            // 70: MBIRQ0
        isa[7'h31] <= 8'h80;            // 71: MBIRQ1
        isa[7'h36] <= 8'h0c;            // 76: MBDMA0
        isa[7'h37] <= 8'h0c;            // 77: MBDMA1
        for (int i = 0; i < 8; i++)
            ide[i] <= 0;
        host_cmd <= 16'h0006;
        isa_cmd <= 16'h0007;
        ide_cmd <= 16'h0000;
        host_lat <= 0;
        ide_bmiba <= 0;
        elcr <= 0;
        for (int c = 0; c < 2; c++) begin
            bm_cmd[c] <= 0;
            bm_sts[c] <= 0;
            bm_prd[c] <= 0;
        end
    endtask

    always_ff @(posedge clk) begin
        reset_cpu <= 0;
        if (rst || hard) begin
            defaults();
            cfg_addr <= 0;
            rc <= 0;
            p92 <= 0;
            reset_cpu <= hard && !rst;
            hard <= 0;
        end else if (wr) begin
            if (p_addr)
                cfg_addr[8 * port[1:0] +: 8] <= port[1:0] == 0 ? {wdata[7:2], 2'b00} : wdata;
            if (p_data && f_host) begin
                if (reg_a >= 8'h40 && reg_a < 8'h80)
                    host[reg_a[5:0]] <= wdata;
                else if (reg_a == 8'h04)
                    host_cmd[7:0] <= wdata & 8'h06 | 8'h06;
                else if (reg_a == 8'h0d)
                    host_lat <= wdata & 8'hf8;
            end
            if (p_data && f_isa) begin
                if (reg_a >= 8'h40 && reg_a < 8'hc0)
                    isa[reg_a[6:0] - 7'h40] <= wdata;
                else if (reg_a == 8'h04)
                    isa_cmd[7:0] <= wdata & 8'h08 | 8'h07;
            end
            if (p_data && f_ide) begin
                if (reg_a >= 8'h40 && reg_a < 8'h48)
                    ide[reg_a[2:0]] <= wdata;
                else if (reg_a == 8'h04)
                    ide_cmd[7:0] <= wdata & 8'h05;
                else if (reg_a[7:2] == 6'h08)
                    // (bits 31:16 kept as QEMU's PIIX does: SeaBIOS
                    // sizes the BAR on all 32 bits)
                    ide_bmiba[8 * reg_a[1:0] +: 8] <= reg_a[1:0] == 0 ? wdata & 8'hf0 : wdata;
            end
            if (p_rc) begin
                rc <= wdata & 8'h02;
                if (wdata[2] && !rc[2]) begin
                    if (wdata[1])
                        hard <= 1;
                    else
                        reset_cpu <= 1;
                end
            end
            if (p_92) begin
                p92 <= wdata & 8'h02;
                if (wdata[0] && !p92[0])
                    reset_cpu <= 1;
            end
            if (p_bm)
                case (port[2:0])
                3'd0: bm_cmd[bm_ch] <= wdata & 8'h09;
                3'd2: bm_sts[bm_ch] <= {1'b0, wdata[6:5], 2'b00,
                                        bm_sts[bm_ch][2:1] & ~wdata[2:1], 1'b0};
                3'd4: bm_prd[bm_ch][7:0] <= wdata & 8'hfc;
                3'd5: bm_prd[bm_ch][15:8] <= wdata;
                3'd6: bm_prd[bm_ch][23:16] <= wdata;
                3'd7: bm_prd[bm_ch][31:24] <= wdata;
                default: ;
                endcase
            if (p_elcr)
                // IRQ0-2, 8 and 13 are always edge triggered
                elcr[8 * port[0] +: 8] <= wdata & (port[0] ? 8'hde : 8'hf8);
        end
        // A channel's interrupt sets its status bit 2 (after a clear by
        // the same cycle's write: the edge wins)
        ide_irq_d <= ide_irq;
        if (!rst && !hard)
            for (int c = 0; c < 2; c++)
                if (ide_irq[c] && !ide_irq_d[c])
                    bm_sts[c][2] <= 1'b1;
    end

    // The PAM registers: 59h F0000-FFFFF (bits 5:4), 5Ah-5Fh two 16K segments
    // each (C0000 bits 1:0, C4000 bits 5:4, ...)
    always_comb begin
        for (int i = 0; i < 12; i++)
            pam[i] = host[6'h1a + i / 2][4 * (i % 2) +: 2];
        pam[12] = host[6'h19][5:4];
    end
    assign ide_en = {ide[3][7], ide[1][7]};
    assign a20 = p92[1];
endmodule

`default_nettype wire
