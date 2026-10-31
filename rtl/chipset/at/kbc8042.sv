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
// EEh echo, F4h/F5h and the rest (FAh). EDh's parameter sets the LEDs
// (leds: bit 0 Scroll Lock, 1 Num Lock, 2 Caps Lock; off after FFh), for
// the host's keyboard.
//
// The auxiliary port (the PS/2 mouse) behind it, as on PS/2s and later ATs:
// command byte bit 1 IRQ12 on aux output, 5 aux disabled; status bit 5 the
// output buffer holds aux data; A7h/A8h disable/enable it, A9h its
// interface test (00h), D3h a byte into the output buffer as aux data, D4h
// the next data byte to the mouse. The mouse: FFh reset (FAh, AAh, 00h),
// F6h defaults, F4h/F5h reporting on/off, F3h sample rate and E8h
// resolution (a parameter each), E6h/E7h scaling, E9h status (FAh and 3
// bytes), F2h its ID (00h; 03h, the IntelliMouse, after rates 200, 100,
// 80 in a row), the rest FAh. The host's mouse reports (aux_*, from
// pc-run --mouse ps2) are 4 bytes: a PS/2 packet's first byte (bit 3 set),
// X, Y, the wheel; while reporting is on each becomes a 3-byte packet, or
// a 4-byte one (the wheel's 4 bits) for the IntelliMouse.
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

    // Mouse reports from the host (4 bytes each)
    input  wire        aux_valid,
    input  wire  [7:0] aux_data,
    output logic       aux_ready,

    output logic       irq1,
    output logic       irq12,
    output logic [2:0] leds,
    output logic       a20,
    output logic       cpu_reset        // a pulse: reset the CPU only
);
    logic [7:0] cmd;                    // the command byte
    logic [7:0] obuf;
    logic       obf, obf_aux, last_cmd, sys;
    logic [7:0] pending;                // a controller command waiting for data
    logic       pend_kbd;               // a keyboard command waiting for data
    logic       pend_led;               // ... EDh's (else F3h's)
    logic       rd_d;
    logic [9:0] gap;                    // between bytes into the output buffer

    // The queue to the CPU: bytes, whether each is a device's (paced as
    // from its serial line), whether it is the mouse's
    logic [7:0] q [0:7];
    logic       qk [0:7];
    logic       qa [0:7];
    // The mouse
    logic       pend_aux_cmd;           // D4h: the next data byte is the mouse's
    logic [7:0] pend_aux;               // a mouse command waiting for its parameter
    logic       m_report, m_scale21, m_id3;
    logic [7:0] m_rate, m_res;
    logic [7:0] m_rates [0:1];          // the two rates set before the last
    logic [7:0] rep_b [0:2];            // a host report being received
    logic [1:0] rep_n;
    logic [7:0] pkt [0:3];              // a packet going out
    logic [2:0] pkt_n, pkt_i;
    logic [16:0] kd;                    // the keyboard's next byte waits
    logic        por_aa;                // the keyboard's power-on AA, sent once enabled
    logic [2:0] qh, qt;
    wire        qempty = qh == qt;

    assign kbd_ready = kbd_valid && !cmd[4] && qempty && !obf && gap == 0 && pkt_n == 0;
    assign aux_ready = pkt_n == 0;

    always_ff @(posedge clk) begin
        rd_d <= rd;
        cpu_reset <= 0;
        if (rst) begin
            cmd <= 8'h45;
            obf <= 0;
            obf_aux <= 0;
            pend_aux_cmd <= 0;
            pend_aux <= 0;
            m_report <= 0;
            m_scale21 <= 0;
            m_id3 <= 0;
            m_rate <= 8'd100;
            m_res <= 8'd2;
            m_rates[0] <= 0;
            m_rates[1] <= 0;
            rep_n <= 0;
            pkt_n <= 0;
            pkt_i <= 0;
            last_cmd <= 0;
            sys <= 0;
            pending <= 0;
            pend_kbd <= 0;
            pend_led <= 0;
            leds <= 0;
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
            // The next queued byte, a mouse packet's, or a host scancode
            if (!obf && gap == 0 && !(rd && !a2)) begin
                if (!qempty && (!qk[qh] || kd == 0)) begin
                    obuf <= q[qh];
                    obf_aux <= qa[qh];
                    qh <= qh + 1'b1;
                    obf <= 1;
                    if (qk[qh])
                        kd <= 17'(KBD_CLKS);
                end else if (qempty && pkt_n != 0) begin
                    obuf <= pkt[pkt_i[1:0]];
                    obf_aux <= 1;
                    obf <= 1;
                    pkt_i <= pkt_i + 1'b1;
                    if (pkt_i + 1'b1 == pkt_n) begin
                        pkt_n <= 0;
                        pkt_i <= 0;
                    end
                end else if (kbd_ready) begin
                    obuf <= kbd_data;
                    obf_aux <= 0;
                    obf <= 1;
                end
            end

            // Host mouse reports: a packet when reporting is on (the aux
            // port enabled); the first byte has bit 3 set (resynchronises)
            if (aux_valid && aux_ready) begin
                if (rep_n == 0 && !aux_data[3])
                    ;
                else if (rep_n != 3) begin
                    rep_b[rep_n] <= aux_data;
                    rep_n <= rep_n + 1'b1;
                end else begin
                    rep_n <= 0;
                    if (m_report && !cmd[5]) begin
                        pkt[0] <= rep_b[0];
                        pkt[1] <= rep_b[1];
                        pkt[2] <= rep_b[2];
                        // (the IntelliMouse's wheel: -8 to 7)
                        pkt[3] <= $signed(aux_data) < -8 ? 8'hf8 : $signed(aux_data) > 7 ? 8'h07 : aux_data;
                        pkt_n <= m_id3 ? 3'd4 : 3'd3;
                        pkt_i <= 0;
                    end
                end
            end

            if (wr) begin
                last_cmd <= a2;
                if (a2) begin
                    pending <= 0;
                    case (wdata)
                    8'h20: begin qk[qt] <= 0; qa[qt] <= 0; q[qt] <= cmd; qt <= qt + 1'b1; end
                    8'h60, 8'hd1, 8'hd3: pending <= wdata;
                    8'hd4: pend_aux_cmd <= 1;
                    8'ha7: cmd[5] <= 1;
                    8'ha8: cmd[5] <= 0;
                    8'ha9: begin qk[qt] <= 0; qa[qt] <= 0; q[qt] <= 8'h00; qt <= qt + 1'b1; end
                    8'haa: begin
                        qk[qt] <= 0;
                        qa[qt] <= 0;
                        q[qt] <= 8'h55;
                        qt <= qt + 1'b1;
                        sys <= 1;
                    end
                    8'hab, 8'he0: begin qk[qt] <= 0; qa[qt] <= 0; q[qt] <= 8'h00; qt <= qt + 1'b1; end
                    8'had: cmd[4] <= 1;
                    8'hae: begin
                        cmd[4] <= 0;
                        if (por_aa) begin
                            por_aa <= 0;
                            kd <= 17'(KBD_CLKS);
                            qk[qt] <= 1;
                            qa[qt] <= 0;
                            q[qt] <= 8'haa;
                            qt <= qt + 1'b1;
                        end
                    end
                    8'hc0: begin qk[qt] <= 0; qa[qt] <= 0; q[qt] <= 8'hb0; qt <= qt + 1'b1; end
                    8'hd0: begin
                        qk[qt] <= 0;
                        qa[qt] <= 0;
                        q[qt] <= {1'b1, 1'b1, obf && obf_aux && cmd[1], obf && !obf_aux && cmd[0], 2'b00, a20, 1'b1};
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
                end else if (pending == 8'hd3) begin
                    qk[qt] <= 0;
                    qa[qt] <= 1;
                    q[qt] <= wdata;
                    qt <= qt + 1'b1;
                    pending <= 0;
                end else if (pend_aux_cmd) begin
                    // A byte to the mouse: its answers paced like the keyboard's
                    pend_aux_cmd <= 0;
                    kd <= 17'(KBD_CLKS);
                    for (int i = 0; i < 4; i++) begin
                        qk[qt + 3'(i)] <= 1;
                        qa[qt + 3'(i)] <= 1;
                    end
                    q[qt] <= 8'hfa;
                    if (pend_aux != 0) begin
                        if (pend_aux == 8'hf3) begin
                            m_rate <= wdata;
                            m_rates[0] <= m_rates[1];
                            m_rates[1] <= m_rate;
                            if (m_rates[1] == 8'd200 && m_rate == 8'd100 && wdata == 8'd80)
                                m_id3 <= 1;
                        end else
                            m_res <= wdata;
                        pend_aux <= 0;
                        qt <= qt + 1'b1;
                    end else
                        case (wdata)
                        8'hff: begin
                            q[qt + 3'd1] <= 8'haa;
                            q[qt + 3'd2] <= 8'h00;
                            qt <= qt + 3'd3;
                            m_report <= 0;
                            m_id3 <= 0;
                            m_rate <= 8'd100;
                            m_res <= 8'd2;
                            m_scale21 <= 0;
                        end
                        8'hf6: begin
                            qt <= qt + 1'b1;
                            m_report <= 0;
                            m_rate <= 8'd100;
                            m_res <= 8'd2;
                            m_scale21 <= 0;
                        end
                        8'hf4: begin qt <= qt + 1'b1; m_report <= 1; end
                        8'hf5: begin qt <= qt + 1'b1; m_report <= 0; end
                        8'he6: begin qt <= qt + 1'b1; m_scale21 <= 0; end
                        8'he7: begin qt <= qt + 1'b1; m_scale21 <= 1; end
                        8'hf3, 8'he8: begin qt <= qt + 1'b1; pend_aux <= wdata; end
                        8'he9: begin
                            q[qt + 3'd1] <= {1'b0, 1'b0, m_report, m_scale21, 4'b0000};
                            q[qt + 3'd2] <= m_res;
                            q[qt + 3'd3] <= m_rate;
                            qt <= qt + 3'd4;
                        end
                        8'hf2: begin
                            q[qt + 3'd1] <= m_id3 ? 8'h03 : 8'h00;
                            qt <= qt + 3'd2;
                        end
                        default: qt <= qt + 1'b1;
                        endcase
                end else if (pend_kbd) begin
                    kd <= 17'(KBD_CLKS);
                    qk[qt] <= 1;
                    qa[qt] <= 0;
                    q[qt] <= 8'hfa;             // the parameter's ACK
                    qt <= qt + 1'b1;
                    pend_kbd <= 0;
                    if (pend_led)
                        leds <= wdata[2:0];
                end else begin
                    // A command to the keyboard
                    kd <= 17'(KBD_CLKS);
                    por_aa <= 0;
                    for (int i = 0; i < 3; i++) begin
                        qk[qt + 3'(i)] <= 1;
                        qa[qt + 3'(i)] <= 0;
                    end
                    case (wdata)
                    8'hff: begin
                        q[qt] <= 8'hfa;
                        q[qt + 3'd1] <= 8'haa;
                        qt <= qt + 3'd2;
                        leds <= 0;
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
                        pend_led <= wdata == 8'hed;
                    end
                    default: begin q[qt] <= 8'hfa; qt <= qt + 1'b1; end
                    endcase
                end
            end
        end
    end

    assign irq1 = obf && !obf_aux && cmd[0];
    assign irq12 = obf && obf_aux && cmd[1];

    always_comb
        if (a2)
            rdata = {2'b00, obf && obf_aux, 1'b1, last_cmd, sys, 1'b0, obf};
        else
            rdata = obuf;
endmodule
