// Minimal models of UltraScale+ primitives for Verilator, enough for the
// netlists Vivado writes (write_verilog -mode funcsim) of our logic: no
// global set/reset, no inversion parameters, no timing
module FDRE #(parameter [0:0] INIT = 1'b0, parameter [0:0] IS_C_INVERTED = 1'b0,
              parameter [0:0] IS_D_INVERTED = 1'b0, parameter [0:0] IS_R_INVERTED = 1'b0)
    (output reg Q = INIT, input C, input CE, input D, input R);
    always @(posedge C) if (R) Q <= 1'b0; else if (CE) Q <= D;
endmodule
