// Byte-addressed RAM stored as 64-bit words with byte write enables, so it
// maps onto UltraRAM (4K x 72) without wasting most of each word: 640 KiB
// takes 20 UltraRAMs instead of 160 for a byte-wide array.
//
// One read/write port; rdata is the byte at addr, valid READ_LATENCY cycles
// after addr (registered pipeline, which UltraRAM needs for speed).
`default_nettype none

module byte_ram #(
    parameter int BYTES = 655360,
    parameter int READ_LATENCY = 2
) (
    input  wire         clk,
    input  wire  [19:0] addr,
    input  wire         we,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata
);
    localparam int WORDS = (BYTES + 7) / 8;

    (* ram_style = "ultra" *)
    logic [63:0] mem [0:WORDS-1];

    wire [16:0] word = addr[19:3];
    wire [2:0]  lane = addr[2:0];
    wire [7:0]  be = we ? 8'(1) << lane : 8'd0;

    // UltraRAM has no read-during-write: the read only happens when not
    // writing (the output keeps its previous value during a write)
    logic [63:0] q [READ_LATENCY];
    logic [2:0]  q_lane [READ_LATENCY];
    always_ff @(posedge clk) begin
        if (we) begin
            for (int i = 0; i < 8; i++)
                if (be[i])
                    mem[word][8*i +: 8] <= wdata;
        end else begin
            q[0] <= mem[word];
            q_lane[0] <= lane;
        end
        for (int i = 1; i < READ_LATENCY; i++) begin
            q[i] <= q[i-1];
            q_lane[i] <= q_lane[i-1];
        end
    end
    assign rdata = q[READ_LATENCY-1][8*q_lane[READ_LATENCY-1] +: 8];
endmodule

`default_nettype wire
