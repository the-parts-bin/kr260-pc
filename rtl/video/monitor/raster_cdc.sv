// Moves a raster (pixel clock enable, syncs, blanking, RGB) from a video
// card's clock domain into the capture clock domain. Pixels are queued in
// an asynchronous FIFO and come out one per destination clock while it is
// not empty, so the destination clock must be faster than the pixel rate
// (the capture clock is 100 MHz; CGA through VGA dot clocks are 14-28 MHz).
`default_nettype none

module raster_cdc (
    // Video card side
    input  wire         src_clk,
    input  wire         src_ce,
    input  wire         src_hs,
    input  wire         src_vs,
    input  wire         src_blank,
    input  wire  [23:0] src_rgb,

    // Capture side
    input  wire         clk,
    input  wire         rst,
    output logic        ce,
    output logic        hs,
    output logic        vs,
    output logic        blank,
    output logic [23:0] rgb,
    output logic        overflow,       // sticky: a pixel was lost

    // Each frame's visible pixels summed on both sides (from a vsync rising
    // edge to the next); frames compared, and those whose sums differ: a
    // crossing that corrupts pixels shows here (capture side)
    output logic [31:0] frames_checked,
    output logic [31:0] frames_bad
);
    logic        empty, full;
    logic [26:0] q;

    // Reset of the source side, from the capture side; the capture side
    // stays in reset until the source side has seen it end, so the two
    // pointers start together (else the read side could take the stale
    // write pointer it still holds and read entries never written)
    logic src_rst, src_rst_back;
    cdc_sync #(.W(1), .INIT(1'b1)) rst_sync (.clk(src_clk), .d(rst), .q(src_rst));
    cdc_sync #(.W(1), .INIT(1'b1)) rst_back (.clk(clk), .d(src_rst), .q(src_rst_back));
    wire rd_rst = rst || src_rst_back;

    async_fifo #(.W(27), .DEPTH_LOG2(4)) fifo (
        .wr_clk(src_clk), .wr_rst(src_rst),
        .wr_en(src_ce), .wr_data({src_hs, src_vs, src_blank, src_rgb}), .wr_full(full), .wr_count(),
        .rd_clk(clk), .rd_rst(rd_rst),
        .rd_en(!empty), .rd_data(q), .rd_empty(empty)
    );

    logic lost = 0;
    always_ff @(posedge src_clk)
        if (src_rst)
            lost <= 0;
        else if (src_ce && full)
            lost <= 1;
    cdc_sync lost_sync (.clk(clk), .d(lost), .q(overflow));

    always_ff @(posedge clk) begin
        ce <= !empty && !rd_rst;
        if (!empty)
            {hs, vs, blank, rgb} <= q;
    end

    // The checksums: source side, its frame's sum handed over with a toggle
    logic [31:0] s_sum = 0, s_frame = 0;
    logic        s_vs_d = 0, s_tog = 0;
    always_ff @(posedge src_clk)
        if (src_ce) begin
            s_vs_d <= src_vs;
            if (src_vs && !s_vs_d) begin
                s_frame <= s_sum;
                s_tog <= !s_tog;
                s_sum <= 0;
            end else if (!src_blank)
                s_sum <= s_sum + {8'd0, src_rgb};
        end
    logic s_pulse;
    cdc_toggle sum_cdc (.clk(clk), .toggle(s_tog), .pulse(s_pulse));
    // (s_frame is stable for a frame after its toggle)
    logic [31:0] s_frame_c;
    always_ff @(posedge clk) s_frame_c <= s_frame;

    // Capture side, the same over the FIFO's output; the pairs compared in
    // order, whichever side is first
    logic [31:0] d_sum = 0, d_frame = 0, s_got = 0;
    logic        d_vs_d = 0, d_have = 0, s_have = 0;
    always_ff @(posedge clk) begin
        logic dh, sh;
        dh = d_have;
        sh = s_have;
        // a pair in: compared (before this clock's new sums go in)
        if (dh && sh) begin
            frames_checked <= frames_checked + 1'b1;
            if (d_frame != s_got)
                frames_bad <= frames_bad + 1'b1;
            dh = 0;
            sh = 0;
        end
        if (ce) begin
            d_vs_d <= vs;
            if (vs && !d_vs_d) begin
                d_frame <= d_sum;
                dh = 1;
                d_sum <= 0;
            end else if (!blank)
                d_sum <= d_sum + {8'd0, rgb};
        end
        if (s_pulse) begin
            s_got <= s_frame_c;
            sh = 1;
        end
        d_have <= dh;
        s_have <= sh;
        if (rd_rst) begin
            d_have <= 0;
            s_have <= 0;
            frames_checked <= 0;
            frames_bad <= 0;
        end
    end
endmodule

`default_nettype wire
