// Writes the 8088's microcode ROMs, as XTCE-Blue decodes them from its die
// transcriptions, into $readmemh files for the RTL core (rtl/cpu/i8088):
//
//   ucode_dump OUTDIR
//
//   cpu8088_ucode.mem        512 words {destination, source, F/type, operands}
//   cpu8088_index.mem        2048 entries: match decoder column for an 11-bit
//                     microcode address (address >> 2)
//   cpu8088_translation.mem  256 entries: translation ROM (14 bits)
//   cpu8088_groups.mem       257 entries: group decode ROM (32 bits)
//
// The ROM contents are Intel's: generated at build time from the fetched
// transcriptions, never committed.
#include <array>
#include <cassert>
#include <cstdio>
#include <deque>
#include <format>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <span>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

#include "test_support/SstBus.h"

// The decoded tables are private members of the CPU class (standard headers
// are included above, so only XTCE-Blue's own classes see this)
#define private public
#define protected public
#include "interpreted_808X/Cpu.h"
#undef private
#undef protected

int main(int argc, char **argv)
{
	if (argc != 2) {
		fprintf(stderr, "usage: ucode_dump OUTDIR\n");
		return 2;
	}
	static Cpu<SstBus> cpu;
	std::string dir = argv[1];
	auto out = [&](const char *name, int n, int digits, auto value) {
		std::string path = dir + "/" + name;
		FILE *f = fopen(path.c_str(), "w");
		if (!f) {
			perror(path.c_str());
			return false;
		}
		for (int i = 0; i < n; i++)
			fprintf(f, "%0*x\n", digits, unsigned(value(i)));
		fclose(f);
		return true;
	};
	bool ok = out("cpu8088_ucode.mem", 512, 8, [&](int i) {
		const uint8_t *m = &cpu.microcode_[i * 4];
		return (uint32_t(m[0]) << 24) | (uint32_t(m[1]) << 16) | (uint32_t(m[2]) << 8) | m[3];
	});
	ok = ok && out("cpu8088_index.mem", 2048, 2, [&](int i) { return cpu.microcode_index_[i]; });
	ok = ok && out("cpu8088_translation.mem", 256, 4, [&](int i) { return cpu.translation_[i]; });
	ok = ok && out("cpu8088_groups.mem", 257, 8, [&](int i) { return cpu.groups_[i]; });
	return ok ? 0 : 1;
}
