# Setting up the guest systems

What to install on each machine, and how to make its disk image. The images
are built on your PC by `tools/dosimg` and copied to the card's
`pc/images` (docs/guide/use.md).

## FreeDOS (every machine)

    make disks

makes `freedos.img` (a 32 MB hard disk) and `freedos360.img` (a 360K
floppy) from FreeDOS's kernel and FreeCOM, fetched from their projects. `make
image` puts both on the card, and the XT boots the hard disk the first time.

More test and demo disks, all from fetched free files:

| Target | Image | What |
|---|---|---|
| `xtdev` | xtdev.img | the XT development disk: Turbo C++ 1.01, Turbo C 2.01, DEBUG, CuteMouse, XTIDECFG, TOPBENCH, 8088 MPH, Area 5150 |
| `mph` | 8088mph.img | a floppy that starts 8088 MPH (the cycle-exact XT) |
| `a5150` | area5150.img | a floppy that starts Area 5150 |

    make -C tools/dosimg xtdev

## MS-DOS and Windows (your own media)

These need your discs, mounted on the build PC. The targets expect the
folder layout of the MSDN discs; for retail discs, name the setup folder.
Each needs `cabextract` and `7z` (`scripts/doctor.sh` checks).

| Target | Image | Needs | For |
|---|---|---|---|
| `windisk` | windisk.img (256 MB) | the MSDN 16-bit OS disc at `WINCD` (MS-DOS 6.22, Windows 3.11, WfW 3.11) | AT, 386, 486 |
| `win95disk` | win95disk.img (500 MB) | that disc for MS-DOS 6.22, and Windows 95 OSR2 at `W95CD` (`W95SETUP`: its setup folder, `WIN95` on a retail CD) | 486 |
| `win98disk` | win98disk.img (2 GB, FAT32) | Windows 98 SE at `W98CD` (`W98SETUP`: its setup folder, `WIN98` on a retail CD) | PCI |

For example, with a retail Windows 98 SE disc mounted at `/media/cdrom`:

    make -C tools/dosimg win98disk W98CD=/media/cdrom W98SETUP=/media/cdrom/WIN98

Each disk boots to a DOS prompt with the setup files copied to it: run SETUP
from the folder the boot message names (C:\WIN311, C:\WFW311, C:\WIN95,
C:\WIN98). Setup takes a while, from tens of minutes on the 486 to a few
hours for Windows 98 on the PCI machine. The product key is your disc's.

## Windows 98 SE on the PCI machine

- **Display**: Windows 98 has the S3 Trio64V+ driver; up to 1024 x 768, in 256
  colours or more with the S3's 4 MB.
- **Sound**: the SB16 is a Plug and Play card; Windows finds it and installs
  its own driver.
- **Mouse**: PS/2 (the pci-voodoo profile sets it). With the serial mouse
  Windows looks at the PS/2 port and finds nothing.
- **Network**: the NE2000 at 340h, IRQ 3, with Windows' NE2000 driver; it
  is bridged onto the board's network.
- **CD-ROM**: an ATAPI drive on the secondary IDE channel, with an ISO image
  given in the profile (`--cd`).
- **Voodoo Graphics**: Windows needs Glide, which comes with the card's
  drivers (3dfx's or a card maker's, such as Diamond's Monster 3D). Put
  GLIDE.DLL and SST1INIT.DLL (Glide 2.x) in C:\WINDOWS\SYSTEM. The "VGA only"
  switch in the menu hides the Voodoo's picture when a program leaves it on.

## DOS games

    make -C tools/dosimg gamesdisk

makes a 500 MB MS-DOS 6.22 disk (from the MSDN disc at `WINCD`, as
`windisk`) with DOOM and Descent shareware and a set of demos (Second
Reality, Unreal, Crystal Dream 2 and others), all fetched, plus your own
installed DOS games if `DOSGAMES` names a directory of game directories, and
System Shock if `SS1` has Steam's copy. It needs DOSBox on the build PC (to
bind Descent to DOS/4GW). `C:\GAMES.TXT`, typed at boot, lists what is on it.

The AT-class machines have a Sound Blaster (Pro on the AT and 386, 16 on the
486 and PCI) at 220h, IRQ 5, DMA 1 (and high DMA 5 on the SB16), and an OPL2
or OPL3 at 388h: `SET BLASTER=A220 I5 D1 H5 T6` on the SB16. The 486's and
the PCI machine's CD drive works in DOS with UDVD2 and MSCDEX.
