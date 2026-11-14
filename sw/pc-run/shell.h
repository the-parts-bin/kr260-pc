// Access to the PC platform shell's registers (core/rtl/shell_regs.sv).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace pc {

namespace reg {
enum : uint32_t {
	ID = 0x000, VERSION = 0x004, CTRL = 0x008, STATUS = 0x00c,
	FB_LO = 0x010, FB_HI = 0x014,
	IN0 = 0x080, IN1 = 0x084, OUT0 = 0x088, OUT1 = 0x08c, CHAN_STATUS = 0x090,
	BLK_REQ = 0x0a0, BLK_LBA = 0x0a4, BLK_DONE = 0x0a8,
	MACH_CTRL = 0x0b0, MACH_CFG0 = 0x0b4, MACH_CFG1 = 0x0b8, MACH_STATUS = 0x0bc,
	MACH_CFG2 = 0x0d0, MACH_CFG3 = 0x0d4,
	MEM_LO = 0x0d8, MEM_HI = 0x0dc,		// guest RAM in DDR (rtl/mem/ddr_port.sv)
	MACH_PEEK_ADDR = 0x0e0, MACH_PEEK_DATA = 0x0e4,	// machine state (AT: CMOS RAM)
	MACH_CFG4 = 0x0e8,				// AT: [3:0] the IDE drives present, [9] VGA only
	BLK_EXT0 = 0x0f0, BLK_EXT1 = 0x0f4,		// an IDE event
	BLK_RESP0 = 0x0f8, BLK_RESP1 = 0x0fc, BLK_RESP2 = 0x100,	// its response
	IRQ_ENABLE = 0x104, IRQ_STATUS = 0x108,	// the interrupt's sources
	CD_PCM = 0x110, CD_STATUS = 0x114,	// CD audio: a sample in; [11:0] room (samples)
	LD_ADDR = 0x0c0, LD_DATA = 0x0c4, LD_STATUS = 0x0c8,
	BLK_BUF = 0x1000,   // 4 KiB sector buffer
};
constexpr uint32_t SHELL_ID = 0x50435348;
}  // namespace reg

class Regs {
public:
	virtual ~Regs() = default;
	virtual uint32_t read(uint32_t off) = 0;
	virtual void write(uint32_t off, uint32_t v) = 0;
};

// The shell through its UIO device (sw/kmod/pcshell.c)
class UioShell : public Regs {
public:
	~UioShell() override;
	bool open(std::string &err);

	uint32_t read(uint32_t off) override { return regs_[off / 4]; }
	void write(uint32_t off, uint32_t v) override { regs_[off / 4] = v; }

	uint8_t *buffer() const { return buf_; }

	// The shell's interrupt (UIO; IRQ_ENABLE picks its sources): its fd for
	// poll() (-1: none, poll the registers), taking it (true if it fired)
	// and unmasking it again once everything pending is handled
	int irq_fd() const { return irq_ ? fd_ : -1; }
	bool irq_take();
	void irq_arm();
	uint64_t buffer_phys() const { return buf_phys_; }
	uint64_t buffer_size() const { return buf_size_; }

private:
	volatile uint32_t *regs_ = nullptr;
	int fd_ = -1;
	bool irq_ = false;
	uint8_t *buf_ = nullptr;
	uint64_t regs_size_ = 0, buf_phys_ = 0, buf_size_ = 0;
};

}  // namespace pc
