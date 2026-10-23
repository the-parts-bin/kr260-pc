// Minimal LUT2 for Verilator: INIT indexed by the inputs
module LUT2 #(parameter [3:0] INIT = 4'h0) (output O, input I0, input I1);
    assign O = INIT[{I1, I0}];
endmodule
