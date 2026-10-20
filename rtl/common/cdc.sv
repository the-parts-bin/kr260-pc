// Clock domain crossing helpers.
`default_nettype none

// Two-flop synchroniser for single bits or quasi-static buses (values that
// only change while nothing samples them, e.g. configuration registers).
module cdc_sync #(
    parameter int W = 1,
    parameter logic [W-1:0] INIT = '0
) (
    input  wire          clk,
    input  wire  [W-1:0] d,
    output logic [W-1:0] q
);
    (* ASYNC_REG = "TRUE" *) logic [W-1:0] s1 = INIT, s2 = INIT;
    always_ff @(posedge clk) begin
        s1 <= d;
        s2 <= s1;
    end
    assign q = s2;
endmodule

// Toggle-based event crossing: each change of `toggle` in the source domain
// gives one `pulse` in the destination domain. Data that travels with the
// event must be held stable by the source until it toggles again, which the
// callers guarantee by spacing events far apart.
module cdc_toggle (
    input  wire  clk,
    input  wire  toggle,
    output logic pulse
);
    (* ASYNC_REG = "TRUE" *) logic s1 = 0, s2 = 0;
    logic s3 = 0;
    always_ff @(posedge clk) begin
        s1 <= toggle;
        s2 <= s1;
        s3 <= s2;
    end
    assign pulse = s2 ^ s3;
endmodule

`default_nettype wire
