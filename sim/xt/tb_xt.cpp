// Verilator harness for the XT machine (machines/xt/xt_machine.sv).
//
//   obj/xt/Vtb_xt --rom FILE@ADDR [--rom ...] --font FILE [--ms N]
//                 [--frames DIR] [--every N] [--keys TEXT@MS] [--trace N]
//                 [--iotrace N] [--warm]
//
// --warm sets the BIOS warm boot flag (0040:0072 = 1234h), so POST skips
// the memory test.
//
// Loads the ROMs and the font through the machine's load port, runs N
// milliseconds of machine time, logs POST codes (port 80h) and writes every
// Nth video frame (as the raster arrives: from vsync, lines from hsync) as a
// PPM image.

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>

#include "Vtb_xt.h"
#include "verilated.h"

namespace {

constexpr double CLK_HZ = 8 * 14318180.0;
constexpr int FW = 1024, FH = 320;      // frame canvas

struct Machine {
	Vtb_xt top;
	uint64_t cycles = 0;

	void tick()
	{
		top.clk = 1;
		top.eval();
		top.clk = 0;
		top.eval();
		cycles++;
	}
};

bool read_file(const std::string &path, std::vector<uint8_t> &data)
{
	FILE *f = fopen(path.c_str(), "rb");
	if (!f) {
		perror(path.c_str());
		return false;
	}
	uint8_t buf[4096];
	size_t n;
	while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
		data.insert(data.end(), buf, buf + n);
	fclose(f);
	return true;
}

void write_ppm(const std::string &path, const std::vector<uint8_t> &rgb, int w, int h)
{
	FILE *f = fopen(path.c_str(), "wb");
	if (!f)
		return;
	fprintf(f, "P6\n%d %d\n255\n", w, h);
	fwrite(rgb.data(), 1, rgb.size(), f);
	fclose(f);
}

// XT scancodes (set 1) for typing ASCII text
std::vector<uint8_t> scancodes(char c)
{
	static const char *rows[] = { "1234567890-=", "qwertyuiop[]", "asdfghjkl;'`", "zxcvbnm,./" };
	static const uint8_t first[] = { 0x02, 0x10, 0x1e, 0x2c };
	uint8_t code = 0;
	if (c == '\n') code = 0x1c;
	else if (c == ' ') code = 0x39;
	for (int r = 0; r < 4 && !code; r++)
		if (const char *p = strchr(rows[r], c))
			code = first[r] + (p - rows[r]);
	if (c == '\\') code = 0x2b;
	if (!code)
		return {};
	return { code, uint8_t(code | 0x80) };
}

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::vector<std::pair<std::string, uint32_t>> roms;
	std::string font, frames;
	double ms = 1000;
	int every = 50;
	std::string keys;
	double keys_at = 0;
	long trace = 0, iotrace = 0;
	bool warm = false;

	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		bool more = i + 1 < argc;
		if (a == "--rom" && more) {
			std::string s = argv[++i];
			size_t at = s.rfind('@');
			roms.push_back({ s.substr(0, at), uint32_t(strtoul(s.c_str() + at + 1, nullptr, 16)) });
		} else if (a == "--font" && more) {
			font = argv[++i];
		} else if (a == "--ms" && more) {
			ms = atof(argv[++i]);
		} else if (a == "--frames" && more) {
			frames = argv[++i];
		} else if (a == "--every" && more) {
			every = atoi(argv[++i]);
		} else if (a == "--keys" && more) {
			std::string s = argv[++i];
			size_t at = s.rfind('@');
			keys = s.substr(0, at);
			keys_at = at == std::string::npos ? 0 : atof(s.c_str() + at + 1);
		} else if (a == "--warm") {
			warm = true;
		} else if (a == "--iotrace" && more) {
			iotrace = atol(argv[++i]);
		} else if (a == "--trace" && more) {
			trace = atol(argv[++i]);
		} else if (a[0] != '+') {
			fprintf(stderr, "unknown argument %s\n", a.c_str());
			return 2;
		}
	}

	Machine m;
	auto &t = m.top;
	// XT switches: no 8087, 640K, CGA 80x25, one drive, no drive IPL loop
	t.sw1 = 0x2d;
	t.rst = 1;
	for (int i = 0; i < 16; i++)
		m.tick();

	// Load port: ROMs and font, while in reset
	for (auto &[path, addr] : roms) {
		std::vector<uint8_t> d;
		if (!read_file(path, d))
			return 1;
		for (size_t i = 0; i < d.size(); i++) {
			t.ld_we = 1;
			t.ld_font = 0;
			t.ld_addr = addr + i;
			t.ld_data = d[i];
			m.tick();
		}
		printf("loaded %s at %05x (%zu bytes)\n", path.c_str(), addr, d.size());
	}
	if (!font.empty()) {
		std::vector<uint8_t> d;
		if (!read_file(font, d))
			return 1;
		for (size_t i = 0; i < d.size() && i < 2048; i++) {
			t.ld_we = 1;
			t.ld_font = 1;
			t.ld_addr = i;
			t.ld_data = d[i];
			m.tick();
		}
	}
	if (warm) {
		const uint8_t flag[] = { 0x34, 0x12 };
		for (int i = 0; i < 2; i++) {
			t.ld_we = 1;
			t.ld_font = 0;
			t.ld_addr = 0x472 + i;
			t.ld_data = flag[i];
			m.tick();
		}
	}
	t.ld_we = 0;
	for (int i = 0; i < 16; i++)
		m.tick();
	t.rst = 0;

	std::deque<uint8_t> kbd;
	bool keys_queued = keys.empty();
	std::vector<uint8_t> frame(FW * FH * 3);
	int fx = 0, fy = 0, nframes = 0;
	bool hs_d = false, vs_d = false;
	uint8_t post = 0;
	const uint64_t end = uint64_t(ms / 1000.0 * CLK_HZ);

	while (m.cycles < end) {
		m.tick();

		bool io = t.dbg_type == 1 || t.dbg_type == 2 || t.dbg_type == 0;
		if (t.dbg_cyc && (trace > 0 || (iotrace > 0 && io))) {
			static const char *types[] = { "INTA", "IOR ", "IOW ", "HALT", "CODE", "MEMR", "MEMW", "PASV" };
			printf("%10.3f us  %s %05x %02x\n", m.cycles / CLK_HZ * 1e6, types[t.dbg_type],
			       t.dbg_addr, t.dbg_data);
			if (trace > 0)
				trace--;
			else
				iotrace--;
		}

		if (t.post_code != post) {
			post = t.post_code;
			printf("%8.3f ms  POST %02x\n", m.cycles / CLK_HZ * 1000, post);
		}

		if (!keys_queued && m.cycles / CLK_HZ * 1000 >= keys_at) {
			for (char c : keys)
				for (uint8_t b : scancodes(c))
					kbd.push_back(b);
			keys_queued = true;
		}
		t.kbd_valid = !kbd.empty();
		t.kbd_data = kbd.empty() ? 0 : kbd.front();
		if (t.kbd_ready && !kbd.empty())
			kbd.pop_front();

		if (t.vid_ce) {
			bool hs = t.vid_hs, vs = t.vid_vs;
			if (vs && !vs_d) {
				if (!frames.empty() && nframes % every == 0) {
					char name[64];
					snprintf(name, sizeof(name), "/frame%05d.ppm", nframes);
					write_ppm(frames + name, frame, FW, FH);
				}
				nframes++;
				fy = 0;
			}
			if (hs && !hs_d) {
				fx = 0;
				fy++;
			}
			if (fx < FW && fy < FH) {
				uint8_t *p = &frame[(fy * FW + fx) * 3];
				uint32_t c = t.vid_blank ? 0 : t.vid_rgb;
				p[0] = c >> 16;
				p[1] = c >> 8;
				p[2] = c;
			}
			fx++;
			hs_d = hs;
			vs_d = vs;
		}
	}
	printf("%.0f ms, %d frames, POST %02x\n", m.cycles / CLK_HZ * 1000, nframes, post);
	if (!frames.empty())
		write_ppm(frames + "/last.ppm", frame, FW, FH);
	return 0;
}
