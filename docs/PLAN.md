# PC hardware emulation on the KR260: plan

Goal: one FPGA platform that recreates IBM PC-compatible machines, from a
4.77 MHz PC/XT with MDA/Hercules/CGA up to a Pentium with an S3 ViRGE and a
Voodoo. The user picks the CPU generation (8088, 8086, 80286, 80386, 80486,
Pentium) and the cards.

The accuracy target depends on the era:

| Era | CPU timing | Video timing |
| --- | --- | --- |
| 8088/8086 (XT) | Cycle-exact, including the BIU and prefetch queue | Cycle-exact at the character and pixel clock (8088 MPH, Area 5150) |
| 80286 | Cycle-exact is the goal; within a few % is acceptable | Exact (EGA/VGA) |
| 80386 | Close to real timing (original microcode) | Exact (VGA, ET4000) |
| 80486 / Pentium | Plausible speed only | Register-exact. Timing only matters where software checks it (retrace, FIFO status) |

The rule is that video must be exact: weird CRTC tricks, mid-frame register
changes, Mode X, split screens and odd refresh rates all have to look as they
did on a real monitor. CPU timing can drift once software stopped caring.

---

## 1. What the platform already gives us

From the current repo (`core/`, `os/`, `r5/`, `ui/`):

- PS DisplayPort with a **PL live-video underlay** (1080p60 from `video_pattern.v`,
  pixel clock = `dp_video_ref_clk` set by Linux). Linux draws the ImGui UI
  (`kr260-ui`) above it with per-pixel alpha. This already acts as the OSD,
  like MiSTer's menu.
- Buildroot Linux with fpga_manager and DT overlays (`core/dts/core.dtso`), so
  machine bitstreams can be swapped at runtime.
- Two R5 cores with RPMsg links to Linux, already used for PL control.
- USB host (4 ports) on the PS through Linux, Gigabit Ethernet, SD card with an
  ext4 `/data` partition for images.
- Lessons already learned: AFI port widths must be set for every PS-PL port
  (`config-afi`), and the DP subsystem needs `post-init-providers`.

K26 PL resources: 117k LUTs, 234k FFs, 144 BRAM36 (≈5.1 Mb), 64 URAM
(18 Mb = 2.25 MiB), 1248 DSPs. Plus 4 GiB DDR4 on the PS, reached from the PL
over the `S_AXI_HP*` ports.

**Key data point:** [z486_XL](https://github.com/nand2mario/z486_XL) already
runs on the KV260, which uses the same K26 SOM. Its z486 PC with zSST
(Voodoo 1) uses **94.5k LUTs** (PC 50k, Voodoo 33k), 8 URAM and 105 DSPs, and
closes timing at 100 MHz (PC) and 150 MHz (scanout). So **one bitstream per
machine class** is the realistic model, not one bitstream that holds every
CPU and card.

---

## 2. Architecture

### 2.1 Layering

```
 ┌──────────────────────────── Linux (A53) ─────────────────────────────┐
 │ pc-run daemon: machine config, bitstream/overlay load, ROM load,     │
 │   disk/CD/floppy image service, USB HID → scancodes, audio/video ctl │
 │ kr260-ui: OSD (mount images, switch machine, settings), alpha above │
 │   the emulated screen                                                │
 └──────┬──────────────────────────── UIO + CMA buffer ─────────────────┘
        │ HPM0 (registers, mailboxes)          HP0..HP3 (PL masters → DDR)
 ┌──────┴─────────────────────── PL "machine" bitstream ────────────────┐
 │  platform shell (fixed, shared by all machines)                      │
 │    clock/enable generator · DDR bridge + URAM cache · block-device   │
 │    mailbox · input FIFO · audio mixer → DP live audio ·              │
 │    virtual monitor (raster capture) → frame buffer → DP scaler       │
 │  machine (one per bitstream)                                         │
 │    CPU · chipset (PIC/PIT/DMA/PPI or 8042/RTC) · bus (ISA/VLB/PCI)   │
 │    video card(s) · sound card(s) · storage controllers · UART/LPT    │
 └──────────────────────────────────────────────────────────────────────┘
 R5 cores: optional real-time helpers for slow, complex device logic
 (FDC/ATAPI command parsing, MPU-401, NE2000 packet path) where an
 FPGA FSM would be large and Linux latency would be too high.
```

### 2.2 Timing model: one global clock enable, "time dilation"

This is the central decision that makes exact timing feasible on a platform
whose memory is far away in PS DDR:

- The whole emulated machine runs in one fast fabric clock (e.g. 100–150 MHz)
  and advances on **clock enables** derived from the original oscillators.
  Phase accumulators generate 14.31818 MHz (XT master, CGA dot clock;
  CPU = /3, PIT = /12), 16.257 MHz (MDA/EGA), 25.175 and 28.322 MHz (VGA),
  and so on. Every original clock relationship is preserved because the
  enables come from one common time base.
- If anything outside the machine is late (a DDR miss, a disk sector not yet
  delivered by Linux), the shell **freezes the global enable**. Emulated time
  stops, so the emulated cycle counts stay exact. Only wall-clock time slips
  by a few hundred ns, which the audio and video FIFOs absorb.
- So no emulated component ever sees "real" latency. A 0-wait-state 386 bus
  is exact even though the RAM is in DDR, as long as the average fabric/DDR
  bandwidth keeps up with real time.
- For 486/Pentium, where exact timing is not a goal, the CPU runs freely with
  caches and the guest sees whatever speed it gets. A throttle (speed %)
  replaces exact clocks.

Memory: XT/AT machines (≤ 640 KiB + video RAM + ROMs) fit entirely in
**URAM/BRAM**, so latency is deterministic with no freezing at all. 286/386
machines with several MiB use DDR behind a URAM cache, as z486_XL does.

### 2.3 Video path: "virtual monitor"

Video cards are implemented like the hardware: a CRTC (6845 or the EGA/VGA
CRTC) clocked by its own dot or character clock enable, producing a **raw
raster** with HSYNC, VSYNC, blanking and 4/6/18/24-bit colour, including
overscan and border. Nothing in the card knows about the KR260 output.

A shared **virtual monitor** module then behaves like a multisync CRT:

1. It measures the H/V sync periods and polarities and locks to the incoming
   mode (15.7 kHz CGA, 18.4 kHz MDA, 21.8 kHz EGA, 31.5 kHz VGA, SVGA rates,
   and non-standard demo modes).
2. It samples the active plus overscan area at the card's dot clock into a
   DDR frame buffer (double or triple buffered, with the field timestamp
   recorded).
3. A scanout engine reads the buffer and scales it (integer or 4:3
   nearest/bilinear, optional CRT shader later) into the DP live-video
   stream.

Output modes:
- **Fixed 1080p60**: always works, but 70 Hz VGA content judders.
- **Genlocked**: Linux sets a DRM mode whose refresh equals the emulated one
  (e.g. 1920×1080 @ 70.086 Hz by changing the pixel clock;
  `dp_video_ref_clk` already follows the DRM mode). The scanout then trails
  the capture by a few lines, giving minimal latency and no tearing, as long
  as the monitor accepts the rate. This is the mode for demos.

Because the capture is sync-driven, odd effects (mid-scanline palette
changes, 8088 MPH's 1K-colour mode, Area 5150's CRTC reprogramming, EGA
per-line panning) come out right automatically. Composite CGA output is a
separate decoder on the raw raster (reenigne's composite algorithm, as in
MartyPC/86Box/PCXT_MiSTer).

For high-resolution SVGA, S3 and Voodoo modes the "capture" degenerates into
"scan out the card's frame buffer in DDR directly", as z486_XL does with its
ET4000 and zSST buffers. The virtual monitor still supplies mode detection.

### 2.4 Buses and cards

- **XT**: 8-bit ISA at the 8088's bus timing (4 T-states, wait states via
  READY), DMA channel 0 driven by PIT channel 1 for DRAM refresh. The refresh
  cycle steals bus time and matters for cycle exactness.
- **AT**: 16-bit ISA at 6/8 MHz (or configurable), with card-specific wait
  states. 8-bit cards on 16-bit ISA are handled by the bus conversion logic.
- **486**: VLB-style local bus for video (it only changes the wait-state model)
  plus ISA.
- **Pentium**: a PCI model (config space, BARs, INTx routing) with a minimal
  i430FX/PIIX3 subset so stock drivers and BIOSes work.

Cards are written against an internal **bus abstraction** (I/O read/write,
memory read/write with byte enables, wait-state request, DMA request/ack, IRQ
lines). One card RTL can then sit on an XT, AT or VLB bus with only an adapter
change. On PCI it gets a config-space wrapper.

### 2.5 Machine classes (one bitstream each)

| Class | CPUs | Bus | Video options | Audio |
| --- | --- | --- | --- | --- |
| **XT** | 8088, 8086, V20/V30 | 8-bit ISA | MDA, Hercules, CGA (+ composite), Tandy/PCjr later, EGA, VGA (8-bit) | Speaker, AdLib (OPL2), C/MS, Tandy SN76489, Disney Sound Source |
| **AT** | 80286 | 16-bit ISA | CGA, EGA, VGA, ET4000AX | Speaker, AdLib, SB 2.0/Pro (OPL2/dual OPL2/OPL3) |
| **386** | 386SX/DX (+ 387 later) | ISA (+ VLB) | VGA, ET4000AX, Cirrus GD5428 | SB Pro 2 / SB16, OPL3, GUS later |
| **486** | 486SX/DX | ISA + VLB | VGA, ET4000, Cirrus 5428, S3 Trio64 | SB16, OPL3, GUS, MPU-401 |
| **Pentium** | P5-class | PCI + ISA | S3 Trio64 / ViRGE 325 (+ Voodoo 1/2 pass-through) | SB16, OPL3 |

Within a bitstream, several video cards can be built in and selected at
reset when LUTs allow it (the small ones: MDA + CGA + EGA + VGA all fit
easily in an XT bitstream). Big combinations get their own build variant. A
Makefile matrix such as `make MACHINE=xt VIDEO=cga,hgc` builds them.
Vivado DFX (partial reconfiguration of a "video card" region) is a possible
later optimisation, not a starting point.

### 2.6 Peripherals: who does what

| Device | PL | Linux / R5 |
| --- | --- | --- |
| **Keyboard** | XT: shift-register interface on the 8255 PPI. AT+: 8042 controller (cycle-level enough for games that poke it) with PS/2 kbd + aux port | USB HID → evdev → scancode set 1/2 bytes into a PL FIFO. Mapping, typematic, hot keys (OSD toggle) |
| **Mouse** | 8250/16550 UART + MS serial mouse protocol (XT); PS/2 aux (AT+) | evdev deltas → mouse packets |
| **Joystick** | Game port at 201h with the 558 one-shot timing model (analog values as charge times) | USB gamepads → axis values |
| **Floppy** | µPD765/82077 FDC (register + DMA timing in PL), drive mechanics model (step/seek/index/rotation timing) | Image loaded whole into DDR (≤ 2.88 MB), written back on change. Formats: IMG, later 86F/HFE/IMD for copy-protected disks (flux-level emulation as a stretch) |
| **XT hard disk** | XT-IDE (8-bit IDE, for XTIDE Universal BIOS) first; IBM/Xebec MFM controller later for authenticity | Sector service |
| **IDE / ATA** | ATA register file, PIO first, then multiword DMA / UDMA behind PIIX on Pentium | Sector mailbox: PL requests an LBA range, Linux reads the VHD/IMG file into a DDR sector buffer, read-ahead cache |
| **CD-ROM** | ATAPI device on the secondary IDE channel; CD-DA into the mixer | ISO/BIN+CUE/CHD parsing, ATAPI command handling (possibly on R5), audio track streaming |
| **Sound** | PC speaker (PIT ch2), OPL2/OPL3, SB DSP, C/MS, SN76489, GUS. Mixer → 48 kHz → **DP live audio** (z486_XL shows the PS DPSUB accepts PL live audio) | Volume, optional MIDI → host (USB MIDI / MT-32 software synth) |
| **Serial / parallel** | 8250/16550, LPT | pty/TCP bridge, Disney Sound Source / Covox on LPT in PL |
| **Network** | NE2000 (ISA) | TAP device bridge |
| **RTC/CMOS** (AT+) | MC146818 | Seeded with host time; NVRAM persisted to a file |

### 2.7 Software on the board

- `pc-run` (C++, on Linux): loads the overlay for the chosen machine class,
  allocates the CMA buffer (as z486_XL's `z486_uio` does), loads ROMs,
  configures the machine registers, releases reset and services mailboxes
  (disk, input, audio volume).
- `kr260-ui`: an OSD panel (machine selection, mounting images, speed,
  monitor mode, screenshots), drawn over the live video, opened with a hot key.
- R5: kept for anything that needs microsecond response without an FSM in the
  PL. Not required in the first milestones.

### 2.8 Simulation and verification

- **Verilator** testbench of every machine, with the same top-level as on
  the board but a C++ model of the shell (DDR, mailboxes, input). It produces
  PNG frames from the virtual monitor and a WAV from the mixer.
- **CPU unit tests**: SingleStepTests suites (hardware-captured, including
  per-cycle bus traces) for the 8088, 8086, V20, 80286 and 80386 (real mode, 386EX). Every
  CPU core runs the matching suite in CI. Cycle exactness counts as reached
  only when the bus trace matches, not just the final register state.
- **Lockstep co-simulation with MartyPC** (MIT, Rust, cycle-accurate 8088 +
  CGA/MDA/EGA): run the same ROM and disk in both and compare bus cycles and
  the raster. This is the main tool for the XT milestone.
- **System tests**: test386.asm (POST-code based CPU test), the BIOS POST,
  CheckIt/Landmark/TOPBENCH timings against known real-machine values, and a
  library of demo/game "golden screenshots" captured at specific frame numbers.
- **Speed**: a machine simulates at 1/50 to 1/100 of real time. The
  testbenches register their reset input (logic hanging combinationally off
  a top-level input is evaluated again on every `eval()`: half the AT's
  time); more threads, clang, PGO and newer Verilator gave nothing. The
  testbenches save and restore snapshots (`--save MS FILE`, `--restore
  FILE`, Verilator `--savable`), so a test starts after the BIOS POST, and
  `--trace N@MS` traces bus cycles from a point in time.
- **On the board**: test programs write lines to port E9h; the simulation
  prints them (`e9: ...`), pc-run logs them (`--debug`, `/run/pc-debug.log`)
  and `pc-test IMG [PATTERN]` boots a floppy and waits for a line, so tests
  that only need DOS-level results run in real time. `E9ECHO TEXT` writes
  from batch files.

---

## 3. Milestones

Each milestone ends with something that boots on the board.

**M0 Platform shell** (prerequisite for everything)
- HP0 DDR bridge with CMA allocation and a UIO driver (+ AFI width config
  check), URAM cache.
- Virtual monitor + frame buffer + DP scanout with scaling, replacing
  `video_pattern`; fixed and genlocked output modes.
- PL → DP live audio (port the live-audio kernel patch from z486_XL).
- Input FIFO, block-device mailbox, `pc-run` skeleton, OSD hooks.
- Test: a dummy "card" producing CGA-timing rasters shows up correctly scaled,
  and a test tone plays over DP.

**M1 XT, functional**
- Start from proven parts to get the shell right: MCL86 (MIT) or the
  PCXT_MiSTer CPU, KFPC-XT chipset (MIT), CGA + Hercules, GLaBIOS or
  user-supplied IBM ROMs, floppy, XT-IDE, AdLib (jtopl/opl3_fpga), speaker.
- Test: DOS 3.3 boots from a floppy image and from a hard-disk image, and
  Hercules and CGA games run.

**M2 XT, cycle-exact** (the hardest "precision" milestone)
- Own 8088/8086 core, structured after the original microcode (reenigne's
  8086 microcode disassembly, Ken Shirriff's die analysis): separate BIU with a
  4/6-byte queue, T-states, queue status, the 8288 bus model.
  SavourySnaX/8088_Core is a microcode-based starting point. Validated against
  SingleStepTests 8088 v2 bus traces and MartyPC lockstep runs.
- Chipset timing per MartyPC's measured research: 8253 behaviour, 8237 DMA
  timing, refresh, CGA wait-state alignment with the character clock, CGA snow.
- CGA at the 14.318 MHz dot clock, 6845 exact (including the interlace/skew
  quirks), composite output.
- Test: **8088 MPH** and **Area 5150** look and sound right, and the CGA
  compatibility test programs and the 5150/5160 BIOS POST timings match.

**M3 EGA and VGA on the XT/AT bus**
- IBM EGA (structured after its four chips: sequencer, CRTC, graphics
  controller, attribute controller), then IBM VGA with register-level fidelity
  and DAC timing.
- Test: smooth-scrolling EGA games (Commander Keen), Mode X demos, split
  screens, palette tricks, 400-line/tweaked modes, VGA register test tools.

**M4 AT (80286)**
- SPK286 (MIT, its own microcode, verified against the 286 hardware tests)
  inside an AT chipset (two 8259s, two 8237s, 8254, 8042, MC146818). PCAT-286
  is the GPL reference integration. Cycle tuning against the 80286
  SingleStepTests bus traces.
- 16-bit ISA, IDE, SB Pro/OPL3, PS/2 mouse.
- Test: AT BIOS POST, DOS + Windows 3.0 in standard mode, protected-mode games.

**M5 386**
- z386 (Apache-2.0, built around the original 386 microcode) + caches + DDR
  bridge. ET4000AX SVGA. 387 later (z486's x87 unit is a starting point).
- Test: Second Reality, Unreal, Windows 3.1 in 386 enhanced mode, DOS
  extenders (DOS4GW).

**M6 486**
- z486 (Apache-2.0), L2 in URAM, SB16, Cirrus 5428 and/or S3 Trio64 (2D
  accel), ATAPI CD-ROM, NE2000.
- Test: Doom, Win95, CD-based games.

**M7 Pentium class**
- PCI host bridge + PIIX3 subset, a PCI BIOS (SeaBIOS can do PCI).
- CPU: no open P5 core exists. Plan: extend z486 with the P5 ISA additions
  (CPUID family 5, RDTSC, CMPXCHG8B, RDMSR/WRMSR, 64-bit data bus) first, and
  treat a dual-pipeline (U/V) microarchitecture as a separate research track.
- S3 ViRGE 325: start from the S3 Trio64 2D core and add the ViRGE 3D engine
  (S3D). Voodoo 1 via zSST (Apache-2.0), possibly Voodoo 2 later.
- Resource pressure: Pentium + ViRGE + Voodoo will not fit together. Use
  variants (`virge` vs `trio64+voodoo`).
- Test: Quake, Tomb Raider (Glide and S3D), Win98 with stock drivers.
- The Pentium-like CPU (decided 2026-11-06): one z486 source, a proper 486
  and a Pentium-like CPU apart by its `P5` parameter; Pentium-only work behind
  it. Done: the faster x87 (docs/M7.md 22). To do: the x87's remaining protocol
  cost (the m64 result path, a deeper command queue, eventually a Pentium-style
  fast unit), a faster IMUL, MMX (the Pentium MMX's; late games and POD's MMX
  mixer need it), CMPXCHG8B, the 64-bit data bus.
- Bus-master IDE DMA (the PIIX3's): Windows 98's PIIX driver uses it for the
  disk and the CD; without it every sector is PIO through the CPU. Design in
  docs/IDE-DMA.md.
- A game port (joystick or wheel from a USB pad on the board) and MPU-401
  MIDI with a decision on what plays it (an external synth, a soft synth on
  the PS, a wavetable core).
- An unattended regression run on the board per machine (DOS, Windows 98 to
  the desktop, a Glide demo with its frame rate).

M3 can run in parallel with M2, and M4/M5 can be pulled forward to share the
AT chipset with M3. The order above minimises rework: the shell and the bus
abstraction first, then outward from the XT.

---

## 4. Decisions to make before M0/M1

1. **Repository licence.** *Decided:* GPL-3.0-or-later (`LICENSE`). Much of
   the best material is GPL-3.0 (MiSTer cores, jtopl, GLaBIOS, PCAT-286). The
   MIT, BSD, LGPL and Apache-2.0 sources (MCL86, KFPC-XT, SPK286, z386/z486,
   zSST, opl3_fpga) can all be combined into it. So can 86Box, DOSBox-X,
   MAME and the Template_MiSTer `sys/` framework, which are all
   GPL-2.0-or-later. CC-BY-SA-4.0 (Graphics Gremlin's CGA/MDA, also used by
   PCXT_MiSTer) is one-way compatible with GPLv3, so it can be adapted too.
   Repos with no licence are reference only: we reimplement from them rather
   than copy. Patches to GPL-2.0-only projects (the Linux kernel,
   `os/external/patches/linux/`) keep that project's licence.
2. **Original microcode.** *Decided:* not committed. z386/z486 ship a
   recovered Intel microcode ROM (`ucode.hex`, plus PLA tables) that is
   explicitly **not** covered by their licence. `scripts/fetch.sh` fetches
   such material, pinned in `scripts/fetch.manifest` (git commit or sha256),
   into the uncommitted `cache/` directory (`PC_CACHE` overrides it). IBM
   BIOS/EGA/VGA ROMs stay user-supplied in `roms/`. The open fallbacks
   (GLaBIOS, SeaBIOS, LGPL VGABIOS) go into the manifest.
3. **Reuse vs rewrite for the XT CPU.** Accepting MCL86 as-is may not reach
   cycle exactness (its microcode is its own design, not Intel's). The plan
   assumes we write an exact 8088 in M2 and keep MCL86 only for bring-up.
4. **Vivado version.** z486_XL builds with Vivado 2024.2 and the Xilinx AV
   pattern-generator DRM driver. This repo uses 2026.1 and its own
   live-video-underlay patch. Port their RTL rather than their shell.

---

## 5. Reference material

Licence column: what the upstream repo declares (checked 2026-10-20). "None"
means no licence file: read only, do not copy.

### 5.1 Complete or partial FPGA PCs

| Project | Licence | Use |
| --- | --- | --- |
| [nand2mario/z486_XL](https://github.com/nand2mario/z486_XL) | Apache-2.0 (submodules differ) | **Same SOM.** DDR/CMA/UIO integration, URAM L2, scanout, DP live audio patch, USB input, VHD service. See `doc/kv260/architecture.md` |
| [nand2mario/z486_MiSTer](https://github.com/nand2mario/z486_MiSTer) | none declared (ao486-derived) | 486 PC integration, VGA + ET4000-compatible SVGA |
| [MiSTer-devel/ao486_MiSTer](https://github.com/MiSTer-devel/ao486_MiSTer) | mixed (ao486 RTL BSD, MiSTer parts GPL) | SB16/SB Pro, OPL3, GUS, C/MS, IDE, ATAPI CD, floppy, MPU-401 |
| [alfikpl/ao486](https://github.com/alfikpl/ao486) | BSD (rtl), LGPL (bochs parts) | Original 486 SoC |
| [MiSTer-devel/PCXT_MiSTer](https://github.com/MiSTer-devel/PCXT_MiSTer) | GPL-3.0 | XT with MCL86 + KFPC-XT, CGA (+ composite), Hercules, Tandy, AdLib, C/MS, XTIDE, EMS |
| [kitune-san/KFPC-XT](https://github.com/kitune-san/KFPC-XT) | MIT | XT chipset in SystemVerilog (8253, 8259, 8237, 8255, keyboard) |
| [spark2k06/PCAT-286_MiSTer](https://github.com/spark2k06/PCAT-286_MiSTer) | GPL-3.0 | AT machine with SPK286, **EGA**, floppy/IDE, SB. Very recent (Oct 2026) |
| [MiSTer-devel/Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer) | GPL-2.0 | `sys/` framework: `ascal` scaler, hps_io protocol (the pattern for our Linux ↔ PL services) |
| [rodneyknaap ATX-286 board](https://github.com/rodneyknaap/ATX-286_PCAT-REV4-QFP-FPGA_mainboard) | GPL-3.0 | Real AT logic in an FPGA, a good timing reference for the AT chipset |

### 5.2 CPU cores

| Core | Licence | Notes |
| --- | --- | --- |
| [MCL86](https://github.com/MicroCoreLabs/Projects/tree/master/MCL86) (Ted Fried) | MIT (file headers) | Microsequenced 8088/8086, used in a real IBM PC socket and in PCXT_MiSTer |
| [SavourySnaX/8088_Core](https://github.com/SavourySnaX/8088_Core) | none | 8088 built from reenigne's microcode disassembly: the right shape for M2 |
| [jamieiles/80x86](https://github.com/jamieiles/80x86) (s80x86) | GPL-3.0 | 80186-compatible, well tested |
| [spark2k06/SPK286](https://github.com/spark2k06/SPK286) | MIT | 286 real + protected mode, own microcode, SingleStepTests verified, optional timing profile |
| [nand2mario/z86](https://github.com/nand2mario/z86) | Apache-2.0 | Pipelined 286-class, real mode only, fast but not exact |
| [nand2mario/z386](https://github.com/nand2mario/z386) | Apache-2.0 (microcode ROM excluded) | 386 built around the original microcode, ≈15.5k Cyclone V ALMs |
| [nand2mario/z486](https://github.com/nand2mario/z486) | Apache-2.0 (microcode ROM excluded) | Pipelined 486 + experimental x87, Doom 29 fps @ 85 MHz |
| [alfikpl/ao486](https://github.com/alfikpl/ao486) | BSD | Alternative 486SX |

### 5.3 Graphics

| Project | Licence | Use |
| --- | --- | --- |
| [schlae/graphics-gremlin](https://github.com/schlae/graphics-gremlin) | CC-BY-SA-4.0 (adaptable into GPLv3) | FPGA ISA card: CGA + MDA in Verilog |
| PCXT_MiSTer / PCAT-286_MiSTer video | GPL-3.0 | CGA/HGC/EGA RTL |
| [birdybro/ET4000AX_sv](https://github.com/birdybro/ET4000AX_sv) | MIT | ET4000AX reimplementation (early stage) |
| [nand2mario/zSST](https://github.com/nand2mario/zSST) | Apache-2.0 | **Voodoo 1** in SystemVerilog, 33k LUTs on the K26. [Write-up](https://nand2mario.github.io/posts/2026/zsst-voodoo/) |
| [victor-fisyuk/voodoo-fpga-public](https://github.com/victor-fisyuk/voodoo-fpga-public) | none | Another Voodoo implementation (read only) |
| [86Box](https://github.com/86Box/86Box) | GPL-2.0 | The best software models of ET4000, Cirrus, S3 Trio/ViRGE (`vid_s3_virge.c`), Voodoo 1/2/Banshee, and the PCI chipsets |
| [MAME](https://github.com/mamedev/mame) | BSD-3/GPL-2 mix | Voodoo (Aaron Giles), 6845, PC chipsets |
| [DOSBox-X](https://github.com/joncampbell123/dosbox-x) | GPL-2.0 | Lots of documented VGA/SVGA/SB quirk handling |
| [velocity9x](https://github.com/michaeldale/velocity9x) | GPL-3.0 | Modern ViRGE driver: readable documentation of S3D programming |

### 5.4 Sound

| Project | Licence | Use |
| --- | --- | --- |
| [jotego/jtopl](https://github.com/jotego/jtopl) | GPL-3.0 | Cycle-accurate OPL/OPL2 (OPL3 in progress) |
| [gtaylormb/opl3_fpga](https://github.com/gtaylormb/opl3_fpga) | LGPL-3.0 | Reverse-engineered OPL3 |
| [nukeykt/Nuked-OPL3](https://github.com/nukeykt/Nuked-OPL3) | LGPL-2.1 | Golden software model for OPL testing |
| ao486_MiSTer `rtl/soc/sound*` | GPL | SB16 DSP, mixer, GUS, C/MS reference |

### 5.5 Emulators and golden models

| Project | Licence | Use |
| --- | --- | --- |
| [dbalsom/XTCE-Blue](https://github.com/dbalsom/XTCE-Blue) | MIT | **Golden model for M2** (docs/M2.md): reenigne's XTCE with fixes, microcode-driven cycle-exact 8088 from the die transcriptions, MartyPC's devices and CGA; runs Area 5150. C++, so it links into the Verilator harness for lockstep |
| [dbalsom/martypc](https://github.com/dbalsom/martypc) | MIT | **Primary golden model for XT**: cycle-accurate 8088 (99.9997% of the v2 tests), CGA/MDA/HGC/EGA/VGA at character-clock level, measured DMA/PIT behaviour. [Blog](https://martypc.blogspot.com/) |
| [86Box](https://github.com/86Box/86Box) | GPL-2.0 | Everything from AT to Pentium: chipsets, controllers, cards |
| [reenigne/reenigne](https://github.com/reenigne/reenigne) | Unlicense | XTCE cycle-exact XT emulator, CGA composite code, test programs |

### 5.6 Test suites

| Suite | Licence | Notes |
| --- | --- | --- |
| [SingleStepTests/8088](https://github.com/SingleStepTests/8088), [8086](https://github.com/SingleStepTests/8086), [v20](https://github.com/SingleStepTests/v20) | MIT | Hardware-generated, with per-cycle bus activity and queue status |
| [SingleStepTests/80286](https://github.com/SingleStepTests/80286) | MIT | Hardware-generated, bus traces |
| [SingleStepTests/80386](https://github.com/SingleStepTests/80386) | MIT (data public domain) | Real mode from a 386EX (16-bit bus, so not cycle-exact for a 386DX) |
| [barotto/test386.asm](https://github.com/barotto/test386.asm) | GPL-3.0 | Boots as a BIOS ROM and tests the whole CPU |
| [dbalsom/arduinox86](https://github.com/dbalsom/arduinox86) | see repo | How the above were made; can be used to capture more |

### 5.7 Firmware

| ROM | Licence | Notes |
| --- | --- | --- |
| [GLaBIOS](https://github.com/640-KB/GLaBIOS) | GPL-3.0 | XT BIOS |
| Super PC/Turbo XT BIOS | public domain | Used by PCXT_MiSTer |
| [SeaBIOS](https://github.com/coreboot/seabios) (+ SeaVGABIOS) | LGPL-3.0 | AT/386/486/Pentium BIOS with PCI support (ao486 `boot0.rom` is SeaBIOS based) |
| LGPL VGABIOS (Bochs) | LGPL | VGA BIOS for our VGA |
| XTIDE Universal BIOS | GPL-2.0 | Hard disks on XT |
| IBM 5150/5160/5170, EGA, VGA, ET4000, S3 BIOSes | copyrighted | User-supplied only. Needed for the most exact behaviour |

### 5.8 Documentation and research

CPU internals:
- reenigne, [8086 microcode disassembled](https://www.reenigne.org/blog/8086-microcode-disassembled/)
  and [80386 microcode disassembled](https://www.reenigne.org/blog/80386-microcode-disassembled/).
- Ken Shirriff's 8086/386 die series on [righto.com](https://www.righto.com/)
  (BIU, prefetch queue, microcode, ALU, flags).
- nand2mario's z386 articles: [overview](https://nand2mario.github.io/posts/2026/z386/),
  [memory pipeline](https://nand2mario.github.io/posts/2026/80386_memory_pipeline/),
  [protection](https://nand2mario.github.io/posts/2026/80386_protection/),
  [early start](https://nand2mario.github.io/posts/2026/80386_early_start/),
  and the [z486 technical report](https://nand2mario.github.io/posts/2026/z486/).
- Intel manuals: 8086 Family User's Manual, iAPX 286 Hardware Reference and
  Programmer's Reference, 80386 Hardware Reference / Programmer's Reference
  (1986), i486 Hardware Reference, Pentium Family Developer's Manual Vol. 1–3.
  All are on [bitsavers.org/components/intel](http://www.bitsavers.org/components/intel/).

System hardware:
- IBM Technical References for the 5150, 5160 and 5170 (schematics, BIOS
  listings), the IBM EGA Technical Reference, and the IBM PS/2 Display Adapter /
  VGA Technical Reference on [bitsavers.org/pdf/ibm](http://www.bitsavers.org/pdf/ibm/).
- Intel/NEC datasheets: 8284A, 8288, 8253/8254, 8259A, 8237A, 8255A, 8042,
  µPD765, 82077AA, MC6845, MC146818. Also 82C206 (integrated AT chipset),
  82437FX/82371FB (430FX/PIIX).
- MartyPC blog posts on [DMA timing](https://martypc.blogspot.com/2023/05/exploring-dma-on-ibm-pc.html),
  [bus sniffing the 5150](https://martypc.blogspot.com/2023/10/bus-sniffing-ibm-5150.html)
  and [hardware-validating the emulator](https://martypc.blogspot.com/2023/06/hardware-validating-emulator.html).
- The 8088 MPH write-ups by reenigne and Trixter (CGA composite, cycle
  counting, the 1K-colour mode) and the Area 5150 technical notes.

Video:
- [FreeVGA](http://www.osdever.net/FreeVGA/home.htm): complete VGA register
  reference.
- Richard Ferraro, *Programmer's Guide to the EGA, VGA and Super VGA Cards*
  (3rd ed.), covering ET4000, Cirrus, S3 and others.
- Michael Abrash, *Graphics Programming Black Book* (Mode X, VGA latches,
  timing): free online.
- Tseng ET4000 Graphics Controller Data Book, Cirrus CL-GD542x Technical
  Reference, S3 Trio64 and **S3 ViRGE (86C325) data books**,
  3dfx **SST-1 (Voodoo Graphics) specification** and the Glide SDK.
  Find them on [vgamuseum.info](https://www.vgamuseum.info/), bitsavers, or
  VOGONS.

Sound and storage:
- Creative *Sound Blaster Series Hardware Programming Guide*, Yamaha
  YM3812/YMF262 application manuals, GUS SDK.
- ATA-2/ATA-4 and ATAPI (SFF-8020i) drafts from T13; the
  [OSDev wiki](https://wiki.osdev.org/) pages on the FDC, ATA and ATAPI;
  Ralf Brown's Interrupt List.

Community: [VOGONS](https://www.vogons.org/) (hardware quirks, period
benchmarks), the MiSTer forum (ao486/PCXT threads), the
[vcfed forums](https://forum.vcfed.org/) (XT/AT hardware).

---

## 6. Proposed repository layout

```
core/              → platform/kr260/   shell: PS config, DDR bridge, scanout,
                                       audio out, mailboxes, constraints
rtl/common/        bus abstraction, clock-enable generators, FIFOs, CDC
rtl/cpu/{i8088,i286,i386,i486,p5}/     (third-party cores come from cache/)
rtl/chipset/{xt,at,pci}/
rtl/video/{crtc6845,mda_hgc,cga,ega,vga,et4000,cirrus,s3,voodoo}/
rtl/video/monitor/ virtual monitor (raster capture), composite decoder
rtl/audio/         speaker, opl, sb, cms, sn76489, gus, mixer
rtl/storage/       fdc, xtide, ata, atapi
rtl/io/            8042, uart, lpt, gameport, ne2000, rtc
machines/{xt,at,386,486,p5}/   top-levels + build variants
sim/               Verilator harness, MartyPC lockstep bridge, test runners
sw/pc-run/         Linux daemon;  ui/ (existing) gains the OSD
r5/                existing; device helpers later
scripts/fetch.sh   fetches third-party material listed in scripts/fetch.manifest
cache/             .gitignored; filled by scripts/fetch.sh (CPU cores with
                   non-free microcode, open BIOS builds)
roms/              .gitignored; user-supplied (IBM and vendor ROMs)
```

---

## 7. Status

Summary (2026-11-10; details in docs/M1.md to docs/M7.md, board sessions in
docs/BOARD-SESSION.md):

- **M0, M1**: done (below).
- **M2**: the cycle-exact XT (own 8088, lockstep against XTCE-Blue) runs on
  the board; 8088 MPH plays.
- **M3**: EGA and VGA, register-exact against MartyPC, on the XT and AT.
- **M4**: SPK286 in the AT chipset: DOS, Windows 3.0 standard mode, Sound
  Blaster Pro. A PS/2 mouse is wired but parked (the Phoenix BIOS has no
  pointing device support).
- **M5**: z386 with caches, memory in DDR, SB Pro and OPL3. Windows for
  Workgroups' 386 enhanced mode: two z386 bugs found through it and fixed
  (no-coprocessor ESC handling, BSF); it initialises in simulation, the
  board is next. Second Reality, Unreal, DOS extenders not tried yet. The
  ET4000 moved to M6.
- **M6**: z486 runs WfW 3.11 and Windows 95 OSR2 on the board, with its x87,
  the ATAPI CD-ROM, the NE2000 and the ISA PnP cards (docs/M6.md has the
  details; the list below is from 2026-10-27). ET4000 (1 MB,
  the 256-colour modes) and SB16 (16-bit DMA on the second 8237) pass in
  simulation and are built for the board. Next: x87, ATAPI CD-ROM, NE2000;
  then the mailbox interrupt (below) with the same board build; the 386's
  and 486's memory on a 32-bit local bus (done in simulation, docs/M6.md
  status 12); then ISA
  Plug and Play for Windows 95 (done in simulation, docs/M6.md) (the SB16 as Creative's PnP card, the NE2000
  as a PnP clone with an ID Windows 95's own INFs list; one fixed
  configuration each, active from power-on so DOS drivers work, the
  activate bit gating the decode; the key, isolation and registers in an
  isapnp module, the serial IDs and resource data loaded by pc-run; the
  motherboard devices and the ET4000 stay with Windows' own detection); the
  RTC from Linux's clock (below); the L2 in UltraRAM yields to the ET4000's
  memory; a 2D-accelerated card later.
- **The RTC's time** (built, not yet on the board): the board has no battery-backed clock, so the
  emulated PC's RTC should come from Linux at every machine start. Today
  pc-run sets it only with a CMOS file (`PC_CMOS=yes`), and Linux itself
  starts at 1970: the image has no NTP (BusyBox ntpd off) and no time zone
  data. To do: NTP on the board (BusyBox ntpd, or chrony), S92pc waiting
  briefly for the first sync before the machine starts (DOS and Windows
  read the RTC once, at boot); pc-run setting the RTC on every start, with
  or without a CMOS file; time zone data and a setting for the board's zone;
  `--rtc local|utc` (PC_RTC; default local, as DOS and Windows keep it,
  utc for a guest that wants it).
- **M7**: (docs/M7.md) the PCI board (430HX + PIIX3, SeaBIOS) at 100.2 MHz,
  z486 with the P5 additions (CPUID, RDTSC, the MSRs) and the Pentium-like x87
  (two to six times the 486's on the common instructions), the S3 Trio64V+ with
  4 MB (its BIOS, VESA modes, the hardware cursor, its graphics engine), the
  Voodoo Graphics (zSST, `pci-voodoo`). Windows 98 SE runs on it with the S3
  and SB16 drivers; POD runs on the Voodoo with sound. Open: the ViRGE (not
  started), MMX, CMPXCHG8B, bus-master IDE, the Second Reality hang at
  100.2 MHz, a Doom hang and Unreal stopping (may be fixed by z486 0008).

**M0 (platform shell)**, built and simulated, not yet run on the board:

- Virtual monitor: raster capture into triple-buffered DDR frames, scaled
  scanout into the DP live video (`rtl/video/monitor`), a programmable test
  card, a raster input from the machine's own clock domain.
- Host <-> machine byte channels (keyboard, mouse) and the disk mailbox
  (`rtl/io`), with Linux serving sectors of image files.
- Linux: CMA pool, `pcshell` UIO driver, `pcctl`, `pc-run` (disk service,
  evdev keyboard/mouse translation to set 1/set 2 scancodes and
  Microsoft/PS2 mouse packets).
- Tests: `make -C sim shell` (Verilator, both raster sources, channels,
  mailbox), `make -C sw/pc-run test` (host unit tests).
- Not started: DP audio (needs board experiments), interrupt line to the PS
  (the shell has an `irq` output; pc-run polls for now, every millisecond:
  each disk, IDE and network event waits up to 1 ms). Now built, not yet
  run on the board: the shell's IRQ_ENABLE (a disk request, a byte from the
  machine) drives `pl_ps_irq0` (GIC SPI 89, the pcshell node in
  core.dtso), the UIO driver masks it in its handler and unmasks it on
  pc-run's write, pc-run waits for it in `poll()` (the 1 ms timeout stays
  as a fallback); an old bitstream or driver falls back to polling.

**CPU harness**: `make -C sim cpu8088` runs SingleStepTests at register level
on any core with an 8088 bus (loader + register dump through I/O ports, see
`sim/cpu/tb_cpu.cpp`). MCL86 passes the first 100 tests of 316 of the 320
opcode files; MOVS/CMPS (A4-A7) leave the reserved FLAGS bit 3 set, which
a real 8088 reads as 0.

**M1 (XT, functional)**: GLaBIOS POST, the XTIDE Universal BIOS on an
emulated XT-CF adapter and ATA disk (sectors through the disk mailbox),
FreeDOS kernel and FreeCOM boot to the C:\> prompt (`make -C sim
xt-freedos`), CGA and Hercules cards, refresh DMA, PC speaker and AdLib
(jtopl2) into the DP live audio. Runs on the board: FreeDOS boots from the
hard disk image with a USB keyboard. Floppy controller (ao486 `floppy.v`,
patched, see `scripts/patches`) with real 8237 DMA on channel 2, two drives
served through the same mailbox: FreeDOS boots from a 360K image in
simulation (`make -C sim xt-freedos-floppy`), not yet on the board. Audio on
the board still needs checking with the PL audio clock.
Autostart and OSD: `/etc/init.d/S92pc` starts pc-run at boot with the
machine in `/data/pc/pc.conf` (written with defaults on first start, images
in `/data/pc/images`); the Menu key hands keyboard and mouse to kr260-ui's PC menu
(floppy images, reset) over pc-run's control socket `/run/pc-run.sock`.
On the board (2026-10-22): autostart, the on-screen menu, floppy boot (A: first,
then C:), the PC speaker, Turbo C++ 1.01 on the XT development disk
(`make -C tools/dosimg xtdev`). 8088 MPH runs through with good music and
recognisable effects; its composite colour modes are missing (the CGA has
RGBI output only) and its timing effects need M2.
Since then the serial mouse and the CGA's composite output (docs/M1.md has
the whole milestone); DOS 3.3 test images were not needed.
