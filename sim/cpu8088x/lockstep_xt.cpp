// Lockstep of the RTL 8088 (rtl/cpu/cpu8088) against XTCE-Blue's core in
// XTCE-Blue's XT: its BIOS, PIT, PIC, DMA (refresh), PPI and CGA.
//
//   obj/cpu8088x/Vcpu8088_xt [-c CYCLES] [-r REPORT_EVERY]
//
// The reference CPU runs on XTCE-Blue's bus. The RTL core follows it: each
// clock it gets the READY, interrupt line and read data the reference saw
// in that clock. Then the two are compared - the clock's bus activity and
// queue status, the registers, the queue, the microcode pointer, the EU and
// loader states. While they agree, their bus requests are the same, so the
// shared environment is exact for both. The first difference is reported
// with the clocks before it.

#include <array>
#include <cassert>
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
#include "verilated.h"

#define private public
#define protected public
#include "Bus.h"
#include "interpreted_808X/Cpu.h"
#undef private
#undef protected

namespace {

std::unique_ptr<Vcpu8088> t;

void tick()
{
	t->clk = 0;
	t->eval();
	t->clk = 1;
	t->eval();
}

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

CpuBusCycle rtl_cycle()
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

bool same_cycle(const CpuBusCycle &a, const CpuBusCycle &b)
{
	return a.phase == b.phase && a.ale == b.ale && a.address == b.address && a.bus_status == b.bus_status &&
	       a.segment_status == b.segment_status && a.memory_status == b.memory_status &&
	       a.io_status == b.io_status && a.data_valid == b.data_valid && (!a.data_valid || a.data == b.data) &&
	       a.queue_status == b.queue_status && a.queue_byte == b.queue_byte;
}

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	uint64_t max_cycles = 20000000, report = 1000000;
	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		if (a == "-c" && i + 1 < argc)
			max_cycles = strtoull(argv[++i], nullptr, 0);
		else if (a == "-r" && i + 1 < argc)
			report = strtoull(argv[++i], nullptr, 0);
	}

	auto ref = std::make_unique<Cpu<Bus>>();
	ref->reset();
	ref->getBus()->reset();
	ref->setBusCycleCapture(true);

	t.reset(new Vcpu8088);
	t->rst = 1;
	tick();
	t->rst = 0;
	// Start from the reference's state: its reset leaves AX at 0100h (a
	// side effect of its byte order probe); a real 8088's is undefined
	t->ld_en = 1;
	t->ld_reg_we = 1;
	for (int r = 0; r < 32; r++) {
		t->ld_reg = r;
		t->ld_value = ref->registers_[r];
		tick();
	}
	t->ld_reg_we = 0;
	t->ld_en = 0;
	auto finish = [&](int code) {
		t->final();
		t.reset();
		return code;
	};

	std::deque<std::string> history;
	uint64_t instructions = 0, interrupts = 0, waits = 0;
	for (uint64_t n = 0; n < max_cycles; n++) {
		// What the RTL core reads this clock, if it reads: the byte the
		// reference reads in its own T3/Tw
		const bool rtl_reading = (t->bus_state == 3 || t->bus_state == 5) &&
					 t->bus_status != 2 && t->bus_status != 6;
		ref->run_for(1);

		t->ready = ref->ready_;
		t->intr = ref->interrupt_pending_;
		if (rtl_reading)
			t->din = ref->io_read_data_;
		t->ce = 1;
		tick();
		t->ce = 0;

		const CpuBusCycle a = rtl_cycle(), b = ref->getBusCycle();
		if (!ref->ready_)
			waits++;
		if (b.bus_status == 0 && b.phase == TState::T1)
			interrupts++;
		if (t->inst_boundary)
			instructions++;
		history.push_back(std::format("clock {:9}: rtl mc {:04x} st {:2} ld {} | ref mc {:04x} st {:2} ld {} | {}", n,
					      unsigned(t->dbg_mc_ptr), unsigned(t->dbg_mstate),
					      unsigned(t->dbg_loader_state), unsigned(ref->microcode_pointer_),
					      int(ref->state_), ref->loader_state_, fmt_cycle(b)));
		if (history.size() > 12)
			history.pop_front();

		std::string diff;
		if (!same_cycle(a, b))
			diff = std::format("bus cycle: rtl {}", fmt_cycle(a));
		for (int r = 0; r < 32 && diff.empty(); r++)
			if (r != 20 && t->dbg_regs[r] != ref->registers_[r])
				diff = std::format("register {}: rtl {:04x}, ref {:04x}", r, unsigned(t->dbg_regs[r]),
						   unsigned(ref->registers_[r]));
		if (diff.empty() && int(t->dbg_queue_bytes) != ref->queue_bytes_)
			diff = std::format("queue_bytes: rtl {}, ref {}", unsigned(t->dbg_queue_bytes), ref->queue_bytes_);
		if (diff.empty() && t->dbg_mc_ptr != ref->microcode_pointer_)
			diff = "microcode pointer";
		if (diff.empty() && int(t->dbg_mstate) != int(ref->state_))
			diff = "EU state";
		if (diff.empty() && int(t->dbg_loader_state) != ref->loader_state_)
			diff = "loader state";
		if (!diff.empty()) {
			printf("first difference at clock %llu: %s\n", (unsigned long long)n, diff.c_str());
			for (const auto &l : history)
				printf("    %s\n", l.c_str());
			printf("CS:IP %04x:%04x\n", unsigned(ref->registers_[1]), unsigned(ref->getRealIP()));
			return finish(1);
		}
		if (report && (n + 1) % report == 0)
			printf("%llu clocks in step: %llu instructions, %llu interrupt acknowledges, %llu wait clocks, "
			       "CS:IP %04x:%04x\n",
			       (unsigned long long)(n + 1), (unsigned long long)instructions,
			       (unsigned long long)interrupts, (unsigned long long)waits, unsigned(ref->registers_[1]),
			       unsigned(ref->getRealIP()));
	}
	printf("no difference in %llu clocks (%llu instructions, %llu interrupt acknowledges, %llu wait clocks)\n",
	       (unsigned long long)max_cycles, (unsigned long long)instructions, (unsigned long long)interrupts,
	       (unsigned long long)waits);
	return finish(0);
}
