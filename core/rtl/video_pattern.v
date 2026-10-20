// Live video source for the PS DisplayPort subsystem: generates CEA-861
// 1920x1080p60 timing (2200x1125 total, 148.5 MHz, positive syncs) and a
// test pattern on the DP live video input. Linux blends its graphics plane
// (with per-pixel alpha) on top of this.
//
// The pixel clock is the PS DP video reference clock (dp_video_ref_clk), whose
// rate Linux sets to the DRM mode's pixel clock. It is buffered here and
// returned to the PS as dp_video_in_clk, so the DP subsystem runs on the same
// clock as this generator.
//
// Patterns (ctrl[1:0]): 0 colour bars (white, yellow, cyan, green, magenta,
// red, blue, black) over the top 2/3 with a grey ramp below, 1 checkerboard,
// 2 grid, 3 flat grey; plus a bouncing square on top.
//
// ctrl (from an AXI GPIO, any clock domain; applied at the start of vertical
// blanking, so changes never tear a frame):
//   [1:0]  pattern
//   [3]    hide the square
//   [7:4]  square speed (pixels per frame horizontally, 3/4 of it vertically)
//   [31:8] square colour, 0xRRGGBB
// status: {frame[6:0], box_dy, box_dx, box_y[10:0], box_x[11:0]}, changes
//   once per frame
module video_pattern #(
    // Bit position of each component's MSB in the 36-bit live pixel. Each
    // component sits MSB-aligned in its own 12-bit lane, 8 bits used.
    parameter integer R_MSB = 35,
    parameter integer G_MSB = 23,
    parameter integer B_MSB = 11,
    parameter [31:0]  CTRL_DEFAULT = 32'hFFFFFF40
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 ref_clk CLK" *)
    input  wire        ref_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 vid_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "FREQ_HZ 148000000" *)
    output wire        vid_clk,
    output reg         hsync = 0,
    output reg         vsync = 0,
    output reg         de = 0,
    output reg  [35:0] pixel = 0,
    input  wire [31:0] ctrl,
    output wire [31:0] status
);
    // CEA-861 VIC 16: 1920x1080p60
    localparam H_ACTIVE = 1920, H_FP = 88, H_SYNC = 44, H_BP = 148;
    localparam V_ACTIVE = 1080, V_FP = 4,  V_SYNC = 5,  V_BP = 36;
    localparam H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;   // 2200
    localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;   // 1125

    localparam BOX = 120;

    // The PS-to-PL clock needs a BUFG_PS to reach the fabric clock network
    BUFG_PS clk_buf (.I(ref_clk), .O(vid_clk));

    reg [11:0] hcnt = 0;
    reg [10:0] vcnt = 0;

    always @(posedge vid_clk) begin
        if (hcnt == H_TOTAL - 1) begin
            hcnt <= 0;
            vcnt <= (vcnt == V_TOTAL - 1) ? 0 : vcnt + 1'b1;
        end else begin
            hcnt <= hcnt + 1'b1;
        end
    end

    wire frame_start = hcnt == 0 && vcnt == V_ACTIVE;   // start of vblank

    // Control word: synchronise into the video clock domain, then take it at
    // the start of vertical blanking if it has been stable for a cycle
    (* ASYNC_REG = "TRUE" *) reg [31:0] ctrl_s1 = CTRL_DEFAULT, ctrl_s2 = CTRL_DEFAULT;
    reg [31:0] ctrl_s3 = CTRL_DEFAULT, cfg = CTRL_DEFAULT;

    always @(posedge vid_clk) begin
        ctrl_s1 <= ctrl;
        ctrl_s2 <= ctrl_s1;
        ctrl_s3 <= ctrl_s2;
        if (frame_start && ctrl_s2 == ctrl_s3)
            cfg <= ctrl_s2;
    end

    wire [1:0]  pattern  = cfg[1:0];
    wire        box_on   = !cfg[3];
    wire [3:0]  speed    = cfg[7:4];
    wire [23:0] box_rgb  = cfg[31:8];

    // Bouncing box, moved once per frame. At an edge it is clamped to the
    // edge and reversed, so it never steps past it (or wraps below 0).
    wire [3:0] step_x = speed;
    wire [3:0] step_y = speed - (speed >> 2);
    reg [11:0] box_x = 100;
    reg [10:0] box_y = 100;
    reg        box_dx = 1, box_dy = 1;

    always @(posedge vid_clk) begin
        if (frame_start) begin
            if (box_dx) begin
                if (box_x + step_x >= H_ACTIVE - BOX) begin
                    box_x  <= H_ACTIVE - BOX;
                    box_dx <= 0;
                end else begin
                    box_x <= box_x + step_x;
                end
            end else begin
                if (box_x <= step_x) begin
                    box_x  <= 0;
                    box_dx <= 1;
                end else begin
                    box_x <= box_x - step_x;
                end
            end
            if (box_dy) begin
                if (box_y + step_y >= V_ACTIVE - BOX) begin
                    box_y  <= V_ACTIVE - BOX;
                    box_dy <= 0;
                end else begin
                    box_y <= box_y + step_y;
                end
            end else begin
                if (box_y <= step_y) begin
                    box_y  <= 0;
                    box_dy <= 1;
                end else begin
                    box_y <= box_y - step_y;
                end
            end
        end
    end

    reg [6:0] frame = 0;
    always @(posedge vid_clk)
        if (frame_start)
            frame <= frame + 1'b1;
    assign status = {frame, box_dy, box_dx, box_y, box_x};

    // Pattern colour for the current position (registered with the syncs)
    reg [7:0] r, g, b;
    wire [2:0] bar = hcnt / (H_ACTIVE / 8);
    wire in_box = box_on &&
                  hcnt >= box_x && hcnt < box_x + BOX &&
                  vcnt >= box_y && vcnt < box_y + BOX;

    always @(*) begin
        if (in_box) begin
            {r, g, b} = box_rgb;
        end else begin
            case (pattern)
            2'd0:
                if (vcnt < V_ACTIVE * 2 / 3) begin
                    // 75% colour bars in standard order
                    r = (bar == 0 || bar == 1 || bar == 4 || bar == 5) ? 8'd191 : 8'd0;
                    g = (bar == 0 || bar == 1 || bar == 2 || bar == 3) ? 8'd191 : 8'd0;
                    b = (bar == 0 || bar == 2 || bar == 4 || bar == 6) ? 8'd191 : 8'd0;
                end else begin
                    r = hcnt[10:3];
                    g = hcnt[10:3];
                    b = hcnt[10:3];
                end
            2'd1:   // 64-pixel checkerboard
                {r, g, b} = (hcnt[6] ^ vcnt[6]) ? 24'hc0c0c0 : 24'h303030;
            2'd2:   // grid lines every 64 pixels
                {r, g, b} = (hcnt[5:0] == 0 || vcnt[5:0] == 0) ? 24'he0e0e0 : 24'h202020;
            default:
                {r, g, b} = 24'h808080;
            endcase
        end
    end

    always @(posedge vid_clk) begin
        de    <= hcnt < H_ACTIVE && vcnt < V_ACTIVE;
        hsync <= hcnt >= H_ACTIVE + H_FP && hcnt < H_ACTIVE + H_FP + H_SYNC;
        vsync <= vcnt >= V_ACTIVE + V_FP && vcnt < V_ACTIVE + V_FP + V_SYNC;
        pixel <= 0;
        pixel[R_MSB -: 8] <= r;
        pixel[G_MSB -: 8] <= g;
        pixel[B_MSB -: 8] <= b;
    end
endmodule
