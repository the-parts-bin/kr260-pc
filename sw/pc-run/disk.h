// Disk images served to the machine's disk controllers through the shell's
// disk mailbox (rtl/io/blk_mailbox.sv).
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <string>

#include "shell.h"

namespace pc {

constexpr unsigned SECTOR = 512;
class IdeService;
class NetService;

// A raw image (IMG/IMA) or a fixed VHD (raw data followed by a 512-byte
// footer, which is not part of the disk).
class DiskImage {
public:
	~DiskImage();
	bool open(const std::string &path, bool read_only, std::string &err);

	uint64_t sectors() const { return sectors_; }
	bool read_only() const { return read_only_; }
	const std::string &path() const { return path_; }

	bool read(uint64_t lba, unsigned count, uint8_t *data);
	bool write(uint64_t lba, unsigned count, const uint8_t *data);

private:
	int fd_ = -1;
	uint64_t sectors_ = 0;
	bool read_only_ = false;
	std::string path_;
};

// Answers the mailbox's requests. Devices are numbered as the machine's
// controllers number them (0-3).
class DiskService {
public:
	static constexpr unsigned DEVICES = 4;

	void attach(unsigned dev, std::unique_ptr<DiskImage> image);
	void detach(unsigned dev);
	DiskImage *image(unsigned dev) const { return dev < DEVICES ? images_[dev].get() : nullptr; }

	// The AT's IDE drives: the mailbox's IDE events go to them
	void set_ide(IdeService *ide) { ide_ = ide; }
	// The AT's NE2000: the network events go to its wire
	void set_net(NetService *net) { net_ = net; }

	// Handles the pending request, if there is one; returns whether there
	// was. Requests for missing devices or sectors fail (BLK_DONE error).
	bool poll(Regs &regs);

	uint64_t requests() const { return requests_; }
	uint64_t errors() const { return errors_; }

private:
	std::array<std::unique_ptr<DiskImage>, DEVICES> images_;
	IdeService *ide_ = nullptr;
	NetService *net_ = nullptr;
	bool poll_ide(Regs &regs);
	bool poll_net(Regs &regs);
	void log_request(unsigned dev, bool write, uint64_t lba, unsigned count, bool ok,
			 const uint8_t *data);
	uint64_t requests_ = 0, errors_ = 0;
};

}  // namespace pc
