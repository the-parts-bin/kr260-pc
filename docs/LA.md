# The logic analyzer

The AT machines (286, 386, 486, the PCI board) carry a logic analyzer
(rtl/common/logic_analyzer.sv, wired up at the end of
machines/at/at_machine.sv): what a simulation run used to show, from the
running machine on the board in seconds, without a rebuild.

## What it captures

64 probes from one of four sets, chosen when it is armed:

| set | probes |
|-----|--------|
| `cpu` | the CPU's bus: address, data, status, byte enables, valid/ready, write, INTR, HLDA |
| `isa` | the device sub-cycles: port, the byte written or read, IOR/IOW; IRQ0-15; DACK0-7, DRQ1/2/5, HRQ, HLDA, INTR |
| `pc` | CS:EIP (z386, z486), the port of an I/O cycle |
| `dma` | the 8237s' address, the bytes to and from the device, MEMR#/MEMW#/EOP#, DACK0-7, DRQ1/2/5, HRQ, HLDA, IRQ5/6 |

The bit layouts are in at_machine.sv (`isa` holds the port and bytes of
the last I/O cycle between strobes, so memory cycles leave it alone). The
ring holds 16384 entries of the probes and the clocks since the entry
before; an entry is stored when the probes change (`every`: each clock).
A pause of 255 clocks or more costs one gap entry (its 32-bit clock
count), so time is always known and a quiet stretch costs nothing.

The storage filter (`only=QMASK`) stores only what equals MATCH where
QMASK has ones: `only=fff0` with a MATCH port of 22xh keeps only the
Sound Blaster's cycles, and seconds of them fit.

The trigger: the probes equal MATCH where MASK has ones (64-bit hex), or
at once (no MATCH/MASK), or by hand (`la force`). Then `post` entries more
(default 1000) and it stops; the rest of the ring is what came before. It
does not reset with the machine, so a capture can span a reset.

## Using it

On the board, through pc-run's control socket:

    pc-run --send "la arm isa 20090022c 200ffffff post=8000"
    pc-run --send "la status"        # ok done set=isa entries=16384 ...
    pc-run --send "la dump /tmp/x.la"

This trigger is an IOW (bit 33) to port 22Ch (bits 15:0) with the byte
90h (bits 23:16): the Sound Blaster DSP's high speed auto-init command.
Others:

    la arm isa 200000388 20000fffc only=fffc post=16000  # the FM chip (388h-38Bh) only, from its first write
    la arm cpu 60000000a0000 f0000ffff0000      # a memory write (status 6, bits 51:48) to A0000-AFFFF
    la arm isa 400000000000 400000000000        # IRQ12 high (bit 34 + 12)
    la arm pc                                   # at once: the last 16K places the CPU went

Then, on the host, `tools/la/ladecode.py x.la` prints the events, one a
line, with the time from the trigger in microseconds (`--mhz 71.59` for the
71.6 MHz machine, `--raw` every entry, `--edges` the DMA handshakes too,
`--from`/`--to` a window).

In simulation the AT testbench does the same through the same code
(sw/pc-run/la.cpp): `obj/atsb/Vat_machine --rom out/sbtest.bin --la "isa
20090022c 200ffffff post=3000" --la-dump sb.la`.

## How it is reached

Configuration through the load port's other space at 5000h-501Fh
(control, the probe set, POST, MATCH, MASK), the results through
MACH_PEEK (now 32 bits wide): 41h the status, 42h the trigger's entry,
4000h-FFFFh the entries. It takes 32 block RAMs.
