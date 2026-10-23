// Minimal CARRY8 for Verilator: O = S ^ carry in, carry out = S ? carry in : DI;
// DUAL_CY4 starts the upper half from CI_TOP
module CARRY8 #(parameter CARRY_TYPE = "SINGLE_CY8")
    (output [7:0] CO, output [7:0] O, input CI, input CI_TOP, input [7:0] DI, input [7:0] S);
    wire [8:0] c;
    assign c[0] = CI;
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g
        wire cin = (i == 4 && CARRY_TYPE == "DUAL_CY4") ? CI_TOP : c[i];
        assign O[i] = S[i] ^ cin;
        assign c[i + 1] = S[i] ? cin : DI[i];
    end endgenerate
    assign CO = c[8:1];
endmodule
