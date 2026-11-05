// The S3's video memory in DDR (docs/M7.md): every write of it, the CPU's and
// the graphics engine's, also goes here, as rows of 8 bytes with their byte
// enables. They are gathered into 16-byte lines and queued for an AXI master: a
// line goes when a write falls in another, or after IDLE clocks without one.
// Lines are posted, up to OUTSTANDING without their responses, one ID so in
// order: a CPU clearing video memory comes faster than one line's round trip
// (waiting for each one cost 1.6% of a simulated boot at 12 clocks' latency;
// posted, at 24, the queue never filled).
// idle: all of them answered. A read (rd_req until rd_done, a row) sends what is
// gathered, waits for idle, so it sees every write before it.
//
// A write in the VGA can't wait once it has started, so every w_valid is taken:
// room says whether to start one, with SLACK places left for those already on
// their way. Reset with the shell, not the machine: video memory outlives the
// machine's reset, and the port's transaction is not to be cut short.
`default_nettype none

module s3_vram_mirror #(
    parameter int AW = 22,              // the memory: 4 MB
    parameter int DEPTH_LOG2 = 6,
    parameter int IDLE = 16,
    parameter int SLACK = 4,
    parameter int OUTSTANDING = 16
) (
    input  wire          clk,
    input  wire          rst,

    input  wire          w_valid,
    output logic         room,
    input  wire [AW-1:3] w_row,
    input  wire    [7:0] w_be,
    input  wire   [63:0] w_data,
    output logic         idle,

    input  wire          rd_req,
    input  wire [AW-1:3] rd_row,
    output logic  [63:0] rd_q,
    output logic         rd_done,

    // The window in the PS's address space (0: not set, nothing goes out)
    input  wire   [39:0] base,

    output logic  [39:0] m_axi_awaddr,
    output logic   [7:0] m_axi_awlen,
    output logic   [2:0] m_axi_awsize,
    output logic   [1:0] m_axi_awburst,
    output logic   [3:0] m_axi_awcache,
    output logic   [2:0] m_axi_awprot,
    output logic         m_axi_awvalid,
    input  wire          m_axi_awready,
    output logic [127:0] m_axi_wdata,
    output logic  [15:0] m_axi_wstrb,
    output logic         m_axi_wlast,
    output logic         m_axi_wvalid,
    input  wire          m_axi_wready,
    input  wire          m_axi_bvalid,
    output logic         m_axi_bready,
    output logic  [39:0] m_axi_araddr,
    output logic   [7:0] m_axi_arlen,
    output logic   [2:0] m_axi_arsize,
    output logic   [1:0] m_axi_arburst,
    output logic   [3:0] m_axi_arcache,
    output logic   [2:0] m_axi_arprot,
    output logic         m_axi_arvalid,
    input  wire          m_axi_arready,
    input  wire  [127:0] m_axi_rdata,
    input  wire          m_axi_rvalid,
    output logic         m_axi_rready
);
    localparam int LW = AW - 4;
    localparam int W = LW + 16 + 128;

    // The line being gathered
    logic          g_valid;
    logic [LW-1:0] g_line;
    logic   [15:0] g_be;
    logic  [127:0] g_data;
    logic    [4:0] g_wait;

    // The queue
    (* ram_style = "block" *) logic [W-1:0] q [0:(1 << DEPTH_LOG2) - 1];
    logic [DEPTH_LOG2:0] q_wr, q_rd;
    wire [DEPTH_LOG2:0] q_used = q_wr - q_rd;
    wire  q_full = q_used[DEPTH_LOG2];
    wire  q_empty = q_used == 0;

    assign room = q_used < (DEPTH_LOG2 + 1)'((1 << DEPTH_LOG2) - SLACK);

    // (a register first: the VGA's RAM address is a tight path)
    logic          r_valid;
    logic [AW-1:3] r_row;
    logic    [7:0] r_be;
    logic   [63:0] r_data;
    always_ff @(posedge clk) begin
        r_valid <= w_valid && !rst;
        r_row <= w_row;
        r_be <= w_be;
        r_data <= w_data;
    end

    wire [LW-1:0] w_line = r_row[AW-1:4];
    wire   [15:0] w_be16 = r_row[3] ? {r_be, 8'd0} : {8'd0, r_be};
    wire  [127:0] w_d128 = {r_data, r_data};
    wire          w_other = g_valid && g_line != w_line;
    wire          w_fire = r_valid;
    wire          time_up = g_valid && !r_valid && (5'(IDLE - 1) == g_wait || rd_req) && !q_full;
    wire          push = (w_fire && w_other) || time_up;

    logic [127:0] merged;
    always_comb begin
        merged = g_data;
        for (int b = 0; b < 16; b++)
            if (w_be16[b])
                merged[8 * b +: 8] = w_d128[8 * b +: 8];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            g_valid <= 0;
            g_be <= 0;
            g_wait <= 0;
            q_wr <= 0;
        end else begin
            if (push) begin
                q[q_wr[DEPTH_LOG2-1:0]] <= {g_line, g_be, g_data};
                q_wr <= q_wr + 1'b1;
            end
            if (w_fire) begin
                g_valid <= 1;
                g_line <= w_line;
                g_be <= (w_other ? 16'd0 : g_be) | w_be16;
                g_data <= merged;
                g_wait <= 0;
            end else if (time_up) begin
                g_valid <= 0;
                g_be <= 0;
            end else if (g_valid && 5'(IDLE - 1) != g_wait)
                g_wait <= g_wait + 1'b1;
        end
    end

    // Out, a line every couple of clocks
    assign m_axi_awlen = 0;
    assign m_axi_awsize = 3'd4;
    assign m_axi_awburst = 2'b01;
    assign m_axi_awcache = 4'b0011;
    assign m_axi_awprot = 3'b000;
    assign m_axi_wlast = 1;
    assign m_axi_bready = 1;

    logic         have;
    logic [W-1:0] head;
    logic   [5:0] in_flight;
    wire          aw_free = !m_axi_awvalid || m_axi_awready;
    wire          w_free = !m_axi_wvalid || m_axi_wready;
    wire          send = have && aw_free && w_free && in_flight < 6'(OUTSTANDING);
    wire          on = base != 0;
    wire          answer = m_axi_bvalid && m_axi_bready;

    always_ff @(posedge clk)
        if (rst) begin
            have <= 0;
            q_rd <= 0;
            in_flight <= 0;
            m_axi_awvalid <= 0;
            m_axi_wvalid <= 0;
        end else begin
            if (m_axi_awready)
                m_axi_awvalid <= 0;
            if (m_axi_wready)
                m_axi_wvalid <= 0;
            if (send) begin
                m_axi_awaddr <= base + {{(40 - AW){1'b0}}, head[W-1 -: LW], 4'h0};
                m_axi_wstrb <= head[143:128];
                m_axi_wdata <= head[127:0];
                m_axi_awvalid <= on;
                m_axi_wvalid <= on;
                have <= 0;
            end
            if ((!have || send) && !q_empty) begin
                head <= q[q_rd[DEPTH_LOG2-1:0]];
                q_rd <= q_rd + 1'b1;
                have <= 1;
            end
            in_flight <= in_flight + 6'(send && on) - 6'(answer);
        end

    assign idle = !r_valid && !g_valid && q_empty && !have && in_flight == 0
                  && !m_axi_awvalid && !m_axi_wvalid;

    // A read, one at a time
    assign m_axi_arlen = 0;
    assign m_axi_arsize = 3'd4;
    assign m_axi_arburst = 2'b01;
    assign m_axi_arcache = 4'b0011;
    assign m_axi_arprot = 3'b000;

    typedef enum logic [1:0] { R_IDLE, R_DATA, R_END } rstate_t;
    rstate_t rst_st;
    always_ff @(posedge clk) begin
        rd_done <= 0;
        if (rst) begin
            rst_st <= R_IDLE;
            m_axi_arvalid <= 0;
            m_axi_rready <= 0;
        end else
            case (rst_st)
            R_IDLE:
                if (rd_req) begin
                    if (!on) begin
                        rd_q <= '1;
                        rd_done <= 1;
                        rst_st <= R_END;
                    end else if (idle) begin
                        m_axi_araddr <= base + {{(40 - AW){1'b0}}, rd_row[AW-1:4], 4'h0};
                        m_axi_arvalid <= 1;
                        m_axi_rready <= 1;
                        rst_st <= R_DATA;
                    end
                end
            R_DATA: begin
                if (m_axi_arready)
                    m_axi_arvalid <= 0;
                if (m_axi_rvalid) begin
                    m_axi_rready <= 0;
                    rd_q <= rd_row[3] ? m_axi_rdata[127:64] : m_axi_rdata[63:0];
                    rd_done <= 1;
                    rst_st <= R_END;
                end
            end
            default:                    // (the asker drops rd_req after rd_done)
                if (!rd_req)
                    rst_st <= R_IDLE;
            endcase
    end
endmodule

`default_nettype wire
