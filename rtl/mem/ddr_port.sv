// The emulated machine's memory in DDR (guest RAM beyond what UltraRAM
// holds), through an AXI4 master on a PS HP port, in the machine's clock
// domain (docs/M5.md, PLAN.md section 2.2).
//
// The machine asks for 16-byte lines: req (held until done), an offset into
// the guest RAM window (from base), and for a write the data with byte
// enables. done pulses when the line has been read (rdata) or written (the
// write response came back, so a later read sees it). Each access is one
// 128-bit AXI beat.
//
// The last line read is kept: reads in it (sequential code, a word's two
// halves) are answered the next clock without going to DDR; writes update
// it. Only the machine writes guest RAM while it runs; flush (the machine's
// reset) forgets the line, as the host may have changed the memory.
//
// With no window (base 0: software has not set it) nothing goes to DDR:
// reads return FFh, writes are dropped, rather than writing the PS's memory
// at address 0.
`default_nettype none

module ddr_port #(
    parameter int AW = 26                   // the window: 64 MiB
) (
    input  wire           clk,
    input  wire           rst,
    input  wire    [39:0] base,             // the window in the PS's address space
    input  wire           flush,

    input  wire           req,
    input  wire           we,
    input  wire  [AW-1:4] line,
    input  wire    [15:0] wbe,
    input  wire   [127:0] wdata,
    output logic          done,
    output logic  [127:0] rdata,

    // AXI4 master, 128 bit
    output logic   [39:0] m_axi_awaddr,
    output logic    [7:0] m_axi_awlen,
    output logic    [2:0] m_axi_awsize,
    output logic    [1:0] m_axi_awburst,
    output logic    [3:0] m_axi_awcache,
    output logic    [2:0] m_axi_awprot,
    output logic          m_axi_awvalid,
    input  wire           m_axi_awready,
    output logic  [127:0] m_axi_wdata,
    output logic   [15:0] m_axi_wstrb,
    output logic          m_axi_wlast,
    output logic          m_axi_wvalid,
    input  wire           m_axi_wready,
    input  wire     [1:0] m_axi_bresp,
    input  wire           m_axi_bvalid,
    output logic          m_axi_bready,
    output logic   [39:0] m_axi_araddr,
    output logic    [7:0] m_axi_arlen,
    output logic    [2:0] m_axi_arsize,
    output logic    [1:0] m_axi_arburst,
    output logic    [3:0] m_axi_arcache,
    output logic    [2:0] m_axi_arprot,
    output logic          m_axi_arvalid,
    input  wire           m_axi_arready,
    input  wire   [127:0] m_axi_rdata,
    input  wire     [1:0] m_axi_rresp,
    input  wire           m_axi_rlast,
    input  wire           m_axi_rvalid,
    output logic          m_axi_rready
);
    // Single beats of 16 bytes, normal non-cacheable bufferable memory
    assign m_axi_awlen = 0;
    assign m_axi_awsize = 3'd4;
    assign m_axi_awburst = 2'b01;
    assign m_axi_awcache = 4'b0011;
    assign m_axi_awprot = 3'b000;
    assign m_axi_wlast = 1;
    assign m_axi_arlen = 0;
    assign m_axi_arsize = 3'd4;
    assign m_axi_arburst = 2'b01;
    assign m_axi_arcache = 4'b0011;
    assign m_axi_arprot = 3'b000;

    typedef enum logic [1:0] { S_IDLE, S_READ, S_WRITE, S_DONE } state_t;
    state_t st;

    // The line kept
    logic          kept;
    logic [AW-1:4] kept_line;
    logic  [127:0] kept_data;

    wire [39:0] addr = base + {{(40 - AW){1'b0}}, line, 4'h0};
    wire        hit = kept && kept_line == line;

    // A line with the write's bytes merged in
    function automatic logic [127:0] merge(logic [127:0] old, logic [127:0] d, logic [15:0] be);
        for (int i = 0; i < 16; i++)
            if (be[i])
                old[8*i +: 8] = d[8*i +: 8];
        return old;
    endfunction

    always_ff @(posedge clk) begin
        done <= 0;
        if (rst) begin
            st <= S_IDLE;
            kept <= 0;
            m_axi_awvalid <= 0;
            m_axi_wvalid <= 0;
            m_axi_bready <= 0;
            m_axi_arvalid <= 0;
            m_axi_rready <= 0;
        end else begin
            if (flush)
                kept <= 0;
            case (st)
            S_IDLE:
                if (req && !done && !flush) begin
                    if (base == 0) begin
                        rdata <= '1;
                        done <= 1;
                        st <= S_DONE;
                    end else if (!we && hit) begin
                        rdata <= kept_data;
                        done <= 1;
                        st <= S_DONE;
                    end else if (!we) begin
                        m_axi_araddr <= addr;
                        m_axi_arvalid <= 1;
                        m_axi_rready <= 1;
                        st <= S_READ;
                    end else begin
                        m_axi_awaddr <= addr;
                        m_axi_awvalid <= 1;
                        m_axi_wdata <= wdata;
                        m_axi_wstrb <= wbe;
                        m_axi_wvalid <= 1;
                        m_axi_bready <= 1;
                        if (hit)
                            kept_data <= merge(kept_data, wdata, wbe);
                        st <= S_WRITE;
                    end
                end
            S_READ: begin
                if (m_axi_arready)
                    m_axi_arvalid <= 0;
                if (m_axi_rvalid) begin
                    m_axi_rready <= 0;
                    rdata <= m_axi_rdata;
                    kept <= 1;
                    kept_line <= line;
                    kept_data <= m_axi_rdata;
                    done <= 1;
                    st <= S_DONE;
                end
            end
            S_WRITE: begin
                if (m_axi_awready)
                    m_axi_awvalid <= 0;
                if (m_axi_wready)
                    m_axi_wvalid <= 0;
                if (m_axi_bvalid) begin
                    m_axi_bready <= 0;
                    done <= 1;
                    st <= S_DONE;
                end
            end
            default:                    // the machine drops req after done
                if (!req)
                    st <= S_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
