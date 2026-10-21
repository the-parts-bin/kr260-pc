// pc-run: runs the board side of an emulated PC. It loads the machine's
// ROMs and character generator, configures and starts it, then serves the
// disk images to its disk controllers (disk mailbox) and feeds keyboard and
// mouse input from Linux input devices into it (byte channels 0 and 1).
//
//   pc-run [--rom FILE@HEXADDR]... [--font FILE] [--mdafont FILE] [--sw1 HEX]
//          [--fd0 IMG] [--fd1 IMG] [--hd0 IMG] [--hd1 IMG] [--ro]
//          [--keyboard xt|set1|set2] [--mouse serial|ps2|none] [--grab]
//
// Disk devices: 0 and 1 are the floppy drives, 2 and 3 the hard disks.
// Without --rom the machine is not touched (only disks and input are
// served). On exit the machine is held in reset and the display returns to
// the test card.

#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <cerrno>
#include <csignal>
#include <ctime>
#include <cstdio>
#include <cstring>
#include <deque>
#include <string>
#include <vector>

#include "disk.h"
#include "input.h"
#include "shell.h"

using namespace pc;

namespace {

volatile sig_atomic_t quit = 0;

void on_signal(int) { quit = 1; }

struct InputDev {
	int fd;
	std::string name;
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
		int fd = open(path.c_str(), O_RDONLY | O_NONBLOCK);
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
		devs.push_back({ fd, path });
	}
	closedir(d);
}

void usage()
{
	fprintf(stderr,
		"usage: pc-run [--rom FILE@HEXADDR]... [--font FILE] [--mdafont FILE] [--sw1 HEX]\n"
		"              [--fd0 IMG] [--fd1 IMG] [--hd0 IMG] [--hd1 IMG] [--ro]\n"
		"              [--keyboard xt|set1|set2] [--mouse serial|ps2|none] [--grab]\n");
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

// Writes bytes through the shell's load port (the machine must be in reset)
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

}  // namespace

int main(int argc, char **argv)
{
	setvbuf(stdout, nullptr, _IOLBF, 0);    // logs are usually redirected
	const char *images[DiskService::DEVICES] = {};
	bool read_only = false, grab = false, use_mouse = true;
	std::vector<std::pair<std::string, uint32_t>> roms;
	std::string font, mdafont;
	uint32_t sw1 = 0x2c;    // XT: no 8087, 640K, CGA 80x25, no floppy drives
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
		} else if ((a == "--fd0" || a == "--fd1" || a == "--hd0" || a == "--hd1") && has_arg) {
			unsigned dev = (a[2] == 'h' ? 2 : 0) + (a[4] - '0');
			images[dev] = argv[++i];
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
		} else {
			usage();
			return 2;
		}
	}

	UioShell shell;
	std::string err;
	if (!shell.open(err)) {
		fprintf(stderr, "pc-run: %s\n", err.c_str());
		return 1;
	}

	DiskService disks;
	for (unsigned dev = 0; dev < DiskService::DEVICES; dev++) {
		if (!images[dev])
			continue;
		auto img = std::make_unique<DiskImage>();
		if (!img->open(images[dev], read_only, err)) {
			fprintf(stderr, "pc-run: %s\n", err.c_str());
			return 1;
		}
		printf("disk %u: %s, %llu sectors%s\n", dev, images[dev],
		       (unsigned long long)img->sectors(), img->read_only() ? ", read-only" : "");
		disks.attach(dev, std::move(img));
	}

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
		DiskImage *hd0 = disks.image(2);
		uint32_t media[2] = {};
		for (unsigned d = 0; d < 2; d++) {
			if (DiskImage *fd = disks.image(d)) {
				media[d] = floppy_media(fd->sectors(), fd->read_only());
				if (!media[d]) {
					fprintf(stderr, "pc-run: %s is not a floppy image size\n",
						fd->path().c_str());
					return 1;
				}
			}
		}
		// XT switches: diskette drives present, number of drives - 1
		if (media[0])
			sw1 |= 0x01 | (media[1] ? 0x40 : 0x00);
		shell.write(reg::MACH_CFG0, sw1);
		shell.write(reg::MACH_CFG1, hd0 ? uint32_t(hd0->sectors()) : 0);
		shell.write(reg::MACH_CFG2, media[0]);
		shell.write(reg::MACH_CFG3, media[1]);
		shell.write(reg::CTRL, 0);
		shell.write(reg::FB_LO, uint32_t(shell.buffer_phys()));
		shell.write(reg::FB_HI, uint32_t(shell.buffer_phys() >> 32));
		shell.write(reg::CTRL, 3);      // capture + scanout, raster from the machine
		shell.write(reg::MACH_CTRL, 1);
		printf("machine running\n");
	}

	std::vector<InputDev> inputs;
	open_inputs(inputs, grab);
	time_t last_scan = time(nullptr);
	std::deque<uint8_t> to_kbd, to_mouse;
	MouseState ms;
	bool mouse_moved = false;

	signal(SIGINT, on_signal);
	signal(SIGTERM, on_signal);

	while (!quit) {
		// No interrupt yet: poll the mailbox at least every millisecond
		std::vector<pollfd> pfds;
		for (const InputDev &d : inputs)
			pfds.push_back({ d.fd, POLLIN, 0 });
		poll(pfds.data(), pfds.size(), 1);

		while (disks.poll(shell)) {
		}

		// Hotplug: look for new devices every second; unplugged ones fail
		// with ENODEV and are dropped
		if (time(nullptr) != last_scan) {
			last_scan = time(nullptr);
			open_inputs(inputs, grab);
		}
		for (size_t i = 0; i < inputs.size(); i++) {
			const InputDev &d = inputs[i];
			input_event ev;
			ssize_t n;
			while ((n = read(d.fd, &ev, sizeof(ev))) == sizeof(ev)) {
				if (ev.type == EV_KEY && ev.code >= BTN_MISC && ev.code < KEY_OK) {
					if (ev.code == BTN_LEFT) ms.left = ev.value;
					if (ev.code == BTN_RIGHT) ms.right = ev.value;
					if (ev.code == BTN_MIDDLE) ms.middle = ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_KEY) {
					// value 2 is auto-repeat, sent as another make code
					for (uint8_t b : key_bytes(kbd, ev.code, ev.value != 0))
						to_kbd.push_back(b);
				} else if (ev.type == EV_REL && ev.code == REL_X) {
					ms.dx += ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_REL && ev.code == REL_Y) {
					ms.dy += ev.value;
					mouse_moved = true;
				} else if (ev.type == EV_SYN && mouse_moved && use_mouse) {
					// Don't queue up more than a few packets of motion
					if (to_mouse.size() < 12)
						for (uint8_t b : mouse_packet(mouse, ms))
							to_mouse.push_back(b);
					mouse_moved = ms.dx || ms.dy;
				}
			}
			if (n < 0 && errno == ENODEV) {
				printf("input: %s gone\n", d.name.c_str());
				close(d.fd);
				inputs.erase(inputs.begin() + i--);
			}
		}

		// Into the machine, as far as the channels have room
		uint32_t st = shell.read(reg::CHAN_STATUS);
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
		while (shell.read(reg::OUT1) & 0x100) {
		}
	}

	if (!roms.empty()) {
		shell.write(reg::MACH_CTRL, 0);
		shell.write(reg::CTRL, 7);      // back to the test card
	}
	for (const InputDev &d : inputs) {
		if (grab)
			ioctl(d.fd, EVIOCGRAB, 0);
		close(d.fd);
	}
	printf("disk requests: %llu, errors: %llu\n", (unsigned long long)disks.requests(),
	       (unsigned long long)disks.errors());
	return 0;
}
