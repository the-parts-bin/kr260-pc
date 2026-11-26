#include "cmos.h"

#include <cstdio>

namespace pc {

std::vector<uint8_t> cmos_read(Regs &regs)
{
	std::vector<uint8_t> cmos(CMOS_BYTES);
	for (unsigned i = 0; i < CMOS_BYTES; i++) {
		regs.write(reg::MACH_PEEK_ADDR, i);
		// The address crosses into the machine's clock and the byte back:
		// a few clocks, less than one register read takes
		regs.read(reg::MACH_PEEK_DATA);
		cmos[i] = uint8_t(regs.read(reg::MACH_PEEK_DATA));
	}
	return cmos;
}

void cmos_write(Regs &regs, const std::vector<uint8_t> &cmos)
{
	regs.write(reg::LD_ADDR, CMOS_LOAD | 0x80000000u);
	for (size_t i = 0; i < cmos.size() && i < CMOS_BYTES; i++) {
		while (regs.read(reg::LD_STATUS) & 1) {
		}
		regs.write(reg::LD_DATA, cmos[i]);
	}
}

void cmos_set_time(std::vector<uint8_t> &cmos, const std::tm &t)
{
	const bool binary = cmos[0x0b] & 0x04;
	const bool h24 = cmos[0x0b] & 0x02;
	auto enc = [binary](int v) { return uint8_t(binary ? v : (v / 10) << 4 | v % 10); };
	cmos[0x00] = enc(t.tm_sec > 59 ? 59 : t.tm_sec);
	cmos[0x02] = enc(t.tm_min);
	if (h24)
		cmos[0x04] = enc(t.tm_hour);
	else
		cmos[0x04] = uint8_t(enc(t.tm_hour % 12 == 0 ? 12 : t.tm_hour % 12) |
				     (t.tm_hour >= 12 ? 0x80 : 0));
	cmos[0x06] = enc(t.tm_wday + 1);
	cmos[0x07] = enc(t.tm_mday);
	cmos[0x08] = enc(t.tm_mon + 1);
	cmos[0x09] = enc((t.tm_year + 1900) % 100);
	cmos[0x32] = enc((t.tm_year + 1900) / 100);
}

void cmos_set_now(std::vector<uint8_t> &cmos, bool utc)
{
	std::time_t now = std::time(nullptr);
	std::tm t;
	if (utc)
		gmtime_r(&now, &t);
	else
		localtime_r(&now, &t);
	cmos_set_time(cmos, t);
}

namespace {

// The checksum over 10h-2Dh (2Eh high byte, 2Fh low byte)
void set_checksum(std::vector<uint8_t> &cmos)
{
	unsigned sum = 0;
	for (unsigned i = 0x10; i < 0x2e; i++)
		sum += cmos[i];
	cmos[0x2e] = uint8_t(sum >> 8);
	cmos[0x2f] = uint8_t(sum);
}

}  // namespace

void cmos_set_memory(std::vector<uint8_t> &cmos, unsigned ext_kb)
{
	cmos[0x17] = cmos[0x30] = uint8_t(ext_kb);
	cmos[0x18] = cmos[0x31] = uint8_t(ext_kb >> 8);
	// Memory above 16 MB in 64K units (QEMU's convention, which SeaBIOS
	// reads: the PCI machine); AT machines end below
	if (ext_kb > 15360) {
		cmos[0x34] = uint8_t((ext_kb - 15360) / 64);
		cmos[0x35] = uint8_t((ext_kb - 15360) / 64 >> 8);
	}
	set_checksum(cmos);
}

void cmos_set_floppies(std::vector<uint8_t> &cmos, unsigned floppies)
{
	unsigned a = cmos[0x10] >> 4, b = cmos[0x10] & 0x0f;
	if (floppies == 0)
		a = 0;
	else if (a == 0)
		a = 1;                          // 360K
	if (floppies < 2)
		b = 0;
	else if (b == 0)
		b = a;
	cmos[0x10] = uint8_t(a << 4 | b);
	// Equipment: [0] diskette drives, [7:6] their number - 1
	cmos[0x14] = uint8_t((cmos[0x14] & 0x3e) | (floppies ? 0x01 | (floppies - 1) << 6 : 0));
	set_checksum(cmos);
}

void cmos_set_disks(std::vector<uint8_t> &cmos, unsigned disks)
{
	cmos[0x12] = uint8_t((disks & 1 ? 0xf0 : 0) | (disks & 2 ? 0x0f : 0));
	cmos[0x19] = disks & 1 ? 47 : 0;        // (type 15: the type's here)
	cmos[0x1a] = disks & 2 ? 47 : 0;
	set_checksum(cmos);
}

bool cmos_settings_differ(const std::vector<uint8_t> &a, const std::vector<uint8_t> &b)
{
	if (a.size() != b.size())
		return true;
	for (size_t i = 0x0e; i < a.size(); i++)
		if (a[i] != b[i])
			return true;
	return a[0x0b] != b[0x0b] || (a[0x0a] & 0x7f) != (b[0x0a] & 0x7f);
}

void CmosKeeper::start(Regs &regs)
{
	std::vector<uint8_t> cmos;
	if (FILE *f = fopen(path_.c_str(), "rb")) {
		cmos.resize(CMOS_BYTES);
		if (fread(cmos.data(), 1, CMOS_BYTES, f) != CMOS_BYTES)
			cmos.clear();
		fclose(f);
	}
	if (cmos.empty())
		cmos = cmos_read(regs);         // the machine's defaults
	else
		printf("cmos: %s\n", path_.c_str());
	cmos_set_now(cmos, utc_);
	if (ext_kb_ >= 0)
		cmos_set_memory(cmos, unsigned(ext_kb_));
	if (floppies_ >= 0)
		cmos_set_floppies(cmos, unsigned(floppies_));
	if (disks_ >= 0)
		cmos_set_disks(cmos, unsigned(disks_));
	cmos_write(regs, cmos);
	saved_ = cmos;
}

void CmosKeeper::poll(Regs &regs)
{
	std::vector<uint8_t> cmos = cmos_read(regs);
	if (!saved_.empty() && !cmos_settings_differ(cmos, saved_))
		return;
	std::string tmp = path_ + ".new";
	FILE *f = fopen(tmp.c_str(), "wb");
	if (!f) {
		perror(tmp.c_str());
		return;
	}
	bool ok = fwrite(cmos.data(), 1, cmos.size(), f) == cmos.size();
	ok = fclose(f) == 0 && ok;
	if (ok && rename(tmp.c_str(), path_.c_str()) == 0)
		saved_ = cmos;
	else
		perror(path_.c_str());
}

}  // namespace pc
