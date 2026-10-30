// The ET4000's display (rtl/video/ega, VGA=1 ET4000=1) in the Tseng BIOS's
// SVGA modes, with the register values it programs (from
// tools/dosimg/vgatest/etregs.asm on the board): fills video memory with a
// pattern and the DAC with a ramp, and checks every dot of the picture
// against the pattern: with the CPU idle, then while it reads and writes
// video memory (the same bytes back; the read and write segments apart, as
// a blit has them). Interlaced: the two fields told apart by where vsync
// falls in the line (as the capture does) and woven.
//
//   obj/etd/Vega [--mode 2e|30|30hi|38] [--writes N] [--out DIR]
//      N: a CPU access every N machine clocks (default 8; 0: none)

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <vector>

#include "Vega.h"
#include "verilated.h"

static Vega *top;

// The raster recorder, on every clock (those of the CPU's accesses too),
// without a gap: the dots outside blanking, lines from hsync; a field ends
// at vsync (the next one starts there), with whether that vsync fell
// mid-line (the next field is the odd one)
static const int FW = 1400, FH = 900;
struct Field {
	std::vector<uint32_t> px;
	bool next_odd = false;
};
static Field rec, done_field;
static bool rec_on, rec_started, field_done;
static bool hs_d, vs_d;
static int fx, fy, line_len = 1;

static void record()
{
	if (!rec_on || !top->ce)
		return;
	if (top->vs && !vs_d) {
		bool mid = fx > line_len / 4 && fx < line_len * 3 / 4;
		if (rec_started) {
			done_field = rec;
			done_field.next_odd = mid;
			field_done = true;
		}
		std::fill(rec.px.begin(), rec.px.end(), 0);
		rec_started = true;
		fy = 0;
	}
	if (top->hs && !hs_d) {
		if (fx > 0)
			line_len = fx;
		fx = 0;
		fy++;
	}
	if (rec_on && rec_started && fx < FW && fy < FH)
		rec.px[fy * FW + fx] = top->blank ? 0 : top->rgb;
	fx++;
	hs_d = top->hs;
	vs_d = top->vs;
}

static void tick()
{
	top->clk = 0;
	top->eval();
	top->clk = 1;
	top->eval();
	record();
}

static void io(uint16_t port, uint8_t v)
{
	top->io_a = port;
	top->io_wdata = v;
	top->io_wr = 1;
	tick();
	top->io_wr = 0;
	tick();
}

static uint8_t ior(uint16_t port)
{
	top->io_a = port;
	top->io_rd = 1;
	tick();
	tick();
	uint8_t v = top->io_rdata;
	top->io_rd = 0;
	tick();
	return v;
}

static void memw(uint32_t a, uint8_t v)
{
	top->mem_a = a;
	top->mem_wdata = v;
	top->eval();
	top->mem_wr = top->mem_sel;
	tick();
	top->mem_wr = 0;
}

// A read, held for a few clocks (as the bus does)
static uint8_t memr(uint32_t a)
{
	top->mem_a = a;
	top->eval();
	top->mem_rd = top->mem_sel;
	for (int i = 0; i < 4; i++)
		tick();
	uint8_t v = top->mem_rdata;
	top->mem_rd = 0;
	tick();
	return v;
}

// 3CDh: the write segment (bits 0-3), the read one (4-7)
static void seg(unsigned w, unsigned r) { io(0x3cd, uint8_t((w & 15) | (r & 15) << 4)); }

// The pattern at linear address a
static uint8_t pat(uint32_t a) { return uint8_t((a * 2654435761u) >> 13); }   // (no repeats)

struct Mode {
	const char *name;
	uint8_t misc, ts7;
	uint8_t crtc[25];
	uint8_t ext[8];                 // CRTC 30h-37h
	int w, h, pitch;                // dots, lines, bytes a line
	bool hicolor, interlaced;
};

static const Mode MODES[] = {
	{"2e", 0xe3, 0xfc,
	 {0x5f, 0x4f, 0x50, 0x82, 0x54, 0x80, 0x0b, 0x3e, 0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0xea, 0x8c, 0xdf, 0x50, 0x60, 0xe7, 0x04, 0xab, 0xff},
	 {0x00, 0x00, 0x28, 0x00, 0x08, 0x00, 0x43, 0x1f}, 640, 480, 640, false, false},
	{"30", 0xe3, 0xfc,
	 {0x7f, 0x63, 0x64, 0x02, 0x6a, 0x1d, 0x77, 0xf0, 0x00, 0x60, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0x5d, 0x8f, 0x57, 0x64, 0x60, 0x5b, 0x74, 0xab, 0xff},
	 {0x00, 0x00, 0x28, 0x00, 0x0a, 0x00, 0x43, 0x1f}, 800, 600, 800, false, false},
	// (as Windows 95's ET4000 driver left it, read on the board: a 1024-byte
	// pitch, hsync start 00h)
	{"30w", 0xe3, 0xfc,
	 {0x7f, 0x63, 0x64, 0x02, 0x00, 0x1d, 0x77, 0xf0, 0x00, 0x60, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0x5d, 0x8f, 0x57, 0x80, 0x60, 0x5b, 0x74, 0xab, 0xff},
	 {0x00, 0x00, 0x28, 0x00, 0x0a, 0x00, 0x43, 0x1f}, 800, 600, 1024, false, false},
	{"30hi", 0xe3, 0xbc,
	 {0xff, 0xc7, 0xc9, 0x81, 0xd1, 0x11, 0x77, 0xf0, 0x00, 0x60, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0x5d, 0x8f, 0x57, 0xc8, 0x60, 0x5b, 0x74, 0xab, 0xff},
	 {0x00, 0x00, 0x28, 0x00, 0x0a, 0x00, 0x43, 0x1f}, 800, 600, 1600, true, false},
	{"38", 0x27, 0xfc,
	 {0x99, 0x7f, 0x7f, 0x1d, 0x83, 0x17, 0x2f, 0xf5, 0x00, 0x60, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0x08, 0x80, 0xff, 0x80, 0x60, 0xff, 0x30, 0xab, 0xff},
	 {0x00, 0x00, 0x28, 0x00, 0x0a, 0x80, 0x43, 0x1f}, 1024, 768, 1024, false, true},
};

// The DAC ramp: index i's 6-bit components, and as the card outputs them
static uint8_t dac_c(int i, int c) { return c == 0 ? i >> 2 : c == 1 ? (i * 5) & 63 : (i * 11) & 63; }
static uint32_t dac_rgb(int i)
{
	uint32_t v = 0;
	for (int c = 0; c < 3; c++) {
		uint8_t e = dac_c(i, c);
		v = v << 8 | uint32_t(e << 2 | e >> 4);
	}
	return v;
}
// 15-bit High Color: 5:5:5, each to 8 bits
static uint32_t hc_rgb(uint16_t p)
{
	uint32_t r = p >> 10 & 31, g = p >> 5 & 31, b = p & 31;
	return (r << 3 | r >> 2) << 16 | (g << 3 | g >> 2) << 8 | (b << 3 | b >> 2);
}

static uint32_t expect(const Mode &m, int x, int y)
{
	uint32_t a = uint32_t(y) * m.pitch + (m.hicolor ? 2 * x : x);
	if (m.hicolor)
		return hc_rgb(uint16_t(pat(a) | pat(a + 1) << 8));
	return dac_rgb(pat(a));
}

// The next field (from a vsync to the next), with a CPU access every
// `every` clocks meanwhile: a write of the pattern's byte back, or a read,
// at random addresses (segments apart)
static Field grab(const Mode &m, int every, std::mt19937 &rng)
{
	if (!rec_on) {
		// the recorder starts; its first field is partial (settle on it)
		rec.px.assign(FW * FH, 0);
		rec_on = true;
		rec_started = false;
		hs_d = top->hs;
		vs_d = top->vs;
		fx = 0;
		fy = 0;
	}
	field_done = false;
	int phase = 0;
	const uint32_t bytes = uint32_t(m.pitch) * m.h;
	// (anywhere in the 1 MB: off the screen, where Windows keeps its
	// bitmaps, junk, which must not show)
	std::uniform_int_distribution<uint32_t> addr(0, (1u << 20) - 1);
	for (uint64_t c = 0; c < 10000000 && !field_done; c++) {
		if (every && ++phase >= every) {
			phase = 0;
			uint32_t w = addr(rng), r = addr(rng);
			seg(w >> 16, r >> 16);
			unsigned op = rng() % 8;
			if (op == 0) {
				// chain 4 off and on again, as a driver's unchained
				// fill does (the CPU's mapping only: the display must
				// not change)
				io(0x3c4, 4);
				io(0x3c5, 0x06);
				for (int k = 0; k < 40; k++)
					tick();
				io(0x3c5, 0x0e);
			} else if (op & 1)
				memw(0xa0000 + (w & 0xffff), w < bytes ? pat(w) : uint8_t(rng()));
			else
				memr(0xa0000 + (r & 0xffff));
		} else
			tick();
	}
	if (!field_done) {
		fprintf(stderr, "no field\n");
		exit(1);
	}
	return done_field;
}

// A frame's picture (interlaced: two fields woven): the dots against the
// pattern, from the first unblanked dot on
static long check(const Mode &m, const std::vector<const Field *> &fields, std::vector<uint32_t> &pic)
{
	pic.assign(size_t(m.w) * m.h, 0);
	long bad = 0;
	for (size_t k = 0; k < fields.size(); k++) {
		const Field *f = fields[k];
		const int odd = int(k);
		int y0 = -1, x0 = FW;
		for (int y = 0; y < FH && y0 < 0; y++)
			for (int x = 0; x < FW; x++)
				if (f->px[y * FW + x]) {
					y0 = y;
					break;
				}
		for (int y = 0; y < FH; y++)
			for (int x = 0; x < FW; x++)
				if (f->px[y * FW + x] && x < x0)
					x0 = x;
		if (y0 < 0)
			return long(m.w) * m.h;
		const int lines = fields.size() > 1 ? m.h / 2 : m.h;
		for (int y = 0; y < lines; y++)
			for (int x = 0; x < m.w; x++) {
				int py = fields.size() > 1 ? 2 * y + odd : y;
				uint32_t got = (y0 + y < FH && x0 + x < FW) ? f->px[(y0 + y) * FW + x0 + x] : 0;
				pic[size_t(py) * m.w + x] = got;
				bad += got != expect(m, x, py);
			}
	}
	return bad;
}

static void write_ppm(const std::string &path, const std::vector<uint32_t> &px, int w, int h)
{
	FILE *o = fopen(path.c_str(), "wb");
	if (!o)
		return;
	fprintf(o, "P6\n%d %d\n255\n", w, h);
	for (uint32_t p : px) {
		uint8_t b[3] = {uint8_t(p >> 16), uint8_t(p >> 8), uint8_t(p)};
		fwrite(b, 1, 3, o);
	}
	fclose(o);
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	int every = 8;
	std::string out = ".", mname = "30";
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--writes") && i + 1 < argc)
			every = atoi(argv[++i]);
		else if (!strcmp(argv[i], "--mode") && i + 1 < argc)
			mname = argv[++i];
		else if (!strcmp(argv[i], "--out") && i + 1 < argc)
			out = argv[++i];
	}
	const Mode *mp = nullptr;
	for (const Mode &m : MODES)
		if (mname == m.name)
			mp = &m;
	if (!mp) {
		fprintf(stderr, "mode: 2e, 30, 30hi or 38\n");
		return 2;
	}
	const Mode &m = *mp;

	top = new Vega;
	top->rst = 1;
	for (int i = 0; i < 10; i++)
		tick();
	top->rst = 0;
	tick();

	// MISC first (colour: 3Dx), the KEY, then the BIOS's values
	io(0x3c2, m.misc);
	io(0x3bf, 0x03);
	io(0x3d8, 0xa0);
	static const uint8_t ts[5] = {0x03, 0x01, 0x0f, 0x00, 0x0e};
	for (int i = 0; i < 5; i++) {
		io(0x3c4, i);
		io(0x3c5, ts[i]);
	}
	io(0x3c4, 6);
	io(0x3c5, 0x00);
	io(0x3c4, 7);
	io(0x3c5, m.ts7);
	io(0x3d4, 0x11);
	io(0x3d5, 0x00);                // unprotect 0-7
	for (int i = 0; i < 25; i++) {
		io(0x3d4, i);
		io(0x3d5, m.crtc[i]);
	}
	for (int i = 0; i < 8; i++) {
		io(0x3d4, 0x30 + i);
		io(0x3d5, m.ext[i]);
	}
	static const uint8_t gcv[9] = {0x00, 0x00, 0x00, 0x00, 0x00, 0x40, 0x05, 0x0f, 0xff};
	for (int i = 0; i < 9; i++) {
		io(0x3ce, i);
		io(0x3cf, gcv[i]);
	}
	ior(0x3da);
	for (int i = 0; i < 16; i++) {
		io(0x3c0, i);
		io(0x3c0, i);
	}
	static const uint8_t atc[5] = {0x01, 0x00, 0x0f, 0x00, 0x00};
	for (int i = 0; i < 5; i++) {
		io(0x3c0, 0x10 + i);
		io(0x3c0, atc[i]);
	}
	io(0x3c0, 0x16);
	io(0x3c0, 0x00);
	io(0x3c0, 0x20);                // the palette to the display
	io(0x3c8, 0);
	for (int i = 0; i < 256; i++)
		for (int c = 0; c < 3; c++)
			io(0x3c9, dac_c(i, c));
	if (m.hicolor) {
		// The Sierra's command register: four reads of 3C6h, then it
		ior(0x3c8);
		for (int i = 0; i < 4; i++)
			ior(0x3c6);
		io(0x3c6, 0xa0);
	}

	// The pattern, through the write segment
	unsigned cur = 99;
	const uint32_t bytes = uint32_t(m.pitch) * m.h;
	for (uint32_t a = 0; a < bytes; a++) {
		if (a >> 16 != cur) {
			cur = a >> 16;
			seg(cur, 0);
		}
		memw(0xa0000 + (a & 0xffff), pat(a));
	}

	std::mt19937 rng(1);
	int fail = 0;
	for (int pass = 0; pass < 2; pass++) {
		const int ev = pass ? every : 0;
		if (pass && !every)
			break;
		grab(m, ev, rng);               // settle
		for (int n = 0; n < 2; n++) {
			Field a = grab(m, ev, rng), b;
			std::vector<const Field *> fl{&a};
			if (m.interlaced) {
				// the even field follows a vsync at a line's start
				if (!a.next_odd) {
					a = grab(m, ev, rng);
				}
				b = grab(m, ev, rng);
				fl = {&a, &b};
			}
			std::vector<uint32_t> pic;
			long bad = check(m, fl, pic);
			printf("mode %s, %s: %ld of %d dots wrong\n", m.name,
			       ev ? ("a CPU access every " + std::to_string(ev) + " clocks").c_str() : "CPU idle",
			       bad, m.w * m.h);
			if (bad) {
				fail = 1;
				write_ppm(out + "/et_" + m.name + (ev ? "_busy" : "_idle") + ".ppm", pic, m.w, m.h);
			}
		}
	}
	printf("%s\n", fail ? "FAIL" : "PASS");
	delete top;
	return fail;
}
