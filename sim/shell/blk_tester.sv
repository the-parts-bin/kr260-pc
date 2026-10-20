// Simulation only: exercises the disk mailbox from the machine side.
//   1. fill the buffer with a pattern, write 2 sectors at LBA 100
//   2. clear the buffer, read them back, check
//   3. read 1 sector at LBA 101 (the pattern's second half), check
// `pass` is set at the end if everything matched, `fail` on a mismatch.
`default_nettype none

module blk_tester (
    input  wire         clk,
    input  wire         rst,
    output logic        req,
    output logic        write,
    output logic  [3:0] count,
    output logic [31:0] lba,
    input  wire         done,
    input  wire         err,
    input  wire         idle,
    output logic [11:0] addr,
    output logic        we,
    output logic  [7:0] wdata,
    input  wire   [7:0] rdata,
    output logic        pass,
    output logic        fail
);
    typedef enum logic [3:0] {
        FILL, WREQ, WWAIT, CLEAR, RREQ, RWAIT, CHECK, RREQ2, RWAIT2, CHECK2, DONE
    } state_t;
    state_t st;
    logic [12:0] i;
    // Checks run two cycles behind the address (addr register + buffer
    // read latency)
    logic        chk, chk1;
    logic [11:0] chk_addr, chk_addr1;
    logic  [7:0] chk_base;      // pattern offset of buffer byte 0

    function automatic logic [7:0] pattern(logic [12:0] n);
        return 8'(n * 7 + n / 251);
    endfunction

    always_ff @(posedge clk) begin
        we <= 0;
        chk <= 0;
        chk1 <= chk;
        chk_addr1 <= chk_addr;
        if (chk1 && rdata != pattern(13'(chk_addr1) + (chk_base == 1 ? 13'd512 : 13'd0)))
            fail <= 1;

        case (st)
        FILL: begin
            addr <= i[11:0];
            wdata <= pattern(i);
            we <= 1;
            i <= i + 1'b1;
            if (i == 1023) begin
                i <= 0;
                st <= WREQ;
            end
        end
        WREQ: if (idle) begin
            req <= 1; write <= 1; count <= 2; lba <= 100;
            st <= WWAIT;
        end
        WWAIT: if (done) begin
            req <= 0;
            if (err) fail <= 1;
            st <= CLEAR;
        end
        CLEAR: begin
            addr <= i[11:0];
            wdata <= 0;
            we <= 1;
            i <= i + 1'b1;
            if (i == 4095) begin
                i <= 0;
                st <= RREQ;
            end
        end
        RREQ: if (idle) begin
            req <= 1; write <= 0; count <= 2; lba <= 100;
            st <= RWAIT;
        end
        RWAIT: if (done) begin
            req <= 0;
            if (err) fail <= 1;
            st <= CHECK;
            chk_base <= 0;
        end
        CHECK: begin
            addr <= i[11:0];
            chk <= 1;
            chk_addr <= i[11:0];
            i <= i + 1'b1;
            if (i == 1023) begin
                i <= 0;
                st <= RREQ2;
            end
        end
        RREQ2: if (idle && !chk && !chk1) begin
            req <= 1; write <= 0; count <= 1; lba <= 101;
            st <= RWAIT2;
        end
        RWAIT2: if (done) begin
            req <= 0;
            if (err) fail <= 1;
            st <= CHECK2;
            chk_base <= 1;
        end
        CHECK2: begin
            addr <= i[11:0];
            chk <= 1;
            chk_addr <= i[11:0];
            i <= i + 1'b1;
            if (i == 511) begin
                i <= 0;
                st <= DONE;
            end
        end
        DONE: if (!chk && !chk1) pass <= !fail;
        default: ;
        endcase

        if (rst) begin
            st <= FILL;
            i <= 0;
            req <= 0;
            pass <= 0;
            fail <= 0;
        end
    end
endmodule

`default_nettype wire
