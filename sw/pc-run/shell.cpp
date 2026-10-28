#include "shell.h"

#include <dirent.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>

namespace pc {

namespace {

bool read_u64(const std::string &path, uint64_t &v)
{
	FILE *f = fopen(path.c_str(), "r");
	if (!f)
		return false;
	unsigned long long x;
	bool ok = fscanf(f, "%lli", (long long *)&x) == 1;
	fclose(f);
	v = x;
	return ok;
}

}  // namespace

UioShell::~UioShell()
{
	if (regs_)
		munmap((void *)regs_, regs_size_);
	if (buf_)
		munmap(buf_, buf_size_);
	if (fd_ >= 0)
		::close(fd_);
}

bool UioShell::open(std::string &err)
{
	std::string uio;
	if (DIR *d = opendir("/sys/class/uio")) {
		while (dirent *e = readdir(d)) {
			if (strncmp(e->d_name, "uio", 3))
				continue;
			std::string base = std::string("/sys/class/uio/") + e->d_name;
			char name[64] = "";
			if (FILE *f = fopen((base + "/name").c_str(), "r")) {
				if (!fgets(name, sizeof(name), f))
					name[0] = 0;
				fclose(f);
			}
			if (!strncmp(name, "pcshell", 7)) {
				uio = e->d_name;
				break;
			}
		}
		closedir(d);
	}
	if (uio.empty()) {
		err = "pcshell UIO device not found (bitstream or driver not loaded?)";
		return false;
	}

	std::string maps = "/sys/class/uio/" + uio + "/maps/";
	if (!read_u64(maps + "map0/size", regs_size_) || !read_u64(maps + "map1/addr", buf_phys_) ||
	    !read_u64(maps + "map1/size", buf_size_)) {
		err = "cannot read the UIO maps of " + uio;
		return false;
	}

	int fd = ::open(("/dev/" + uio).c_str(), O_RDWR | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) {
		err = "/dev/" + uio + ": " + strerror(errno);
		return false;
	}
	long page = sysconf(_SC_PAGESIZE);
	void *r = mmap(nullptr, regs_size_, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	void *b = mmap(nullptr, buf_size_, PROT_READ | PROT_WRITE, MAP_SHARED, fd, page);
	fd_ = fd;
	if (r == MAP_FAILED || b == MAP_FAILED) {
		err = std::string("mmap: ") + strerror(errno);
		return false;
	}
	regs_ = static_cast<volatile uint32_t *>(r);
	buf_ = static_cast<uint8_t *>(b);

	if (read(reg::ID) != reg::SHELL_ID) {
		err = "unexpected shell ID";
		return false;
	}
	// The interrupt, if the driver has one (writing 1 unmasks it)
	uint32_t one = 1;
	irq_ = ::write(fd_, &one, sizeof one) == sizeof one;
	return true;
}

bool UioShell::irq_take()
{
	uint32_t count;
	return irq_ && ::read(fd_, &count, sizeof count) == sizeof count;
}

void UioShell::irq_arm()
{
	uint32_t one = 1;
	if (irq_ && ::write(fd_, &one, sizeof one) != sizeof one)
		irq_ = false;
}

}  // namespace pc
