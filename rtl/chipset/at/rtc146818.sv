// Motorola MC146818 real-time clock with 64 bytes of CMOS RAM, as in the
// PC/AT at ports 70h (index; bit 7: NMI mask, kept by the board) and 71h.
//
// Registers 0-9: seconds, alarm seconds, minutes, alarm minutes, hours,
// alarm hours, day of week, day of month, month, year; A (bit 7 update in
// progress, divider, rate), B (bit 7 SET, 6 PIE, 5 AIE, 4 UIE, 2 DM binary,
// 1 24-hour), C (IRQF, PF, AF, UF; cleared by reading), D (bit 7 VRT, valid
// RAM and time). 0Eh-3Fh: CMOS RAM.
//
// The time counts in BCD, 24-hour (the AT BIOS's settings), once a second
// from sec_tick; the update-in-progress bit is set for the 244 us before
// each update. The periodic interrupt runs at the rate of register A (the
// AT BIOS uses 1024 Hz) from the 32.768 kHz tick khz32. IRQ8 is the
// interrupt output (IRQF), level until register C is read.
//
// The host can write the CMOS RAM through the load port (ld_*) and read it
// (h_addr, h_data a clock later): the board's battery, pc-run keeps it in a
// file. After configuration the RAM holds the AT BIOS's defaults for this
// machine (the parameters), with a valid checksum; no reset clears it.

module rtc146818 #(
    parameter logic [7:0] FLOPPY_TYPES = 8'h10,     // 10h: A 360K, B none
    parameter logic [7:0] EQUIPMENT = 8'h01,        // 14h: a floppy, EGA/VGA, no 80287
    parameter int BASE_KB = 640,
    parameter int EXT_KB = 0
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        khz32,           // 32.768 kHz clock enable
    input  wire        sec_tick,        // one per second (the board's 1 Hz)

    input  wire        wr,
    input  wire        rd,              // a level is fine (side effects once)
    input  wire        a0,              // 0: index (70h), 1: data (71h)
    input  wire  [7:0] wdata,
    output logic [7:0] rdata,

    input  wire        ld_we,           // CMOS RAM from the host
    input  wire  [5:0] ld_addr,
    input  wire  [7:0] ld_data,
    input  wire  [5:0] h_addr,
    output logic [7:0] h_data,

    output logic       irq
);
    logic [7:0] ram [0:63];
    logic [5:0] index;
    logic       rd_d;

    initial begin
        logic [15:0] s;
        for (int i = 0; i < 64; i++)
            ram[i] = 0;
        ram['h00] = 8'h00;              // 00:00:00, Monday 1 January 1990
        ram['h02] = 8'h00;
        ram['h04] = 8'h00;
        ram['h06] = 8'h02;
        ram['h07] = 8'h01;
        ram['h08] = 8'h01;
        ram['h09] = 8'h90;
        ram['h0a] = 8'h26;              // 32.768 kHz, 1024 Hz periodic
        ram['h0b] = 8'h02;              // 24-hour, BCD
        ram['h0d] = 8'h80;              // valid
        ram['h10] = FLOPPY_TYPES;
        ram['h14] = EQUIPMENT;
        ram['h15] = 8'(BASE_KB);
        ram['h16] = 8'(BASE_KB >> 8);
        ram['h17] = 8'(EXT_KB);
        ram['h18] = 8'(EXT_KB >> 8);
        ram['h30] = 8'(EXT_KB);
        ram['h31] = 8'(EXT_KB >> 8);
        ram['h32] = 8'h19;              // century
        // Memory above 16 MB in 64K units (QEMU's and SeaBIOS's; a PCI
        // machine's)
        if (EXT_KB > 15360) begin
            ram['h34] = 8'((EXT_KB - 15360) / 64);
            ram['h35] = 8'((EXT_KB - 15360) / 64 >> 8);
        end
        s = 0;
        for (int i = 'h10; i <= 'h2d; i++)
            s = s + 16'(ram[i]);
        ram['h2e] = s[15:8];
        ram['h2f] = s[7:0];
    end

    // BCD increment with wrap: returns the next value and the carry
    function automatic logic [8:0] bcd_inc(logic [7:0] v, logic [7:0] last, logic [7:0] first);
        logic [7:0] n;
        if (v == last)
            return {1'b1, first};
        n = v[3:0] == 4'h9 ? {v[7:4] + 4'h1, 4'h0} : v + 8'h1;
        return {1'b0, n};
    endfunction

    function automatic logic [7:0] days_in(logic [7:0] month, logic [7:0] year);
        case (month)
        // February: a leap year when the BCD year (10 T + U) % 4 = (2 T + U) % 4 is 0
        8'h02: return 2'({year[7:4], 1'b0} + {1'b0, year[3:0]}) == 2'b00 ? 8'h29 : 8'h28;
        8'h04, 8'h06, 8'h09, 8'h11: return 8'h30;
        default: return 8'h31;
        endcase
    endfunction

    logic [12:0] uip_cnt;               // update in progress: 8 ticks of 32 kHz
    logic        uip;
    logic [14:0] div;                   // the periodic interrupt's divider
    logic        pf, af, uf;
    logic  [3:0] c_read;                // a read of C under way, and the flags it saw

    // The periodic interrupt: every 2^(rate - 1) ticks of 32 kHz (rate 6:
    // 1024 Hz); rates 1 and 2 act as 8 and 9
    wire [3:0]  rate = ram['h0a][3:0] < 3 ? ram['h0a][3:0] + 4'd7 : ram['h0a][3:0];
    wire [14:0] pmask = (15'd1 << (rate - 1'b1)) - 1'b1;
    wire        periodic = ram['h0a][3:0] != 0 && (div & pmask) == pmask;

    always_ff @(posedge clk) begin
        rd_d <= rd;
        h_data <= ram[h_addr];          // also in reset (pc-run saves then)
        if (ld_we)                      // in reset too: pc-run loads it then
            ram[ld_addr] <= ld_data;
        if (rst) begin
            index <= 0;
            pf <= 0;
            af <= 0;
            uf <= 0;
            uip <= 0;
            uip_cnt <= 0;
            c_read <= 0;
        end else begin
            if (wr) begin
                if (!a0)
                    index <= wdata[5:0];
                else if (index == 6'h0c || index == 6'h0d)
                    ;                       // read only
                else if (index == 6'h0a)
                    ram['h0a] <= {ram['h0a][7], wdata[6:0]};
                else
                    ram[index] <= wdata;
            end
            // Reading C clears the flags it returned, when the read ends
            // (the bus takes the byte at the end of the strobe)
            if (rd && !rd_d && a0 && index == 6'h0c)
                c_read <= {1'b1, pf, af, uf};
            if (!rd && rd_d && c_read[3]) begin
                if (c_read[2]) pf <= 0;
                if (c_read[1]) af <= 0;
                if (c_read[0]) uf <= 0;
                c_read <= 0;
            end

            if (khz32) begin
                div <= div + 1'b1;
                if (periodic)
                    pf <= 1;
            end
            // The update: UIP for 244 us, then a second later
            if (sec_tick && !ram['h0b][7]) begin
                uip <= 1;
                uip_cnt <= 13'd8;
            end else if (uip && khz32) begin
                if (uip_cnt == 1) begin
                    logic [8:0] s, m, h, d, mo, y;
                    uip <= 0;
                    uf <= 1;
                    s = bcd_inc(ram['h00], 8'h59, 8'h00);
                    ram['h00] <= s[7:0];
                    if (s[8]) begin
                        m = bcd_inc(ram['h02], 8'h59, 8'h00);
                        ram['h02] <= m[7:0];
                        if (m[8]) begin
                            h = bcd_inc(ram['h04], 8'h23, 8'h00);
                            ram['h04] <= h[7:0];
                            if (h[8]) begin
                                ram['h06] <= ram['h06] == 8'h07 ? 8'h01 : ram['h06] + 8'h01;
                                d = bcd_inc(ram['h07], days_in(ram['h08], ram['h09]), 8'h01);
                                ram['h07] <= d[7:0];
                                if (d[8]) begin
                                    mo = bcd_inc(ram['h08], 8'h12, 8'h01);
                                    ram['h08] <= mo[7:0];
                                    if (mo[8]) begin
                                        y = bcd_inc(ram['h09], 8'h99, 8'h00);
                                        ram['h09] <= y[7:0];
                                    end
                                end
                            end
                        end
                    end
                    if (ram['h01] == s[7:0] && ram['h03] == ram['h02] && ram['h05] == ram['h04])
                        af <= 1;
                end
                uip_cnt <= uip_cnt - 1'b1;
            end
        end
    end

    wire irqf = (pf && ram['h0b][6]) || (af && ram['h0b][5]) || (uf && ram['h0b][4]);
    assign irq = irqf;

    always_comb begin
        rdata = 8'hff;
        if (a0)
            case (index)
            6'h0a: rdata = {uip, ram['h0a][6:0]};
            6'h0c: rdata = {irqf, pf, af, uf, 4'h0};
            6'h0d: rdata = 8'h80;
            default: rdata = ram[index];
            endcase
    end
endmodule
