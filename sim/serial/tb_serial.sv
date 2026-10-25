// The PC's COM port with the serial mouse behind it (rtl/serial), for
// tb_serial.cpp
`default_nettype none

module tb_serial (
    input  wire         clk,
    input  wire         rst,
    input  wire   [2:0] a,
    input  wire         rd,
    input  wire         wr,
    input  wire   [7:0] wdata,
    output wire   [7:0] rdata,
    output wire         irq,
    input  wire         mouse_valid,
    input  wire   [7:0] mouse_data,
    output wire         mouse_ready,
    output wire         tx_valid,
    output wire   [7:0] tx_data
);
    wire       rx_valid, rx_ready, dtr, rts;
    wire [7:0] rx_data;
    uart8250 uart (
        .clk, .rst, .a, .rd, .wr, .wdata, .rdata, .irq,
        .rx_valid, .rx_data, .rx_ready, .tx_valid, .tx_data,
        .dtr, .rts, .cts(1'b0), .dsr(1'b0), .ri(1'b0), .dcd(1'b0)
    );
    serial_mouse mouse (
        .clk, .rst, .in_valid(mouse_valid), .in_data(mouse_data), .in_ready(mouse_ready),
        .dtr, .rts, .rx_valid, .rx_data, .rx_ready
    );
endmodule

`default_nettype wire
