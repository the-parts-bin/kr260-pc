// Verilator harness for the AT machine (machines/at/at_machine.sv,
// docs/M4.md): loads the BIOS ROM (64K at F0000) through the load port,
// releases reset and runs until HLT or the time limit, printing the POST
// codes (port 80h) as they change.
//
//   obj/at/Vat_machine --rom FILE [--ms N] [--trace N]

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "Vat_machine.h"
#include "verilated.h"

static const double CLK_HZ = 57272727.0;

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::string rom;
	double ms = 100;
	long trace = 0;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "--rom" && i + 1 < argc)
			rom = argv[++i];
		else if (a == "--ms" && i + 1 < argc)
			ms = atof(argv[++i]);
		else if (a == "--trace" && i + 1 < argc)
			trace = atol(argv[++i]);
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
			return post == 0x55 ? 0 : 1;
		}
	}
	printf("%.0f ms, POST %02x\n", cycles / CLK_HZ * 1000, post);
	return 1;
}
