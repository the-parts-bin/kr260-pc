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

## 8. Completing the in-pipeline FPU (plan, 2026-11-30)

### 8.1 Where it stands

Patches 0034-0063 built most of section 3 inside `x87_control`, behind the
existing command and direct interfaces rather than as a separate unit: the
queue (`p5q`), the rename map (`rmap`), the scoreboard (`p5_pend`), the delay
line and in-order writeback, `x87_p5_pipe` (add/sub/mul, 3 clocks, one a
clock) and `x87_p5_div`. Register arithmetic, FXCH and FDIV are at the
Pentium's figures. What is left between z486 and a Pentium is in how
instructions and their data reach and leave the unit:

| Path today | Clocks | Pentium | Why |
|---|---|---|---|
| FLD/FILD m32, m16 | ~4 | 1-3 | demand read through paging; operand registered a clock before the retire |
| FLD m64 / FILD m64 | 8 / 10 | 1 / 3 | 8 overlay words, two dword reads, `ld64_*` handoff |
| FST m32, FIST m32 | 5 | 2 | store issues only with nothing in flight; result through the transfer FIFO and a bridge read into OPR_R |
| FSTP m64 (after a load) | 12.9 | 2 | as above, plus 8 overlay words and the read-ahead |
| FNSTSW AX | 5 | 2 | waits for the unit to drain; 5 overlay words |
| `_ftol` | 32 | ~20 | FNSTCW + FLDCW + FISTP m64 + FLDCW, each an overlay |
| Rare forms (m80, BCD, env, FNSAVE) | slow | | 386 routines through ports F8/FC, the bridge and the transfer FIFO |

The x87 is 21.3k LUTs (18.2% of the device) in p77, the CPU without it
about 27.5k; the per-module split inside the x87 is not reliable (Vivado
moves logic across the small instances), so the area won back by removing
the port path is a result to measure, not a promise.

### 8.2 The end state

One FP front end for every ESC instruction on the P5:

- **Decode.** The decoder's P5 images (patch 0058's mechanism) send every
  D8-DF form to a new recipe action, `RECIPE_ACTION_FPU`: one uStep for the
  register forms and the loads, one per dword for the stores. No overlay
  microcode, no I/O cycles. The decoded FOP goes to the unit's queue at
  issue (as `direct_fop` now).
- **Loads.** The VIPT load token gets an FP destination: the fault-checked
  operand goes into the queue entry instead of a GPR, in the cycle the load
  retires. m64 needs the D-cache read widened to 64 bits (decision 4); m80 and
  the env/state images are sequences of such loads (3, 7 or 27 dwords) into a
  small operand buffer beside the queue.
- **Stores.** A store recipe's data comes from the unit: the value store's
  result (ST(0) converted by `fast_fst`/`fast_fist`) is muxed straight onto the
  store data path when the scoreboard says it is ready, no transfer FIFO, no
  bridge read, no OPR_R detour. The store's C1/PE and pop move into the delay
  line, so a store may issue behind work in flight; a faulting write still
  drops them (the rule of 0011/0024/0025). m80 and the images stream from the
  operand buffer the same way.
- **Status.** FNSTSW AX and FNSTCW read the unit's words through the deferred
  commit path once the scoreboard allows, by recipe.
- **The slow engine** (transcendentals, FPREM, FSCALE, FXTRACT, BCD, m80 and
  i64 conversions, specials, unmasked mode) is fed from the unit's queue (the
  replay path does this already) with its operands from the operand buffer,
  not from the bridge. Its own command decode then only needs the unit's
  decoded kind, so the command ROM, the bridge, the transfer FIFO and the
  386 routines' port cycles go from the P5 build. The 486 keeps all of them.
- **Exceptions** stay as section 3 says: masked mode in the pipe; ES set or a
  mask clear sends the instruction to the slow engine, which raises #MF or
  freezes exactly as now (`event_control.sv` unchanged).

### 8.3 Steps

Each step keeps both suites passing, the 486 bit-identical, and boots the
PCI machine in simulation before a bitstream.

| Step | Content | Gain | Risk |
|---|---|---|---|
| A | Stores straight from the unit: result mux onto the store data path, C1/PE/pop in the delay line, store issue behind work in flight | FST m32 5 -> ~2-3, FSTP m64 12.9 -> ~5, `_ftol` 32 -> ~22 | the commit/fault rules of the store tests |
| B | FNSTSW AX / FNSTCW / FLDCW by recipe (no overlays) | 5 -> ~2-3 | none new |
| C | Loads through the VIPT load token, 64-bit D-cache read for m64 | FLD m32 4 -> ~2, FLD m64 8 -> ~2 | the core's most timing-critical paths (load token, stall) |
| D | The rare forms through the operand buffer; slow engine fed from the queue; remove bridge, transfer FIFO, command ROM and port cycles from the P5 build | area (to be measured), FNSAVE/FRSTOR faster | the many rare forms; FNSAVE/FRSTOR formats (x87_env32, x87_pf_sav*) |

New tests first, as before: a store right behind a long-latency operation
(FDIV; FSTP), a faulting store behind one, FNSTSW right after a compare in
flight, loads of every width straight into arithmetic, and the #MF/freeze
tests section 5 lists as missing.

### 8.4 Design: FP instructions as hardwired recipes (2026-11-30)

Measured first (x87_ops_timing, trace_ucode): an FST m32 is 5 clocks
whatever its parts. The overlay's words (fallback point, delay slot, store
word, write, RNI slot), the wait at issue for an older register form's
command (`!dcmd_pending_r` in `st_go`), and the result's way back (handed to
control the clock after issue, issued from its queue, through the transfer
FIFO, then read) each cost about the same, so shortening one moves the wait
to another: a 4-word overlay and a direct FIFO read (both in, all tests
pass) left it at 5. Any fallback taken at an overlay's first word keeps a
delay slot that may carry no RNI, so an overlay cannot get below about 4
words. The fallback has to move before issue.

**D2 entry switch.** An FP recipe is issued hardwired (one ROM word, the
port-B word read at the D1 handoff) when the unit can take it, which
`x87_unit` states from registered terms only (CR0.EM/TS, `queue_safe`,
its queue and store-path state: today's `st_go` terms). While the
instruction waits in D2 the same terms are evaluated every clock; if they
say no, D2 switches it to its fallback entry (`recipe_fallback_entry`, the
386 routine), re-reads port B with it (`addr_b_ce` with the fallback entry,
one blocked issue clock), and clears its hardwired recipe so it issues as
microcode. The switch is one-way and happens before issue; the unit samples
the same registered terms at issue, so the two cannot disagree. The rare
cases (CR0.TS for the lazy save's #NM, unmasked exceptions, ES set) pay
one clock; nothing else changes for them.

**The recipe.** A P5-only recipe per FP form, in the P5 decode images
(patch 0058's mechanism), discriminated by `commit_sel` 7 (unused; the
2-bit action field is full): `RECIPE_COMMIT_FPU`, with the kind (register,
load, store, status) in the recipe's flags. One ROM word: for a store, a
write whose data comes from the unit; for a register form, nothing (the FOP
goes to the unit at issue, as now); for a load, the load token (step C).

**Store data.** The write word holds (`store_hold`) until the unit's
result is valid, then writes in that clock: `mem_wdata` takes the unit's
result through a bypass (no OPR_R), and the result comes from control at
the store's issue in its queue, from the conversion, not from the transfer
FIFO. A store is handed to the unit at issue (not the clock after) and may
follow a register form whose command is still in flight (control's queue
orders them). The store's pop, C1 and PE commit at the next issue as now;
a write that faults after the successor issued (a paging write) must still
drop them: the successor of an FP store issues in the dead slot only when
the write took the fast store path (`st_take`, which cannot fault later),
else after the write is accepted.

**Pointers.** `x87_store_commit` and friends key on the new commit kind
instead of `ucode_action == X87_OVERLAY`, at the word's execution (held
words execute once, at release).

**What it opens.** The same switch, recipe kind and data paths carry the
register forms (no overlay), FNSTSW/FNSTCW, the loads through the load token
(step C, 64-bit D-cache read for m64), and later MMX: MMX instructions are
FP-unit recipes on the same register file (`PRF[map[n]]`'s mantissas), with
their loads and stores on these paths. The overlays and the port protocol
can then go from the P5 build (step D).

**Order of work.** (1) The D2 entry switch, exercised first by the existing
overlays (switching to the routine at D2 instead of at the first word: a
test that the fallback cases still behave, CR0.TS/#NM and an unmasked
store among them). (2) The store recipe with the bypass and the result at
control's issue. (3) Register forms and FNSTSW/FNSTCW as recipes. (4) Loads
through the load token. Each with the suites on both CPUs and a PCI boot.

### 8.5 Progress (2026-11-30)

Step 1 and the first part of step 2, all P5-only, uncommitted in
cache/z486 (to become patch 0065):

- **D2 entry switch** (z486.sv `x87_d2_switch`, decoder.sv
  `fallback_skel_entry`, a second port-B load, hardwired_control drops the
  dead-slot permission): x87 forms the unit cannot take for a static reason
  (CR0.EM/TS, x87 off, `queue_safe` false; for the m32 store also 16-bit
  code) switch to their 386 routine before issue, one clock. Seen firing
  for register forms (9D1 -> 4C1) and FNSTSW AX (A20 -> 3DA).
- **The m32 store overlay is one word plus its RNI slot** (B10: store word,
  write and RNI; B11): no fallback words; D2 holds it while the unit's store
  path is busy (`x87_d2_hold`, from `store_idle`, registered), so the unit
  always takes it (a simulation check says so). The write takes the result
  through a bypass in `mem_wdata` in the cycle it arrives.
- **The store reaches control's queue in its issue cycle** (`st_hand_now`
  into a new control port `st_now_*`, kind known, ready from registered
  terms, so no path from the issue into the loads' release); with the
  bridge not drained it takes the old handoff a clock later. FAST stores no
  longer wait at issue for a register form's pending command (the handoff
  waits for the drain instead), and a one-word store frees the store path in
  its write cycle.
- Result read straight from control, not through the bridge (`dread_*`).

| | Before | Now | Pentium |
|---|---|---|---|
| FST m32, FIST m32 | 5.0 | 3.0 | 2 |
| FLD ST; FSTP m32 / FISTP m32 | 9.9 | 8.9 | 1+2 |

Tests: both suites 172/172 on x87, p5x and p5w (new: x87_st_inflight,
x87_d2_switch); x87_chains.py 250 chains (100 of them --extreme), no
difference from the 486. Found on the way: MOV CR0 does not serialize in
z486 (an ESC right after setting TS is checked against the old CR0, both
builds); not fixed.

What is left of a store's 3 clocks: the result through the transfer FIFO
(registered: delivering it in control's issue cycle would put the 80-to-32
rounding into the store's hold and data path), and the RNI slot. A store
behind a load or copy still waits for its writeback (`!p5_inflight`).

After 0065 (to become patch 0066):

- **A store's C1 and PE go through the delay line** (`p5_dl_st`): written
  at the store's writeback, not at its issue, so a store may issue with
  older work still in flight (it waited for `!p5_inflight`); a faulting
  store's flags are cancelled in flight (`tx_abort`). No gain in the
  benchmark (FLD ST; FSTP is a data dependency), but it removes a wait.
- **m32/m16 loads probe the L1 from D2** (step C, first part). An m32 or
  m16 load the unit takes (the overlays 9C5, A2A: FLD m32, the D8 m32
  arithmetic, FILD m16 and the DE m16 forms) issues its read as a
  microcode read from the issue address in its D2 cycle
  (data_access.sv `x87_d2_route`), when the data pipeline is quiet: no
  older store or demand in flight, no other read or token, a flat readable
  segment (no segment check due) and not crossing a dword. It resolves in
  the overlay's word, which no longer waits for the operand: the word ends
  the instruction and the unit hands the operand to control when it comes
  (`tok_r`). Until then every x87 form and WAIT waits in D2 (`ld_busy`,
  free in the hand-over cycle), so control sees the instructions in order;
  integer instructions go on. A miss holds every uop (the microcode
  read's strict wait), so nothing younger runs while a fault is still
  possible; the word itself waits in the resolve cycle unless the
  translation was known good at issue (the sidecar held the page, or
  paging is off). Once the word has run, no cancel takes the load back (a
  younger instruction's fault, an interrupt, a flush). If the L1 refuses
  the probe, the word reads as before. A page fault restarts from the
  load's EIP (`ucrd_restart_eip`, as a direct load token's).

| | Before | Now | Pentium |
|---|---|---|---|
| FADD m32, FMUL m32 (dependent) | 4.1 | 3.1 | 3 |
| FLD m32 / FILD m16 / FILD m32; FSTP ST | 6.4 | 5.4 | 1+1 |
| FIADD m32 | 8.1 | 6.1 | 2x7 (as x87_ops_timing lists it) |
| FCOM m32; FNSTSW; SAHF | 13.0 | 12.0 | 1+6+2 |

- **m64 loads without fallback words** (P5 overlay B16-B1B: A12-A17's
  words; 16-bit code takes the D2 switch, as the m64 store): FLD m64 and
  FILD m64; FSTP ST 10.4 -> 8.4. Both dwords are still microcode reads
  with their DLY words; a 64-bit read through the D2 probe is the next step.

An m32 load now issues in 2 clocks (the overlay's word and its RNI slot);
FLD m32; FSTP ST is bound by the dependency in the unit. New test
x87_ld_d2: back-to-back loads with and without integer work between them,
FILD m16 at every lane, a load from a missing page, a load followed at once
by a faulting MOV or store (the load stays done), a load past a segment
limit (the overlay's own read), a cold line, and FNSTSW/FXCH/WAIT right
behind loads, and m64 loads (one with a 66h prefix, through the switch).

Step B (patch 0067): **FNSTSW AX and FNSTCW m16 overlays without fallback
words** (B1C-B1D: the status read retires, AX = OPR_R in the slot; B1E-B20:
BITS16, then a store word that writes and retires), on the D2 switch and
hold as the stores. FNSTSW AX 5 -> 3, FNSTCW 6 -> 4, `_ftol` 30 -> 28.
(x87_ops_timing subtracts an empty loop that ends with FNSTSW, so this
change shifts every other line of its report up by 0.1-0.5; their raw
counts drop by one clock, their own closing FNSTSW.) FLDCW stays at 4 (the Pentium takes 8).

### 8.6 Step D plan: the bridge and the port cycles out of the P5 build (2026-12-01)

Where each P5 form goes today:

- **Fully direct** (the bridge only orders them, `bridge_drained`): WAIT,
  FNSTSW AX, FNSTCW, the m32/m16 loads (9C5, A2A, D2 probe), m64 loads (B16).
- **Direct entry, still through the bridge or the transfer FIFO**: every
  4C1 register form (its FOP is a bridge command write: `dcmd_pending_r`,
  `own_cmd`, `cmd_valid`; non-PK kinds then go through `core_cmd` and the
  command ROM); value stores (command direct, result through the transfer
  FIFO, `tx_kind`, `tx_done_pending`/`tx_pop`); FLDCW (`PK_NONE`, the FIFO,
  `RX_CONTROL`); replays (`p5_dreplay`, `direct_m32_pending`/`hi`, the FIFO);
  FNSAVE/FRSTOR/FNSTENV/FLDENV 32-bit (commands as port cycles from the
  routine copies, stream words as unit-owned bridge cycles).
- **The old routine and port cycles**: DB register forms (FNINIT, FNCLEX...,
  3CD), FLD/FSTP m80, FBLD/FBSTP (4D3, 538), FNSTSW m16, the 16-bit
  save/restore formats, invalid forms, and every fallback (the D2 switch:
  CR0.EM/TS, x87 off, `!queue_safe`; first-word fallbacks). Unmasked
  exception mode relies on the routines entirely.

The slow engine (x87_executor) has a clean interface already (op,
operands, transfer word, RC/PC); what feeds it is the core dispatcher
(`core_cmd_*`, the stack RAM, the command ROM's decode, `rx_kind` operands
from the FIFO, results through `tx_state_shift`, which FBLD/FBSTP also use as
scratch and so stays).

Stages, each FAST-gated and tested on both suites, in rising risk:

| Stage | Content | Retires |
|---|---|---|
| D1 | Register forms post their FOP into a control port (`st_now` style, registered ready); non-PK FOPs get a `PK_CORE` kind issued to the core dispatcher when the unit is empty; the bridge-acceptance fallback becomes a D2 hold | `dcmd_pending_r`, `own_cmd`, the bridge's chained command, `direct_cmd_free`, `p5_take_cmd` |
| D2 | Save/restore stream words straight to control's read/write ports; the routine copies' command words become an issue-time `PK_CORE` post; 16-bit formats too | bridge use by FNSAVE/FRSTOR/FNSTENV/FLDENV |
| D3 | Rare memory forms through an operand buffer: FLD m80/FBLD overlays (three reads into an 80-bit buffer, the last posts the FOP); FSTP m80/FBSTP/FNSTSW m16 store words reading `tx_state_shift`; DB register forms get a 9D1-style overlay | the routines' port cycles for these |
| D4 | The transfer FIFO out of P5: operands written straight into `rx_payload`, store results read from `tx_state_shift`/`p5h_st` | the FIFO, byte placement/select muxes, the tx generators (likely the largest LUT saving) |
| D5 | The bridge and port cycles out: unmasked/error mode runs in-unit (D2 holds until `busy_n && !pereq`, #MF/freeze decided at issue); the D2 switch keeps only CR0.EM/TS | the bridge, `posted_pending`, `bridge_drained`, the port-cycle requests |
| D6 | (optional) the command ROM: one BRAM, little LUT gain | |

D1, first part (patch 0068): register forms post their FOP into control's
`rc_now` port at issue when the bridge is drained and nothing older can
fault (`rc_quiet`); non-queue forms go in as `PK_CORE` and are replayed into
the core dispatcher in order. Otherwise they take the bridge as before; the
fallback becomes a D2 hold when the bridge goes (D5). FLD ST; FISTP m64
11.1 -> 10.0, FLD ST; FSTP m32 9.0 -> 7.9; the core's own forms (FSIN...)
take up to a clock more.

D2, first part (patch 0069): the save stream reads control's data port
directly (`dread`), the restore stream writes control's `word_in` directly
once the bridge is empty. The routines' command words remain port cycles.
FNSAVE 12 clocks faster.

D2, second part (patch 0070): FNSAVE, FNSTENV, FRSTOR and FLDENV in the
32-bit protected format as stream overlays without the routines: the FOP
into the queue at issue as `PK_CORE`, D2 held until the unit takes it, the
image in unrolled words (save: store word and IND step a dword; restore:
read, wait, hand over a dword), the CPU's pointers put into save dwords 3-5
and loaded from restore dwords 3-6 (the 386 routine's quirk: CS:opcode =
FDS low half above FCS). A restarted restore's FOP replays into its still
open transfer. FNSAVE 148 -> 81 clocks, FRSTOR 169 -> 85 (the Pentium:
124-151, 70-95). The other formats keep the routines and their port cycles.

D3, first part (patch 0071): FNINIT, FNCLEX and the other DB register forms
(DB E0-E7, one decode slot) take their own copy of the register overlay,
the FOP queued at issue as `PK_CORE`, no pointers recorded; FNSTSW m16 (DD
/7) takes the P5 FNSTCW overlay with the status word.

Fixes, found by new tests (patches 0072, 0073):

- **A save's first write waited for its data with its translation
  started** (0070). A #PF from it could come before the core had taken the
  FOP (still queued behind an FDIV) or opened the transfer: nothing to
  abort, the FOP ran anyway and the restart posted it again (FNSAVE behind
  an FDIV into a missing page hung). The first dword's store word has no bus
  cycle now; a plain write follows once the transfer is open. Test
  x87_pf_save_first.
- **A restore's hand-over word was offered to control before it was taken**
  (0070): when control's data port opened for another transfer (an older
  operand replayed into the core) the word went into that one. The offer
  now carries the whole condition (`dwr_open`). Found as a hang by the
  `--extreme` chains once m80 loads used the same path.

D3, second part (patch 0074): FSTP m80 and FBSTP, FLD m80 and FBLD as
stream overlays (three dwords, the last a word after BITS16; the load's
last word is handed over with two byte enables, or its other two bytes stay
in the transfer queue), recording the pointers. Test x87_ld80_replay.

Area (patch 0075): p80 (0067-0070) did not fit (11,305 of 11,211 CLBs; the
CPU 1,560 LUTs above p77, the decoder 415 of them from the new overlays).
The microcode ROM's predecode (6,258 LUTs of logic after the ROM, every
field a function of the word alone) now comes from the ROM image: 93-bit
words in ucode_pd.hex (scripts/gen_ucode_pd.py, from ucode.hex with the
same SystemVerilog functions, ucode_predecode.svh), at the cost of a few
RAMB36; simulation checks every word taken against the functions.

D5, first parts (patches 0076, 0077): the x87 unit itself makes no bridge
requests any more in the P5 build (register forms wait in D2 for control's
issue port; simulation checks the unit never asks the bridge), and the value
stores and m64 loads go direct in 16-bit code too (their words count as
32-bit, x87_size32). What still reaches the bridge: the 386 routines for
the 16-bit and real/VM86 save/restore formats, unmasked-exception and
error mode (`!queue_safe`), CR0.EM/TS (which fault before any port cycle),
the FPU switched off (the bus sink), FLDCW's operand (the transfer FIFO),
and the invalid encodings.

D5, completed (patches 0078-0086, 2026-12-01):

- FLDCW is a queue kind (`PK_FLDCW`), loading the control word at the head
  with nothing in flight; later forms wait at the ports while it is queued.
- The undefined encodings: 4C1's memory holes are register forms (as the
  486 runs them); DB register forms take the DB overlay; DF E8-FF take the
  FNSTSW AX overlay with the control word. DF E1-E7 answer the control word
  too, as the 486's routine does (the P5 gave the status word since 0067).
- The microcode ROM grows to 3,584 words.
- FNSAVE/FNSTENV/FRSTOR/FLDENV in every format: real and virtual-8086 mode
  take the 32-bit overlays, 16-bit code their 16-bit forms (word fields,
  reached only by the D2 switch, which now takes any target entry). The
  pointer fields follow the Intel layouts (16-bit protected: offsets and
  selectors; real: the linear FIP and FDP around the FOP; the 486 model's
  routines write leftover temporaries there).
- Careful mode replaces the routines for unmasked or pending exceptions:
  every x87 form waits in D2 for the unit and control to be idle; a waiting
  form with an error pending takes #MF through the FWAIT routine (no port
  cycle) with CR0.NE, or freezes in D2 until IGNNE# with NE=0; control then
  replays every queued form into the core, whose exception rules apply.
- Fixes found on the way: a load the unit took now counts as taken for the
  whole instruction (an early-released operand made the overlay fall back
  and run the load again through the routine); FIST/FISTP m16 has a P5
  overlay without fallback words (it fell back when the store path was
  busy).
- No x87 port cycles remain in the P5 build (simulation checks it, and that
  no overlay falls back to a routine): the bridge is tied off with FAST.

What is left of step D: the transfer FIFO (D4), now used only between the
unit's ports and the core.

## 9. One sequencer: the x87's programs in the core microcode (plan, 2026-12-02)

P5 build only; the 486 keeps its 387-style x87 unchanged. The aim is the
real P5's structure: one microcode engine, with the FP unit as datapath.
It is not an area measure. The measurement in 8.6 bounds everything the x87's
own control runs at 2,251 LUTs, and most of that is datapath that stays.

### 9.1 What there is to merge

The x87 has three control layers, not one:

| Layer | Where | What it sequences | Size |
|---|---|---|---|
| A. Command engine | `x87_control.sv` (4,136 lines) | the command queue, stack and tags, transfers, and multi-operation FSMs: FPREM/FPREM1, FSCALE, FXTRACT, FYL2X/FYL2XP1 (log/exp tables), F2XM1, FPTAN/FSINCOS pairs, BCD | hardwired FSMs |
| B. Transcendental programs | `x87_control.sv` `poly_*`, `x87_poly_rom.svh` | FSIN/FCOS/FSINCOS/FPTAN/FPATAN as ~100 words of MUL/ADD/SUB/DIV/RND/CMP on a 16-entry scratch | 7-bit PC, 34-bit case ROM |
| C. Executor microcode | `x87_sequencer.sv` inside `x87_executor.sv` | one numeric operation: the add, multiply, divide and square-root iterations, conversions, rounding | 8-bit PC, 256 x 64-bit BRAM |

Layer C is what the real P5 has as hardwired unit control (its adder,
multiplier and SRT divider run without microcode), so it stays in the unit.
The merge is layers B and A: the sequences of operations.

The core microcode is the original 80386 image (51-bit predecoded words) plus
the P5 overlays above it. The ROM has 3,584 words; CD7-DFF (297 words) is
free at the top, enough for layer B (about 100 words) and FPREM/FSCALE.
The log/exp programs may need the next 512-word step (0080's).

### 9.2 The interface: one new micro-op class

A core word of a new kind, X87_UOP (overlay space only), issues one executor
operation:

- **op**: MUL, ADD, SUB, DIV, RND, CMP, SQRT, or a fixed-point step for the
  log/exp interpolation.
- **sources A and B**: ST(i), the scratch (16 x 80 bits, stays in the unit),
  the constant table, or the transfer register; with abs/negate.
- **destination**: the scratch, or ST(i) with the command's commit.
- **rounding**: internal (nearest, 64 bits) or per the control word (the
  final operation).
- **predicates for micro-branches**: the executor's compare result, quadrant,
  swap and id bits (layer B's `x87_poly_pred`), FPREM's quotient bits and
  loop end, the operand class. These go into the core sequencer's condition
  set as a P5-only group.

The core waits in the word until the executor finishes (the same hold as a
store word's), so the integer pipe stalls during these instructions, as on
the real P5. They are rare and long, so this costs nothing measurable.

### 9.3 Steps

Each step is a separate z486 patch, with the suites on both CPUs, the
chains, and a Win98 boot on the board.

1. **The X87_UOP class and its hold.** Decode the class in the overlay range,
   add the operand and destination selection on the unit's side, and expose
   the predicates. Prove it with a one-word test program (FSCALE's apply
   step, or an `FLD1; FADD` written as uops) behind a debug switch.
2. **Layer B.** Generate the transcendental programs into the core ROM
   (`build_x87_poly.py` emits core words instead of `x87_poly_rom.svh`).
   FSIN/FCOS/FSINCOS/FPTAN/FPATAN's routine jumps to them after the
   executor's TRANS classification. Remove `poly_*` and the poly ROM from the
   P5 build. Check: the transcendental suite and testfloat-style vectors give
   bit-identical results to today's.
3. **FPREM/FPREM1 and FSCALE.** Their FSMs become loops in core microcode
   (divide, round, multiply, subtract; FPREM's partial-remainder loop end as a
   predicate).
4. **FYL2X/FYL2XP1/F2XM1 and FXTRACT.** The log/exp table lookup and
   interpolation become uops on the table ROM, which stays in the unit.
5. **What's left of layer A.** Stack, tags, the status and control words and
   the queue stay hardwired; they are the P5 unit's register file and
   scoreboard, not a sequencer. BCD (FBLD/FBSTP) moves if it is cheap.
6. **Measure and document.** Per-step OOC numbers for the x87 unit and the
   core.

### 9.4 Risks

- **Core timing.** The worst path today (p81, -0.303 ns) runs through D2's
  issue decision; the new condition group and the hold must come from
  registered state and stay off it.
- **ROM space.** If the programs outgrow CD7-DFF, the ROM grows to 4,096
  words as 0080 did (UCODE_ROM_DEPTH and the generators' ROM_DEPTH).
- **Bit-exactness.** Every program must reproduce today's results bit for
  bit; the transcendental and FPREM tests compare against the current RTL,
  not only against the reference.
- **Area.** Expect roughly neutral: the FSMs and poly engine go (perhaps
  0.5-1k LUTs), while the uop decode, operand muxes from the core and the
  condition group are added.

### 9.5 Progress (2026-12-02)

Steps 1 and 2 together, z486 patch 0089:

- **The step class.** `DEST_USTEP_X87_UOP` (7'h75) marks a core word as a
  program step. Its payload is a 36-bit word in a side ROM beside the core
  ROM (`ucode_x87.hex`, C00-DFF, one BRAM18), read with port A's address and
  loaded with the output register (`ucode_rom.sv`, `uc_x87`), so the core's
  sequencer is the only program counter. The unit holds the step
  (`uop_hold`, through `store_hold` and `direct_stall`) until it is done.
- **The routines.** `ucode_optimize.py` reads the programs from
  `x87_poly_rom.svh` and writes two routines from CD7: sine/cosine (FSIN,
  FCOS, FSINCOS, FPTAN; 56 steps) and arctangent (FPATAN at D13; 47 steps).
  Each is a first word (the FOP enters control's queue at issue, as any
  register form's), the steps, an end word that waits until control is
  quiet, RNI and its delay slot. The decode ROMs cannot tell these forms
  from the other D9 /6 and /7 forms, so the D2 switch takes BE4 to them
  (`x87_d2_trans`), as it takes the save formats to their 16-bit overlays.
  They are sequenced (early kind SEQ), and neither `x87_reg_rni` nor the
  back-to-back issue after a register form (`x87_reg_go`) applies to them.
- **Control.** The program engine keeps its datapath phases (operand fetch,
  predicate, issue, wait) but takes each word from the core (`POLY_READY`)
  instead of `poly_pc` and the case ROM, which the P5 build no longer uses.
  A step whose predicate is false, or any step after the final word, or all
  of them when the operand needed no program (a special value, a stack
  fault), goes on once control is quiet after the command
  (`prog_seen_r`, `prog_skip_r`).
- **Checks.** `x87_trans_poly` (200 random cases, bit for bit against the
  program's emulation) and the other transcendental tests pass on the P5.
  A simulation watchdog stops a step held for 200,000 cycles.

Step 3, z486 patch 0090: **FPREM and FPREM1** are a four-word program
(divide, round, multiply, subtract; `build_x87_poly.py` FPREM) with their own
routine at D46, entered by the D2 switch for D9 F5 and D9 F8. Control loads
ST0 and ST1 into the scratch at dispatch (`POLY_LOAD_A`, `POLY_LOAD_B`) and,
for this program (`poly_fprem`), rounds per the control word (the RND toward
zero, or to nearest for FPREM1), takes the quotient's low bits from the RND
and commits the remainder and C0/C3/C1 at the final word without raising
exceptions, as the FSM does (the 486 keeps the FSM). Suites 179/179 and
189/189 x2, 350 chains (FPREM, FPREM1 and the transcendentals against the
486 model) with no difference.

**What stays in the unit, and why** (decided 2026-12-02): FPTAN's divide and
FYL2XP1's add are each one executor operation handed to the normal
completion, not a sequence. FSCALE's bit-serial shift and the log/exp
lookup, interpolation and normalization are datapath loops, the same kind of
control as the executor's own iterations (layer C), which the real P5 also
keeps hardwired. With 0090 the merge is complete: every multi-operation
x87 sequence on the P5 is stepped by the core's sequencer. p82 is the first
bitstream with it.

## 10. One executor (plan, 2026-12-02)

P5 build only. The aim is the Pentium's structure: one adder, one
multiplier, one divider, with every x87 operation on them. Today the P5 has
two engines: the P5 units (`x87_p5_pipe` add/multiply, `x87_p5_div`) for
normal operands whose result stays in range, and the 486's `x87_executor`
for everything else. This is not a speed or area measure (8.6: the
duplicated executor arithmetic is about 800 LUTs, and special-case
handling moves into the P5 units); it removes the second engine.

### 10.1 What the old executor still does on the P5

| Use | Today | One-executor home |
|---|---|---|
| Add/sub/mul/div of specials (NaN, infinity, zero/invalid cases) | `p5_pipe_class` fails: `PK_CORE` replay | classifier at the queue head: the special result in one clock |
| Denormal operands (DE) | likewise | normalize assist (a held clock or two) before the unit |
| Results out of range (tiny, overflow; masked defaults, unmasked wrapped exponent) | `p5_range_ok` fails: replay | shared post-rounder with an unbounded exponent; assist cycles when out of range |
| FSQRT | executor SQRT | `x87_p5_div` in a square-root mode (same restoring loop) |
| FDIV with GRS-tailed operands, 64-bit precision | executor DIV | `x87_p5_div` widened (operand tails, precision 11) |
| Programs (transcendentals, FPREM: internal nearest, 64-bit) | executor ops | the program engine issues its steps to the P5 units |
| FPTAN divide, FYL2XP1 add, FYL2X multiply | executor ops | the P5 units |
| FRNDINT, FXTRACT, compare of specials | executor | small hardwired paths beside the rounder / classifier |
| Conversions: FLD/FST m32/m64 (denormal, special, rounding), FILD/FIST, BCD | executor microprograms | load/store converters (the direct paths' normal-case converters, extended with an assist) |
| Careful mode | replay into the executor | serialized, on the P5 units |

The executor's own sequencer (layer C, 9.1) goes with it. The 486 keeps
`x87_executor`, its sequencer and `x87_control`'s command engine unchanged.

### 10.2 Steps

Each is a z486 patch, P5 only, verified by the suites on both CPUs and the
chains. The chains compare against the 486 model, whose executor is the
reference, so every step must stay bit for bit identical to it, flags and
condition codes included.

1. **Post-rounder.** One rounding stage for the pipe and the divider: precision
   24/53/64, the four rounding modes, tiny results (denormalize, then round),
   overflow (masked: infinity or the largest finite value; unmasked: the
   wrapped exponent), flags. Results in range take the current path and
   latency; out of range takes assist clocks with the queue held. Removes
   `p5_range_ok`.
2. **Classifier.** NaN propagation, infinity arithmetic, invalid operations,
   zero signs, compare of specials, and denormal normalization (assist).
   Removes `p5_pipe_class`.
3. **Divider and square root.** Operand tails, 64-bit precision, square-root
   mode. FDIV/FDIVR/FSQRT never go to the executor.
4. **Small operations.** FRNDINT, FXTRACT, compares, FCHS/FABS/FXAM, and the
   rest of `PK_CORE`'s arithmetic.
5. **Programs and the remaining single operations** issue to the P5 units.
6. **Careful mode** runs on the P5 units (still serialized; the D2 safe check
   of section 9's discussion is separate).
7. **Conversions** in the load/store paths. Then the P5 build no longer
   instantiates `x87_executor`; `x87_control`'s P5 side keeps the queue,
   register file, scoreboard, program engine and the save/restore streams.
8. **Measure** area and timing, update this document.

### 10.3 Risks

- **Timing.** The pipe's E2 gains the rounder's choice; out-of-range work
  must stay in assist clocks, off the in-range path. The critical path today
  is the D2 issue chain (p81, p82), not the pipe.
- **Bit-exactness** in every corner the executor defines: denormal rounding,
  the m80 operands' GRS tails, pseudo-denormals, NaN payload choice. The
  chains' extreme mode and the testfloat vectors cover these.
- **Size.** Probably weeks, like steps A-D. Area roughly neutral.

### 10.4 Progress and findings (2026-12-02)

- **Step 1, z486 0091:** the pipe handles the exponent range (tiny and
  overflowing sums and products) with the executor's own rule, now shared in
  `x87_pkg.sv` (`denormalize56`, `pack_ranged`).
- **Step 2, z486 commit b70a946 (not exported yet):** NaN and infinity
  operands of add, subtract and multiply are taken by the pipe (their results
  at E0, IE).
- **The chains never tried 24- or 53-bit precision** (their control words
  were 037F-0F7F). With 007F-0E7F added (`scripts/x87_chains.py`), the 486
  model and the P5 differ already at 0090: 12 of 200 chains, 6 of 100 extreme
  ones. Every one is the same case, found by `x87step.py` (scratchpad: the
  FPU state dumped after each instruction on both CPUs): **x + 0 at reduced
  precision**. The executor's classification returns x unrounded, without PE
  or C1; the 387/486 rounds the sum to the precision control, as the P5 pipe
  does. FPREM1's C3 differs through the same case (its subtract meets a zero
  product). Dropping the shortcut so the executor's datapath runs is not
  enough: that datapath gives 0 for 0 + x when x's exponent is far above 0.
- **Denormal operands are scaled wrongly in both add datapaths.** A denormal
  is held with exponent field 0 and an unnormalized significand (its value
  0.sig x 2^(1-16383)); the executor and the pipe align and normalize with 0
  as its exponent, a factor of 2 off. The multiply normalizes only one bit,
  so a denormal factor also leaves an unnormalized product (read from the
  code, not yet shown by a test); a denormal divisor very likely breaks the
  executor's division the same way. The two engines agree with each
  other here, so the chains cannot see it; the P5 keeps denormals off the
  pipe until this is fixed.
- **Consequence:** in these corners the 486 model is not a correct reference,
  so "bit for bit as the executor" cannot be the test for them.

### 10.5 The reference model and what it fixed (2026-12-02)

The 486 model was not a correct reference in the corners (10.4), so the
reference is now the host's own x87: `tests/x87_ref_gen.cpp` (z486) computes
vectors with inline assembly and `tests/tb_x87_ref.sv` runs them through the
executor (both CPUs' builds), the P5 pipe and divider, and the new remainder
unit (`make test-x87-ref`, seconds). z486's "64-bit" precision is 53 bits,
so the host computes those at 53. Seventeen operation kinds: add, sub, mul,
div, sqrt, FPREM, FPREM1, FCOM, FUCOM, FRNDINT, FST m32/m64, FIST m16/m32/m64,
FLD m32/m64; operands weighted toward zeros, extended-range denormals, both
ends of the range, cancellation, infinities and NaNs; precision 24 and 53,
the four rounding modes. Every unit now matches on 300,000 vectors per seed.

Fixed, in both CPUs (z486 0093 and the next patch):
- x + 0 rounded to the precision control (PE, C1); a zero aligns to nothing.
- DE for denormal operands of add, sub, mul, compare, divide, sqrt, FRNDINT
  and for loading a denormal m32/m64 (with DE unmasked the load is not made).
- Two NaNs: the quiet one, else the larger significand, else the positive.
- Denormal operands with exponent 1 (normalized for mul, div, sqrt).
- Divide and sqrt: tiny results denormalized, not flushed; the masked
  overflow value at 24-bit precision; C1 for quotients and roots rounded up
  (also on the P5 divider's writeback), and for FST overflowing to infinity.
- FPREM and FPREM1 exact (`x87_rem.sv`, one quotient bit a clock): the
  remainder a - Q b with Q truncated or rounded to nearest even for exponent
  differences below 64; above, a partial reduction by 2^(D - N) with
  N = 32 + D mod 32 and C2 set, C0/C1/C3 clear, as the host does. This
  replaces both the 486's FSM (divide, round, multiply, subtract with the
  rounded quotient) and the P5 program from 0090: FPREM is an operation of
  the unit again, as on the real Pentium (a loop on its adder).
- P5 only (0094): FPREM's program had divided at 64-bit precision.

The chains (`scripts/x87_chains.py`) now also use 24- and 53-bit control
words, and `x87_fdiv`'s table comes from the host (`tests/x87_fdiv_ref.cpp`).
Area (out of context): the 486's x87 unit +791 LUTs, the P5's +1,684 since
0090, before the remainder unit; the P5's comes back when step 7 removes the
executor from that build.

### 10.6 One executor reached (2026-12-02)

With z486 0096 (the divider takes every divide, and FSQRT) and the next
patch, the P5 build has no `x87_executor` (nor its sequencer and control
store): every x87 operation runs in a P5 unit.

| Unit | Operations | Checked against the host x87 |
|---|---|---|
| `x87_p5_pipe` | add, sub, mul: any operands (NaN/infinity results at E0, denormals aligned with exponent 1 or normalized, the whole range) | yes |
| `x87_p5_div` | divide, square root: any operands | yes |
| `x87_rem` | FPREM, FPREM1 (both CPUs) | yes |
| `x87_p5_misc` | compare, FRNDINT, the transcendental classification (one clock) | compare, FRNDINT |
| `x87_p5_cvt` | FLD m32/m64, FILD, FST m32/m64, FIST (one clock) | yes |

The queue head sends its operations to the pipe, the divider (PK_SQRT for
FSQRT) and FPREM's unit; the operations control starts itself (the
transcendental programs' steps, FPTAN's divide, careful mode, the slow
forms) go through the shim to the same units, which hand results back as
the executor did (commit action and flags). A simulation check stops on any
operation with no P5 unit. `x87_control`'s command engine, stack, transfers
and the remaining FSMs (FSCALE's shift, log/exp, BCD) are control, not an
executor; the transcendental programs step from the core microcode (9).

Next: 64-bit significands in the one datapath (precision first, as the user
asked), then trimming precision where it buys LUTs.
