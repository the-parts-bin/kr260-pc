// ISA Plug and Play (the ISA PnP specification 1.0a) for the AT's cards:
// the initiation key, isolation, card select numbers and the configuration
// registers, for N cards, so that Windows 95's enumerator finds them. What
// the cards are is the host's: each card's 512-byte description comes in
// through the load port (pc-run, sw/pc-run/isapnp.cpp):
//
//   000-008  the serial identifier (vendor, serial number) and its checksum
//   009-1AF  the resource data (tags, the end tag last)
//   1B0-1FF  configuration registers 30h-7Fh of logical device 0 (I/O
//            bases, IRQs, DMA channels), as the card starts; 30h, the
//            activate bit, is a register of its own (set by a reset)
//
// Each card offers one configuration (its resource data lists it alone), so
// the machine's decoders keep their fixed addresses: what software may
// change is the activate bit (active[], to gate the card's decode). The
// cards start active, so DOS drivers work without a configuration utility.
// Other logical devices read 00h; registers written go to logical device 0
// only.
//
// Ports: ADDRESS 279h and WRITE_DATA A79h (write only), READ_DATA where
// register 00h puts it (203h-3FFh). Reads take effect as the strobe ends.
`default_nettype none

module isapnp #(
    parameter int N = 2
) (
    input  wire         clk,
    input  wire         rst,

    // I/O (the AT bus's byte sub-cycles)
    input  wire  [15:0] port,
    input  wire         wr,             // one clock per write
    input  wire   [7:0] wdata,
    input  wire         rd,             // high for the read's length
    output logic        sel,            // the read is ours
    output logic  [7:0] rdata,

    // The descriptions (load port, 4000h-4000h + N*200h)
    input  wire         ld_we,
    input  wire  [11:0] ld_addr,
    input  wire   [7:0] ld_data,

    // Logical device 0 of each card active (register 30h bit 0)
    output logic [N-1:0] active
);
    localparam int CW = $clog2(N > 1 ? N : 2);
    typedef enum logic [1:0] { S_WAIT, S_SLEEP, S_ISOL, S_CONFIG } cstate_t;

    // ---------------------------------------------------------------------
    // The descriptions and the configuration registers

    logic [7:0] mem [N * 512];
    logic [CW-1:0] cfg_card;            // the card in configuration (one at a time)
    logic          cfg_any;

    function automatic int at(input int c, input int off);
        return c * 512 + off;
    endfunction

    // A card is there if it has a description (a vendor ID); active as
    // register 30h says (a reset sets it: the power-up state, so an old host
    // that loads no description keeps the card)
    // Each card's serial identifier also in registers (isolation reads a
    // bit of every card's at once), the rest read through one port: a block
    // RAM
    logic [71:0]  ident [N];
    logic [N-1:0] present;
    for (genvar c = 0; c < N; c++) begin : g_present
        assign present[c] = ident[c][15:0] != 0;
    end

    // ---------------------------------------------------------------------
    // State

    logic        keyed;                 // past the initiation key
    logic  [7:0] lfsr;                  // the key's next byte
    logic  [7:0] areg;                  // the ADDRESS register
    logic  [9:0] rd_port;               // READ_DATA
    cstate_t     st [N];
    logic  [7:0] csn [N];
    logic  [7:0] ldn;                   // of the card in configuration
    logic  [6:0] iso_bit;               // isolation: the bit (0-71) and its read
    logic        iso_phase;
    logic  [8:0] res_ptr;               // resource data: the next byte

    function automatic logic [7:0] lfsr_next(input logic [7:0] v);
        return {v[0] ^ v[1], v[7:1]};
    endfunction

    // A card's serial identifier bit (byte 0 first, each from bit 0)
    function automatic logic id_bit(input int c, input logic [6:0] b);
        return ident[c][b];
    endfunction

    // During isolation: some card still isolating drives this bit (a 1)
    logic drive;
    always_comb begin
        drive = 0;
        for (int c = 0; c < N; c++)
            if (st[c] == S_ISOL && id_bit(c, iso_bit))
                drive = 1;
    end

    // ---------------------------------------------------------------------
    // Reads

    wire at_read = keyed && port[15:10] == 0 && port[9:0] == rd_port;

    // The read port: the resource data's next byte or a configuration
    // register, a clock after the address (an I/O read lasts many)
    logic [$clog2(N * 512)-1:0] raddr;
    logic [7:0] q;
    always_comb
        raddr = areg == 8'h04 ? $clog2(N * 512)'(at(int'(cfg_card), int'(res_ptr)))
                              : $clog2(N * 512)'(at(int'(cfg_card), 'h1b0 + int'(areg) - 'h30));
    always_ff @(posedge clk)
        q <= mem[raddr];

    always_comb begin
        rdata = 8'h00;
        sel = at_read;
        case (areg)
        8'h01: rdata = drive ? (iso_phase ? 8'haa : 8'h55) : 8'hff;
        8'h04: rdata = cfg_any ? q : 8'h00;
        8'h05: rdata = 8'h01;                       // resource data ready
        8'h06: rdata = cfg_any ? csn[cfg_card] : 8'h00;
        8'h07: rdata = ldn;
        8'h30: rdata = cfg_any && ldn == 0 ? {7'd0, active[cfg_card]} : 8'h00;
        default:
            if (areg >= 8'h30 && areg < 8'h80 && cfg_any && ldn == 0)
                rdata = q;
        endcase
    end

    logic rd_d;
    always_ff @(posedge clk)
        rd_d <= rd && at_read;
    wire rd_end = rd_d && !(rd && at_read);

    // ---------------------------------------------------------------------
    // Writes and the read side effects

    // A configuration register's place in the card's description
    wire [$clog2(N * 512)-1:0] cfg_widx = $clog2(N * 512)'(at(int'(cfg_card), 'h1b0 + int'(areg) - 'h30));

    // The memory's one write port: the loader's (the machine held in reset)
    // or a configuration register's
    wire cfg_we = wr && port == 16'h0a79 && keyed && areg >= 8'h30 && areg < 8'h80 &&
                  areg != 8'h30 && cfg_any && ldn == 0;
    wire ld_ok  = ld_we && 32'(ld_addr) < N * 512;
    always_ff @(posedge clk)
        if (ld_ok)
            mem[ld_addr[$clog2(N * 512)-1:0]] <= ld_data;
        else if (cfg_we)
            mem[cfg_widx] <= wdata;

    always_ff @(posedge clk) begin
        for (int c = 0; c < N; c++)
            if (ld_we && 32'(ld_addr) >= c * 512 && 32'(ld_addr) < c * 512 + 9)
                ident[c][8 * (32'(ld_addr) - c * 512) +: 8] <= ld_data;

        // ADDRESS: the key while waiting for it, else the register
        if (wr && port == 16'h0279) begin
            if (!keyed) begin
                if (wdata == lfsr) begin
                    lfsr <= lfsr_next(lfsr);
                    if (lfsr == 8'h39) begin        // the key's 32nd byte
                        keyed <= 1;
                        for (int c = 0; c < N; c++)
                            st[c] <= present[c] ? S_SLEEP : S_WAIT;
                    end
                end else
                    lfsr <= wdata == 8'h6a ? lfsr_next(8'h6a) : 8'h6a;
            end else
                areg <= wdata;
        end

        // WRITE_DATA
        if (wr && port == 16'h0a79 && keyed) begin
            case (areg)
            8'h00: rd_port <= {wdata, 2'b11};
            8'h02: begin
                if (wdata[0])
                    active <= '1;
                if (wdata[2])
                    for (int c = 0; c < N; c++)
                        csn[c] <= 0;
                if (wdata[1]) begin
                    keyed <= 0;
                    lfsr <= 8'h6a;
                    cfg_any <= 0;
                    for (int c = 0; c < N; c++)
                        st[c] <= S_WAIT;
                end
            end
            8'h03: begin                            // Wake[CSN]
                cfg_any <= 0;
                iso_bit <= 0;
                iso_phase <= 0;
                res_ptr <= 0;
                ldn <= 0;
                for (int c = 0; c < N; c++)
                    if (st[c] != S_WAIT) begin
                        if (csn[c] != wdata)
                            st[c] <= S_SLEEP;
                        else if (wdata == 0)
                            st[c] <= S_ISOL;
                        else begin
                            st[c] <= S_CONFIG;
                            cfg_card <= CW'(c);
                            cfg_any <= 1;
                        end
                    end
            end
            8'h06:                                  // the isolated card's CSN
                for (int c = 0; c < N; c++)
                    if (st[c] == S_ISOL) begin
                        csn[c] <= wdata;
                        st[c] <= S_CONFIG;
                        cfg_card <= CW'(c);
                        cfg_any <= 1;
                        res_ptr <= 0;
                    end
            8'h07: ldn <= wdata;
            8'h30: if (cfg_any && ldn == 0) active[cfg_card] <= wdata[0];
            default: ;                              // (30h-7Fh: the memory's port)
            endcase
        end

        if (rd_end) begin
            case (areg)
            8'h01: begin
                // After a bit's second read: a card with a 0 that saw
                // another drive the bus drops out
                iso_phase <= !iso_phase;
                if (iso_phase) begin
                    for (int c = 0; c < N; c++)
                        if (st[c] == S_ISOL && !id_bit(c, iso_bit) && drive)
                            st[c] <= S_SLEEP;
                    iso_bit <= iso_bit == 7'd71 ? 7'd71 : iso_bit + 1'b1;
                end
            end
            8'h04: res_ptr <= res_ptr == 9'h1af ? res_ptr : res_ptr + 1'b1;
            default: ;
            endcase
        end

        if (rst) begin
            keyed <= 0;
            lfsr <= 8'h6a;
            areg <= 0;
            rd_port <= 10'h3ff;
            cfg_any <= 0;
            cfg_card <= 0;
            ldn <= 0;
            iso_bit <= 0;
            iso_phase <= 0;
            res_ptr <= 0;
            for (int c = 0; c < N; c++) begin
                st[c] <= S_WAIT;
                csn[c] <= 0;
            end
            active <= '1;
        end
    end
endmodule

`default_nettype wire
