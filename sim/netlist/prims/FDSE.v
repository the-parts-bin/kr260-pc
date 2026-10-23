module FDSE #(parameter [0:0] INIT = 1'b1, parameter [0:0] IS_C_INVERTED = 1'b0,
              parameter [0:0] IS_D_INVERTED = 1'b0, parameter [0:0] IS_S_INVERTED = 1'b0)
    (output reg Q = INIT, input C, input CE, input D, input S);
    always @(posedge C) if (S) Q <= 1'b1; else if (CE) Q <= D;
endmodule
