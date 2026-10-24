// The AT's CMOS RAM (the MC146818's 64 bytes, machines/at) kept in a file,
// as the battery would: loaded when pc-run starts the machine, the clock set
// from Linux's, saved whenever the settings change and on exit.
#pragma once

#include <cstdint>
#include <ctime>
#include <string>
#include <vector>

#include "shell.h"

namespace pc {

constexpr unsigned CMOS_BYTES = 64;
constexpr uint32_t CMOS_LOAD = 0x3000;      // in the load port's font space

// The CMOS RAM as the machine has it (MACH_PEEK)
std::vector<uint8_t> cmos_read(Regs &regs);

// Into the machine (the load port)
void cmos_write(Regs &regs, const std::vector<uint8_t> &cmos);

// Sets the time and date bytes (0-9, century 32h) to t, in the format
// register B selects (BCD or binary, 24 or 12 hours)
void cmos_set_time(std::vector<uint8_t> &cmos, const std::tm &t);

// Whether the settings differ (the clock and status registers 0-0Dh, which
// change by themselves, are not settings)
bool cmos_settings_differ(const std::vector<uint8_t> &a, const std::vector<uint8_t> &b);

class CmosKeeper {
public:
	explicit CmosKeeper(std::string path) : path_(std::move(path)) {}

	// At bring-up (machine in reset): the file's contents if there is one,
	// else what the machine has (its defaults), with the time of day
	void start(Regs &regs);
	// Saves when the settings changed (call every few seconds)
	void poll(Regs &regs);
	// Saves if changed (on exit)
	void stop(Regs &regs) { poll(regs); }

private:
	std::string path_;
	std::vector<uint8_t> saved_;
};

}  // namespace pc
