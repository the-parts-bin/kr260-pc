// Simulation top for the CPU harness (tb_cpu.cpp) with MCL86 in maximum
// mode as an 8088: the pin clock CLK runs at 1/16 of the core clock, as
// at 4.77 MHz in PCXT_MiSTer (where the core clock is about 21 times CLK).
// The harness decodes the bus from the S2-S0 status like an 8288.
`default_nettype none

module tb_mcl86 (
    input  wire         core_clk,
    input  wire         reset,
    input  wire   [7:0] din,
    output logic        clk_pin,        // CLK, for the harness to time bus phases
    output logic [19:0] ad,
    output logic  [7:0] dout,
    output logic  [2:0] status          // S2-S0
);
    logic [2:0] div = 0;
    always_ff @(posedge core_clk) begin
        div <= div + 1'b1;
        if (div == 7)
            clk_pin <= !clk_pin;
    end

    i8088 cpu (
        .CORE_CLK(core_clk), .CLK(clk_pin), .RESET(reset),
        .READY(1'b1), .INTR(1'b0), .NMI(1'b0),
        .ad_out(ad), .dout(dout), .din(din),
        .lock_n(), .s6_3_mux(), .s2_s0_out(status), .SEGMENT(), .biu_done(),
        .cycle_accrate(1'b1),
        .clock_cycle_counter_division_ratio(8'd0),
        .clock_cycle_counter_decrement_value(8'd1),
        .shift_read_timing(1'b0),
        .is8086(1'b0), .fake286_flags(1'b0),
        .word_read_request(), .word_write_request(), .data_bus_word_out(),
        .data_bus_word(16'd0), .word_access_possible(1'b0)
    );
endmodule

`default_nettype wire
