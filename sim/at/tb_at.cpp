// Verilator harness for the AT machine (machines/at/at_machine.sv,
// docs/M4.md): loads the BIOS ROM (64K at F0000) through the load port,
// releases reset and runs until HLT or the time limit, printing the POST
// codes (port 80h) as they change.
//
//   obj/at/Vat_machine --rom FILE [--ms N] [--trace N] [--leds N]
//                      [--la "SET [MATCH MASK] [only=QMASK] [post=N] [every]"]
//                      [--la-dump FILE]
//
// --leds: the keyboard's LEDs expected at the end (MACH_PEEK 40h). --la
// arms the logic analyzer before the machine starts (pc-run's "la arm"
// arguments, through its la.cpp), --la-dump writes what it caught at the
// end (tools/la/ladecode.py reads it).

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <sstream>
#include <string>
#include <vector>

#include "la.h"

#include "Vat_machine.h"
#include "verilated.h"

static const double CLK_HZ = 57272727.0;

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::string rom;
	double ms = 100;
	long trace = 0;
	int leds = -1;
	std::string la_args, la_file;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "--rom" && i + 1 < argc)
			rom = argv[++i];
		else if (a == "--ms" && i + 1 < argc)
			ms = atof(argv[++i]);
		else if (a == "--trace" && i + 1 < argc)
			trace = atol(argv[++i]);
		else if (a == "--leds" && i + 1 < argc)
			leds = atoi(argv[++i]);
		else if (a == "--la" && i + 1 < argc)
			la_args = argv[++i];
		else if (a == "--la-dump" && i + 1 < argc)
			la_file = argv[++i];
		else if (a[0] != '+') {
			fprintf(stderr, "unknown argument %s\n", a.c_str());
			return 2;
		}
	}
	Vat_machine t;
	uint64_t cycles = 0;
	auto tick = [&]() {
		t.clk = 0;
		t.eval();
		t.clk = 1;
		t.eval();
		cycles++;
	};

	t.rst = 1;
	tick();
	std::vector<uint8_t> img(65536, 0xff);
	if (FILE *f = fopen(rom.c_str(), "rb")) {
		size_t n = fread(img.data(), 1, img.size(), f);
		fclose(f);
		printf("rom %s: %zu bytes at f0000\n", rom.c_str(), n);
	} else {
		perror(rom.c_str());
		return 1;
	}
	for (int i = 0; i < 65536; i++) {
		t.ld_we = 1;
		t.ld_addr = 0xf0000 + i;
		t.ld_data = img[i];
		tick();
	}
	t.ld_we = 0;
	for (int i = 0; i < 16; i++)
		tick();

	// The shell's registers as la.cpp uses them: the load port and peek
	struct TbRegs : pc::Regs {
		Vat_machine &t;
		std::function<void()> tick;
		uint32_t ld = 0;
		TbRegs(Vat_machine &t, std::function<void()> tick) : t(t), tick(tick) {}
		uint32_t read(uint32_t off) override
		{
			if (off == pc::reg::MACH_PEEK_DATA) {
				tick();
				return t.peek_data;
			}
			return 0;
		}
		void write(uint32_t off, uint32_t v) override
		{
			if (off == pc::reg::MACH_PEEK_ADDR) {
				t.peek_addr = v;
			} else if (off == pc::reg::LD_ADDR) {
				ld = v;
			} else if (off == pc::reg::LD_DATA) {
				t.ld_we = 1;
				t.ld_font = ld >> 31;
				t.ld_addr = ld & 0xfffff;
				t.ld_data = v;
				tick();
				t.ld_we = 0;
				ld++;
			}
		}
	} regs(t, tick);
	if (!la_args.empty()) {
		std::istringstream is(la_args);
		std::vector<std::string> w;
		for (std::string x; is >> x;)
			w.push_back(x);
		pc::LaConfig c;
		c.set = unsigned(std::max(0, pc::la_set(w.at(0))));
		size_t i = 1;
		if (w.size() >= 3 && w[1].find('=') == std::string::npos) {
			c.match = strtoull(w[1].c_str(), nullptr, 16);
			c.mask = strtoull(w[2].c_str(), nullptr, 16);
			i = 3;
		}
		for (; i < w.size(); i++)
			if (w[i].rfind("post=", 0) == 0)
				c.post = unsigned(atoi(w[i].c_str() + 5));
			else if (w[i].rfind("only=", 0) == 0)
				c.qmask = strtoull(w[i].c_str() + 5, nullptr, 16);
			else if (w[i] == "every")
				c.every = true;
		pc::la_arm(regs, c);
		t.ld_font = 0;
	}
	auto la_end = [&]() {
		if (la_file.empty())
			return;
		pc::la_stop(regs);
		printf("la: %s\n", pc::la_describe(pc::la_status(regs)).c_str());
		std::string err;
		if (!pc::la_dump(regs, la_file, err))
			printf("la: %s\n", err.c_str());
	};
	t.rst = 0;

	static const char *st[16] = { "INTA", "?1", "?2", "?3", "HALT", "MEMR", "MEMW", "?7",
				      "?8", "IOR ", "IOW ", "?B", "?C", "CODE", "?E", "PASV" };
	uint8_t post = 0;
	const uint64_t end = uint64_t(ms / 1000.0 * CLK_HZ);
	while (cycles < end) {
		tick();
		if (t.dbg_cyc && trace > 0) {
			printf("%10.3f us  %s %06x %c %04x\n", cycles / CLK_HZ * 1e6, st[t.dbg_status & 15],
			       t.dbg_addr, t.dbg_bhe_n ? ' ' : 'H', t.dbg_data);
			trace--;
		}
		if (t.post_code != post) {
			post = t.post_code;
			printf("%10.3f us  POST %02x\n", cycles / CLK_HZ * 1e6, post);
		}
		if (t.halted) {
			printf("%10.3f us  halted, POST %02x\n", cycles / CLK_HZ * 1e6, post);
			la_end();
			t.peek_addr = 0x40;
			tick();
			printf("keyboard LEDs %x\n", t.peek_data);
			return post == 0x55 && (leds < 0 || t.peek_data == leds) ? 0 : 1;
		}
	}
	printf("%.0f ms, POST %02x\n", cycles / CLK_HZ * 1000, post);
	la_end();
	return 1;
}
