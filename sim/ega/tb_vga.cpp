// VGA CPU side (rtl/video/ega with VGA=1, docs/M3.md step 4): random
// register and memory operations on the RTL card and on a port of 86Box's
// VGA memory functions (vid_svga.c svga_write_common/svga_read_common and
// svga_decode_addr, the IBM VGA's paths only; GPL-2.0-or-later: Sarah
// Walker, Miran Grca), compared on every read and over all four planes after
// each batch. Then the registers read back, and the DAC's write and read
// sequences.
//
//   obj/vga/Vega [--seed N] [--batches N]

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <string>

#include "Vega.h"
#include "verilated.h"

// 86Box's VGA memory side (256K, no banking)
struct RefVga {
	uint8_t vram[4][65536] = {};
	uint8_t misc = 0, seq[5] = {}, gc[9] = {}, latch[4] = {};
	uint8_t seq_a = 0, gc_a = 0;

	void io_write(uint16_t port, uint8_t v)
	{
		switch (port) {
		case 0x3c2: misc = v; break;
		case 0x3c4: seq_a = v; break;
		case 0x3c5: if ((seq_a & 0x1f) < 5) seq[seq_a & 7] = v; break;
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
	uint32_t offset(uint32_t a) const
	{
		switch (gc[6] >> 2 & 3) {
		case 0: return a & 0xffff;
		case 1: return a - 0xa0000;
		case 2: return a - 0xb0000;
		default: return a - 0xb8000;
		}
	}
	bool chain4() const { return seq[4] & 8; }
	uint8_t fn(uint8_t d, uint8_t l, uint8_t m) const
	{
		switch (gc[3] & 0x18) {
		case 0x00: return (d & m) | (l & ~m);
		case 0x08: return (d | ~m) & l;
		case 0x10: return (d & m) | l;
		default: return (d & m) ^ l;
		}
	}
	void mem_write(uint32_t a, uint8_t v)
	{
		if (!mapped(a))
			return;
		uint32_t off = offset(a);
		int wm = seq[2] & 0xf;
		if (chain4()) {
			wm &= 1 << (off & 3);
			off &= ~3u;
		} else if (!(seq[4] & 4)) {
			wm &= 0x5 << (off & 1);
			off &= ~1u;
		}
		const int rot = gc[3] & 7;
		const uint8_t r = uint8_t((v >> rot) | (v << (8 - rot)));
		for (int p = 0; p < 4; p++) {
			if (!(wm >> p & 1))
				continue;
			const uint8_t sr = gc[0] >> p & 1 ? 0xff : 0;
			switch (gc[5] & 3) {
			case 0: vram[p][off] = fn(gc[1] >> p & 1 ? sr : r, latch[p], gc[8]); break;
			case 1: vram[p][off] = latch[p]; break;
			case 2: vram[p][off] = fn(v >> p & 1 ? 0xff : 0, latch[p], gc[8]); break;
			case 3: vram[p][off] = fn(sr, latch[p], gc[8] & r); break;
			}
		}
	}
	uint8_t mem_read(uint32_t a)
	{
		if (!mapped(a))
			return 0xff;
		uint32_t off = offset(a);
		for (int p = 0; p < 4; p++)
			latch[p] = vram[p][off];
		int plane = gc[4] & 3;
		if (chain4()) {
			plane = off & 3;
			off &= ~3u;
		} else if (gc[5] & 0x10) {
			plane = (plane & 2) | (off & 1);
			off &= ~1u;
		}
		if (gc[5] & 8) {
			uint8_t d = 0;
			for (int p = 0; p < 4; p++)
				d |= (latch[p] ^ (gc[2] >> p & 1 ? 0xff : 0)) & (gc[7] >> p & 1 ? 0xff : 0);
			return ~d;
		}
		return vram[plane][off];
	}
};

static Vega *top;

static void tick()
{
	top->clk = 0;
	top->eval();
	top->clk = 1;
	top->eval();
}

static void rtl_io_write(uint16_t port, uint8_t v)
{
	top->io_a = port;
	top->io_wdata = v;
	top->io_wr = 1;
	tick();
	top->io_wr = 0;
}

static int rtl_io_read(uint16_t port)
{
	top->io_a = port;
	top->io_rd = 1;
	tick();
	top->io_rd = 0;
	top->eval();
	int v = top->io_sel ? top->io_rdata : -1;
	tick();
	return v;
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

	RefVga *ref = new RefVga;
	int fails = 0;
	uint64_t reads = 0, writes = 0;
	auto io = [&](uint16_t port, uint8_t v) {
		rtl_io_write(port, v);
		ref->io_write(port, v);
	};

	// Memory: random configurations (chain 4, odd/even, all write and read
	// modes, all maps)
	for (int b = 0; b < batches && !fails; b++) {
		io(0x3c2, 0x03 | (rnd(2) << 5));
		io(0x3c4, 2); io(0x3c5, rnd(16));
		io(0x3c4, 4); io(0x3c5, rnd(16) & 0x0e);
		for (int r = 0; r < 9; r++) {
			io(0x3ce, r);
			io(0x3cf, r == 5 ? uint8_t(rnd(256) & 0x1b) : r == 6 ? uint8_t(rnd(16)) : uint8_t(rnd(256)));
		}
		for (int op = 0; op < 64 && !fails; op++) {
			uint32_t a = 0xa0000 + rnd(0x20000);
			if (rnd(4) == 0)
				a = (a & ~0x3fffu) | rnd(64);
			if (rnd(3)) {
				uint8_t v = rnd(256);
				rtl_mem_write(a, v);
				ref->mem_write(a, v);
				writes++;
			} else {
				int r = rtl_mem_read(a), e = ref->mem_read(a);
				reads++;
				if (r != e) {
					printf("batch %d: read %05x: rtl %02x 86box %02x (seq2 %02x seq4 %02x gc %02x %02x %02x %02x "
					       "%02x %02x %02x %02x %02x)\n",
					       b, a, r, e, ref->seq[2], ref->seq[4], ref->gc[0], ref->gc[1], ref->gc[2],
					       ref->gc[3], ref->gc[4], ref->gc[5], ref->gc[6], ref->gc[7], ref->gc[8]);
					fails++;
				}
			}
		}
		int diffs = 0;
		for (uint32_t off = 0; off < 65536 && diffs < 8; off++) {
			const uint32_t q = rtl_planes(off);
			for (int p = 0; p < 4; p++)
				if (uint8_t(q >> (p * 8)) != ref->vram[p][off] && diffs++ < 8) {
					printf("batch %d: plane %d %04x: rtl %02x 86box %02x\n", b, p, off,
					       uint8_t(q >> (p * 8)), ref->vram[p][off]);
					fails++;
				}
		}
	}

	// Registers read back
	int regfails = 0;
	auto expect = [&](const char *what, int got, int want) {
		if (got != want && regfails++ < 10)
			printf("%s: read %02x, wrote %02x\n", what, got, want);
	};
	io(0x3c2, 0x67);
	expect("misc (3cc)", rtl_io_read(0x3cc), 0x67);
	for (int r = 0; r < 5; r++) {
		uint8_t v = rnd(256);
		io(0x3c4, r);
		io(0x3c5, v);
		expect("sequencer", rtl_io_read(0x3c5), v);
	}
	for (int r = 0; r < 9; r++) {
		uint8_t v = rnd(256);
		io(0x3ce, r);
		io(0x3cf, v);
		expect("graphics controller", rtl_io_read(0x3cf), v);
	}
	io(0x3d4, 0x11);
	io(0x3d5, 0x00);                // unprotected
	for (int r = 0; r < 25; r++) {
		uint8_t v = r == 0x11 ? 0x0e : uint8_t(rnd(256));
		io(0x3d4, r);
		io(0x3d5, v);
		expect("crtc", rtl_io_read(0x3d5), v);
	}
	io(0x3d4, 0x11);
	io(0x3d5, 0x80);                // protected: 0-7 keep their values
	io(0x3d4, 0x00);
	int r0 = rtl_io_read(0x3d5);
	io(0x3d5, uint8_t(r0 ^ 0xff));
	expect("crtc 0 protected", rtl_io_read(0x3d5), r0);
	rtl_io_read(0x3da);             // flip-flop to address
	for (int r = 0; r < 0x15; r++) {
		uint8_t v = r < 16 ? uint8_t(rnd(64)) : uint8_t(rnd(256));
		rtl_io_write(0x3c0, r);
		rtl_io_write(0x3c0, v);
		rtl_io_write(0x3c0, r);
		expect("attribute (3c1)", rtl_io_read(0x3c1), v);
		rtl_io_read(0x3da);
	}

	// The DAC: 256 entries through 3C8/3C9, read through 3C7/3C9
	uint8_t pal[256][3];
	rtl_io_write(0x3c8, 0);
	for (int i = 0; i < 256; i++)
		for (int c = 0; c < 3; c++) {
			pal[i][c] = rnd(64);
			rtl_io_write(0x3c9, pal[i][c]);
		}
	expect("dac write index", rtl_io_read(0x3c8), 0);
	rtl_io_write(0x3c7, 0);
	expect("dac state", rtl_io_read(0x3c7), 3);
	for (int i = 0; i < 256; i++)
		for (int c = 0; c < 3; c++)
			expect("dac", rtl_io_read(0x3c9), pal[i][c]);
	rtl_io_write(0x3c6, 0x5a);
	expect("pel mask", rtl_io_read(0x3c6), 0x5a);
	fails += regfails;

	printf("%s: %llu writes, %llu reads, %d differences (seed %u)\n", fails ? "FAIL" : "PASS",
	       (unsigned long long)writes, (unsigned long long)reads, fails, seed);
	delete top;
	return fails ? 1 : 0;
}
