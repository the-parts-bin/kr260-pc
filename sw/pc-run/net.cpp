#include "net.h"

#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/if.h>
#include <linux/if_tun.h>
#include <linux/sockios.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#endif

namespace pc {

NetEvent NetEvent::decode(uint64_t ext)
{
	NetEvent ev;
	ev.type = Type(ext & 3);
	ev.length = ext >> 16 & 0xfff;
	return ev;
}

NetService::~NetService()
{
	if (fd_ >= 0)
		close(fd_);
}

bool NetService::open_tap(const std::string &spec, std::string &err)
{
#ifdef __linux__
	size_t at = spec.find('@');
	std::string name = spec.substr(0, at), bridge = at == std::string::npos ? "" : spec.substr(at + 1);
	fd_ = ::open("/dev/net/tun", O_RDWR | O_NONBLOCK | O_CLOEXEC);
	if (fd_ < 0) {
		err = std::string("/dev/net/tun: ") + strerror(errno);
		return false;
	}
	ifreq ifr = {};
	ifr.ifr_flags = IFF_TAP | IFF_NO_PI;
	strncpy(ifr.ifr_name, name.c_str(), IFNAMSIZ - 1);
	if (ioctl(fd_, TUNSETIFF, &ifr) < 0) {
		err = name + ": " + strerror(errno);
		close(fd_);
		fd_ = -1;
		return false;
	}
	// Up, and into the bridge
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
	bool ok = s >= 0 && ioctl(s, SIOCGIFFLAGS, &ifr) == 0;
	ifr.ifr_flags |= IFF_UP;
	ok = ok && ioctl(s, SIOCSIFFLAGS, &ifr) == 0;
	if (!ok)
		err = name + ": up: " + strerror(errno);
	if (ok && !bridge.empty()) {
		ifreq br = {};
		ok = ioctl(s, SIOCGIFINDEX, &ifr) == 0;
		strncpy(br.ifr_name, bridge.c_str(), IFNAMSIZ - 1);
		br.ifr_ifindex = ifr.ifr_ifindex;
		ok = ok && (ioctl(s, SIOCBRADDIF, &br) == 0 || errno == EBUSY);
		if (!ok)
			err = bridge + ": " + strerror(errno);
	}
	if (s >= 0)
		close(s);
	if (!ok) {
		close(fd_);
		fd_ = -1;
	}
	return ok;
#else
	err = spec + ": no TAP devices here";
	return false;
#endif
}

void NetService::pump()
{
	if (fd_ < 0)
		return;
	uint8_t frame[2048];
	for (;;) {
		ssize_t n = read(fd_, frame, sizeof frame);
		if (n <= 0)
			break;
		deliver(frame, size_t(n));
	}
}

void NetService::deliver(const uint8_t *frame, size_t n)
{
	if (n > MAX_FRAME || rx_.size() >= QUEUE) {
		dropped_++;
		return;
	}
	std::vector<uint8_t> f(frame, frame + n);
	if (f.size() < MIN_FRAME)
		f.resize(MIN_FRAME);
	rx_.push_back(std::move(f));
}

uint32_t NetService::handle(const NetEvent &ev, uint8_t *buf)
{
	if (ev.type == NetEvent::Transmit) {
		unsigned n = ev.length;
		if (n == 0 || n > MAX_FRAME)
			return 0;
		sent_++;
		if (loopback_)
			deliver(buf, n);
		else if (fd_ >= 0 && write(fd_, buf, n) != ssize_t(n))
			dropped_++;
		return 0;
	}
	if (rx_.empty())
		return 0;
	const std::vector<uint8_t> &f = rx_.front();
	memcpy(buf, f.data(), f.size());
	uint32_t n = uint32_t(f.size());
	rx_.pop_front();
	received_++;
	return n;
}

}  // namespace pc
