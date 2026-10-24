// A memory behind an AXI4 slave port for simulation (the PS's DDR as
// rtl/mem/ddr_port.sv uses it): 128-bit single beats, a read answered
// LATENCY clocks after its address, a write's response LATENCY clocks after
// its data. Addresses wrap at BYTES.
`default_nettype none

module axi_mem #(
    parameter int BYTES = 16 << 20,
    parameter int LATENCY = 12              // about 200 ns at 57 MHz
) (
    input  wire           clk,
    input  wire           rst,
    input  wire    [39:0] awaddr,
    input  wire           awvalid,
    output logic          awready,
    input  wire   [127:0] wdata,
    input  wire    [15:0] wstrb,
    input  wire           wvalid,
    output logic          wready,
    output logic          bvalid,
    input  wire           bready,
    input  wire    [39:0] araddr,
    input  wire           arvalid,
    output logic          arready,
    output logic  [127:0] rdata,
    output logic          rvalid,
    input  wire           rready
);
    localparam int LINES = BYTES / 16;
    logic [127:0] mem [LINES];

    logic        aw_got, w_got;
    logic [39:0] wa;
    logic [127:0] wd;
    logic  [15:0] ws;
    int          wcnt, rcnt;
    logic [39:0] ra;
    logic        r_busy;

    assign awready = !aw_got && !bvalid;
    assign wready = !w_got && !bvalid;
    assign arready = !r_busy;

    always_ff @(posedge clk) begin
        if (rst) begin
            aw_got <= 0;
            w_got <= 0;
            bvalid <= 0;
            rvalid <= 0;
            r_busy <= 0;
        end else begin
            if (awvalid && awready) begin
                aw_got <= 1;
                wa <= awaddr;
            end
            if (wvalid && wready) begin
                w_got <= 1;
                wd <= wdata;
                ws <= wstrb;
                wcnt <= LATENCY;
            end
            if (aw_got && w_got && !bvalid) begin
                if (wcnt > 0)
                    wcnt <= wcnt - 1;
                else begin
                    for (int i = 0; i < 16; i++)
                        if (ws[i])
                            mem[wa[$clog2(BYTES)-1:4]][8*i +: 8] <= wd[8*i +: 8];
                    bvalid <= 1;
                end
            end
            if (bvalid && bready) begin
                bvalid <= 0;
                aw_got <= 0;
                w_got <= 0;
            end

            if (arvalid && arready) begin
                r_busy <= 1;
                ra <= araddr;
                rcnt <= LATENCY;
            end
            if (r_busy && !rvalid) begin
                if (rcnt > 0)
                    rcnt <= rcnt - 1;
                else begin
                    rdata <= mem[ra[$clog2(BYTES)-1:4]];
                    rvalid <= 1;
                end
            end
            if (rvalid && rready) begin
                rvalid <= 0;
                r_busy <= 0;
            end
        end
    end
endmodule

`default_nettype wire
