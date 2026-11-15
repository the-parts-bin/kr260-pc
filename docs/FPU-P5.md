# A Pentium-style x87 for the P5 build

Design note, 2026-11-13. Scope: the Pentium-like CPU only (z486 with `P5=1`,
`FAST=1` in the x87). The 486 build (`P5=0`) must not change behaviour; any
shared-file change has to be a no-op for `FAST=0`. Numbers marked *estimate*
are mine, not measured.

## 1. Where things stand

### 1.1 Structure

The x87 is a 387-style coprocessor behind z486's integer core
(`cache/z486/x87/`, patches 0001-0031 applied):

| Block | File | Role |
|---|---|---|
| CPU side | `x87_unit.sv` | Direct paths that skip the 386 ESC routines: register forms (`direct_reg`, `dcmd_pending_r`), m16/m32 loads (`direct_active`, operand read by paging), m64 load (`direct_ld64_r`), m32/m64 stores and FNSTSW AX (`direct_st_r`, `st_state`, read-ahead `pf_state`), WAIT (`direct_wait_r`). Everything else uses I/O cycles to ports F8/FC. |
| Bridge | `x87_bridge.sv` | One request at a time: `BR_IDLE -> BR_DISPATCH -> (BR_READ_WAIT -> BR_COMPLETE)`. A write is posted, a read completes when control answers. |
| Control | `x87_control.sv` (3000 lines) | Command decode ROM, stack, `top`, `tag_word`, `control_word`, `status_flags`, the transfer state machines (`rx_kind`, `tx_kind`), stores, transcendental programs (`poly_*`), FPREM, FSCALE, log/exp, BCD. One command at a time: `core_cmd_ready` needs every pending flag clear. |
| Executor | `x87_executor.sv` (1900 lines) | Microsequenced add, multiply, divide/sqrt (one quotient bit per iteration), conversions, classification. FAST adds `fast_add_go` (3-stage add: align; add+normalize; round+pack) and `fast_mul_go` (product captures, round+pack) for two normal operands. |
| Stack | `x87_stack_mem.sv` | 8 x 80 bits, raw m80 format, two synchronous ports. All accesses go through one mux (`stack_port_addr_a/b`, control lines ~1075-1100). |
| FIFO | `x87_transfer_fifo.sv` | One three-word queue shared by both directions. |
| Integer side | `z486.sv` lines ~3171-3240, `scripts/ucode_optimize.py` | `x87_direct_candidate` comes from a recipe with `RECIPE_ACTION_X87_DIRECT` (`hardwired_control.sv`); the instruction then runs a microcode overlay. `stall_x87_direct` holds the core. `event_control.sv` turns ERROR# into #MF (CR0.NE=1) or a freeze until IGNNE# (NE=0). |

Internal format: `x87_reg_t` (`x87_pkg.sv`) has a 53-bit significand plus
guard/round/sticky. PC=10 and PC=11 both round to 53 bits (`precision_control
== 2'b00` is the only other case). The stack keeps raw m80, so FLD m80 / FSTP
m80 and FSAVE/FRSTOR copy all 64 mantissa bits, but arithmetic sees 53. This is
the 486 build's behaviour too, and the 486 build is our golden model.

The microcode overlays (`cache/z486/ucode_recipes.md`) and their length:

| Path | Words | Overlay |
|---|---|---|
| Register form | 2 | 9D1-9D2 |
| FLD/FADD... m32, FILD m32 | 2 | 9C5-9C6 |
| FILD m16, DE m16 | 2 | A2A-A2B |
| FST/FSTP/FIST m32 | 6 | 9D3-9D8 |
| FLD m64, DC m64 | 8 | A10-A17 |
| FST/FSTP m64 | 8 | A00-A07 |
| FNSTSW AX | 5 | A20-A24 |
| WAIT | 2 | A28-A29 |

### 1.2 Where the clocks go

A dependent FADD/FMUL, FAST, from my reading of `x87_control.sv` (cycle A is
control accepting the command):

| Cycle | What happens |
|---|---|
| A | `core_cmd_valid && core_cmd_ready`: `command_pending`, stack addresses set |
| A+1 | `command_pending`: decode ROM and both stack rows out, dispatch, `v2_exec_pending` |
| A+2 | `v2_exec_start` -> `fast_add_go`/`fast_mul_go` |
| A+3, A+4 | `fa1`/`fa2` (or `fm1`/`fm2`) |
| A+5 | `fast_done_r`: result written with `write_stack_raw` (patch 0017) |
| A+6 | `stack_write_a` still blocks `core_cmd_ready` |
| A+7 | next command accepted |

Seven clocks, of which three are arithmetic. The bridge (issue -> posted
write -> `cmd_valid`) costs two more but overlaps with the previous command in
a chain; a lone instruction pays it. Measured (docs/M7.md 19, 22):

| Instruction | 486 build | Pentium-like now | Real Pentium | Where the Pentium-like clocks go |
|---|---|---|---|---|
| FADD/FMUL dependent | 15 / 12 | 7 | 3 (pipelined, 1/clock) | 4 of protocol/control around a 3-clock schedule |
| FXCH | 3 | 2-3 | 0 (paired) | overlay words + a full command with two stack writes |
| FILD m16 / m32 | 26 / 15 | 4 / 5 | 3 | paging read, direct handoff, `command_pending`, one-step convert, push |
| FLD m64 | 24 | 8 | 1 | 8 overlay words, two reads, `direct_hi_pending` |
| FSTP m64 | 44 | 11-13 | 2 | 8 overlay words, three control cycles from command to first dword, FIFO reads |
| FNSTSW AX | 14.5 | 8.5 | 2 | waits until every older command is done, bridge read, 5 words |
| FNSAVE / FRSTOR | | ~320 / ~270 | ~125-150 / ~70-95 | the 386 routines: 27 dwords through port cycles and the bridge |
| FDIV | | not measured | 19/33/39 by PC | microsequencer, one quotient bit per iteration (*estimate* 60+) |

Rule of thumb: 3 to 5 clocks of protocol per instruction, and nothing overlaps
because control takes one command at a time.

### 1.3 POD

The race is x87-bound. The vertex loop at 004E1771 (FILD m32 x2, FXCH, FMUL,
FXCH, FMUL, FXCH, FADD, FXCH, FMUL, FXCH, FADDP, FADDP, FSTP m64; 14 x87
instructions) costs about 85 clocks a pass against about 15 on a Pentium.
Accounted with the table: FILD 2 x 5, FXCH 5 x 2.5, arithmetic 6 x 7, FSTP m64
12, the rest (integer and loop) about 8. Arithmetic is half, FXCH and the
memory forms the other half. The sound mixer (FILD m16, FMUL, FADD, FSTP m64
then an integer reload of the same qword) is 53 clocks a sample.

### 1.4 Timing and area today

The pci-voodoo build of 2026-11-13 12:12 (`core/out/utilization.rpt`,
`timing_summary.rpt`, MACHINE=pci-voodoo OSC_DIV=7):

| Resource | Used | Of | |
|---|---|---|---|
| CLB LUTs | 101,267 | 117,120 | 86.5% (15.8k free) |
| Registers | 65,672 | 234,240 | 28% |
| BRAM tiles | 137.5 | 144 | 95.5% |
| URAM | 60 | 64 | 94% |
| DSP | 151 | 1248 | 12% |

WNS 0.008 ns on the machine clock (100.24 MHz), and the worst path is in the
x87: `executor/mul_p00` (DSP) to `executor/result_r_reg[exp]`, 29 logic levels.
That is the FAST multiply's one-step round and pack (`fm_result_c`). Any new
multiply must be pipelined deeper than today's, not shallower.

## 2. What a Pentium FPU does that this software uses

- **FXCH is free.** The P5 keeps a register pointer per stack slot; FXCH swaps
  two pointers in the decode stage and pairs with the preceding FP op (V pipe).
  POD's code is scheduled around that: an FXCH before almost every operation.
- **FADD/FSUB/FMUL pipelined**: 3 clocks latency, a new one every clock
  (Agner Fog's tables give FMUL a new start only every second clock on the
  P5; to check against the Pentium manual). The compiler interleaves
  independent chains through FXCH so the pipe stays full.
- **FDIV/FSQRT not pipelined**: FDIV 19/33/39 clocks by PC, FSQRT about 70;
  integer instructions run alongside. POD's inner loops do not divide per
  vertex (to check with a profile).
- **Memory operands through the integer load/store path**: FLD m64 1 clock,
  FILD 3, FST m64 2, 64-bit data path to the cache.
- **FNSTSW AX 2 clocks**, used after FCOM for branches (with SAHF).
- **FNSAVE ~125-150, FRSTOR ~70-95**: Windows 98 thread switches with lazy FPU
  save (#NM on CR0.TS).
- **Exceptions**: in-order pipeline with *safe instruction recognition*: in its
  first execute stage the FPU decides from the exponents whether the
  instruction can raise an unmasked exception; if it can, later FP
  instructions are held until it completes. Results that need assists
  (denormals) take microcode.
- **Delayed exception semantics, which we must keep**: an unmasked exception
  sets ES (and B); it is reported at the next *waiting* FP instruction or WAIT,
  as #MF with CR0.NE=1, or as FERR# (IRQ13) and a freeze until IGNNE# with
  NE=0. The no-wait forms (FNSTSW, FNSTCW, FNSTENV, FNSAVE, FNCLEX, FNINIT)
  do not report it. FIP/FCS/FOP/FDP name the faulting instruction.
  `event_control.sv` already implements the integer side of all this
  (`x87_no_wait`, `x87_frozen`, `seq_conditions.x87_error`).

## 3. Proposed architecture (P5 build only)

### 3.1 Principle

z486 issues one instruction per clock at best from D2, through hardwired
recipes or microcode. No dual issue, so no pairing. The realistic target is:
**one x87 instruction issued per clock from a hardwired recipe, executed in a
pipelined FP unit that keeps going while the integer core moves on**, with
the existing x87 kept as a slow engine for everything else.

One architectural state, two engines, never both active:

```
 D2 issue --(P5 FP recipe)--> FIQ (4 entries) --> FP pipe (add/mul, convert)
    |                              |  rename map, scoreboard   | writeback
    |                              v                           v
    |                     +---------------- PRF 8 x 80 raw ------------+
    |                     |  top, tags, CW, SW (architectural)         |
    |                     +--------------------------------------------+
    +--(everything else)--> today's overlays / 386 routines --> bridge -->
                           x87_control + x87_executor (slow engine)
                           stack port -> PRF through the rename map
```

### 3.2 Attaching to z486

What changes on the integer side (all behind `P5`):

1. **Recipes.** A new recipe action (say `RECIPE_ACTION_FPU_P5`) with
   one-uStep hardwired recipes for the hot forms: D8/DC/DE register
   FADD/FSUB/FSUBR/FMUL(P), D9 C0-CF FLD ST(i)/FXCH, DD D8-DF FSTP ST(i), FCHS,
   FABS, FLD1, FLDZ, FCOM/FCOMP/FUCOM(P) register forms. `hardwired_control.sv`
   accepts it only when `P5` (`issue_hardwired = recipe.hardwired && !disabled`
   gets a P5 qualifier); the decode ROM is shared, so on the 486 the entry
   falls back to today's routine, as the overlays already do.
2. **Issue gate.** `d2_ready` gets a term "FIQ full", from registered state
   only. The issue and stall nets are the core's timing-critical paths
   (patch 0022 used the bridge's registered `idle` for this reason; the VIPT
   loads use "occupancy check on registered older-token state only").
3. **Memory loads** (FLD m32/m64, FILD m16/m32, D8/DC/DA/DE memory
   arithmetic): the VIPT load token (`hardwired_load_token_t`,
   `vipt_load_ex_r`) gets an FP destination: the fault-checked dword goes into
   the FIQ entry instead of a GPR. m64 is two tokens (the D-cache data path is
   32 bits) or a widened read (open question). Faults happen before the FIQ
   entry exists, so a faulting load changes nothing (x87_m32_page_fault,
   x87_pf_ld_m64, x87_m16_operands' page crossing).
4. **Stores** (FST/FSTP m32/m64, FIST/FISTP m32): a hardwired store recipe
   whose data comes from the FP unit. The store word is held (as `store_hold`
   does now) until the scoreboard says ST(0) is ready, then writes one or two
   dwords. The pop, C1 and the conversion flags commit when the last store
   word executes without a fault; a fault leaves the x87 untouched (the rule
   of patches 0011/0024/0025: x87_pf_st_m32, _m64, _m64_hi, _m64_pe,
   x87_pf_after, x87_pf_fst_m64).
5. **FNSTSW AX**: a recipe that waits for the FP unit to drain, then commits
   the status word to AX through the deferred-commit path (the MEM
   `commit_sel` that writes OPR_R one cycle later).
6. **Pointers**: keep pulsing `x87_reg_commit` / `x87_load_commit` /
   `x87_store_commit` into `data_unit.sv` at issue (patches 0018/0020). In
   masked mode they may run ahead of execution, which is invisible: every
   reader of them (FNSTENV, FNSAVE) drains first.
7. **Gates kept from today**: CR0.EM/TS (`direct_allowed`) -> the slow
   routine raises #NM; ES set and a waiting instruction -> the slow routine
   raises #MF or freezes.

What stays: everything not listed (m80, m64 integer, BCD, FLDCW/FSTCW,
FLDENV/FSTENV, transcendentals, FPREM, FSCALE, FXTRACT, FDIV/FSQRT, FINIT,
FCLEX) keeps its overlay or routine and runs on the slow engine, after a drain.

### 3.3 The FP unit (`x87_p5.sv`, new)

**FIQ.** In-order queue, 4 entries (*estimate*: pipeline depth plus one).
Each entry: FOP, operand data if any, a store flag. Once in the FIQ an
instruction is architecturally retired from the integer core's view. So,
unlike today's direct paths ("no command outlives its instruction"), a
`cancel` (interrupt, fault, flush) must **not** clear the FIQ; it drains on
its own. The FIQ also serves as the replay buffer (below).

**Rename map.** `map[0:7]`, 3 bits each, indexed by architectural row
(`top + i`, explicit 3-bit arithmetic: see patch 0026 for what a widened index
did on Vivado). Since x87 has exactly eight registers and issue is in order,
renaming is a permutation, not a free list. FXCH swaps two map entries and
the two 2-bit tags; `top` and the tag word stay architectural, so FSTENV,
FSAVE and the slow engine see the usual state. The slow engine uses the PRF
through `map[]` at its single stack port mux (control ~1075), so x87_control
needs no other change for renaming. This is the same map the near-term
in-protocol plan needs; build it once.

**PRF.** 8 x 80 bits in flip-flops (not BRAM: 95% used, and the pipe needs
2 reads + up to 2 writes a clock). Raw m80 as today, with `x87_from_m80` on
read and `x87_to_m80` on write. Keeping raw m80 is what makes FLD m80/FSTP m80
and FSAVE exact; keeping the same conversions keeps bit-exactness with the 486
build.

**Pipeline.** Issue from the FIQ head when operands are ready:

| Stage | Add/sub | Multiply | Load convert | Store convert |
|---|---|---|---|---|
| E0 | read PRF / bypass, classify, safety check | same | m32/m64/i16/i32 to m80 (`normal_m32_to_m80`, `int32_to_m80`, m64) | read ST(0) |
| E1 | align (`fa_big_c`, `fa_aligned_c`) | DSP partial products | (pass) | `fast_fst` round |
| E2 | add + normalize (`fa_sum_c`, `fa_norm_c`) | sum limbs | (pass) | data to store word |
| E3 | round + pack (`fa_result_c`) | normalize + round (`fm_*`) | (pass) | |
| E4 (mul only, if needed) | | pack | | |

Fixed latency per class, results written in order at the end (loads padded),
with a bypass from the last stage to E0. Latency 3 for add; multiply 3 or 4
depending on what closes at 100 MHz (today's one-step round is the worst path
of the build). In-order writeback keeps C1 and C3-C0 right without sequence
tags; sticky flags are ORs.

**Scoreboard.** One "pending" bit per physical register plus the stage that
will produce it; E0 stalls the FIQ head when a source is pending and not
bypassable this cycle. A store's hold uses the same bit for ST(0).

**Speculative top/tags.** Issue updates a front copy of `top` and tags (for
the map and stack-fault detection); the architectural copy is updated at
writeback. With everything masked, a stack fault yields the indefinite and
IE+SF, which the pipe can do.

**Safety and replay** (masked mode). The pipe handles two normal operands and
zeros with normal-range results (*decision*: also infinities and NaNs if the
LUT cost is small). Anything else (denormal operand, overflow/underflow,
unsupported special) is detected in E0/E1: the pipe flushes the younger
entries (nothing has been written, writeback is at the end), drains, hands
that one instruction to the slow engine through the bridge (it computes the
bit-exact result and flags), then reissues the younger entries from the FIQ.
This is the Pentium's safe-instruction check turned into a replay.

**Unmasked exceptions.** When `queue_safe` is false (any of the six masks
clear, or ES set: the existing `&control_word[5:0] && error_n`), the P5
recipes fall back to today's paths. Exceptions then behave exactly as now,
already tested. Glide and POD run with exceptions masked (x87_glide_cw), so
this costs nothing where it matters; a strict alternative (serial issue in
the new unit) can come later if some program needs speed with unmasked
exceptions.

**Handoff to the slow engine.** Before a slow command: FIQ and pipe empty,
then `top`, tags, CW and SW are loaded into x87_control (a FAST-only state
load port, one cycle). After it: the fast unit reads them back from control's
outputs (`status_word`, `control_word`, `tag_word`). The PRF is shared through
the map, so no data is copied. x87_control keeps its own registers for the
486 build; the FAST changes are a port mux and a load enable.

**FNSAVE/FRSTOR/FSTENV/FLDENV.** First phase: drain, then the slow routines
as today (correct, slow). Later: P5 microcode overlays that stream 27 dwords
straight from the PRF in architectural order (ST(0) first, via `map[top+i]`),
the tag word computed from tags (FSAVE's full tag word needs the class of
each row: `stack_tag_from_m80` per row, already in control), and the pointer
registers from `data_unit.sv`. Each dword is a plain store word: about 27-40
clocks plus overhead (*estimate* 60-80 total), below the Pentium's.

**MMX later.** MMn is the mantissa of physical register Rn, which is
`PRF[map[n]]` here. MMX instructions set `top` to 0 and all tags valid; EMMS
empties them. The rename map does not get in the way.

## 4. Reuse versus rewrite

| Reused as is | Reused, re-pipelined | New |
|---|---|---|
| `x87_pkg.sv` conversions (`x87_from_m80`, `x87_to_m80`, `x87_from_m32/m64`, tags) | FAST add stages (`fa_*`), split into E1-E3 with their own stage registers | FIQ, rename map, scoreboard, bypass |
| `fast_fst`, `normal_m32_to_m80`, `int32_to_m80`, `directed_increment` (move from control/executor into the package) | FAST multiply (`mul_p*`, `mul_limb*`, `fm_*`): today `mul_p11_r`/`mul_limb1_r` are overwritten by the next start, so they need per-stage copies; one more stage for timing | P5 recipes and the FP destination on the VIPT load token, store data from the unit |
| All of x87_control + executor as the slow engine: FDIV/FSQRT, transcendental programs (`x87_poly_rom.svh`), FPREM, FSCALE, FXTRACT, log/exp, BCD, m80/i64, specials | `x87_stack_mem` replaced by the PRF port in FAST | handoff (state load into control, drain) |
| `event_control.sv` #MF/freeze, `data_unit.sv` pointers | | P5 FNSAVE/FRSTOR overlays (phase 4) |

Once the new unit covers them, the FAST-only direct paths of patches
0015-0029 (bridge-side register posting, m64 overlays' x87 handoff, the
store read-ahead) can be removed from the P5 build to win back LUTs; the 486
never used them.

## 5. Verification

- **Golden model**: the 486 build. The differential method already in use
  (random FPU blocks ending in FNSAVE and a dump to port E4, run on
  `obj_dir_p5x` and `obj_dir_x87`, logs compared) carries over unchanged.
  Extend the generator: FXCH-heavy chains, independent interleaved chains
  (to fill the pipe), zeros, infinities, NaNs, denormals, m64 stores that
  overflow/underflow, every PC/RC, FLDCW in the middle, FNSAVE/FRSTOR in the
  middle (as x87_pod_switch does), interrupts (`+fuzz_irq_period`), slow
  memory (`+mem_latency`).
- **Unit testbenches**: `tb_x87_executor`, `tb_x87_core`, and TestFloat
  (`run_x87_testfloat.sh`, f64 add/sub/mul/div/sqrt in four roundings) against
  the new add/multiply pipes in isolation, before they are wired into z486.
- **Both suites** in both configurations (158/158 each as of patch 0031). The
  x87 tests that pin down the semantics the new unit touches:
  - memory faults: x87_m32_page_fault, x87_m16_operands, x87_pf_ld_m64,
    x87_pf_st_m32, x87_pf_st_m64, x87_pf_st_m64_hi, x87_pf_st_m64_pe,
    x87_pf_fst_m64, x87_pf_after, x87_pf_st_split, x87_pf_sav,
    x87_pf_sav_split, x87_pf_rstor, x87_pf_env, x87_pf_ldenv;
  - state: x87_env32, x87_env_pointers, x87_fcompp_top7, x87_pop_st0,
    x87_frstor_et0, x87_stcw_pop, x87_glide_cw, x87_pod_switch;
  - arithmetic: x87_m64_operands, x87_store_rounding, x87_qemu_exceptions,
    x87_qemu_special, x87_arithmetic, x87_pod_length, x87_heap32.
- **Gaps to fill** (new tests): no existing test delivers #MF (CR0.NE=1) or
  freezes on FERR#/IGNNE# from an unmasked exception; add both, run on both
  builds before changing anything. Also: an interrupt while the FIQ holds
  work (the handler's FNSAVE must see it done); a special operand in the
  middle of a full pipe (replay); FXCH followed by FSTENV/FNSAVE (tag word
  through the map); FRSTOR followed by FXCH chains.
- **Co-simulation hook**: `cosim_x87_idle` in `x87_unit.sv` must include
  "FIQ and pipe empty".
- **Micro-benchmarks** (x87_timing style, RDTSC, P5 only): the POD vertex loop
  copied from 004E1771, the mixer loop, `fadd magic; fstp qword; mov reg,[x]`,
  and fpusave_timing. These give the per-phase numbers below.
- **Lint**: the Verilator `-cc` run without `-Wno-UNOPTFLAT` before every
  bitstream (memory: LUTLP-1), and 3-bit arithmetic written as 3-bit on the
  map and tags (Verilator wraps, Vivado drops: patch 0026).
- **Board**: POD race fps (5.9 now), Anubis, Win98 with POD menus (the gamma
  pow), Quake on the 486 bitstream unchanged.

### FPGA risk

- **Area** (*estimate*): PRF 640 FFs plus two 8:1 x 80 read muxes and bypass
  (~1k LUTs), FIQ and scoreboard (~0.5k), duplicated add/mul stage registers
  (FFs, plenty), conversions and E0 classification (~1-2k), integer-side
  recipes and store data mux (~0.5-1k): 3-5k LUTs gross, partly paid back by
  removing the FAST direct paths. 15.8k LUTs are free, but at 90%+ routing
  gets harder. Get the real x87 share first with `report_utilization
  -hierarchical` on the next pci-voodoo checkpoint.
- **BRAM/URAM**: none needed (PRF in FFs). Good, because they are at 95%.
- **DSP**: plenty (12%); the multiplier can use DSP pipeline registers freely.
- **Timing**: the worst path of the build is already the x87 multiply's round.
  The new multiply gets an extra stage; the integer-side risk is the FIQ-full
  term in `d2_ready`/`stall`, which must be a register. Builds take ~47 min
  with ExplorePostRoutePhysOpt; one at a time.

## 6. Phases

Each phase keeps both suites passing and the 486 build bit-identical. Effort
is relative to patches 0015-0029 (about six days of work for the FAST x87).
POD loop clocks are *estimates* from the accounting in 1.3; they assume the
loop's integer part stays at about 8 clocks.

| Phase | Content | Effort | POD loop | Main risk |
|---|---|---|---|---|
| 0 (planned, in protocol) | Rename map at control's stack port, FXCH without a command; maybe overlapping commands | 2-4 days | ~85 -> ~75 | FXCH while older commands are still in the bridge (map must apply in order) |
| 1 | New unit: PRF, map, FIQ, scoreboard, pipelined add/mul, register-form P5 recipes; today's m32/m16/m64 overlays and store overlays re-pointed to hand data to/from the new unit instead of the bridge; handoff to the slow engine; masked-only | 2-3 weeks | ~75 -> ~40 | handoff bugs; FIQ surviving interrupts; multiply timing |
| 2 | Loads through the VIPT load token, stores as hardwired store words, FNSTSW AX by recipe | 1-2 weeks | ~40 -> ~30 | load token changes touch the core's most critical paths |
| 3 | Replay for specials/denormals inside the pipe (until then they drain to the slow engine, correct but slow); FCOM forms, FLD1/FLDZ, FCHS/FABS in the pipe | 1 week | small for POD, protects against slow cases | replay correctness |
| 4 | P5 overlays for FNSAVE/FRSTOR/FSTENV/FLDENV from the PRF | 1 week | none in the loop; ~320/270 -> ~60-80 clocks each | tag word and pointer layout in 16/32-bit and real/protected formats (x87_env32, x87_pf_sav*) |
| 5 (optional) | FXCH folded into the preceding FP instruction's issue (0 clocks, like the Jcc fold); faster FDIV (radix 4) if a profile asks for it | 1-2 weeks | ~30 -> ~25 | D2 lookahead; FDIV only if profiled |

Phase 1 before 2 because 1 holds the whole state change (rename, PRF,
handoff) and can be validated with the existing operand paths; phase 2 then
only changes how data arrives. The expected end state is about 25-30 clocks a
pass against 85 now and 15 on a Pentium; the gap left is mostly that z486
issues one instruction a clock and FXCH costs a slot unless phase 5 is done.

Order rule for every phase: write the new tests first, run them on both builds
(the 486 must pass them unchanged), then implement.

## 7. Decisions (2026-11-13)

1. Precision: the 53-bit internal significand stays (numeric software is not
   a target); the 486 build stays the bit-exact reference.
4. m64 loads: widen the D-cache read to 64 bits (also useful for MMX later).
5. Area: the FAST direct paths of patches 0015-0029 go once the new unit
   replaces them. If the S3 and the Voodoo then do not fit together, a
   simpler 2D card (a Cirrus Logic with only a blitter, of which the user has
   one) can replace the S3.
7. Phase 0 (the rename map in today's x87) goes ahead first.

Phase 0 done (2026-11-13, z486 patch 0032): the stack renamed through rmap
at the stack RAM's address ports, FXCH taken into a one-entry hold and
applied as a map and tag swap in the first otherwise idle cycle (also the
cycle a result is still being written); a faulting one replays as a command.
An FXCH hold alone, without the map, gained nothing: the replayed FXCH still
cost its three x87 clocks in the serial chain. POD's loop (x87_pod_loop_timing,
mem_latency 5, warm): 95 to 72 clocks a pass. Random chains:
scripts/x87_chains.py.

Phase 0b (patch 0033): the next command takes the result being written,
dependent FADD/FMUL 7 to 6 clocks.

Phase 1, first part (2026-11-13, patches 0034 and 0035). The plan changed
in one respect: the unit sits inside x87_control, behind the command
interface it already has (register forms posted by the direct path, loads
through direct_m32), instead of new recipes in z486's decoder. So nothing
changed on the integer side, and the core's critical issue paths are not
touched; the CPU side still costs the direct path's clocks per instruction,
which new recipes can cut later. x87_p5_pipe (0034) is the pipelined
add/multiply, bit-exact with the FAST path (make -C sim x87p5-pipe,
200,000 cases). The unit (0035): a four-entry queue, issue in order one a
clock, results written back in order three clocks later (the pipe, or a
delay line for FLD ST(i) and the loads), stack effects at issue, a
scoreboard with a bypass from the writeback; stack faults and non-normal
operands replayed into the core as ordinary commands once the unit is
empty; control's registers the only copy of the state. Register
FADD/FSUB/FSUBR/FMUL, FLD ST(i), FXCH, FLD m32/m64 and FILD m16/m32 are
in it. POD's loop (x87_pod_loop_timing, corrected: it had lost the first
FILD): 94 to 64 clocks a pass.

Phase 1, second part (patches 0036-0040):
- 0036: the CPU side. A register-form x87 instruction that went direct ends
  at its overlay's first word (a synthetic RNI, as the folded Jcc's), so
  they issue every two clocks instead of every three (the first word, then
  the RNI delay slot where the next one issues; first written down here as
  one a clock, a misreading of the RDTSC overhead). POD's loop 64 to 53.
- 0037: one-dword loads (m32, m16) end at their first word too (held until
  the fault-checked operand has gone to the x87); FAST stores launch behind
  a posted command instead of falling back (FLD ST(0); FSTP m32 32 to 14).
- 0038: FST/FSTP ST(i), FCHS, FABS, FLD1, FLDZ in the unit.
- 0039: arithmetic with an m32/i32/m64/i16 operand (FMUL m32 8 to 3 clocks).
- 0040: register compares (FCOM, FCOMP, FUCOM, FUCOMP, FCOMPP, FUCOMPP).

Phase 1, third part (patches 0041-0044):
- 0041: the executor's own FAST add/multiply pipelines off (the unit has
  its pipe; they were the build's worst path and cost LUTs).
- 0042: zeros in the unit's pipe and loads.
- 0043: every FAST direct store posts its command at once.
- 0044: test x87_pf_reg_after (an x87 register form behind a store that
  faults) and a simulation-only trace of the store path (+trace_p5).

On the board (2026-11-13, POD race, frames a second from the
grBufferSwap stub; the same track varies about 10%):

| Build | Sound on | Sound off |
|---|---|---|
| old x87, 66 MHz memory bus | 4.7 | 9.0 (10.0 in an earlier run) |
| unit, patches to 0041 | 5.2 | 9.2 |
| unit, patches to 0043 | 5.8 | 10.1 |

The loop went from 94 to 53 clocks a pass but POD gained 10-20%: the loop
is no longer what limits it. Sound costs about 43% of the frame rate, as
periodic stalls (frames between 70 and 325 ms with sound on).

Where POD's loop spends its 53 clocks now (x87_pod_loop_timing, warm, the
P5 testbench with +trace_p5):

| Part | Clocks a pass | What sets it |
|---|---|---|
| 10 register forms (FXCH, FMUL, FADD, FADDP) | 20 | two clocks each: the overlay's first word, then the RNI delay slot |
| 3 FILD m32 | 12 | four each: the direct load's demand read through paging |
| FSTP m64 | ~9 | ~3 of it the old engine (command decode, store start, convert); the rest the overlay's two store words |
| ADD, ADD, DEC, JNZ (taken) | ~6 | the integer side |
| waiting on the last FADDP's result for the store | ~3 | the pipe's latency |

Both big items are on the CPU side, in the core's issue logic:
- One a clock for register forms needs (a) the dead-slot issue (B1,
  hardwired_control) extended to them: an x87 register form that went
  direct as predecessor (its first word is dead once direct_reg_r is set,
  as a direct load's is), and as successor (no GPR, flag or EA reads; the
  forms the unit takes, from opcode and ModR/M); (b) their commands past the
  bridge, which takes one every two clocks (accept, then dispatch); (c) the
  next launch allowed while the previous command is taken. Care: a
  command must not reach the x87 for an instruction a fault then squashes
  (x87_pf_reg_after covers the case reachable today).
- FILD at about one a clock needs the VIPT load token with an x87
  destination (section 3.2, item 3).
Both touch the core's critical issue paths, with the P5 bitstream at 0.000 ns
of slack (88.7% of LUTs). Estimated gain: about 16 of the 53 clocks; on the
evidence above, a few percent of POD's frame rate.

Area (P5 bitstream with 0043): the x87 is 17,900 of 103,900 LUTs: executor
7,300 (its sequencer 3,900), the unit's pipe 2,600, the transfer FIFO 2,200,
the command ROM 2,100, the register stack 2,000.

Phase 3 (patch 0045). The forms phase 3 listed (FCOM/FUCOM and their pops,
FLD1, FLDZ, FCHS, FABS, FST/FSTP ST(i)) were already in the unit (0035-0040),
and an operand that is not normal or zero was already replayed into the slow
engine. What was missing was the range check: the pipe, like the old FAST
pipelines, took any two normal operands, and its result exponent wrapped
around on an overflow or a tiny result. Testing that showed the slow engine
did the same: the add/subtract and multiply microprograms (both builds)
packed their exponent in 15 bits, so 1.5 * 2^16000 squared gave 2.25 *
2^-16127 with no flags. 0045 fixes the microprograms (unbounded exponents;
a tiny result denormalized before its one rounding; the masked overflow
response) and gives the unit the Pentium's safe-instruction check: an add or
multiply issues only when its result cannot leave the range whatever the
significands (x87_mul_in_range, x87_add_in_range); the others replay. Test
x87_p5_range checks 115 edge results against an exact model of the format;
x87_chains.py --extreme mixes m80 values near both ends of the range into
random chains. Specials (infinities, NaNs, denormal operands) stay with the
slow engine: correct, and rare enough in the software that matters.

Phase 4 so far (patch 0046). Measured on the P5 testbench (RDTSC, warm):
FNSAVE 319 clocks, FRSTOR 270, FNSTENV 113, FLDENV 106, against a real
486's 143-154, 120-131, 56-67 and 44. Plain stores and loads of the same
108 bytes take 71 and 39, so the time is the ESC routines': six native
microcode words a dword (the x87 port and memory share IND, so each dword
swaps it twice) plus the bridge's four states a read. 0046 lets paging's
x87 reads use the bridge's fast completion (control has each stream word
ready in the FIFO): FNSAVE 265, FNSTENV 99. The rest needs the overlays
planned above (a word read into OPR_R by the unit, written, IND += 4: two
or three clocks a dword, about 110 for FNSAVE or FRSTOR). Not done: Windows
9x switches FPU state lazily (CR0.TS), so these run only when a second task
uses the FPU, and at today's cost a thousand a second would be 0.3% of the
CPU.

Left for later: stores in the unit (2-3 clocks a store: skip the old
engine's decode and start stages, take ST(0) at its writeback); FNSTSW AX
without a full drain (6 clocks now); the CPU-side items above; the m64
load's eight-word overlay; specials in the pipe (if a profile asks); FDIV.

Still open: 2 (unmasked exceptions: fallback proposed), 3 (multiply latency,
after a synthesis trial), 6 (one source behind P5 proposed), 8 (specials in
the pipe or replay, after a profile).

Timing room (patches 0049-0050, 2026-11-15). The CPU's near-critical paths
were one chain: a stall term, uc_exec, q_flush, i_issue, then the segment
unit, the ROM address and the D2 registers. The issue now takes no-stall
views of uc_exec and q_flush (checked against the real ones), the segment
unit selects the issue's INIT_SEG only at its registers, D2's flat/readable
qualifiers are registers, and the P5 unit converts memory operands on entry
to its queue. pci-voodoo: CPU endpoints within 0.3 ns of failing 253 -> ~50.

Register forms one a clock (patch 0051, with the overlays below). An x87 register form that goes
direct ends in its first word, which is now a dead slot (B1) for its
successor, but only in the clock its command leaves (the x87 hold does not
freeze the ROM output register); x87 register forms are B1 successors of
another such form or of a hardwired recipe without memory (a predecessor
that may still fault would squash an instruction whose command already
went); a launch may proceed while the previous command is taken; the bridge
holds a second command, taken from registered state only. POD's loop (16
passes) 838 -> 694 clocks. Tests x87_b1_successor (a register form whose
command waits, then CALL/RET, PUSH/POP, ALU, Jcc, a store) and the existing
x87_pf_reg_after. Two combinational loops that Verilator's UNOPTFLAT check
missed came up only in Vivado's DRC (LUTLP-1): paging's x87 accept formed
through the unit's own requests, and a hold on the bridge's acceptance.

FNSAVE, FRSTOR, FNSTENV, FLDENV (patch 0051). The 387-protocol routines
of FNSAVE and FRSTOR (entries 3F0 and 45C, each a protection test that
redirects to 449 or 4B5) move each dword with six words: IND switched to
the data port and back. Each is copied whole (A40-AA8, AB0-B0E) but for its
transfer subroutine, and the protection unit redirects into the copy when
the unit took the instruction; FNSTENV and FLDENV (3ED, 459) run the same
routines with MISC1 set, so only their first words are copied.
The new subroutines: FNSAVE's three words a dword (the unit hands the next
data-port word into OPR_R, read ahead while COUNTR says more follow);
FRSTOR's four (memory read, IND step, the unit posts OPR_R to the data
port, TMPH). The 32-bit formats only (a stream word is a dword); the 16-bit
ones take the original routines. FNSAVE 266 -> 148 clocks, FRSTOR 271 ->
169, the pair 536 -> 316 (a real 486: about 265-285), FNSTENV 100 -> 77,
FLDENV 107 -> 83. Tests x87_pf_save (a #PF in the middle of the image) and
x87_save16; x87_chains.py saves and restores after every block.

Beyond POD (2026-11-15). Test x87_ops_timing times about fifty x87
instructions on the P5 testbench (RDTSC, warm, each block ending in FNSTSW
AX so its commands have finished), against the Pentium's figures, to find
what ordinary compiled code pays for. Register arithmetic was already at
the Pentium's latency; the gaps were the float-to-integer conversion (every
C cast: MSVC's `_ftol` is FNSTCW, FLDCW, FISTP m64, FLDCW), compares with
FNSTSW, FRNDINT, FDIV and the transcendentals.

Integer stores and the control word (patch 0052). The unit's store kind
takes FIST/FISTP m16 and m32 and FISTP m64 too, converted in one step
(fast_fist: the rounding as the slow engine's, C1 for a magnitude rounded
up, PE); the unit takes a value only when its exponent alone shows the
result fits (|x| < 2^(n-2), or below 2^(n-1) with an integer part short of
the largest), so out-of-range values, -2^(n-1) and specials replay to the
slow engine, which raises IE. On the CPU side FISTP m64 shares FST m64's
overlay, and FIST/FISTP m16 and FNSTCW have overlays of their own that set
the word width (BITS16) in a word before the write check, in either
operand size. FLDCW reads its word as FILD m16 does (control takes it as
its routine's data-port word); FNSTCW reads the F8 port, as FNSTSW AX.
Neither records FIP/FDP/FOP. Clocks:

| | Before | Now | Pentium |
|---|---|---|---|
| FIST m32 | 20 | 7 | 6 |
| FLD ST; FISTP m16 / m32 / m64 | 39 / 25 / 45 | 11 / 11 / 14 | 1+6 |
| FLDCW / FNSTCW | 24 / 15 | 4 / 8 | 8 / 2 |
| `_ftol` | 113 | 35 | ~20 |

Tests x87_fist (39 values, four rounding controls, every width, against a
table from the 486 build; and a word write at a segment's limit) and
x87_cw_fast (fixed bits, a rounding control reaching the next FIST,
pointers, a #PF on each); x87_chains.py adds the integer stores, FLDCW
and FNSTCW.

Compares, FNSTSW AX and FRNDINT (patch 0053). FCOM/FCOMP m32 and m64
and FICOM/FICOMP m16 and m32 came with their operand on the direct load
paths but drained the unit for the slow compare; the unit now takes them
(PK_MCMP). FNSTSW AX takes control's status word directly once nothing is
in flight (status_now_valid, registered state only), with no command or
bridge read. FRNDINT is one step in the unit (mask the fraction, add one
at the binary point when rounding up), for values with no significand
bits beyond the slow engine's 53.

| | Before | Now | Pentium |
|---|---|---|---|
| FCOM m32; FNSTSW AX; SAHF | 20 | 13 | 9 |
| FTST; FNSTSW AX | 13 | 10 | 7 |
| FNSTSW AX | 7 | 5 | 6 |
| FLD ST; FRNDINT; FSTP ST | 115 | 8.5 | 9-20 |

What is left of the compare is the m32 operand's demand read through
paging (about four clocks: the VIPT load token would make it one) and the
compare's three clocks to writeback, which FNSTSW waits for. Tests x87_mcmp
and x87_frndint (tables from the 486 build); the chains add memory
compares and FRNDINT.

FDIV (patch 0054). x87_p5_div, beside the pipe: restoring division, two
quotient bits a clock (56 bits and a sticky bit from the remainder in 28
clocks), rounded to 24 or 53 bits as the pipe's multiply. FDIV and FDIVR
in register and memory forms (FIDIV too) are operation 3 of the unit's
arithmetic kinds; the queue head starts the divide once its operands are
ready and issues (its writeback, through the delay line) when the quotient
is there, so results stay in order. The unit takes operands with no
significand bits beyond 53 (the slow engine divides by the divisor's 53)
and a quotient exponent in range; a zero divisor, specials and the rest
replay. FDIV 66 -> 34 clocks (a Pentium: 33 at double precision, 39 at
extended). FSQRT was already at the Pentium's (74 against 70).

The slow engine's divide never sets C1 (none of x87_fdiv's 514 inexact
quotients has it), where a real x87 sets it for a quotient rounded up; the
unit matches the slow engine, so a fix would go into both.

FILD m64 (patch 0055). It shares FLD m64's routine and so its overlay; the
unit converts the integer exactly on entry to the queue when it fits 53
bits (longer ones replay). FILD m64, FSTP ST 27 -> 10.4 clocks. The slow
engine truncates longer integers to 53 bits with no rounding and no PE (a
real x87 loads them exactly), another place the 53-bit significand shows.

The slow engine's arithmetic in the pipe (patch 0056). Removing the
executor's own FAST pipelines (0041) had also slowed the transcendental
programs, FPREM and FSCALE, which are built from its adds and multiplies.
The executor's start now hands those to the unit's pipe when it can take
them (it is idle whenever control's core runs a command), the result
returning as the executor's. FSIN 690 -> 491, FPTAN 757 -> 558, FPATAN 412
-> 389. The rest is the program's sequencing: about 48 dependent
operations at five clocks of decode, operand reads, issue and wait each,
around the pipe's three. Interleaving the independent sine and cosine
polynomials, with the next word read during the wait, would roughly halve
it; a Pentium is at 16-126 clocks. The chains now include FSIN, FCOS,
F2XM1, FSQRT, FSINCOS, FPTAN, FPATAN, FYL2X, FSCALE, FPREM and FPREM1.

Tried and dropped: a bypass from the delay line's first two stages for
values known at issue (loads, FLD ST(i)), so a load would feed the next
instruction a clock after its issue. POD's loop stayed at 694 clocks and
the micro tests moved by a clock or none (memory operands already fold
into the arithmetic), not worth the head's operand path. Stores still
cost 7 clocks (FST m32) against a Pentium's 2: a unit store waits until
nothing is in flight (its C1 and PE, and the status word a faulting write
restores, depend on that), then its result goes back through a bridge
read; taking it straight from the unit, as FNSTSW AX now does, is the
remaining step.

Stores handed to the unit, and the P5's own decode ROMs (patches 0057,
0058). A value store no longer posts its FOP through the bridge: the unit
hands it to control's queue through the direct interface the cycle after
issue, as a load's operand. Its first result word enters the transfer
queue as it issues, so the result reaches the store word three clocks
after issue instead of five. FNSTCW takes the control word without a
command, as FNSTSW AX takes the status word. The m16 store and FNSTCW
overlays lose their write check, as the m64 one had: a store's pop
commits at the next issue, and a faulting write drops the transfer.

The m32 store overlay is shared with the 486, whose unit posts the command
after that check. So the decode ROMs now have a P5 twin
(pla_entry_rom_p5.hex, pla_group_entry_p5.hex): an overlay marked p5 in
ucode_optimize.py wins over the shared one for its source entry in the
P5's images only, and decoder.sv reads them when P5 is set. The P5's m32
store overlay (B10-B14) has no write check. The 486's images are
unchanged.

| Instruction | Before | After |
|---|---|---|
| FST m32, FIST m32 | 7 | 5 |
| FLD ST + FSTP m32 / FISTP m16, m32 | 10.9 | 9.9 |
| FLD ST + FSTP m64 / FISTP m64 | 13.9 | 12.9 |
| FNSTCW | 8 | 6 |
| _ftol (MSVC) | 35 | 32 |

A store behind a load or copy still waits for that writeback: the unit
issues a store only when nothing is in flight (its C1, PE and the status a
faulting write restores are in order that way). Moving the store's flag
update into the delay line would lift that. Loads stay at about four
clocks: the operand is registered a clock before the retire, and taking
it straight from the data cache would put its hit logic in the core's
stall path.

Patch 0057 keeps the bridge's take_cmd as a net of its own: synthesis had
mapped direct_stall's term onto a LUT shared with the acceptance of a
store's command, which has the cancel in it, a combinational loop the
logic does not have (LUTLP-1 after 0053).

## 7a. Open questions as first posed

1. **Precision.** Keep the 53-bit internal significand (bit-exact with the 486
   build, which stays the golden model; cheaper multiplier), or move to true
   64-bit extended for the P5 (more faithful to a Pentium, but needs a new
   reference such as softfloat extF80 and would differ from the 486)? I
   recommend keeping 53 bits now.
2. **Unmasked exceptions**: fall back to today's paths (proposed), or build
   serial issue into the new unit?
3. **Multiply latency** 3 (Pentium) or 4 (safer at 100 MHz)? Decide after a
   synthesis-only run of the pipe alone.
4. **m64 loads**: two dword tokens, or widen the D-cache read to 64 bits?
5. **Area budget**: if the build will not close, what may give way (Voodoo
   features, S3 memory size, the FAST direct paths early)?
6. **Fork**: the plan stays in one z486 source behind `P5`; the earlier rule
   was "fork only for structural work such as dual issue". This is structural
   in the x87 but contained in a new module plus P5-only recipes. Keep one
   source?
7. **Phase 0**: still worth doing in-protocol, given phase 1 replaces the
   protocol for these forms? (The map carries over, so I would do it.)
8. **Special values in the pipe** (infinities, NaNs) versus replay: profile
   POD for how often they occur before spending LUTs.
