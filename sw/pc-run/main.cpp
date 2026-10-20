// pc-run: runs the board side of an emulated PC. It serves the disk images
// to the machine's disk controllers (disk mailbox) and feeds keyboard and
// mouse input from Linux input devices into the machine (byte channels 0
// and 1).
//
//   pc-run [--fd0 IMG] [--fd1 IMG] [--hd0 IMG] [--hd1 IMG] [--ro]
//          [--keyboard xt|set1|set2] [--mouse serial|ps2|none] [--grab]
//
// Disk devices: 0 and 1 are the floppy drives, 2 and 3 the hard disks.

#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <csignal>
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

// Opens the keyboards and mice among /dev/input/event*
std::vector<InputDev> open_inputs(bool grab)
{
	std::vector<InputDev> devs;
	DIR *d = opendir("/dev/input");
	if (!d)
		return devs;
	while (dirent *e = readdir(d)) {
		if (strncmp(e->d_name, "event", 5))
			continue;
		std::string path = std::string("/dev/input/") + e->d_name;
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
	return devs;
}

void usage()
{
	fprintf(stderr,
		"usage: pc-run [--fd0 IMG] [--fd1 IMG] [--hd0 IMG] [--hd1 IMG] [--ro]\n"
		"              [--keyboard xt|set1|set2] [--mouse serial|ps2|none] [--grab]\n");
}

}  // namespace

int main(int argc, char **argv)
{
	const char *images[DiskService::DEVICES] = {};
	bool read_only = false, grab = false, use_mouse = true;
	Scancodes kbd = Scancodes::XT83;
	MouseProtocol mouse = MouseProtocol::Microsoft;

	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		bool has_arg = i + 1 < argc;
		if ((a == "--fd0" || a == "--fd1" || a == "--hd0" || a == "--hd1") && has_arg) {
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

	std::vector<InputDev> inputs = open_inputs(grab);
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

		for (const InputDev &d : inputs) {
			input_event ev;
			while (read(d.fd, &ev, sizeof(ev)) == sizeof(ev)) {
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

	for (const InputDev &d : inputs) {
		if (grab)
			ioctl(d.fd, EVIOCGRAB, 0);
		close(d.fd);
	}
	printf("disk requests: %llu, errors: %llu\n", (unsigned long long)disks.requests(),
	       (unsigned long long)disks.errors());
	return 0;
}
