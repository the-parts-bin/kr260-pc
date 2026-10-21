// Audio for a machine with 1-bit and sampled sources: a 48 kHz sample
// clock from a phase accumulator on clk; the PC speaker's level averaged
// over each sample period (so PWM sample playback comes out right); FM
// (or other) samples held and added in; a DC-blocking high-pass at the
// end, as the speaker and the card outputs are AC coupled.
`default_nettype none

module pcm_sampler #(
    parameter real CLK_HZ = 57272727.0
) (
    input  wire               clk,
    input  wire               rst,
    input  wire               speaker,      // 1-bit speaker drive
    input  wire signed [15:0] fm,           // e.g. OPL output, any rate (held)
    output logic              valid,        // 48 kHz
    output logic       [15:0] left,
    output logic       [15:0] right
);
    localparam logic [31:0] INC = 32'(longint'(48000.0 / CLK_HZ * 4294967296.0));
    // Speaker full scale (high all period) about +/- 8000
    localparam int PERIOD = int'(CLK_HZ / 48000.0);
    localparam int SPK_SCALE = 16000 * 256 / PERIOD;    // 8.8 fixed point

    logic [31:0] phase;
    logic        tick;
    logic [11:0] high, count;

    always_ff @(posedge clk) begin
        {tick, phase} <= {1'b0, phase} + {1'b0, INC};
        if (tick) begin
            high <= 12'(speaker);
            count <= 1;
        end else begin
            high <= high + 12'(speaker);
            count <= count + 1'b1;
        end
        if (rst) begin
            phase <= 0;
            tick <= 0;
            high <= 0;
            count <= 0;
        end
    end

    // At each sample: speaker average to +/- 8000, plus FM, high-passed
    // (y = x - x' + y' - y'/256, about 30 Hz)
    logic signed [17:0] x, x_d, y;
    always_ff @(posedge clk) begin
        valid <= 0;
        if (tick) begin
            logic signed [17:0] spk, nx, ny;
            spk = 18'(signed'({6'd0, high}) * SPK_SCALE / 256) - 18'sd8000;
            nx = spk + 18'(fm);
            ny = nx - x_d + y - (y >>> 8);
            x_d <= nx;
            y <= ny;
            // Saturate to 16 bits
            if (ny > 18'sd32767)
                left <= 16'h7fff;
            else if (ny < -18'sd32768)
                left <= 16'h8000;
            else
                left <= ny[15:0];
            valid <= 1;
        end
        if (rst) begin
            x_d <= 0;
            y <= 0;
            left <= 0;
        end
    end
    assign right = left;
endmodule

`default_nettype wire
