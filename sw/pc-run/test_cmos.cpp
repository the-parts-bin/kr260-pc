// Host tests of cmos.cpp against a fake shell: the load port's font space
// and MACH_PEEK as the AT machine has them for its CMOS RAM.

#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <unistd.h>

#include "cmos.h"

using namespace pc;

// The shell's load port and peek registers in front of a 64-byte CMOS RAM
class FakeShell : public Regs {
public:
	uint8_t ram[CMOS_BYTES] = {};

	uint32_t read(uint32_t off) override
	{
		if (off == reg::MACH_PEEK_DATA)
			return peek_ < CMOS_BYTES ? ram[peek_] : 0xff;
		return 0;               // LD_STATUS: never full
	}
	void write(uint32_t off, uint32_t v) override
	{
		if (off == reg::MACH_PEEK_ADDR)
			peek_ = v;
		else if (off == reg::LD_ADDR)
			ld_ = v;
		else if (off == reg::LD_DATA) {
			if ((ld_ & 0x80000000u) && (ld_ & 0xfffff) >= CMOS_LOAD &&
			    (ld_ & 0xfffff) < CMOS_LOAD + CMOS_BYTES)
				ram[(ld_ & 0xfffff) - CMOS_LOAD] = uint8_t(v);
			ld_++;
		}
	}

private:
	uint32_t peek_ = 0, ld_ = 0;
};

static std::tm when(int y, int mo, int d, int h, int mi, int s)
{
	std::tm t = {};
	t.tm_year = y - 1900;
	t.tm_mon = mo - 1;
	t.tm_mday = d;
	t.tm_hour = h;
	t.tm_min = mi;
	t.tm_sec = s;
	t.tm_isdst = -1;
	std::mktime(&t);        // the day of the week
	return t;
}

int main()
{
	// The time: BCD 24-hour (the AT BIOS's), binary, 12-hour
	std::vector<uint8_t> c(CMOS_BYTES, 0);
	c[0x0b] = 0x02;
	cmos_set_time(c, when(2026, 10, 24, 17, 5, 9));
	assert(c[0] == 0x09 && c[2] == 0x05 && c[4] == 0x17);
	assert(c[7] == 0x24 && c[8] == 0x10 && c[9] == 0x26 && c[0x32] == 0x20);
	assert(c[6] == 0x07);           // a Saturday
	c[0x0b] = 0x06;
	cmos_set_time(c, when(1999, 12, 31, 23, 59, 30));
	assert(c[0] == 30 && c[4] == 23 && c[9] == 99 && c[0x32] == 19);
	c[0x0b] = 0x00;
	cmos_set_time(c, when(1999, 12, 31, 23, 59, 30));
	assert(c[4] == (0x80 | 0x11));  // 11 PM
	cmos_set_time(c, when(1999, 12, 31, 0, 0, 0));
	assert(c[4] == 0x12);           // 12 AM

	// Settings: the clock does not count, the rest does
	std::vector<uint8_t> a(CMOS_BYTES, 0), b(CMOS_BYTES, 0);
	b[0] = 0x30;
	b[0x0c] = 0x90;
	assert(!cmos_settings_differ(a, b));
	b[0x10] = 0x40;
	assert(cmos_settings_differ(a, b));

	// Memory: the size and the checksum over 10h-2Dh
	std::vector<uint8_t> m(CMOS_BYTES, 0);
	m[0x10] = 0x40;
	m[0x15] = 0x80;
	m[0x16] = 0x02;
	cmos_set_memory(m, 1408);
	assert(m[0x17] == 0x80 && m[0x18] == 0x05 && m[0x30] == 0x80 && m[0x31] == 0x05);
	assert(m[0x2e] == 0x01 && m[0x2f] == 0x47);     // 40 + 80 + 02 + 80 + 05

	// Diskette drives: B takes A's type, the equipment byte the count
	cmos_set_floppies(m, 2);
	assert(m[0x10] == 0x44 && m[0x14] == 0x41);
	assert(m[0x2e] == 0x01 && m[0x2f] == 0x8c);     // + 04 + 41
	cmos_set_floppies(m, 1);
	assert(m[0x10] == 0x40 && m[0x14] == 0x01);
	m[0x14] |= 0x20;                                // the display bits stay
	cmos_set_floppies(m, 0);
	assert(m[0x10] == 0x00 && m[0x14] == 0x20);
	cmos_set_floppies(m, 1);
	assert(m[0x10] == 0x10 && m[0x14] == 0x21);

	// The keeper: the machine's defaults when there is no file, saved when
	// they change, loaded back (with the time) on the next start
	char path[] = "/tmp/test_cmosXXXXXX";
	int fd = mkstemp(path);
	assert(fd >= 0);
	close(fd);
	unlink(path);
	{
		FakeShell shell;
		shell.ram[0x0b] = 0x02;
		shell.ram[0x10] = 0x10;
		CmosKeeper k(path);
		k.start(shell);
		assert(shell.ram[0x10] == 0x10);
		assert(shell.ram[0x09] != 0 || shell.ram[0x32] != 0);  // the time went in
		k.poll(shell);                  // unchanged: no file yet
		FILE *f = fopen(path, "rb");
		assert(!f);
		shell.ram[0x10] = 0x40;         // setup: a 1.44M drive
		k.stop(shell);
	}
	{
		FakeShell shell;
		shell.ram[0x10] = 0x10;         // defaults again (a new bitstream)
		CmosKeeper k(path, 1024);
		k.start(shell);
		assert(shell.ram[0x10] == 0x40);
		assert(shell.ram[0x17] == 0x00 && shell.ram[0x18] == 0x04);
	}
	unlink(path);

	// The hard disk types, and the keeper setting them at each start
	std::vector<uint8_t> h(CMOS_BYTES, 0);
	cmos_set_disks(h, 1);
	assert(h[0x12] == 0xf0 && h[0x19] == 0x2f && h[0x1a] == 0);
	assert(h[0x2e] == 0x01 && h[0x2f] == 0x1f);
	cmos_set_disks(h, 3);
	assert(h[0x12] == 0xff && h[0x19] == 0x2f && h[0x1a] == 0x2f);
	cmos_set_disks(h, 0);
	assert(h[0x12] == 0 && h[0x19] == 0 && h[0x1a] == 0 && h[0x2e] == 0 && h[0x2f] == 0);
	{
		FakeShell shell;
		CmosKeeper k(path, -1, -1, false, 1);
		k.start(shell);
		assert(shell.ram[0x12] == 0xf0 && shell.ram[0x19] == 0x2f);
	}
	{
		FakeShell shell;
		shell.ram[0x12] = 0x20;         // a type set in the BIOS's setup stays
		CmosKeeper k(path);
		k.start(shell);
		assert(shell.ram[0x12] == 0x20);
	}

	// Local time or UTC (--rtc): two hours apart in a zone at UTC+2 (binary,
	// 24-hour; the two reads a second apart at most)
	setenv("TZ", "XXX-2", 1);
	tzset();
	std::vector<uint8_t> lt(CMOS_BYTES, 0), ut(CMOS_BYTES, 0);
	lt[0x0b] = ut[0x0b] = 0x06;
	cmos_set_now(ut, true);
	cmos_set_now(lt, false);
	int diff = (lt[0x04] * 60 + lt[0x02] - (ut[0x04] * 60 + ut[0x02]) + 24 * 60) % (24 * 60);
	assert(diff == 120 || diff == 121);
	printf("test_cmos: ok\n");
	return 0;
}
