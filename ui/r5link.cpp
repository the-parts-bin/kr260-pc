#include "r5link.h"

#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdlib.h>
#include <unistd.h>

#include <cctype>
#include <cstring>

std::string R5Link::find_device() const
{
	DIR *dir = opendir("/sys/class/rpmsg");
	if (!dir)
		return {};

	std::string dev;
	while (dirent *e = readdir(dir)) {
		// char devices are rpmsgN (not rpmsg_ctrlN)
		if (std::strncmp(e->d_name, "rpmsg", 5) != 0 || !std::isdigit(e->d_name[5]))
			continue;
		std::string link = std::string("/sys/class/rpmsg/") + e->d_name;
		char path[PATH_MAX];
		if (realpath(link.c_str(), path) && std::strstr(path, ("/" + core_ + "/").c_str())) {
			dev = std::string("/dev/") + e->d_name;
			break;
		}
	}
	closedir(dir);
	return dev;
}

bool R5Link::transact(const std::string &cmd, std::string &reply, int timeout_ms)
{
	std::string dev = find_device();
	if (dev.empty())
		return false;

	int fd = open(dev.c_str(), O_RDWR | O_CLOEXEC);
	if (fd < 0)
		return false;

	bool ok = false;
	if (write(fd, cmd.data(), cmd.size()) == static_cast<ssize_t>(cmd.size())) {
		pollfd p = { fd, POLLIN, 0 };
		if (poll(&p, 1, timeout_ms) == 1 && (p.revents & POLLIN)) {
			char buf[512];
			ssize_t n = read(fd, buf, sizeof(buf));
			if (n > 0) {
				reply.assign(buf, static_cast<size_t>(n));
				ok = true;
			}
		}
	}
	close(fd);
	return ok;
}
