#include "disk.h"
#include "ide.h"
#include "net.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>

namespace pc {

DiskImage::~DiskImage()
{
	if (fd_ >= 0)
		::close(fd_);
}

bool DiskImage::open(const std::string &path, bool read_only, std::string &err)
{
	path_ = path;
	read_only_ = read_only;
	fd_ = ::open(path.c_str(), read_only ? O_RDONLY : O_RDWR);
	if (fd_ < 0 && !read_only && errno == EACCES) {
		read_only_ = true;
		fd_ = ::open(path.c_str(), O_RDONLY);
	}
	if (fd_ < 0) {
		err = path + ": " + strerror(errno);
		return false;
	}
	struct stat st;
	if (fstat(fd_, &st)) {
		err = path + ": " + strerror(errno);
		return false;
	}
	uint64_t size = st.st_size;

	// Fixed VHD: a footer starting with "conectix" in the last sector
	if (size >= SECTOR && size % SECTOR == 0) {
		char cookie[8];
		if (pread(fd_, cookie, 8, size - SECTOR) == 8 && !memcmp(cookie, "conectix", 8))
			size -= SECTOR;
	}
	sectors_ = size / SECTOR;
	return true;
}

bool DiskImage::read(uint64_t lba, unsigned count, uint8_t *data)
{
	if (lba + count > sectors_)
		return false;
	size_t n = size_t(count) * SECTOR;
	return pread(fd_, data, n, lba * SECTOR) == ssize_t(n);
}

bool DiskImage::write(uint64_t lba, unsigned count, const uint8_t *data)
{
	if (read_only_ || lba + count > sectors_)
		return false;
	size_t n = size_t(count) * SECTOR;
	return pwrite(fd_, data, n, lba * SECTOR) == ssize_t(n);
}

void DiskService::attach(unsigned dev, std::unique_ptr<DiskImage> image)
{
	if (dev < DEVICES)
		images_[dev] = std::move(image);
}

void DiskService::detach(unsigned dev)
{
	if (dev < DEVICES)
		images_[dev].reset();
}

// An IDE event: the buffer to the service (data out), its answer back
bool DiskService::poll_ide(Regs &regs)
{
	IdeEvent ev = IdeEvent::decode(uint64_t(regs.read(reg::BLK_EXT1)) << 32 | regs.read(reg::BLK_EXT0));
	uint8_t buf[IDE_BUF] = {};
	if (ev.type == IdeEvent::Out)
		for (unsigned w = 0; w < IDE_BUF / 4; w++) {
			uint32_t v = regs.read(reg::BLK_BUF + 4 * w);
			memcpy(&buf[4 * w], &v, 4);
		}
	IdeResponse r;
	if (ide_) {
		r = ide_->handle(ev, buf);
	} else {
		r.status = 0;
	}
	if (r.phase == IdeResponse::In)
		for (unsigned w = 0; w < (r.bytes + 3) / 4; w++) {
			uint32_t v;
			memcpy(&v, &buf[4 * w], 4);
			regs.write(reg::BLK_BUF + 4 * w, v);
		}
	uint32_t resp[3];
	r.encode(resp);
	regs.write(reg::BLK_RESP0, resp[0]);
	regs.write(reg::BLK_RESP1, resp[1]);
	regs.write(reg::BLK_RESP2, resp[2]);
	regs.write(reg::BLK_DONE, 0);
	requests_++;
	return true;
}

bool DiskService::poll_net(Regs &regs)
{
	NetEvent ev = NetEvent::decode(uint64_t(regs.read(reg::BLK_EXT1)) << 32 | regs.read(reg::BLK_EXT0));
	uint8_t buf[IDE_BUF] = {};
	if (ev.type == NetEvent::Transmit)
		for (unsigned w = 0; w < (ev.length + 3) / 4; w++) {
			uint32_t v = regs.read(reg::BLK_BUF + 4 * w);
			memcpy(&buf[4 * w], &v, 4);
		}
	uint32_t n = net_ ? net_->handle(ev, buf) : 0;
	for (unsigned w = 0; w < (n + 3) / 4; w++) {
		uint32_t v;
		memcpy(&v, &buf[4 * w], 4);
		regs.write(reg::BLK_BUF + 4 * w, v);
	}
	regs.write(reg::BLK_RESP0, n);
	regs.write(reg::BLK_RESP1, 0);
	regs.write(reg::BLK_RESP2, 0);
	regs.write(reg::BLK_DONE, 0);
	requests_++;
	return true;
}

bool DiskService::poll(Regs &regs)
{
	uint32_t req = regs.read(reg::BLK_REQ);
	if (!(req & 1))
		return false;
	if (req & 0x100)
		return NetEvent::is_net(regs.read(reg::BLK_EXT0)) ? poll_net(regs) : poll_ide(regs);

	bool write = req & 2;
	unsigned dev = req >> 2 & 3, count = req >> 4 & 15;
	uint64_t lba = regs.read(reg::BLK_LBA);
	DiskImage *img = images_[dev].get();
	uint8_t data[8 * SECTOR];
	bool ok = img && count >= 1 && count <= 8;

	if (ok && write) {
		for (unsigned w = 0; w < count * SECTOR / 4; w++) {
			uint32_t v = regs.read(reg::BLK_BUF + 4 * w);
			memcpy(&data[4 * w], &v, 4);
		}
		ok = img->write(lba, count, data);
	} else if (ok) {
		ok = img->read(lba, count, data);
		if (ok) {
			for (unsigned w = 0; w < count * SECTOR / 4; w++) {
				uint32_t v;
				memcpy(&v, &data[4 * w], 4);
				regs.write(reg::BLK_BUF + 4 * w, v);
			}
		}
	}

	regs.write(reg::BLK_DONE, ok ? 0 : 1);
	requests_++;
	errors_ += !ok;
	log_request(dev, write, lba, count, ok, data);
	return true;
}

// PC_DISK_LOG=FILE: a line per mailbox sector request (debugging the
// machines' disk timing): monotonic microseconds, device, r/w, LBA, count,
// ok, and an FNV-1a hash of the data
void DiskService::log_request(unsigned dev, bool write, uint64_t lba, unsigned count, bool ok,
			      const uint8_t *data)
{
	static FILE *f = [] {
		const char *p = getenv("PC_DISK_LOG");
		return p && *p ? fopen(p, "a") : nullptr;
	}();
	if (!f)
		return;
	uint32_t h = 2166136261u;
	for (unsigned i = 0; ok && count <= 8 && i < count * SECTOR; i++)
		h = (h ^ data[i]) * 16777619u;
	timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	fprintf(f, "%lld %u %c %llu %u %d %08x\n",
		(long long)t.tv_sec * 1000000 + t.tv_nsec / 1000, dev, write ? 'w' : 'r',
		(unsigned long long)lba, count, ok, h);
	fflush(f);
}

}  // namespace pc
