// XT-IDE adapters: an IDE device on the 8-bit XT bus, at 32 ports (300h).
//
// mode 0: XTIDE rev 1. Port A3 selects the control block, A2-A0 the
//         register. The 16-bit data register goes through a latch: reading
//         the data port returns the low byte and latches the high byte,
//         read at port 8; writing port 8 latches the high byte, which goes
//         out with the next write of the data port.
// mode 1: XTIDE rev 2, as rev 1 with A0 and A3 swapped (latch at port 1).
// mode 2: Lo-tech XT-CF in PIO8 mode: register n at port 2n, the control
//         block at 10h + 2n (alternate status / device control at 1Ch); data
//         moves a byte at a time (the drive is put in 8-bit transfer mode
//         with SET FEATURES 01h). This is the XTIDE Universal BIOS default.
`default_nettype none

module xtide (
    input  wire         clk,
    input  wire         rst,
    input  wire   [1:0] mode,

    input  wire         cs,             // port in range
    input  wire   [4:0] a,
    input  wire         ior_n,
    input  wire         iow_n,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,

    // IDE device
    output logic        ide_cs1,
    output logic        ide_cs3,
    output logic  [2:0] ide_a,
    output logic        ide_rd_n,
    output logic        ide_wr_n,
    output logic [15:0] ide_wdata,
    input  wire  [15:0] ide_rdata
);
    logic       sel_ctrl, latch;
    logic [2:0] reg_a;
    always_comb begin
        case (mode)
        2'd2: begin
            sel_ctrl = a[4];
            reg_a = a[3:1];
            latch = 0;
        end
        2'd1: begin
            sel_ctrl = a[0];
            reg_a = {a[2:1], a[3]};
            latch = !a[4] && sel_ctrl && reg_a == 3'd0;
        end
        default: begin
            sel_ctrl = a[3];
            reg_a = a[2:0];
            latch = !a[4] && sel_ctrl && reg_a == 3'd0;
        end
        endcase
    end

    logic [7:0] hi_rd, hi_wr;

    wire xt16 = mode != 2'd2;   // 16-bit data through the latch
    assign ide_cs1 = cs && !sel_ctrl && !(xt16 && a[4]);
    assign ide_cs3 = cs && sel_ctrl && !latch && !(xt16 && a[4]);
    assign ide_a = reg_a;
    assign ide_rd_n = ior_n || !(ide_cs1 || ide_cs3);
    assign ide_wr_n = iow_n || !(ide_cs1 || ide_cs3);
    assign ide_wdata = {xt16 ? hi_wr : 8'hff, wdata};
    assign rdata = cs && latch ? hi_rd : ide_rdata[7:0];

    always_ff @(posedge clk) begin
        // The device's data is valid during the read
        if (!ior_n && ide_cs1 && reg_a == 3'd0)
            hi_rd <= ide_rdata[15:8];
        if (!iow_n && cs && latch)
            hi_wr <= wdata;
        if (rst) begin
            hi_rd <= 8'hff;
            hi_wr <= 8'hff;
        end
    end
endmodule

`default_nettype wire
