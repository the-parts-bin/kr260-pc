// The NE2000 (rtl/io/ne2000.sv) as a packet driver sees it, its wire
// pc-run's NetService (sw/pc-run/net.cpp) looped back behind a model of the
// disk mailbox: the reset, the PROM through the remote DMA, a frame written
// in, transmitted and received into the ring (its header and bytes), the
// address filter, the ring's wrap, the interrupt.
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <memory>

#include "Vne2000.h"
#include "net.h"
#include "verilated.h"

static std::unique_ptr<Vne2000> t;
static pc::NetService net;
static int failures;

// The mailbox, machine side: a byte buffer read with a cycle's latency; a
// request answered some cycles later with m_done and the response
static uint8_t mbuf[4096];
static int mb_wait = -1;         // cycles until the answer
static bool mb_acked;

static void tick()
{
	t->rx_waiting = net.waiting();
	t->clk = 0;
	t->eval();
	unsigned addr = t->m_addr;
	if (t->m_we)
		mbuf[addr] = t->m_wdata;
	bool done = false;
	if (t->m_req && !mb_acked && mb_wait < 0)
		mb_wait = 20;
	if (mb_wait > 0 && --mb_wait == 0) {
		uint32_t n = net.handle(pc::NetEvent::decode(t->m_ext), mbuf);
		t->m_resp[0] = n;
		t->m_resp[1] = 0;
		t->m_resp[2] = 0;
		mb_wait = -1;
		mb_acked = true;
		done = true;
	}
	if (!t->m_req)
		mb_acked = false;
	t->clk = 1;
	t->eval();
	t->m_rdata = mbuf[addr];
	t->m_done = done;
	t->m_idle = !t->m_req && !mb_acked && mb_wait < 0;
}

static void ticks(int n)
{
	while (n--)
		tick();
}

// An I/O cycle as the AT bus makes it (the strobe a few clocks long)
static void wr(unsigned port, unsigned v, bool wide = false)
{
	t->cs = 1;
	t->a = port;
	t->wide = wide;
	t->wdata = v;
	t->wr_n = 0;
	ticks(6);
	t->wr_n = 1;
	ticks(1);
	t->cs = 0;
	ticks(6);
}

static unsigned rd(unsigned port, bool wide = false)
{
	t->cs = 1;
	t->a = port;
	t->wide = wide;
	t->rd_n = 0;
	ticks(6);
	unsigned v = t->rdata & (wide ? 0xffff : 0xff);
	t->rd_n = 1;
	ticks(1);
	t->cs = 0;
	ticks(6);
	return v;
}

static void expect(const char *what, unsigned got, unsigned want)
{
	if (got != want) {
		printf("FAIL %s: %04x, want %04x\n", what, got, want);
		failures++;
	}
}

// Remote DMA of n bytes at addr: a write of buf, or a read into it (words)
static void dma(bool write, unsigned addr, uint8_t *buf, unsigned n)
{
	wr(0x0a, n & 0xff);
	wr(0x0b, n >> 8);
	wr(0x08, addr & 0xff);
	wr(0x09, addr >> 8);
	wr(0x00, write ? 0x12 : 0x0a);
	for (unsigned i = 0; i < n; i += 2) {
		if (write)
			wr(0x10, buf[i] | buf[i + 1] << 8, true);
		else {
			unsigned w = rd(0x10, true);
			buf[i] = w;
			buf[i + 1] = w >> 8;
		}
	}
	expect("remote DMA complete (ISR.RDC)", rd(0x07) & 0x40, 0x40);
	wr(0x07, 0x40);
}

static bool wait_isr(unsigned bits, int max = 20000)
{
	while (max--) {
		if (rd(0x07) & bits)
			return true;
	}
	return false;
}

static uint8_t mac[6];

// Sends n bytes to dst from page 40h
static void send(const uint8_t *dst, unsigned n, uint8_t seed)
{
	uint8_t f[1600];
	memcpy(f, dst, 6);
	memcpy(f + 6, mac, 6);
	for (unsigned i = 12; i < n; i++)
		f[i] = uint8_t(seed + i * 3);
	dma(true, 0x4000, f, (n + 1) & ~1u);
	wr(0x04, 0x40);
	wr(0x05, n & 0xff);
	wr(0x06, n >> 8);
	wr(0x00, 0x26);
	expect("transmitted (ISR.PTX)", wait_isr(0x02), 1);
	wr(0x07, 0x02);
}

// The frame at the ring's page p: header, then its bytes against seed
static unsigned check_frame(unsigned p, unsigned n, uint8_t seed)
{
	uint8_t h[4], f[1600];
	dma(false, p << 8, h, 4);
	expect("header status", h[0] & 0x01, 0x01);
	expect("header length", h[2] | h[3] << 8, n + 4);
	dma(false, (p << 8) + 4, f, (n + 1) & ~1u);
	unsigned bad = 0;
	for (unsigned i = 12; i < n; i++)
		bad += f[i] != uint8_t(seed + i * 3);
	expect("frame bytes", bad, 0);
	return h[1];
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	t = std::make_unique<Vne2000>();
	net.set_loopback(true);
	t->rd_n = 1;
	t->wr_n = 1;
	t->rst = 1;
	ticks(4);
	t->rst = 0;
	ticks(4);

	// Reset port, then the init a driver does (stopped, word mode, the
	// ring 46h-80h)
	rd(0x1f);
	expect("ISR after reset", rd(0x07), 0x80);
	const uint8_t init[][2] = { { 0x00, 0x21 }, { 0x0e, 0x49 }, { 0x0a, 0 }, { 0x0b, 0 },
				    { 0x0c, 0x04 }, { 0x0d, 0x00 }, { 0x01, 0x46 }, { 0x02, 0x80 },
				    { 0x03, 0x46 }, { 0x04, 0x40 }, { 0x07, 0xff }, { 0x0f, 0x00 } };
	for (auto &r : init)
		wr(r[0], r[1]);
	expect("DCR read back (page 2)", (wr(0x00, 0xa1), rd(0x0e)), 0x49);
	wr(0x00, 0x21);

	// The PROM: the address doubled, 'WW'
	uint8_t prom[32];
	dma(false, 0x0000, prom, 32);
	expect("PROM 'WW' (bytes 14, 15: read at 1Ch-1Fh)", prom[28] | prom[30] << 8, 0x5757);
	for (int i = 0; i < 6; i++)
		mac[i] = prom[2 * i];
	expect("PROM address", mac[0], 0x02);

	// PAR, CURR 47h; start
	wr(0x00, 0x61);
	for (int i = 0; i < 6; i++)
		wr(0x01 + i, mac[i]);
	wr(0x07, 0x47);
	wr(0x00, 0x22);
	expect("PAR read back", (wr(0x00, 0x62), rd(0x01)), mac[0]);
	wr(0x00, 0x22);

	// A frame to ourselves: transmitted, received into the ring at 47h
	send(mac, 64, 1);
	expect("received (ISR.PRX)", wait_isr(0x01), 1);
	wr(0x07, 0x01);
	expect("CURR after it", (wr(0x00, 0x62), rd(0x07)), 0x48);
	wr(0x00, 0x22);
	expect("next page", check_frame(0x47, 64, 1), 0x48);
	wr(0x03, 0x47);

	// Broadcast taken (RCR.AB), someone else's not
	const uint8_t bcast[6] = { 0xff, 0xff, 0xff, 0xff, 0xff, 0xff };
	const uint8_t other[6] = { 0x02, 0, 0, 0, 0, 0x99 };
	send(bcast, 100, 7);
	expect("broadcast received", wait_isr(0x01), 1);
	wr(0x07, 0x01);
	check_frame(0x48, 100, 7);
	wr(0x03, 0x48);
	send(other, 100, 9);
	expect("filtered", wait_isr(0x01, 2000), 0);

	// Full-size frames around the ring (it wraps at PSTOP into PSTART),
	// each read and released as a driver does; the interrupt on IRQ
	wr(0x0f, 0x01);
	unsigned p = 0x49, bad_irq = 0;
	for (int k = 0; k < 12; k++) {
		send(mac, 1514, uint8_t(k));
		bool got = wait_isr(0x01);
		expect("full-size frame received", got, 1);
		bad_irq += !t->irq;
		wr(0x07, 0x01);
		// A frame that wraps comes out in two pieces
		uint8_t h[4];
		dma(false, p << 8, h, 4);
		expect("its length", h[2] | h[3] << 8, 1514 + 4);
		unsigned next = h[1];
		uint8_t f[1600];
		unsigned first = std::min(1514u, (0x80u << 8) - ((p << 8) + 4));
		dma(false, (p << 8) + 4, f, (first + 1) & ~1u);
		if (first < 1514)
			dma(false, 0x4600, f + first, ((1514 - first) + 1) & ~1u);
		unsigned bad = 0;
		for (unsigned i = 12; i < 1514; i++)
			bad += f[i] != uint8_t(k + i * 3);
		expect("its bytes", bad, 0);
		wr(0x03, next == 0x46 ? 0x7f : next - 1);
		p = next;
	}
	expect("interrupt with PRX unmasked", bad_irq, 0);
	expect("all sent", unsigned(net.sent()), 15);

	t.reset();
	if (failures)
		return 1;
	printf("ne2000: ok\n");
	return 0;
}
