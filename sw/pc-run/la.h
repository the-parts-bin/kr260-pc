// The AT machines' logic analyzer (rtl/common/logic_analyzer.sv, its probe
// sets in machines/at/at_machine.sv): armed through the load port, read
// back through MACH_PEEK. pc-run's control socket drives it ("la ...").
//
// A dump file, for tools/la/ladecode.py: "PCLA", then little-endian u32s:
// the format version (1), the probe set, the number of entries, the
// trigger's entry (its index in the file; the number of entries if there
// was none); then the entries, oldest first, 12 bytes each: the probes
// (u64) and the machine clocks since the entry before (u32, 1-255); an
// entry with clocks 0 is a gap: no probes, its clocks in the probes' bits
// 31:0.
#pragma once

#include <cstdint>
#include <string>

#include "shell.h"

namespace pc {

constexpr uint32_t LA_LOAD = 0x5000;        // in the load port's font space

struct LaConfig {
	unsigned set = 0;       // 0 cpu, 1 isa, 2 pc, 3 dma, 4 cpu32
	bool every = false;     // an entry each clock, not only on a change
	uint64_t match = 0, mask = 0;   // the trigger (mask 0: at once)
	uint64_t qmask = 0;     // only entries equal to match here (0: all)
	unsigned post = 1000;   // entries after the trigger
};

struct LaStatus {
	bool done, triggered, armed, wrapped;
	unsigned entries;       // the ring's size
	unsigned set;
	bool every;
	unsigned next;          // the next entry's index
	unsigned trigger;       // the trigger's entry's index
};

// The probe set's number for a name (cpu isa pc dma cpu32, or 0-4); -1 if none
int la_set(const std::string &name);

void la_arm(Regs &regs, const LaConfig &cfg);
void la_force(Regs &regs);     // the trigger now
void la_stop(Regs &regs);
LaStatus la_status(Regs &regs);
// "armed|triggered|done|stopped set=NAME entries=N next=N trigger=N"
std::string la_describe(const LaStatus &s);

// Writes what the ring holds to path (see above); false with err if not
bool la_dump(Regs &regs, const std::string &path, std::string &err);

}  // namespace pc
