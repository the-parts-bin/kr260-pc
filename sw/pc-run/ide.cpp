#include "ide.h"

#include <algorithm>
#include <cstring>

#include "cdimage.h"

namespace pc {

namespace {

// Status and error bits
constexpr uint8_t BSY = 0x80, DRDY = 0x40, DSC = 0x10, ERR = 0x01;
constexpr uint8_t ABRT = 0x04, IDNF = 0x10;
// ATAPI interrupt reason (the sector count register)
constexpr uint8_t IR_CMD = 1, IR_DATA_IN = 2, IR_STATUS = 3;
// Sense keys
constexpr uint8_t SK_NONE = 0, SK_NOT_READY = 2, SK_MEDIUM = 3, SK_ILLEGAL = 5, SK_ATTENTION = 6;

constexpr unsigned HEADS = 16, SPT = 63;
constexpr unsigned CD_SECTOR = 2048;

void put_string(uint8_t *words, unsigned first, unsigned n, const char *s)
{
	// ATA strings: two characters a word, the first in the high byte
	unsigned len = strlen(s);
	for (unsigned i = 0; i < n * 2; i++) {
		char c = i < len ? s[i] : ' ';
		words[2 * first + (i ^ 1)] = uint8_t(c);
	}
}

void put_word(uint8_t *words, unsigned i, uint16_t v)
{
	words[2 * i] = uint8_t(v);
	words[2 * i + 1] = uint8_t(v >> 8);
}

void put_be32(uint8_t *p, uint32_t v)
{
	p[0] = uint8_t(v >> 24);
	p[1] = uint8_t(v >> 16);
	p[2] = uint8_t(v >> 8);
	p[3] = uint8_t(v);
}

uint32_t be32(const uint8_t *p)
{
	return uint32_t(p[0]) << 24 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 8 | p[3];
}

// Minutes, seconds, frames of an LBA (150 frames of lead-in)
void put_msf(uint8_t *p, uint32_t lba)
{
	uint32_t f = lba + 150;
	p[0] = 0;
	p[1] = uint8_t(f / (75 * 60));
	p[2] = uint8_t(f / 75 % 60);
	p[3] = uint8_t(f % 75);
}

}  // namespace

const char *const IDE_SLOT_NAMES[IDE_SLOTS] = { "pm", "ps", "sm", "ss" };

int ide_slot(const std::string &name)
{
	for (unsigned s = 0; s < IDE_SLOTS; s++)
		if (name == IDE_SLOT_NAMES[s])
			return int(s);
	return -1;
}

IdeEvent IdeEvent::decode(uint64_t ext)
{
	IdeEvent e;
	e.type = Type(ext & 3);
	e.drive = ext >> 2 & 1;
	e.chan = ext >> 3 & 1;
	e.command = uint8_t(ext >> 8);
	e.features = uint8_t(ext >> 16);
	e.count = uint8_t(ext >> 24);
	e.sect = uint8_t(ext >> 32);
	e.cyl_lo = uint8_t(ext >> 40);
	e.cyl_hi = uint8_t(ext >> 48);
	e.drvhead = uint8_t(ext >> 56);
	return e;
}

void IdeResponse::encode(uint32_t w[3]) const
{
	w[0] = status | uint32_t(error) << 8 | uint32_t(count) << 16 | uint32_t(sect) << 24;
	w[1] = cyl_lo | uint32_t(cyl_hi) << 8 | uint32_t(phase) << 16 | uint32_t(irq) << 18 |
	       uint32_t(atapi) << 19 | uint32_t(byte_mode) << 20;
	w[2] = (bytes & 0x1fff) | (block & 0x1fff) << 16;
}

struct IdeService::Drive {
	IdeKind kind = IdeKind::None;
	std::unique_ptr<DiskImage> img;

	// ATA disk
	unsigned cyls = 0;
	uint8_t mult = 0;           // READ/WRITE MULTIPLE block (sectors), 0 not set
	bool xfer8 = false;         // SET FEATURES 01h: 8-bit data transfers
	uint8_t cmd = 0;
	uint64_t lba = 0;           // next sector of the command
	unsigned left = 0;          // sectors left
	unsigned chunk = 0;         // sectors in the buffer
	bool lba_mode = false;
	uint8_t drvhead = 0;

	// ATAPI CD-ROM: the disc (from img's path: an ISO or a CUE sheet)
	std::unique_ptr<CdImage> cd;
	bool attention = true;
	uint8_t sense_key = 0, asc = 0, ascq = 0;
	uint8_t pkt[12] = {};
	unsigned limit = 2048;      // the host's byte count per DRQ
	bool reading = false;       // READ(10/12) under way
	uint32_t rd_lba = 0, rd_left = 0;
	// Audio play: frames [play_lba, play_end), the frame being played out
	enum Audio : uint8_t { A_NONE = 0x15, A_PLAYING = 0x11, A_PAUSED = 0x12, A_DONE = 0x13,
			       A_ERROR = 0x14 } audio = A_NONE;
	uint32_t play_lba = 0, play_end = 0;
	uint8_t frame[CD_RAW] = {};
	unsigned frame_pos = CD_FRAME_SAMPLES;  // samples of frame played (all: read the next)
	uint8_t vol[2] = { 0xff, 0xff };        // audio control page: ports 0 and 1
	uint8_t chsel[2] = { 0x01, 0x02 };      // ...their channels (left, right)

	uint64_t sectors() const { return img ? img->sectors() : 0; }
	uint32_t cd_sectors() const { return cd ? cd->leadout() : 0; }
	void load_disc()
	{
		cd.reset();
		audio = A_NONE;
		if (!img)
			return;
		auto c = std::make_unique<CdImage>();
		std::string err;
		if (c->open(img->path(), err))
			cd = std::move(c);
	}
};

IdeService::IdeService() = default;
IdeService::~IdeService() = default;

void IdeService::attach(unsigned slot, IdeKind kind, std::unique_ptr<DiskImage> image)
{
	if (slot >= IDE_SLOTS)
		return;
	auto d = std::make_unique<Drive>();
	d->kind = kind;
	d->img = std::move(image);
	if (kind == IdeKind::Disk)
		d->cyls = unsigned(std::min<uint64_t>(d->sectors() / (HEADS * SPT), 16383));
	if (kind == IdeKind::Cdrom)
		d->load_disc();
	drives_[slot] = std::move(d);
}

void IdeService::detach(unsigned slot)
{
	if (slot < IDE_SLOTS)
		drives_[slot].reset();
}

void IdeService::change_disc(unsigned slot, std::unique_ptr<DiskImage> image)
{
	if (slot >= IDE_SLOTS || !drives_[slot] || drives_[slot]->kind != IdeKind::Cdrom)
		return;
	drives_[slot]->img = std::move(image);
	drives_[slot]->load_disc();
	drives_[slot]->attention = true;
}

IdeKind IdeService::kind(unsigned slot) const
{
	return slot < IDE_SLOTS && drives_[slot] ? drives_[slot]->kind : IdeKind::None;
}

DiskImage *IdeService::image(unsigned slot) const
{
	return slot < IDE_SLOTS && drives_[slot] ? drives_[slot]->img.get() : nullptr;
}

uint32_t IdeService::present() const
{
	uint32_t m = 0;
	for (unsigned s = 0; s < IDE_SLOTS; s++)
		if (drives_[s] && drives_[s]->kind != IdeKind::None)
			m |= 1u << s;
	return m;
}

namespace {

using Drive = IdeService::Drive;

// The task file as the event left it
IdeResponse tf(const IdeEvent &ev)
{
	IdeResponse r;
	r.count = ev.count;
	r.sect = ev.sect;
	r.cyl_lo = ev.cyl_lo;
	r.cyl_hi = ev.cyl_hi;
	return r;
}

IdeResponse signature(Drive &d, const IdeEvent &ev)
{
	IdeResponse r = tf(ev);
	r.error = 0x01;
	r.count = 1;
	r.sect = 1;
	if (d.kind == IdeKind::Cdrom) {
		r.cyl_lo = 0x14;
		r.cyl_hi = 0xeb;
		r.status = 0;
	} else {
		r.cyl_lo = 0;
		r.cyl_hi = 0;
		r.status = DRDY | DSC;
	}
	return r;
}

IdeResponse abort_(Drive &d, const IdeEvent &ev)
{
	IdeResponse r = tf(ev);
	if (d.kind == IdeKind::Cdrom) {
		r = signature(d, ev);
		r.status = DRDY;
	}
	r.error = ABRT;
	r.status |= DRDY | ERR;
	r.irq = true;
	return r;
}

// ------------------------------------------------------------------------
// ATA hard disk (as rtl/storage/ata_disk.sv)

void disk_identify(Drive &d, uint8_t *b)
{
	memset(b, 0, 512);
	uint64_t n = d.sectors();
	uint32_t chs = d.cyls * HEADS * SPT;
	uint32_t n28 = uint32_t(std::min<uint64_t>(n, 0x0fffffff));
	put_word(b, 0, 0x0040);                 // fixed disk
	put_word(b, 1, uint16_t(d.cyls));
	put_word(b, 3, HEADS);
	put_word(b, 6, SPT);
	put_string(b, 10, 10, "00000000000000000001");
	put_string(b, 23, 4, "1.0");
	put_string(b, 27, 20, "KR260 PC ATA DISK");
	put_word(b, 47, 0x8008);                // up to 8 sectors a block
	put_word(b, 49, 0x0200);                // LBA
	put_word(b, 53, 0x0001);
	put_word(b, 54, uint16_t(d.cyls));
	put_word(b, 55, HEADS);
	put_word(b, 56, SPT);
	put_word(b, 57, uint16_t(chs));
	put_word(b, 58, uint16_t(chs >> 16));
	put_word(b, 59, d.mult ? 0x0100 | d.mult : 0);
	put_word(b, 60, uint16_t(n28));
	put_word(b, 61, uint16_t(n28 >> 16));
}

uint64_t tf_lba(const IdeEvent &ev)
{
	if (ev.drvhead & 0x40)
		return uint64_t(ev.drvhead & 15) << 24 | ev.cyl_hi << 16 | ev.cyl_lo << 8 | ev.sect;
	unsigned cyl = ev.cyl_hi << 8 | ev.cyl_lo;
	return (uint64_t(cyl) * HEADS + (ev.drvhead & 15)) * SPT + ev.sect - 1;
}

// The task file at sector lba (the last one transferred)
void set_address(IdeResponse &r, const Drive &d, uint64_t lba)
{
	if (d.lba_mode) {
		r.sect = uint8_t(lba);
		r.cyl_lo = uint8_t(lba >> 8);
		r.cyl_hi = uint8_t(lba >> 16);
	} else {
		uint64_t c = lba / (HEADS * SPT);
		r.sect = uint8_t(lba % SPT + 1);
		r.cyl_lo = uint8_t(c);
		r.cyl_hi = uint8_t(c >> 8);
	}
}

IdeResponse disk_chunk(Drive &d, const IdeEvent &ev, uint8_t *buf, bool first)
{
	IdeResponse r = tf(ev);
	unsigned n = std::min(d.left, 8u);
	d.chunk = n;
	if (d.lba + n > d.sectors() || (d.cmd < 0x30 || d.cmd == 0xc4 ? !d.img->read(d.lba, n, buf) : false)) {
		r.status = DRDY | DSC | ERR;
		r.error = IDNF;
		r.irq = true;
		return r;
	}
	bool write = d.cmd == 0x30 || d.cmd == 0x31 || d.cmd == 0xc5;
	bool multiple = d.cmd == 0xc4 || d.cmd == 0xc5;
	r.status = DRDY | DSC;
	r.phase = write ? IdeResponse::Out : IdeResponse::In;
	r.bytes = n * SECTOR;
	r.block = (multiple && d.mult ? d.mult : 1) * SECTOR;
	r.irq = !(write && first);
	r.byte_mode = d.xfer8;
	r.count = uint8_t(ev.count - (write ? 0 : n));
	if (!write)
		set_address(r, d, d.lba + n - 1);
	return r;
}

IdeResponse disk_event(Drive &d, const IdeEvent &ev, uint8_t *buf)
{
	IdeResponse r = tf(ev);
	switch (ev.type) {
	case IdeEvent::Reset:
		return signature(d, ev);
	case IdeEvent::In:
		// A read chunk is gone: the next, or done (no interrupt after the
		// last block of a PIO read)
		if (d.cmd == 0xec) {
			r.status = DRDY | DSC;
			return r;
		}
		d.lba += d.chunk;
		d.left -= d.chunk;
		if (d.left == 0) {
			r.status = DRDY | DSC;
			return r;
		}
		return disk_chunk(d, ev, buf, false);
	case IdeEvent::Out:
		if (!d.img->write(d.lba, d.chunk, buf)) {
			r.status = DRDY | DSC | ERR;
			r.error = IDNF;
			r.irq = true;
			return r;
		}
		set_address(r, d, d.lba + d.chunk - 1);
		r.count = uint8_t(ev.count - d.chunk);
		d.lba += d.chunk;
		d.left -= d.chunk;
		if (d.left == 0) {
			r.status = DRDY | DSC;
			r.irq = true;
			return r;
		}
		{
			IdeEvent next = ev;
			next.count = r.count;
			return disk_chunk(d, next, buf, false);
		}
	case IdeEvent::Command:
		break;
	}

	d.cmd = ev.command;
	d.lba_mode = ev.drvhead & 0x40;
	r.error = 0;
	switch (ev.command) {
	case 0xec:                                  // IDENTIFY DEVICE
		disk_identify(d, buf);
		r.status = DRDY | DSC;
		r.phase = IdeResponse::In;
		r.bytes = r.block = SECTOR;
		r.irq = true;
		r.byte_mode = d.xfer8;
		return r;
	case 0x20: case 0x21: case 0xc4:            // READ SECTORS / MULTIPLE
	case 0x30: case 0x31: case 0xc5:            // WRITE SECTORS / MULTIPLE
		if ((ev.command >= 0x30 && ev.command <= 0x31) || ev.command == 0xc5)
			if (d.img->read_only())
				return abort_(d, ev);
		d.lba = tf_lba(ev);
		d.left = ev.count ? ev.count : 256;
		return disk_chunk(d, ev, buf, true);
	case 0x90:                                  // EXECUTE DEVICE DIAGNOSTIC
		r = signature(d, ev);
		r.irq = true;
		return r;
	case 0xef:                                  // SET FEATURES
		if (ev.features == 0x01)
			d.xfer8 = true;
		else if (ev.features == 0x81)
			d.xfer8 = false;
		break;
	case 0xc6:                                  // SET MULTIPLE MODE
		if (ev.count != 1 && ev.count != 2 && ev.count != 4 && ev.count != 8)
			return abort_(d, ev);
		d.mult = ev.count;
		break;
	case 0x40: case 0x41: case 0x91:            // READ VERIFY, parameters,
	case 0xe0: case 0xe1: case 0xe2: case 0xe3: case 0xe5: case 0xe7:      // power
		break;
	default:
		if ((ev.command & 0xf0) == 0x10 || (ev.command & 0xf0) == 0x70)   // recalibrate, seek
			break;
		return abort_(d, ev);
	}
	r.status = DRDY | DSC;
	r.irq = true;
	return r;
}

// ------------------------------------------------------------------------
// ATAPI CD-ROM

void cd_identify(Drive &, uint8_t *b)
{
	memset(b, 0, 512);
	put_word(b, 0, 0x85c0);                 // ATAPI, CD-ROM, removable, 12-byte packets
	put_string(b, 10, 10, "00000000000000000002");
	put_string(b, 23, 4, "1.0");
	put_string(b, 27, 20, "KR260 PC ATAPI CD-ROM");
	put_word(b, 49, 0x0200);                // LBA
	put_word(b, 53, 0x0002);                // words 64-70 valid
	put_word(b, 64, 0x0003);                // PIO 3, 4
	for (unsigned w = 65; w <= 68; w++)
		put_word(b, w, 0x00b4);
	put_word(b, 80, 0x001e);                // ATA/ATAPI-1 to 4
}

// The status phase: good, or CHECK CONDITION with this sense
IdeResponse cd_status(Drive &d, const IdeEvent &ev, uint8_t key, uint8_t asc = 0)
{
	IdeResponse r = tf(ev);
	r.count = IR_STATUS;
	r.irq = true;
	d.reading = false;
	if (key == SK_NONE) {
		r.status = DRDY | DSC;
	} else {
		d.sense_key = key;
		d.asc = asc;
		d.ascq = 0;
		r.status = DRDY | DSC | ERR;
		r.error = uint8_t(key << 4 | (key == SK_ILLEGAL ? ABRT : 0));
	}
	return r;
}

// A data-in phase of n bytes in the buffer
IdeResponse cd_data(Drive &d, const IdeEvent &ev, unsigned n)
{
	IdeResponse r = tf(ev);
	r.count = IR_DATA_IN;
	r.status = DRDY | DSC;
	r.phase = IdeResponse::In;
	r.bytes = n;
	r.block = std::min(d.limit, IDE_BUF);
	r.atapi = true;
	r.irq = true;
	return r;
}

IdeResponse cd_read_chunk(Drive &d, const IdeEvent &ev, uint8_t *buf)
{
	unsigned n = std::min(d.rd_left, IDE_BUF / CD_SECTOR);
	if (!d.cd || !d.cd->read_data(d.rd_lba, n, buf)) {
		const CdTrack *t = d.cd ? d.cd->track_at(d.rd_lba) : nullptr;
		if (t && t->audio)
			return cd_status(d, ev, SK_ILLEGAL, 0x64);  // ILLEGAL MODE FOR THIS TRACK
		return cd_status(d, ev, SK_MEDIUM, 0x11);       // unrecovered read error
	}
	d.rd_lba += n;
	d.rd_left -= n;
	return cd_data(d, ev, n * CD_SECTOR);
}

// MODE SENSE pages: capabilities (2Ah), audio control (0Eh)
unsigned mode_page(const Drive &d, uint8_t code, uint8_t *p)
{
	if (code == 0x0e) {
		uint8_t pg[16] = { 0x0e, 0x0e, 0x04, 0, 0, 0, 0, 0,
				   d.chsel[0], d.vol[0], d.chsel[1], d.vol[1] };
		memcpy(p, pg, sizeof pg);
		return sizeof pg;
	}
	uint8_t pg[20] = { 0x2a, 0x12, 0x00, 0x00, 0x71, 0x63, 0x29, 0x03,
			   0x02, 0xc2, 0x01, 0x00, 0x00, 0x40, 0x02, 0xc2 };
	memcpy(p, pg, sizeof pg);
	return sizeof pg;
}

// An address field: LBA, or MSF (with the 150 frames of lead-in)
void put_addr(uint8_t *p, uint32_t lba, bool msf)
{
	if (msf)
		put_msf(p, lba);
	else
		put_be32(p, lba);
}

// PLAY AUDIO from START (~0u: where play is or stopped) for N frames: the
// frames must be on audio tracks (else ILLEGAL MODE FOR THIS TRACK)
IdeResponse cd_play(Drive &d, const IdeEvent &ev, uint32_t start, uint32_t n)
{
	if (!d.cd)
		return cd_status(d, ev, SK_NOT_READY, 0x3a);
	if (start == ~0u)
		start = d.play_lba;
	if (n == 0)
		return cd_status(d, ev, SK_NONE);
	if (start >= d.cd->leadout() || n > d.cd->leadout() - start)
		return cd_status(d, ev, SK_ILLEGAL, 0x21);      // LBA OUT OF RANGE
	const CdTrack *t = d.cd->track_at(start);
	if (!t || !t->audio)
		return cd_status(d, ev, SK_ILLEGAL, 0x64);
	d.play_lba = start;
	d.play_end = start + n;
	d.frame_pos = CD_FRAME_SAMPLES;
	d.audio = Drive::A_PLAYING;
	return cd_status(d, ev, SK_NONE);
}

IdeResponse cd_packet(Drive &d, const IdeEvent &ev, uint8_t *buf)
{
	memcpy(d.pkt, buf, 12);
	const uint8_t *p = d.pkt;
	bool disc = d.img != nullptr;
	uint8_t op = p[0];
	if (d.attention && op != 0x03 && op != 0x12) {
		d.attention = false;
		return cd_status(d, ev, SK_ATTENTION, 0x28);    // MEDIUM CHANGED
	}
	uint8_t r[4 + 8 * 101] = {};             // (a TOC of 99 tracks and the lead-out)
	unsigned len = 0, alloc = 0;
	switch (op) {
	case 0x00:                                  // TEST UNIT READY
		return disc ? cd_status(d, ev, SK_NONE) : cd_status(d, ev, SK_NOT_READY, 0x3a);
	case 0x2b:                                  // SEEK: ends audio play
		if (!disc)
			return cd_status(d, ev, SK_NOT_READY, 0x3a);
		if (d.audio == Drive::A_PLAYING || d.audio == Drive::A_PAUSED)
			d.audio = Drive::A_NONE;
		d.play_lba = be32(p + 2);
		return cd_status(d, ev, SK_NONE);
	case 0x1b:                                  // START STOP UNIT
		if (!(p[4] & 1) && (d.audio == Drive::A_PLAYING || d.audio == Drive::A_PAUSED))
			d.audio = Drive::A_NONE;
		return cd_status(d, ev, SK_NONE);
	case 0x1e:                                  // PREVENT ALLOW MEDIUM REMOVAL
		return cd_status(d, ev, SK_NONE);
	case 0x45:                                  // PLAY AUDIO(10)
		return cd_play(d, ev, be32(p + 2), uint32_t(p[7] << 8 | p[8]));
	case 0xa5:                                  // PLAY AUDIO(12)
		return cd_play(d, ev, be32(p + 2), be32(p + 6));
	case 0x47: {                                // PLAY AUDIO MSF
		uint32_t start = (p[3] == 0xff && p[4] == 0xff && p[5] == 0xff)
			       ? ~0u : cd_msf_to_lba(p[3], p[4], p[5]);
		uint32_t end = cd_msf_to_lba(p[6], p[7], p[8]);
		uint32_t from = start == ~0u ? d.play_lba : start;
		if (end < from)
			return cd_status(d, ev, SK_ILLEGAL, 0x24);
		return cd_play(d, ev, start, end - from);
	}
	case 0x4b:                                  // PAUSE/RESUME
		if (d.audio != Drive::A_PLAYING && d.audio != Drive::A_PAUSED)
			return cd_status(d, ev, SK_ILLEGAL, 0x2c);  // COMMAND SEQUENCE ERROR
		d.audio = (p[8] & 1) ? Drive::A_PLAYING : Drive::A_PAUSED;
		return cd_status(d, ev, SK_NONE);
	case 0x4e:                                  // STOP PLAY/SCAN
		if (d.audio == Drive::A_PLAYING || d.audio == Drive::A_PAUSED)
			d.audio = Drive::A_NONE;
		return cd_status(d, ev, SK_NONE);
	case 0x03:                                  // REQUEST SENSE
		r[0] = 0x70;
		r[2] = d.sense_key;
		r[7] = 10;
		r[12] = d.asc;
		r[13] = d.ascq;
		len = 18;
		alloc = p[4];
		d.sense_key = d.asc = d.ascq = 0;
		break;
	case 0x12:                                  // INQUIRY
		r[0] = 0x05;                            // CD-ROM
		r[1] = 0x80;                            // removable
		r[3] = 0x21;
		r[4] = 31;
		memcpy(r + 8, "KR260   ", 8);
		memcpy(r + 16, "CD-ROM          ", 16);
		memcpy(r + 32, "1.0 ", 4);
		len = 36;
		alloc = p[4];
		break;
	case 0x25:                                  // READ CAPACITY
		if (!disc)
			return cd_status(d, ev, SK_NOT_READY, 0x3a);
		put_be32(r, d.cd_sectors() - 1);
		put_be32(r + 4, CD_SECTOR);
		len = alloc = 8;
		break;
	case 0x43: {                                // READ TOC
		if (!disc)
			return cd_status(d, ev, SK_NOT_READY, 0x3a);
		bool msf = p[1] & 2;
		unsigned fmt = p[2] & 15 ? p[2] & 15 : p[9] >> 6;
		const auto &ts = d.cd->tracks();
		auto entry = [&](uint8_t *e, uint8_t track, bool audio, uint32_t lba) {
			e[1] = audio ? 0x10 : 0x14;     // ADR 1, audio or data track
			e[2] = track;
			put_addr(e + 4, lba, msf);
		};
		r[2] = uint8_t(ts.front().number);
		r[3] = uint8_t(ts.back().number);
		if (fmt == 1) {                         // session information: one session
			r[2] = r[3] = 1;
			entry(r + 4, uint8_t(ts.front().number), ts.front().audio, ts.front().start);
			len = 12;
		} else {
			unsigned first = p[6];
			if (first > ts.back().number && first != 0xaa)
				return cd_status(d, ev, SK_ILLEGAL, 0x24);
			len = 4;
			for (const auto &t : ts) {
				if (t.number < first || len + 16 > sizeof r)
					continue;
				entry(r + len, uint8_t(t.number), t.audio, t.start);
				len += 8;
			}
			entry(r + len, 0xaa, ts.back().audio, d.cd->leadout());
			len += 8;
		}
		r[0] = uint8_t((len - 2) >> 8);
		r[1] = uint8_t(len - 2);
		alloc = p[7] << 8 | p[8];
		break;
	}
	case 0x42: {                                // READ SUB-CHANNEL
		// The audio status: a finished play or an error is reported once
		r[1] = d.audio;
		if (d.audio == Drive::A_DONE || d.audio == Drive::A_ERROR)
			d.audio = Drive::A_NONE;
		len = 4;
		if ((p[2] & 0x40) && p[3] == 1 && disc) {      // Q: the current position
			bool msf = p[1] & 2;
			uint32_t lba = d.play_lba;
			const CdTrack *t = d.cd->track_at(lba);
			if (!t)
				t = &d.cd->tracks().back();
			r[3] = 12;
			r[4] = 1;
			r[5] = t->audio ? 0x10 : 0x14;
			r[6] = uint8_t(t->number);
			r[7] = 1;
			put_addr(r + 8, lba, msf);
			uint32_t rel = lba >= t->start ? lba - t->start : 0;
			if (msf) {
				r[12] = 0;
				r[13] = uint8_t(rel / (75 * 60));
				r[14] = uint8_t(rel / 75 % 60);
				r[15] = uint8_t(rel % 75);
			} else {
				put_be32(r + 12, rel);
			}
			len = 16;
		} else if (p[2] & 0x40) {
			r[3] = 12;
			r[4] = p[3];
			len = 16;
		}
		alloc = p[7] << 8 | p[8];
		break;
	}
	case 0x5a:                                  // MODE SENSE(10)
	case 0x1a: {                                // MODE SENSE(6)
		uint8_t code = p[2] & 0x3f;
		if (code != 0x0e && code != 0x2a && code != 0x3f)
			return cd_status(d, ev, SK_ILLEGAL, 0x24);
		unsigned hdr = op == 0x5a ? 8 : 4;
		len = hdr + mode_page(d, code, r + hdr);
		if (op == 0x5a) {
			r[1] = uint8_t(len - 2);
			r[2] = disc ? 0x01 : 0x70;
			alloc = p[7] << 8 | p[8];
		} else {
			r[0] = uint8_t(len - 1);
			r[1] = disc ? 0x01 : 0x70;
			alloc = p[4];
		}
		break;
	}
	case 0x28:                                  // READ(10)
	case 0xa8: {                                // READ(12)
		if (!disc)
			return cd_status(d, ev, SK_NOT_READY, 0x3a);
		uint32_t start = be32(p + 2);
		uint32_t n = op == 0x28 ? uint32_t(p[7] << 8 | p[8]) : be32(p + 6);
		if (n == 0)
			return cd_status(d, ev, SK_NONE);
		if (start >= d.cd_sectors() || n > d.cd_sectors() - start)
			return cd_status(d, ev, SK_ILLEGAL, 0x21);  // LBA OUT OF RANGE
		d.reading = true;
		d.rd_lba = start;
		d.rd_left = n;
		return cd_read_chunk(d, ev, buf);
	}
	default:
		return cd_status(d, ev, SK_ILLEGAL, 0x20);      // INVALID COMMAND
	}
	len = std::min(len, alloc);
	if (len == 0)
		return cd_status(d, ev, SK_NONE);
	memcpy(buf, r, len);
	return cd_data(d, ev, len);
}

IdeResponse cd_event(Drive &d, const IdeEvent &ev, uint8_t *buf)
{
	IdeResponse r = tf(ev);
	switch (ev.type) {
	case IdeEvent::Reset:
		d.reading = false;
		return signature(d, ev);
	case IdeEvent::Out:                         // the packet arrived
		return cd_packet(d, ev, buf);
	case IdeEvent::In:                          // a data-in phase is over
		if (d.cmd == 0xa1) {                    // (IDENTIFY PACKET DEVICE)
			r.status = DRDY | DSC;
			return r;
		}
		if (d.reading && d.rd_left)
			return cd_read_chunk(d, ev, buf);
		return cd_status(d, ev, SK_NONE);
	case IdeEvent::Command:
		break;
	}

	d.cmd = ev.command;
	switch (ev.command) {
	case 0xa0:                                  // PACKET
		if (ev.features & 1)                    // DMA: not here
			return abort_(d, ev);
		d.limit = ev.cyl_hi << 8 | ev.cyl_lo;
		d.limit = d.limit ? d.limit & ~1u : CD_SECTOR;
		r.count = IR_CMD;
		r.status = DRDY;
		r.phase = IdeResponse::Out;
		r.bytes = r.block = 12;
		return r;
	case 0xa1:                                  // IDENTIFY PACKET DEVICE
		cd_identify(d, buf);
		r.status = DRDY | DSC;
		r.phase = IdeResponse::In;
		r.bytes = r.block = SECTOR;
		r.irq = true;
		return r;
	case 0x08:                                  // DEVICE RESET
		d.reading = false;
		return signature(d, ev);
	case 0x90:                                  // EXECUTE DEVICE DIAGNOSTIC
		r = signature(d, ev);
		r.irq = true;
		return r;
	case 0xef: case 0xe0: case 0xe1: case 0xe2: case 0xe3: case 0xe5: case 0xe7:
		r.status = DRDY | DSC;
		r.irq = true;
		return r;
	default:                                    // IDENTIFY DEVICE and the rest
		return abort_(d, ev);
	}
}

}  // namespace

bool IdeService::audio_fill(int16_t *lr, unsigned n)
{
	Drive *d = nullptr;
	for (auto &dr : drives_)
		if (dr && dr->kind == IdeKind::Cdrom && dr->cd && dr->audio == Drive::A_PLAYING) {
			d = dr.get();
			break;
		}
	if (!d)
		return false;
	for (unsigned i = 0; i < n; i++) {
		if (d->audio == Drive::A_PLAYING && d->frame_pos == CD_FRAME_SAMPLES) {
			if (d->play_lba >= d->play_end) {
				d->audio = Drive::A_DONE;
			} else if (!d->cd->read_audio(d->play_lba, 1, d->frame)) {
				d->audio = Drive::A_ERROR;
			} else {
				d->play_lba++;
				d->frame_pos = 0;
			}
		}
		if (d->audio != Drive::A_PLAYING) {
			lr[2 * i] = lr[2 * i + 1] = 0;
			continue;
		}
		const uint8_t *f = d->frame + 4 * d->frame_pos++;
		int src[2] = { int16_t(f[0] | f[1] << 8), int16_t(f[2] | f[3] << 8) };
		// The audio control page: each output port's channels and volume
		for (unsigned port = 0; port < 2; port++) {
			int v = ((d->chsel[port] & 1) ? src[0] : 0) + ((d->chsel[port] & 2) ? src[1] : 0);
			v = v * d->vol[port] / 255;
			lr[2 * i + port] = int16_t(std::clamp(v, -32768, 32767));
		}
	}
	return true;
}

IdeResponse IdeService::handle(const IdeEvent &ev, uint8_t *buf)
{
	Drive *d = ev.slot() < IDE_SLOTS ? drives_[ev.slot()].get() : nullptr;
	if (!d || d->kind == IdeKind::None) {
		// (the hardware asks only for drives present)
		IdeResponse r = tf(ev);
		r.status = 0;
		return r;
	}
	if (d->kind == IdeKind::Disk)
		return disk_event(*d, ev, buf);
	return cd_event(*d, ev, buf);
}

}  // namespace pc
