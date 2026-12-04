// The second-level cache (rtl/mem/l2_cache.sv) against a reference memory:
// random line reads and partial writes over a range a few times the cache
// (small here: conflicts, evictions of dirty lines), behind a model of
// ddr_port (its protocol, a varying latency, its own memory). Every read
// is checked; then a flush (the host's reset), after which the lines
// written back are what remains; the hits' latency.
#include <cstdio>
#include <cstring>
#include <memory>
#include <random>
#include <vector>

#include "Vl2_cache.h"
#include "verilated.h"

// A hit's clocks: 2, 3 with the data in UltraRAM (-GULTRA=1)
#ifndef HIT_CLOCKS
#define HIT_CLOCKS 2
#endif

static std::unique_ptr<Vl2_cache> t;
static int failures;
static std::mt19937 rng(1);

static const unsigned LINES = 1024;         // the range used: 16 KiB
static std::vector<uint8_t> ddr(LINES * 16), ref(LINES * 16);

// The DDR side: ddr_port's protocol (req held until done, dropped after)
static int d_wait = -1;
static bool d_done_seen;
static unsigned long d_reads, d_writes;

static void ddr_side()
{
	t->m_done = 0;
	if (t->m_req && !d_done_seen && d_wait < 0)
		d_wait = 2 + int(rng() % 12);
	if (d_wait > 0 && --d_wait == 0) {
		unsigned l = t->m_line % LINES;
		if (t->m_we) {
			for (int i = 0; i < 16; i++)
				if (t->m_wbe >> i & 1)
					ddr[l * 16 + i] = uint8_t(t->m_wdata[i / 4] >> (8 * (i % 4)));
			d_writes++;
		} else {
			for (int i = 0; i < 4; i++) {
				uint32_t w;
				memcpy(&w, &ddr[l * 16 + 4 * i], 4);
				t->m_rdata[i] = w;
			}
			d_reads++;
		}
		t->m_done = 1;
		d_wait = -1;
		d_done_seen = true;
	}
	if (!t->m_req)
		d_done_seen = false;
}

static void tick()
{
	t->clk = 0;
	t->eval();
	ddr_side();
	t->clk = 1;
	t->eval();
}

// One access; returns the clocks it took
static int access(bool we, unsigned l, const uint8_t *data, uint16_t be, uint8_t *out)
{
	t->req = 1;
	t->we = we;
	t->line = l;
	t->wbe = be;
	for (int i = 0; i < 4; i++) {
		uint32_t w;
		memcpy(&w, &data[4 * i], 4);
		t->wdata[i] = w;
	}
	int n = 0;
	do {
		tick();
		n++;
	} while (!t->done && n < 10000);
	if (out)
		for (int i = 0; i < 4; i++) {
			uint32_t w = t->rdata[i];
			memcpy(&out[4 * i], &w, 4);
		}
	t->req = 0;
	tick();
	return n;
}

static void expect(const char *what, bool ok)
{
	printf("%s: %s\n", ok ? "ok  " : "FAIL", what);
	if (!ok)
		failures++;
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	t = std::make_unique<Vl2_cache>();
	for (unsigned i = 0; i < ddr.size(); i++)
		ddr[i] = ref[i] = uint8_t(rng());
	t->rst = 1;
	tick();
	t->rst = 0;
	int n = 0;
	while (t->busy && n++ < 100000)
		tick();
	expect("the sweep ends", !t->busy);

	// Random reads and writes
	unsigned bad = 0, reads = 0;
	for (int k = 0; k < 200000; k++) {
		unsigned l = rng() % LINES;
		uint8_t d[16], got[16];
		for (int i = 0; i < 16; i++)
			d[i] = uint8_t(rng());
		if (rng() % 3 == 0) {
			uint16_t be = rng() % 4 == 0 ? 0xffff : uint16_t(rng());
			access(true, l, d, be, nullptr);
			for (int i = 0; i < 16; i++)
				if (be >> i & 1)
					ref[l * 16 + i] = d[i];
		} else {
			access(false, l, d, 0, got);
			reads++;
			if (memcmp(got, &ref[l * 16], 16) != 0 && bad++ < 5)
				printf("line %u: read wrong\n", l);
		}
	}
	char what[100];
	snprintf(what, sizeof what, "%u reads against the reference (%lu DDR reads, %lu write-backs)",
		 reads, d_reads, d_writes);
	expect(what, bad == 0);

	// Hits: a line just read again
	uint8_t z[16] = {}, got[16];
	access(false, 5, z, 0, got);
	int clocks = access(false, 5, z, 0, got);
	snprintf(what, sizeof what, "a hit takes %d clocks", clocks);
	expect(what, clocks == HIT_CLOCKS);

	// A flush: dirty lines are forgotten, DDR's are what remains
	for (int i = 0; i < 16; i++)
		z[i] = 0xa5;
	access(true, 7, z, 0xffff, nullptr);
	t->flush = 1;
	tick();
	t->flush = 0;
	n = 0;
	while (t->busy && n++ < 100000)
		tick();
	access(false, 7, z, 0, got);
	expect("after a flush: DDR's line (the dirty one forgotten)", memcmp(got, &ddr[7 * 16], 16) == 0);

	t.reset();
	if (failures)
		return 1;
	printf("l2: ok\n");
	return 0;
}
