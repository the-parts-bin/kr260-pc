// Minimal LUT5 for Verilator: INIT indexed by the inputs
module LUT5 #(parameter [31:0] INIT = 32'h0) (output O, input I0, input I1, input I2, input I3, input I4);
    assign O = INIT[{I4, I3, I2, I1, I0}];
endmodule
