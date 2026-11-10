# Bus-master IDE DMA on the PCI board (design, not built)

The PCI board's disks and CD-ROM run by PIO today: every 16-bit word of a sector
is an I/O read or write by the CPU through the IDE data port. Windows 98's own
PIIX driver moves them by DMA once the controller and the drive say they can.
This note is the plan for that: the PIIX3's bus-master function in the PL, the
drive side in pc-run, and the tests.

## Why

Installing the Indeo codec from the CD (2026-11-08, logic analyser): 15,600
reads of port 170h in 60 ms, about 40 clocks each, and a kernel loop at
C02405xx holding half the CPU. A 4 KiB block by PIO is 2,048 port reads: about
82,000 clocks, 0.8 ms of CPU at 100.2 MHz. By DMA the CPU sets up a table and
gets one interrupt; the copy costs it only memory cycles it shares. Every disk
read in Windows (program loads, the swap file, installs) pays the same today.

## What software expects

**The PIIX3's IDE function** (82371SB datasheet, PCI 0:7.1, 8086:7010). Class
010180h already says "bus master capable" and BMIBA (20h, BAR4) is stored, but
nothing decodes it. Sixteen I/O ports at BMIBA, eight per channel:

| Offset | Register | Bits |
|---|---|---|
| +0 | BMICOM, command | 0 start/stop, 3 direction (1: the drive writes memory) |
| +2 | BMISTA, status | 0 active (read only), 1 error (write 1 clears), 2 interrupt (write 1 clears), 5-6 drive 0/1 DMA capable (storage) |
| +4 | BMIDTP, PRD table pointer | 31:2, the table dword aligned, in memory |

The command register's bus-master enable (04h bit 2) gates the engine.

**The PRD table**: 8-byte entries in memory: a physical buffer address (bit 0
zero), a byte count (bits 15:1, 0 means 64 KiB), and EOT in bit 31 of the
second dword. A buffer may not cross a 64 KiB boundary.

**The drive**: IDENTIFY DEVICE word 49 bit 8 (DMA), word 53 bit 1 (words 64-70
valid), word 63 multiword DMA modes (bit 2: mode 2 supported, bits 10:8 the
selected one), and SET FEATURES 03h (transfer mode, subcommand 2xh) accepted.
The PIIX3 has no Ultra DMA, so word 88 stays 0. Commands READ DMA (C8h) and
WRITE DMA (CAh); for ATAPI, IDENTIFY PACKET DEVICE word 49 bit 8 and PACKET
with FEATURES bit 0 (DMA), the byte count registers then ignored.

**Windows 98**: ESDI_506.PDR uses DMA when the controller is a known PIIX and
the drive reports a multiword DMA mode; the "DMA" box in the disk's Device
Manager page turns it on (off by default for some drives). Errors (a bus-master
error bit, a timeout) make it fall back to PIO for that drive.

## Design

### The engine: `rtl/storage/ide_bm.sv`, one per channel

- **Registers** at BMIBA+0..7 (channel 0) and +8..15 (channel 1), decoded by
  the PCI board's I/O map when the IDE function's I/O space and bus-master
  bits are on.
- **States**: idle; fetch a PRD (two dwords from memory); move; next PRD or
  done. Start with BMICOM bit 0. It stops at EOT with the drive's interrupt,
  or when software clears start (BMISTA active clears).
- **Data**: the drive's buffer is the disk mailbox's 4 KiB block RAM
  (rtl/io/blk_mailbox.sv). Its machine port is byte-wide; at a byte a clock
  that is 100 MB/s, more than the IDE bus ever had, so no wider port is needed
  at first. The engine owns the port while a DMA phase runs; ide_chan's PIO
  path does not touch it then.
- **Memory**: the machine's DDR line port (c_ddr_*: 16-byte lines with byte
  enables), which the CPU's bus cycles and the 8237 share today, the 8237
  taking it with HOLD/HLDA. The engine takes the bus the same way, a line at
  a time (a PCI bus master's grant), so the CPU waits at most one line's
  access. Writes gather 16 bytes, or less at a PRD's ends, into one line
  write with its byte enables; reads fetch a line and hand it out byte by
  byte. Base memory (below 640 KB, UltraRAM) would go through the
  8237's way into the RAM port, a word at a time; Windows' buffers are almost
  always above 1 MB, so this can come second.
- **Coherence**: each line written is snooped into z486's caches through the
  snoop port the 8237 already uses (snoop_addr/snoop_valid: one address a
  clock; the I-cache invalidates the line, the D-cache conservatively the
  whole set). z486's caches are
  write-through and stores drain in order, so a DMA read after the CPU's
  writes must first wait for the store queue to drain (stores_drained, as the
  direct I/O path does).
- **Interrupts**: BMISTA bit 2 follows the drive's INTRQ edge; IRQ14/15 as now.

### The drive side: `ide_chan.sv` and pc-run's IdeService

The command protocol stays: a command goes to Linux as an event, and Linux
answers with a phase (data in, data out, done) and fills or drains the 4 KiB
buffer. One new response bit, **DMA** (m_resp bit 53): the phase's bytes go to
or come from the engine, not through DRQ and the data port. When the engine has
moved them, ide_chan sends IN or OUT exactly as after the CPU's last PIO read or
write, and Linux carries on with the next block or ends the command. The
interrupt comes only at the end of the command (a DMA command has no per-block
interrupts).

pc-run: IDENTIFY words 49, 53 and 63 for the disk and the CD; SET FEATURES 03h
keeps the mode; READ DMA and WRITE DMA as READ and WRITE SECTORS with the DMA
bit; ATAPI PACKET with FEATURES bit 0 the same with the DMA bit on each data
phase. Linux needs no access to guest memory: the engine does all of that.

### What it does not change

The 1 ms polling fallback and the mailbox's round trip per 4 KiB block stay
(each block waits for Linux). That limits throughput, not CPU time; if it
matters later, a larger buffer (8 sectors now) is the lever.

## Tests

1. **Simulation**, `make -C sim` with a new IDE DMA program: the PRD walk (one
   entry, several, a 64 KiB count, an odd buffer end), data into DDR and back,
   the snoop (a cached line read after DMA has the new bytes), start/stop and
   the status bits, a PRD table shorter than the transfer (error).
2. **DOS**: a test program (tools/dosimg) that programs the PIIX3 directly,
   reads sectors by DMA and by PIO, and compares; then the same for the CD.
3. **Windows 98**: the DMA box on, the disk and CD in Device Manager without
   errors, a large file copy and the Indeo install timed against PIO, and the
   logic analyser's samples (port 170h gone from them).

## Effort and risks

About three to five working days: the engine and its port arbitration, the
ide_chan phase, pc-run, the simulation test, then board time. Risks: the bus
hand-over (HOLD/HLDA per line: the CPU must not starve, and a long PRD must not
hold it off for a whole block); snoop bandwidth (one line a clock is enough);
and Windows' fallback to PIO hiding a bug (check Device Manager after a run,
and log bus-master errors in pc-run).
