// Minimal LUT3 for Verilator: INIT indexed by the inputs
module LUT3 #(parameter [7:0] INIT = 8'h0) (output O, input I0, input I1, input I2);
    assign O = INIT[{I2, I1, I0}];
endmodule
