// EGA display (rtl/video/ega, docs/M3.md step 2): a mode programmed and
// filled through the CPU path on the RTL card and on MartyPC's EGA, then
// both pictures: ours captured from the raster (from vsync, lines from
// hsync), MartyPC's from its frame buffer. Both are written as PPM images
// and compared over their non-black area, wherever each puts it.
//
// The register values are the standard modes' (the IBM EGA BIOS's are
// user-supplied ROM; these are the same geometry).
//
//   obj/egad/Vega --mode 10|3 --font cga8x8.bin --out DIR

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "Vega.h"
#include "verilated.h"

extern "C" {
struct EGACard;
EGACard *marty_ega_new();
void marty_ega_free(EGACard *);
void marty_ega_io_write(EGACard *, uint16_t port, uint8_t data);
void marty_ega_mem_write(EGACard *, uint32_t address, uint8_t data);
void marty_ega_run(EGACard *, double us);
const uint8_t *marty_ega_frame(const EGACard *, uint32_t *w, uint32_t *h, uint32_t *stride);
}

static const double CLK_HZ = 57272727.0;

struct Mode {
	uint8_t misc, seq[5], crtc[25], gc[9], ac[20];
};

static const Mode MODE10 = {
	0xa7,
	{ 0x03, 0x01, 0x0f, 0x00, 0x06 },
	{ 0x5b, 0x4f, 0x53, 0x37, 0x52, 0x00, 0x6c, 0x1f, 0x00, 0x00, 0x00, 0x0f, 0x00, 0x00, 0x00,
	  0x00, 0x5e, 0x2b, 0x5d, 0x28, 0x0f, 0x5f, 0x0a, 0xe3, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x0f, 0xff },
	{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07, 0x38, 0x39, 0x3a, 0x3b, 0x3c, 0x3d, 0x3e, 0x3f,
	  0x01, 0x00, 0x0f, 0x00 },
};

static const Mode MODE3 = {
	0xa7,
	{ 0x03, 0x01, 0x03, 0x00, 0x03 },
	{ 0x5b, 0x4f, 0x53, 0x37, 0x51, 0x5b, 0x6c, 0x1f, 0x00, 0x0d, 0x0b, 0x0c, 0x00, 0x00, 0x00,
	  0x00, 0x5e, 0x2b, 0x5d, 0x28, 0x0f, 0x5e, 0x0a, 0xa3, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x0e, 0x00, 0xff },
	{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07, 0x38, 0x39, 0x3a, 0x3b, 0x3c, 0x3d, 0x3e, 0x3f,
	  0x08, 0x00, 0x0f, 0x00 },
};

static const Mode MODED = {
	0x23,
	{ 0x03, 0x0b, 0x0f, 0x00, 0x06 },
	{ 0x37, 0x27, 0x2d, 0x37, 0x31, 0x15, 0x04, 0x11, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0xe1, 0x24, 0xc7, 0x14, 0x00, 0xe0, 0xf0, 0xe3, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x0f, 0xff },
	{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
	  0x01, 0x00, 0x0f, 0x00 },
};

static const Mode MODE4 = {
	0x23,
	{ 0x03, 0x0b, 0x03, 0x00, 0x02 },
	{ 0x37, 0x27, 0x2d, 0x37, 0x30, 0x14, 0x04, 0x11, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0xe1, 0x24, 0xc7, 0x14, 0x00, 0xe0, 0xf0, 0xa2, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x30, 0x0f, 0x00, 0xff },
	{ 0x00, 0x13, 0x15, 0x17, 0x02, 0x04, 0x06, 0x07, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
	  0x01, 0x00, 0x03, 0x00 },
};

static Vega *top;
static EGACard *marty;
static uint32_t ph16;

static void tick()
{
	static uint32_t n;
	top->dce14 = (n & 3) == 0;
	const uint64_t acc = uint64_t(ph16) + uint32_t(16257000.0 / CLK_HZ * 4294967296.0);
	top->dce16 = acc >> 32;
	ph16 = uint32_t(acc);
	n++;
	top->clk = 0;
	top->eval();
	top->clk = 1;
	top->eval();
}

static void io(uint16_t port, uint8_t v)
{
	top->io_a = port;
	top->io_wdata = v;
	top->io_wr = 1;
	tick();
	top->io_wr = 0;
	marty_ega_io_write(marty, port, v);
}

static void memw(uint32_t a, uint8_t v)
{
	top->mem_a = a;
	top->mem_wdata = v;
	top->eval();
	top->mem_wr = top->mem_sel;
	tick();
	top->mem_wr = 0;
	marty_ega_mem_write(marty, a, v);
}

static void set_mode(const Mode &m)
{
	io(0x3c2, m.misc);
	for (int i = 0; i < 5; i++) {
		io(0x3c4, i);
		io(0x3c5, m.seq[i]);
	}
	for (int i = 0; i < 25; i++) {
		io(0x3d4, i);
		io(0x3d5, m.crtc[i]);
	}
	for (int i = 0; i < 9; i++) {
		io(0x3ce, i);
		io(0x3cf, m.gc[i]);
	}
	for (int i = 0; i < 20; i++) {
		io(0x3c0, i);
		io(0x3c0, m.ac[i]);
	}
	io(0x3c0, 0x20);        // the palette to the display
}

static void gc(int r, uint8_t v)
{
	io(0x3ce, r);
	io(0x3cf, v);
}

static void sq(int r, uint8_t v)
{
	io(0x3c4, r);
	io(0x3c5, v);
}

static void write_ppm(const std::string &path, const std::vector<uint32_t> &px, int w, int h)
{
	FILE *f = fopen(path.c_str(), "wb");
	if (!f)
		return;
	fprintf(f, "P6\n%d %d\n255\n", w, h);
	for (uint32_t c : px) {
		const uint8_t b[3] = { uint8_t(c >> 16), uint8_t(c >> 8), uint8_t(c) };
		fwrite(b, 1, 3, f);
	}
	fclose(f);
}

// The non-black bounding box
struct Box {
	int x0, y0, x1, y1;
};
static Box bbox(const std::vector<uint32_t> &px, int w, int h)
{
	Box b = { w, h, -1, -1 };
	for (int y = 0; y < h; y++)
		for (int x = 0; x < w; x++)
			if (px[y * w + x]) {
				b.x0 = std::min(b.x0, x);
				b.y0 = std::min(b.y0, y);
				b.x1 = std::max(b.x1, x);
				b.y1 = std::max(b.y1, y);
			}
	return b;
}

static uint32_t six_to_rgb(uint8_t c)
{
	auto lv = [](int hi, int lo) { return (hi ? 0xaa : 0) + (lo ? 0x55 : 0); };
	return uint32_t(lv(c >> 2 & 1, c >> 5 & 1)) << 16 | uint32_t(lv(c >> 1 & 1, c >> 4 & 1)) << 8 |
	       uint32_t(lv(c & 1, c >> 3 & 1));
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::string mode = "10", font, out = ".";
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "--mode" && i + 1 < argc)
			mode = argv[++i];
		else if (a == "--font" && i + 1 < argc)
			font = argv[++i];
		else if (a == "--out" && i + 1 < argc)
			out = argv[++i];
	}

	top = new Vega;
	marty = marty_ega_new();
	top->rst = 1;
	tick();
	tick();
	top->rst = 0;
	tick();

	if (mode == "10") {
		set_mode(MODE10);
		// Sixteen bands of the sixteen colours (write mode 2), then a
		// pattern in colour 15 on the rest (write mode 0)
		gc(5, 0x02);
		for (int y = 0; y < 100; y++)
			for (int x = 0; x < 80; x++)
				memw(0xa0000 + y * 80 + x, x / 5);
		gc(5, 0x00);
		for (int y = 100; y < 350; y++)
			for (int x = 0; x < 80; x++)
				memw(0xa0000 + y * 80 + x, uint8_t(((y >> 3) ^ x) & 1 ? 0xf0 : 0x0f) ^ uint8_t(y));
	} else if (mode == "d") {
		set_mode(MODED);
		// Bands of the sixteen colours (write mode 2), a pattern below
		gc(5, 0x02);
		for (int y = 0; y < 100; y++)
			for (int x = 0; x < 40; x++)
				memw(0xa0000 + y * 40 + x, x * 16 / 40);
		gc(5, 0x00);
		for (int y = 100; y < 200; y++)
			for (int x = 0; x < 40; x++)
				memw(0xa0000 + y * 40 + x, uint8_t(x * 37 + y * 11));
	} else if (mode == "4") {
		set_mode(MODE4);
		// CGA layout: even lines at B8000, odd at BA000; four bands of
		// the four colours, a pattern below
		for (int y = 0; y < 200; y++)
			for (int x = 0; x < 80; x++) {
				const uint32_t a = 0xb8000 + (y & 1) * 0x2000 + (y >> 1) * 80 + x;
				memw(a, y < 100 ? uint8_t(0x55 * (x / 20)) : uint8_t(x * 29 + y * 7));
			}
	} else {
		set_mode(MODE3);
		// The font into plane 2 (8x8 glyphs in 14-line cells)
		std::vector<uint8_t> f(2048, 0);
		if (FILE *ff = fopen(font.c_str(), "rb")) {
			if (fread(f.data(), 1, f.size(), ff) != f.size())
				fprintf(stderr, "%s: short\n", font.c_str());
			fclose(ff);
		}
		sq(2, 0x04);
		sq(4, 0x07);
		gc(5, 0x00);
		gc(6, 0x04);
		for (int c = 0; c < 256; c++)
			for (int r = 0; r < 8; r++)
				memw(0xa0000 + c * 32 + r + 3, f[c * 8 + r]);
		sq(2, 0x03);
		sq(4, 0x03);
		gc(5, 0x10);
		gc(6, 0x0e);
		// Text: a line, then all 256 characters in all attributes
		const char *s = "EGA text mode: 80x25, 8x14 cells, attributes and the font in plane 2";
		for (int i = 0; s[i]; i++) {
			memw(0xb8000 + i * 2, s[i]);
			memw(0xb8000 + i * 2 + 1, 0x1e);
		}
		for (int i = 0; i < 256 * 6; i++) {
			const int at = 160 * 2 + i * 2;
			if (at >= 4000)
				break;
			memw(0xb8000 + at, i & 0xff);
			memw(0xb8000 + at + 1, (i >> 4) & 0x7f);
		}
	}

	// Three frames of our raster; the third captured
	const int FW = 1100, FH = 420;
	std::vector<uint32_t> frame(FW * FH, 0), last(FW * FH, 0);
	int fx = 0, fy = 0, frames = 0;
	bool hs_d = false, vs_d = false;
	for (uint64_t c = 0; c < uint64_t(CLK_HZ * 0.1) && frames < 4; c++) {
		tick();
		if (!top->ce)
			continue;
		if (top->vs && !vs_d) {
			if (frames == 3)
				last = frame;
			std::fill(frame.begin(), frame.end(), 0);
			frames++;
			fy = 0;
		}
		if (top->hs && !hs_d) {
			fx = 0;
			fy++;
		}
		if (fx < FW && fy < FH)
			frame[fy * FW + fx] = top->blank ? 0 : top->rgb;
		fx++;
		hs_d = top->hs;
		vs_d = top->vs;
	}
	write_ppm(out + "/rtl_" + mode + ".ppm", last, FW, FH);

	// MartyPC: the same time
	for (int i = 0; i < 60; i++)
		marty_ega_run(marty, 1000.0);
	uint32_t mw, mh, ms;
	const uint8_t *mb = marty_ega_frame(marty, &mw, &mh, &ms);
	std::vector<uint32_t> mp(mw * mh);
	for (uint32_t y = 0; y < mh; y++)
		for (uint32_t x = 0; x < mw; x++)
			mp[y * mw + x] = six_to_rgb(mb[y * ms + x]);
	write_ppm(out + "/marty_" + mode + ".ppm", mp, mw, mh);

	// Compare our non-black area with MartyPC's buffer read linearly (its
	// lines wrap into the next row of the buffer) at the best offset
	const Box a = bbox(last, FW, FH);
	const int w = a.x1 - a.x0 + 1, h = a.y1 - a.y0 + 1;
	printf("rtl:   %d frames, picture %dx%d at (%d,%d)\n", frames, w, h, a.x0, a.y0);
	auto marty_px = [&](long i) { return i >= 0 && i < long(mh) * ms ? six_to_rgb(mb[i]) : 0u; };
	long best = -1;
	int bx = 0, by = 0;
	for (int oy = 0; oy < int(mh) - h + 1 && oy < 64; oy++)
		for (int ox = 0; ox < int(mw); ox += 1) {
			long d = 0;
			for (int y = 0; y < h && (best < 0 || d < best); y += 7)
				for (int x = 0; x < w; x += 3)
					d += last[(a.y0 + y) * FW + a.x0 + x] != marty_px(long(oy + y) * ms + ox + x);
			if (best < 0 || d < best) {
				best = d;
				bx = ox;
				by = oy;
			}
		}
	long diffs = 0;
	for (int y = 0; y < h; y++)
		for (int x = 0; x < w; x++)
			diffs += last[(a.y0 + y) * FW + a.x0 + x] != marty_px(long(by + y) * ms + bx + x);
	printf("marty: field %ux%u, best match at (%d,%d)\n", mw, mh, bx, by);
	printf("%s: %ld of %d dots differ\n", diffs == 0 ? "PASS" : "FAIL", diffs, w * h);
	marty_ega_free(marty);
	delete top;
	return diffs == 0 ? 0 : 1;
}
