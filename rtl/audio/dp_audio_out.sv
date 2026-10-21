// Stereo 48 kHz samples to the ZynqMP DisplayPort subsystem's live audio
// input (S_AXIS_AUDIO): IEC60958 subframes, left then right, tid = channel.
// clk is the DP audio clock (512 x 48 kHz); the DPSUB takes a subframe
// whenever it needs one (TREADY). A new sample pair is taken from the input
// at each frame, and the last one is repeated when none is waiting.
//
// Subframe (tdata): [3:0] preamble (B 0001 at the block start, M 0010 for
// left, W 0011 for right), [27:4] 24-bit sample, [28] validity, [29] user,
// [30] channel status, [31] even parity over [30:4]. Channel status: consumer
// PCM, 48 kHz (byte 3 = 2, bit 25 of the 192-frame block).
`default_nettype none

module dp_audio_out (
    input  wire         clk,
    input  wire         rst,

    input  wire         in_valid,       // a sample pair is waiting
    input  wire  [15:0] in_l,
    input  wire  [15:0] in_r,
    output logic        in_take,        // takes it

    output logic [31:0] m_axis_tdata,
    output logic        m_axis_tid,
    output logic        m_axis_tvalid,
    input  wire         m_axis_tready
);
    logic [15:0] l, r;
    logic        right;
    logic  [7:0] frame;

    wire [23:0] sample = right ? {r, 8'd0} : {l, 8'd0};
    wire        cs = frame == 8'd25;
    wire [3:0]  preamble = right ? 4'b0011 : frame == 0 ? 4'b0001 : 4'b0010;

    assign m_axis_tvalid = !rst;
    assign m_axis_tid = right;
    assign m_axis_tdata = {^{cs, sample}, cs, 2'b00, sample, preamble};

    always_ff @(posedge clk) begin
        in_take <= 0;
        if (m_axis_tvalid && m_axis_tready) begin
            right <= !right;
            if (right) begin
                frame <= frame == 8'd191 ? 8'd0 : frame + 1'b1;
                if (in_valid && !in_take) begin
                    l <= in_l;
                    r <= in_r;
                    in_take <= 1;
                end
            end
        end
        if (rst) begin
            right <= 0;
            frame <= 0;
            l <= 0;
            r <= 0;
        end
    end
endmodule

`default_nettype wire
