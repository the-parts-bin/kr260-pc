// Intel 8088, cycle-exact: a port of XTCE-Blue's microcode-driven core
// (cache/xtceblue/src/core/interpreted_808X/Cpu.h, MIT, Andrew Jenner and
// Daniel Balsom), which follows reenigne's XTCE and runs the original
// microcode. See docs/M2.md.
//
// Structure: the CPU's whole state is one struct (`st_t`) whose fields are
// the reference model's members, and each CPU clock computes the next state
// with pure functions that translate the model's methods one for one,
// called in the order simulateCycle() calls them. Comments name the C++
// method each function stands for. Keeping that correspondence is the
// point: the testbench compares this state with the model's after every
// clock (sim/cpu8088x).
//
// Timing: `ce` advances one CPU clock (4.77 MHz). The next-state logic is
// deep; the machine gives it a multicycle path (12 machine clocks).
//
// Bus, per CPU clock (outputs are the state after the last clock):
//   - bus_state T1: an access of type bus_status at io_address starts;
//   - in T3/Tw the core samples `ready` and, for a read, `din` (the
//     environment presents the addressed byte while bus_state is T3/Tw);
//   - bus_state T4 after a write: the environment writes io_read_data (the
//     byte written) to io_address.
// The cap_* outputs describe the clock just executed the way XTCE-Blue's
// bus cycle capture does (SingleStepTests comparisons).
//
// ROMs: $readmemh files from `make -C sim ucode` (Intel's microcode as
// XTCE-Blue decodes it from the die transcriptions; generated, not
// committed), in UCODE_DIR, or by name if it is "".
`default_nettype none

module cpu8088 #(
    parameter string UCODE_DIR = "ucode"
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         ce,             // one CPU clock

    input  wire         ready,
    input  wire   [7:0] din,
    input  wire         intr,

    output logic  [2:0] bus_state,      // TIdle T1 T2 T3 T4 TWait = 0-5
    output logic  [2:0] bus_status,     // S2-S0 of the pending/current cycle
    output logic  [2:0] last_bus_status,
    output logic [19:0] io_address,
    output logic  [7:0] io_data,        // byte written (valid at T4)

    // Capture of the clock just executed (XTCE-Blue's CpuBusCycle)
    output logic  [2:0] cap_phase,
    output logic        cap_ale,
    output logic [19:0] cap_address,
    output logic  [2:0] cap_bus_status,
    output logic  [2:0] cap_segment_status,
    output logic  [2:0] cap_memory_status,
    output logic  [2:0] cap_io_status,
    output logic        cap_data_valid,
    output logic  [7:0] cap_data,
    output logic  [1:0] cap_queue_status,
    output logic  [7:0] cap_queue_byte,
    output logic        inst_boundary,
    // The bus's view at the end of the coming clock (what XTCE-Blue's CPU
    // tells its bus with setPassiveOrHalt() and setLock() during the clock):
    // for the system board's DMA arbitration, which runs after the CPU in
    // the same clock
    output logic        nxt_passive_or_halt,
    output logic        nxt_bus_lock,
    output logic [15:0] inst_address,   // IP of the instruction last started

    // Test port: with ld_en, the state is loaded instead of advanced
    input  wire         ld_en,
    input  wire   [4:0] ld_reg,         // register index (as registers_[])
    input  wire  [15:0] ld_value,
    input  wire         ld_reg_we,
    input  wire   [7:0] ld_queue_byte,  // appended to the queue
    input  wire         ld_queue_we,
    output logic [15:0] dbg_regs [32],
    output logic  [2:0] dbg_queue_bytes,
    output logic [15:0] dbg_mc_ptr,
    output logic  [3:0] dbg_mstate,
    output logic  [1:0] dbg_loader_state,
    output logic  [7:0] dbg_opcode
);
    // ---------------------------------------------------------------------
    // Constants

    // TState
    localparam logic [2:0] T_IDLE = 0, T_1 = 1, T_2 = 2, T_3 = 3, T_4 = 4, T_WAIT = 5;
    // BusStatus (S2-S0)
    localparam logic [2:0] BS_INTA = 0, BS_IOR = 1, BS_IOW = 2, BS_HALT = 3, BS_CODE = 4,
                           BS_MEMR = 5, BS_MEMW = 6, BS_PASV = 7;
    // QueueReadState
    localparam logic [1:0] QS_NONE = 0, QS_FIRST = 1, QS_FLUSH = 2, QS_SUBS = 3;
    // MicrocodeState
    localparam logic [3:0] M_RUNNING = 0, M_WAIT_QDATA = 1, M_WAIT_QIDLE = 2, M_IO_DELAY2 = 3,
                           M_IO_DELAY1 = 4, M_WAIT_FIRST_START = 5, M_WAIT_FIRST_DONE = 6,
                           M_WAIT_SECOND_DONE = 7, M_SINGLE_WAIT = 8, M_HALT_START = 9,
                           M_HALT3 = 10, M_HALT2 = 11, M_HALT1 = 12, M_HALTED = 13,
                           M_SUSPENDING = 14;
    // Group decode flags
    localparam int G_MEMORY = 'h1, G_INITIAL_EA_READ = 'h2, G_UPTR_FROM_OPCODE = 'h4,
                   G_NON_PREFIX = 'h8, G_EA = 'h10, G_ADD_SUB_BOOL_ROT = 'h20,
                   G_NON_FLAG_SET = 'h40, G_M_NOT_ACC = 'h80, G_NON_SEGREG_EA = 'h100,
                   G_NO_DIR_BIT = 'h200, G_MICROCODED = 'h400, G_NO_WIDTH_BIT0 = 'h800,
                   G_BYTE_OR_WORD = 'h1000, G_F1ZZ_FROM_PREFIX = 'h2000, G_INC_DEC = 'h4000,
                   G_LOAD_REG_IMM = 'h10000, G_WIDTH_BIT3 = 'h20000, G_CMC = 'h40000,
                   G_HLT = 'h80000, G_REP = 'h100000, G_SEG_OVERRIDE = 'h200000,
                   G_LOCK = 'h400000, G_CLI = 'h800000, G_LOAD_SEGREG = 'h1000000;
    // Register indices
    localparam int R_CS = 1, R_PC = 4, R_IND = 5, R_OPR = 6, R_TMPA = 12, R_TMPB = 13,
                   R_FLAGS = 15, R_ONES = 21, R_AX = 24;

    // ---------------------------------------------------------------------
    // ROMs

    logic [31:0] rom_ucode [512];       // {destination, source, F/type, operands}
    logic  [7:0] rom_index [2048];
    logic [31:0] rom_groups [257];
    // UCODE_DIR "": the files by name (added to the Vivado project)
    localparam string UD = UCODE_DIR == "" ? "" : {UCODE_DIR, "/"};
    initial begin
        $readmemh({UD, "cpu8088_ucode.mem"}, rom_ucode);
        $readmemh({UD, "cpu8088_index.mem"}, rom_index);
        $readmemh({UD, "cpu8088_groups.mem"}, rom_groups);
    end
    // The translation ROM (microcode call and EA routine addresses) as a
    // function, rom_translation(), generated by make -C sim ucode: Vivado
    // 2026.1 synthesised it wrongly as a $readmemh array here (microcode
    // calls and many EA calculations went astray on the board, while the
    // simulation was right; docs/M2.md). Found on its include path.
`include "cpu8088_translation.svh"

    // ---------------------------------------------------------------------
    // State: the reference model's members

    typedef struct packed {
        logic [31:0][15:0] r;           // registers_
        logic  [3:0][7:0]  qd;          // prefetch_queue_ (ring)
        logic  [1:0]       qhead;
        logic  [2:0]       qcount;
        logic  [2:0]       queue_bytes;
        logic  [2:0]       bus_state;
        logic              prefetching;
        logic  [2:0]       bus_status;
        logic [19:0]       io_address;
        logic [15:0]       io_index;
        logic  [7:0]       io_read_data;
        logic  [7:0]       io_write_data;
        logic  [3:0]       io_segment;
        logic  [2:0]       last_bus_status;
        logic [31:0]       group;
        logic [31:0]       next_group;
        logic [15:0]       mc_ptr;
        logic [15:0]       next_mc_ptr;
        logic [15:0]       mc_return;
        logic signed [7:0] counter;
        logic  [7:0]       alu;
        logic              seg_override_on;
        logic  [1:0]       seg_override;
        logic              f1;
        logic              repne;
        logic              lock;
        logic  [7:0]       opcode;
        logic  [7:0]       mod_rm;
        logic              carry;
        logic              carry_latch;
        logic              zero;
        logic              super_zero;
        logic              auxiliary;
        logic              sign;
        logic  [7:0]       parity;      // 0 or 4, already the flag's position
        logic              overflow;
        logic  [1:0]       alu_input;
        logic  [7:0]       next_mod_rm;
        logic  [1:0]       loader_state;
        logic              rni;
        logic              inst_boundary;
        logic [15:0]       inst_address;
        logic              in_instruction;
        logic  [1:0]       queue_status;
        logic  [1:0]       next_queue_status;
        logic  [7:0]       next_queue_byte;
        logic  [2:0]       bus_segment_status;
        logic              nx;
        logic  [3:0]       mstate;
        logic  [4:0]       source;
        logic  [4:0]       destination;
        logic  [2:0]       typ;
        logic              update_flags;
        logic  [7:0]       operands;
        logic              m_is_m;
        logic              skip_rni;
        logic              use_memory;
        logic              read_prefix;
        logic              word_size;
        logic  [3:0]       segment;
        logic              dequeueing;
        logic              io_requested;
        logic              t4;
        logic              t5;
        logic              t6;
        logic              queue_flushing;
        logic              queue_filled;
        logic              interrupt_pending;
        logic              extra_halt_delay;
        logic              ready;
        logic              locking;
        logic              passive_or_halt;     // bus_.setPassiveOrHalt()
        logic              bus_lock;            // bus_.setLock()
        // Capture of this clock (CpuBusCycle)
        logic  [2:0]       cap_phase;
        logic              cap_ale;
        logic [19:0]       cap_address;
        logic  [2:0]       cap_bus_status;
        logic  [2:0]       cap_segment_status;
        logic  [2:0]       cap_memory_status;
        logic  [2:0]       cap_io_status;
        logic              cap_data_valid;
        logic  [7:0]       cap_data;
        logic  [1:0]       cap_queue_status;
        logic  [7:0]       cap_queue_byte;
        // Function results (not state; only read right after being set)
        logic [31:0]       ret;
    } st_t;

    st_t s, s_next;

    // ---------------------------------------------------------------------
    // Small helpers

    function automatic logic low_bit(logic [31:0] v);
        return v[0];
    endfunction

    function automatic logic [15:0] word_mask(st_t c);
        return c.word_size ? 16'hffff : 16'h00ff;
    endfunction

    // topBit(int/uint32)
    function automatic logic top_bit(st_t c, logic [31:0] w);
        return c.word_size ? w[15] : w[7];
    endfunction

    // topBit(bool)
    function automatic logic [15:0] top_bit_mask(st_t c, logic v);
        return v ? (c.word_size ? 16'h8000 : 16'h0080) : 16'h0000;
    endfunction

    function automatic logic [15:0] flags(st_t c);
        return c.r[R_FLAGS];
    endfunction

    function automatic logic cf(st_t c); return c.r[R_FLAGS][0];  endfunction
    function automatic logic pf(st_t c); return c.r[R_FLAGS][2];  endfunction
    function automatic logic af(st_t c); return c.r[R_FLAGS][4];  endfunction
    function automatic logic zf(st_t c); return c.r[R_FLAGS][6];  endfunction
    function automatic logic sf(st_t c); return c.r[R_FLAGS][7];  endfunction
    function automatic logic intf(st_t c); return c.r[R_FLAGS][9]; endfunction
    function automatic logic df(st_t c); return c.r[R_FLAGS][10]; endfunction
    function automatic logic of(st_t c); return c.r[R_FLAGS][11]; endfunction

    // rb(i): AL CL DL BL AH CH DH BH
    function automatic logic [7:0] rb(st_t c, logic [2:0] i);
        logic [15:0] w;
        w = c.r[R_AX + i[1:0]];
        return i[2] ? w[15:8] : w[7:0];
    endfunction

    function automatic st_t set_rb(st_t c_in, logic [2:0] i, logic [7:0] v);
        st_t c = c_in;
        if (i[2])
            c.r[R_AX + i[1:0]][15:8] = v;
        else
            c.r[R_AX + i[1:0]][7:0] = v;
        return c;
    endfunction

    function automatic logic [15:0] rw(st_t c, logic [2:0] i);
        return c.r[R_AX + i];
    endfunction

    function automatic logic [2:0] modrm_reg(st_t c);  return c.mod_rm[5:3]; endfunction
    function automatic logic [2:0] modrm_reg2(st_t c); return c.mod_rm[2:0]; endfunction

    // physicalAddress()
    function automatic logic [19:0] physical(st_t c, logic [3:0] seg, logic [15:0] off);
        return {c.r[seg], 4'h0} + {4'h0, off};
    endfunction

    function automatic logic interrupt_pending(st_t c);
        return intf(c) && c.interrupt_pending;      // nmi_requested_ is never set
    endfunction

    // queueRead(): pops the queue; the byte is returned in c.ret
    function automatic st_t queue_read(st_t c_in, logic [1:0] qs);
        st_t c = c_in;
        logic [7:0] v;
        v = c.qd[c.qhead];
        c.qhead = c.qhead + 1'b1;
        c.qcount = c.qcount - 1'b1;
        c.dequeueing = 1;
        c.next_queue_status = qs;
        c.next_queue_byte = v;
        c.ret = 32'(v);
        return c;
    endfunction

    // push_word(): a full queue drops the byte
    function automatic st_t queue_push(st_t c_in, logic [7:0] v);
        st_t c = c_in;
        if (c.qcount < 4) begin
            c.qd[c.qhead + c.qcount[1:0]] = v;
            c.qcount = c.qcount + 1'b1;
        end
        return c;
    endfunction

    // setAluCF()
    function automatic st_t set_alu_cf(st_t c_in, logic v);
        st_t c = c_in;
        if (c.carry_latch && (c.group & G_INC_DEC) == 0)
            c.carry = v;
        return c;
    endfunction

    // readFlags()
    function automatic st_t read_flags(st_t c_in);
        st_t c = c_in;
        c.carry = cf(c);
        c.overflow = of(c);
        c.parity = pf(c) ? 8'h04 : 8'h00;
        c.sign = sf(c);
        c.zero = zf(c);
        c.auxiliary = af(c);
        return c;
    endfunction

    // doPZS()
    function automatic st_t do_pzs(st_t c_in, logic [15:0] v);
        st_t c = c_in;
        c.parity = ^v[7:0] ? 8'h00 : 8'h04;
        c.zero = (v & word_mask(c)) == 0;
        c.super_zero = v == 0;
        c.sign = top_bit(c, 32'(v));
        return c;
    endfunction

    // doFlags()
    function automatic st_t do_flags(st_t c_in, logic [31:0] result, logic o, logic a);
        st_t c = c_in;
        c = do_pzs(c, result[15:0]);
        c.overflow = o;
        c.auxiliary = a;
        return c;
    endfunction

    // updateFlags()
    function automatic st_t update_flags(st_t c_in);
        st_t c = c_in;
        c.r[R_FLAGS] = (c.r[R_FLAGS] & 16'hf702) | (c.overflow ? 16'h0800 : 0) | (c.sign ? 16'h0080 : 0) |
            (c.zero ? 16'h0040 : 0) | (c.auxiliary ? 16'h0010 : 0) | 16'(c.parity) | (c.carry ? 16'h0001 : 0);
        return c;
    endfunction

    // ---------------------------------------------------------------------
    // ALU (doALU() and its helpers); the result in c.ret

    function automatic st_t alu_add(st_t c_in, logic [31:0] a, logic [31:0] b, logic ci);
        st_t c = c_in;
        logic [31:0] r;
        r = a + b + 32'(ci);
        c = do_flags(c, r, top_bit(c, (r ^ a) & (r ^ b)), ((a ^ b ^ r) & 32'h10) != 0);
        c = set_alu_cf(c, ((r ^ (a ^ b)) & (c.word_size ? 32'h10000 : 32'h100)) != 0);
        c.ret = 32'(r[15:0]);
        return c;
    endfunction

    function automatic st_t alu_sub(st_t c_in, logic [31:0] a, logic [31:0] b, logic ci);
        st_t c = c_in;
        logic [31:0] r;
        r = a - (b + 32'(ci));
        c = do_flags(c, r, top_bit(c, (a ^ b) & (r ^ a)), ((a ^ b ^ r) & 32'h10) != 0);
        c = set_alu_cf(c, ((r ^ (a ^ b)) & (c.word_size ? 32'h10000 : 32'h100)) != 0);
        c.ret = 32'(r[15:0]);
        return c;
    endfunction

    function automatic st_t alu_bitwise(st_t c_in, logic [15:0] d);
        st_t c = c_in;
        c = do_flags(c, 32'(d), 0, 0);
        c.carry = 0;
        c.ret = 32'(d);
        return c;
    endfunction

    // doRotate(v, a, carry): v and a are uint16_t parameters
    function automatic st_t alu_rotate(st_t c_in, logic [31:0] v32, logic [31:0] a32, logic carry);
        st_t c = c_in;
        logic [15:0] v, a;
        v = v32[15:0];
        a = a32[15:0];
        c.carry = carry;
        c.overflow = top_bit(c, 32'(v ^ a));
        c.ret = 32'(v);
        return c;
    endfunction

    // doShift()
    function automatic st_t alu_shift(st_t c_in, logic [31:0] v32, logic [31:0] a32, logic carry, logic aux);
        st_t c = c_in;
        c.auxiliary = aux;
        c = do_pzs(c, v32[15:0]);
        return alu_rotate(c, v32, a32, carry);
    endfunction

    function automatic st_t do_alu(st_t c_in);
        st_t c = c_in;
        logic [31:0] a, v, b;
        logic [7:0] al;
        logic low_gt9;
        a = 32'(c.r[R_TMPA + c.alu_input]);
        b = 32'(c.r[R_TMPB]);
        v = 0;
        c.ret = 0;
        case (c.alu)
        8'h00, 8'h02: c = alu_add(c, a, b, c.carry && c.alu != 0);         // ADD ADC
        8'h01: c = alu_bitwise(c, a[15:0] | b[15:0]);                       // OR
        8'h03, 8'h05, 8'h07: c = alu_sub(c, a, b, c.carry && c.alu == 3);   // SBB SUBT CMP
        8'h04: c = alu_bitwise(c, a[15:0] & b[15:0]);                       // AND
        8'h06: c = alu_bitwise(c, a[15:0] ^ b[15:0]);                       // XOR
        8'h08: c = alu_rotate(c, (a << 1) | 32'(top_bit(c, a)), a, top_bit(c, a));             // ROL
        8'h09: c = alu_rotate(c, ((a & 32'(word_mask(c))) >> 1) | 32'(top_bit_mask(c, low_bit(a))),
                              a, low_bit(a));                                                  // ROR
        8'h0a: c = alu_rotate(c, (a << 1) | 32'(c.carry), a, top_bit(c, a));                   // LRCY
        8'h0b: c = alu_rotate(c, ((a & 32'(word_mask(c))) >> 1) | 32'(top_bit_mask(c, c.carry)),
                              a, low_bit(a));                                                  // RRCY
        8'h0c: c = alu_shift(c, a << 1, a, top_bit(c, a), (a & 32'h08) != 0);                  // SHL
        8'h0d: c = alu_shift(c, (a & 32'(word_mask(c))) >> 1, a, low_bit(a), 0);               // SHR
        8'h0e: begin                                                                           // SETMO
            c.carry = 0;
            c.overflow = 0;
            c.auxiliary = 0;
            c = do_pzs(c, 16'hffff);
            c.ret = 32'hffff;
        end
        8'h0f: c = alu_shift(c, ((a & 32'(word_mask(c))) >> 1) | 32'(top_bit_mask(c, top_bit(c, a))),
                             a, low_bit(a), 0);                                                // SAR
        8'h10: begin                                                                           // PASS
            c.auxiliary = 0;
            c = do_pzs(c, a[15:0]);
            c.ret = 32'(a[15:0]);
        end
        8'h14: begin                                                                           // DAA
            al = a[7:0];
            low_gt9 = al[3:0] > 9;
            c.carry = c.carry || al[7:4] > 9 || (al[7:4] == 9 && low_gt9 && !c.auxiliary);
            c.auxiliary = c.auxiliary || low_gt9;
            v = (32'(al) + (c.auxiliary ? 32'h06 : 0) + (c.carry ? 32'h60 : 0)) & 32'hff;
            c.overflow = (~32'(al) & v & 32'h80) != 0;
            c = do_pzs(c, v[15:0]);
            c.ret = 32'(v[15:0]);
        end
        8'h15: begin                                                                           // DAS
            c.carry = c.carry || a > (c.auxiliary ? 32'h9f : 32'h99);
            c.auxiliary = c.auxiliary || a[3:0] > 9;
            v = a - (c.auxiliary ? 32'h06 : 0) - (c.carry ? 32'h60 : 0);
            c.overflow = (a & ~v & 32'h80) != 0;
            c = do_pzs(c, v[15:0]);
            c.ret = 32'(v[15:0]);
        end
        8'h16: begin                                                                           // AAA
            c.carry = c.auxiliary || a[3:0] > 9;
            c.auxiliary = c.carry;
            v = a + (c.carry ? 32'h6 : 0);
            c.overflow = (~a & v & 32'h80) != 0;
            c = do_pzs(c, v[15:0]);
            c.ret = v & 32'h0f;
        end
        8'h17: begin                                                                           // AAS
            c.carry = c.auxiliary || a[3:0] > 9;
            c.auxiliary = c.carry;
            v = a - (c.carry ? 32'h6 : 0);
            c.overflow = (a & ~v & 32'h80) != 0;
            c = do_pzs(c, v[15:0]);
            c.ret = v & 32'h0f;
        end
        8'h18: begin                                                                           // INC
            v = a + 1;
            c = do_pzs(c, v[15:0]);
            c.overflow = top_bit(c, (v ^ a) & (v ^ 32'h1));
            c.auxiliary = ((v ^ a ^ 32'h1) & 32'h10) != 0;
            c.ret = 32'(v[15:0]);
        end
        8'h19: begin                                                                           // DEC
            v = a - 1;
            c = do_pzs(c, v[15:0]);
            c.overflow = top_bit(c, (a ^ 32'h1) & (v ^ a));
            c.auxiliary = ((v ^ a ^ 32'h1) & 32'h10) != 0;
            c.ret = 32'(v[15:0]);
        end
        8'h1a: begin                                                                           // COM1
            c.carry = 0;
            c.overflow = 0;
            c.ret = 32'(~a[15:0]);
        end
        8'h1b: c = alu_sub(c, 0, a, 0);                                                        // NEG
        8'h1c: c.ret = 32'(a[15:0] + 16'd2);                                                   // INC2
        8'h1d: c.ret = 32'(a[15:0] - 16'd2);                                                   // DEC2
        default: c.ret = 0;
        endcase
        return c;
    endfunction

    // ---------------------------------------------------------------------
    // Operands

    // getMemOrReg()
    function automatic logic [15:0] get_mem_or_reg(st_t c, logic mem);
        logic [2:0] n;
        logic [15:0] r;
        if (mem) begin
            if (c.use_memory)
                return c.r[R_OPR];
            if (!c.word_size)
                return 16'(rb(c, modrm_reg2(c)));
            return rw(c, modrm_reg2(c));
        end
        if ((c.group & G_NON_SEGREG_EA) == 0)
            return c.r[modrm_reg(c) & 3'd3];
        if (!c.word_size) begin
            n = modrm_reg(c);
            r = rw(c, {1'b0, n[1:0]});
            if (n[2])
                r = {r[7:0], r[15:8]};
            return r;
        end
        return rw(c, modrm_reg(c));
    endfunction

    // setMemOrReg()
    function automatic st_t set_mem_or_reg(st_t c_in, logic mem, logic [15:0] v);
        st_t c = c_in;
        if (mem) begin
            if (c.use_memory)
                c.r[R_OPR] = v;
            else if (!c.word_size)
                c = set_rb(c, modrm_reg2(c), v[7:0]);
            else
                c.r[R_AX + modrm_reg2(c)] = v;
        end else begin
            if ((c.group & G_NON_SEGREG_EA) == 0)
                c.r[modrm_reg(c) & 3'd3] = v;
            else if (!c.word_size)
                c = set_rb(c, modrm_reg(c), v[7:0]);
            else
                c.r[R_AX + modrm_reg(c)] = v;
        end
        return c;
    endfunction

    // readSource(): the value in c.ret
    function automatic st_t read_source(st_t c_in);
        st_t c = c_in;
        c.ret = 0;
        case (c.source)
        5'd7: begin                                         // Q
            if (c.queue_bytes == 0)
                c.mstate = M_WAIT_QDATA;
            else
                c = queue_read(c, QS_SUBS);
        end
        5'd8, 5'd9, 5'd10, 5'd11:                           // A C E L (low bytes)
            c.ret = 32'(rb(c, {1'b0, c.source[1:0]}));
        5'd16, 5'd17:                                       // X B (high bytes)
            c.ret = 32'(rb(c, {1'b1, c.source[1:0]}));
        5'd18: begin                                        // M
            if ((c.group & G_M_NOT_ACC) == 0)
                c.ret = c.word_size ? 32'(c.r[R_AX]) : 32'(c.r[R_AX][7:0]);
            else if ((c.group & G_EA) == 0)
                c.ret = 32'(rw(c, c.opcode[2:0]));
            else
                c.ret = 32'(get_mem_or_reg(c, c.m_is_m));
        end
        5'd19: begin                                        // R
            if ((c.group & G_EA) == 0)
                c.ret = 32'(c.r[{2'b00, c.opcode[5:3]}]);
            else
                c.ret = 32'(get_mem_or_reg(c, !c.m_is_m));
        end
        5'd20: begin                                        // SIGMA
            c = do_alu(c);
            if (c.update_flags)
                c = update_flags(c);
        end
        5'd22: begin                                        // CR
            c.word_size = 1;
            c.ret = 32'(c.mc_ptr & 16'hf);
        end
        default:
            c.ret = 32'(c.r[c.source]);
        endcase
        return c;
    endfunction

    // writeDestination()
    function automatic st_t write_destination(st_t c_in, logic [31:0] v);
        st_t c = c_in;
        case (c.destination)
        5'd8, 5'd9, 5'd10, 5'd11:
            c = set_rb(c, {1'b0, c.destination[1:0]}, v[7:0]);
        5'd15:                                              // F
            c.r[R_FLAGS] = (v[15:0] & 16'hffd5) | 16'hf002;
        5'd16, 5'd17:
            c = set_rb(c, {1'b1, c.destination[1:0]}, v[7:0]);
        5'd18: begin                                        // M
            if (c.alu == 7) begin
                // CMP: no write back
            end else if ((c.group & G_M_NOT_ACC) == 0) begin
                if (!c.word_size)
                    c.r[R_AX][7:0] = v[7:0];
                else
                    c.r[R_AX] = v[15:0];
            end else if ((c.group & G_EA) == 0) begin
                if ((c.group & G_LOAD_REG_IMM) != 0 && !c.opcode[3])
                    c = set_rb(c, c.opcode[2:0], v[7:0]);
                else if ((c.group & G_WIDTH_BIT3) != 0 && c.opcode[3])
                    c = set_rb(c, c.opcode[2:0], v[7:0]);
                else
                    c.r[R_AX + c.opcode[2:0]] = v[15:0];
            end else begin
                c = set_mem_or_reg(c, c.m_is_m, v[15:0]);
                c.skip_rni = c.m_is_m && c.use_memory;
            end
        end
        5'd19: begin                                        // R
            if ((c.group & G_EA) == 0)
                c.r[{2'b00, c.opcode[5:3]}] = v[15:0];
            else
                c = set_mem_or_reg(c, !c.m_is_m, v[15:0]);
        end
        5'd20: c.r[R_TMPA] = {c.r[R_TMPA][15:8], v[7:0]};                 // tmpaL
        5'd21: c.r[R_TMPB] = {v[7] ? 8'hff : 8'h00, v[7:0]};             // tmpbL, sign extended
        5'd22: c.r[R_TMPA] = {v[7:0], c.r[R_TMPA][7:0]};                 // tmpaH
        5'd23: c.r[R_TMPB] = {v[7:0], c.r[R_TMPB][7:0]};                 // tmpbH
        default: c.r[c.destination] = v[15:0];
        endcase
        return c;
    endfunction

    // ---------------------------------------------------------------------
    // Microcode actions

    // condition(): result in c.ret[0]
    function automatic st_t condition(st_t c_in, logic [3:0] n);
        st_t c = c_in;
        logic j;
        case (n)
        4'h0: j = (c.group & G_F1ZZ_FROM_PREFIX) != 0 ? zf(c) == (c.f1 && c.repne)
                                                      : zf(c) != low_bit(32'(c.opcode));     // F1ZZ
        4'h1: j = c.mod_rm[6];                                                               // MOD1
        4'h2: j = (c.group & G_LOAD_REG_IMM) != 0 ? !c.opcode[3]
                                                  : !c.opcode[0] || (c.opcode & 8'h6) == 8'h2; // L8
        4'h3: j = c.super_zero;                                                              // Z
        4'h4: begin                                                                          // NCZ
            c.counter = c.counter - 1;
            j = c.counter != -1;
        end
        4'h5: j = 1;                                                                         // TEST
        4'h6: j = of(c);                                                                     // OF
        4'h7: j = c.carry;                                                                   // CY
        4'h8: j = 1;                                                                         // UNC
        4'h9: j = !c.f1;                                                                     // NF1
        4'ha: j = !c.super_zero;                                                             // NZ
        4'hb: j = (c.group & G_UPTR_FROM_OPCODE) == 0 ? c.mod_rm[3] : c.opcode[3];           // X0
        4'hc: j = !c.carry;                                                                  // NCY
        4'hd: j = c.f1;                                                                      // F1
        4'he: j = interrupt_pending(c);                                                      // INT
        default: begin                                                                       // XC
            case (c.opcode & 8'h0e)
            8'h00: j = of(c);
            8'h02: j = cf(c);
            8'h04: j = zf(c);
            8'h06: j = cf(c) || zf(c);
            8'h08: j = sf(c);
            8'h0a: j = pf(c);
            8'h0c: j = sf(c) != of(c);
            default: j = (sf(c) != of(c)) || zf(c);
            endcase
            if (c.opcode[0])
                j = !j;
        end
        endcase
        c.ret = 32'(j);
        return c;
    endfunction

    // busAccessDone()
    function automatic st_t bus_access_done(st_t c_in, logic [7:0] high);
        st_t c = c_in;
        c.r[R_OPR] = c.r[R_OPR] | {high, 8'h00};
        if (c.operands[4]) begin
            c.rni = 1;
            c.in_instruction = 0;
        end
        case (c.operands[1:0])
        2'd0: c.r[R_IND] = c.r[R_IND] + 16'd2;
        2'd1: c.r[R_IND] = c.r[R_IND] + (c.word_size ? (df(c) ? -16'd2 : 16'd2) : (df(c) ? -16'd1 : 16'd1));
        2'd2: c.r[R_IND] = c.r[R_IND] - 16'd2;
        default: ;
        endcase
        c.mstate = M_RUNNING;
        return c;
    endfunction

    // doSecondMisc()
    function automatic st_t do_second_misc(st_t c_in);
        st_t c = c_in;
        case (c.operands[2:0])
        3'd0: if (!c.skip_rni) begin                                    // RNI
            c.rni = 1;
            c.in_instruction = 0;
        end
        3'd1: if (!c.m_is_m || !c.use_memory || c.alu == 7)            // WB,NX
            c.nx = 1;
        3'd2: c.mstate = M_WAIT_QIDLE;                                  // CORR
        3'd3: begin                                                     // SUSP
            c.prefetching = 0;
            if (c.bus_state != T_4 && c.bus_state != T_IDLE)
                c.mstate = M_SUSPENDING;
            else
                c.bus_status = BS_PASV;
        end
        3'd4: begin                                                     // RTN
            c.r[R_FLAGS][0] = c.carry;
            c.mc_ptr = c.mc_return;
            c.mstate = M_SINGLE_WAIT;
        end
        3'd5: c.nx = 1;                                                 // NX
        default: ;
        endcase
        return c;
    endfunction

    // canStartPrefetch(): result in c.ret[0]
    function automatic logic can_start_prefetch(st_t c);
        if (!c.prefetching)
            return 0;
        if (c.io_requested || c.bus_status != BS_PASV || c.t4)
            return 0;
        if (c.queue_filled)
            return 0;
        return 1;
    endfunction

    // startIO()
    function automatic st_t start_io(st_t c_in);
        st_t c = c_in;
        c.mstate = M_IO_DELAY1;
        if (c.bus_state == T_3 || c.bus_state == T_WAIT || can_start_prefetch(c))
            c.mstate = M_IO_DELAY2;
        if (c.bus_state == T_4 || c.bus_state == T_IDLE)
            c.bus_status = BS_PASV;
        c.io_requested = 1;
        return c;
    endfunction

    function automatic logic [15:0] mc_index(st_t c);
        // microcode word number for the pointer (the match decoder column)
        return 16'(({8'h00, rom_index[c.mc_ptr[12:2]]} << 2) + 16'(c.mc_ptr[1:0]));
    endfunction

    // doSecondHalf()
    function automatic st_t do_second_half(st_t c_in);
        st_t c = c_in;
        case (c.typ)
        3'd0: begin                                                     // short jump
            c = condition(c, c.operands[7:4]);
            if (c.ret[0]) begin
                c.mc_ptr = (c.mc_ptr & 16'h1ff0) + 16'(c.operands[3:0]);
                c.mstate = M_SINGLE_WAIT;
            end
        end
        3'd1: begin                                                     // precondition ALU
            c.alu = {3'b000, c.operands[7:3]};
            c.carry_latch = 1;
            c.nx = c.operands[0];
            if (c.m_is_m && c.use_memory && c.alu != 7 && (c.group & G_EA) != 0)
                c.nx = 0;
            c.alu_input = c.operands[2:1];
            if (c.alu == 8'h11) begin                                   // XI
                c = read_flags(c);
                c.alu = {5'b0, (c.opcode[7] ? c.mod_rm[5:3] : c.opcode[5:3])} | (c.opcode[6] ? 8'h08 : 8'h00) |
                    ((c.group & G_ADD_SUB_BOOL_ROT) != 0 ? 8'h00 : 8'h10);
            end
        end
        3'd4: begin
            case (c.operands[6:3])
            4'd0: c.counter = c.word_size ? 8'sd15 : 8'sd7;            // MAXC
            4'd1: begin                                                 // FLUSH
                c.queue_bytes = 0;
                c.qhead = 0;
                c.qcount = 0;
                c.next_queue_status = QS_FLUSH;
                c.queue_flushing = 1;
            end
            4'd2: c.f1 = !c.f1;                                         // CF1
            4'd3: c.r[R_FLAGS] = c.r[R_FLAGS] & ~16'h0300;              // CITF
            4'd4: begin                                                 // RCY
                c.carry = 0;
                c.carry_latch = 0;
            end
            4'd6: begin                                                 // CCOF
                c.carry = 0;
                c.r[R_FLAGS] = c.r[R_FLAGS] & ~16'h0801;
            end
            4'd7: begin                                                 // SCOF
                c.carry = 1;
                c.r[R_FLAGS] = c.r[R_FLAGS] | 16'h0801;
            end
            default: ;                                                  // WAIT and others
            endcase
            c = do_second_misc(c);
        end
        3'd6: c = start_io(c);
        3'd5, 3'd7: begin                                               // long jump or call
            c = condition(c, c.operands[7:4]);
            if (c.ret[0]) begin
                c.skip_rni = 0;
                if (c.typ == 7)
                    c.mc_return = c.mc_ptr;
                c.mc_ptr = 16'(rom_translation(8'((32'(c.typ & 3'd2) << 6) + ((32'(c.operands) << 3) & 32'h78) +
                    ((c.group & G_INITIAL_EA_READ) == 0 ? 32'd4 : 32'd0) + (c.mod_rm[7:6] == 0 ? 32'd1 : 32'd0))) >> 1);
                c.mstate = M_SINGLE_WAIT;
            end
        end
        default: ;
        endcase
        return c;
    endfunction

    // busStart()
    function automatic st_t bus_start(st_t c_in);
        st_t c = c_in;
        logic memory;
        memory = (c.group & G_MEMORY) != 0;
        case (c.operands[6:5])
        2'd0: c.bus_status = memory ? BS_MEMR : BS_IOR;
        2'd1: c.bus_status = BS_INTA;
        2'd2: c.bus_status = memory ? BS_MEMW : BS_IOW;
        default: c.bus_status = BS_HALT;
        endcase
        return c;
    endfunction

    // executeMicrocode()
    function automatic st_t execute_microcode(st_t c_in);
        st_t c = c_in;
        logic [31:0] w;
        logic [1:0] seg;
        logic [3:0] base_segment;
        case (c.mstate)
        M_RUNNING: begin
            w = rom_ucode[mc_index(c)];
            c.mc_ptr = {c.mc_ptr[15:4], c.mc_ptr[3:0] + 4'd1};       // advanceMicrocodePointer()
            c.destination = w[28:24];
            c.source = w[20:16];
            c.typ = w[10:8];
            c.update_flags = w[11];
            c.operands = w[7:0];
            c = read_source(c);
            if (c.mstate != M_WAIT_QDATA) begin
                c = write_destination(c, c.ret);
                c = do_second_half(c);
            end
        end
        M_WAIT_QDATA:
            if (c.queue_bytes != 0) begin
                c.mstate = M_RUNNING;
                c = read_source(c);
                c = write_destination(c, c.ret);
                c = do_second_half(c);
            end
        M_SUSPENDING:
            if (c.bus_state == T_4)
                c.mstate = M_RUNNING;
        M_WAIT_QIDLE:
            if (!(c.bus_status != BS_PASV || c.bus_state == T_4 || c.t4)) begin
                c.r[R_PC] = c.r[R_PC] - 16'(c.queue_bytes);
                c.queue_bytes = 0;
                c.mstate = M_RUNNING;
            end
        M_IO_DELAY2:
            if (!(!c.ready && (c.bus_state == T_3 || c.bus_state == T_WAIT)))
                c.mstate = M_IO_DELAY1;
        M_IO_DELAY1:
            if (c.bus_state != T_4)
                c.mstate = M_WAIT_FIRST_START;
        M_WAIT_FIRST_START:
            if (c.bus_status == BS_PASV) begin
                c.io_write_data = c.r[R_OPR][7:0];
                c.io_segment = {2'b00, c.operands[3:2]};
                base_segment = (c.group & G_EA) != 0 ? c.segment : c.io_segment;
                if (c.io_segment == 3)
                    c.io_segment = c.seg_override_on ? {2'b00, c.seg_override} : base_segment;
                else if (c.io_segment == 1)
                    c.io_segment = 9;           // no segment: a register that stays 0
                c.io_index = c.r[R_IND];
                c.io_address = physical(c, c.io_segment, c.io_index);
                c.mstate = M_WAIT_FIRST_DONE;
                c = bus_start(c);
            end
        M_WAIT_FIRST_DONE: begin
            if (!c.word_size)
                c.io_requested = 0;
            if (c.bus_status == BS_PASV) begin
                c.io_write_data = c.r[R_OPR][15:8];
                c.r[R_OPR] = 16'(c.io_read_data);
                if (!c.word_size)
                    c = bus_access_done(c, 8'h00);
                else begin
                    c.io_index = c.r[R_IND] + 16'd1;
                    c.io_address = physical(c, c.io_segment, c.io_index);
                    c.mstate = M_WAIT_SECOND_DONE;
                    c = bus_start(c);
                end
            end
        end
        M_WAIT_SECOND_DONE: begin
            c.io_requested = 0;
            if (c.bus_status == BS_PASV)
                c = bus_access_done(c, c.io_read_data);
        end
        M_SINGLE_WAIT:
            c.mstate = M_RUNNING;
        M_HALT_START: begin
            c.prefetching = 0;
            c.mstate = M_HALT3;
            if (c.bus_status == BS_PASV)
                c.mstate = M_HALT2;
        end
        M_HALT3:
            if (c.bus_status == BS_PASV)
                c.mstate = M_HALT2;
        M_HALT2:
            c.mstate = M_HALT1;
        M_HALT1:
            c.mstate = M_HALTED;
        M_HALTED:
            if (interrupt_pending(c)) begin
                if (c.extra_halt_delay)
                    c.extra_halt_delay = 0;
                else begin
                    c.rni = 1;
                    c.in_instruction = 0;
                    c.mstate = M_RUNNING;
                end
            end
        default: ;
        endcase
        return c;
    endfunction

    // ---------------------------------------------------------------------
    // Instruction loader

    // setNextMicrocode()
    function automatic st_t set_next_microcode(st_t c_in, logic [1:0] next_state, logic [15:0] next_mc);
        st_t c = c_in;
        c.next_mc_ptr = next_mc;
        c.loader_state = next_state | 2'd1;
        c.next_group = rom_groups[next_mc[12:4]];
        return c;
    endfunction

    // readOpcode()
    function automatic st_t read_opcode(st_t c_in, logic [1:0] next_state);
        st_t c = c_in;
        if (!c.read_prefix) begin
            if (interrupt_pending(c))
                return set_next_microcode(c, next_state, 16'h1002);
            if (c.r[R_FLAGS][8])                    // trap flag
                return set_next_microcode(c, next_state, 16'h1000);
        end
        if (c.queue_bytes != 0) begin
            if (!c.in_instruction) begin
                c.inst_boundary = 1;
                c.in_instruction = 1;
            end
            // The queue entry's address: bytes are queued at PC, which
            // then counts up
            c.inst_address = c.r[R_PC] - 16'(c.qcount);
            c = queue_read(c, QS_FIRST);
            return set_next_microcode(c, next_state, 16'(c.ret[7:0]) << 4);
        end
        c.loader_state = next_state & 2'd2;
        return c;
    endfunction

    // startInstruction()
    function automatic st_t start_instruction(st_t c_in);
        st_t c = c_in;
        if ((c.group & G_NON_PREFIX) != 0) begin
            c.seg_override_on = 0;
            c.f1 = 0;
            c.repne = 0;
            if (c.lock) begin
                c.lock = 0;
                c.bus_lock = 0;
            end
        end
        c.opcode = c.next_mc_ptr[11:4];         // uint8_t: interrupts (0x100+) wrap to 0
        c.group = c.next_group;
        return c;
    endfunction

    // lookupEACalculationAddress()
    function automatic st_t lookup_ea(st_t c_in);
        st_t c = c_in;
        logic [15:0] t;
        t = rom_translation(8'(8'd2 + {2'b00, c.mod_rm[2:0], 3'b000} + (c.mod_rm & 8'hc0)));
        c.segment = t[0] ? 4'd2 : 4'd3;
        c.mc_return = c.mc_ptr;
        c.mc_ptr = t >> 1;
        return c;
    endfunction

    // startMicrocodeInstruction()
    function automatic st_t start_microcode_instruction(st_t c_in);
        st_t c = c_in;
        c.loader_state = 2;
        c.read_prefix = 0;
        c = start_instruction(c);
        c.mc_ptr = c.next_mc_ptr;
        c.word_size = 1;
        if ((c.group & G_NO_WIDTH_BIT0) == 0 && !c.opcode[0])
            c.word_size = 0;
        if ((c.group & G_BYTE_OR_WORD) == 0)
            c.word_size = 0;
        c = read_flags(c);
        c.alu = 0;
        c.alu_input = 0;
        c.m_is_m = (c.group & G_NO_DIR_BIT) != 0 || !c.opcode[1];
        c.rni = 0;
        c.nx = 0;
        c.skip_rni = 0;
        c.mstate = M_RUNNING;
        if ((c.group & G_EA) != 0) begin
            c.carry_latch = 0;
            c.mod_rm = c.next_mod_rm;
            if ((c.group & G_UPTR_FROM_OPCODE) == 0) begin
                c.mc_ptr = (16'(c.mod_rm << 1) & 16'h70) | 16'hf00 | (16'(c.opcode[0]) << 12) | (16'(c.opcode[3]) << 7);
                c.mstate = M_SINGLE_WAIT;
            end
            c.use_memory = c.mod_rm[7:6] != 2'b11;
            if (c.use_memory) begin
                c = lookup_ea(c);
                c.mstate = M_SINGLE_WAIT;
            end
        end
        return c;
    endfunction

    // startNonMicrocodeInstruction()
    function automatic st_t start_non_microcode_instruction(st_t c_in);
        st_t c = c_in;
        c.loader_state = 0;
        c = start_instruction(c);
        c.read_prefix = 0;
        if ((c.group & G_LOCK) != 0) begin
            c.locking = 1;
            c.read_prefix = 1;
            return c;
        end
        if ((c.group & G_REP) != 0) begin
            c.f1 = 1;
            c.repne = !c.opcode[0];
            c.read_prefix = 1;
            return c;
        end
        if ((c.group & G_SEG_OVERRIDE) != 0) begin
            c.seg_override_on = 1;
            c.seg_override = c.opcode[4:3];
            c.read_prefix = 1;
        end
        if ((c.group & G_HLT) != 0) begin
            c.loader_state = 2;
            c.rni = 0;
            c.nx = 0;
            c.mstate = M_HALT_START;
            c.extra_halt_delay = !((c.bus_state == T_IDLE && !c.t5 && !c.t6 && c.bus_status == BS_PASV) ||
                (c.t5 && c.last_bus_status != BS_CODE));
            return c;
        end
        if ((c.group & G_CMC) != 0) begin
            c.r[R_FLAGS][0] = !c.r[R_FLAGS][0];
            c.inst_boundary = 1;
            return c;
        end
        if ((c.group & G_NON_FLAG_SET) == 0) begin
            case (c.opcode & 8'h06)
            8'h00: begin c.r[R_FLAGS][0] = c.opcode[0];  c.inst_boundary = 1; end   // CLC STC
            8'h02: begin c.r[R_FLAGS][9] = c.opcode[0];  c.inst_boundary = 1; end   // CLI STI
            8'h04: begin c.r[R_FLAGS][10] = c.opcode[0]; c.inst_boundary = 1; end   // CLD STD
            default: ;
            endcase
        end
        return c;
    endfunction

    // ---------------------------------------------------------------------
    // One CPU clock: simulateCycle()

    function automatic st_t simulate_cycle(st_t c_in, logic rdy, logic [7:0] data_in, logic int_line);
        st_t c = c_in;
        logic [2:0] next_state;
        logic write, prefetch_completing, data_phase;
        logic [2:0] transfer, strobes;
        logic [7:0] queue_byte;

        c.inst_boundary = 0;
        c.queue_status = c.next_queue_status;
        queue_byte = c.next_queue_byte;
        c.next_queue_status = QS_NONE;
        next_state = c.bus_state;
        write = c.bus_status == BS_MEMW || c.bus_status == BS_IOW;
        c.t6 = c.t5;
        c.t5 = c.t4;
        c.t4 = 0;
        c.ready = rdy;
        prefetch_completing = 0;

        // completeIO(), inlined below
        case (c.bus_state)
        T_1: next_state = T_2;
        T_2: begin
            c.bus_segment_status = c.io_segment == 0 ? 3'd0 : c.io_segment == 2 ? 3'd1 :
                c.io_segment == 3 ? 3'd3 : 3'd2;
            if (c.bus_status == BS_INTA)
                c.bus_lock = c.mstate == M_WAIT_FIRST_DONE;
            next_state = T_3;
        end
        T_3, T_WAIT: begin
            if (c.bus_state == T_3 && c.bus_status == BS_CODE && c.queue_bytes == 3 && !c.dequeueing)
                c.queue_filled = 1;
            if (!c.ready)
                next_state = T_WAIT;
            else begin
                c.io_read_data = write ? c.io_write_data : data_in;
                c.passive_or_halt = 1;
                c.last_bus_status = c.bus_status;
                c.bus_status = BS_PASV;
                next_state = T_4;
            end
        end
        T_4: begin
            if (c.last_bus_status == BS_CODE)
                prefetch_completing = 1;
            next_state = T_IDLE;
            c.t4 = 1;
        end
        default: ;
        endcase

        // Bus cycle capture
        c.cap_phase = c.bus_state;
        c.cap_ale = c.bus_state == T_1;
        c.cap_address = c.bus_state != T_IDLE ? c.io_address : 20'd0;
        c.cap_bus_status = (c.bus_state == T_1 || c.bus_state == T_2 ||
            ((c.bus_state == T_3 || c.bus_state == T_WAIT) && !c.ready)) ? c.bus_status : BS_PASV;
        c.cap_segment_status = (c.bus_state != T_1 && c.bus_state != T_IDLE) ? c.bus_segment_status : 3'd4;
        data_phase = c.bus_state == T_3 || c.bus_state == T_WAIT;
        transfer = data_phase && c.ready ? c.last_bus_status : c.bus_status;
        c.cap_memory_status = 0;
        c.cap_io_status = 0;
        c.cap_data_valid = 0;
        c.cap_data = 0;
        if (c.bus_state == T_2 || data_phase) begin
            strobes = write ? (c.bus_state == T_2 ? 3'd2 : 3'd3) : 3'd4;
            if (transfer == BS_CODE || transfer == BS_MEMR || transfer == BS_MEMW)
                c.cap_memory_status = strobes;
            else if (transfer == BS_IOR || transfer == BS_IOW)
                c.cap_io_status = strobes;
            c.cap_data_valid = data_phase && c.ready;
            if (c.cap_data_valid)
                c.cap_data = c.io_read_data;
        end
        c.cap_queue_status = c.queue_status;
        c.cap_queue_byte = queue_byte;

        if (c.dequeueing) begin
            c.dequeueing = 0;
            c.queue_bytes = c.queue_bytes - 1'b1;
        end
        if (c.queue_bytes < 3 ||
            (c.bus_state == T_IDLE && (c.last_bus_status != BS_CODE || (!c.t4 && !c.t5)))) begin
            if (c.bus_state == T_IDLE && !(c.t4 && c.last_bus_status == BS_CODE) && c.queue_bytes < 4)
                c.queue_filled = 0;
        end

        if (c.loader_state[1])
            c = execute_microcode(c);

        if (c.locking) begin
            c.locking = 0;
            c.lock = 1;
            c.bus_lock = 1;
        end

        case (c.loader_state)
        2'd0: c = read_opcode(c, 2'd0);
        2'd1, 2'd3: begin
            if ((c.group & G_NON_PREFIX) != 0) begin
                c.seg_override_on = 0;
                c.f1 = 0;
                c.repne = 0;
                if (c.lock) begin
                    c.lock = 0;
                    c.bus_lock = 0;
                end
            end
            if ((c.next_group & G_MICROCODED) == 0)
                c = start_non_microcode_instruction(c);         // 1BL
            else if ((c.next_group & G_EA) == 0)
                c = start_microcode_instruction(c);             // SC
            else begin
                c.loader_state = 1;
                if (c.queue_bytes != 0) begin
                    c = queue_read(c, QS_SUBS);                 // SC
                    c.next_mod_rm = c.ret[7:0];
                    c = start_microcode_instruction(c);
                end
            end
        end
        default:                                                // 2
            if (c.rni)
                c = read_opcode(c, 2'd0);
            else if (c.nx)
                c = read_opcode(c, 2'd2);
        endcase

        if (prefetch_completing) begin
            c = queue_push(c, c.io_read_data);
            c.queue_bytes = c.queue_bytes + 1'b1;
            c.r[R_PC] = c.r[R_PC] + 16'd1;
        end

        if (next_state == T_IDLE && c.bus_status != BS_PASV) begin
            next_state = T_1;
            c.passive_or_halt = c.bus_status == BS_HALT;
            if (c.bus_status == BS_CODE) begin
                c.io_index = c.r[R_PC];
                c.io_address = physical(c, c.io_segment, c.r[R_PC]);
            end
        end
        if (can_start_prefetch(c)) begin
            c.bus_status = BS_CODE;
            c.io_segment = 1;
        end
        if (c.queue_flushing) begin
            c.queue_flushing = 0;
            c.prefetching = 1;
        end
        c.bus_state = next_state;
        c.interrupt_pending = int_line;
        return c;
    endfunction

    // reset()
    function automatic st_t reset_state();
        st_t c;
        c = '0;
        c.r[R_CS] = 16'hffff;
        c.r[R_ONES] = 16'hffff;
        c.r[R_FLAGS] = 16'h0002;
        c.mc_ptr = 16'h1800;
        c.bus_state = T_IDLE;
        c.bus_status = BS_PASV;
        c.last_bus_status = BS_PASV;
        c.prefetching = 1;
        c.mstate = M_RUNNING;
        c.ready = 1;
        c.bus_segment_status = 3'd4;
        c.passive_or_halt = 1;
        return c;
    endfunction

    // ---------------------------------------------------------------------

    always_comb begin
        s_next = s;
        if (ld_en) begin
            // Test port: registers, then queue bytes as setPrefetchQueue()
            if (ld_reg_we)
                s_next.r[ld_reg] = ld_value;
            if (ld_queue_we) begin
                s_next = queue_push(s_next, ld_queue_byte);
                s_next.queue_bytes = s_next.queue_bytes + 1'b1;
                s_next.r[R_PC] = s_next.r[R_PC] + 16'd1;
                s_next.queue_filled = s_next.queue_bytes == 4;
            end
        end else if (ce)
            s_next = simulate_cycle(s, ready, din, intr);
    end

    always_ff @(posedge clk) begin
        if (rst)
            s <= reset_state();
        else
            s <= s_next;
    end

    assign bus_state = s.bus_state;
    assign bus_status = s.bus_status;
    assign last_bus_status = s.last_bus_status;
    assign io_address = s.io_address;
    assign io_data = s.io_read_data;
    assign cap_phase = s.cap_phase;
    assign cap_ale = s.cap_ale;
    assign cap_address = s.cap_address;
    assign cap_bus_status = s.cap_bus_status;
    assign cap_segment_status = s.cap_segment_status;
    assign cap_memory_status = s.cap_memory_status;
    assign cap_io_status = s.cap_io_status;
    assign cap_data_valid = s.cap_data_valid;
    assign cap_data = s.cap_data;
    assign cap_queue_status = s.cap_queue_status;
    assign cap_queue_byte = s.cap_queue_byte;
    assign inst_boundary = s.inst_boundary;
    assign nxt_passive_or_halt = s_next.passive_or_halt;
    assign nxt_bus_lock = s_next.bus_lock;
    assign inst_address = s.inst_address;
    assign dbg_mc_ptr = s.mc_ptr;
    assign dbg_mstate = s.mstate;
    assign dbg_loader_state = s.loader_state;
    assign dbg_opcode = s.opcode;
    always_comb
        for (int i = 0; i < 32; i++)
            dbg_regs[i] = s.r[i];
    assign dbg_queue_bytes = s.queue_bytes;
endmodule

`default_nettype wire
