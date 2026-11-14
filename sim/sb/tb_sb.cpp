// The Sound Blaster Pro (rtl/audio/sb_pro.sv) as a driver sees it: the DSP
// found through its reset, version and identification commands; DMA
// playback timed by the time constant (single-cycle, auto-init and its
// exit, pause, high speed); the silence block; E2's DMA identification
// byte; the mixer's registers, stereo and the output levels. This file
// plays the 8237: a request is acknowledged a few clocks later and the
// byte comes from (or goes to) a buffer.
//
// Built with TB_SB16 (and the card's SB16 = 1) instead: the Sound Blaster
// 16's version, the sample rate, the generic 8- and 16-bit transfers (the
// 16-bit ones on a second, 16-bit channel played the same way), their
// interrupts and acknowledges, pause and the end of auto-init, the CT1745
// mixer's registers and volumes.
#include <cstdio>
#include <string>
#include <cstdlib>
#include <memory>
#include <vector>

#include "Vtb_sb.h"
#include "verilated.h"

static std::unique_ptr<Vtb_sb> t;
static uint64_t clocks;
static int failures;

static constexpr double CLK_HZ = 57272720.0;
static uint64_t us(double v) { return uint64_t(v * CLK_HZ / 1e6); }

// The DMA channel
static std::vector<uint8_t> mem;        // what reads take
static size_t mem_pos;
static std::vector<uint8_t> written;    // what writes gave
static uint64_t transfers;
static int dma_state;                   // 0 idle, >0 clocks into a transfer
// The 16-bit channel
static std::vector<uint16_t> mem16;
static size_t mem16_pos;
static uint64_t transfers16;
static int dma16_state;

static void tick()
{
	t->dma16_done = 0;
	if (dma16_state == 0 && t->drq16)
		dma16_state = 1;
	else if (dma16_state > 0)
		dma16_state++;
	t->dack16 = dma16_state >= 4 && dma16_state < 12;
	if (dma16_state == 12) {
		t->dma16_rdata = mem16.empty() ? 0 : mem16[mem16_pos++ % mem16.size()];
		t->dma16_done = 1;
		transfers16++;
		dma16_state = 0;
	}
	t->dma_done = 0;
	if (dma_state == 0 && t->drq)
		dma_state = 1;
	else if (dma_state > 0)
		dma_state++;
	t->dack = dma_state >= 4 && dma_state < 12;
	if (dma_state == 12) {
		t->dma_rdata = mem.empty() ? 0x80 : mem[mem_pos++ % mem.size()];
		written.push_back(t->dma_wdata);
		t->dma_done = 1;
		transfers++;
		dma_state = 0;
	}
	t->clk = 0;
	t->eval();
	t->clk = 1;
	t->eval();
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

static void dsp(uint8_t v) { wr(0xc, v); }

// The outputs, signed
static int L() { return int16_t(t->out_l); }
static int R() { return int16_t(t->out_r); }

static bool dsp_reset()
{
	wr(0x6, 1);
	ticks(us(3));
	wr(0x6, 0);
	for (int i = 0; i < 100; i++)
		if (rd(0xe) & 0x80)
			return rd(0xa) == 0xaa;
	return false;
}

static void ack() { rd(0xe); }

// Creative's E2 sequence (the DSP's)
static uint8_t e2_expect(uint8_t v, int n, uint8_t x)
{
	static const int tab[4][9] = {
		{1, -2, -4, 8, -16, 32, 64, -128, -106},
		{-1, 2, -4, 8, 16, -32, 64, -128, 165},
		{-1, 2, 4, -8, 16, -32, -64, 128, -151},
		{1, -2, 4, -8, -16, 32, -64, 128, 90},
	};
	for (int i = 0; i < 8; i++)
		if (x >> i & 1)
			v += tab[n % 4][i];
	return uint8_t(v + tab[n % 4][8]);
}

// E3h: the copyright string, then a 0 (Windows 95's SB16.VXD checks it)
static void check_copyright()
{
	dsp(0xe3);
	std::string got;
	for (int n = 0; n < 64; n++) {
		int wait = 0;
		while (!(rd(0xe) & 0x80) && wait < 100)
			wait++;
		uint8_t c = rd(0xa);
		if (c == 0)
			break;
		got += char(c);
	}
	check(got == "COPYRIGHT (C) CREATIVE TECHNOLOGY LTD, 1992.", "E3: the copyright string");
	check(!(rd(0xe) & 0x80), "queue empty after it");
}

#ifdef TB_SB16
static void sb16_tests();
#endif

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	t = std::make_unique<Vtb_sb>();
	t->rst = 1;
	ticks(10);
	t->rst = 0;
	ticks(10);
#ifdef TB_SB16
	sb16_tests();
#else
	char what[160];

	// ---- the DSP: reset, version, identification, test register
	check(rd(0xe) == 0x7f && rd(0xc) == 0x7f, "nothing to read, ready for a write");
	check(dsp_reset(), "reset: AAh");
	dsp(0xe1);
	uint8_t v1 = rd(0xa), v2 = rd(0xa);
	snprintf(what, sizeof what, "version %d.%02d (3.02)", v1, v2);
	check(v1 == 3 && v2 == 2, what);
	dsp(0xe0);
	dsp(0x55);
	check(rd(0xa) == 0xaa, "E0: the byte inverted");
	dsp(0xe4);
	dsp(0x5a);
	dsp(0xe8);
	check(rd(0xa) == 0x5a, "E4/E8: the test register");
	dsp(0xd8);
	check(rd(0xa) == 0x00, "speaker off after reset");
	dsp(0xd1);
	dsp(0xd8);
	check(rd(0xa) == 0xff, "D1: speaker on");
	check(!(rd(0xe) & 0x80), "queue empty");
	check_copyright();

	// ---- the interrupt: F2, acknowledged by reading 2xE
	dsp(0xf2);
	check(wait_irq(100) >= 0, "F2: interrupt");
	ack();
	ticks(4);
	check(!t->irq, "2xE read: acknowledged");

	// ---- single-cycle DMA: 10 bytes at 10 kHz (time constant 156)
	mem = {0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x90, 0xa0, 0xf0};
	mem_pos = 0;
	transfers = 0;
	dsp(0x40);
	dsp(156);
	uint64_t t0 = clocks;
	dsp(0x14);
	dsp(9);
	dsp(0);
	long w = wait_irq(us(5000));
	double el = (clocks - t0) * 1e6 / CLK_HZ;
	snprintf(what, sizeof what, "14h: interrupt after %.1f us (10 x 100 us), %llu bytes",
		 el, (unsigned long long)transfers);
	check(w >= 0 && el > 990 && el < 1010 && transfers == 10, what);
	ack();
	ticks(us(500));
	check(transfers == 10, "then no more requests");
	ticks(10);
	snprintf(what, sizeof what, "the last byte on the output (F0h: %d)", L());
	check(L() > 0 && L() == R(), what);

	// ---- auto-init: blocks of 5 bytes, an interrupt each; DA ends it
	transfers = 0;
	dsp(0x48);
	dsp(4);
	dsp(0);
	t0 = clocks;
	dsp(0x1c);
	w = wait_irq(us(2000));
	el = (clocks - t0) * 1e6 / CLK_HZ;
	ack();
	ticks(4);
	long w2 = wait_irq(us(2000));
	double el2 = (clocks - t0) * 1e6 / CLK_HZ;
	ack();
	snprintf(what, sizeof what, "1Ch: interrupts at %.1f and %.1f us (500, 1000)", el, el2);
	check(w >= 0 && w2 >= 0 && el > 490 && el < 510 && el2 > 990 && el2 < 1010, what);
	dsp(0xda);
	w = wait_irq(us(1000));
	ack();
	uint64_t n = transfers;
	ticks(us(1000));
	snprintf(what, sizeof what, "DA: stops at the block's end (%llu bytes, 15)",
		 (unsigned long long)n);
	check(w >= 0 && n == 15 && transfers == n, what);

	// ---- pause and continue
	transfers = 0;
	dsp(0x14);
	dsp(19);
	dsp(0);
	ticks(us(450));
	dsp(0xd0);
	n = transfers;
	ticks(us(1000));
	snprintf(what, sizeof what, "D0: paused after %llu bytes", (unsigned long long)n);
	check(n >= 4 && n <= 5 && transfers == n, what);
	dsp(0xd4);
	w = wait_irq(us(3000));
	ack();
	check(w >= 0 && transfers == 20, "D4: continues to the end");

	// ---- the silence block: no DMA, the interrupt after its length
	transfers = 0;
	t0 = clocks;
	dsp(0x80);
	dsp(9);
	dsp(0);
	w = wait_irq(us(5000));
	el = (clocks - t0) * 1e6 / CLK_HZ;
	ack();
	snprintf(what, sizeof what, "80h: interrupt after %.1f us, no DMA", el);
	check(w >= 0 && el > 990 && el < 1010 && transfers == 0, what);

	// ---- high speed: no commands until the block ends (91h)
	dsp(0x40);
	dsp(256 - 50);                  // 20 kHz
	dsp(0x48);
	dsp(9);
	dsp(0);
	transfers = 0;
	dsp(0x91);
	dsp(0xe1);                      // ignored
	w = wait_irq(us(2000));
	ack();
	ticks(us(100));
	check(w >= 0 && transfers == 10 && !(rd(0xe) & 0x80), "91h: a block, commands ignored");
	dsp(0xe1);
	check(rd(0xa) == 3 && rd(0xa) == 2, "after it, commands again");

	// ---- E2: the DMA identification byte
	written.clear();
	dsp(0xe2);
	dsp(0xa5);
	ticks(200);
	snprintf(what, sizeof what, "E2: wrote %02x (%02x)", written.empty() ? 0 : written[0],
		 e2_expect(0xaa, 0, 0xa5));
	check(written.size() == 1 && written[0] == e2_expect(0xaa, 0, 0xa5), what);
	dsp(0xe2);
	dsp(0x3c);
	ticks(200);
	check(written.size() == 2 && written[1] == e2_expect(e2_expect(0xaa, 0, 0xa5), 1, 0x3c),
	      "E2: the second");

	// ---- the mixer
	wr(0x4, 0x22);
	check(rd(0x5) == 0xff, "master at its maximum after reset");
	wr(0x5, 0x40);
	check(rd(0x5) == 0x51, "volumes read back with bits 4 and 0 set");
	wr(0x5, 0xff);
	wr(0x4, 0x0e);
	wr(0x5, 0x02);
	check(rd(0x5) == 0x02, "0Eh: stereo");

	// Stereo: the bytes alternate left, right
	mem = {0xc0, 0x40};
	mem_pos = 0;
	dsp(0x40);
	dsp(156);
	dsp(0x14);
	dsp(1);
	dsp(0);
	w = wait_irq(us(1000));
	ack();
	ticks(10);
	snprintf(what, sizeof what, "stereo: left %d, right %d", L(), R());
	check(w >= 0 && L() > 0 && R() < 0, what);

	// Volumes and the speaker
	int full = L();
	wr(0x4, 0x04);
	wr(0x5, 0x0e);                  // voice: left off
	ticks(10);
	check(L() == 0 && R() < 0, "voice volume: left off");
	wr(0x5, 0xee);
	wr(0x4, 0x22);
	wr(0x5, 0x88);                  // master 4 of 7
	ticks(10);
	snprintf(what, sizeof what, "master 4: %d (-12 dB of %d)", L(), full);
	check(L() > full / 5 && L() < full / 3, what);
	wr(0x5, 0xee);
	dsp(0xd3);
	ticks(10);
	check(L() == 0 && R() == 0, "D3: speaker off mutes the DAC");

	// FM through the mixer, in stereo (an OPL3's channels)
	t->fm_l = 8000;
	t->fm_r = -8000;
	ticks(10);
	snprintf(what, sizeof what, "FM: %d, %d", L(), R());
	check(L() > 3000 && R() == -L(), what);
	wr(0x4, 0x26);
	wr(0x5, 0x0e);
	ticks(10);
	check(L() == 0, "FM volume: left off");
	t->fm_l = t->fm_r = 0;

	// The CD-ROM drive's audio: 28h's volume (reset: off)
	t->cd_l = 8000;
	t->cd_r = -8000;
	ticks(10);
	check(L() == 0 && R() == 0, "CD: off after reset");
	wr(0x4, 0x28);
	wr(0x5, 0xee);
	ticks(10);
	snprintf(what, sizeof what, "CD: %d, %d", L(), R());
	check(L() > 3000 && R() == -L(), what);
	t->cd_l = t->cd_r = 0;
#endif

	printf("%d failures\n", failures);
	t->final();
	t.reset();
	return failures ? 1 : 0;
}

#ifdef TB_SB16
static void mixer(uint8_t i, uint8_t v) { wr(0x4, i); wr(0x5, v); }
static uint8_t mixer_rd(uint8_t i) { wr(0x4, i); return rd(0x5); }
static void rate(unsigned hz) { dsp(0x41); dsp(hz >> 8); dsp(hz & 0xff); }

static void sb16_tests()
{
	char what[160];

	// ---- the DSP: reset, version 4.05, the speaker on
	check(dsp_reset(), "reset: AAh");
	dsp(0xe1);
	uint8_t v1 = rd(0xa), v2 = rd(0xa);
	snprintf(what, sizeof what, "version %d.%02d (4.05)", v1, v2);
	check(v1 == 4 && v2 == 5, what);
	dsp(0xd8);
	check(rd(0xa) == 0xff, "the speaker on after reset");
	check_copyright();

	// ---- the ASP's interface (no chip; DOSBox's answers): the parameters
	// taken (not run as commands), 0Eh/0Fh a register, 83h toggling on a
	// read while 04h's mode is F1h, 08h 03h, F9h
	dsp(0x0e); dsp(0x83); dsp(0x55);
	dsp(0x0f); dsp(0x83);
	check(rd(0xa) == 0x55, "0Eh/0Fh: ASP register 83h");
	dsp(0x04); dsp(0xf1);
	dsp(0x0f); dsp(0x83);
	uint8_t t1 = rd(0xa);
	dsp(0x0f); dsp(0x83);
	uint8_t t2 = rd(0xa);
	check(t1 == 0xaa && t2 == 0x55, "04h F1h: 83h toggles on each read");
	dsp(0x04); dsp(0x00);
	dsp(0x08); dsp(0x03);
	check(rd(0xa) == 0x18, "08h 03h: 18h");
	dsp(0xf9); dsp(0x0f);
	check(rd(0xa) == 0x07, "F9h 0Fh: 07h");
	dsp(0x05); dsp(0xf2); dsp(0xe3);
	check(!(rd(0xe) & 0x80) && !t->irq, "05h: its F2h/E3h parameters taken, not run");
	dsp(0xe1);
	v1 = rd(0xa), v2 = rd(0xa);
	check(v1 == 4 && v2 == 5, "the DSP in step after them (E1h)");

	// ---- the mixer's setup and status registers
	check(mixer_rd(0x80) == 0x02, "80h: IRQ 5");
	check(mixer_rd(0x81) == 0x22, "81h: DMA 1 and 5");
	check(mixer_rd(0x30) == 0xc0 && mixer_rd(0x32) == 0xc0, "master and voice -14 dB after reset");

	// ---- F3: the 16-bit interrupt, in 82h, acknowledged by reading 2xF
	dsp(0xf3);
	check(wait_irq(100) >= 0, "F3: interrupt");
	check((mixer_rd(0x82) & 3) == 2, "82h: the 16-bit one");
	rd(0xf);
	ticks(4);
	check(!t->irq && (mixer_rd(0x82) & 3) == 0, "2xF read: acknowledged");

	// ---- 16-bit single-cycle, mono, signed: 10 samples at 10 kHz
	mem16 = {0x1000, 0x2000, 0x3000, 0x4000, 0x5000, 0x6000, 0x7000, 0x7fff, 0x4000, 0x2000};
	mem16_pos = 0;
	transfers16 = transfers = 0;
	rate(10000);
	uint64_t t0 = clocks;
	dsp(0xb0);
	dsp(0x10);
	dsp(9);
	dsp(0);
	long w = wait_irq(us(5000));
	double el = (clocks - t0) * 1e6 / CLK_HZ;
	snprintf(what, sizeof what, "B0h: interrupt after %.1f us (10 x 100 us), %llu words, %llu bytes",
		 el, (unsigned long long)transfers16, (unsigned long long)transfers);
	check(w >= 0 && el > 990 && el < 1010 && transfers16 == 10 && transfers == 0, what);
	check((mixer_rd(0x82) & 3) == 2, "the 16-bit interrupt");
	rd(0xf);
	ticks(10);
	snprintf(what, sizeof what, "the last sample on the output (2000h: %d, %d)", L(), R());
	check(L() > 0 && L() == R(), what);

	// ---- 16-bit auto-init, stereo: blocks of 10 samples, 5 frames
	mem16 = {0x4000, 0xc000};
	mem16_pos = 0;
	transfers16 = 0;
	t0 = clocks;
	dsp(0xb6);
	dsp(0x30);
	dsp(9);
	dsp(0);
	w = wait_irq(us(2000));
	el = (clocks - t0) * 1e6 / CLK_HZ;
	rd(0xf);
	ticks(4);
	long w2 = wait_irq(us(2000));
	double el2 = (clocks - t0) * 1e6 / CLK_HZ;
	rd(0xf);
	snprintf(what, sizeof what, "B6h stereo: interrupts at %.1f and %.1f us (500, 1000)", el, el2);
	check(w >= 0 && w2 >= 0 && el > 490 && el < 510 && el2 > 990 && el2 < 1010, what);
	ticks(10);
	snprintf(what, sizeof what, "stereo: left %d, right %d", L(), R());
	check(L() > 0 && R() < 0, what);
	dsp(0xd5);
	uint64_t n = transfers16;
	ticks(us(1000));
	snprintf(what, sizeof what, "D5: paused (%llu, %llu words)", (unsigned long long)n,
		 (unsigned long long)transfers16);
	check(transfers16 <= n + 2, what);
	dsp(0xd6);
	dsp(0xd9);
	w = wait_irq(us(1000));
	rd(0xf);
	n = transfers16;
	ticks(us(1000));
	snprintf(what, sizeof what, "D6, D9: continues, stops at the block's end (%llu words)",
		 (unsigned long long)n);
	check(w >= 0 && n % 10 == 0 && transfers16 == n, what);

	// ---- 8-bit single-cycle, unsigned mono, on the 8-bit channel
	mem = {0xc0};
	mem_pos = 0;
	transfers = transfers16 = 0;
	t0 = clocks;
	dsp(0xc0);
	dsp(0x00);
	dsp(9);
	dsp(0);
	w = wait_irq(us(5000));
	el = (clocks - t0) * 1e6 / CLK_HZ;
	snprintf(what, sizeof what, "C0h: interrupt after %.1f us, %llu bytes, %llu words", el,
		 (unsigned long long)transfers, (unsigned long long)transfers16);
	check(w >= 0 && el > 990 && el < 1010 && transfers == 10 && transfers16 == 0, what);
	check((mixer_rd(0x82) & 3) == 1, "the 8-bit interrupt");
	ack();
	ticks(10);
	check(L() > 0 && L() == R(), "C0h: the sample on the output");

	// ---- volumes: the Pro's register maps to the SB16's, 5 bits a side
	int full = L();
	mixer(0x22, 0x0f);              // master: left 0, right full
	check(mixer_rd(0x30) == 0x08 && mixer_rd(0x31) == 0xf8, "22h sets 30h/31h");
	ticks(10);
	check(L() == 0 && R() > full, "master: left off, right up");
	mixer(0x30, 0xf8);
	mixer(0x31, 0xf8);
	mixer(0x32, 0xb8);              // voice left 23 of 31: -16 dB
	mixer(0x33, 0xf8);
	ticks(10);
	snprintf(what, sizeof what, "voice 23: %d (-16 dB of %d)", L(), R());
	check(L() > R() / 8 && L() < R() / 5, what);
	mixer(0x41, 0x40);              // output gain x2, left
	ticks(10);
	snprintf(what, sizeof what, "output gain x2: %d", L());
	check(L() > R() / 4 && L() < R() / 2, what);
	mixer(0x41, 0x00);

	// The CD's volume (36h/37h, off after reset) and its output switches
	// (3Ch bits 2, 1); with the DAC's sample the sum saturates, not wraps
	t->cd_l = 30000;
	t->cd_r = 30000;
	ticks(10);
	int dac = L();
	mixer(0x36, 0xf8);
	mixer(0x37, 0xf8);
	ticks(10);
	snprintf(what, sizeof what, "CD on top of the DAC: %d (DAC %d)", L(), dac);
	check(L() > dac + 10000, what);
	mixer(0x3c, 0x1f & ~0x04);      // CD left off
	ticks(10);
	check(L() == dac && R() > dac + 10000, "3Ch: CD left switched off");
	mixer(0x3c, 0x1f);
	t->cd_l = t->cd_r = 0;
}
#endif
