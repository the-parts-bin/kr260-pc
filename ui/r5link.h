// Request/reply messaging with an R5 core over its "rpmsg-raw" channel.
#pragma once

#include <string>

class R5Link {
public:
	// core_node: the core's remoteproc device name, e.g. "ffe90000.r5f"
	explicit R5Link(std::string core_node) : core_(std::move(core_node)) {}

	// Sends cmd and waits up to timeout_ms for the reply. The device is
	// opened per call (rpmsg char devices allow one opener at a time), so
	// tools like r5msg can still talk to the core in between.
	bool transact(const std::string &cmd, std::string &reply, int timeout_ms = 200);

private:
	// /dev/rpmsgN numbers follow start order; find this core's by sysfs path
	std::string find_device() const;

	std::string core_;
};
