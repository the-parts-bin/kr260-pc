// The Voodoo's W by chip (scripts/patches/zsst/0002): zSST's device on a
// memory that reads zeros, triangles with W written as Glide writes it. Each
// textured pixel's W must be the texture chip's at the texture unit and the
// pixel chip's in the pixel pipeline.
//   1  broadcast only (chip select 0): both the same
//   2  broadcast, then the TREX's alone (chip select Eh, as projected
//      textures): they differ
//   3  the FBI's alone (chip select 1): the TREX keeps its value
// make -C sim voodoo-w
`timescale 1ns/1ps

module tb_voodoo_w;
    import sst1_pkg::*;

    logic clk = 0;
    logic reset_n = 0;
    always #5 clk = !clk;

    logic host_req_valid = 0, host_req_ready, host_rsp_valid;
    sst1_host_req_t host_req;
    sst1_host_rsp_t host_rsp;
    logic mem_req_valid, mem_req_ready, mem_rsp_valid = 0, mem_rsp_ready;
    sst1_mem_req_t mem_req;
    sst1_mem_rsp_t mem_rsp;
    logic busy;

    sst1_device dut (
        .clk(clk), .reset_n(reset_n),
        .init_write_enable(1'b1), .init_remap_enable(1'b0), .exact_lod(1'b1), .memory_enable(1'b1),
        .memory_writes_idle(1'b1),
        .fbi_memory_base(40'h0), .fbi_memory_size(24'h80_0000),
        .texture_memory_base(40'h80_0000), .texture_memory_size(24'h80_0000),
        .v_retrace(1'b0), .v_retrace_count(12'd0),
        .scanout_rgb565(16'd0), .scanout_rgb888(), .displayed_buffer(), .swaps_pending(),
        .swap_event(), .video_frame_count(), .video_hsync_register(), .video_vsync_register(),
        .video_backporch_register(), .video_dimensions_register(), .video_active(),
        .perf_fbi_active(),
        .host_req_valid(host_req_valid), .host_req_ready(host_req_ready), .host_req(host_req),
        .host_rsp_valid(host_rsp_valid), .host_rsp_ready(1'b1), .host_rsp(host_rsp),
        .mem_req_valid(mem_req_valid), .mem_req_ready(mem_req_ready), .mem_req(mem_req),
        .mem_rsp_valid(mem_rsp_valid), .mem_rsp_ready(mem_rsp_ready), .mem_rsp(mem_rsp),
        .debug_host_event_valid(), .debug_host_event(), .fifo_free(), .busy(busy),
        .pixels_in(), .chroma_fail(), .zfunc_fail(), .afunc_fail(), .pixels_out(),
        .last_alpha(), .last_w(),
        .perf_snapshot(1'b0), .perf_clear(1'b0), .perf_read_index(7'd0), .perf_read_data(),
        .perf_pending()
    );

    // The memory: writes taken, reads answered with zeros, in order
    logic [7:0] rsp_tag [$];
    logic       rsp_last [$];
    assign mem_req_ready = rsp_tag.size() < 64;
    assign mem_rsp.rdata = '0;
    assign mem_rsp.error = 1'b0;
    always_ff @(posedge clk) begin
        if (mem_req_valid && mem_req_ready && !mem_req.write)
            for (int i = 0; i < int'(mem_req.beats); i++) begin
                rsp_tag.push_back(mem_req.tag);
                rsp_last.push_back(i == int'(mem_req.beats) - 1);
            end
        if (mem_rsp_valid && mem_rsp_ready) begin
            mem_rsp_valid <= 0;
        end
        if ((!mem_rsp_valid || mem_rsp_ready) && rsp_tag.size() != 0) begin
            mem_rsp.tag <= rsp_tag.pop_front();
            mem_rsp.last <= rsp_last.pop_front();
            mem_rsp_valid <= 1;
        end
    end

    // What each pixel used
    logic signed [63:0] want_tex, want_pix;
    int tex_seen = 0, pix_seen = 0, errors = 0;
    always_ff @(posedge clk) begin
        if (dut.texture_sample_valid && dut.texture_sample_ready) begin
            tex_seen <= tex_seen + 1;
            if (dut.texture_sample.one_over_w != want_tex) begin
                if (errors < 4)
                    $display("  texture W %h, wanted %h", dut.texture_sample.one_over_w, want_tex);
                errors <= errors + 1;
            end
        end
        if (dut.fbi.stream_pipeline_fire) begin
            pix_seen <= pix_seen + 1;
            if (dut.fbi.pipeline_iter_w != want_pix) begin
                if (errors < 4)
                    $display("  pixel W %h, wanted %h", dut.fbi.pipeline_iter_w, want_pix);
                errors <= errors + 1;
            end
        end
    end

    task automatic wr(input logic [23:0] a, input logic [31:0] d);
        host_req.addr = a;
        host_req.wdata = d;
        host_req.be = 4'hf;
        host_req.write = 1'b1;
        host_req_valid = 1;
        do @(posedge clk); while (!host_req_ready);
        #1 host_req_valid = 0;
    endtask

    task automatic idle;
        repeat (20) @(posedge clk);
        while (busy) @(posedge clk);
        repeat (20) @(posedge clk);
    endtask

    localparam logic [23:0] CHIP_E = 24'he << 10, CHIP_1 = 24'h1 << 10;
    localparam logic [23:0] START_W = 24'h03c, DWDX = 24'h05c, DWDY = 24'h07c;

    task automatic triangle(input string name, input logic signed [63:0] tex,
                            input logic signed [63:0] pix);
        int t0, p0, e0;
        want_tex = tex;
        want_pix = pix;
        t0 = tex_seen; p0 = pix_seen; e0 = errors;
        wr(24'h008, 32'(100 << 4));     // A, then B and C
        wr(24'h00c, 32'(100 << 4));
        wr(24'h010, 32'(140 << 4));
        wr(24'h014, 32'(140 << 4));
        wr(24'h018, 32'(100 << 4));
        wr(24'h01c, 32'(140 << 4));
        wr(24'h080, 32'h0);
        idle();
        $display("%s: %0d texture samples, %0d pixels, %0d errors", name,
                 tex_seen - t0, pix_seen - p0, errors - e0);
        if (tex_seen == t0 || pix_seen == p0) begin
            $display("  no pixels");
            errors = errors + 1;
        end
    endtask

    initial begin
        repeat (20) @(posedge clk);
        #1 reset_n = 1;
        repeat (20) @(posedge clk);
        wr(24'h214, 32'h0a0);           // fbiInit1: 10 tiles
        wr(24'h218, 32'(150 << 11));    // fbiInit2
        wr(24'h104, 32'h0800_0000);     // fbzColorPath: textures on
        wr(24'h110, 32'h0000_0200);     // fbzMode: RGB writes
        wr(24'h300, 32'h0000_0001);     // textureMode: perspective
        wr(DWDX, 0);
        wr(DWDY, 0);

        wr(START_W, 32'h1000_0000);
        triangle("broadcast", 64'h1000_0000, 64'h1000_0000);

        wr(START_W, 32'h1000_0000);
        wr(START_W | CHIP_E, 32'h3000_0000);
        triangle("broadcast, then the TREX's", 64'h3000_0000, 64'h1000_0000);

        wr(START_W | CHIP_1, 32'h2000_0000);
        triangle("the FBI's alone", 64'h3000_0000, 64'h2000_0000);

        if (errors == 0)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end

    initial begin
        #5ms;
        $display("FAIL: timed out");
        $finish;
    end
endmodule
