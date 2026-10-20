// Free-running cycle counter, readable from the PS through AXI GPIO
// channel 2 (lets software check the PL is loaded and clocked).
module pl_counter (
    input  wire        clk,
    input  wire        resetn,
    output reg  [31:0] count = 0
);
    always @(posedge clk) begin
        if (!resetn)
            count <= 0;
        else
            count <= count + 1'b1;
    end
endmodule
