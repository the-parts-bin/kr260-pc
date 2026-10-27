// Host unit tests for net.cpp: the NE2000's events (rtl/io/ne2000.sv) on a
// looped-back wire: make test
#include "net.h"

#include <cstdio>
#include <cstring>

using namespace pc;

namespace {

int failures = 0;

void expect(const char *what, bool ok)
{
	if (!ok) {
		failures++;
		printf("FAIL %s\n", what);
	}
}

}  // namespace

int main()
{
	// The card's encoding: [1:0] event, [7:4] 1, [27:16] length
	uint64_t tx = uint64_t(100) << 16 | 0x10;
	expect("network event", NetEvent::is_net(tx) && !NetEvent::is_net(0x00a0));
	NetEvent ev = NetEvent::decode(tx);
	expect("transmit decoded", ev.type == NetEvent::Transmit && ev.length == 100);
	NetEvent rx = NetEvent::decode(0x11);
	expect("receive decoded", rx.type == NetEvent::Receive);

	NetService net;
	net.set_loopback(true);
	uint8_t buf[4096];
	expect("nothing waits", !net.waiting() && net.handle(rx, buf) == 0);

	// A short frame comes back padded
	for (unsigned i = 0; i < 100; i++)
		buf[i] = uint8_t(i);
	ev.length = 42;
	expect("transmit answers 0", net.handle(ev, buf) == 0);
	expect("it waits", net.waiting());
	memset(buf, 0xee, sizeof buf);
	expect("received padded", net.handle(rx, buf) == NetService::MIN_FRAME);
	expect("its bytes", buf[0] == 0 && buf[41] == 41 && buf[42] == 0 && buf[59] == 0);
	expect("taken", !net.waiting());

	// Too long, or the queue full: dropped
	ev.length = NetService::MAX_FRAME + 1;
	net.handle(ev, buf);
	expect("too long", !net.waiting());
	ev.length = 100;
	for (size_t i = 0; i < NetService::QUEUE + 3; i++)
		net.handle(ev, buf);
	expect("queue full", net.dropped() == 3);
	unsigned n = 0;
	while (net.handle(rx, buf) == 100)
		n++;
	expect("queue order and length", n == NetService::QUEUE);
	expect("counts", net.sent() == 1 + NetService::QUEUE + 3 && net.received() == 1 + NetService::QUEUE);

	if (failures)
		return 1;
	printf("test_net: ok\n");
	return 0;
}
