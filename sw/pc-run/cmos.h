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
// ... to Linux's clock now, in UTC or local time
void cmos_set_now(std::vector<uint8_t> &cmos, bool utc);

// Sets the extended memory size (17h-18h, and 30h-31h, which the BIOS's
// count sets) and the checksum over 10h-2Dh (2Eh-2Fh)
void cmos_set_memory(std::vector<uint8_t> &cmos, unsigned ext_kb);

// Sets the diskette drives (types 10h, equipment byte 14h) to their number
// (0-2): a drive added gets drive A's type (360K if none), one removed type
// 0. And the checksum. The IBM AT's POST reports 162 when the drives it
// finds differ.
void cmos_set_floppies(std::vector<uint8_t> &cmos, unsigned floppies);

// Sets the hard disk types (12h, 19h-1Ah) to those of the primary channel's
// disks (bit 0 the master, bit 1 the slave): type 47 or none, and the
// checksum. SeaBIOS finds its disks itself and leaves 12h alone, but Windows
// 9x's ESDI_506.PDR drops a primary disk that 12h does not have (then C: is
// in MS-DOS compatibility mode).
void cmos_set_disks(std::vector<uint8_t> &cmos, unsigned disks);

// Whether the settings differ (the clock and status registers 0-0Dh, which
// change by themselves, are not settings)
bool cmos_settings_differ(const std::vector<uint8_t> &a, const std::vector<uint8_t> &b);

class CmosKeeper {
public:
	// ext_kb, floppies: the extended memory and the diskette drives to set
	// at each start (-1: as they are); utc: the clock in UTC (else local
	// time, as DOS and Windows keep it); disks: the hard disks to set
	// (cmos_set_disks; -1: as they are, an AT BIOS's setup has their types)
	explicit CmosKeeper(std::string path, int ext_kb = -1, int floppies = -1, bool utc = false,
			    int disks = -1)
		: path_(std::move(path)), ext_kb_(ext_kb), floppies_(floppies), utc_(utc), disks_(disks) {}

	// At bring-up (machine in reset): the file's contents if there is one,
	// else what the machine has (its defaults), with the time of day and
	// the memory size and the diskette drives
	void start(Regs &regs);
	// Saves when the settings changed (call every few seconds)
	void poll(Regs &regs);
	// Saves if changed (on exit)
	void stop(Regs &regs) { poll(regs); }

private:
	std::string path_;
	int ext_kb_;
	int floppies_;
	bool utc_;
	int disks_;
	std::vector<uint8_t> saved_;
};

}  // namespace pc
