// The COM port (rtl/serial/uart8250.sv) and the serial mouse behind it as a
// mouse driver sees them: the port found through its scratch register and
// loopback, the mouse's 'M' after power-up, characters a 1200-baud
// character time apart, the interrupts, overrun.
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <memory>

#include "Vtb_serial.h"
#include "verilated.h"

static std::unique_ptr<Vtb_serial> t;
static uint64_t clocks;
static int failures;
static std::deque<uint8_t> host;    // mouse bytes from the host

static constexpr double CLK_HZ = 57272720.0;
static uint64_t ms(double v) { return uint64_t(v * CLK_HZ / 1000.0); }

static void tick()
{
	t->mouse_valid = !host.empty();
	t->mouse_data = host.empty() ? 0 : host.front();
	t->clk = 0;
	t->eval();
	bool take = t->mouse_valid && t->mouse_ready;
	t->clk = 1;
	t->eval();
	if (take)
		host.pop_front();
	clocks++;
}

static void ticks(uint64_t n)
{
	while (n--)
		tick();
}

static uint8_t rd(int a)
{
	t->a = a;
	t->rd = 1;
	ticks(4);
	uint8_t v = t->rdata;
	t->rd = 0;
	ticks(2);
	return v;
}

static void wr(int a, uint8_t v)
{
	t->a = a;
	t->wdata = v;
	t->wr = 1;
	tick();
	t->wr = 0;
	ticks(2);
}

static void check(bool ok, const char *what)
{
	printf("%s: %s\n", ok ? "ok  " : "FAIL", what);
	if (!ok)
		failures++;
}

// Waits for the IRQ line up to max clocks; returns the clocks waited or -1
static long wait_irq(uint64_t max)
{
	for (uint64_t n = 0; n < max; n++) {
		if (t->irq)
			return long(n);
		tick();
	}
	return -1;
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	t = std::make_unique<Vtb_serial>();
	t->rst = 1;
	ticks(10);
	t->rst = 0;
	ticks(10);

	// The port is there: scratch register, IIR with nothing pending
	wr(7, 0x5a);
	check(rd(7) == 0x5a, "scratch register");
	check(rd(2) == 0x01, "IIR: no interrupt");
	check((rd(5) & 0x60) == 0x60, "LSR: transmitter empty");

	// Loopback: the modem control outputs on the status inputs, a
	// character back to the receiver
	wr(4, 0x1a);                    // loop, OUT2, RTS
	check((rd(6) & 0xf0) == 0x90, "loopback: OUT2 to DCD, RTS to CTS");
	wr(3, 0x80);
	wr(0, 1);                       // 115200 baud
	wr(1, 0);
	wr(3, 0x03);                    // 8N1
	wr(0, 0x55);
	ticks(ms(0.2));
	check((rd(5) & 0x01) && rd(0) == 0x55, "loopback: the character comes back");
	check(!(rd(5) & 0x01), "LSR: the read emptied the buffer");
	check(t->tx_valid == 0, "loopback: nothing on the line");

	// The mouse driver: 1200 baud 7N1, receiver interrupt, power on
	wr(4, 0x00);
	rd(6);
	wr(3, 0x80);
	wr(0, 96);
	wr(1, 0);
	wr(3, 0x02);
	wr(1, 0x01);
	host = { 0x40, 0x01, 0x02 };    // dropped: the mouse has no power
	ticks(ms(1));
	check(host.empty() && !(rd(5) & 1), "no power: packets dropped");
	wr(4, 0x0b);                    // DTR, RTS, OUT2
	long w = wait_irq(ms(100));
	double got = w * 1000.0 / CLK_HZ;
	printf("      'M' after %.2f ms\n", got);
	check(w >= 0 && got > 17.0 && got < 18.5, "the mouse answers 10 ms + one character after power-up");
	check(rd(2) == 0x04, "IIR: received data");
	check(rd(0) == 'M', "the mouse's 'M'");
	check(!t->irq && rd(2) == 0x01, "the read cleared the interrupt");

	// A packet: three characters, 7.5 ms apart
	host = { 0x4c, 0x05, 0x3e };
	uint64_t c0 = clocks;
	uint8_t pkt[3];
	bool ok = true;
	for (int i = 0; i < 3; i++) {
		long n = wait_irq(ms(20));
		ok = ok && n >= 0;
		pkt[i] = rd(0);
	}
	double span = (clocks - c0) * 1000.0 / CLK_HZ;
	printf("      packet in %.2f ms\n", span);
	check(ok && pkt[0] == 0x4c && pkt[1] == 0x05 && pkt[2] == 0x3e, "the packet's bytes");
	check(span > 22.0 && span < 23.0, "three 1200-baud 7N1 characters");

	// Overrun: two characters not read
	host = { 0x40, 0x00 };
	ticks(ms(16));
	check((rd(5) & 0x03) == 0x03, "LSR: overrun");
	check((rd(5) & 0x02) == 0, "reading LSR cleared it");
	rd(0);

	// The transmitter interrupt: raised when enabled with THR empty, taken by
	// reading IIR, raised again after a character goes out
	wr(1, 0x02);
	check(t->irq && rd(2) == 0x02, "IIR: transmitter empty");
	check(!t->irq, "the IIR read took it");
	wr(0, 0x33);
	check(wait_irq(ms(20)) >= 0 && rd(2) == 0x02, "again after a character");
	ticks(ms(10));
	check((rd(5) & 0x40) == 0x40, "LSR: transmitter idle after the character time");

	// OUT2 gates the line
	wr(1, 0x01);
	wr(4, 0x03);
	host = { 0x40, 0x00, 0x00 };
	ticks(ms(10));
	check(!t->irq && (rd(5) & 1), "OUT2 low: data, no interrupt line");

	printf(failures ? "serial: %d FAILED\n" : "serial: all passed\n", failures);
	t.reset();
	return failures ? 1 : 0;
}
