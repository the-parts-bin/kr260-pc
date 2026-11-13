# Using the board

What the KR260 does once the card from docs/guide/build.md is in it.

## Starting

Power on with a DisplayPort monitor, a USB keyboard and a USB mouse
connected. Within about 40 seconds Linux has started the emulated PC: the
first time the XT, booting FreeDOS from `freedos.img`. After that the board
starts whichever machine ran last.

The keyboard and mouse belong to the PC. The Menu key (next to the right
Windows key; DOS-era software never uses it) or Scroll Lock, for keyboards
without a Menu key, hands them to the on-screen menu; either key or Esc
gives them back. The PC never sees Scroll Lock.

## The menu

| Item | What it does |
|---|---|
| Floppy A, B | insert a floppy image from the data partition's `pc/images`, or eject it; takes effect at once |
| Hard disk | the machine's hard disk image; changing it restarts the PC |
| Machine | the machine list; switching reloads the FPGA and starts the other machine |
| Share disk images (SMB) | makes a disk image's files reachable from another computer (below) |
| Monitor | RGB, or a composite colour TV (the CGA's artifact colours, with saturation and hue) |
| Display | "VGA only" hides the Voodoo's picture on the PCI machine |
| Bitstream, Image | what is running |
| Reset | resets the PC |

There is no power-off item in this menu yet. Shut the board down before
pulling the power, so the data partition is unmounted cleanly: the board's own
window (shown when no PC runs) has a Power off button, and `poweroff` on the
serial console does the same.

## The machines

The list comes from the profiles in `/usr/share/pc/machines` (shipped with the
image) and `/data/pc/machines` (yours). A profile is a few lines of shell
variables: the name the menu shows, the bitstream, the ROMs, and pc-run's
options. To change a shipped machine, copy its profile under the same name into
`pc/machines` on the data partition and edit it there: yours replaces the
image's. To add one, copy a profile under a new name.

Each machine keeps its own hard disk choice and, for the AT-class machines, its
own CMOS settings (`pc/cmos/`), so switching between them keeps each set up as
it was.

## Disk images

Images live in `pc/images` on the data partition: hard disks (raw images with
a partition table) and floppies (360K, 720K, 1.2M, 1.44M). To add some:

- with the board off, mount the card's data partition on your PC and copy
  them into `pc/images`;
- or with the board running and on your network, share an existing image from
  the menu and copy files onto it from another computer as
  `smb://kr260.local/NAME` (Linux, macOS) or `\\kr260\NAME` (Windows). An image
  the PC is using cannot be shared, and a shared one cannot be used: unshare it
  before the PC needs it.

`make disks` and `tools/dosimg` on the build PC make the images: FreeDOS from
free sources, MS-DOS and Windows from your own discs. A new, empty hard disk
image comes from `pc-disk new NAME MB` on the board's console for now.

CD-ROM images (ISO) are given in a machine's profile (`--cd` in its
pc-run options) for now.

## The network

With Ethernet connected, the board gets its address by DHCP, sets its clock
by NTP and answers as `kr260.local`. The PCI machines' NE2000 is bridged onto
the same network.

## When something goes wrong

The board has a serial console on the KR260's USB port (115200 baud, user
root, no password): `pc-machine` lists and switches machines, `pc-disk`
manages disk images, and `/var/log/pc-run.log` is the emulator's log. None of
that is needed for normal use.
