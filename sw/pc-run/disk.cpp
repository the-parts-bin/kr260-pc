#include "disk.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>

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

bool DiskService::poll(Regs &regs)
{
	uint32_t req = regs.read(reg::BLK_REQ);
	if (!(req & 1))
		return false;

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
	return true;
}

}  // namespace pc
