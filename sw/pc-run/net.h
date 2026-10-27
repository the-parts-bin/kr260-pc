// The AT's NE2000 (rtl/io/ne2000.sv): its wire. The card's frames come
// through the disk mailbox as network events (BLK_REQ bit 8, BLK_EXT0
// [7:4] = 1): a frame it transmits, or a request for a received one, which
// waits here (MACH_CFG4 [8] says there is one). The frames go to and come
// from a TAP device (Linux bridges or routes it), or with loopback straight
// back (tests). Shared with the simulation testbench (sim/xt/tb_xt.cpp).
#pragma once

#include <cstdint>
#include <deque>
#include <string>
#include <vector>

namespace pc {

// An event (BLK_EXT1:BLK_EXT0)
struct NetEvent {
	enum Type { Transmit = 0, Receive = 1 } type;
	unsigned length;        // a transmitted frame's

	static bool is_net(uint64_t ext) { return (ext >> 4 & 15) == 1; }
	static NetEvent decode(uint64_t ext);
};

class NetService {
public:
	static constexpr unsigned MAX_FRAME = 1514;   // without the CRC
	static constexpr unsigned MIN_FRAME = 60;
	static constexpr size_t QUEUE = 64;           // received frames that wait

	~NetService();
	// A TAP device, created if need be and brought up: NAME, or NAME@BRIDGE
	// to add it to that bridge (which Linux has set up)
	bool open_tap(const std::string &spec, std::string &err);
	// Transmitted frames are received
	void set_loopback(bool on) { loopback_ = on; }
	int fd() const { return fd_; }

	// Reads what the TAP device has into the queue
	void pump();
	// Queues a frame for the card (padded to the minimum)
	void deliver(const uint8_t *frame, size_t n);
	bool waiting() const { return !rx_.empty(); }

	// An event: a transmitted frame in buf, or a waiting frame into buf.
	// Returns the response's first word (a received frame's length, 0 none).
	uint32_t handle(const NetEvent &ev, uint8_t *buf);

	uint64_t sent() const { return sent_; }
	uint64_t received() const { return received_; }
	uint64_t dropped() const { return dropped_; }

private:
	int fd_ = -1;
	bool loopback_ = false;
	std::deque<std::vector<uint8_t>> rx_;
	uint64_t sent_ = 0, received_ = 0, dropped_ = 0;
};

}  // namespace pc
