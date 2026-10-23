// EGA CPU side (rtl/video/ega, docs/M3.md step 1): random register and
// memory operations on the RTL card and on two references, compared on
// every read and over all four planes after each batch:
//
// - MartyPC's EGA (the golden model, through sim/marty), in the
//   configurations it gets right: no chain odd/even (it keeps A0 where the
//   card replaces it), the graphics controller's and the sequencer's
//   odd/even bits alike, extended memory on, no B0000 map;
// - a port of 86Box's EGA memory functions (vid_ega.c ega_write/ega_read
//   and ega_remap_cpu_addr, GPL-2.0-or-later: Sarah Walker, Miran Grca),
//   which has the card's CPU address mapping, in all configurations.
//
//   obj/ega/Vtb_ega [--seed N] [--batches N]

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>

#include "Vega.h"
#include "verilated.h"

extern "C" {
struct EGACard;
EGACard *marty_ega_new();
void marty_ega_free(EGACard *);
void marty_ega_io_write(EGACard *, uint16_t port, uint8_t data);
uint8_t marty_ega_io_read(EGACard *, uint16_t port);
void marty_ega_mem_write(EGACard *, uint32_t address, uint8_t data);
uint8_t marty_ega_mem_read(EGACard *, uint32_t address);
uint8_t marty_ega_plane(const EGACard *, uint32_t plane, uint32_t offset);
}

// 86Box's EGA memory side (256K card)
struct Ref86 {
	uint8_t vram[4][65536] = {};
	uint8_t misc = 0, seq[5] = {}, gc[9] = {}, latch[4] = {};
	uint8_t seq_a = 0, gc_a = 0;

	void io_write(uint16_t port, uint8_t v)
	{
		switch (port) {
		case 0x3c2: misc = v; break;
		case 0x3c4: seq_a = v; break;
		case 0x3c5: if ((seq_a & 0xf) < 5) seq[seq_a & 0xf] = v; break;
		case 0x3ce: gc_a = v; break;
		case 0x3cf: if ((gc_a & 0xf) < 9) gc[gc_a & 0xf] = v; break;
		}
	}
	bool mapped(uint32_t a) const
	{
		if (!(misc & 2))
			return false;
		switch (gc[6] >> 2 & 3) {
		case 0: return a >= 0xa0000 && a < 0xc0000;
		case 1: return a >= 0xa0000 && a < 0xb0000;
		case 2: return a >= 0xb0000 && a < 0xb8000;
		default: return a >= 0xb8000 && a < 0xc0000;
		}
	}
	uint32_t remap(uint32_t in) const
	{
		uint32_t a = in;
		int a0mux = gc[6] & 2 ? 2 : 0;
		switch (gc[6] >> 2 & 3) {
		case 0: a &= 0xffff; a0mux |= 4; break;
		case 1: a &= 0xffff; break;
		default: a &= 0x7fff; break;
		}
		if (a0mux == 2)
			a = (a & ~1u) | (~misc >> 5 & 1);
		else if (a0mux == 6)
			a = (a & ~1u) | (in >> 16 & 1);
		if (!(seq[4] & 2))
			a &= 0x3fff;
		return a;
	}
	uint8_t fn(uint8_t d, uint8_t l) const
	{
		const uint8_t m = gc[8];
		switch (gc[3] & 0x18) {
		case 0x00: return (d & m) | (l & ~m);
		case 0x08: return (d | ~m) & l;
		case 0x10: return (d & m) | l;
		default: return (d & m) ^ l;
		}
	}
	void mem_write(uint32_t in, uint8_t v)
	{
		if (!mapped(in))
			return;
		int wm = seq[2] & 0xf;
		if (!(seq[4] & 4))
			wm &= 0x5 << (in & 1);
		const uint32_t a = remap(in);
		const int rot = gc[3] & 7;
		const uint8_t r = uint8_t((v >> rot) | (v << (8 - rot)));
		for (int p = 0; p < 4; p++) {
			if (!(wm >> p & 1))
				continue;
			switch (gc[5] & 3) {
			case 0: vram[p][a] = fn(gc[1] >> p & 1 ? (gc[0] >> p & 1 ? 0xff : 0) : r, latch[p]); break;
			case 1: vram[p][a] = latch[p]; break;
			case 2: vram[p][a] = fn(v >> p & 1 ? 0xff : 0, latch[p]); break;
			}
		}
	}
	uint8_t mem_read(uint32_t in)
	{
		if (!mapped(in))
			return 0xff;
		int plane = gc[4] & 3;
		if (gc[5] & 0x10)
			plane = (plane & 2) | (in & 1);
		const uint32_t a = remap(in);
		for (int p = 0; p < 4; p++)
			latch[p] = vram[p][a];
		if (gc[5] & 8) {
			uint8_t d = 0;
			for (int p = 0; p < 4; p++)
				d |= (latch[p] ^ (gc[2] >> p & 1 ? 0xff : 0)) & (gc[7] >> p & 1 ? 0xff : 0);
			return ~d;
		}
		return latch[plane];
	}
};

static Vega *top;
static uint64_t cycles;

static void tick()
{
	top->clk = 0;
	top->eval();
	top->clk = 1;
	top->eval();
	cycles++;
}

static void rtl_io_write(uint16_t port, uint8_t v)
{
	top->io_a = port;
	top->io_wdata = v;
	top->io_wr = 1;
	tick();
	top->io_wr = 0;
}

static void rtl_mem_write(uint32_t a, uint8_t v)
{
	top->mem_a = a;
	top->mem_wdata = v;
	top->eval();
	top->mem_wr = top->mem_sel;
	tick();
	top->mem_wr = 0;
}

static int rtl_mem_read(uint32_t a)
{
	top->mem_a = a;
	top->eval();
	if (!top->mem_sel)
		return 0xff;
	top->mem_rd = 1;
	tick();
	top->mem_rd = 0;
	tick();
	tick();
	return top->mem_rdata;
}

// The four planes at off, through the test port
static uint32_t rtl_planes(uint32_t off)
{
	top->test_en = 1;
	top->test_a = off;
	tick();
	top->test_en = 0;
	return top->test_q;
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	uint32_t seed = 1;
	int batches = 200;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "--seed" && i + 1 < argc)
			seed = strtoul(argv[++i], nullptr, 0);
		else if (a == "--batches" && i + 1 < argc)
			batches = atoi(argv[++i]);
	}
	std::mt19937 rng(seed);
	auto rnd = [&](uint32_t n) { return uint32_t(rng() % n); };

	top = new Vega;
	top->rst = 1;
	tick();
	tick();
	top->rst = 0;
	tick();

	EGACard *marty = marty_ega_new();
	Ref86 *ref = new Ref86;
	int fails = 0;
	uint64_t reads = 0, writes = 0;

	for (int phase = 0; phase < 2 && !fails; phase++) {
		// Phase 0: the three together, in MartyPC's configurations;
		// phase 1: everything, against 86Box's mapping only
		const bool with_marty = phase == 0;
		for (int b = 0; b < batches && !fails; b++) {
			auto io = [&](uint16_t port, uint8_t v) {
				rtl_io_write(port, v);
				ref->io_write(port, v);
				if (with_marty)
					marty_ega_io_write(marty, port, v);
			};
			// A configuration
			uint8_t misc = 0x03 | (rnd(2) << 5);
			uint8_t seq4 = rnd(8) & 6, gc5 = rnd(256) & 0x1b, gc6 = rnd(16) & 0xf;
			if (rnd(4) == 0)
				gc5 = (gc5 & 0x0f) | 0x03;      // write mode 3: no write
			if (with_marty) {
				seq4 |= 2;                      // extended memory
				gc6 &= ~2;                      // no chain odd/even
				if ((gc6 >> 2 & 3) == 2)
					gc6 |= 4;               // not B0000
				// the same odd/even for writes and reads
				if (gc5 & 0x10)
					seq4 &= ~4;
				else
					seq4 |= 4;
			}
			io(0x3c2, misc);
			io(0x3c4, 2); io(0x3c5, rnd(16));
			io(0x3c4, 4); io(0x3c5, seq4);
			for (int r = 0; r < 9; r++) {
				uint8_t v = r == 5 ? gc5 : r == 6 ? gc6 : uint8_t(rnd(256));
				io(0x3ce, r);
				io(0x3cf, v);
			}
			// Memory operations in this configuration
			for (int op = 0; op < 64 && !fails; op++) {
				uint32_t a = 0xa0000 + rnd(0x20000);
				if (rnd(4) == 0)
					a = (a & ~0x3fffu) | rnd(64);   // some reuse
				if (rnd(3)) {
					uint8_t v = rnd(256);
					rtl_mem_write(a, v);
					ref->mem_write(a, v);
					if (with_marty && ref->mapped(a))
						marty_ega_mem_write(marty, a, v);
					writes++;
				} else {
					int r = rtl_mem_read(a), e = ref->mem_read(a);
					int m = with_marty && ref->mapped(a) ? marty_ega_mem_read(marty, a) : e;
					reads++;
					if (r != e || m != e) {
						printf("batch %d phase %d: read %05x: rtl %02x 86box %02x marty %02x "
						       "(misc %02x seq4 %02x gc %02x %02x %02x %02x %02x %02x %02x %02x %02x)\n",
						       b, phase, a, r, e, m, misc, ref->seq[4], ref->gc[0], ref->gc[1],
						       ref->gc[2], ref->gc[3], ref->gc[4], ref->gc[5], ref->gc[6], ref->gc[7],
						       ref->gc[8]);
						fails++;
					}
				}
			}
			// All four planes
			int diffs = 0;
			for (uint32_t off = 0; off < 65536 && diffs < 8; off++) {
				const uint32_t q = rtl_planes(off);
				for (int p = 0; p < 4; p++) {
					uint8_t r = uint8_t(q >> (p * 8)), e = ref->vram[p][off];
					uint8_t m = with_marty ? marty_ega_plane(marty, p, off) : e;
					if (r != e || m != e) {
						if (diffs++ < 8)
							printf("batch %d phase %d: plane %d %04x: rtl %02x 86box %02x marty %02x\n",
							       b, phase, p, off, r, e, m);
						fails++;
					}
				}
			}
		}
	}
	printf("%s: %llu writes, %llu reads, %d differences (seed %u)\n", fails ? "FAIL" : "PASS",
	       (unsigned long long)writes, (unsigned long long)reads, fails, seed);
	marty_ega_free(marty);
	delete top;
	return fails ? 1 : 0;
}
