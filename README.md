# kr260-pc

PCs from the IBM PC/XT to a Pentium-class Windows 98 machine with a 3dfx
Voodoo, in the FPGA of an AMD Kria KR260 board.

Each machine class is its own bitstream. Linux on the board's Arm cores serves
the emulated PC's disks, CD-ROM and network, turns a USB keyboard and mouse into
PC input, and puts the PC's picture and sound on DisplayPort. A Menu key brings
up an on-screen menu to change floppy images, the monitor settings or the
machine.

The early machines aim to be exact: the cycle-exact XT runs 8088 MPH, and the
EGA and VGA are register-exact against MartyPC. The later ones aim to be fast
and compatible: the PCI machine runs Windows 98 SE on a 486 core with Pentium
additions at 100 MHz, with an S3 Trio64V+ and a Voodoo Graphics.

## The machines

| Machine | CPU | Video | Sound, other | Known to run | Status |
|---|---|---|---|---|---|
| XT | 8088 (MCL86), 4.77 MHz | CGA + Hercules, EGA or VGA | PC speaker, AdLib; XT-IDE disk, floppies | FreeDOS, DOS games | working |
| XT, cycle-exact | our 8088, running Intel's microcode | CGA or EGA | PC speaker | 8088 MPH (no composite colour yet) | experimental |
| AT | 80286 (SPK286) | VGA | Sound Blaster Pro | DOS, Windows 3.0 standard mode | experimental |
| 386 | 386SX (z386) | VGA | Sound Blaster Pro, OPL3 | DOS (Windows for Workgroups starts, its screen stays black) | experimental |
| 486 | 486 with x87 (z486) | ET4000 | SB16 (Plug and Play), NE2000, ATAPI CD-ROM | Windows for Workgroups 3.11, Windows 95 OSR2 | experimental |
| PCI | z486 with Pentium additions (CPUID, RDTSC, MSRs, a faster x87), up to 100.2 MHz; 430HX + PIIX3 chipset, SeaBIOS | S3 Trio64V+ (4 MB, its 2D engine), Voodoo Graphics | SB16, NE2000, ATAPI CD-ROM | Windows 98 SE, Doom, the Glide SDK demos, POD | working, with the issues below |

The CPU cores come from other projects: MCL86 and the KFPC-XT chipset (via
PCXT_MiSTer), SPK286, and nand2mario's z386, z486 and zSST, with our changes
kept as patch series in `scripts/patches/`. See [Credits](#credits).

## Known issues

- Second Reality hangs at the start of its loader at 100.2 MHz (it runs at
  85.9 MHz).
- POD with sound runs at about 5 frames per second in a race: its sound mixer
  and the sound driver take much of the CPU.
- Disks and the CD-ROM work by PIO; there is no bus-master DMA yet
  (docs/IDE-DMA.md), so disk-heavy work under Windows is slow.
- No MMX and no CMPXCHG8B, so software that needs a Pentium MMX or Windows
  XP-era systems do not run.
- The S3 ViRGE planned for the PCI machine is not started.
- Only tested on the KR260. The KV260 has the same module and may work with
  changes to the board files.

docs/PLAN.md §7 has the full status.

## What you need

**Hardware**
- An AMD Kria KR260 starter kit with its QSPI boot firmware at version 1.07
  or later (see bootfw/README.md),
- a microSD card (16 GB or more),
- a DisplayPort monitor, a USB keyboard and mouse,
- Ethernet if you want the network share for disk images, network time, or
  the emulated NE2000.

**A Linux PC to build on**
- AMD Vivado 2026.1 (the free edition covers the K26). On recent Ubuntu it
  needs an ncurses workaround: see docs/guide (to come).
- About 100 GB of free disk and 32 GB of RAM or more. One bitstream takes 15
  to 50 minutes; the PCI machine with the Voodoo is the slowest.
- The usual tools: git, make, a C/C++ compiler, Python 3, nasm, and what
  Buildroot needs.

**What the build fetches for you**

Nothing here contains Intel's microcode or a vendor's BIOS. `scripts/fetch.sh`
downloads the third-party code from its own repositories at pinned commits,
including z386 and z486 with the microcode they recovered, and the build puts
it together on your machine. That is why there are no prebuilt bitstreams for
the 386, 486 and PCI machines or the cycle-exact XT.

The BIOSes come the same way and go into the image you build:

| Machine | ROMs | Source |
|---|---|---|
| XT | GLaBIOS, XTIDE Universal BIOS, Bochs VGABIOS | their projects |
| XT with EGA | the IBM EGA BIOS | 86Box's ROM collection |
| AT, 386 | the IBM 5170 BIOS (11/15/85) or PhoenixBIOS A286 1.01 | 86Box's ROM collection |
| 486 | PhoenixBIOS A286 1.01, Tseng's ET4000 BIOS | 86Box's ROM collection |
| PCI | SeaBIOS (built from source), the S3 Trio64V+ BIOS | SeaBIOS's repository, 86Box's ROM collection |

Operating systems and games: FreeDOS disk images are built from free sources
(`make -C tools/dosimg freedos`); MS-DOS, Windows and games come from your
own media (`tools/dosimg` builds disk images from them).

## Building and installing

The steps below are the current manual ones; a single top-level build is on
the way (docs/PUBLISH.md).

1. **Get the sources**

        git clone --recursive https://github.com/the-parts-bin/kr260-pc
        cd kr260-pc
        scripts/fetch.sh            # third-party code, pinned, into cache/

2. **Build the bitstreams** you want, one at a time:

   | Machine | Command | Output to copy to the board |
   |---|---|---|
   | XT (CGA) | `make -C core` | packaged in the image |
   | XT with EGA / VGA | `make -C core EGA=1` / `VGA=1` | `xt-ega.bin` / `xt-vga.bin` |
   | cycle-exact XT | `make -C core EXACT=1` (with `EGA=1`) | `xt-exact-cga.bin` / `xt-exact-ega.bin` |
   | AT | `make -C core MACHINE=at` | `at.bin` |
   | 386 | `make -C core MACHINE=386` | `386.bin` |
   | 486 | `make -C core MACHINE=486` | `486.bin` |
   | PCI with the Voodoo | `make -C core MACHINE=pci-voodoo OSC_DIV=7 S3_MB=4 IMPL_STRATEGY=Performance_ExplorePostRoutePhysOpt` | `pci-voodoo.bin` |

   Each build leaves `core/out/core.bin`; copy it to the name in the last
   column before the next build. After changing only the implementation
   strategy, `touch core/scripts/create_project.tcl` to force a rebuild.

3. **Build the board image**: build the XT bitstream last (it is the one
   packaged), then

        make -C os                  # output: os/output/images/sdcard.img

4. **Write the card**: `sudo dd if=os/output/images/sdcard.img of=/dev/sdX
   bs=4M conv=fsync` (your card's device). Boot the board from it once: the
   first boot grows the `data` partition to fill the card.

5. **Copy bitstreams and disk images** onto the card's `data` partition
   (ext4; mount it on your PC): bitstreams in `pc/bitstreams/`, disk images
   in `pc/images/`, with the names the machine profiles in
   `/usr/share/pc/machines/` expect.

6. **Boot.** The board starts the last machine (the XT the first time).
   Press the Menu key (next to the right Windows key) for the on-screen menu.

## Documentation

- docs/PLAN.md: the overall plan, the architecture and the status.
- docs/M1.md to docs/M7.md: each milestone's design and development notes
  (the XT, the cycle-exact XT, EGA/VGA, AT, 386, 486, the PCI machine).
- docs/LA.md: the built-in logic analyser.
- docs/BOARD-SESSION.md: the board test sessions.
- docs/IDE-DMA.md, docs/PUBLISH.md: plans in progress.

## Credits

This project builds on the work of many others, fetched from their own
repositories at pinned commits (THIRD_PARTY.md lists each with its licence,
its source and our patches to it):

- nand2mario: z386, z486, zSST and z486 XL (Apache-2.0); z386 and z486 carry
  the Intel microcode they recovered, which their licence does not cover.
- Ted Fried and Marcus Andrade (MCL86), kitune-san (KFPC-XT), Aleksander
  Osman (the ao486 floppy controller), via PCXT_MiSTer.
- Aitor Gomez Garcia (SPK286).
- Andrew Jenner (reenigne: XTCE and the 8086 microcode work) and Daniel
  Balsom (MartyPC, XTCE-Blue), whose research and models are the reference
  for the cycle-exact XT, the EGA and the VGA.
- GLaBIOS, the XTIDE Universal BIOS, SeaBIOS, the Bochs VGABIOS, Buildroot,
  Verilator, and the SingleStepTests suites.

## Licence

GPL-3.0-or-later (LICENSE). Patches to other projects keep their project's
licence; the fetched components keep theirs.
