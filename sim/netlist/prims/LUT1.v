// Minimal LUT1 for Verilator: INIT indexed by the inputs
module LUT1 #(parameter [1:0] INIT = 2'h0) (output O, input I0);
    assign O = INIT[{I0}];
endmodule
