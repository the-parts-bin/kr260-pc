# Board sessions

## 2026-11-05: results

Run unattended, by `bs.sh`, keys through pc-run. All figures from the board.

| Gate | Result |
|---|---|
| A: HPC ports, 4 MB | **Passed.** S3HI 40h and all 0; S3SHOW no wrong pixel of 303,104, 4,096 of 4,096 in the cursor; the ports were already 128 bits, no IOMMU |
| Windows 95, 1024 x 768, 64K colours | **Works**: a stable desktop, pixels 5:6:5, the lower half past 1 MB; Demo Room and the ATB demo over it |
| Scanout | 0 late, 0 lost, in every workload |
| B: 512 KB L2 | **Not now.** A gain of 3.15-3.64%, under 5%, in the band that needs a clean 100 MHz build |
| C: 100.2 MHz | **Failed.** Doom 30.36 fps and the suite pass, but Second Reality hangs at its start. Default stays 85.9 MHz |

| Workload (85.9 MHz) | L2 misses | Clocks in misses | Model misses | gain |
|---|---|---|---|---|
| Doom timedemo | 3.78% | 4.27% | 0.41% | 3.64% |
| ATB demo (atbtv.exe) | 16.69% | 12.83% | 12.17% | 3.36% |
| Demo Room | 4.47% | 3.70% | 0.63% | 3.15% |
| Desktop, 64K colours, idle | 0.98% | 1.45% | 0.13% | 1.23% |
| Second Reality (no sound, opening) | 0.00% | 0.00% | 0.00% | 0 |

The ATB demo spends the most in misses but 512 KB hardly helps it: it streams. Second
Reality was only its quiet opening, so the base memory's worst case is still unmeasured.

Doom: 26.96 fps at 85.9 MHz (2134 gametics, 2770 realtics), 30.36 at 100.2 (2460); no
hang. S3BENCH, clocks a pixel: FILL 3.75, TEXT 4.07, BLIT 5.13, FILLH 3.75, BLITH 7.83
(simulation said 9.88; 8.26 at 100.2 MHz). Reads past 1 MB are rare: 61 a second on
the desktop, 39 clocks each, so the wait for writes is not worth changing yet.

The 100.2 MHz hang: `second` stops before its setup screen, twice of twice; the
bitstream from before the 4 MB work does the same, 85.9 MHz never. No CPU bus cycles
at all (LA, cpu set), IRQ0 still pulsing and not taken. So it is the clock, not the
memory: the CPU stopped, or spinning in its cache with interrupts off.

Not run: Windows 98 Setup (needs answers), non-interlaced 1024 x 768, the ATB demo's
own frame counter (the `p` overlay did not show in the captures, so no comparison
with its 4.03 fps), Demo Room's against its 21.

Two things went wrong. `pc-disk unshare` cleared the shared mark before a failed
umount, so the PC booted an image Linux had mounted: ScanDisk found it badly damaged.
That was a copy (win95bench.img), and pc-disk is fixed in the repository, not yet on
the SD card. And this host was on 10.37.205.x, from where the board can be reached but
can't reach back: BS_DROP, a pc-disk share opened with gio, took the place of HTTP.

## 2026-11-06: Windows 98

Windows 98 SE Setup ran to the desktop, after two z486 bugs (scripts/patches/z486/
0011): a multi-word x87 store that page-faulted left the x87 mid-transfer and the
CPU locked up ("Updating System Settings", EIP past an FSTP m64); and a store whose
write faulted after the x87 had popped popped twice on restart (MMUTILSE.DLL's
sine table turned to NaN, "invalid page fault"). Stores now commit when the CPU
goes on. The 100.2 MHz hang in Second Reality's start is still open: not tried on
these fixes, and the trace shows no paging. It is a wrong branch at 0BD1:029E
after 2,431 identical trap frames, with no port or disk difference.

The mouse must be `--mouse ps2`: the default is serial, and with the 8042's aux
port answering, software picks PS/2 and gets nothing. 85.9 MHz needed
IMPL_STRATEGY=Performance_ExplorePostRoutePhysOpt to close at the Voodoo's clock
this time (`make` won't rebuild for the strategy alone: touch create_project.tcl).

The SB16 under Windows 98 was Code 10 until the ASP's registers 5 and 9 had their
power-on values; audio works.

POD (C:\POD\PODX3Dfx.exe, the GOG files without its glide2x.dll and modern DLLs,
Glide from the Win95 disk's 3dfx driver) crashed at start: EIP 9, a null SIGFPE
handler in Watcom's runtime, with CW=0040, all exceptions unmasked. The cause was
z486, not the x87 (scripts/patches/z486/0013). The runtime does `xor eax,eax; mov
ax,[005327A8]; call 004D6904` and pushes AX for an FLDCW. On a DS that is not flat
`66 A1` goes through a microcode read; on an L1 miss the CALL's early redirect
flushed and cancelled it, AX stayed 0, and FLDCW loaded 0. The redirect now waits
for an older microcode read. Any load of that kind before a CALL could be hit, so
the Explorer crash and the 100.2 MHz hang want a recheck on this fix.

POD then asks for its CD. The check is in the exe (0046EAF4: a CD-ROM drive
labelled POD, POD_POD_POD or POD2_0). GOG's copy needs no disc only because its
glide2x.dll, a Direct3D 9 wrapper, holds addresses inside those routines and
imports VirtualProtect, so it very likely patches them in memory (not traced).
With real Glide the check is back: machine pod85 gives it a disc labelled POD2_0.

POD's sound mixer is MMX only, with no integer path, so with a wave device it dies
on PXOR (004CF278): disable the SB16 in Device Manager and answer the two dialogs.
Then a divide error at 00424067: the x87 again (scripts/patches/z486/0014). POD
drops FPTAN's 1.0 with FADDP ST(0),ST(0); the result was written after the pop,
marking the popped row in use, and three pushes later a FILD overflowed to NaN.

With that POD plays on the Voodoo (machine pop85), right but at about 4 fps. The
card is not the limit: busy 6% of the time, the bus waiting for it under 2%. In a
race POD's own code has 80% of the CPU, the x87 about 30% of it (FXCH alone 13.6%,
free on a Pentium). About a fifth of samples show the CPU stopped 50-59 ms on
ordinary instructions: not yet explained, nor known not to be the analyzer's doing.

Windows also showed a black screen, not its blue one, on the way to a shutdown
after the crash, and is black at "safe to turn off".

## 2026-11-07 to 11-09: POD at speed, the Pentium-like x87

The user's own POD disc has WPOD3DFX.EXE, a non-MMX 3dfx build, so it has sound
without MMX. It runs from D:\ with Glide 2.1.1 (GLIDE.DLL and SST1INIT.DLL from the
Monster 3D 1.05 driver, in C:\WINDOWS\SYSTEM); from C:\POD it fails with "Memory
error" (GOG's newer data). Its grBufferSwap stub (004E3A54) marks each frame for the
analyzer: `la arm pc 00000000004E3A50 00000000fffffff0 only=00000000fffffff0`.

| Machine | Bitstream | What changed | POD, standing |
|---|---|---|---|
| swp100 | pci-voodoo-100-swap | 100.2 MHz; zSST blocks commands behind a swap (black flashes at the bottom gone) | 7.3 fps |
| fpu100 | pci-voodoo-100-fpu3 | z486 0015-0022 (the Pentium-like x87); the scanout follows the front buffer at once | 14.7 fps |
| fpu6100 | pci-voodoo-100-fpu6 | 0023-0026 (FNSTSW/WAIT, faulting stores, FCOMPP at TOP 7) | (sound on: 4.8 fps racing) |

The menus, and once a race, sometimes went black while the Voodoo's frame buffer
held the right picture: the gamma CLUT was all zeros. SST1INIT computes it at every
Glide start (menu to race and back) with a pow whose 2^x helper runs FCOMPP; at
TOP 7 the second popped row stayed in use (z486 patch 0026), the next push
overflowed, and every entry became integer indefinite, then 0. It depended on where
earlier code left TOP, so it came and went. The simulator could not show it:
Verilator wraps the out-of-range index that Vivado drops. A diagnostic bitstream
(fpu5sw) with the x87 status word on the analyzer's pc set found it. SST1INIT is
loaded at 0x740000 on the board, not its 0x10000000 base.

With the SB16 enabled again a race ran at 4.8 fps. The analyzer's samples: POD's
x87 sound mixer (004E20A7-004E20F4: FILD m16, FMUL, FADD of a magic constant, FSTP
m64, two dword reloads that give left and right) 27% of the CPU, the sound driver
and the kernel about 30%. Patch 0027 takes the mixer from 84 to 54.4 clocks a
sample in simulation (FILD m16 26 to 4, FSTP m64 21 to 13); bitstream
pci-voodoo-100-fpu7.bin, not yet on the board.

Installing the Indeo codec from the disc felt sluggish: 15,600 reads of port 170h
(the secondary IDE's data port, ATAPI by PIO) in 60 ms, about 40 clocks each, and a
kernel loop at C02405xx with half the CPU. Bus-master IDE DMA would remove it.

Second Reality's hang at 100.2 MHz: its loader's INT 1 handler patches the
instruction after the trap, and the CPU runs the old bytes (an instruction-cache
race), ending in HLT.

The analyzer's pc set shows the I/O port, not the x87 word, during any I/O cycle:
exclude ports when triggering on the x87 bits.

## 2026-11-12: fpu8, the ET4000's ROM, Second Reality's cause

- **fpu8** (machine fpu8100, pci-voodoo-100-fpu8.bin, z486 patches to 0029): POD
  with sound races at 5.9 fps (117 frames in 20 s, 133-214 ms each), against
  fpu6100's 4.8. Sound right; menu to race and back several times, no black menu.
  The analyzer's pc samples in a race (40 windows of 2000 instructions, and 10 of
  16000): POD 64%, the kernel and drivers (C0000000 up) 26%, Glide 4-10%. The
  mixer (004E20A7-004E20F4) shows 0-4%, not 27%: it runs in bursts the windows
  mostly miss, and is no longer the bottleneck. POD's busiest code is now a
  20-instruction loop at 004E1771-004E179B (about 10%).
- **ROMs**: the fetched IBM 5170, Phoenix A286, IBM EGA and S3 BIOSes are
  byte-identical to the board's. The ET4000 V8.01X (new) works on the 486
  (machine 486v801): DOS, and Juice in 256 colours.
- **Second Reality** (machine sr100, fpu8, the games disk): the "wrong key" was a
  misreading. The loader's unstepped loop at 0BD1:0288-028F, ending at a 16-byte
  line boundary, decrypts the next line and falls into it. The board wrote B8 AC
  to 029C at 1003.67 us; at 1025.7 us the CPU ran the old 14h there: z486's
  instruction cache kept a stale dword after the stores. The sim test
  smc_decrypt_next_line fails the same way on both CPUs at mem_latency 50 and 60.

## 2026-11-13: Second Reality runs at 100.2 MHz

The cause was a fill, not a hit: the prefetcher fills the line after the loop
while the loop still stores into it, and the fill's patch queue (three dwords)
loses the oldest store before its beat arrives. z486 patch 0030 (and z386 0002,
rtl/cpu/z386) deliver such a fill without installing it. Bitstream
pci-voodoo-100-icache.bin (WNS +0.057, md5 03afa0a6), machine sr9100 (the
games disk): the loader passes and the demo plays (no sound: the games disk
has no EMS for the SB Pro option, and there is no GUS).

Without sound the demo ran about four times too slowly: it times a frame at
startup with a mode word (43h <- 36h) and two reads of port 40h, and KF8253
returned 0 after a control word, so its frame timer ran at 18.2 Hz. With pcxt
patch 0003 (bitstream pci-voodoo-100-pit.bin, md5 572f8ca8, WNS +0.060) it
loads 0D44h and 31C1h, two timer segments per frame: 140.4 interrupts a
second, the frame timer at 70.2 Hz.
The user watched it: right pace, looks perfect. Crystal Dream 2 (games disk,
with sound) also ran end to end without a fault.

The PCI board's memory bus as a Pentium board's, 66 MHz 3-1-1-1 (it had the
486 boards' 33 MHz 3-2-2-2: POD's race spent half its time in memory waits),
bitstream pci-voodoo-100-bus66.bin (md5 5271777f, WNS +0.008), machine
bus66. MEMBENCH (counts in 220 ms) before and after: MOVS 156 -> 205 (+31%),
READ 126 -> 131, ALU 1994 -> 1994, XMOVE 153 -> 186 (+22%). pci-voodoo now
uses 60 of 64 UltraRAMs and 137.5 of 144 block RAM tiles, 86% of the LUTs: a
larger L2 needs memory freed first.

After a monitor switch dpwatch rebinds the DisplayPort driver; the ALSA card
then fails (no DMA channels) and the driver dropped its audio state, so the
PC's sound was gone until a reboot. Kernel patch 0003 keeps it: checked with
the same rebind, live audio comes back. Scroll Lock opens the menu too.

pc-disk's list took 4.9 s on the board (42 machines, 28 images) and longer
with the PC running; the menu waits for it when it opens. Now 0.23 s, the same
output (commit 426dfa2).

# The next board session

Board time is the scarce thing, so everything here is ready before the board is,
in order of what unblocks the most. Stop at any block: what ran is kept.

## Before powering on (no board needed)

    tools/board/session/prep.sh     # bitstreams, floppies, profiles, MANIFEST
    tools/board/session/host.sh     # serves them, collects results; leave running

The host must be at 192.168.17.181 (`host.sh` refuses otherwise). Results land in
`core/out/session/res`. Don't touch the console for 40 s after power-up: a key
stops U-Boot (`boot` recovers).

Commands below run on the board's console. Fetch the script once:

    mkdir -p /data/pc/session; cd /data/pc/session
    wget http://192.168.17.181:8765/bs.sh; chmod +x bs.sh
    ./bs.sh install

## Block 1: does it work? (10 minutes, unattended)

    ./bs.sh use s85                 # 85.9 MHz, 4 MB; the sampler starts here
    ./bs.sh suite s85               # S3HI S3SHOW S3BENCH MEMBENCH S3VBE VDTEST

Each test has a time limit, and one that fails doesn't stop the rest. The suite
sends its results itself.

In simulation S3BENCH gives, in clocks a pixel (its counts divided, hex): FILL 3.75,
TEXT 4.07, BLIT 5.13, and past 1 MB FILLH 3.75, BLITH 9.88: a copy there takes
twice as long, at a fixed 24 clocks' latency. The board's real DDR decides how bad
that is.

**Gate A: the HPC ports.** Good if S3HI prints VBE 00000040 and every other line 0,
and S3SHOW's picture has no break 100 lines down.

If S3HI times out or shows errors, spend at most 5 minutes on it:

    ./bs.sh state; ./bs.sh vram hang; ./bs.sh send
    ./bs.sh use c85                 # the same, 1 MB, no HPC ports: blocks 3 on still work

`vram` dumps the DDR copy, so what went wrong can be worked out after the session.

## Block 2: what 4 MB is for (10 minutes, needs someone at the screen)

Boot Windows 95 on the S3, 64K colours at 1024 x 768 (not possible before), with
`./bs.sh mark win95`. Try non-interlaced and interlaced: the interlaced line
buffer has not been simulated. Watch for lines repeated or torn, and the cursor.

## Block 3: the L2 question (20 minutes, needs someone at the screen)

The sampler is already running. Before each workload, on the console:

    ./bs.sh mark doom               # then the workload for a couple of minutes

| Mark | Workload | Last result to compare |
|---|---|---|
| doom | `doom -timedemo demo3` (games disk) | 23.0 fps at 71.6 MHz |
| anubis | Anubis, a couple of minutes | 4.03 fps |
| demoroom | Demo Room | 21 fps |
| desktop | Windows: move windows, open programs | |
| dos | a real-mode DOS game, the base memory's worst case | |

    ./bs.sh disk s85 /data/pc/images/gamesdisk.img   # then ./bs.sh use s85 again

Then `./bs.sh send`, and on the host:

    tools/board/session/report.py core/out/session/res/samples.txt --mhz=85.9

**Gate B: the L2.** Read `gain%` for the CPU-bound rows (doom, anubis, demoroom):

| gain% | Decision |
|---|---|
| 5 or more on two of them | build the 512 KB L2, base memory moved behind it |
| 2 to 5 | only if a timing build closes at 100 MHz without trouble |
| under 2 | leave memory as it is; the limit is elsewhere (the x87, as Anubis suggests) |

`dos` going clearly negative is the warning that real-mode programs would lose
from the move. `drop%` above a few percent means the model missed too much to
trust. `gain%` assumes a miss costs the same, and that the base memory's hits cost
what UltraRAM's do; both are approximations.

## Block 4: the clock (10 minutes, unattended, then one Doom run)

    ./bs.sh use s100
    ./bs.sh suite s100

**Gate C: 100.2 MHz.** Good if the suite matches s85's and Doom runs without a hang.
Then it becomes the default; if not, 85.9 MHz stays.

## Block 5: long and unattended (as much time as is left)

Windows 98 Setup again, with the sampler on (`./bs.sh mark setup`): a fresh
`win98disk.img`, or Smart Recovery. It takes hours and needs a key press now and
then, so it comes last. `./bs.sh send` before powering off.

## Ledger: what each result unblocks

| Board result | Unblocks | Without it |
|---|---|---|
| Gate A: HPC ports work (done: the pci-voodoo machines run Windows 98 on the 4 MB S3) | S3_MB=4 as the default; 64K colours at 1024 x 768; the ViRGE, which needs the memory | stuck at 1 MB; the S3's memory work has no way to show |
| Copy speed past 1 MB (S3BENCH's FILLH, BLITH) | whether a read must wait only for its own line; whether the UltraRAM copy can shrink to 256 KB (24 URAMs back) | both stay guesses, on simulation's figures alone |
| `late` and `lost` in the report's second table | trust in the line buffer at high resolutions | a lost line would show as a torn picture, with no way to know why |
| Gate B: the L2 model | the 512 KB L2 and moving the base memory, or dropping both for good | a large change made blind, or not made |
| Gate C: 100.2 MHz (done for pci-voodoo: every machine since swp100) | the default clock; rebuilding pci-fast with the fixes | 17% left unused |
| Doom without the hang | closes the interrupt fix for good | it stays open |
| Win98 Setup finishing (done 11-06; POD runs) | POD (copied without GOG's glide2x.dll, D3DX9_43.dll, goggame.dll), Win98 as the main test system | the Voodoo's biggest showcase stays unrun |
| Non-interlaced 1024 x 768 | a list item closed | |

Waiting behind these, needing no board: the S3 fill path, the card's interrupts,
zSST upstream reports.

## What has only been simulated

The HPC ports have never been used here; they go through the CCI. Their widths are
in core.dtso, but the board's overlay is older, so `bs.sh use` checks the registers
and sets them. Nothing in the 4 MB path has run on hardware, and real DDR latency
varies, where the simulation's is fixed at 24 clocks.

## Counters

Peek 0400h-0412h (rtl/mem/mem_perf.sv lists them), free-running from the machine's
reset. On a board without `bs.sh`: `sh peek.sh 0x400 0x401 ...`.
