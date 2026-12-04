// The Voodoo's texture writes gathered (scripts/patches/zsst/0004): what reaches
// the memory, and that no texture read overtakes a write.
//   1  eight doublewords in a row: two full 16-byte writes
//   2  one doubleword alone: written after a pause
//   3  a doubleword, then a triangle at once: written before any texture read
// make -C sim voodoo-up
`timescale 1ns/1ps

module tb_voodoo_up;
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

    // What reaches the memory
    int up_writes = 0, up_bytes = 0, tex_reads = 0, read_before_write = 0;
    logic [127:0] last_data;
    logic [39:0] last_addr;
    always_ff @(posedge clk)
        if (mem_req_valid && mem_req_ready) begin
            if (mem_req.source == SST1_MEM_TEX_UPLOAD) begin
                up_writes <= up_writes + 1;
                up_bytes <= up_bytes + $countones(mem_req.wstrb);
                last_data <= mem_req.wdata;
                last_addr <= mem_req.addr;
            end else if (mem_req.source == SST1_MEM_TEXTURE) begin
                tex_reads <= tex_reads + 1;
                if (up_writes < want_before_read)
                    read_before_write <= read_before_write + 1;
            end
        end
    int want_before_read = 0;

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

    int errors = 0;
    task automatic check(input string what, input int got, input int want);
        $display("%s: %0d (wanted %0d)", what, got, want);
        if (got != want)
            errors = errors + 1;
    endtask

    localparam logic [23:0] TEX = 24'h80_0000;

    initial begin
        repeat (20) @(posedge clk);
        #1 reset_n = 1;
        repeat (20) @(posedge clk);
        wr(24'h214, 32'h0a0);
        wr(24'h218, 32'(150 << 11));
        wr(24'h104, 32'h0800_0000);     // fbzColorPath: textures on
        wr(24'h110, 32'h0000_0200);
        wr(24'h300, 32'h0000_0801);     // textureMode: 16 bits, perspective
        wr(24'h03c, 32'h1000_0000);
        wr(24'h05c, 0);
        wr(24'h07c, 0);
        idle();

        for (int i = 0; i < 8; i++)
            wr(TEX + 24'(i * 4), 32'h1111_0000 + 32'(i));
        idle();
        check("eight doublewords: writes", up_writes, 2);
        check("eight doublewords: bytes", up_bytes, 32);
        if (last_data != {32'h1111_0007, 32'h1111_0006, 32'h1111_0005, 32'h1111_0004}) begin
            $display("  second row %h", last_data);
            errors = errors + 1;
        end
        if (last_addr[3:0] != 0 || last_addr != 40'h80_0010) begin
            $display("  second row at %h", last_addr);
            errors = errors + 1;
        end

        wr(TEX + 24'h40, 32'h2222_0000);
        idle();
        check("one doubleword: writes", up_writes, 3);
        check("one doubleword: bytes", up_bytes, 36);

        want_before_read = 4;
        wr(TEX + 24'h80, 32'h3333_0000);
        wr(24'h008, 32'(100 << 4));     // a triangle straight after
        wr(24'h00c, 32'(100 << 4));
        wr(24'h010, 32'(140 << 4));
        wr(24'h014, 32'(140 << 4));
        wr(24'h018, 32'(100 << 4));
        wr(24'h01c, 32'(140 << 4));
        wr(24'h080, 32'h0);
        idle();
        check("write then triangle: writes", up_writes, 4);
        check("texture reads before that write", read_before_write, 0);
        if (tex_reads == 0) begin
            $display("  no texture reads");
            errors = errors + 1;
        end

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
