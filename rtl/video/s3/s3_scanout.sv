// The S3's display from the copy of video memory in DDR (docs/M7.md): at each
// line's horizontal blank, the hardware cursor's 16 bytes of the next line, if
// shown, then the line, into the VGA's line buffer a beat at a time. An AXI
// read master, bursts of at most 16 beats that keep inside 4K.
`default_nettype none

module s3_scanout #(
    parameter int AW = 22
) (
    input  wire          clk,
    input  wire          rst,
    input  wire   [39:0] base,          // (0: not set, nothing is read)

    input  wire          go,            // a clock: what follows is sampled
    input  wire          cur,           // the cursor's line too
    input  wire [AW-1:4] cur_line,
    input  wire [AW-1:4] line,
    input  wire    [8:0] beats,         // 0-256
    input  wire          bank,

    output logic         lb_wr,
    output logic   [8:0] lb_a,
    output logic         cur_wr,
    output logic [127:0] data,
    output logic         busy,
    output logic         over,          // a go during a fetch: that line is lost

    output logic  [39:0] m_axi_araddr,
    output logic   [7:0] m_axi_arlen,
    output logic   [2:0] m_axi_arsize,
    output logic   [1:0] m_axi_arburst,
    output logic   [3:0] m_axi_arcache,
    output logic   [2:0] m_axi_arprot,
    output logic         m_axi_arvalid,
    input  wire          m_axi_arready,
    input  wire  [127:0] m_axi_rdata,
    input  wire          m_axi_rlast,
    input  wire          m_axi_rvalid,
    output logic         m_axi_rready
);
    assign m_axi_arsize = 3'd4;
    assign m_axi_arburst = 2'b01;
    assign m_axi_arcache = 4'b0011;
    assign m_axi_arprot = 3'b000;

    typedef enum logic [1:0] { S_IDLE, S_ADDR, S_CUR, S_DATA } state_t;
    state_t st;
    logic          want_cur;
    logic [AW-1:4] c_line, l_line;
    logic    [8:0] left;
    logic    [7:0] a;
    logic          b;

    // This burst: up to 16 beats, to the end of the 4K
    wire [8:0] to_4k = 9'd256 - 9'(l_line[11:4]);
    wire [8:0] room = to_4k < 9'd16 ? to_4k : 9'd16;
    wire [8:0] burst = left < room ? left : room;

    assign m_axi_rready = st == S_CUR || st == S_DATA;
    assign lb_a = {b, a};
    assign lb_wr = st == S_DATA && m_axi_rvalid;
    assign cur_wr = st == S_CUR && m_axi_rvalid;
    assign data = m_axi_rdata;
    assign busy = st != S_IDLE;
    assign over = go && st != S_IDLE;

    always_ff @(posedge clk)
        if (rst) begin
            st <= S_IDLE;
            m_axi_arvalid <= 0;
        end else
            case (st)
            S_IDLE:
                if (go && base != 0) begin
                    want_cur <= cur;
                    c_line <= cur_line;
                    l_line <= line;
                    left <= beats;
                    a <= 0;
                    b <= bank;
                    st <= S_ADDR;
                end
            S_ADDR:
                if (!m_axi_arvalid) begin
                    if (want_cur) begin
                        m_axi_araddr <= base + {{(40 - AW){1'b0}}, c_line, 4'h0};
                        m_axi_arlen <= 0;
                        m_axi_arvalid <= 1;
                    end else if (left != 0) begin
                        m_axi_araddr <= base + {{(40 - AW){1'b0}}, l_line, 4'h0};
                        m_axi_arlen <= 8'(burst - 1'b1);
                        m_axi_arvalid <= 1;
                        l_line <= l_line + (AW - 4)'(burst);
                        left <= left - burst;
                    end else
                        st <= S_IDLE;
                end else if (m_axi_arready) begin
                    m_axi_arvalid <= 0;
                    st <= want_cur ? S_CUR : S_DATA;
                end
            S_CUR:
                if (m_axi_rvalid) begin
                    want_cur <= 0;
                    st <= S_ADDR;
                end
            default:
                if (m_axi_rvalid) begin
                    a <= a + 1'b1;
                    if (m_axi_rlast)
                        st <= S_ADDR;
                end
            endcase
endmodule

`default_nettype wire
