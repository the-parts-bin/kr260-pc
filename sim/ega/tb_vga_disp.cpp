// VGA display (rtl/video/ega with VGA=1, docs/M3.md step 4): a mode
// programmed and filled through the CPU path on the RTL card and on
// MartyPC's VGA, then both pictures: ours captured from the raster (from
// vsync, lines from hsync), MartyPC's from its frame buffer (RGBA). Both are
// written as PPM images and compared over the interior of our non-black
// area (MartyPC draws borders in debug colours), MartyPC's buffer searched
// for the best alignment.
//
// The register values are the IBM VGA BIOS's standard modes 13h, 12h and 3.
//
//   obj/vgad/Vega --mode 13|12|3 [--font cga8x8.bin] --out DIR

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "Vega.h"
#include "verilated.h"

extern "C" {
struct VGACard;
VGACard *marty_vga_new();
void marty_vga_free(VGACard *);
void marty_vga_io_write(VGACard *, uint16_t port, uint8_t data);
void marty_vga_mem_write(VGACard *, uint32_t address, uint8_t data);
void marty_vga_run(VGACard *, double us);
const uint8_t *marty_vga_frame(const VGACard *, uint32_t *w, uint32_t *h, uint32_t *stride);
}

static const double CLK_HZ = 57272727.0;

struct Mode {
	uint8_t misc, seq[5], crtc[25], gc[9], ac[21];
};

static const Mode MODE13 = {
	0x63,
	{ 0x03, 0x01, 0x0f, 0x00, 0x0e },
	{ 0x5f, 0x4f, 0x50, 0x82, 0x54, 0x80, 0xbf, 0x1f, 0x00, 0x41, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0x9c, 0x0e, 0x8f, 0x28, 0x40, 0x96, 0xb9, 0xa3, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x40, 0x05, 0x0f, 0xff },
	{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
	  0x41, 0x00, 0x0f, 0x00, 0x00 },
};

static const Mode MODE12 = {
	0xe3,
	{ 0x03, 0x01, 0x0f, 0x00, 0x06 },
	{ 0x5f, 0x4f, 0x50, 0x82, 0x54, 0x80, 0x0b, 0x3e, 0x00, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00,
	  0x00, 0xea, 0x8c, 0xdf, 0x28, 0x00, 0xe7, 0x04, 0xe3, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x0f, 0xff },
	{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07, 0x38, 0x39, 0x3a, 0x3b, 0x3c, 0x3d, 0x3e, 0x3f,
	  0x01, 0x00, 0x0f, 0x00, 0x00 },
};

// (palette entry 6 is 06h, not the BIOS's 14h: MartyPC's VGA text drops
// palette bit 4 there and shows DAC 04h, red, for the brown that the VGA,
// we and MartyPC's own graphics modes show from 14h)
static const Mode MODE3 = {
	0x67,
	{ 0x03, 0x00, 0x03, 0x00, 0x02 },
	{ 0x5f, 0x4f, 0x50, 0x82, 0x55, 0x81, 0xbf, 0x1f, 0x00, 0x4f, 0x0d, 0x0e, 0x00, 0x00, 0x00,
	  0x00, 0x9c, 0x8e, 0x8f, 0x28, 0x1f, 0x96, 0xb9, 0xa3, 0xff },
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x0e, 0x00, 0xff },
	{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x38, 0x39, 0x3a, 0x3b, 0x3c, 0x3d, 0x3e, 0x3f,
	  0x0c, 0x00, 0x0f, 0x08, 0x00 },
};

static Vega *top;
static VGACard *marty;
static uint32_t ph25, ph28;

static void tick()
{
	uint64_t a = uint64_t(ph25) + uint32_t(25175000.0 / CLK_HZ * 4294967296.0);
	top->dce25 = a >> 32;
	ph25 = uint32_t(a);
	a = uint64_t(ph28) + uint32_t(28322000.0 / CLK_HZ * 4294967296.0);
	top->dce28 = a >> 32;
	ph28 = uint32_t(a);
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
	marty_vga_io_write(marty, port, v);
}

static void memw(uint32_t a, uint8_t v)
{
	top->mem_a = a;
	top->mem_wdata = v;
	top->eval();
	top->mem_wr = top->mem_sel;
	tick();
	top->mem_wr = 0;
	marty_vga_mem_write(marty, a, v);
}

static void set_mode(const Mode &m)
{
	io(0x3c2, m.misc);
	for (int i = 0; i < 5; i++) {
		io(0x3c4, i);
		io(0x3c5, m.seq[i]);
	}
	io(0x3d4, 0x11);
	io(0x3d5, 0x00);        // unprotected
	for (int i = 0; i < 25; i++) {
		io(0x3d4, i);
		io(0x3d5, m.crtc[i]);
	}
	for (int i = 0; i < 9; i++) {
		io(0x3ce, i);
		io(0x3cf, m.gc[i]);
	}
	for (int i = 0; i < 21; i++) {
		io(0x3c0, i);
		io(0x3c0, m.ac[i]);
	}
	io(0x3c0, 0x20);        // the palette to the display
	// The DAC: the 64 EGA colours, then a gradient
	io(0x3c6, 0xff);
	io(0x3c8, 0);
	for (int i = 0; i < 256; i++) {
		uint8_t r, g, b;
		if (i < 64) {
			r = (i >> 2 & 1) * 42 + (i >> 5 & 1) * 21;
			g = (i >> 1 & 1) * 42 + (i >> 4 & 1) * 21;
			b = (i & 1) * 42 + (i >> 3 & 1) * 21;
		} else {
			r = i * 7 & 63;
			g = i * 13 & 63;
			b = i * 29 & 63;
		}
		io(0x3c9, r);
		io(0x3c9, g);
		io(0x3c9, b);
	}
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

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::string mode = "13", font, out = ".";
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
	marty = marty_vga_new();
	top->rst = 1;
	tick();
	tick();
	top->rst = 0;
	tick();

	if (mode == "13") {
		set_mode(MODE13);
		// Bands of all 256 colours, a pattern below
		for (int y = 0; y < 200; y++)
			for (int x = 0; x < 320; x++)
				memw(0xa0000 + y * 320 + x, y < 100 ? uint8_t(x * 256 / 320) : uint8_t(x * 3 + y * 5));
	} else if (mode == "12") {
		set_mode(MODE12);
		gc(5, 0x02);
		for (int y = 0; y < 240; y++)
			for (int x = 0; x < 80; x++)
				memw(0xa0000 + y * 80 + x, x / 5);
		gc(5, 0x00);
		for (int y = 240; y < 480; y++)
			for (int x = 0; x < 80; x++)
				memw(0xa0000 + y * 80 + x, uint8_t(((y >> 3) ^ x) & 1 ? 0xf0 : 0x0f) ^ uint8_t(y));
	} else {
		set_mode(MODE3);
		std::vector<uint8_t> f(2048, 0);
		if (FILE *ff = fopen(font.c_str(), "rb")) {
			if (fread(f.data(), 1, f.size(), ff) != f.size())
				fprintf(stderr, "%s: short\n", font.c_str());
			fclose(ff);
		}
		sq(2, 0x04);
		sq(4, 0x06);
		gc(5, 0x00);
		gc(6, 0x04);
		for (int c = 0; c < 256; c++)
			for (int r = 0; r < 8; r++)
				memw(0xa0000 + c * 32 + r + 4, f[c * 8 + r]);
		sq(2, 0x03);
		sq(4, 0x02);
		gc(5, 0x10);
		gc(6, 0x0e);
		const char *s = "VGA text mode: 80x25, 9x16 cells, line graphics in the ninth column";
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

	// Four frames of our raster; the fourth captured
	const int FW = 1100, FH = 600;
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
	for (int i = 0; i < 100; i++)
		marty_vga_run(marty, 1000.0);
	uint32_t mw, mh, ms;
	const uint32_t *mb = reinterpret_cast<const uint32_t *>(marty_vga_frame(marty, &mw, &mh, &ms));
	auto rgba = [](uint32_t p) {        // RGBA bytes in memory
		return (p & 0xff) << 16 | (p & 0xff00) | (p >> 16 & 0xff);
	};
	std::vector<uint32_t> mp(size_t(mw) * mh);
	for (uint32_t y = 0; y < mh; y++)
		for (uint32_t x = 0; x < mw; x++)
			mp[y * mw + x] = rgba(mb[size_t(y) * ms + x]);
	write_ppm(out + "/marty_" + mode + ".ppm", mp, mw, mh);

	// Our non-black area against MartyPC's buffer, at the best offset
	int x0 = FW, y0 = FH, x1 = -1, y1 = -1;
	for (int y = 0; y < FH; y++)
		for (int x = 0; x < FW; x++)
			if (last[y * FW + x]) {
				x0 = std::min(x0, x); y0 = std::min(y0, y);
				x1 = std::max(x1, x); y1 = std::max(y1, y);
			}
	printf("rtl:   %d frames, picture %dx%d at (%d,%d)\n", frames, x1 - x0 + 1, y1 - y0 + 1, x0, y0);
	// The interior only: MartyPC draws its borders in debug colours and its
	// first characters of a line apart
	x0 += 48;
	x1 -= 48;
	y0 += 8;
	y1 -= 8;
	const int w = x1 - x0 + 1, h = y1 - y0 + 1;
	auto mpx = [&](long i) { return i >= 0 && i < long(mh) * ms ? rgba(mb[i]) : 0u; };
	// At the DAC's precision: 6 bits per component (8-bit expansions differ)
	auto ne = [](uint32_t a, uint32_t b) { return ((a ^ b) & 0xfcfcfc) != 0; };
	long best = -1;
	int bx = 0, by = 0;
	for (int oy = 0; oy + h <= int(mh) && oy < 80; oy++)
		for (int ox = 0; ox < int(mw); ox++) {
			long d = 0;
			for (int y = 0; y < h && (best < 0 || d < best); y += 7)
				for (int x = 0; x < w; x += 3)
					d += ne(last[(y0 + y) * FW + x0 + x], mpx(long(oy + y) * ms + ox + x));
			if (best < 0 || d < best) {
				best = d;
				bx = ox;
				by = oy;
			}
		}
	long diffs = 0;
	for (int y = 0; y < h; y++)
		for (int x = 0; x < w; x++)
			diffs += ne(last[(y0 + y) * FW + x0 + x], mpx(long(by + y) * ms + bx + x));
	printf("marty: field %ux%u (stride %u), best match at (%d,%d)\n", mw, mh, ms, bx, by);
	printf("%s: %ld of %d dots differ\n", diffs == 0 ? "PASS" : "FAIL", diffs, w * h);
	marty_vga_free(marty);
	delete top;
	return diffs == 0 ? 0 : 1;
}
