// Host unit tests for ide.cpp: the AT's IDE drives as the channel hardware
// (rtl/storage/ide_chan.sv) asks them, events in, responses and buffer out:
// make test
#include "ide.h"

#include <unistd.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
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

// An image file of n sectors, sector i filled with (i + k) & 0xff
std::string make_image(const char *name, unsigned sectors, unsigned k)
{
	char path[] = "/tmp/test_ideXXXXXX";
	int fd = mkstemp(path);
	std::vector<uint8_t> d(size_t(sectors) * SECTOR);
	for (unsigned i = 0; i < sectors; i++)
		memset(&d[size_t(i) * SECTOR], int((i + k) & 0xff), SECTOR);
	if (write(fd, d.data(), d.size()) != ssize_t(d.size()))
		exit(1);
	close(fd);
	printf("%s: %s\n", name, path);
	return path;
}

std::unique_ptr<DiskImage> open_image(const std::string &path, bool ro)
{
	auto img = std::make_unique<DiskImage>();
	std::string err;
	if (!img->open(path, ro, err)) {
		printf("%s\n", err.c_str());
		exit(1);
	}
	return img;
}

IdeEvent event(IdeEvent::Type t, unsigned slot, uint8_t command = 0)
{
	IdeEvent e {};
	e.type = t;
	e.chan = slot / 2;
	e.drive = slot % 2;
	e.command = command;
	e.drvhead = uint8_t(0xa0 | e.drive << 4);
	return e;
}

// The event the hardware sends after a phase, its task file from r
IdeEvent after(const IdeResponse &r, unsigned slot, uint8_t command)
{
	IdeEvent e = event(r.phase == IdeResponse::In ? IdeEvent::In : IdeEvent::Out, slot, command);
	e.count = r.count;
	e.sect = r.sect;
	e.cyl_lo = r.cyl_lo;
	e.cyl_hi = r.cyl_hi;
	return e;
}

}  // namespace

int main()
{
	std::string hd = make_image("disk", 100, 0);
	std::string cd = make_image("cd", 16 * 4 + 8, 0x40);    // 18 CD sectors
	IdeService ide;
	ide.attach(0, IdeKind::Disk, open_image(hd, false));
	ide.attach(2, IdeKind::Cdrom, open_image(cd, true));
	expect("present: pm, sm", ide.present() == 0x5);
	uint8_t buf[IDE_BUF];

	// Signatures
	IdeResponse r = ide.handle(event(IdeEvent::Reset, 0), buf);
	expect("disk reset: DRDY", r.status == 0x50 && r.error == 1 && r.cyl_lo == 0 && r.phase == IdeResponse::Done);
	r = ide.handle(event(IdeEvent::Reset, 2), buf);
	expect("cd reset: signature", r.status == 0 && r.cyl_lo == 0x14 && r.cyl_hi == 0xeb);

	// IDENTIFY DEVICE: 512 bytes in
	r = ide.handle(event(IdeEvent::Command, 0, 0xec), buf);
	expect("identify: data in", r.phase == IdeResponse::In && r.bytes == 512 && r.block == 512 && r.irq);
	expect("identify: fixed disk, 100 sectors", buf[0] == 0x40 && buf[120] == 100);
	r = ide.handle(after(r, 0, 0xec), buf);
	expect("identify: done", r.phase == IdeResponse::Done && r.status == 0x50);

	// READ SECTORS, 10 from LBA 5: 8, then 2
	IdeEvent ev = event(IdeEvent::Command, 0, 0x20);
	ev.drvhead |= 0x40;
	ev.sect = 5;
	ev.count = 10;
	r = ide.handle(ev, buf);
	expect("read: 8 sectors in", r.phase == IdeResponse::In && r.bytes == 8 * 512 && r.block == 512);
	expect("read: data of sector 5..12", buf[0] == 5 && buf[7 * 512] == 12);
	r = ide.handle(after(r, 0, 0x20), buf);
	expect("read: 2 more", r.phase == IdeResponse::In && r.bytes == 2 * 512 && buf[512] == 14);
	r = ide.handle(after(r, 0, 0x20), buf);
	expect("read: done, no interrupt", r.phase == IdeResponse::Done && !r.irq && r.status == 0x50);

	// WRITE SECTORS, 1 at LBA 99: data out, then done with an interrupt
	ev = event(IdeEvent::Command, 0, 0x30);
	ev.drvhead |= 0x40;
	ev.sect = 99;
	ev.count = 1;
	r = ide.handle(ev, buf);
	expect("write: data out, no first interrupt", r.phase == IdeResponse::Out && r.bytes == 512 && !r.irq);
	memset(buf, 0xa5, 512);
	r = ide.handle(after(r, 0, 0x30), buf);
	expect("write: done", r.phase == IdeResponse::Done && r.irq && r.status == 0x50);
	ev = event(IdeEvent::Command, 0, 0x20);
	ev.drvhead |= 0x40;
	ev.sect = 99;
	ev.count = 1;
	r = ide.handle(ev, buf);
	expect("write: read back", buf[0] == 0xa5 && buf[511] == 0xa5);

	// Past the end
	ev.sect = 100;
	r = ide.handle(ev, buf);
	expect("read past the end: IDNF", r.status & 1 && r.error == 0x10);

	// A disk aborts PACKET; the CD aborts IDENTIFY DEVICE with its signature
	r = ide.handle(event(IdeEvent::Command, 0, 0xa0), buf);
	expect("disk: packet aborted", r.status & 1 && r.error == 4);
	r = ide.handle(event(IdeEvent::Command, 2, 0xec), buf);
	expect("cd: identify device aborted", r.status & 1 && r.cyl_lo == 0x14 && r.cyl_hi == 0xeb);
	r = ide.handle(event(IdeEvent::Command, 2, 0xa1), buf);
	expect("cd: identify packet device", r.phase == IdeResponse::In && buf[0] == 0xc0 && buf[1] == 0x85);

	// Packet commands: PACKET, the 12 bytes out, then the command
	auto packet = [&](std::vector<uint8_t> p, uint16_t limit = 0x800) {
		IdeEvent e = event(IdeEvent::Command, 2, 0xa0);
		e.cyl_lo = uint8_t(limit);
		e.cyl_hi = uint8_t(limit >> 8);
		IdeResponse rr = ide.handle(e, buf);
		expect("packet: 12 bytes out, CoD", rr.phase == IdeResponse::Out && rr.bytes == 12 && rr.count == 1);
		p.resize(12);
		memcpy(buf, p.data(), 12);
		return ide.handle(after(rr, 2, 0xa0), buf);
	};
	r = packet({ 0x00 });
	expect("TEST UNIT READY: unit attention", r.status & 1 && r.error >> 4 == 6 && r.count == 3);
	r = packet({ 0x03, 0, 0, 0, 18 });
	expect("REQUEST SENSE: 18 bytes", r.phase == IdeResponse::In && r.bytes == 18 && r.atapi && r.count == 2);
	expect("REQUEST SENSE: key 6, 28h", buf[2] == 6 && buf[12] == 0x28);
	r = ide.handle(after(r, 2, 0xa0), buf);
	expect("REQUEST SENSE: status phase", r.phase == IdeResponse::Done && r.count == 3 && r.status == 0x50 && r.irq);
	r = packet({ 0x00 });
	expect("TEST UNIT READY: good", r.status == 0x50 && r.count == 3);
	r = packet({ 0x25 });
	expect("READ CAPACITY", r.bytes == 8 && buf[3] == 17 && buf[6] == 8);
	ide.handle(after(r, 2, 0xa0), buf);

	// READ(10): 3 sectors from 15, limit 2048 a DRQ block: 2, then 1
	r = packet({ 0x28, 0, 0, 0, 0, 15, 0, 0, 3 });
	expect("READ(10): 2 sectors", r.phase == IdeResponse::In && r.bytes == 4096 && r.block == 2048);
	expect("READ(10): sector 15's data", buf[0] == ((15 * 4 + 0x40) & 0xff) && buf[2048] == ((16 * 4 + 0x40) & 0xff));
	r = ide.handle(after(r, 2, 0xa0), buf);
	expect("READ(10): the third", r.phase == IdeResponse::In && r.bytes == 2048);
	r = ide.handle(after(r, 2, 0xa0), buf);
	expect("READ(10): status", r.phase == IdeResponse::Done && r.status == 0x50);
	r = packet({ 0x28, 0, 0, 0, 0, 17, 0, 0, 2 });
	expect("READ(10) past the end: illegal", r.status & 1 && r.error >> 4 == 5);
	r = packet({ 0x43, 0, 0, 0, 0, 0, 0, 0, 20 });
	expect("READ TOC: track 1, lead-out", r.bytes == 20 && buf[6] == 1 && buf[14] == 0xaa && buf[19] == 18);
	ide.handle(after(r, 2, 0xa0), buf);

	// A CUE sheet: track 1 data (MODE1/2352, 4 sectors whose user data is
	// 80h + the sector), track 2 audio (3 frames: left the sample index plus
	// 1000 x the frame, right its negative)
	std::string bin = "/tmp/test_ide_cd.bin", cue = "/tmp/test_ide_cd.cue";
	{
		std::vector<uint8_t> d(7 * 2352);
		for (unsigned i = 0; i < 4; i++)
			memset(&d[i * 2352 + 16], 0x80 + int(i), 2048);
		for (unsigned f = 0; f < 3; f++)
			for (unsigned k = 0; k < 588; k++) {
				int16_t l = int16_t(f * 1000 + k), rr = int16_t(-l);
				uint8_t *q = &d[(4 + f) * 2352 + 4 * k];
				q[0] = uint8_t(l); q[1] = uint8_t(l >> 8); q[2] = uint8_t(rr); q[3] = uint8_t(rr >> 8);
			}
		FILE *f = fopen(bin.c_str(), "wb");
		fwrite(d.data(), 1, d.size(), f);
		fclose(f);
		f = fopen(cue.c_str(), "w");
		fprintf(f, "FILE \"TEST_IDE_CD.BIN\" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n"
			   "  TRACK 02 AUDIO\n    INDEX 00 00:00:03\n    INDEX 01 00:00:04\n");
		fclose(f);
	}
	ide.change_disc(2, open_image(cue, true));
	r = packet({ 0x00 });
	expect("cue: unit attention", r.error >> 4 == 6);
	r = packet({ 0x43, 0, 0, 0, 0, 0, 0, 0, 28 });
	expect("cue: READ TOC: tracks 1-2", r.bytes == 28 && buf[2] == 1 && buf[3] == 2);
	expect("cue: track 1 data at 0", buf[5] == 0x14 && buf[6] == 1 && buf[11] == 0);
	expect("cue: track 2 audio at 4", buf[13] == 0x10 && buf[14] == 2 && buf[19] == 4);
	expect("cue: lead-out at 7", buf[22] == 0xaa && buf[27] == 7);
	ide.handle(after(r, 2, 0xa0), buf);
	r = packet({ 0x28, 0, 0, 0, 0, 1, 0, 0, 1 });
	expect("cue: READ(10) of a MODE1/2352 sector", r.bytes == 2048 && buf[0] == 0x81 && buf[2047] == 0x81);
	ide.handle(after(r, 2, 0xa0), buf);
	r = packet({ 0x28, 0, 0, 0, 0, 4, 0, 0, 1 });
	expect("cue: READ(10) of audio: illegal mode", r.status & 1 && r.error >> 4 == 5);
	r = packet({ 0x03, 0, 0, 0, 18 });
	expect("cue: sense 64h", buf[12] == 0x64);
	ide.handle(after(r, 2, 0xa0), buf);
	r = packet({ 0x45, 0, 0, 0, 0, 0, 0, 0, 1 });
	expect("cue: PLAY AUDIO of data: illegal", r.status & 1 && r.error >> 4 == 5);
	int16_t lr[2 * 1200];
	expect("cue: nothing plays", !ide.audio_fill(lr, 4));
	r = packet({ 0x47, 0, 0, 0, 2, 4, 0, 2, 7 });        // MSF 00:02:04 to 00:02:07
	expect("cue: PLAY AUDIO MSF", r.status == 0x50);
	r = packet({ 0x42, 0, 0x40, 1, 0, 0, 0, 0, 16 });
	expect("cue: sub-channel: playing, track 2, at 4", r.bytes == 16 && buf[1] == 0x11 &&
	       buf[6] == 2 && buf[11] == 4 && buf[15] == 0);
	ide.handle(after(r, 2, 0xa0), buf);
	expect("cue: samples", ide.audio_fill(lr, 600) && lr[0] == 0 && lr[1] == 0 &&
	       lr[2 * 587] == 587 && lr[2 * 588] == 1000 && lr[2 * 588 + 1] == -1000);
	r = packet({ 0x4b, 0, 0, 0, 0, 0, 0, 0, 0 });       // pause
	expect("cue: pause", r.status == 0x50 && !ide.audio_fill(lr, 4));
	r = packet({ 0x4b, 0, 0, 0, 0, 0, 0, 0, 1 });       // resume
	expect("cue: resume", ide.audio_fill(lr, 1) && lr[0] == 1012);
	ide.audio_fill(lr, 1200);                             // past the end: silence
	expect("cue: silence after the end", lr[2 * 1199] == 0);
	r = packet({ 0x42, 0, 0x40, 1, 0, 0, 0, 0, 16 });
	expect("cue: sub-channel: completed", buf[1] == 0x13);
	ide.handle(after(r, 2, 0xa0), buf);
	r = packet({ 0x42, 0, 0x40, 1, 0, 0, 0, 0, 16 });
	expect("cue: sub-channel: then no status", buf[1] == 0x15);
	ide.handle(after(r, 2, 0xa0), buf);
	unlink(bin.c_str());
	unlink(cue.c_str());

	// A disc change: unit attention again; no disc: not ready
	ide.change_disc(2, nullptr);
	r = packet({ 0x00 });
	expect("eject: unit attention", r.error >> 4 == 6);
	r = packet({ 0x00 });
	expect("no disc: not ready", r.error >> 4 == 2);

	unlink(hd.c_str());
	unlink(cd.c_str());
	printf("test_ide: %s\n", failures ? "FAILED" : "ok");
	return failures ? 1 : 0;
}
