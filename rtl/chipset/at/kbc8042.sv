// The PC/AT keyboard controller (an 8042 running IBM's firmware) with the
// keyboard behind it, at ports 60h (data) and 64h (status, commands).
//
// Status (64h): bit 0 output buffer full, 1 input buffer full (always
// empty here: commands complete at once), 2 system flag, 3 last write was a
// command, 4 keyboard not inhibited.
// Command byte: bit 0 IRQ1 on output, 2 system flag, 4 keyboard disabled,
// 6 translation (the host's scancodes come translated, set 1, as for the
// XT).
// Controller commands: 20h/60h read/write the command byte, AAh self test
// (55h), ABh interface test (00h), ADh/AEh disable/enable the keyboard,
// C0h input port, D0h/D1h read/write the output port (bit 0 0: CPU reset,
// bit 1 A20), DDh/DFh A20 off/on, E0h test inputs, F0h-FFh pulse output
// port bits (FEh: the CPU reset the AT BIOS uses to leave protected mode).
// The keyboard sends AAh (its power-on self test passed) when first enabled
// (AEh). Keyboard commands (data written to 60h): FFh reset (FAh, AAh), F2h
// identify (FAh, ABh, 41h translated), EDh/F3h with a parameter (FAh each),
// EEh echo, F4h/F5h and the rest (FAh).
//
// Bytes for the CPU queue in a FIFO; the next one is loaded into the output
// buffer some time after 60h is read. The keyboard's answers come KBD_CLKS
// after its command and after each other (about 1 ms: the keyboard's serial
// line); the AT BIOS reads and drops what is in the output buffer while it
// sends a command, so an answer there at once would be lost.

module kbc8042 #(
    parameter int KBD_CLKS = 57272      // 1 ms at 57.27 MHz
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        wr,
    input  wire        rd,              // a level is fine (side effects once)
    input  wire        a2,              // 0: 60h, 1: 64h
    input  wire  [7:0] wdata,
    output logic [7:0] rdata,

    // Scancodes from the host (set 1)
    input  wire        kbd_valid,
    input  wire  [7:0] kbd_data,
    output logic       kbd_ready,

    output logic       irq1,
    output logic       a20,
    output logic       cpu_reset        // a pulse: reset the CPU only
);
    logic [7:0] cmd;                    // the command byte
    logic [7:0] obuf;
    logic       obf, last_cmd, sys;
    logic [7:0] pending;                // a controller command waiting for data
    logic       pend_kbd;               // a keyboard command waiting for data
    logic       rd_d;
    logic [9:0] gap;                    // between bytes into the output buffer

    // The queue to the CPU: bytes, and whether each is the keyboard's
    logic [7:0] q [0:7];
    logic       qk [0:7];
    logic [16:0] kd;                    // the keyboard's next byte waits
    logic        por_aa;                // the keyboard's power-on AA, sent once enabled
    logic [2:0] qh, qt;
    wire        qempty = qh == qt;

    assign kbd_ready = kbd_valid && !cmd[4] && qempty && !obf && gap == 0;

    always_ff @(posedge clk) begin
        rd_d <= rd;
        cpu_reset <= 0;
        if (rst) begin
            cmd <= 8'h45;
            obf <= 0;
            last_cmd <= 0;
            sys <= 0;
            pending <= 0;
            pend_kbd <= 0;
            qh <= 0;
            qt <= 0;
            a20 <= 1;                   // the output port powers up high
            gap <= 0;
            kd <= 0;
            por_aa <= 1;
        end else begin
            if (kd != 0)
                kd <= kd - 1'b1;
            // Reads of 60h empty the output buffer
            if (rd && !rd_d && !a2) begin
                obf <= 0;
                gap <= 10'd600;         // ~10 us at 57 MHz
            end else if (gap != 0)
                gap <= gap - 1'b1;
            // The next queued byte, or a host scancode
            if (!obf && gap == 0 && !(rd && !a2)) begin
                if (!qempty && (!qk[qh] || kd == 0)) begin
                    obuf <= q[qh];
                    qh <= qh + 1'b1;
                    obf <= 1;
                    if (qk[qh])
                        kd <= 17'(KBD_CLKS);
                end else if (kbd_ready) begin
                    obuf <= kbd_data;
                    obf <= 1;
                end
            end

            if (wr) begin
                last_cmd <= a2;
                if (a2) begin
                    pending <= 0;
                    case (wdata)
                    8'h20: begin qk[qt] <= 0; q[qt] <= cmd; qt <= qt + 1'b1; end
                    8'h60, 8'hd1: pending <= wdata;
                    8'haa: begin
                        qk[qt] <= 0;
                        q[qt] <= 8'h55;
                        qt <= qt + 1'b1;
                        sys <= 1;
                    end
                    8'hab, 8'he0: begin qk[qt] <= 0; q[qt] <= 8'h00; qt <= qt + 1'b1; end
                    8'had: cmd[4] <= 1;
                    8'hae: begin
                        cmd[4] <= 0;
                        if (por_aa) begin
                            por_aa <= 0;
                            kd <= 17'(KBD_CLKS);
                            qk[qt] <= 1;
                            q[qt] <= 8'haa;
                            qt <= qt + 1'b1;
                        end
                    end
                    8'hc0: begin qk[qt] <= 0; q[qt] <= 8'hb0; qt <= qt + 1'b1; end
                    8'hd0: begin
                        qk[qt] <= 0;
                        q[qt] <= {2'b11, 1'b0, obf && cmd[0], 2'b00, a20, 1'b1};
                        qt <= qt + 1'b1;
                    end
                    8'hdd: a20 <= 0;
                    8'hdf: a20 <= 1;
                    default:
                        if (wdata[7:4] == 4'hf && !wdata[0])
                            cpu_reset <= 1;
                    endcase
                end else if (pending == 8'h60) begin
                    cmd <= wdata;
                    sys <= wdata[2];
                    pending <= 0;
                end else if (pending == 8'hd1) begin
                    a20 <= wdata[1];
                    if (!wdata[0])
                        cpu_reset <= 1;
                    pending <= 0;
                end else if (pend_kbd) begin
                    kd <= 17'(KBD_CLKS);
                    qk[qt] <= 1;
                    q[qt] <= 8'hfa;             // the parameter's ACK
                    qt <= qt + 1'b1;
                    pend_kbd <= 0;
                end else begin
                    // A command to the keyboard
                    kd <= 17'(KBD_CLKS);
                    por_aa <= 0;
                    for (int i = 0; i < 3; i++)
                        qk[qt + 3'(i)] <= 1;
                    case (wdata)
                    8'hff: begin
                        q[qt] <= 8'hfa;
                        q[qt + 3'd1] <= 8'haa;
                        qt <= qt + 3'd2;
                    end
                    8'hf2: begin
                        q[qt] <= 8'hfa;
                        q[qt + 3'd1] <= 8'hab;
                        q[qt + 3'd2] <= 8'h41;
                        qt <= qt + 3'd3;
                    end
                    8'hee: begin q[qt] <= 8'hee; qt <= qt + 1'b1; end
                    8'hed, 8'hf3: begin
                        q[qt] <= 8'hfa;
                        qt <= qt + 1'b1;
                        pend_kbd <= 1;
                    end
                    default: begin q[qt] <= 8'hfa; qt <= qt + 1'b1; end
                    endcase
                end
            end
        end
    end

    assign irq1 = obf && cmd[0];

    always_comb
        if (a2)
            rdata = {3'b000, 1'b1, last_cmd, sys, 1'b0, obf};
        else
            rdata = obuf;
endmodule
