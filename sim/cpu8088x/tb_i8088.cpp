// Cycle-level test of the RTL 8088 (rtl/cpu/cpu8088) on SingleStepTests in the
// MOO format, judged as XTCE-Blue's runner judges its own core: every
// clock's bus activity and queue status, the operand/I/O accesses, the final
// registers, IP and memory.
//
//   obj/cpu8088x/Vcpu8088 [-n N] [-v] [-d] [-i INDEX] FILE.MOO.gz ...
//
// -n: at most N tests per file; -v: every failure's details (default: the
// first three per file); -i: only that test; -d: also run XTCE-Blue's core
// on each test and report the first clock where the two cores' internal
// states differ (registers, queue, microcode pointer, EU and loader state,
// bus cycle).
//
// The RTL core sees XTCE-Blue's SstBus, driven from its bus outputs as the
// C++ core drives it: startAccess at T1, read in T3 (no wait states), write
// at T4.

#include <array>
#include <cassert>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <deque>
#include <format>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

#include "Vcpu8088.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif
#include "verilated.h"

#include "SingleStep.h"
#include "SstComparison.h"
#include "test_support/SstBus.h"

// For -d: XTCE-Blue's core, with its internal state readable
#define private public
#define protected public
#include "interpreted_808X/Cpu.h"
#undef private
#undef protected

namespace {

Register moo_to_register(Moo::REG16 r)
{
	switch (r) {
	case Moo::REG16::AX: return Register::AX;
	case Moo::REG16::BX: return Register::BX;
	case Moo::REG16::CX: return Register::CX;
	case Moo::REG16::DX: return Register::DX;
	case Moo::REG16::CS: return Register::CS;
	case Moo::REG16::SS: return Register::SS;
	case Moo::REG16::DS: return Register::DS;
	case Moo::REG16::ES: return Register::ES;
	case Moo::REG16::SP: return Register::SP;
	case Moo::REG16::BP: return Register::BP;
	case Moo::REG16::SI: return Register::SI;
	case Moo::REG16::DI: return Register::DI;
	case Moo::REG16::IP: return Register::PC;
	default: return Register::FLAGS;
	}
}

struct Harness {
	std::unique_ptr<Vcpu8088> t{ new Vcpu8088 };
	SstBus bus;
#if VM_TRACE
	// Built with --trace: I8088_VCD=FILE writes the waveforms
	std::unique_ptr<VerilatedVcdC> vcd;
	uint64_t vtime = 0;
	Harness()
	{
		if (const char *f = std::getenv("I8088_VCD")) {
			Verilated::traceEverOn(true);
			vcd.reset(new VerilatedVcdC);
			t->trace(vcd.get(), 99);
			vcd->open(f);
		}
	}
	~Harness()
	{
		if (vcd)
			vcd->close();
	}
#endif

	void tick()
	{
		t->clk = 0;
		t->eval();
#if VM_TRACE
		if (vcd)
			vcd->dump(vtime++);
#endif
		t->clk = 1;
		t->eval();
#if VM_TRACE
		if (vcd)
			vcd->dump(vtime++);
#endif
	}

	// One CPU clock, with the bus served as XTCE-Blue's core serves it
	void cpu_clock()
	{
		const unsigned st = t->bus_state;
		const auto status = BusStatus(t->bus_status);
		const bool write = status == BusStatus::MemoryWrite || status == BusStatus::IoWrite;
		if (st == 4 && (BusStatus(t->last_bus_status) == BusStatus::MemoryWrite ||
				BusStatus(t->last_bus_status) == BusStatus::IoWrite))
			bus.write(t->io_data);
		if (st == 1)
			bus.startAccess(t->io_address, status);
		if ((st == 3 || st == 5) && !write)
			t->din = bus.read();
		t->ready = 1;
		t->intr = 0;
		t->ce = 1;
		tick();
		t->ce = 0;
	}

	CpuBusCycle cycle() const
	{
		CpuBusCycle c;
		c.phase = TState(t->cap_phase);
		c.ale = t->cap_ale;
		c.address = t->cap_address;
		c.bus_status = t->cap_bus_status;
		c.segment_status = t->cap_segment_status;
		c.memory_status = t->cap_memory_status;
		c.io_status = t->cap_io_status;
		c.data_valid = t->cap_data_valid;
		c.data = t->cap_data;
		c.queue_status = QueueReadState(t->cap_queue_status);
		c.queue_byte = t->cap_queue_byte;
		return c;
	}

	void load_reg(Register r, uint16_t v)
	{
		t->ld_en = 1;
		t->ld_reg = unsigned(r);
		t->ld_value = v;
		t->ld_reg_we = 1;
		tick();
		t->ld_reg_we = 0;
	}

	void load_queue(uint8_t b)
	{
		t->ld_en = 1;
		t->ld_queue_byte = b;
		t->ld_queue_we = 1;
		tick();
		t->ld_queue_we = 0;
	}
};

std::string fmt_cycle(const CpuBusCycle &c)
{
	static const char *ts[] = { "Ti", "T1", "T2", "T3", "T4", "Tw" };
	static const char *bs[] = { "INTA", "IOR", "IOW", "HALT", "CODE", "MEMR", "MEMW", "PASV" };
	static const char *qs[] = { "-", "F", "E", "S" };
	return std::format("{} {}{:05x} {} seg{} mem{} io{} {}{:02x} q{} {:02x}", ts[unsigned(c.phase) % 6],
			   c.ale ? "A:" : "  ", c.address, bs[c.bus_status & 7], c.segment_status,
			   c.memory_status, c.io_status, c.data_valid ? "D:" : "  ", c.data,
			   qs[unsigned(c.queue_status) & 3], c.queue_byte);
}

bool same_cycle(const CpuBusCycle &a, const CpuBusCycle &b)
{
	return a.phase == b.phase && a.ale == b.ale && a.address == b.address && a.bus_status == b.bus_status &&
	       a.segment_status == b.segment_status && a.memory_status == b.memory_status &&
	       a.io_status == b.io_status && a.data_valid == b.data_valid && (!a.data_valid || a.data == b.data) &&
	       a.queue_status == b.queue_status && a.queue_byte == b.queue_byte;
}

// -d: the first clock where the RTL and XTCE-Blue differ
std::string lockstep_diff(Harness &h, const Moo::Reader::Test &test)
{
	auto ref = std::make_unique<Cpu<SstBus>>();
	ref->reset();
	for (const auto r : Moo::REG16Range())
		ref->setRegister(moo_to_register(r), test.GetInitialRegister(r));
	for (const auto &[a, v] : test.init_state.ram)
		ref->getBus()->ram()[a & 0xfffff] = v;
	const auto prefetched = std::min(test.bytes.size(), test.init_state.queue.bytes.size());
	ref->getBus()->setInstructionFetchBytes(test.bytes.size() - prefetched);
	ref->setPrefetchQueue(test.init_state.queue.bytes);
	ref->setBusCycleCapture(true);

	std::deque<std::string> history;
	for (int n = 0; n < 2000; n++) {
		ref->run_for(1);
		h.cpu_clock();
		const CpuBusCycle a = h.cycle(), b = ref->getBusCycle();
		std::string ctx = std::format("clock {:3}: rtl mc {:03x} st {:2} ld {}  ref mc {:03x} st {:2} ld {}  | {}", n,
					      unsigned(h.t->dbg_mc_ptr), unsigned(h.t->dbg_mstate),
					      unsigned(h.t->dbg_loader_state), unsigned(ref->microcode_pointer_),
					      int(ref->state_), ref->loader_state_, fmt_cycle(b));
		history.push_back(ctx);
		if (history.size() > 8)
			history.pop_front();
		std::string diff;
		if (!same_cycle(a, b))
			diff = std::format("bus cycle: rtl {}", fmt_cycle(a));
		for (int r = 0; r < 32 && diff.empty(); r++)
			if (r != 20 && h.t->dbg_regs[r] != ref->registers_[r])
				diff = std::format("register {}: rtl {:04x}, ref {:04x}", r, unsigned(h.t->dbg_regs[r]),
						   unsigned(ref->registers_[r]));
		if (diff.empty() && int(h.t->dbg_queue_bytes) != ref->queue_bytes_)
			diff = std::format("queue_bytes: rtl {}, ref {}", unsigned(h.t->dbg_queue_bytes), ref->queue_bytes_);
		if (diff.empty() && h.t->dbg_mc_ptr != ref->microcode_pointer_)
			diff = "microcode pointer";
		if (diff.empty() && int(h.t->dbg_mstate) != int(ref->state_))
			diff = "EU state";
		if (diff.empty() && int(h.t->dbg_loader_state) != ref->loader_state_)
			diff = "loader state";
		if (!diff.empty()) {
			std::string out = "first difference at clock " + std::to_string(n) + ": " + diff + "\n";
			for (const auto &l : history)
				out += "    " + l + "\n";
			return out;
		}
		if (ref->getQueueStatus() == QueueReadState::FirstByte && n > 0 &&
		    ref->state_ == 0 && ref->loader_state_ == 3)
			break;
	}
	return "no difference";
}

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	size_t max_tests = 0;
	bool verbose = false, diff = false;
	long only = -1;
	std::vector<std::string> files;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "-n" && i + 1 < argc)
			max_tests = strtoul(argv[++i], nullptr, 0);
		else if (a == "-i" && i + 1 < argc)
			only = strtol(argv[++i], nullptr, 0);
		else if (a == "-v")
			verbose = true;
		else if (a == "-d")
			diff = true;
		else if (a[0] != '+')
			files.push_back(a);
	}
	if (files.empty()) {
		fprintf(stderr, "usage: Vcpu8088 [-n N] [-v] [-d] [-i INDEX] FILE.MOO.gz ...\n");
		return 2;
	}

	Harness h;
	size_t total = 0, passed = 0;
	for (const auto &file : files) {
		Moo::Reader reader;
		reader.AddFromFile(file);
		size_t n = 0, ok = 0, shown = 0;
		for (size_t idx = 0; idx < reader.size(); idx++) {
			const auto &test = *(reader.begin() + idx);
			if (only >= 0 && long(idx) != only)
				continue;
			if (max_tests && n >= max_tests)
				break;
			n++;

			// Setup, as TestRunner::runTest
			h.t->rst = 1;
			h.t->ld_en = 0;
			h.tick();
			h.t->rst = 0;
			h.bus.reset();
			for (const auto r : Moo::REG16Range())
				h.load_reg(moo_to_register(r), test.GetInitialRegister(r));
			for (const auto &[a, v] : test.init_state.ram)
				h.bus.ram()[a & 0xfffff] = v;
			const auto prefetched = std::min(test.bytes.size(), test.init_state.queue.bytes.size());
			h.bus.setInstructionFetchBytes(test.bytes.size() - prefetched);
			h.bus.capture = true;
			for (uint8_t b : test.init_state.queue.bytes)
				h.load_queue(b);
			h.t->ld_en = 0;

			// runSingleStepObserved()
			std::vector<CpuBusCycle> trace;
			size_t bytes_read = 0;
			bool started = false, completed = false;
			for (int cycles = 1; cycles <= 100000; ++cycles) {
				h.cpu_clock();
				const auto status = QueueReadState(h.t->cap_queue_status);
				if (status == QueueReadState::FirstByte && bytes_read >= test.bytes.size()) {
					completed = true;
					break;
				}
				if (status == QueueReadState::FirstByte)
					started = true;
				if (started)
					trace.push_back(h.cycle());
				if (status == QueueReadState::FirstByte || status == QueueReadState::SubsequentByte)
					++bytes_read;
			}

			std::vector<std::string> msgs;
			if (!completed)
				msgs.push_back("timed out waiting for the next instruction's first byte");
			auto [timing, busmsg, queue] = compareSstTrace(test.cycles, trace, false);
			const auto accesses = compareSstAccesses(test.cycles, h.bus.accesses, false);
			if (!accesses.empty())
				busmsg = accesses;
			for (auto *m : { &timing, &busmsg, &queue })
				if (!m->empty())
					msgs.push_back(*m);
			for (const auto r : Moo::REG16Range()) {
				const uint16_t actual = r == Moo::REG16::IP ? uint16_t(h.t->inst_address)
									      : uint16_t(h.t->dbg_regs[unsigned(moo_to_register(r))]);
				if (!matchesSstRegister(test, r, actual))
					msgs.push_back(std::format("{}: expected {:04x}, got {:04x}", Moo::GetRegister16Name(r),
								   test.GetFinalRegister(r, false), actual));
			}
			for (const auto &[a, expected] : test.final_state.ram)
				if (h.bus.ram()[a & 0xfffff] != expected) {
					msgs.push_back(std::format("memory {:05x}: expected {:02x}, got {:02x}", a, expected,
								   h.bus.ram()[a & 0xfffff]));
					break;
				}

			if (msgs.empty()) {
				ok++;
				continue;
			}
			if (verbose || shown < 3) {
				shown++;
				printf("%s [%zu] %s\n", file.substr(file.rfind('/') + 1).c_str(), idx, test.name.c_str());
				for (const auto &m : msgs)
					printf("    %s\n", m.c_str());
				if (diff) {
					// Rerun this test on both cores
					h.t->rst = 1;
					h.tick();
					h.t->rst = 0;
					h.bus.reset();
					for (const auto r : Moo::REG16Range())
						h.load_reg(moo_to_register(r), test.GetInitialRegister(r));
					for (const auto &[a, v] : test.init_state.ram)
						h.bus.ram()[a & 0xfffff] = v;
					h.bus.setInstructionFetchBytes(test.bytes.size() - prefetched);
					for (uint8_t b : test.init_state.queue.bytes)
						h.load_queue(b);
					h.t->ld_en = 0;
					printf("%s", lockstep_diff(h, test).c_str());
				}
			}
		}
		printf("%-14s %5zu/%zu\n", file.substr(file.rfind('/') + 1).c_str(), ok, n);
		total += n;
		passed += ok;
	}
	printf("total: %zu/%zu passed\n", passed, total);
	return passed == total ? 0 : 1;
}
