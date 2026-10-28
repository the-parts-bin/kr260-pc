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
    output logic        overflow        // sticky: a pixel was lost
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
endmodule

`default_nettype wire
