// ISA Plug and Play (rtl/io/isapnp.sv) as an enumerator sees it, with the
// cards pc-run describes (sw/pc-run/isapnp.cpp): the initiation key,
// isolation of each card by its serial identifier (as Linux's isapnp.c
// does it), card select numbers, the resource data, the configuration
// registers and the activate bit; a wrong key, and a card with no
// description taking no part.
#include <cstdio>
#include <cstring>
#include <memory>
#include <vector>

#include "Visapnp.h"
#include "isapnp.h"
#include "verilated.h"

static std::unique_ptr<Visapnp> t;
static int failures;

static void tick()
{
	t->clk = 0;
	t->eval();
	t->clk = 1;
	t->eval();
}

static void outb(unsigned port, unsigned v)
{
	t->port = port;
	t->wdata = v;
	t->wr = 1;
	tick();
	t->wr = 0;
	tick();
}

static int inb(unsigned port)
{
	t->port = port;
	t->rd = 1;
	tick();
	tick();
	int v = t->sel ? t->rdata : 0xff;   // nothing drives an unclaimed read
	t->rd = 0;
	tick();
	tick();
	return v;
}

static const unsigned RD_PORT = 0x20b;

static void reg_w(unsigned r, unsigned v)
{
	outb(0x279, r);
	outb(0xa79, v);
}

static int reg_r(unsigned r)
{
	outb(0x279, r);
	return inb(RD_PORT);
}

static void key()
{
	outb(0x279, 0);
	outb(0x279, 0);
	uint8_t v = 0x6a;
	for (int i = 0; i < 32; i++) {
		outb(0x279, v);
		v = uint8_t((((v ^ (v >> 1)) & 1) << 7) | (v >> 1));
	}
}

static void expect(const char *what, bool ok)
{
	printf("%s: %s\n", ok ? "ok  " : "FAIL", what);
	if (!ok)
		failures++;
}

// One isolation: the 72 bits of the card that wins, or false if none
static bool isolate(uint8_t id[9])
{
	memset(id, 0, 9);
	outb(0x279, 0x01);
	bool any = false;
	for (int b = 0; b < 72; b++) {
		int lo = inb(RD_PORT), hi = inb(RD_PORT);
		bool bit = lo == 0x55 && hi == 0xaa;
		any |= bit;
		if (bit)
			id[b / 8] |= uint8_t(1 << (b % 8));
	}
	return any && id[8] == pc::pnp_checksum(id);
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	t = std::make_unique<Visapnp>();
	std::vector<pc::PnpCard> cards = pc::pnp_cards_at();

	t->rst = 1;
	// The descriptions go in while the machine is held in reset
	for (size_t c = 0; c < cards.size(); c++) {
		std::vector<uint8_t> d = cards[c].describe();
		for (size_t i = 0; i < d.size(); i++) {
			t->ld_we = 1;
			t->ld_addr = unsigned(c * pc::PNP_CARD_BYTES + i);
			t->ld_data = d[i];
			tick();
		}
	}
	t->ld_we = 0;
	tick();
	t->rst = 0;
	tick();

	expect("cards active from power-up", t->active == 3);
	expect("nothing answers before the key", inb(RD_PORT) == 0xff);

	// A wrong key: still waiting
	outb(0x279, 0);
	outb(0x279, 0x6a);
	outb(0x279, 0x12);
	expect("a wrong key: no READ_DATA port", reg_r(0x05) == 0xff);

	key();
	reg_w(0x02, 0x04);              // reset the CSNs
	reg_w(0x03, 0x00);              // Wake[0]: isolation
	reg_w(0x00, RD_PORT >> 2);

	// Isolate the cards in turn, as an enumerator does
	std::vector<std::vector<uint8_t>> found;
	for (int csn = 1; csn <= 4; csn++) {
		reg_w(0x03, 0x00);
		uint8_t id[9];
		if (!isolate(id))
			break;
		found.emplace_back(id, id + 9);
		reg_w(0x06, unsigned(csn));     // the winner's CSN
	}
	expect("two cards isolated", found.size() == 2);
	std::vector<bool> matched(cards.size());
	for (const auto &f : found)
		for (size_t c = 0; c < cards.size(); c++) {
			std::vector<uint8_t> d = cards[c].describe();
			if (std::equal(f.begin(), f.end(), d.begin()))
				matched[c] = true;
		}
	expect("their serial identifiers", matched.size() == 2 && matched[0] && matched[1]);

	// Each card's resource data and configuration
	for (size_t i = 0; i < found.size(); i++) {
		reg_w(0x03, unsigned(i + 1));   // Wake[CSN]
		size_t c = 0;
		for (size_t k = 0; k < cards.size(); k++)
			if (std::equal(found[i].begin(), found[i].end(), cards[k].describe().begin()))
				c = k;
		std::vector<uint8_t> d = cards[c].describe();
		bool same = true;
		for (unsigned k = 0; k < 9 + 64; k++) {
			if (!(reg_r(0x05) & 1))
				same = false;
			if (reg_r(0x04) != d[k])
				same = false;
		}
		char what[80];
		snprintf(what, sizeof what, "card %zu: its resource data", i + 1);
		expect(what, same);
		snprintf(what, sizeof what, "card %zu: CSN", i + 1);
		expect(what, reg_r(0x06) == int(i + 1));
		unsigned base = unsigned(reg_r(0x60)) << 8 | unsigned(reg_r(0x61));
		snprintf(what, sizeof what, "card %zu: I/O base %03X", i + 1, base);
		expect(what, base == cards[c].io[0].base);
		snprintf(what, sizeof what, "card %zu: IRQ %d", i + 1, reg_r(0x70));
		expect(what, reg_r(0x70) == cards[c].irq[0]);
		expect("active (30h)", reg_r(0x30) == 1);
		reg_w(0x30, 0);
		expect("deactivated", reg_r(0x30) == 0 && !(t->active >> c & 1));
		reg_w(0x30, 1);
		expect("active again", (t->active >> c & 1));
	}

	// Back to waiting for the key: READ_DATA gone
	reg_w(0x02, 0x02);
	expect("wait for key: nothing answers", inb(RD_PORT) == 0xff);

	// A reset makes the cards active (power-up)
	key();
	reg_w(0x03, 0x01);
	reg_w(0x30, 0);
	t->rst = 1;
	tick();
	t->rst = 0;
	tick();
	expect("a reset: active again", t->active == 3);

	t.reset();
	if (failures)
		return 1;
	printf("isapnp: ok\n");
	return 0;
}
