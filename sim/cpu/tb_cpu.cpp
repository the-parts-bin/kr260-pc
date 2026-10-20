// CPU harness: runs SingleStepTests (sim/cpu/singlestep.py) on an 8088 core
// and compares registers and memory after each instruction.
//
//   obj/Vtb_mcl86 TESTS.sst [-v] [-s SKIP]
//
// It only uses the CPU's bus, so it works for any core:
//   1. Loader: from reset, the CPU runs a loader (served from a separate
//      "overlay" memory) that sets every register and IRETs to the test's
//      CS:IP, popping IP, CS and FLAGS from a frame below the test's SS:SP.
//   2. Test: from the first code fetch at the test's CS:IP on, memory is the
//      test's initial memory.
//   3. Dump: once the instruction's own bytes have been fetched, code
//      fetches at the expected final CS:IP get a routine that
//      writes every register to I/O ports 0xE0-0xFB and halts. Memory is
//      compared at its first port write (everything the test instruction
//      wrote is done by then); the routine's own pushes come later.
// An instruction that does not end at the expected CS:IP never reaches the
// dump and times out.
//
// Cycle-level comparison (the tests' bus traces) is future work (M2).

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#include "Vtb_mcl86.h"
#include "verilated.h"

namespace {

enum Reg { AX, BX, CX, DX, CS, SS, DS, ES, SP, BP, SI, DI, IP, FLAGS, NREGS };
const char *reg_names[NREGS] = { "ax", "bx", "cx", "dx", "cs", "ss", "ds", "es",
				 "sp", "bp", "si", "di", "ip", "flags" };

struct Test {
	std::string name;
	unsigned length;
	uint16_t init[NREGS], fin[NREGS], flags_mask;
	std::vector<std::pair<uint32_t, uint8_t>> init_ram, fin_ram;
};

bool load_tests(const char *path, std::vector<Test> &tests)
{
	FILE *f = fopen(path, "rb");
	if (!f) {
		perror(path);
		return false;
	}
	char magic[4];
	if (fread(magic, 1, 4, f) != 4 || memcmp(magic, "SST2", 4)) {
		fprintf(stderr, "%s: not a test file\n", path);
		return false;
	}
	auto u16 = [&] { uint16_t v = 0; return fread(&v, 2, 1, f) == 1 ? v : uint16_t(0); };
	auto u32 = [&] { uint32_t v = 0; return fread(&v, 4, 1, f) == 1 ? v : 0u; };
	auto u8 = [&] { uint8_t v = 0; return fread(&v, 1, 1, f) == 1 ? v : uint8_t(0); };
	while (true) {
		Test t;
		uint16_t n;
		if (fread(&n, 2, 1, f) != 1)
			break;
		t.name.resize(n);
		if (fread(t.name.data(), 1, n, f) != n)
			break;
		t.length = u16();
		for (auto &r : t.init) r = u16();
		for (uint32_t i = 0, c = u32(); i < c; i++) {
			uint32_t a = u32();
			t.init_ram.push_back({ a, u8() });
		}
		for (auto &r : t.fin) r = u16();
		t.flags_mask = u16();
		for (uint32_t i = 0, c = u32(); i < c; i++) {
			uint32_t a = u32();
			t.fin_ram.push_back({ a, u8() });
		}
		tests.push_back(std::move(t));
	}
	fclose(f);
	return true;
}

uint32_t phys(uint16_t seg, uint16_t off) { return ((uint32_t(seg) << 4) + off) & 0xfffff; }

// Register dump at the final CS:IP. Port order: AX FLAGS BX CX DX BP SI DI
// CS SS DS ES SP IP(+46)
const uint8_t dump_code[] = {
	0xe7, 0xe0,             // out 0e0h, ax
	0x9c, 0x58,             // pushf; pop ax
	0xe7, 0xe2,             // out 0e2h, ax     flags
	0x93, 0xe7, 0xe4,       // xchg ax, bx; out 0e4h, ax
	0x91, 0xe7, 0xe6,       // cx
	0x92, 0xe7, 0xe8,       // dx
	0x95, 0xe7, 0xea,       // bp
	0x96, 0xe7, 0xec,       // si
	0x97, 0xe7, 0xee,       // di
	0x8c, 0xc8, 0xe7, 0xf0, // mov ax, cs; out 0f0h, ax
	0x8c, 0xd0, 0xe7, 0xf2, // ss
	0x8c, 0xd8, 0xe7, 0xf4, // ds
	0x8c, 0xc0, 0xe7, 0xf6, // es
	0x94, 0xe7, 0xf8,       // xchg ax, sp; out 0f8h, ax   (sp before the pushf)
	0xe8, 0x00, 0x00,       // call $+3          pushes final ip + 46
	0x58, 0xe7, 0xfa,       // pop ax; out 0fah, ax
	0xf4,                   // hlt
};
constexpr unsigned DUMP_IP_OFFSET = 46;

class Harness {
public:
	Harness() : mem_(1 << 20), overlay_(1 << 20) {}

	bool verbose = false;

	// Runs one test; returns an empty string if it passed, else what differed
	std::string run(const Test &t)
	{
		setup(t);

		top_.reset = 1;
		for (int i = 0; i < 64; i++)
			tick();
		top_.reset = 0;

		for (uint64_t i = 0; i < 2000000 && !halted_; i++)
			tick();
		if (!halted_)
			return phase_ == 1 ? "timeout in the loader" : "timeout: never reached the final CS:IP";
		return compare(t);
	}

private:
	void setup(const Test &t)
	{
		std::fill(mem_.begin(), mem_.end(), 0);
		for (auto [a, v] : t.init_ram)
			mem_[a] = v;
		std::fill(overlay_.begin(), overlay_.end(), 0);

		// IRET frame below the test's SS:SP
		uint16_t sp = t.init[SP] - 6;
		auto put16 = [&](uint32_t a, uint16_t v) {
			overlay_[a & 0xfffff] = v;
			overlay_[(a + 1) & 0xfffff] = v >> 8;
		};
		put16(phys(t.init[SS], sp), t.init[IP]);
		put16(phys(t.init[SS], sp + 2), t.init[CS]);
		put16(phys(t.init[SS], sp + 4), t.init[FLAGS]);

		// Loader, somewhere away from the frame and the test's code
		uint32_t start = phys(t.init[CS], t.init[IP]), frame = phys(t.init[SS], sp);
		uint16_t lseg = 0x0040;
		for (uint16_t cand : { 0x0040, 0x8000, 0xe000 }) {
			uint32_t l = phys(cand, 0);
			bool far = (start + 0x100 < l || start > l + 0x100) && (frame + 0x100 < l || frame > l + 0x100);
			if (far) {
				lseg = cand;
				break;
			}
		}
		std::vector<uint8_t> code;
		auto mov16 = [&](uint8_t op, uint16_t v) {
			code.push_back(op);
			code.push_back(v);
			code.push_back(v >> 8);
		};
		mov16(0xb8, t.init[SS]);
		code.insert(code.end(), { 0x8e, 0xd0 });        // mov ss, ax
		mov16(0xbc, sp);                                 // mov sp, frame
		mov16(0xb8, t.init[DS]);
		code.insert(code.end(), { 0x8e, 0xd8 });        // mov ds, ax
		mov16(0xb8, t.init[ES]);
		code.insert(code.end(), { 0x8e, 0xc0 });        // mov es, ax
		mov16(0xb8, t.init[AX]);
		mov16(0xbb, t.init[BX]);
		mov16(0xb9, t.init[CX]);
		mov16(0xba, t.init[DX]);
		mov16(0xbd, t.init[BP]);
		mov16(0xbe, t.init[SI]);
		mov16(0xbf, t.init[DI]);
		code.push_back(0xcf);                            // iret
		uint32_t l = phys(lseg, 0);
		for (size_t i = 0; i < code.size(); i++)
			overlay_[(l + i) & 0xfffff] = code[i];
		// Reset vector: jmp far lseg:0
		const uint8_t jmp[] = { 0xea, 0x00, 0x00, uint8_t(lseg), uint8_t(lseg >> 8) };
		for (int i = 0; i < 5; i++)
			overlay_[0xffff0 + i] = jmp[i];

		start_ = start;
		insn_len_ = t.length;
		insn_fetched_ = 0;
		final_cs_ = t.fin[CS];
		final_ip_ = t.fin[IP];
		phase_ = 1;
		halted_ = false;
		ports_.clear();
		snapshot_.clear();
		cyc_type_ = 7;
		prev_status_ = 7;
	}

	// One core clock
	void tick()
	{
		top_.core_clk = 1;
		top_.eval();
		bus();
		top_.core_clk = 0;
		top_.eval();
	}

	// 8288-style bus decode, at each core clock rising edge
	void bus()
	{
		unsigned st = top_.status;
		if (st != 7 && st != prev_status_) {
			// New bus cycle: the address is on the bus
			cyc_type_ = st;
			cyc_addr_ = top_.ad & 0xfffff;
			if (verbose)
				printf("  bus %u %05x\n", st, cyc_addr_);
			if (st == 4 && phase_ == 1 && cyc_addr_ == start_)
				phase_ = 2;
			if (st == 3)
				halted_ = true;

			// Data for reads, valid through the cycle
			cyc_data_ = 0xff;      // I/O reads: the tests expect 0xFF
			if (st == 4)
				cyc_data_ = phase_ == 1 ? overlay_[cyc_addr_] : code_byte(cyc_addr_);
			else if (st == 5)
				cyc_data_ = phase_ == 1 ? overlay_[cyc_addr_] : mem_[cyc_addr_];
		}
		if (st == 7 && prev_status_ != 7 && prev_status_ != 3)
			end_cycle();
		prev_status_ = st;
		top_.din = cyc_data_;
	}

	// The dump routine sits at the final CS:IP, in IP space (it may wrap
	// around the end of the segment). The instruction's own bytes come from
	// the test's memory the first time they are fetched, even where the
	// dump overlaps them (a jump to itself or just before).
	uint8_t code_byte(uint32_t a)
	{
		if (insn_fetched_ < insn_len_ && a == ((start_ + insn_fetched_) & 0xfffff)) {
			insn_fetched_++;
			return mem_[a];
		}
		uint32_t ip = (a - (uint32_t(final_cs_) << 4)) & 0xfffff;
		uint16_t off = ip - final_ip_;
		if (ip < 0x10000 && off < sizeof(dump_code))
			return dump_code[off];
		return mem_[a];
	}

	void end_cycle()
	{
		uint8_t d = top_.dout;
		if (cyc_type_ == 6) {
			if (phase_ == 1)
				overlay_[cyc_addr_] = d;
			else
				mem_[cyc_addr_] = d;
			if (verbose)
				printf("  write %05x = %02x\n", cyc_addr_, d);
		} else if (cyc_type_ == 2) {
			uint16_t port = cyc_addr_ & 0xffff;
			if (verbose)
				printf("  out %04x = %02x\n", port, d);
			if (phase_ == 2 && port >= 0xe0 && port <= 0xfb) {
				if (snapshot_.empty())
					snapshot_ = mem_;
				ports_[port] = d;
			}
		}
	}

	uint16_t port16(uint16_t p) const
	{
		auto lo = ports_.find(p), hi = ports_.find(p + 1);
		return (lo == ports_.end() ? 0 : lo->second) | (hi == ports_.end() ? 0 : hi->second << 8);
	}

	std::string compare(const Test &t)
	{
		if (ports_.size() < 28)
			return "incomplete register dump";
		uint16_t got[NREGS];
		got[AX] = port16(0xe0);
		got[FLAGS] = port16(0xe2);
		got[BX] = port16(0xe4);
		got[CX] = port16(0xe6);
		got[DX] = port16(0xe8);
		got[BP] = port16(0xea);
		got[SI] = port16(0xec);
		got[DI] = port16(0xee);
		got[CS] = port16(0xf0);
		got[SS] = port16(0xf2);
		got[DS] = port16(0xf4);
		got[ES] = port16(0xf6);
		got[SP] = port16(0xf8);
		got[IP] = port16(0xfa) - DUMP_IP_OFFSET;

		std::string diff;
		char buf[96];
		for (int r = 0; r < NREGS; r++) {
			uint16_t mask = r == FLAGS ? t.flags_mask : 0xffff;
			if ((got[r] ^ t.fin[r]) & mask) {
				snprintf(buf, sizeof(buf), " %s=%04x (want %04x)", reg_names[r], got[r], t.fin[r]);
				diff += buf;
			}
		}
		for (auto [a, v] : t.fin_ram) {
			if (snapshot_[a] != v) {
				snprintf(buf, sizeof(buf), " [%05x]=%02x (want %02x)", a, snapshot_[a], v);
				diff += buf;
			}
		}
		return diff;
	}

	Vtb_mcl86 top_;
	std::vector<uint8_t> mem_, overlay_, snapshot_;
	std::map<uint16_t, uint8_t> ports_;
	uint32_t start_ = 0, cyc_addr_ = 0;
	uint16_t final_cs_ = 0, final_ip_ = 0;
	unsigned insn_len_ = 0, insn_fetched_ = 0;
	unsigned cyc_type_ = 7, prev_status_ = 7;
	uint8_t cyc_data_ = 0xff;
	int phase_ = 1;
	bool halted_ = false;
};

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	const char *file = nullptr;
	bool verbose = false;
	size_t skip = 0, limit = SIZE_MAX;
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-v"))
			verbose = true;
		else if (!strcmp(argv[i], "-s") && i + 1 < argc)
			skip = atoi(argv[++i]);
		else if (!strcmp(argv[i], "-n") && i + 1 < argc)
			limit = atoi(argv[++i]);
		else if (argv[i][0] != '+')
			file = argv[i];
	}
	std::vector<Test> tests;
	if (!file || !load_tests(file, tests)) {
		fprintf(stderr, "usage: %s TESTS.sst [-v] [-s SKIP] [-n COUNT]\n", argv[0]);
		return 2;
	}

	Harness h;
	h.verbose = verbose;
	size_t run = 0, failed = 0;
	for (size_t i = skip; i < tests.size() && run < limit; i++, run++) {
		if (verbose)
			printf("%zu: %s\n", i, tests[i].name.c_str());
		std::string diff = h.run(tests[i]);
		if (!diff.empty()) {
			if (failed < 10)
				printf("FAIL %zu %s:%s\n", i, tests[i].name.c_str(), diff.c_str());
			failed++;
		}
	}
	printf("%zu/%zu passed\n", run - failed, run);
	return failed ? 1 : 0;
}
