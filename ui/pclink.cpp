#include "pclink.h"

#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace {

const char *const DRIVE_NAMES[PcLink::DRIVES] = { "fd0", "fd1", "hd0", "hd1", "cd" };

// Words of a line; a word may be "quoted" (as pc-run quotes paths)
std::vector<std::string> split_words(const std::string &line)
{
	std::vector<std::string> words;
	size_t i = 0;
	while (i < line.size()) {
		if (line[i] == ' ') {
			i++;
			continue;
		}
		size_t end;
		if (line[i] == '"') {
			end = line.find('"', i + 1);
			if (end == std::string::npos)
				end = line.size();
			words.push_back(line.substr(i + 1, end - i - 1));
			i = end + 1;
		} else {
			end = line.find(' ', i);
			if (end == std::string::npos)
				end = line.size();
			words.push_back(line.substr(i, end - i));
			i = end;
		}
	}
	return words;
}

std::string quote(const std::string &w)
{
	return '"' + w + '"';
}

}  // namespace

PcLink::~PcLink()
{
	disconnect();
}

void PcLink::disconnect()
{
	if (fd_ >= 0)
		close(fd_);
	fd_ = -1;
	in_.clear();
	menu_ = false;
	floppies_ = 0;
	composite_ = false;
	has_cd_ = false;
	for (int d = 0; d < DRIVES; d++) {
		image_[d].clear();
		read_only_[d] = false;
	}
}

void PcLink::poll(uint32_t now_ms)
{
	if (fd_ < 0) {
		if (tried_ && now_ms - last_try_ < 1000)
			return;
		tried_ = true;
		last_try_ = now_ms;
		sockaddr_un addr = {};
		addr.sun_family = AF_UNIX;
		std::strncpy(addr.sun_path, path_.c_str(), sizeof(addr.sun_path) - 1);
		int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
		if (fd < 0)
			return;
		if (connect(fd, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) < 0) {
			close(fd);
			return;
		}
		fd_ = fd;
	}

	char buf[1024];
	ssize_t n;
	while ((n = read(fd_, buf, sizeof(buf))) > 0)
		in_.append(buf, n);
	if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
		disconnect();
		return;
	}
	for (size_t nl; (nl = in_.find('\n')) != std::string::npos;) {
		std::string line = in_.substr(0, nl);
		in_.erase(0, nl + 1);
		handle(line);
	}
}

void PcLink::handle(const std::string &line)
{
	std::vector<std::string> w = split_words(line);
	if (w.empty())
		return;
	if (w[0] == "menu" && w.size() == 2) {
		menu_ = w[1] == "1";
	} else if (w[0] == "picture" && w.size() == 3) {
		saturation_ = std::atoi(w[1].c_str());
		hue_ = std::atoi(w[2].c_str());
	} else if (w[0] == "monitor" && w.size() == 2) {
		composite_ = w[1] == "composite";
	} else if (w[0] == "display" && w.size() == 2) {
		vga_only_ = w[1] == "vga";
	} else if (w[0] == "floppies" && w.size() == 2) {
		floppies_ = std::atoi(w[1].c_str());
	} else if (w[0] == "drive" && w.size() >= 3) {
		for (int d = 0; d < DRIVES; d++) {
			if (w[1] != DRIVE_NAMES[d])
				continue;
			image_[d] = w.size() >= 4 ? w[3] : "";
			read_only_[d] = w[2] == "ro";
			if (d == CD)
				has_cd_ = true;
		}
	} else if (w[0] == "error") {
		error_ = line.substr(6);
	}
}

void PcLink::send(const std::string &line)
{
	if (fd_ < 0)
		return;
	std::string s = line + '\n';
	if (::send(fd_, s.data(), s.size(), MSG_NOSIGNAL) < 0)
		disconnect();
}

void PcLink::insert(int drive, const std::string &path)
{
	send(std::string("insert ") + DRIVE_NAMES[drive] + ' ' + quote(path));
}

void PcLink::eject(int drive)
{
	send(std::string("eject ") + DRIVE_NAMES[drive]);
}

void PcLink::reset()
{
	send("reset");
}

void PcLink::set_composite(bool on)
{
	send(on ? "monitor composite" : "monitor rgb");
}

void PcLink::set_vga_only(bool on)
{
	send(on ? "display vga" : "display auto");
}

void PcLink::set_picture(int saturation, int hue)
{
	send("picture " + std::to_string(saturation) + ' ' + std::to_string(hue));
	saturation_ = saturation;   // at once, for the sliders
	hue_ = hue;
}

void PcLink::set_menu(bool on)
{
	send(on ? "menu 1" : "menu 0");
	menu_ = on;     // at once, rather than one round trip later
}
