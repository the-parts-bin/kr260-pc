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
| Gate A: HPC ports work | S3_MB=4 as the default; 64K colours at 1024 x 768; the ViRGE, which needs the memory | stuck at 1 MB; the S3's memory work has no way to show |
| Copy speed past 1 MB (S3BENCH's FILLH, BLITH) | whether a read must wait only for its own line; whether the UltraRAM copy can shrink to 256 KB (24 URAMs back) | both stay guesses, on simulation's figures alone |
| `late` and `lost` in the report's second table | trust in the line buffer at high resolutions | a lost line would show as a torn picture, with no way to know why |
| Gate B: the L2 model | the 512 KB L2 and moving the base memory, or dropping both for good | a large change made blind, or not made |
| Gate C: 100.2 MHz | the default clock; rebuilding pci-fast with the fixes | 17% left unused |
| Doom without the hang | closes the interrupt fix for good | it stays open |
| Win98 Setup finishing | POD (copied without GOG's glide2x.dll, D3DX9_43.dll, goggame.dll), Win98 as the main test system | the Voodoo's biggest showcase stays unrun |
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
