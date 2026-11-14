// A Sound Blaster Pro (DSP 3.02, the CT1345 mixer) at register level: the
// DSP's reset, commands and data ports, 8-bit DMA playback (single-cycle,
// auto-init, high speed) at the time constant's rate, direct output, the
// silence block, pause/continue, the speaker switch, the identification
// and test commands (the copyright string, E3h, too), and the Pro's mixer (voice, FM and master volume,
// stereo output). The FM chip is outside (the card's 2x0-2x3/2x8-2x9 decode
// to it); its samples come in on fm_l/fm_r (an OPL2 gives both the same)
// and leave mixed, with the CD-ROM drive's audio (cd_l/cd_r, the drive's
// analog cable to the card) through the CD volume (Pro 28h, SB16 36h/37h
// and the output switches' CD bits, 3Ch bits 2 and 1).
//
// With SB16 = 1 a Sound Blaster 16 (DSP 4.05, the CT1745 mixer): the
// sample rate in Hz (41h/42h), the generic 8- and 16-bit transfers (Bxh,
// Cxh: mono or stereo, signed or unsigned, single-cycle or auto-init; the
// 16-bit ones on the 16-bit DMA channel), their pause, continue and end
// of auto-init (D0h/D4h/DAh, D5h/D6h/D9h), the 16-bit interrupt (F3h; its
// acknowledge a read of 2xFh), the mixer's 5-bit volumes (30h-35h; the
// Pro's registers map onto them), its output gain (41h/42h), the interrupt
// and DMA setup (80h/81h, read only: the wiring, IRQ 5, DMA 1 and 5) and
// the interrupt status (82h), and the ASP's (CSP's) interface without the
// chip (04h, 05h, 08h, 0Eh, 0Fh, F9h as DOSBox answers them). The Pro's
// commands work as before.
//
// Not modelled yet: ADPCM (the commands take their bytes at the rate and
// raise their interrupts, the output stays silent), recording (the ADC
// reads silence), MIDI and the SB16's MPU-401, the DSP's busy time after a
// write (it is always ready), the SB16 mixer's line and microphone inputs,
// tone and AGC (kept, without effect).
//
// The DMA side is an 8-bit channel: drq rises when the DSP wants a byte
// and falls when dack comes; dma_done ends the transfer (a read's byte is
// on dma_rdata then; a write's is dma_wdata, valid while drq/dack). The
// SB16's 16-bit channel likewise, a word a transfer (drq16 and so on).
//
// Reads show the addressed port for as long as rd is high; their side
// effects (the data byte taken, the interrupt acknowledged) come when rd
// falls. wr is a one-clock pulse.
`default_nettype none

module sb_pro #(
    parameter real CLK_HZ = 57272720.0,
    parameter bit  SB16 = 0
) (
    input  wire         clk,
    input  wire         rst,

    input  wire   [3:0] a,              // port - base (2x0-2xF)
    input  wire         rd,
    input  wire         wr,
    input  wire   [7:0] wdata,
    output logic  [7:0] rdata,
    output logic        irq,

    output logic        drq,
    input  wire         dack,
    input  wire         dma_done,
    input  wire   [7:0] dma_rdata,
    output logic  [7:0] dma_wdata,

    output logic        drq16,          // SB16: the 16-bit channel
    input  wire         dack16,
    input  wire         dma16_done,
    input  wire  [15:0] dma16_rdata,
    output logic [15:0] dma16_wdata,

    input  wire  signed [15:0] fm_l,    // the FM chip's samples
    input  wire  signed [15:0] fm_r,
    input  wire  signed [15:0] cd_l,    // the CD-ROM drive's audio
    input  wire  signed [15:0] cd_r,
    output logic signed [15:0] out_l,   // the card's output (DAC + FM + CD)
    output logic signed [15:0] out_r
);
    // =====================================================================
    // Time: a 1 MHz tick (the time constant counts microseconds); SB16: a
    // tick at the sample rate (2^40 / CLK_HZ a hertz)

    localparam logic [31:0] US_INC = 32'(longint'(1.0e6 / CLK_HZ * 4294967296.0));
    logic [31:0] us_acc;
    logic        us_tick;
    always_ff @(posedge clk)
        {us_tick, us_acc} <= {1'b0, us_acc} + {1'b0, US_INC};

    localparam logic [15:0] HZ_INC = 16'(longint'(1099511627776.0 / CLK_HZ));
    logic [15:0] rate;                  // SB16: the sample rate, Hz
    logic [39:0] rate_acc;
    logic        rate_tick;
    always_ff @(posedge clk)
        {rate_tick, rate_acc} <= {1'b0, rate_acc} + {9'd0, 32'(rate) * 32'(HZ_INC)};

    // =====================================================================
    // DSP state

    logic       resetting;              // 1 written to 2x6, waiting for 0
    logic [7:0] cmd;
    logic [1:0] need, got;              // parameters of cmd: needed, received
    logic [7:0] p0, p1;                 // the first parameters
    logic       hs_lock;                // high speed: no commands until reset

    logic [7:0] tc;                     // time constant: 256 - microseconds
    logic [15:0] block;                 // auto-init/high-speed length - 1
    logic       speaker;
    logic [7:0] test_reg;
    logic [7:0] e2_value;
    logic [1:0] e2_count;
    logic       irq8, irq16;

    // The output queue (2xA)
    logic [7:0] q [4];
    logic [2:0] q_rd, q_wr;             // (one bit more than the index)
    wire  [2:0] q_n = q_wr - q_rd;
    logic [7:0] q_last;

    // Transfers
    logic        xf_on, xf_paused, xf_auto, xf_write, xf_silent, xf_exit;
    logic        xf_hz;                 // SB16 generic: at the sample rate
    logic        xf16;                  //  16-bit samples, on the 16-bit channel
    logic        xf_signed, xf_stereo;  //  the mode byte's
    logic  [1:0] xf_spb;                // samples per byte - 1 (ADPCM: 1-3)
    logic  [1:0] xf_sub;
    logic [15:0] xf_count;              // samples left - 1
    logic [15:0] xf_len;                // SB16 generic: the length - 1 (auto-init)
    logic  [7:0] xf_us;                 // microseconds to the next sample
    logic        xf_want;               // a sample is due (DMA pending)
    logic        xf_two;                // SB16 stereo: the frame's right sample follows
    logic        e2_pending;
    logic        dack_seen, dack16_seen;// this transfer's dack came
    logic signed [15:0] dac_l, dac_r;   // the DAC, signed 16-bit
    logic        chan;                  // stereo: the next sample is right

    // SB16: the ASP's registers (0Eh/0Fh), as DOSBox has them: no ASP
    // chip, but a driver's probe gets answers (Windows 95's SB16.VXD waited
    // for ever for 0Fh's byte, taking its parameters for commands)
    logic [7:0] asp_regs [256];
    logic       asp_init;                // 04h's mode F1h set: 83h reads toggle
    initial begin
        for (int i = 0; i < 256; i++)
            asp_regs[i] = 0;
        // (as DOSBox has them: Windows 98's driver reads these two after the
        // copyright, and with 09h zero stops there: Code 10)
        asp_regs[5] = 8'h01;
        asp_regs[9] = 8'hf8;
        asp_init = 0;
    end

    // Mixer: the Pro's (CT1345), the SB16's (CT1745, 30h-47h)
    logic [7:0] mix_idx;
    logic [7:0] mx_voice, mx_mic, mx_in, mx_out, mx_master, mx_fm, mx_cd, mx_line;
    logic [7:0] m16 [24];
    wire        stereo = mx_out[1];

    // An 8-bit sample as a 16-bit one
    function automatic logic signed [15:0] s8(input logic [7:0] b, input logic signed_);
        return {signed_ ? b : b ^ 8'h80, 8'h00};
    endfunction

    // =====================================================================
    // Ports

    always_comb begin
        unique case (a)
            4'h5:
                if (SB16)
                    unique casez (mix_idx)
                        8'h04: rdata = {m16[2][7:4], m16[3][7:4]};
                        8'h0a: rdata = {5'd0, m16[10][7:5]};
                        8'h22: rdata = {m16[0][7:4], m16[1][7:4]};
                        8'h26: rdata = {m16[4][7:4], m16[5][7:4]};
                        8'h28: rdata = {m16[6][7:4], m16[7][7:4]};
                        8'h2e: rdata = {m16[8][7:4], m16[9][7:4]};
                        8'b0011????, 8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47:
                            rdata = m16[5'(mix_idx - 8'h30)];
                        8'h80: rdata = 8'h02;               // IRQ 5
                        8'h81: rdata = 8'h22;               // DMA 1 and 5
                        8'h82: rdata = {6'b010000, irq16, irq8};
                        default: rdata = 8'hff;
                    endcase
                else
                    unique case (mix_idx)
                        8'h04: rdata = mx_voice | 8'h11;
                        8'h0a: rdata = mx_mic | 8'hf9;
                        8'h0c: rdata = mx_in;
                        8'h0e: rdata = mx_out;
                        8'h22: rdata = mx_master | 8'h11;
                        8'h26: rdata = mx_fm | 8'h11;
                        8'h28: rdata = mx_cd | 8'h11;
                        8'h2e: rdata = mx_line | 8'h11;
                        default: rdata = 8'hff;
                    endcase
            4'ha: rdata = q_n != 0 ? q[q_rd[1:0]] : q_last;
            4'hc: rdata = 8'h7f;                        // write: ready
            4'he: rdata = {q_n != 0, 7'h7f};            // read: data waiting
            default: rdata = 8'hff;
        endcase
    end

    logic rd_d;
    always_ff @(posedge clk)
        rd_d <= rd;
    wire rd_end = rd_d && !rd;

    // Parameters each command takes
    function automatic logic [1:0] params(input logic [7:0] c);
        unique casez (c)
            8'h10, 8'h38, 8'h40, 8'he0, 8'he2, 8'he4: return 2'd1;
            8'h14, 8'h16, 8'h17, 8'h24, 8'h48, 8'h74, 8'h75, 8'h76, 8'h77,
            8'h80: return 2'd2;
            8'h41, 8'h42: return SB16 ? 2'd2 : 2'd0;
            // SB16: the ASP's (CSP's) interface
            8'h04, 8'h08, 8'h0f, 8'hf9: return SB16 ? 2'd1 : 2'd0;
            8'h05, 8'h0e: return SB16 ? 2'd2 : 2'd0;
            8'hb?, 8'hc?: return SB16 ? 2'd3 : 2'd0;
            default: return 2'd0;
        endcase
    endfunction

    // E2: Creative's DMA identification, as the DSP computes it
    function automatic logic [7:0] e2_next(input logic [7:0] v, input logic [1:0] n,
                                           input logic [7:0] x);
        logic signed [8:0] t [4][9];
        logic [7:0] r;
        t[0] = '{9'sd1, -9'sd2, -9'sd4, 9'sd8, -9'sd16, 9'sd32, 9'sd64, -9'sd128, -9'sd106};
        t[1] = '{-9'sd1, 9'sd2, -9'sd4, 9'sd8, 9'sd16, -9'sd32, 9'sd64, -9'sd128, 9'sd165};
        t[2] = '{-9'sd1, 9'sd2, 9'sd4, -9'sd8, 9'sd16, -9'sd32, -9'sd64, 9'sd128, -9'sd151};
        t[3] = '{9'sd1, -9'sd2, 9'sd4, -9'sd8, -9'sd16, 9'sd32, -9'sd64, 9'sd128, 9'sd90};
        r = v;
        for (int i = 0; i < 8; i++)
            if (x[i])
                r = r + 8'(t[n][i]);
        return r + 8'(t[n][8]);
    endfunction

    // E3h: the copyright string, 0-terminated, into the queue as it empties
    // (Windows 95's SB16.VXD checks it: without it Device Manager's code 24)
    localparam int CR_LEN = 44;
    localparam logic [8*CR_LEN-1:0] CR_TEXT = "COPYRIGHT (C) CREATIVE TECHNOLOGY LTD, 1992.";
    logic       cr_on;
    logic [5:0] cr_i;
    wire  [7:0] cr_byte = cr_i < 6'(CR_LEN) ? CR_TEXT[8 * (CR_LEN - 1 - int'(cr_i)) +: 8] : 8'h00;

    task automatic push(input logic [7:0] b);
        if (q_n != 4) begin
            q[q_wr[1:0]] <= b;
            q_wr <= q_wr + 1'b1;
        end
    endtask

    // Starts a transfer of len + 1 samples (the Pro's: bytes)
    task automatic start(input logic [15:0] len, input logic auto_init, input logic hs,
                         input logic write, input logic silent, input logic [1:0] spb);
        xf_on <= 1;
        xf_paused <= 0;
        xf_auto <= auto_init;
        xf_write <= write;
        xf_silent <= silent;
        xf_exit <= 0;
        xf_hz <= 0;
        xf16 <= 0;
        xf_signed <= 0;
        xf_stereo <= 0;
        xf_spb <= spb;
        xf_sub <= 0;
        xf_count <= len;
        xf_len <= len;
        xf_us <= 8'd0 - tc - 1'b1;
        xf_want <= 0;
        xf_two <= 0;
        chan <= 0;
        hs_lock <= hs;
    endtask

    // Mixer reset (and power-up)
    task automatic mixer_reset();
        mx_voice <= 8'hee; mx_master <= 8'hee; mx_fm <= 8'hee;
        mx_mic <= 0; mx_cd <= 0; mx_line <= 0; mx_in <= 0; mx_out <= 0;
        for (int i = 0; i < 24; i++)
            m16[i] <= 0;
        m16[0] <= 8'hc0; m16[1] <= 8'hc0;   // master, voice, MIDI: -14 dB
        m16[2] <= 8'hc0; m16[3] <= 8'hc0;
        m16[4] <= 8'hc0; m16[5] <= 8'hc0;
        m16[12] <= 8'h1f;                   // output switches
        m16[13] <= 8'h15;                   // input switches
        m16[14] <= 8'h0b;
        m16[20] <= 8'h80; m16[21] <= 8'h80; // treble, bass
        m16[22] <= 8'h80; m16[23] <= 8'h80;
    endtask

    always_ff @(posedge clk) begin
        logic [7:0] c;

        // ---- the output queue: pops on a 2xA read
        if (rd_end && a == 4'ha && q_n != 0) begin
            q_last <= q[q_rd[1:0]];
            q_rd <= q_rd + 1'b1;
        end
        if (rd_end && a == 4'he)
            irq8 <= 0;
        if (SB16 && rd_end && a == 4'hf)
            irq16 <= 0;
        // ---- the copyright string, a byte whenever there is room
        if (cr_on && q_n != 4 && !wr) begin
            push(cr_byte);
            cr_i <= cr_i + 1'b1;
            if (cr_i == 6'(CR_LEN))
                cr_on <= 0;
        end

        // ---- writes
        if (wr) begin
            unique case (a)
                4'h4: mix_idx <= wdata;
                4'h5:
                    if (SB16)
                        unique casez (mix_idx)
                            8'h00: mixer_reset();
                            // The Pro's: both sides' 4 bits, the low bit set
                            8'h04: begin m16[2] <= {wdata[7:4], 4'h8}; m16[3] <= {wdata[3:0], 4'h8}; end
                            8'h0a: m16[10] <= {wdata[2:0], 5'h10};
                            8'h22: begin m16[0] <= {wdata[7:4], 4'h8}; m16[1] <= {wdata[3:0], 4'h8}; end
                            8'h26: begin m16[4] <= {wdata[7:4], 4'h8}; m16[5] <= {wdata[3:0], 4'h8}; end
                            8'h28: begin m16[6] <= {wdata[7:4], 4'h8}; m16[7] <= {wdata[3:0], 4'h8}; end
                            8'h2e: begin m16[8] <= {wdata[7:4], 4'h8}; m16[9] <= {wdata[3:0], 4'h8}; end
                            8'h0e: mx_out <= wdata;
                            8'b0011????, 8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47:
                                m16[5'(mix_idx - 8'h30)] <= wdata;
                            default: ;
                        endcase
                    else
                        unique case (mix_idx)
                            8'h00: mixer_reset();
                            8'h04: mx_voice <= wdata & 8'hee;
                            8'h0a: mx_mic <= wdata & 8'h06;
                            8'h0c: mx_in <= wdata;
                            8'h0e: mx_out <= wdata;
                            8'h22: mx_master <= wdata & 8'hee;
                            8'h26: mx_fm <= wdata & 8'hee;
                            8'h28: mx_cd <= wdata & 8'hee;
                            8'h2e: mx_line <= wdata & 8'hee;
                            default: ;
                        endcase
                4'h6: if (wdata[0])
                        resetting <= 1;
                    else if (resetting) begin
                        // The DSP's reset: transfers stop, the queue holds AAh
                        resetting <= 0;
                        hs_lock <= 0;
                        cr_on <= 0;
                        xf_on <= 0;
                        xf_want <= 0;
                        e2_pending <= 0;
                        need <= 0;
                        got <= 0;
                        irq8 <= 0;
                        irq16 <= 0;
                        speaker <= SB16;        // (the SB16's is always on)
                        dac_l <= 0;
                        dac_r <= 0;
                        q[q_wr[1:0]] <= 8'haa;
                        q_rd <= q_wr;
                        q_wr <= q_wr + 1'b1;
                    end
                4'hc: if (!hs_lock) begin
                    if (need == 0) begin
                        cmd <= wdata;
                        need <= params(wdata);
                        got <= 0;
                        c = wdata;
                    end else begin
                        if (got == 0)
                            p0 <= wdata;
                        if (got == 1)
                            p1 <= wdata;
                        got <= got + 1'b1;
                        c = cmd;
                    end
                    // A command runs when its last parameter arrived
                    if (need == 0 ? params(wdata) == 0 : got + 1'b1 == need) begin
                        need <= 0;
                        unique casez (c)
                            // 04h: the SB16's ASP mode; the Pro's status
                            8'h04: if (SB16) asp_init <= (wdata & 8'hf1) == 8'hf1;
                                   else push(8'h7b);
                            8'h05: ;                    // ASP codec parameter
                            8'h08: if (SB16 && wdata == 8'h03) push(8'h18);    // ASP version
                            8'h0e: if (SB16) asp_regs[p0] <= wdata;
                            8'h0f: if (SB16) begin
                                if (asp_init && wdata == 8'h83) begin
                                    asp_regs[8'h83] <= ~asp_regs[8'h83];
                                    push(~asp_regs[8'h83]);
                                end else
                                    push(asp_regs[wdata]);
                            end
                            8'h10: begin dac_l <= s8(wdata, 0); dac_r <= s8(wdata, 0); end
                            8'h14: start({wdata, p0}, 0, 0, 0, 0, 2'd0);
                            8'h16, 8'h17: start({wdata, p0}, 0, 0, 0, 0, 2'd3);
                            8'h1c: start(block, 1, 0, 0, 0, 2'd0);
                            8'h1f: start(block, 1, 0, 0, 0, 2'd3);
                            8'h20: push(8'h80);
                            8'h24: start({wdata, p0}, 0, 0, 1, 0, 2'd0);
                            8'h2c: start(block, 1, 0, 1, 0, 2'd0);
                            8'h40: tc <= wdata;
                            8'h41, 8'h42: if (SB16) rate <= {p0, wdata};
                            8'h48: block <= {wdata, p0};
                            8'h74, 8'h75: start({wdata, p0}, 0, 0, 0, 0, 2'd1);
                            8'h76, 8'h77: start({wdata, p0}, 0, 0, 0, 0, 2'd2);
                            8'h7d: start(block, 1, 0, 0, 0, 2'd1);
                            8'h7f: start(block, 1, 0, 0, 0, 2'd2);
                            8'h80: start({wdata, p0}, 0, 0, 0, 1, 2'd0);
                            8'h90: start(block, 1, 1, 0, 0, 2'd0);
                            8'h91: start(block, 0, 1, 0, 0, 2'd0);
                            8'h98: start(block, 1, 1, 1, 0, 2'd0);
                            8'h99: start(block, 0, 1, 1, 0, 2'd0);
                            // SB16: generic transfers. Command: 3 ADC, 2
                            // auto-init; mode: 4 signed, 5 stereo
                            8'hb?, 8'hc?: if (SB16) begin
                                start({wdata, p1}, c[2], 0, c[3], 0, 2'd0);
                                xf_hz <= 1;
                                xf16 <= !c[6];
                                xf_signed <= p0[4];
                                xf_stereo <= p0[5];
                            end
                            8'hd0, 8'hd5: xf_paused <= 1;
                            8'hd1: speaker <= 1;
                            8'hd3: speaker <= SB16;
                            8'hd4, 8'hd6: xf_paused <= 0;
                            8'hd8: push(speaker ? 8'hff : 8'h00);
                            8'hd9: if (SB16 && xf16) xf_exit <= 1;
                            8'hda: if (!xf16) xf_exit <= 1;
                            8'he0: push(~wdata);
                            8'he1: if (q_n <= 2) begin
                                q[q_wr[1:0]] <= SB16 ? 8'h04 : 8'h03;
                                q[q_wr[1:0] + 2'd1] <= SB16 ? 8'h05 : 8'h02;
                                q_wr <= q_wr + 3'd2;
                            end
                            8'he2: begin
                                e2_value <= e2_next(e2_value, e2_count, wdata);
                                e2_count <= e2_count + 1'b1;
                                e2_pending <= 1;
                            end
                            8'he3: begin
                                cr_on <= 1;
                                cr_i <= 0;
                            end
                            8'he4: test_reg <= wdata;
                            8'he8: push(test_reg);
                            8'hf2: irq8 <= 1;
                            8'hf3: if (SB16) irq16 <= 1;
                            8'hf8: push(8'h00);
                            // F9h: what the ASP's driver expects (DOSBox)
                            8'hf9: if (SB16)
                                unique case (wdata)
                                    8'h0e: push(8'hff);
                                    8'h0f: push(8'h07);
                                    8'h37: push(8'h38);
                                    default: push(8'h00);
                                endcase
                            default: ;
                        endcase
                    end
                end
                default: ;
            endcase
        end

        // ---- transfers: a sample every 256 - tc microseconds; SB16
        // generic: a frame (one sample, two in stereo) at the rate
        if (xf_on && !xf_paused && xf_hz && rate_tick && !xf_want) begin
            xf_want <= 1;
            xf_two <= xf_stereo;
        end
        if (xf_on && !xf_paused && !xf_hz && us_tick) begin
            if (xf_us != 0)
                xf_us <= xf_us - 1'b1;
            else begin
                xf_us <= 8'd0 - tc - 1'b1;
                xf_sub <= xf_sub == xf_spb ? 2'd0 : xf_sub + 1'b1;
                if (xf_sub == 0) begin
                    if (xf_silent) begin
                        // The silence block: no DMA, the count runs down
                        xf_count <= xf_count - 1'b1;
                        if (xf_count == 0) begin
                            irq8 <= 1;
                            xf_on <= 0;
                        end
                    end else
                        xf_want <= 1;
                end
            end
        end
        if (xf16 ? dma16_done && xf_want : dma_done && xf_want) begin
            logic signed [15:0] s;
            logic lr;                   // the sample is right
            s = xf16 ? dma16_rdata : s8(dma_rdata, xf_signed);
            if (xf16 && !xf_signed)
                s = s ^ 16'h8000;
            xf_want <= xf_two;
            xf_two <= 0;
            if (!xf_write && xf_spb == 0) begin
                lr = xf_hz ? xf_stereo && chan : stereo && chan;
                if (!(xf_hz ? xf_stereo : stereo) || !lr) dac_l <= s;
                if (!(xf_hz ? xf_stereo : stereo) || lr) dac_r <= s;
                chan <= (xf_hz ? xf_stereo : stereo) && !chan;
            end
            xf_count <= xf_count - 1'b1;
            if (xf_count == 0) begin
                if (xf16)
                    irq16 <= 1;
                else
                    irq8 <= 1;
                if (xf_auto && !xf_exit)
                    xf_count <= xf_hz ? xf_len : block;
                else begin
                    xf_on <= 0;
                    xf_want <= 0;
                    hs_lock <= 0;
                end
            end
        end else if (dma_done && e2_pending)
            e2_pending <= 0;

        if (rst) begin
            resetting <= 0;
            need <= 0;
            got <= 0;
            hs_lock <= 0;
            tc <= 8'd0;
            rate <= 16'd0;
            block <= 16'h07ff;
            speaker <= SB16;
            test_reg <= 0;
            e2_value <= 8'haa;
            e2_count <= 0;
            irq8 <= 0;
            irq16 <= 0;
            q_rd <= 0;
            q_wr <= 0;
            q_last <= 8'hff;
            cr_on <= 0;
            xf_on <= 0;
            xf_want <= 0;
            xf16 <= 0;
            e2_pending <= 0;
            dac_l <= 0;
            dac_r <= 0;
            chan <= 0;
            mix_idx <= 0;
            mixer_reset();
        end
    end
    assign irq = irq8 || irq16;
    assign drq = (xf_want && !xf16 || e2_pending) && !dack_seen;
    assign dma_wdata = e2_pending && !xf_want ? e2_value : xf_signed ? 8'h00 : 8'h80;
    assign drq16 = SB16 && xf_want && xf16 && !dack16_seen;
    assign dma16_wdata = xf_signed ? 16'h0000 : 16'h8000;

    // drq falls with dack (the 8237's single transfer)
    always_ff @(posedge clk) begin
        if (rst || dma_done)
            dack_seen <= 0;
        else if (dack)
            dack_seen <= 1;
        if (rst || dma16_done)
            dack16_seen <= 0;
        else if (dack16)
            dack16_seen <= 1;
    end

    // =====================================================================
    // Output: the DAC (muted with the speaker off) and FM, through the
    // mixer's volumes. The Pro: 3 bits a side, 4 dB a step, 0 off. The
    // SB16: 5 bits, 2 dB a step; then the output gain (x1-x8).

    function automatic logic [8:0] gain(input logic [2:0] v);
        unique case (v)
            3'd7: return 9'd256;
            3'd6: return 9'd161;
            3'd5: return 9'd102;
            3'd4: return 9'd64;
            3'd3: return 9'd40;
            3'd2: return 9'd26;
            3'd1: return 9'd16;
            default: return 9'd0;
        endcase
    endfunction

    function automatic logic [8:0] gain5(input logic [4:0] v);
        logic [8:0] t [32];
        t = '{9'd0, 9'd0, 9'd0, 9'd0, 9'd1, 9'd1, 9'd1, 9'd1, 9'd1, 9'd2, 9'd2, 9'd3, 9'd3,
              9'd4, 9'd5, 9'd6, 9'd8, 9'd10, 9'd13, 9'd16, 9'd20, 9'd26, 9'd32, 9'd41, 9'd51,
              9'd64, 9'd81, 9'd102, 9'd128, 9'd162, 9'd203, 9'd256};
        return t[v];
    endfunction

    function automatic logic signed [15:0] scale_g(input logic signed [15:0] x, input logic [8:0] g);
        logic signed [25:0] p;
        p = x * $signed({1'b0, g});
        return p[23:8];                 // (gain <= 1: no overflow)
    endfunction

    // SB16 output gain: 2^n, saturating
    function automatic logic signed [15:0] boost(input logic signed [15:0] x, input logic [1:0] n);
        logic signed [18:0] w;
        w = 19'(x) <<< n;
        if (w > 19'sd32767)
            return 16'sd32767;
        if (w < -19'sd32768)
            return -16'sd32768;
        return 16'(w);
    endfunction

    logic [8:0] g_vl, g_vr, g_fl, g_fr, g_cl, g_cr, g_ml, g_mr;
    always_comb
        if (SB16) begin
            g_vl = gain5(m16[2][7:3]); g_vr = gain5(m16[3][7:3]);
            g_fl = gain5(m16[4][7:3]); g_fr = gain5(m16[5][7:3]);
            g_cl = m16[12][2] ? gain5(m16[6][7:3]) : 9'd0;
            g_cr = m16[12][1] ? gain5(m16[7][7:3]) : 9'd0;
            g_ml = gain5(m16[0][7:3]); g_mr = gain5(m16[1][7:3]);
        end else begin
            g_vl = gain(mx_voice[7:5]); g_vr = gain(mx_voice[3:1]);
            g_fl = gain(mx_fm[7:5]); g_fr = gain(mx_fm[3:1]);
            g_cl = gain(mx_cd[7:5]); g_cr = gain(mx_cd[3:1]);
            g_ml = gain(mx_master[7:5]); g_mr = gain(mx_master[3:1]);
        end

    // The inputs' sum, saturated (three halves can exceed 16 bits)
    function automatic logic signed [15:0] sum3(input logic signed [15:0] x, y, z);
        logic signed [17:0] w;
        w = 18'(x) + 18'(y) + 18'(z);
        if (w > 18'sd32767)
            return 16'sd32767;
        if (w < -18'sd32768)
            return -16'sd32768;
        return 16'(w);
    endfunction

    logic signed [15:0] pcm_l, pcm_r, v_l, v_r, f_l, f_r, c_l, c_r, o_l, o_r;
    always_ff @(posedge clk) begin
        pcm_l <= speaker ? dac_l : 16'sd0;
        pcm_r <= speaker ? dac_r : 16'sd0;
        v_l <= scale_g(pcm_l >>> 1, g_vl);
        v_r <= scale_g(pcm_r >>> 1, g_vr);
        f_l <= scale_g(fm_l >>> 1, g_fl);
        f_r <= scale_g(fm_r >>> 1, g_fr);
        c_l <= scale_g(cd_l >>> 1, g_cl);
        c_r <= scale_g(cd_r >>> 1, g_cr);
        o_l <= scale_g(sum3(v_l, f_l, c_l), g_ml);
        o_r <= scale_g(sum3(v_r, f_r, c_r), g_mr);
        out_l <= SB16 ? boost(o_l, m16[17][7:6]) : o_l;
        out_r <= SB16 ? boost(o_r, m16[18][7:6]) : o_r;
    end
endmodule

`default_nettype wire
