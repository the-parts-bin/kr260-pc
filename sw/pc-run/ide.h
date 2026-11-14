// The AT's IDE drives (rtl/storage/ide_chan.sv): the channels' hardware
// keeps the registers and moves the data; every command is decided here.
// Four positions (primary master, slave, secondary master, slave), each
// empty, an ATA hard disk or an ATAPI CD-ROM, set at run time.
//
// The hardware's events come through the disk mailbox (BLK_REQ bit 8,
// BLK_EXT0/1); handle() answers one with a response (BLK_RESP0-2) and moves
// data through the 4 KiB buffer. Shared with the simulation testbench
// (sim/xt/tb_xt.cpp), which has its own way to the buffer.
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <string>

#include "disk.h"

namespace pc {

constexpr unsigned IDE_SLOTS = 4;
constexpr unsigned IDE_BUF = 4096;

enum class IdeKind { None, Disk, Cdrom };

// An event (BLK_EXT1:BLK_EXT0)
struct IdeEvent {
	enum Type { Command = 0, Out = 1, In = 2, Reset = 3 } type;
	unsigned drive, chan;
	uint8_t command, features, count, sect, cyl_lo, cyl_hi, drvhead;

	static IdeEvent decode(uint64_t ext);
	unsigned slot() const { return chan * 2 + drive; }
};

// A response (BLK_RESP2:1:0)
struct IdeResponse {
	enum Phase { Done = 0, In = 1, Out = 2 };
	uint8_t status = 0, error = 0, count = 0, sect = 0, cyl_lo = 0, cyl_hi = 0;
	Phase phase = Done;
	bool irq = false, atapi = false, byte_mode = false;
	unsigned bytes = 0, block = 0;

	void encode(uint32_t w[3]) const;
};

class IdeService {
public:
	IdeService();
	~IdeService();

	// A drive at slot 0-3 (CD-ROMs: the image is the disc, null none)
	void attach(unsigned slot, IdeKind kind, std::unique_ptr<DiskImage> image);
	void detach(unsigned slot);
	// A CD-ROM's disc changes (UNIT ATTENTION)
	void change_disc(unsigned slot, std::unique_ptr<DiskImage> image);
	IdeKind kind(unsigned slot) const;
	DiskImage *image(unsigned slot) const;
	// The positions with a drive (MACH_CFG4 [3:0])
	uint32_t present() const;

	IdeResponse handle(const IdeEvent &ev, uint8_t *buf);

	// CD audio for the speakers: N stereo samples (44.1 kHz, left and right
	// interleaved) from a drive playing, advancing its play; false (nothing
	// written) when no drive plays. The caller paces it (the shell's FIFO).
	bool audio_fill(int16_t *lr, unsigned n);

	struct Drive;
private:
	std::array<std::unique_ptr<Drive>, IDE_SLOTS> drives_;
};

// Slot names: pm ps sm ss (primary master ...); -1 if none
int ide_slot(const std::string &name);
extern const char *const IDE_SLOT_NAMES[IDE_SLOTS];

}  // namespace pc
