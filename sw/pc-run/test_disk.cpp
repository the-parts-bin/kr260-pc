// Host unit tests for disk.cpp against a model of the disk mailbox registers:
// make test
#include "disk.h"

#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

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

// The mailbox as Linux sees it
struct FakeMailbox : Regs {
	uint32_t req = 0, lba = 0;
	int done = -1;          // last BLK_DONE value, -1: none
	uint32_t buf[1024] = {};

	uint32_t read(uint32_t off) override
	{
		if (off == reg::BLK_REQ)
			return req;
		if (off == reg::BLK_LBA)
			return lba;
		if (off >= reg::BLK_BUF && off < reg::BLK_BUF + 4096)
			return buf[(off - reg::BLK_BUF) / 4];
		return 0;
	}
	void write(uint32_t off, uint32_t v) override
	{
		if (off == reg::BLK_DONE) {
			done = v;
			req = 0;
		} else if (off >= reg::BLK_BUF && off < reg::BLK_BUF + 4096) {
			buf[(off - reg::BLK_BUF) / 4] = v;
		}
	}
	void request(bool write, unsigned dev, unsigned count, uint32_t at)
	{
		req = 1 | write << 1 | dev << 2 | count << 4;
		lba = at;
		done = -1;
	}
	uint8_t byte(unsigned i) const { return reinterpret_cast<const uint8_t *>(buf)[i]; }
	void set_byte(unsigned i, uint8_t v) { reinterpret_cast<uint8_t *>(buf)[i] = v; }
};

std::string make_image(const char *name, unsigned sectors, bool vhd)
{
	std::string path = std::string(P_tmpdir) + "/pcrun_test_" + name + "_" + std::to_string(getpid());
	FILE *f = fopen(path.c_str(), "wb");
	for (unsigned i = 0; i < sectors * SECTOR; i++)
		fputc(uint8_t(i / SECTOR + i), f);
	if (vhd) {
		char footer[SECTOR] = "conectix";
		fwrite(footer, 1, SECTOR, f);
	}
	fclose(f);
	return path;
}

}  // namespace

int main()
{
	std::string err;
	std::string img = make_image("img", 64, false), vhd = make_image("vhd", 32, true);

	DiskService svc;
	FakeMailbox mb;

	auto d0 = std::make_unique<DiskImage>();
	expect("open img", d0->open(img, false, err));
	expect("img size", d0->sectors() == 64);
	svc.attach(0, std::move(d0));
	auto d1 = std::make_unique<DiskImage>();
	expect("open vhd", d1->open(vhd, true, err));
	expect("vhd size (footer excluded)", d1->sectors() == 32);
	svc.attach(1, std::move(d1));

	expect("idle", !svc.poll(mb));

	// Read 2 sectors at LBA 5
	mb.request(false, 0, 2, 5);
	expect("read handled", svc.poll(mb));
	expect("read ok", mb.done == 0);
	bool same = true;
	for (unsigned i = 0; i < 2 * SECTOR; i++)
		same &= mb.byte(i) == uint8_t((5 * SECTOR + i) / SECTOR + 5 * SECTOR + i);
	expect("read data", same);

	// Write 1 sector at LBA 7, read it back
	for (unsigned i = 0; i < SECTOR; i++)
		mb.set_byte(i, uint8_t(0xa5 ^ i));
	mb.request(true, 0, 1, 7);
	svc.poll(mb);
	expect("write ok", mb.done == 0);
	memset(mb.buf, 0, sizeof(mb.buf));
	mb.request(false, 0, 1, 7);
	svc.poll(mb);
	same = true;
	for (unsigned i = 0; i < SECTOR; i++)
		same &= mb.byte(i) == uint8_t(0xa5 ^ i);
	expect("write data", mb.done == 0 && same);

	// Errors: beyond the end, read-only image, missing device, bad count
	mb.request(false, 0, 2, 63);
	svc.poll(mb);
	expect("past end", mb.done == 1);
	mb.request(true, 1, 1, 0);
	svc.poll(mb);
	expect("read-only", mb.done == 1);
	mb.request(false, 2, 1, 0);
	svc.poll(mb);
	expect("no device", mb.done == 1);
	mb.request(false, 0, 9, 0);
	svc.poll(mb);
	expect("count", mb.done == 1);
	expect("counters", svc.requests() == 7 && svc.errors() == 4);

	unlink(img.c_str());
	unlink(vhd.c_str());
	printf("%s\n", failures ? "FAIL" : "PASS");
	return failures != 0;
}
