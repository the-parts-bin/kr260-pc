// Motorola MC6845 CRT controller, as on the IBM CGA and MDA: everything
// advances on the character clock enable (cce).
//
// Per character: the memory address `ma` and the row address `ra` of the
// character being displayed, display enable, syncs and the cursor. Vertical
// sync is always 16 lines (the MC6845 ignores R3[7:4]); a horizontal sync
// width of 0 means 16 characters. Interlace (R8) is not implemented.
//
// Registers: R0 horizontal total-1, R1 displayed, R2 hsync position, R3 sync
// widths, R4 vertical total-1 (rows), R5 total adjust (lines), R6 displayed
// rows, R7 vsync position (row), R8 interlace mode, R9 max scan line,
// R10/R11 cursor start (+ blink mode in bits 6:5)/end, R12/R13 start
// address, R14/R15 cursor address, R16/R17 light pen (read only).
`default_nettype none

module crtc6845 (
    input  wire         clk,
    input  wire         rst,
    input  wire         cce,            // character clock enable

    // CPU access: a0 = 0 index register, 1 data register
    input  wire         wr,
    input  wire         rd,
    input  wire         a0,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,
    input  wire         lpen,           // light pen strobe (latches ma)

    output logic [13:0] ma,
    output logic  [4:0] ra,
    output logic        de,
    output logic        hsync,
    output logic        vsync,
    output logic        cursor,
    output logic        frame           // one cce pulse at the start of a frame
);
    logic [4:0] index;
    logic [7:0] r [0:15];
    logic [13:0] lpen_addr;

    always_ff @(posedge clk) begin
        if (wr && !a0)
            index <= wdata[4:0];
        else if (wr && a0 && index < 16)
            r[index] <= wdata;
        if (rst) begin
            index <= 0;
            for (int i = 0; i < 16; i++)
                r[i] <= 0;
        end
    end

    // Only R12-R17 can be read
    always_comb begin
        case (index)
        5'd12:   rdata = {2'b00, r[12][5:0]};
        5'd13:   rdata = r[13];
        5'd14:   rdata = {2'b00, r[14][5:0]};
        5'd15:   rdata = r[15];
        5'd16:   rdata = {2'b00, lpen_addr[13:8]};
        5'd17:   rdata = lpen_addr[7:0];
        default: rdata = 8'h00;
        endcase
    end

    wire [7:0]  h_total   = r[0];
    wire [7:0]  h_disp    = r[1];
    wire [7:0]  h_sync    = r[2];
    wire [3:0]  hs_width  = r[3][3:0];
    wire [6:0]  v_total   = r[4][6:0];
    wire [4:0]  v_adjust  = r[5][4:0];
    wire [6:0]  v_disp    = r[6][6:0];
    wire [6:0]  v_sync    = r[7][6:0];
    wire [4:0]  max_scan  = r[9][4:0];
    wire [1:0]  cur_blink = r[10][6:5];
    wire [4:0]  cur_start = r[10][4:0];
    wire [4:0]  cur_end   = r[11][4:0];
    wire [13:0] start_addr = {r[12][5:0], r[13]};
    wire [13:0] cur_addr   = {r[14][5:0], r[15]};

    logic [7:0]  hc;
    logic [6:0]  vrow;
    logic [4:0]  adj;
    logic        in_adj;
    logic [13:0] row_start;
    logic [3:0]  hs_cnt, vs_cnt;
    logic [4:0]  blink;
    logic        vdisp;

    wire line_end = hc == h_total;
    wire row_end = ra == max_scan;
    // A vsync at row 0 starts with the frame
    wire frame_next_sync = line_end && v_sync == 0 &&
        ((!in_adj && row_end && vrow == v_total && v_adjust == 0) ||
         (in_adj && adj + 1'b1 == v_adjust));


    always_ff @(posedge clk) begin
        frame <= 0;
        if (cce) begin
            hc <= line_end ? 8'd0 : hc + 1'b1;

            // Horizontal sync
            if (hc == h_sync) begin
                hsync <= 1;
                hs_cnt <= 1;
            end else if (hsync) begin
                hs_cnt <= hs_cnt + 1'b1;
                if (hs_cnt == hs_width)
                    hsync <= 0;
            end

            if (line_end) begin
                // Vertical counters
                if (in_adj) begin
                    adj <= adj + 1'b1;
                end else if (row_end) begin
                    ra <= 0;
                    row_start <= row_start + 14'(h_disp);
                    vrow <= vrow + 1'b1;
                end else begin
                    ra <= ra + 1'b1;
                end

                if ((!in_adj && row_end && vrow == v_total && v_adjust == 0) ||
                    (in_adj && adj + 1'b1 == v_adjust)) begin
                    // New frame
                    in_adj <= 0;
                    ra <= 0;
                    vrow <= 0;
                    row_start <= start_addr;
                    blink <= blink + 1'b1;
                    frame <= 1;
                end else if (!in_adj && row_end && vrow == v_total) begin
                    in_adj <= 1;
                    adj <= 0;
                    ra <= 0;
                end

                // Vertical sync: 16 lines from the start of row R7
                if (vsync) begin
                    vs_cnt <= vs_cnt + 1'b1;
                    if (vs_cnt == 15)
                        vsync <= 0;
                end
                if (!in_adj && row_end && vrow + 1'b1 == v_sync && !(vrow == v_total)) begin
                    vsync <= 1;
                    vs_cnt <= 0;
                end else if (frame_next_sync) begin
                    vsync <= 1;
                    vs_cnt <= 0;
                end
            end
        end

        if (rst) begin
            hc <= 0; vrow <= 0; ra <= 0; adj <= 0; in_adj <= 0;
            row_start <= 0; hsync <= 0; vsync <= 0; blink <= 0;
        end
    end

    always_comb begin
        ma = row_start + 14'(hc);
        vdisp = !in_adj && vrow < v_disp;
        de = hc < h_disp && vdisp;
        case (cur_blink)
        2'b00:   cursor = 1;
        2'b01:   cursor = 0;
        2'b10:   cursor = blink[3];
        default: cursor = blink[4];
        endcase
        cursor = cursor && ma == cur_addr && ra >= cur_start && ra <= cur_end && de;
    end

    always_ff @(posedge clk)
        if (lpen)
            lpen_addr <= ma;
endmodule

`default_nettype wire
