// Virtual monitor: shared frame buffer layout.
//
// The capture side writes each frame into one of three buffers in DDR,
// starting at the frame buffer base:
//
//   buffer b, line y, pixel x  at  base + b*BUF_BYTES + y*STRIDE + x*4
//
// Pixels are XRGB8888 (bits 23:16 R, 15:8 G, 7:0 B), so each 128-bit AXI
// beat holds four pixels, the leftmost in bits 31:0.
package vmon_pkg;
    localparam int MAX_W     = 2048;            // pixels per captured line
    localparam int MAX_H     = 1024;            // captured lines per frame
    localparam int STRIDE    = MAX_W * 4;       // 8 KiB per line
    localparam int BUF_BYTES = STRIDE * MAX_H;  // 8 MiB per buffer
    localparam int NBUF      = 3;
    localparam int FB_BYTES  = BUF_BYTES * NBUF;

    localparam int WORDS     = MAX_W / 4;       // 128-bit words per line
    localparam int BURST     = 16;              // beats per AXI burst

    // Byte address of line y of buffer b, relative to the base
    function automatic logic [31:0] line_offset(logic [1:0] b, logic [9:0] y);
        return 32'(b) * BUF_BYTES + 32'(y) * STRIDE;
    endfunction
endpackage
