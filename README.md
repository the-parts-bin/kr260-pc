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
| XT | 8088 (MCL86), 4.77 MHz | CGA + Hercules | PC speaker, AdLib; XT-IDE disk, floppies | FreeDOS, DOS games | working |
| XT, cycle-exact | our 8088, running Intel's microcode, 4.77 MHz | CGA | PC speaker | 8088 MPH, Area 5150, composite colour | working |
| AT | 80286 (SPK286) | EGA | Sound Blaster Pro | DOS, Windows 3.0 standard mode | experimental |
| 386 | 386SX (z386) | VGA | Sound Blaster Pro, OPL3 | DOS (Windows for Workgroups starts, its screen stays black) | experimental |
| 486 | 486 with x87 (z486) | ET4000 | SB16 (Plug and Play), NE2000, ATAPI CD-ROM | Windows for Workgroups 3.11, Windows 95 OSR2 | experimental |
| PCI | z486 with Pentium additions (CPUID, RDTSC, MSRs, a faster x87), up to 100.2 MHz; 430HX + PIIX3 chipset, SeaBIOS | S3 Trio64V+ (4 MB, its 2D engine), Voodoo Graphics | SB16, NE2000, ATAPI CD-ROM | Windows 98 SE, Doom, the Glide SDK demos, POD | working, with the issues below |

The CPU cores come from other projects: MCL86 and the KFPC-XT chipset (via
PCXT_MiSTer), SPK286, and nand2mario's z386, z486 and zSST, with our changes
kept as patch series in `scripts/patches/`. See [Credits](#credits).

## Known issues

- POD with sound is slow in a race (under 10 frames per second).
- Disks and the CD-ROM work by PIO; there is no bus-master DMA yet
  (docs/IDE-DMA.md), so disk-heavy work under Windows is slow.
- The S3's video overlay (its streams processor) is missing: video players that
  use it play sound with a black picture. Turning down the player's or
  Windows' hardware acceleration may avoid it (docs/M7.md).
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
  needs an ncurses workaround, which `scripts/doctor.sh --fix-ncurses` does.
- About 100 GB of free disk and 32 GB of RAM or more. One bitstream takes 5
  to 45 minutes; the PCI machine with the Voodoo is the slowest.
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
| XT, cycle-exact XT | GLaBIOS, XTIDE Universal BIOS | their projects |
| AT | the IBM 5170 BIOS (11/15/85), the IBM EGA BIOS; XTIDE Universal BIOS | 86Box's ROM collection; its project |
| 386 | PhoenixBIOS A286 1.01, the Bochs VGABIOS; XTIDE Universal BIOS | 86Box's ROM collection; their projects |
| 486 | PhoenixBIOS A286 1.01, Tseng's ET4000 BIOS; XTIDE Universal BIOS | 86Box's ROM collection; its project |
| PCI | SeaBIOS (built from source), the S3 Trio64V+ BIOS | SeaBIOS's repository, 86Box's ROM collection |

Operating systems and games: FreeDOS disk images are built from free sources
(`make -C tools/dosimg freedos`); MS-DOS, Windows and games come from your
own media (`tools/dosimg` builds disk images from them).

## Building and installing

docs/guide/build.md has every step. In short, on a Linux PC with Vivado
2026.1:

    git clone --recursive https://github.com/the-parts-bin/kr260-pc
    cd kr260-pc
    scripts/doctor.sh                 # checks the host, says what is missing
    make fetch                        # third-party sources, pinned, into cache/
    make bitstreams                   # every machine, about two hours
                                      #   (or MACHINES="xt pci-voodoo")
    make image                        # os/output/images/sdcard.img
    sudo dd if=os/output/images/sdcard.img of=/dev/sdX bs=4M conv=fsync

The card boots the XT; the Menu key (next to the right Windows key) or Scroll Lock
opens the on-screen menu, where the other machines are. `make disks` builds FreeDOS
disk images; `tools/dosimg` builds MS-DOS and Windows disks from your own
media.

## Documentation

- docs/PLAN.md: the overall plan, the architecture and the status.
- docs/M1.md to docs/M7.md: each milestone's design and development notes
  (the XT, the cycle-exact XT, EGA/VGA, AT, 386, 486, the PCI machine).
- docs/LA.md: the built-in logic analyser.
- docs/BOARD-SESSION.md: the board test sessions.
- docs/guide/build.md: building and installing, step by step.
- docs/guide/use.md: using the board: the menu, machines, disk images.
- docs/guide/guests.md: FreeDOS, MS-DOS and Windows disks, and what each
  machine's guest needs.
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
