#include "la.h"

#include <cstdio>
#include <cstdlib>
#include <vector>

namespace pc {

namespace {

const char *const SET_NAMES[8] = { "cpu", "isa", "pc", "dma", "cpu32", "5", "6", "7" };

void ld(Regs &regs, uint32_t off, const std::vector<uint8_t> &bytes)
{
	regs.write(reg::LD_ADDR, (LA_LOAD + off) | 0x80000000u);
	for (uint8_t b : bytes) {
		while (regs.read(reg::LD_STATUS) & 1) {
		}
		regs.write(reg::LD_DATA, b);
	}
}

uint32_t peek(Regs &regs, uint32_t addr)
{
	regs.write(reg::MACH_PEEK_ADDR, addr);
	// The address crosses into the machine's clock and the value back
	regs.read(reg::MACH_PEEK_DATA);
	regs.read(reg::MACH_PEEK_DATA);
	return regs.read(reg::MACH_PEEK_DATA);
}

std::vector<uint8_t> le64(uint64_t v)
{
	std::vector<uint8_t> b;
	for (int i = 0; i < 8; i++)
		b.push_back(uint8_t(v >> 8 * i));
	return b;
}

void put32(FILE *f, uint32_t v)
{
	uint8_t b[4] = { uint8_t(v), uint8_t(v >> 8), uint8_t(v >> 16), uint8_t(v >> 24) };
	fwrite(b, 1, 4, f);
}

}  // namespace

int la_set(const std::string &name)
{
	for (int i = 0; i < 5; i++)
		if (name == SET_NAMES[i] || name == std::to_string(i))
			return i;
	return -1;
}

void la_arm(Regs &regs, const LaConfig &cfg)
{
	ld(regs, 0x00, { 0x04 });                       // stop
	ld(regs, 0x01, { uint8_t((cfg.set & 3) | (cfg.set & 4 ? 8 : 0) | (cfg.every ? 4 : 0)), uint8_t(cfg.post),
			 uint8_t(cfg.post >> 8) });
	ld(regs, 0x08, le64(cfg.match));
	ld(regs, 0x10, le64(cfg.mask));
	ld(regs, 0x18, le64(cfg.qmask));
	ld(regs, 0x00, { 0x01 });                       // arm
}

void la_force(Regs &regs)
{
	ld(regs, 0x00, { 0x02 });
}

void la_stop(Regs &regs)
{
	ld(regs, 0x00, { 0x04 });
}

LaStatus la_status(Regs &regs)
{
	uint32_t s = peek(regs, 0x41);
	LaStatus st;
	st.done = s >> 31 & 1;
	st.triggered = s >> 30 & 1;
	st.armed = s >> 29 & 1;
	st.wrapped = s >> 28 & 1;
	st.entries = 1024u << (s >> 24 & 15);
	st.set = (s >> 16 & 3) | (s >> 17 & 4);
	st.every = s >> 18 & 1;
	st.next = s & 0xffff;
	st.trigger = peek(regs, 0x42) & 0xffff;
	return st;
}

std::string la_describe(const LaStatus &s)
{
	char buf[128];
	snprintf(buf, sizeof(buf), "%s set=%s%s entries=%u next=%u trigger=%u",
		 s.done ? "done" : s.armed ? (s.triggered ? "triggered" : "armed") : "stopped",
		 SET_NAMES[s.set], s.every ? " every" : "", s.entries, s.next, s.trigger);
	return buf;
}

bool la_dump(Regs &regs, const std::string &path, std::string &err)
{
	LaStatus st = la_status(regs);
	if (st.armed) {
		err = "still capturing (la stop first)";
		return false;
	}
	if (st.entries > 16384) {
		err = "no analyzer in this bitstream";
		return false;
	}
	unsigned first = st.wrapped ? st.next : 0;
	unsigned n = st.wrapped ? st.entries : st.next;
	unsigned trig = st.triggered ? (st.trigger - first) & (st.entries - 1) : n;
	FILE *f = fopen(path.c_str(), "wb");
	if (!f) {
		err = path + ": cannot write";
		return false;
	}
	fwrite("PCLA", 1, 4, f);
	put32(f, 1);
	put32(f, st.set);
	put32(f, n);
	put32(f, trig);
	for (unsigned i = 0; i < n; i++) {
		unsigned e = (first + i) & (st.entries - 1);
		uint32_t lo = peek(regs, 0x4000 | e), hi = peek(regs, 0x8000 | e), dt = peek(regs, 0xc000 | e);
		put32(f, lo);
		put32(f, hi);
		put32(f, dt & 0xff);
	}
	bool ok = fclose(f) == 0;
	if (!ok)
		err = path + ": write failed";
	return ok;
}

}  // namespace pc
