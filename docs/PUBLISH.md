# Getting the project ready to publish: plan

Goal: someone with a KR260 and a Linux PC can go from a fresh clone to a PC
running on the board, from the documentation alone, and use it without the
serial console. This note says where things stand (surveyed 2026-11-11), what
can and cannot be shipped, the work in six streams, and the decisions to make
first.

## 1. Where things stand

**What a newcomer finds**
- No README. LICENSE (GPL-3.0-or-later) is there; docs/PLAN.md is the only
  overview, and docs/M2.md to M7.md and BOARD-SESSION.md are lab notes in
  date order.
- 376 tracked files, 170 commits, one author identity. No large files in the
  history (none over 2 MB); `.git` is 289 MB mostly because of the Buildroot
  submodule.
- Untracked or stray: `bench/` (scratch results), `docs/keys.txt` (a product
  key: must leave the tree before anything else), `.vscode/settings.json`
  (tracked, with an absolute path to this machine).
- Third-party code: fetched and pinned by `scripts/fetch.sh` (124-line
  manifest) into `cache/`, our changes as patch series in `scripts/patches/`
  (z486 alone has 29). One modified copy in the tree (rtl/cpu/z386) carries its
  Apache-2.0 notice in its header.

**Building**
- Bitstreams: `make -C core MACHINE=... OSC_DIV=... S3_MB=... IMPL_STRATEGY=...`,
  one machine at a time, up to about 50 minutes each, one Vivado run at a time
  (61 GB of RAM is not enough for two). Vivado 2026.1 on Ubuntu needs an
  ncurses fix (memory notes).
- Board image: Buildroot (`make -C os` → `os/output/images/sdcard.img`). It
  packages **one** bitstream, whatever `core/out/core.bin` was last; every
  other machine's bitstream is copied to the board's `/data/pc/bitstreams` by
  hand.
- The card is written with `os/scripts/sdflash.py`, which needs the serial
  console and the network (or JTAG for the first boot). The QSPI boot firmware
  (AMD, login required) must be at 1.07.
- Disk images: `tools/dosimg` builds FreeDOS and the test disks from free
  sources, and DOS 6.22/Windows 95/98 disks from the user's own media
  (`WINCD`, `W95CD`, `W98CD` paths). SeaBIOS is the user's own build
  (tools/seabios).

**Using the board**
- Works without the console: autostart of the last machine, the Menu key's
  on-screen menu (floppy images, monitor, machine choice, reset), the SMB
  share of disk images, NTP.
- Done on the console today: making a machine profile (copy a .conf, edit
  name, bitstream, ROMs, CMOS), copying bitstreams in, `pc-machine` to switch,
  hard-disk and CD image changes, mouse type, the logic analyser and debug
  helpers (`la`, peek.sh, bs.sh).
- The shipped profiles are partly stale (pci-voodoo.conf still says 71.6 MHz;
  the current builds are 100.2 MHz), and test profiles sit next to real ones.

## 2. What can be shipped and what cannot

| Item | Ship? | Why |
|---|---|---|
| Our RTL, software, scripts, docs | yes | GPL-3.0-or-later |
| Patches to z386/z486/zSST/PCXT | yes | ours, against Apache/MIT/GPL code |
| Bitstreams with z386 or z486 (386, 486, PCI machines) | **no** | they embed the recovered Intel microcode and PLA, which their licence does not cover |
| Bitstreams with the cycle-exact 8088 | **check** | does it embed the transcribed Intel 8086 microcode (XTCE-Blue's)? If so, no |
| Bitstreams with MCL86 / SPK286 only (XT, AT) | probably yes | their own microcode; check the CGA font and option ROMs inside |
| SD image without bitstreams (Linux, pc-run, UI, profiles) | yes | GPL and permissive parts, with sources (Buildroot's legal-info) |
| SeaBIOS build | yes | LGPL-3.0, with its source; built into the image (pc-roms) |
| IBM, Phoenix, Tseng, S3 BIOSes | no | fetched from 86Box's ROM collection (pinned) into the user's own image |
| Windows; Glide DLLs; game files | no | the user's own media |
| AMD boot firmware | no | AMD account download |

So a full release is mostly "build it yourself". The Intel-microcode machines
can never be binary-only: a user must at least run the build with the fetched
microcode. That makes the build path the product.

## 3. The work

### A. Repo hygiene (no board, 2-3 days)

1. Move `docs/keys.txt` out of the tree, drop `.vscode/` (or keep only a
   relative-path version), ignore `bench/`.
2. A README: what it is (photos, a video link), the machine classes and what
   runs on them, status and known issues, quick start, links into the docs.
3. NOTICE / THIRD_PARTY.md: every fetched component with its licence and what
   we change (generated from fetch.manifest and the patch directories), and the
   statement about the microcode.
4. Docs: the existing ones stay where they are (the code refers to them by
   path 126 times in 71 files) as the design and development record; the
   user documentation goes into a new `docs/guide/` (build, install, use,
   guest setup), linked from the README.
5. Curate the machine profiles: one per supported machine, current clocks and
   names (done 2026-11-11: pci-voodoo at 100.2 MHz with its build command and
   the PS/2 mouse, pci-fast dropped, the ROMs from the image).
6. A licence header check (a script: every source file has a GPL or upstream
   header).
7. Decide what to do with the history (section 4).

### B. Build from scratch (mostly no board, about a week)

1. `docs/guide/build.md`: host requirements (Ubuntu version, Vivado 2026.1
   and its fix, about 100 GB of disk, 32-64 GB of RAM, build times), step by
   step.
2. `scripts/doctor.sh`: checks Vivado's version and the ncurses fix, the
   tools (nasm, python3, Buildroot's host packages), disk and RAM, `cache/`
   fetched; says what is missing and how to fix it.
3. A top-level Makefile:
   - `make fetch` (fetch.sh),
   - `make test` (z486 suites on both CPUs, the shell and Voodoo simulations,
     pc-run's unit tests),
   - `make bitstreams MACHINES="xt at 486 pci-voodoo"` (one after another,
     each with its known-good options: OSC_DIV, S3_MB, the implementation
     strategy, so nobody needs to know them), outputs named per machine,
   - `make image` (the SD image with every bitstream built and the curated
     profiles),
   - `make disks` (the free disk images).
4. The image takes all machine bitstreams: the pl-firmware package installs
   `core/out/<machine>.bin` files into the image (or onto the data partition
   at first boot), so no hand copying.
5. The SD card written with standard tools (`dd`, Etcher) from `sdcard.img`;
   sdflash.py stays as the developer's network update.
6. A clean-clone test: a fresh checkout in a new directory (ideally a clean
   VM) built to an image by the guide alone; fix every gap found.

### C. Using the board without the console (UI work; needs the board to test, 1-2 weeks)

1. First boot: the data partition created and filled with the shipped
   profiles; the menu opens with a machine list and says where disk images go.
2. Getting images onto the board: the SMB share (exists) documented, plus
   USB sticks (images found on an inserted stick).
3. The menu has floppies, the hard disk, the machine, the SMB share, the
   monitor and reset (checked 2026-11-11). It gains: the CD image (a profile
   option today), a new empty hard disk (`pc-disk new`, console only today),
   a new machine from a template, CMOS reset, mouse type, and power off (only
   in the board's own window today).
4. ROMs: a "ROMs missing" screen naming what each machine needs and where to
   put it, not a silent failure.
5. Network settings in a file on the boot partition (DHCP by default).
6. Developer tools (logic analyser, peek, bs.sh) documented apart, in
   docs/design, and left as they are.

### D. Guest setup guides (no board for writing, the board to check, 3-4 days)

FreeDOS from the free images; DOS 6.22 and Windows 95/98 from the user's
media with `tools/dosimg`; the drivers each machine needs (S3, SB16, the
Voodoo's Glide) and where they come from; what runs (the tested games and
demos) and the known problems.

### E. Tests and CI (no board, 2-3 days)

`make test` in GitHub Actions (Verilator, fetched sources; no Vivado); a board
checklist per supported machine (boots, sound, video modes, one game), later
automated with tools/board/session.

### F. Upstream (no board, ongoing)

Offer the z486, z386 and zSST patch series to their author: bug fixes first
(the x87 fixes 0011-0014, 0018, 0024, 0026; the interrupt and early-redirect
fixes), then the P5 additions and the Pentium-like x87 behind their switch.
Fewer local patches make the build sturdier.

## 4. Decisions first

1. **Name and home**: repository name, GitHub or elsewhere, the author name on
   the commits.
2. **History**: publish as it is (170 commits of real development, lab notes
   included) or a fresh start with the history kept privately. The history has
   no secrets that the survey found (the product key was never committed), but
   check the commit messages once more.
3. **Supported machines**: which ones the first release promises (suggestion:
   XT cycle-exact with CGA/EGA, AT, 486, PCI with S3 and Voodoo), and which are
   "experimental".
4. **Binary releases**: only the SD image without the microcode machines'
   bitstreams, or also the XT/AT bitstreams once their contents are checked.
5. **Hardware**: KR260 only, or also the KV260 (the same SOM; z486 XL runs
   there), which changes the shell and the board files.
6. **Timing**: before or after the open items (bus-master IDE, the Second
   Reality hang, POD's speed). Suggestion: publish with them listed as known
   issues.

## 5. Order

Now, without the board: A (hygiene, README, notices, docs split), B1-B4 (the
build guide, doctor, top-level Makefile, all bitstreams into the image), E,
and F's first round. With the board back: B6 (the clean-clone test, writing a
card with dd), C (the menu), D's checks. Rough total: four to six weeks of
work, about half of it possible before the board returns.

## 6. Progress

2026-11-12:
- A: README; THIRD_PARTY.md (generated, checked); docs/M1.md; `.vscode/`
  untracked; profiles curated; the history under the ThePartsBin identity.
  Left: a licence header check (A6).
- B: `make fetch | bitstreams | image | disks | test` and scripts/doctor.sh;
  every built bitstream and the FreeDOS disks on the card's data partition;
  every BIOS fetched (86Box's ROM collection) or built (SeaBIOS) into the
  image; docs/guide/build.md. A clean clone passes doctor, fetch and test
  (two fixes found by it: Verilator without help2man). Left: the clean
  clone's image build, then writing a card from it with dd (needs the board).
  2026-11-12: the image's boot files (this tree's build, the fetched ROMs and
  SeaBIOS in /usr/share/pc) written to the board with sdflash.py: it boots,
  autostarts the last machine, Windows 98 starts. The old boot files are in
  /data/pc/bootbak-20261112. A full card written with dd is still untested, as
  it would erase the board's /data.
- C: needs the board. The menu's gaps are listed in C3.
- D: docs/guide/use.md and guests.md written; to check on the board.
- E: `.github/workflows/test.yml` (make test), not yet run on GitHub.
- F: not started.

