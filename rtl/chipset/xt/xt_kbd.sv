// PC/XT keyboard interface, as seen through the 8255 PPI: the keyboard's
// serial bytes arrive in a shift register, which raises IRQ1 when full and
// is read through port A. Port B bit 7 clears it (and holds it clear while
// set), bit 6 low holds the keyboard clock line low: held for 10 ms or more
// this resets the keyboard, which then answers with 0xAA.
//
// The bytes the keyboard would send come from the host (byte channel 0),
// at most one per byte time of the real keyboard's serial link.
`default_nettype none

module xt_kbd #(
    parameter int OSC_HZ = 14318180
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        osc_ce,          // 14.31818 MHz
    input  wire        clk_line,        // PB6: 0 holds the clock line low
    input  wire        clear,           // PB7

    input  wire        host_valid,
    input  wire  [7:0] host_data,
    output logic       host_ready,      // takes host_data

    output logic [7:0] data,
    output logic       irq
);
    localparam int RESET_HOLD = OSC_HZ / 100;   // 10 ms
    localparam int BYTE_TIME  = OSC_HZ / 1000;  // ~1 ms per byte

    logic [17:0] low_cnt;       // clock line held low
    logic [15:0] wait_cnt;      // until the next byte may arrive
    logic        reset_pending; // send 0xAA

    always_ff @(posedge clk) begin
        host_ready <= 0;

        if (osc_ce) begin
            if (!clk_line) begin
                if (low_cnt != 18'(RESET_HOLD))
                    low_cnt <= low_cnt + 1'b1;
                else
                    reset_pending <= 1;
                wait_cnt <= 16'(BYTE_TIME);
            end else begin
                low_cnt <= 0;
                if (wait_cnt != 0)
                    wait_cnt <= wait_cnt - 1'b1;
            end
        end

        if (clear) begin
            irq <= 0;
            data <= 0;
        end else if (!irq && clk_line && wait_cnt == 0) begin
            if (reset_pending) begin
                data <= 8'haa;
                irq <= 1;
                reset_pending <= 0;
                wait_cnt <= 16'(BYTE_TIME);
            end else if (host_valid) begin
                data <= host_data;
                irq <= 1;
                host_ready <= 1;
                wait_cnt <= 16'(BYTE_TIME);
            end
        end

        if (rst) begin
            irq <= 0;
            data <= 0;
            low_cnt <= 0;
            wait_cnt <= 0;
            reset_pending <= 0;
        end
    end
endmodule

`default_nettype wire
