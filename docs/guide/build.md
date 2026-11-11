# Building kr260-pc

From a fresh clone to an SD card for the KR260. Everything is built on your
PC: nothing here is downloadable as a binary, because the bitstreams of most
machines contain Intel's microcode (THIRD_PARTY.md).

Plan on an afternoon the first time: the downloads, Buildroot's first build
(about an hour) and the bitstreams (5 to 45 minutes each, about two hours for
all ten) take most of it. You can build only the machines you want.

## 1. The host

Tested on Ubuntu 26.04 with 61 GB of RAM. Any recent x86-64 Linux that Vivado
supports should do.

- **Memory and disk**: 32 GB of RAM or more (Vivado's place and route for the
  PCI machines), about 100 GB of free disk.
- **Packages** (Debian/Ubuntu names):

        sudo apt install build-essential gcc-multilib git python3 nasm perl patch \
            rsync cpio unzip wget bc file bzip2 gzip tar autoconf flex bison \
            libfl-dev zlib1g-dev help2man

  `gcc-multilib` is for SeaBIOS (32-bit code); autoconf, flex, bison and the
  rest build the Verilator version the tests use.
- **Vivado 2026.1**: the free Standard edition supports the KR260's K26 module.
  Install it with the Zynq UltraScale+ MPSoC devices. The build expects it in
  `~/amd/2026.1`; elsewhere, set `XILINX=/path/to/2026.1` in your environment.

Then check the host:

    scripts/doctor.sh

It lists what is missing and how to install it. On recent distributions
Vivado's tools need two old ncurses libraries, which Vivado ships;
`scripts/doctor.sh --fix-ncurses` links them where it looks for them.

## 2. The sources

    git clone --recursive https://github.com/the-parts-bin/kr260-pc
    cd kr260-pc
    make fetch

`make fetch` downloads the third-party components (CPU cores, BIOSes, test
suites, the free software for the disk images) into `cache/`, each pinned to
a commit or a checksum, and applies our patches. It takes a few minutes and
about 6 GB. Run it again after pulling changes: it fetches only what changed.

Optional, about 10 minutes:

    make test

checks the third-party list, pc-run's unit tests, and runs z486's tests on
both of its CPUs (the 486 and the Pentium-like one).

## 3. The bitstreams

    make bitstreams

builds every machine, one after another (Vivado must not run twice at once),
each with the options it is known to work with, into
`core/out/bitstreams/<machine>.bin`. All ten take about two hours. To build
only some, name them:

    make bitstreams MACHINES="xt pci-voodoo"
    make bitstream-486

| Machine | What it is | Vivado's time here |
|---|---|---|
| xt | XT with CGA and Hercules (the image's own) | 5 min |
| xt-ega, xt-vga | XT with an EGA, with a VGA | 5-6 min |
| xt-exact-cga, xt-exact-ega | the cycle-exact XT | 5-6 min |
| at | the AT (80286) with a VGA | 8 min |
| 386 | the 386SX with a VGA | 10 min |
| 486 | the 486 with the ET4000 | 10 min |
| pci | the PCI board with the S3, at 57.3 MHz | 10 min |
| pci-voodoo | the PCI board with the S3 and the Voodoo, at 100.2 MHz | 30-45 min |

Always include `xt`: it is the bitstream the image starts with. A machine is
rebuilt when a source it may use changes; `make bitstreams` again after a
pull rebuilds what needs it.

If a build ends with timing not met (the log is `core/build/vivado.log`), the
bitstream would be unreliable: try again (placement varies), or report it.

## 4. The image

    make image                                  # or, with only some machines built:
    make image MACHINES="xt pci-voodoo"

builds the board's Linux with Buildroot: the kernel, pc-run, the on-screen
menu, the ROMs (fetched and SeaBIOS built), and the machine profiles. The
first run downloads and compiles a cross-compiler and takes about an hour;
later runs take minutes. The result is `os/output/images/sdcard.img`, with
every bitstream from step 3 on its data partition.

## 5. The board's boot firmware

The KR260 boots from firmware in its QSPI flash, which must be version 1.07
or later. To check or update it, see bootfw/README.md (AMD's download needs
an AMD account).

## 6. The SD card

Write the image to a microSD card of 16 GB or more:

    sudo dd if=os/output/images/sdcard.img of=/dev/sdX bs=4M conv=fsync

(`/dev/sdX` is your card: check with `lsblk`, as dd overwrites whatever you
name.) Any image writer, such as balenaEtcher, does the same.

The card has two partitions: BOOT (the kernel and Linux) and data (ext4:
bitstreams, disk images, settings). The first boot grows data to fill the
card.

## 7. Disk images

    make disks

builds FreeDOS hard-disk and floppy images from free sources into
`tools/dosimg/out`. For MS-DOS, Windows 95 or 98 and games, `tools/dosimg`
builds disk images from your own discs (see its Makefile: `windisk`,
`win95disk`, `win98disk`, and the variables for where your CD is mounted).

Copy disk images onto the card's data partition, into `pc/images/` (mount it
on your PC), or over the network to the board's share once it runs. The
machine profiles name the images they use.

## 8. First boot

Put the card in the KR260, connect a DisplayPort monitor, a USB keyboard and
mouse, and power it on. Within about 40 seconds Linux has started the XT. Press
the Menu key (next to the right Windows key) for the on-screen menu: floppy
images, the monitor settings, the machine list, reset. Choose another machine
there; the board reloads the FPGA and starts it.
