// 16-bit RAM with byte write enables, stored as 64-bit words so that it maps
// onto UltraRAM (4K x 72) as byte_ram does: the AT's 640 KiB take 20
// UltraRAMs instead of most of the block RAM.
//
// One read/write port, addressed in 16-bit words; rdata is the word at addr,
// valid READ_LATENCY cycles after addr (registered pipeline, which UltraRAM
// needs for speed); rdata32 the doubleword it is in (a 32-bit bus's read). The output keeps its previous value during a write
// (UltraRAM has no read-during-write).
`default_nettype none

module word_ram #(
    parameter int WORDS = 327680,
    parameter int READ_LATENCY = 2,
    parameter logic [15:0] INIT = 16'h0000
) (
    input  wire                      clk,
    input  wire [$clog2(WORDS)-1:0]  addr,
    input  wire                [1:0] we,        // D7-0, D15-8
    input  wire               [15:0] wdata,
    output logic              [15:0] rdata,
    output logic              [31:0] rdata32    // the doubleword at addr & ~1
);
    localparam int AW = $clog2(WORDS);
    localparam int ROWS = (WORDS + 3) / 4;

    (* ram_style = "ultra" *)
    logic [63:0] mem [0:ROWS-1];

    initial
        for (int i = 0; i < ROWS; i++)
            mem[i] = {4{INIT}};

    wire [AW-3:0] row  = addr[AW-1:2];
    wire  [1:0]   lane = addr[1:0];
    wire  [7:0]   be   = 8'(we) << {lane, 1'b0};

    logic [63:0] q [READ_LATENCY];
    logic  [1:0] q_lane [READ_LATENCY];
    always_ff @(posedge clk) begin
        if (we != 0) begin
            for (int i = 0; i < 8; i++)
                if (be[i])
                    mem[row][8*i +: 8] <= wdata[8*(i%2) +: 8];
        end else begin
            q[0] <= mem[row];
            q_lane[0] <= lane;
        end
        for (int i = 1; i < READ_LATENCY; i++) begin
            q[i] <= q[i-1];
            q_lane[i] <= q_lane[i-1];
        end
    end
    assign rdata = q[READ_LATENCY-1][16*q_lane[READ_LATENCY-1] +: 16];
    assign rdata32 = q[READ_LATENCY-1][32*q_lane[READ_LATENCY-1][1] +: 32];
endmodule

`default_nettype wire
