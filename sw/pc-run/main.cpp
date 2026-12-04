// pc-run: runs the board side of an emulated PC. It loads the machine's
// ROMs and character generator, configures and starts it, then serves the
// disk images to its disk controllers (disk mailbox) and feeds keyboard and
// mouse input from Linux input devices into it (byte channels 0 and 1).
//
//   pc-run [--rom FILE@HEXADDR]... [--font FILE] [--mdafont FILE] [--sw1 HEX]
//          [--floppies N] [--fd0 IMG] [--fd1 IMG] [--hd0 IMG] [--hd1 IMG] [--ro]
//          [--cd ISO] [--ide SLOT=hd:IMG|cd[:ISO]]...
//          [--keyboard xt|set1|set2] [--mouse serial|ps2|none] [--grab]
//          [--monitor rgb|composite] [--saturation PERCENT] [--hue DEGREES]
//          [--control SOCKET] [--cmos FILE] [--cmos-disks] [--memory KB] [--debug FILE]
//          [--net TAP[@BRIDGE]|loopback] [--rtc local|utc] [--pnp]
//   pc-run [--control SOCKET] --send COMMAND
//
// Disk devices: 0 and 1 are the floppy drives, 2 and 3 the hard disks (the
// XT's: its disk controller asks for sectors). The AT's IDE drives are
// decided here (ide.h): --ide puts a hard disk or a CD-ROM (an ISO disc, a
// CUE sheet with its BIN files and audio tracks, or none yet) at a position: pm, ps, sm, ss (primary master and slave,
// secondary...). --hd0 is the XT's disk and the AT's primary master, --cd
// a CD-ROM at the secondary master.
// --keyboard picks the scancodes (input.h): xt (the default) the 83-key
// keyboard's, set1 the 101-key one's (an AT's 8042 takes set 1), set2. With
// set1 or set2 the host's keyboards show the LEDs the machine's keyboard
// was given (an AT: its EDh command, read back through MACH_PEEK 40h).
// --floppies sets the number of drives the machine has (default: as many as
// images are given, at least 1), so images can be inserted later. Without
// --rom the machine is not touched (only disks and input are served). On
// exit the machine is held in reset. --monitor picks the CGA picture: an
// RGBI monitor or a colour TV on the composite output, whose saturation
// (default 100) and hue (default 0) can be turned like a TV's. --cmos FILE
// keeps an AT's CMOS RAM in FILE as its battery would (cmos.h): loaded at
// start, with the time from Linux, saved when its settings change and on
// exit. --cmos-disks sets its hard disk
// types from the primary channel's disks (for SeaBIOS, which has no setup to
// set them in; Windows 9x looks at them). --memory KB sets an AT's
// installed RAM (640K base memory, the first 384K above it lost to the
// adapter space as on IBM's, the rest extended memory) up to what its
// bitstream has (16 MB on the AT boards, 64 MB on the PCI board), and the
// CMOS RAM to match. --debug FILE appends what the
// machine writes to port E9h (test programs' output) to FILE. --net gives
// an AT's NE2000 (net.h) a wire: the TAP device TAP (created if need be and
// brought up; TAP@BRIDGE also adds it to a bridge Linux has), or loopback
// (what it sends comes back). --rtc sets whether an AT's clock, set from
// Linux's at each start, keeps local time (the default, as DOS and Windows
// do) or UTC. --pnp describes the 486's Sound Blaster 16 and NE2000 to its
// ISA Plug and Play logic (isapnp.h; machines with PNP only: elsewhere that
// part of the load port is not its).
//
// --send sends one control command to a running pc-run and prints its
// answer (exit status 1 on "error" or no connection), for scripts.
//
// Control socket (default /run/pc-run.sock), one command per line:
//   state                      send all state lines again
//   insert fd0|fd1 IMG [ro]    insert a floppy image (replacing any)
//   insert cd ISO              a CD into the (first) IDE CD-ROM drive
//   eject fd0|fd1|cd
//   reset                      cold reset of the machine
//   type TEXT                  type TEXT on the machine's keyboard (a US
//                              layout's characters; quote it for spaces),
//                              a key every 20 ms
//   key NAME...                press and release keys in turn: enter, esc,
//                              tab, space, backspace, up, down, left, right,
//                              f1-f12, or a character; ctrl+ and alt+ before
//                              any of them hold those keys around it
//   monitor rgb|composite      the CGA picture (can change any time)
//   picture SATURATION HUE     the composite picture's settings
//   display auto|vga           the Voodoo's picture when it is on, or always
//                              the VGA's (can change any time)
//   menu 0|1                   give the input back to the machine, or take
//                              it away from it (for the on-screen menu)
//   la arm SET [MATCH MASK] [only=QMASK] [post=N] [every]
//                              an AT's logic analyzer (la.h): capture probe
//                              set SET (cpu isa pc dma) until the probes
//                              equal MATCH where MASK has ones (64-bit hex;
//                              none: at once), then N entries more (1000);
//                              only=: store only what equals MATCH where
//                              QMASK has ones
//   la force|stop              the trigger now; stop capturing
//   la status                  "ok STATE set=... entries=N next=N trigger=N"
//   la dump FILE               the capture into FILE (when done or stopped)
//   voodoo lod exact|mame      the Voodoo's texture LOD: from the texel
//                              gradient (the default), or MAME's from the
//                              S/W gradient (blurs Unreal's large surfaces)
// Each command is answered with "ok" ("ok ..." for la status) or "error
// MESSAGE". State lines, sent on connecting and whenever something changes:
//   floppies N                 number of floppy drives
//   monitor rgb|composite
//   picture SATURATION HUE
//   display auto|vga
//   drive fd0|fd1|hd0|hd1|cd empty | drive DEV ro|rw IMG
//   menu 0|1                   1: the menu has the input (the Menu key or Scroll
//                              Lock asks for it while a client is connected)

#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <csignal>
#include <ctime>
#include <cstdio>
#include <cstring>
#include <deque>
#include <memory>
#include <set>
#include <string>
#include <tuple>
#include <vector>

#include "control.h"
#include "disk.h"
#include "ide.h"
#include "isapnp.h"
#include "net.h"
#include "input.h"
#include "cmos.h"
#include "la.h"
#include "picture.h"
#include "shell.h"

using namespace pc;

namespace {

volatile sig_atomic_t quit = 0;

void on_signal(int) { quit = 1; }

struct InputDev {
	int fd;
	std::string name;
	bool keyboard;
};

bool test_bit(const unsigned long *bits, unsigned bit)
{
	return bits[bit / (8 * sizeof(long))] >> (bit % (8 * sizeof(long))) & 1;
}

// Opens the keyboards and mice among /dev/input/event* that are not in
// devs yet (called periodically, so devices can be plugged in any time)
void open_inputs(std::vector<InputDev> &devs, bool grab)
{
	DIR *d = opendir("/dev/input");
	if (!d)
		return;
	while (dirent *e = readdir(d)) {
		if (strncmp(e->d_name, "event", 5))
			continue;
		std::string path = std::string("/dev/input/") + e->d_name;
		bool known = false;
		for (const InputDev &dev : devs)
			known |= dev.name == path;
		if (known)
			continue;
		// (writable for a keyboard's LEDs)
		int fd = open(path.c_str(), O_RDWR | O_NONBLOCK);
		if (fd < 0)
			fd = open(path.c_str(), O_RDONLY | O_NONBLOCK);
		if (fd < 0)
			continue;
		unsigned long ev[1] = {}, keys[KEY_MAX / (8 * sizeof(long)) + 1] = {};
		ioctl(fd, EVIOCGBIT(0, sizeof(ev)), ev);
		ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keys)), keys);
		bool keyboard = test_bit(ev, EV_KEY) && test_bit(keys, KEY_A) && test_bit(keys, KEY_SPACE);
		bool mouse = test_bit(ev, EV_REL) && test_bit(keys, BTN_LEFT);
		if (!keyboard && !mouse) {
			close(fd);
			continue;
		}
		char name[128] = "";
		ioctl(fd, EVIOCGNAME(sizeof(name)), name);
		if (grab)
			ioctl(fd, EVIOCGRAB, 1);
		printf("input: %s (%s)%s\n", path.c_str(), name,
		       keyboard ? (mouse ? " keyboard, mouse" : " keyboard") : " mouse");
		devs.push_back({ fd, path, keyboard });
	}
	closedir(d);
}

// Sets a keyboard's LEDs from the emulated keyboard's (its EDh command:
// bit 0 Scroll Lock, 1 Num Lock, 2 Caps Lock)
void set_leds(const InputDev &dev, unsigned leds)
{
	if (!dev.keyboard)
		return;
	input_event ev[4] = {};
	ev[0].type = ev[1].type = ev[2].type = EV_LED;
	ev[0].code = LED_SCROLLL;
	ev[0].value = leds & 1;
	ev[1].code = LED_NUML;
	ev[1].value = leds >> 1 & 1;
	ev[2].code = LED_CAPSL;
	ev[2].value = leds >> 2 & 1;
	ev[3].type = EV_SYN;
	ev[3].code = SYN_REPORT;
	if (write(dev.fd, ev, sizeof(ev)) < 0) {
		// read-only, or gone (the read finds out)
	}
}

// The key (and whether it takes Shift) for a character of a US layout;
// false for none
bool char_key(char c, unsigned &code, bool &shift)
{
	static const char *lower = "1234567890-=qwertyuiop[]asdfghjkl;'`\\zxcvbnm,./";
	static const char *upper = "!@#$%^&*()_+QWERTYUIOP{}ASDFGHJKL:\"~|ZXCVBNM<>?";
	static const unsigned codes[] = {
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9, KEY_0, KEY_MINUS, KEY_EQUAL,
		KEY_Q, KEY_W, KEY_E, KEY_R, KEY_T, KEY_Y, KEY_U, KEY_I, KEY_O, KEY_P, KEY_LEFTBRACE, KEY_RIGHTBRACE,
		KEY_A, KEY_S, KEY_D, KEY_F, KEY_G, KEY_H, KEY_J, KEY_K, KEY_L, KEY_SEMICOLON, KEY_APOSTROPHE,
		KEY_GRAVE, KEY_BACKSLASH, KEY_Z, KEY_X, KEY_C, KEY_V, KEY_B, KEY_N, KEY_M, KEY_COMMA, KEY_DOT,
		KEY_SLASH,
	};
	if (c == ' ') {
		code = KEY_SPACE;
		shift = false;
		return true;
	}
	for (unsigned i = 0; lower[i]; i++)
		if (c == lower[i] || c == upper[i]) {
			code = codes[i];
			shift = c == upper[i];
			return true;
		}
	return false;
}

// A key by name (the key command's), or a character's
bool named_key(const std::string &name, unsigned &code, bool &shift)
{
	static const struct { const char *name; unsigned code; } keys[] = {
		{"enter", KEY_ENTER}, {"esc", KEY_ESC}, {"tab", KEY_TAB}, {"space", KEY_SPACE},
		{"backspace", KEY_BACKSPACE}, {"up", KEY_UP}, {"down", KEY_DOWN}, {"left", KEY_LEFT},
		{"right", KEY_RIGHT}, {"f1", KEY_F1}, {"f2", KEY_F2}, {"f3", KEY_F3}, {"f4", KEY_F4},
		{"f5", KEY_F5}, {"f6", KEY_F6}, {"f7", KEY_F7}, {"f8", KEY_F8}, {"f9", KEY_F9},
		{"f10", KEY_F10}, {"f11", KEY_F11}, {"f12", KEY_F12},
	};
	shift = false;
	for (auto &k : keys)
		if (name == k.name) {
			code = k.code;
			return true;
		}
	return name.size() == 1 && char_key(name[0], code, shift);
}

void usage()
{
	fprintf(stderr,
		"usage: pc-run [--rom FILE@HEXADDR]... [--font FILE] [--mdafont FILE] [--sw1 HEX]\n"
		"              [--floppies N] [--fd0 IMG] [--fd1 IMG] [--hd0 IMG] [--hd1 IMG] [--ro]\n"
		"              [--cd ISO] [--ide pm|ps|sm|ss=hd:IMG|cd[:ISO]]...\n"
		"              [--keyboard xt|set1|set2] [--mouse serial|ps2|none] [--grab]\n"
		"              [--monitor rgb|composite] [--saturation PERCENT] [--hue DEGREES]\n"
		"              [--control SOCKET] [--cmos FILE] [--cmos-disks] [--memory KB] [--debug FILE]\n"
		"              [--net TAP[@BRIDGE]|loopback] [--rtc local|utc] [--pnp]\n"
		"       pc-run [--control SOCKET] --send COMMAND\n");
}

bool read_file(const std::string &path, std::vector<uint8_t> &data)
{
	FILE *f = fopen(path.c_str(), "rb");
	if (!f) {
		perror(path.c_str());
		return false;
	}
	uint8_t buf[4096];
	size_t n;
	while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
		data.insert(data.end(), buf, buf + n);
	fclose(f);
	return true;
}

// Floppy media word for the machine (rtl/storage/fdc_bridge.sv) from the
// image size; 0 if it is no floppy size
uint32_t floppy_media(uint64_t sectors, bool read_only)
{
	static const struct { uint32_t kb, cyl, heads, spt; } geo[] = {
		{ 160, 40, 1, 8 }, { 180, 40, 1, 9 }, { 320, 40, 2, 8 }, { 360, 40, 2, 9 },
		{ 720, 80, 2, 9 }, { 1200, 80, 2, 15 }, { 1440, 80, 2, 18 }, { 2880, 80, 2, 36 },
	};
	for (auto &g : geo)
		if (g.kb * 2 == sectors)
			return 1 | (read_only ? 2 : 0) | g.heads << 2 | g.spt << 8 | g.cyl << 16;
	return 0;
}

// Writes bytes through the shell's load port (RAM and ROMs: with the machine
// in reset)
void load(Regs &regs, uint32_t addr, bool font, const std::vector<uint8_t> &data)
{
	regs.write(reg::LD_ADDR, addr | (font ? 0x80000000u : 0));
	for (size_t i = 0; i < data.size(); i++) {
		if ((i & 7) == 0)
			while (regs.read(reg::LD_STATUS) & 1) {
			}
		regs.write(reg::LD_DATA, data[i]);
	}
}

// The CGA composite picture settings, through the load port (font space
// 2000h, see machines/xt/xt_machine.sv); takes effect at once
void set_picture(Regs &regs, int saturation, int hue)
{
	int16_t k[12];
	cga_composite_coefficients(saturation, hue, k);
	std::vector<uint8_t> d;
	for (int16_t v : k) {
		d.push_back(uint8_t(v));
		d.push_back(uint8_t(uint16_t(v) >> 8));
	}
	load(regs, 0x2000, true, d);
}


const char *const DEV_NAMES[DiskService::DEVICES] = { "fd0", "fd1", "hd0", "hd1" };

int dev_index(const std::string &name)
{
	for (unsigned d = 0; d < DiskService::DEVICES; d++)
		if (name == DEV_NAMES[d])
			return d;
	return -1;
}

std::string drive_state(DiskService &disks, unsigned dev)
{
	std::string s = std::string("drive ") + DEV_NAMES[dev];
	if (DiskImage *img = disks.image(dev))
		return s + (img->read_only() ? " ro " : " rw ") + quote_word(img->path());
	return s + " empty";
}

// The CD audio FIFO (CD_STATUS: its room in samples) topped up from a CD-ROM
// that plays (ide.h), at most 1024 samples (23 ms) at a time
void feed_cd_audio(IdeService &ide, Regs &shell)
{
	unsigned room = shell.read(reg::CD_STATUS) & 0xfff;
	if (room < 64)
		return;
	room = std::min(room, 1024u);
	int16_t lr[2 * 1024];
	if (!ide.audio_fill(lr, room))
		return;
	for (unsigned i = 0; i < room; i++)
		shell.write(reg::CD_PCM, uint32_t(uint16_t(lr[2 * i])) << 16 | uint16_t(lr[2 * i + 1]));
}

// Runs the disk service for a while (the machine may be waiting on it)
void serve_for(DiskService &disks, Regs &regs, int ms)
{
	timespec t0, t;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		while (disks.poll(regs)) {
		}
		usleep(200);
		clock_gettime(CLOCK_MONOTONIC, &t);
	} while ((t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000 < ms);
}

}  // namespace

int main(int argc, char **argv)
{
	setvbuf(stdout, nullptr, _IOLBF, 0);    // logs are usually redirected
	const char *images[DiskService::DEVICES] = {};
	struct IdeSpec { IdeKind kind = IdeKind::None; std::string path; };
	IdeSpec ide_specs[IDE_SLOTS];
	bool read_only = false, grab = false, use_mouse = true;
	std::vector<std::pair<std::string, uint32_t>> roms;
	std::string font, mdafont, control_path = "/run/pc-run.sock", cmos_path, debug_path, send, net_if;
	uint32_t sw1 = 0x2c;    // XT: no 8087, 640K, CGA 80x25, no floppy drives
	int floppies = -1;
	bool cmos_disks = false;
	int ext_kb = -1;        // AT: extended memory (-1: the bitstream's)
	bool rtc_utc = false;   // AT: the clock in UTC (else local time)
	bool pnp = false;       // the 486's Plug and Play cards
	bool composite = false;
	int saturation = 100, hue = 0;
	Scancodes kbd = Scancodes::XT83;
	MouseProtocol mouse = MouseProtocol::Microsoft;

	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		bool has_arg = i + 1 < argc;
		if (a == "--rom" && has_arg) {
			std::string r = argv[++i];
			size_t at = r.rfind('@');
			if (at == std::string::npos) {
				usage();
				return 2;
			}
			roms.push_back({ r.substr(0, at), uint32_t(strtoul(r.c_str() + at + 1, nullptr, 16)) });
		} else if (a == "--font" && has_arg) {
			font = argv[++i];
		} else if (a == "--mdafont" && has_arg) {
			mdafont = argv[++i];
		} else if (a == "--sw1" && has_arg) {
			sw1 = strtoul(argv[++i], nullptr, 16);
		} else if (a == "--floppies" && has_arg) {
			floppies = atoi(argv[++i]);
			if (floppies < 0 || floppies > 2) {
				usage();
				return 2;
			}
		} else if ((a == "--fd0" || a == "--fd1" || a == "--hd0" || a == "--hd1") && has_arg) {
			images[dev_index(a.substr(2))] = argv[++i];
			if (a == "--hd0")
				ide_specs[0] = { IdeKind::Disk, argv[i] };
		} else if (a == "--cd" && has_arg) {
			ide_specs[2] = { IdeKind::Cdrom, argv[++i] };
		} else if (a == "--ide" && has_arg) {
			// SLOT=hd:IMG | SLOT=cd[:ISO]
			std::string v = argv[++i];
			size_t eq = v.find('=');
			int slot = eq == std::string::npos ? -1 : ide_slot(v.substr(0, eq));
			std::string what = slot < 0 ? "" : v.substr(eq + 1);
			if (what.rfind("hd:", 0) == 0) {
				ide_specs[slot] = { IdeKind::Disk, what.substr(3) };
			} else if (what == "cd" || what.rfind("cd:", 0) == 0) {
				ide_specs[slot] = { IdeKind::Cdrom, what.size() > 3 ? what.substr(3) : "" };
			} else {
				usage();
				return 2;
			}
		} else if (a == "--ro") {
			read_only = true;
		} else if (a == "--grab") {
			grab = true;
		} else if (a == "--keyboard" && has_arg) {
			std::string k = argv[++i];
			kbd = k == "set2" ? Scancodes::Set2 : k == "set1" ? Scancodes::Set1 : Scancodes::XT83;
		} else if (a == "--mouse" && has_arg) {
			std::string m = argv[++i];
			use_mouse = m != "none";
			mouse = m == "ps2" ? MouseProtocol::PS2 : MouseProtocol::Microsoft;
		} else if (a == "--monitor" && has_arg) {
			std::string m = argv[++i];
			if (m != "rgb" && m != "composite") {
				usage();
				return 2;
			}
			composite = m == "composite";
		} else if (a == "--saturation" && has_arg) {
			saturation = atoi(argv[++i]);
		} else if (a == "--hue" && has_arg) {
			hue = atoi(argv[++i]);
		} else if (a == "--control" && has_arg) {
			control_path = argv[++i];
		} else if (a == "--cmos-disks") {
			cmos_disks = true;
		} else if (a == "--cmos" && has_arg) {
			cmos_path = argv[++i];
		} else if (a == "--pnp") {
			pnp = true;
		} else if (a == "--rtc" && has_arg) {
			std::string v = argv[++i];
			if (v != "local" && v != "utc") {
				usage();
				return 2;
			}
			rtc_utc = v == "utc";
		} else if (a == "--net" && has_arg) {
			net_if = argv[++i];
		} else if (a == "--debug" && has_arg) {
			debug_path = argv[++i];
		} else if (a == "--send" && has_arg) {
			send = argv[++i];
		} else if (a == "--memory" && has_arg) {
			int kb = atoi(argv[++i]);
			if (kb < 1024 || kb > 65536) {
				usage();
				return 2;
			}
			ext_kb = kb - 1024;
		} else {
			usage();
			return 2;
		}
	}
	if (!send.empty()) {
		std::string answer, err;
		if (!control_send(control_path, send, answer, err)) {
			fprintf(stderr, "pc-run: %s\n", err.c_str());
			return 1;
		}
		printf("%s\n", answer.c_str());
		return answer == "ok" ? 0 : 1;
	}
	if (floppies < 0)
		floppies = images[1] ? 2 : 1;
	FILE *debug = nullptr;
	if (!debug_path.empty() && !(debug = fopen(debug_path.c_str(), "a"))) {
		perror(debug_path.c_str());
		return 1;
	}

	std::unique_ptr<CmosKeeper> cmos;       // (made once the drives are known)
	// MACH_CFG0: the XT's switches and monitor, the AT's mouse port (bit 9:
	// PS/2) and extended memory (0: all the bitstream has)
	auto cfg0 = [&] {
		return sw1 | (composite ? 0x100 : 0) | (mouse == MouseProtocol::PS2 ? 0x200 : 0) |
		       uint32_t(ext_kb > 0 ? ext_kb : 0) << 16;
	};

	UioShell shell;
	std::string err;
	if (!shell.open(err)) {
		fprintf(stderr, "pc-run: %s\n", err.c_str());
		return 1;
	}

	DiskService disks;
	uint32_t media[2] = {};
	for (unsigned dev = 0; dev < DiskService::DEVICES; dev++) {
		if (!images[dev])
			continue;
		auto img = std::make_unique<DiskImage>();
		if (!img->open(images[dev], read_only, err)) {
			fprintf(stderr, "pc-run: %s\n", err.c_str());
			return 1;
		}
		if (dev < 2 && !(media[dev] = floppy_media(img->sectors(), img->read_only()))) {
			fprintf(stderr, "pc-run: %s is not a floppy image size\n", images[dev]);
			return 1;
		}
		printf("disk %u: %s, %llu sectors%s\n", dev, images[dev],
		       (unsigned long long)img->sectors(), img->read_only() ? ", read-only" : "");
		disks.attach(dev, std::move(img));
	}

	// The AT's IDE drives
	IdeService ide;
	for (unsigned slot = 0; slot < IDE_SLOTS; slot++) {
		IdeSpec &sp = ide_specs[slot];
		if (sp.kind == IdeKind::None)
			continue;
		std::unique_ptr<DiskImage> img;
		if (!sp.path.empty()) {
			img = std::make_unique<DiskImage>();
			if (!img->open(sp.path, read_only || sp.kind == IdeKind::Cdrom, err)) {
				fprintf(stderr, "pc-run: %s\n", err.c_str());
				return 1;
			}
		}
		printf("ide %s: %s %s\n", IDE_SLOT_NAMES[slot], sp.kind == IdeKind::Disk ? "disk" : "cd-rom",
		       sp.path.empty() ? "(no disc)" : sp.path.c_str());
		ide.attach(slot, sp.kind, std::move(img));
	}
	disks.set_ide(&ide);

	// The NE2000's wire
	NetService net;
	if (net_if == "loopback") {
		net.set_loopback(true);
	} else if (!net_if.empty()) {
		if (!net.open_tap(net_if, err)) {
			fprintf(stderr, "pc-run: %s\n", err.c_str());
			return 1;
		}
		printf("net: %s\n", net_if.c_str());
	}
	disks.set_net(&net);
	uint32_t cfg4 = ide.present();
	constexpr uint32_t CFG4_VGA_ONLY = 1u << 9;
	bool vga_only = false;

	// Machine bring-up: reset, ROMs and font, configuration, video from the
	// machine, run
	if (!roms.empty()) {
		shell.write(reg::MACH_CTRL, 0);
		for (auto &[path, addr] : roms) {
			std::vector<uint8_t> d;
			if (!read_file(path, d))
				return 1;
			load(shell, addr, false, d);
			printf("rom: %s at %05x\n", path.c_str(), addr);
		}
		// Character generators: CGA at font address 0, MDA at 1000h
		for (auto &[path, base] : { std::pair<std::string, uint32_t>{ font, 0 }, { mdafont, 0x1000 } }) {
			if (path.empty())
				continue;
			std::vector<uint8_t> d;
			if (!read_file(path, d))
				return 1;
			load(shell, base, true, d);
		}
		// The 486's Plug and Play cards (isapnp.h)
		if (pnp) {
			std::vector<PnpCard> cards = pnp_cards_at();
			for (size_t c = 0; c < cards.size(); c++)
				load(shell, PNP_LOAD + uint32_t(c) * PNP_CARD_BYTES, true, cards[c].describe());
			printf("pnp: %zu cards\n", cards.size());
		}
		DiskImage *hd0 = disks.image(2);
		// XT switches: diskette drives present, number of drives - 1
		if (floppies)
			sw1 |= 0x01 | (floppies - 1) << 6;
		shell.write(reg::MACH_CFG0, cfg0());
		set_picture(shell, saturation, hue);
		shell.write(reg::MACH_CFG1, hd0 ? uint32_t(hd0->sectors()) : 0);
		shell.write(reg::MACH_CFG2, media[0]);
		shell.write(reg::MACH_CFG3, media[1]);
		shell.write(reg::MACH_CFG4, cfg4);
		if (!cmos_path.empty()) {
			int disks = -1;
			if (cmos_disks)
				disks = (ide.kind(0) == IdeKind::Disk) | (ide.kind(1) == IdeKind::Disk) << 1;
			cmos = std::make_unique<CmosKeeper>(cmos_path, ext_kb, floppies, rtc_utc, disks);
			cmos->start(shell);
		} else if (ext_kb >= 0) {
			std::vector<uint8_t> c = cmos_read(shell);
			cmos_set_memory(c, ext_kb);
			cmos_set_floppies(c, floppies);
			cmos_set_now(c, rtc_utc);
			cmos_write(shell, c);
		}
		shell.write(reg::CTRL, 0);
		shell.write(reg::FB_LO, uint32_t(shell.buffer_phys()));
		shell.write(reg::FB_HI, uint32_t(shell.buffer_phys() >> 32));
		// Guest RAM in DDR (the AT's memory above what UltraRAM holds): the
		// buffer from 32 MiB, after the frame buffers (3 x 8 MiB)
		const uint64_t mem = shell.buffer_phys() + (32u << 20);
		shell.write(reg::MEM_LO, uint32_t(mem));
		shell.write(reg::MEM_HI, uint32_t(mem >> 32));
		shell.write(reg::CTRL, 3);      // capture + scanout, raster from the machine
		shell.write(reg::MACH_CTRL, 1);
		printf("machine running\n");
	}

	ControlServer control;
	if (!control_path.empty() && !control.listen(control_path, err))
		fprintf(stderr, "pc-run: control socket: %s\n", err.c_str());

	std::vector<InputDev> inputs;
	open_inputs(inputs, grab);
	time_t last_scan = time(nullptr);
	std::deque<uint8_t> to_kbd, to_mouse;
	// The type and key commands' keys, each one's codes, one every 20 ms (as
	// typed: the BIOS's buffer holds 15 keys)
	std::deque<std::vector<uint8_t>> typed;
	timespec typed_next = {};
	MouseState ms;
	bool mouse_moved = false;
	bool mouse_report = false;      // a complete report (EV_SYN) not sent yet
	std::set<unsigned> keys_down;   // as the machine sees them
	// An AT's keyboard LEDs (MACH_PEEK 40h), on the keyboards
	const bool at_leds = !roms.empty() && kbd != Scancodes::XT83;
	unsigned leds = 0;
	size_t leds_devs = 0;           // the devices that have them
	bool menu = false;              // the on-screen menu has the input

	// Input to the menu and back. The machine gets the releases of the keys
	// it holds, so none stay stuck.
	auto set_menu = [&](bool on) {
		if (on == menu)
			return;
		menu = on;
		if (on) {
			for (unsigned k : keys_down)
				for (uint8_t b : key_bytes(kbd, k, false))
					to_kbd.push_back(b);
			keys_down.clear();
			ms = MouseState();
			mouse_moved = true;
		}
		if (grab)
			for (const InputDev &d : inputs)
				ioctl(d.fd, EVIOCGRAB, on ? 0 : 1);
		printf("menu %s\n", on ? "on" : "off");
		control.broadcast(on ? "menu 1" : "menu 0");
	};

	// Floppy media changes go through "no media" first, so the controller
	// raises its disk change line
	auto set_floppy = [&](unsigned dev, std::unique_ptr<DiskImage> img) {
		if (media[dev]) {
			disks.detach(dev);
			media[dev] = 0;
			shell.write(dev ? reg::MACH_CFG3 : reg::MACH_CFG2, 0);
			serve_for(disks, shell, 20);
		}
		if (img) {
			media[dev] = floppy_media(img->sectors(), img->read_only());
			disks.attach(dev, std::move(img));
			shell.write(dev ? reg::MACH_CFG3 : reg::MACH_CFG2, media[dev]);
		}
		printf("%s\n", drive_state(disks, dev).c_str());
		control.broadcast(drive_state(disks, dev));
	};

	// The first IDE CD-ROM drive, its state line
	auto cd_slot = [&]() -> int {
		for (unsigned s = 0; s < IDE_SLOTS; s++)
			if (ide.kind(s) == IdeKind::Cdrom)
				return int(s);
		return -1;
	};
	auto cd_state = [&]() {
		int s = cd_slot();
		DiskImage *img = s < 0 ? nullptr : ide.image(unsigned(s));
		return std::string("drive cd ") + (img ? "ro " + img->path() : "empty");
	};

	auto command = [&](const std::string &line) -> std::string {
		std::vector<std::string> w = split_words(line);
		if (w.empty())
			return "error empty command";
		int dev = w.size() >= 2 ? dev_index(w[1]) : -1;
		if ((w[0] == "insert" && w.size() == 3 && w[1] == "cd") ||
		    (w[0] == "eject" && w.size() == 2 && w[1] == "cd")) {
			int s = cd_slot();
			if (s < 0)
				return "error no CD-ROM drive";
			std::unique_ptr<DiskImage> img;
			if (w[0] == "insert") {
				img = std::make_unique<DiskImage>();
				if (!img->open(w[2], true, err))
					return "error " + err;
			}
			ide.change_disc(unsigned(s), std::move(img));
			printf("%s\n", cd_state().c_str());
			control.broadcast(cd_state());
		} else if (w[0] == "insert" && (w.size() == 3 || (w.size() == 4 && w[3] == "ro"))) {
			if (dev < 0 || dev >= 2 || dev >= floppies)
				return "error no such floppy drive";
			auto img = std::make_unique<DiskImage>();
			if (!img->open(w[2], read_only || w.size() == 4, err))
				return "error " + err;
			if (!floppy_media(img->sectors(), img->read_only()))
				return "error not a floppy image size";
			set_floppy(dev, std::move(img));
		} else if (w[0] == "eject" && w.size() == 2) {
			if (dev < 0 || dev >= 2 || dev >= floppies)
				return "error no such floppy drive";
			set_floppy(dev, nullptr);
		} else if (w[0] == "reset" && w.size() == 1) {
			if (roms.empty())
				return "error no machine";
			shell.write(reg::MACH_CTRL, 0);
			usleep(1000);
			shell.write(reg::MACH_CTRL, 1);
			printf("machine reset\n");
		} else if ((w[0] == "type" && w.size() == 2) || (w[0] == "key" && w.size() >= 2)) {
			// The keys' make and break codes, Shift around those that take it
			std::vector<std::tuple<unsigned, bool, std::vector<unsigned>>> ks;
			if (w[0] == "type") {
				for (char c : w[1]) {
					unsigned code;
					bool shift;
					if (!char_key(c, code, shift))
						return "error no key for a character";
					ks.push_back({code, shift, {}});
				}
			} else
				for (size_t i = 1; i < w.size(); i++) {
					unsigned code;
					bool shift;
					std::string name = w[i];
					std::vector<unsigned> held;
					for (;;) {
						if (name.rfind("ctrl+", 0) == 0) {
							held.push_back(KEY_LEFTCTRL);
							name = name.substr(5);
						} else if (name.rfind("alt+", 0) == 0) {
							held.push_back(KEY_LEFTALT);
							name = name.substr(4);
						} else
							break;
					}
					if (!named_key(name, code, shift))
						return "error no key " + w[i];
					ks.push_back({code, shift, held});
				}
			for (auto &[code, shift, held] : ks) {
				std::vector<uint8_t> v;
				auto push = [&](unsigned c, bool down) {
					for (uint8_t b : key_bytes(kbd, c, down))
						v.push_back(b);
				};
				for (unsigned h : held)
					push(h, true);
				if (shift)
					push(KEY_LEFTSHIFT, true);
				push(code, true);
				push(code, false);
				if (shift)
					push(KEY_LEFTSHIFT, false);
				for (auto h = held.rbegin(); h != held.rend(); ++h)
					push(*h, false);
				typed.push_back(v);
			}
		} else if (w[0] == "monitor" && w.size() == 2 && (w[1] == "rgb" || w[1] == "composite")) {
			if (roms.empty())
				return "error no machine";
			composite = w[1] == "composite";
			shell.write(reg::MACH_CFG0, cfg0());
			printf("monitor %s\n", w[1].c_str());
			control.broadcast("monitor " + w[1]);
		} else if (w[0] == "display" && w.size() == 2 && (w[1] == "auto" || w[1] == "vga")) {
			if (roms.empty())
				return "error no machine";
			vga_only = w[1] == "vga";
			cfg4 = (cfg4 & ~CFG4_VGA_ONLY) | (vga_only ? CFG4_VGA_ONLY : 0);
			shell.write(reg::MACH_CFG4, cfg4);
			printf("display %s\n", w[1].c_str());
			control.broadcast("display " + w[1]);
		} else if (w[0] == "picture" && w.size() == 3) {
			if (roms.empty())
				return "error no machine";
			saturation = std::clamp(atoi(w[1].c_str()), 0, 400);
			hue = std::clamp(atoi(w[2].c_str()), -180, 180);
			set_picture(shell, saturation, hue);
			control.broadcast("picture " + std::to_string(saturation) + " " + std::to_string(hue));
		} else if (w[0] == "menu" && w.size() == 2 && (w[1] == "0" || w[1] == "1")) {
			set_menu(w[1] == "1");
		} else if (w[0] == "voodoo" && w.size() == 3 && w[1] == "lod" &&
			   (w[2] == "exact" || w[2] == "mame")) {
			// The machine's Voodoo options at 6000h in the font space
			load(shell, 0x6000, true, { uint8_t(w[2] == "mame" ? 1 : 0) });
		} else if (w[0] == "la" && w.size() >= 2) {
			if (!cmos)
				return "error no logic analyzer (an AT's, --cmos)";
			if (w[1] == "arm" && w.size() >= 3) {
				LaConfig c;
				int set = la_set(w[2]);
				if (set < 0)
					return "error probe set: cpu isa pc dma";
				c.set = unsigned(set);
				size_t i = 3;
				if (w.size() >= 5 && w[3].find('=') == std::string::npos) {
					c.match = strtoull(w[3].c_str(), nullptr, 16);
					c.mask = strtoull(w[4].c_str(), nullptr, 16);
					i = 5;
				}
				for (; i < w.size(); i++) {
					if (w[i].rfind("post=", 0) == 0)
						c.post = unsigned(std::clamp(atoi(w[i].c_str() + 5), 0, 65535));
					else if (w[i].rfind("only=", 0) == 0)
						c.qmask = strtoull(w[i].c_str() + 5, nullptr, 16);
					else if (w[i] == "every")
						c.every = true;
					else
						return "error la arm SET [MATCH MASK] [only=QMASK] [post=N] [every]";
				}
				la_arm(shell, c);
			} else if (w[1] == "force" && w.size() == 2) {
				la_force(shell);
			} else if (w[1] == "stop" && w.size() == 2) {
				la_stop(shell);
			} else if (w[1] == "status" && w.size() == 2) {
				return "ok " + la_describe(la_status(shell));
			} else if (w[1] == "dump" && w.size() == 3) {
				if (!la_dump(shell, w[2], err))
					return "error " + err;
			} else {
				return "error la arm|force|stop|status|dump";
			}
		} else if (w[0] != "state" || w.size() != 1) {
			return "error unknown command";
		}
		return "ok";
	};

	auto send_state = [&](int client) {
		control.send(client, "floppies " + std::to_string(floppies));
		control.send(client, composite ? "monitor composite" : "monitor rgb");
		control.send(client, "picture " + std::to_string(saturation) + " " + std::to_string(hue));
		control.send(client, vga_only ? "display vga" : "display auto");
		for (unsigned d = 0; d < DiskService::DEVICES; d++)
			control.send(client, drive_state(disks, d));
		if (cd_slot() >= 0)
			control.send(client, cd_state());
		control.send(client, menu ? "menu 1" : "menu 0");
	};

	signal(SIGINT, on_signal);
	signal(SIGTERM, on_signal);

	// The shell's interrupt wakes the loop for a disk request or a byte from
	// the machine (without one, the registers are polled each millisecond)
	shell.write(reg::IRQ_ENABLE, 3);
	if (shell.irq_fd() >= 0)
		printf("shell interrupt\n");

	while (!quit) {
		std::vector<pollfd> pfds;
		if (shell.irq_fd() >= 0)
			pfds.push_back({ shell.irq_fd(), POLLIN, 0 });
		for (const InputDev &d : inputs)
			pfds.push_back({ d.fd, POLLIN, 0 });
		control.add_pollfds(pfds);
		if (net.fd() >= 0)
			pfds.push_back({ net.fd(), POLLIN, 0 });
		poll(pfds.data(), pfds.size(), 1);
		bool irq = shell.irq_take();

		while (disks.poll(shell)) {
		}
		// Received frames wait for the NE2000
		net.pump();
		// CD audio: a playing drive's samples into the shell's FIFO, which
		// the machine empties at 44.1 kHz (an older bitstream reads no room)
		feed_cd_audio(ide, shell);
		uint32_t c4 = ide.present() | (net.waiting() ? 0x100 : 0) | (vga_only ? CFG4_VGA_ONLY : 0);
		if (!roms.empty() && c4 != cfg4) {
			cfg4 = c4;
			shell.write(reg::MACH_CFG4, cfg4);
		}

		std::vector<int> joined;
		std::vector<ControlServer::Message> msgs;
		control.service(joined, msgs);
		for (int c : joined)
			send_state(c);
		for (const auto &m : msgs) {
			std::string reply = command(m.line);
			if (m.line.rfind("state", 0) == 0)
				send_state(m.client);
			control.send(m.client, reply);
		}
		// The menu went away without giving the input back
		if (menu && !control.has_clients())
			set_menu(false);

		// Hotplug: look for new devices every second; unplugged ones fail
		// with ENODEV and are dropped
		if (time(nullptr) != last_scan) {
			last_scan = time(nullptr);
			open_inputs(inputs, grab && !menu);
			// The CMOS settings, if they changed (every 5 s)
			if (cmos && last_scan % 5 == 0)
				cmos->poll(shell);
		}
		if (at_leds) {
			shell.write(reg::MACH_PEEK_ADDR, 0x40);
			shell.read(reg::MACH_PEEK_DATA);    // (the round trip, as cmos_read)
			// (FFh: a bitstream without them)
			unsigned l = shell.read(reg::MACH_PEEK_DATA);
			if (l != 0xff && (l != leds || inputs.size() != leds_devs)) {
				leds = l;
				leds_devs = inputs.size();
				for (const InputDev &d : inputs)
					set_leds(d, leds);
			}
		}
		for (size_t i = 0; i < inputs.size(); i++) {
			const InputDev &d = inputs[i];
			input_event ev;
			ssize_t n;
			while ((n = read(d.fd, &ev, sizeof(ev))) == sizeof(ev)) {
				if (menu)
					continue;       // the menu reads its own
				if (ev.type == EV_KEY && ev.code >= BTN_MISC && ev.code < KEY_OK) {
					if (ev.code == BTN_LEFT) ms.left = ev.value;
					if (ev.code == BTN_RIGHT) ms.right = ev.value;
					if (ev.code == BTN_MIDDLE) ms.middle = ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_KEY && (ev.code == KEY_COMPOSE || ev.code == KEY_SCROLLLOCK) &&
					   control.has_clients()) {
					// the Menu key, or Scroll Lock for keyboards without one
					if (ev.value == 1)
						set_menu(true);
				} else if (ev.type == EV_KEY) {
					// value 2 is auto-repeat, sent as another make code;
					// releases of keys pressed before the machine had the
					// input are dropped
					if (ev.value == 0 && !keys_down.erase(ev.code))
						continue;
					if (ev.value == 2 && !keys_down.count(ev.code))
						continue;
					if (ev.value == 1)
						keys_down.insert(ev.code);
					for (uint8_t b : key_bytes(kbd, ev.code, ev.value != 0))
						to_kbd.push_back(b);
				} else if (ev.type == EV_REL && ev.code == REL_X) {
					ms.dx += ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_REL && ev.code == REL_Y) {
					ms.dy += ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_REL && ev.code == REL_WHEEL) {
					ms.dz += ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_SYN && mouse_moved) {
					mouse_report = true;
				}
			}
			if (n < 0 && errno == ENODEV) {
				printf("input: %s gone\n", d.name.c_str());
				close(d.fd);
				inputs.erase(inputs.begin() + i--);
			}
		}
		// Buttons released on entering the menu
		if (menu && mouse_moved && use_mouse) {
			for (uint8_t b : mouse_packet(mouse, ms))
				to_mouse.push_back(b);
			mouse_moved = false;
			mouse_report = false;
		}

		uint32_t st = shell.read(reg::CHAN_STATUS);

		// The mouse: a packet when the line has at most one other to send.
		// A serial mouse's 1200 baud carries 40 a second, Linux reports up to
		// 1000 (often one axis each); the motion adds up in ms meanwhile, so
		// a packet carries all of it, with no backlog behind it.
		constexpr unsigned CHAN_BYTES = 16;     // the channel's FIFO (pc_shell.v)
		const unsigned report = mouse == MouseProtocol::PS2 ? 4 : 3;
		if (mouse_report && use_mouse && to_mouse.empty() && (st >> 8 & 0xff) >= CHAN_BYTES - report) {
			for (uint8_t b : mouse_packet(mouse, ms))
				to_mouse.push_back(b);
			mouse_moved = ms.dx || ms.dy || (mouse == MouseProtocol::PS2 && ms.dz);
			mouse_report = mouse_moved;
		}

		// The next typed key, when due
		if (!typed.empty()) {
			timespec t;
			clock_gettime(CLOCK_MONOTONIC, &t);
			if (t.tv_sec > typed_next.tv_sec ||
			    (t.tv_sec == typed_next.tv_sec && t.tv_nsec >= typed_next.tv_nsec)) {
				for (uint8_t b : typed.front())
					to_kbd.push_back(b);
				typed.pop_front();
				t.tv_nsec += 20000000;
				if (t.tv_nsec >= 1000000000) {
					t.tv_sec++;
					t.tv_nsec -= 1000000000;
				}
				typed_next = t;
			}
		}

		// Into the machine, as far as the channels have room
		for (unsigned room = st & 0xff; room && !to_kbd.empty(); room--) {
			shell.write(reg::IN0, to_kbd.front());
			to_kbd.pop_front();
		}
		for (unsigned room = st >> 8 & 0xff; room && !to_mouse.empty(); room--) {
			shell.write(reg::IN1, to_mouse.front());
			to_mouse.pop_front();
		}

		// From the machine: keyboard commands (not acted on yet)
		for (uint32_t v; (v = shell.read(reg::OUT0)) & 0x100;)
			printf("keyboard: %02x\n", v & 0xff);
		// Port E9h
		bool debugged = false;
		for (uint32_t v; (v = shell.read(reg::OUT1)) & 0x100;) {
			if (debug) {
				fputc(int(v & 0xff), debug);
				debugged = true;
			}
		}
		if (debugged)
			fflush(debug);
		// Everything pending handled: the interrupt again
		if (irq)
			shell.irq_arm();
	}

	if (!roms.empty()) {
		if (cmos)
			cmos->stop(shell);
		shell.write(reg::MACH_CTRL, 0);
	}
	for (const InputDev &d : inputs) {
		if (grab && !menu)
			ioctl(d.fd, EVIOCGRAB, 0);
		close(d.fd);
	}
	printf("disk requests: %llu, errors: %llu\n", (unsigned long long)disks.requests(),
	       (unsigned long long)disks.errors());
	return 0;
}
