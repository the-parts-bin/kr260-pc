// Verilator harness for the XT machine (machines/xt/xt_machine.sv).
//
//   obj/xt/Vtb_xt --rom FILE@ADDR [--rom ...] --font FILE [--mdafont FILE] [--ms N]
//                 [--frames DIR] [--every N] [--keys TEXT@MS] [--trace N[@MS]]
//                 [--iotrace N[@ms]] [--warm] [--hd IMG] [--fd0 IMG] [--fd1 IMG]
//                 [--cd ISO] [--ide pm|ps|sm|ss=hd:IMG|cd[:ISO]] [--net loopback]
//                 [--sw1 HEX] [--wav FILE] [--composite] [--mouse MS]
//
// --save MS FILE writes a snapshot of the machine to FILE at the first moment
// after MS milliseconds with the disk mailbox idle, and runs on; --restore
// FILE starts from one instead of from reset (no ROM loading; give the same
// disk images, which the snapshot does not contain). Builds with --savable
// only, not the lockstep.
//
// --mouse moves the serial mouse on COM1 from MS milliseconds on: a
// Microsoft packet every 40 ms, 4 right and 2 down (up and left again
// every other 2 s), the left button held
// every other second.
//
// --warm sets the BIOS warm boot flag (0040:0072 = 1234h), so POST skips
// the memory test. --hd serves IMG (raw) as the XT-IDE disk and --fd0/--fd1
// floppy images (160K to 2.88M) through the disk mailbox, as pc-run does on
// the board. The AT's IDE drives are pc-run's (sw/pc-run/ide.cpp, built in):
// --hd the primary master, --cd a CD-ROM at the secondary master, --ide any
// position (not in snapshots: the drives start afresh after --restore).
// --disk-delay MAX[:SEED] holds each disk request a random 0..MAX
// microseconds before serving it, as pc-run's polling does on the board.
// --net loopback gives the AT's NE2000 a wire that sends its frames back
// (sw/pc-run/net.cpp); --pnp describes the 486's cards to its Plug and Play
// logic as pc-run does (sw/pc-run/isapnp.cpp).
//
// Loads the ROMs and the font through the machine's load port, runs N
// milliseconds of machine time, logs POST codes (port 80h) and the lines
// test programs write to port E9h ("e9: TEXT"), and writes every
// Nth video frame (as the raster arrives: from vsync, lines from hsync) as a
// PPM image.
//
// Built with XTCE_LOCKSTEP (obj/xtl, the cycle-exact CPU), it also runs
// XTCE-Blue's XT (its own GLaBIOS, switches 6Dh, 736K) and compares the CPU's
// bus activity every CPU clock; run it with the same BIOS image and
// switches and no option ROMs. The first difference is a timing difference
// of our machine's devices (docs/M2.md).
//
// --checkpoint N (lockstep) forks the whole simulation every N ms of machine
// time; the children wait as snapshots of both machines (the last three are
// kept). After a difference the snapshot at least --replay-history clocks
// before it runs again and prints that many clocks of history (default 2000;
// the run itself keeps 16). --stop-at C stops at CPU clock C as at a
// difference.

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <random>
#include <string>
#include <tuple>
#include <vector>

// Built with -DTB_AT: the AT machine behind the same ports (sim/at/tb_at.sv)
#ifdef TB_AT
#include "Vtb_at.h"
using Vtb_xt = Vtb_at;
#else
#include "Vtb_xt.h"
#endif
#include "verilated.h"
#ifdef TB_AT
#include "ide.h"
#include "isapnp.h"
#include "net.h"
#endif
#ifdef VM_SAVABLE_SNAPSHOTS
#include "verilated_save.h"
#endif

#ifdef XTCE_LOCKSTEP
#include <sys/wait.h>
#include <unistd.h>

#include <array>
#include <cassert>
#include <format>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <sstream>
#include <utility>

#define private public
#define protected public
#include "Bus.h"
#include "interpreted_808X/Cpu.h"
#undef private
#undef protected
#endif

namespace {

#ifndef TB_OSC_DIV
#define TB_OSC_DIV 4
#endif
constexpr double CLK_HZ = TB_OSC_DIV * 14318180.0;  // the machine's OSC_DIV
constexpr int FW = 1024, FH = 400;      // frame canvas (350-line EGA modes too)

struct Machine {
	Vtb_xt top;
	uint64_t cycles = 0;

	void tick()
	{
		top.clk = 1;
		top.eval();
		top.clk = 0;
		top.eval();
		cycles++;
	}
};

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

void write_ppm(const std::string &path, const std::vector<uint8_t> &rgb, int w, int h)
{
	FILE *f = fopen(path.c_str(), "wb");
	if (!f)
		return;
	fprintf(f, "P6\n%d %d\n255\n", w, h);
	fwrite(rgb.data(), 1, rgb.size(), f);
	fclose(f);
}

// XT scancodes (set 1) for typing ASCII text
std::vector<uint8_t> scancodes(char c)
{
	static const char *rows[] = { "1234567890-=", "qwertyuiop[]", "asdfghjkl;'`", "zxcvbnm,./" };
	static const uint8_t first[] = { 0x02, 0x10, 0x1e, 0x2c };
	uint8_t code = 0;
	if (c == '\n') code = 0x1c;
	else if (c == ' ') code = 0x39;
	for (int r = 0; r < 4 && !code; r++)
		if (const char *p = strchr(rows[r], c))
			code = first[r] + (p - rows[r]);
	if (c == '\\') code = 0x2b;
	if (!code)
		return {};
	return { code, uint8_t(code | 0x80) };
}

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	std::vector<std::pair<std::string, uint32_t>> roms;
	std::string font, mdafont, frames;
	double ms = 1000;
	int every = 50;
	std::string keys;
	double keys_at = 0;
	double mouse_at = -1;
	bool mouse_ps2 = false;     // --ps2: the AT's PS/2 mouse (4-byte reports), not COM1's
	double save_at = -1;
	std::string save_file, restore_file;
	long trace = 0, iotrace = 0;
	double iotrace_at = 0;      // --iotrace N@MS: from MS on
	double trace_at = 0;        // --trace N@MS: from MS on
	bool warm = false;
	bool net_loop = false;
	bool pnp = false;
	std::string hd, cd, wav, fd[2];
	std::vector<std::string> ide_args;
	int sw1 = 0x2c;    // no 8087, 640K, CGA 80x25, no floppy drives
	bool composite = false;     // CGA picture as on a TV
	double ckpt_ms = 0;
	size_t replay_history = 2000;
	uint64_t stop_at = ~0ull;
	unsigned disk_delay_us = 0;         // --disk-delay MAX[:SEED]
	std::mt19937 disk_rng(1);
	bool mb_delaying = false;
	uint64_t mb_serve_at = 0;

	for (int i = 1; i < argc; i++) {
		std::string a = argv[i];
		bool more = i + 1 < argc;
		if (a == "--rom" && more) {
			std::string s = argv[++i];
			size_t at = s.rfind('@');
			roms.push_back({ s.substr(0, at), uint32_t(strtoul(s.c_str() + at + 1, nullptr, 16)) });
		} else if (a == "--font" && more) {
			font = argv[++i];
		} else if (a == "--mdafont" && more) {
			mdafont = argv[++i];
		} else if (a == "--ms" && more) {
			ms = atof(argv[++i]);
		} else if (a == "--frames" && more) {
			frames = argv[++i];
		} else if (a == "--every" && more) {
			every = atoi(argv[++i]);
		} else if (a == "--keys" && more) {
			std::string s = argv[++i];
			size_t at = s.rfind('@');
			keys = s.substr(0, at);
			keys_at = at == std::string::npos ? 0 : atof(s.c_str() + at + 1);
		} else if (a == "--save" && i + 2 < argc) {
			save_at = atof(argv[++i]);
			save_file = argv[++i];
		} else if (a == "--restore" && more) {
			restore_file = argv[++i];
		} else if (a == "--mouse" && more) {
			mouse_at = atof(argv[++i]);
		} else if (a == "--ps2") {
			mouse_ps2 = true;
		} else if (a == "--wav" && more) {
			wav = argv[++i];
		} else if (a == "--sw1" && more) {
			sw1 = strtol(argv[++i], nullptr, 16);
		} else if (a == "--composite") {
			composite = true;
		} else if ((a == "--fd0" || a == "--fd1") && more) {
			fd[a[4] - '0'] = argv[++i];
		} else if (a == "--cd" && more) {
			cd = argv[++i];
		} else if (a == "--ide" && more) {
			ide_args.push_back(argv[++i]);
		} else if (a == "--pnp") {
			pnp = true;
		} else if (a == "--net" && more) {
			net_loop = std::string(argv[++i]) == "loopback";
		} else if (a == "--hd" && more) {
			hd = argv[++i];
		} else if (a == "--warm") {
			warm = true;
		} else if (a == "--iotrace" && more) {
			std::string v = argv[++i];
			size_t at = v.find('@');
			iotrace = atol(v.c_str());
			iotrace_at = at == std::string::npos ? 0 : atof(v.c_str() + at + 1);
		} else if (a == "--trace" && more) {
			std::string v = argv[++i];
			size_t at = v.find('@');
			trace = atol(v.c_str());
			trace_at = at == std::string::npos ? 0 : atof(v.c_str() + at + 1);
		} else if (a == "--checkpoint" && more) {
			ckpt_ms = atof(argv[++i]);
		} else if (a == "--replay-history" && more) {
			replay_history = atol(argv[++i]);
		} else if (a == "--disk-delay" && more) {
			std::string v = argv[++i];
			size_t c = v.find(':');
			disk_delay_us = atol(v.c_str());
			if (c != std::string::npos)
				disk_rng.seed(strtoul(v.c_str() + c + 1, nullptr, 0));
		} else if (a == "--stop-at" && more) {
			stop_at = strtoull(argv[++i], nullptr, 0);
		} else if (a[0] != '+') {
			fprintf(stderr, "unknown argument %s\n", a.c_str());
			return 2;
		}
	}

	Machine m;
	auto &t = m.top;

	// Disk images, served through the mailbox: devices 0/1 floppies, 2 hard
	// disk
	FILE *disk[4] = {};
	uint32_t disk_sectors[4] = {};
	auto open_disk = [&](int dev, const std::string &path) {
		disk[dev] = fopen(path.c_str(), "r+b");
		if (!disk[dev]) {
			perror(path.c_str());
			exit(1);
		}
		fseek(disk[dev], 0, SEEK_END);
		disk_sectors[dev] = ftell(disk[dev]) / 512;
		printf("disk %d %s: %u sectors\n", dev, path.c_str(), disk_sectors[dev]);
	};
	if (!hd.empty()) {
		open_disk(2, hd);
		t.hd_sectors = disk_sectors[2];
	}
#ifdef TB_AT
	// The AT's IDE drives, as pc-run decides them
	pc::IdeService ide;
	auto ide_attach = [&](int slot, pc::IdeKind kind, const std::string &path) {
		std::unique_ptr<pc::DiskImage> img;
		if (!path.empty()) {
			img = std::make_unique<pc::DiskImage>();
			std::string err;
			if (!img->open(path, kind == pc::IdeKind::Cdrom, err)) {
				fprintf(stderr, "%s\n", err.c_str());
				exit(1);
			}
		}
		printf("ide %s: %s %s\n", pc::IDE_SLOT_NAMES[slot], kind == pc::IdeKind::Disk ? "disk" : "cd-rom",
		       path.c_str());
		ide.attach(unsigned(slot), kind, std::move(img));
	};
	if (!hd.empty())
		ide_attach(0, pc::IdeKind::Disk, hd);
	if (!cd.empty())
		ide_attach(2, pc::IdeKind::Cdrom, cd);
	for (const std::string &v : ide_args) {
		size_t eq = v.find('=');
		int slot = eq == std::string::npos ? -1 : pc::ide_slot(v.substr(0, eq));
		std::string what = slot < 0 ? "" : v.substr(eq + 1);
		if (what.rfind("hd:", 0) == 0)
			ide_attach(slot, pc::IdeKind::Disk, what.substr(3));
		else if (what == "cd" || what.rfind("cd:", 0) == 0)
			ide_attach(slot, pc::IdeKind::Cdrom, what.size() > 3 ? what.substr(3) : "");
		else {
			fprintf(stderr, "--ide %s: SLOT=hd:IMG or SLOT=cd[:ISO]\n", v.c_str());
			return 2;
		}
	}
	t.ide_present = ide.present();
	pc::IdeResponse ide_r;
	uint8_t ide_buf[pc::IDE_BUF];
	// The NE2000's wire
	pc::NetService net;
	net.set_loopback(net_loop);
	bool mb_net = false;        // the mailbox's event is a network event
	unsigned mb_dn = 0;         // words to drain
	uint32_t net_n = 0;         // its response
#endif
	// Floppy geometry from the image size: {present, heads, sectors, cylinders}
	for (int d = 0; d < 2; d++) {
		if (fd[d].empty())
			continue;
		open_disk(d, fd[d]);
		static const struct { uint32_t kb, cyl, heads, spt; } geo[] = {
			{ 160, 40, 1, 8 }, { 180, 40, 1, 9 }, { 320, 40, 2, 8 }, { 360, 40, 2, 9 },
			{ 720, 80, 2, 9 }, { 1200, 80, 2, 15 }, { 1440, 80, 2, 18 }, { 2880, 80, 2, 36 },
		};
		uint32_t media = 0;
		for (auto &g : geo)
			if (g.kb * 2 == disk_sectors[d])
				media = 1 | g.heads << 2 | g.spt << 8 | g.cyl << 16;
		if (!media) {
			fprintf(stderr, "%s: not a floppy image size\n", fd[d].c_str());
			return 1;
		}
		(d ? t.fd_media1 : t.fd_media0) = media;
	}
	if (!fd[0].empty())
		sw1 |= 1 | (fd[1].empty() ? 0 : 0x40);      // drives present, count - 1
	enum { MB_IDLE, MB_FILL, MB_DRAIN, MB_ACK, MB_WAIT, MB_IDE_DRAIN, MB_IDE_FILL } mb = MB_IDLE;
	std::vector<uint32_t> mb_buf;
	unsigned mb_i = 0, mb_n = 0;
	uint32_t mb_lba = 0, mb_dev = 0;
	bool mb_err = false;
	t.sw1 = sw1;
	t.composite = composite;
	// The harness's own state, kept in snapshots with the model's
	std::deque<uint8_t> kbd;
	std::vector<uint8_t> frame(FW * FH * 3);
	uint32_t fx = 0, fy = 0, nframes = 0, mouse_n = 0;
	bool hs_d = false, vs_d = false;
	uint8_t post = 0;
#ifdef VM_SAVABLE_SNAPSHOTS
	auto save = [&](VerilatedSave &os) {
		os << m.cycles << fx << fy << nframes << mouse_n << hs_d << vs_d << post;
		os << t;
	};
	auto restore = [&](VerilatedRestore &is) {
		is >> m.cycles >> fx >> fy >> nframes >> mouse_n >> hs_d >> vs_d >> post;
		is >> t;
	};
#endif
	if (!restore_file.empty()) {
#ifdef VM_SAVABLE_SNAPSHOTS
		VerilatedRestore is;
		is.open(restore_file.c_str());
		restore(is);
		is.close();
		printf("restored %s at %.3f ms\n", restore_file.c_str(), m.cycles / CLK_HZ * 1000);
#else
		fprintf(stderr, "this build has no snapshots (--savable)\n");
		return 1;
#endif
	} else {
	t.rst = 1;
	for (int i = 0; i < 16; i++)
		m.tick();

	// Load port: ROMs and font, while in reset
	for (auto &[path, addr] : roms) {
		std::vector<uint8_t> d;
		if (!read_file(path, d))
			return 1;
		for (size_t i = 0; i < d.size(); i++) {
			t.ld_we = 1;
			t.ld_font = 0;
			t.ld_addr = addr + i;
			t.ld_data = d[i];
			m.tick();
		}
		printf("loaded %s at %05x (%zu bytes)\n", path.c_str(), addr, d.size());
	}
	// Fonts: CGA at font address 0, MDA at 1000h
	for (auto [path, base, max] : { std::tuple<std::string, uint32_t, size_t>{ font, 0, 2048 },
					{ mdafont, 0x1000, 4096 } }) {
		if (path.empty())
			continue;
		std::vector<uint8_t> d;
		if (!read_file(path, d))
			return 1;
		for (size_t i = 0; i < d.size() && i < max; i++) {
			t.ld_we = 1;
			t.ld_font = 1;
			t.ld_addr = base + i;
			t.ld_data = d[i];
			m.tick();
		}
	}
#ifdef TB_AT
	// The 486's Plug and Play cards, as pc-run --pnp describes them
	if (pnp)
		for (size_t c = 0; c < pc::pnp_cards_at().size(); c++) {
			std::vector<uint8_t> d = pc::pnp_cards_at()[c].describe();
			for (size_t i = 0; i < d.size(); i++) {
				t.ld_we = 1;
				t.ld_font = 1;
				t.ld_addr = uint32_t(pc::PNP_LOAD + c * pc::PNP_CARD_BYTES + i);
				t.ld_data = d[i];
				m.tick();
			}
		}
#endif
	if (warm) {
		const uint8_t flag[] = { 0x34, 0x12 };
		for (int i = 0; i < 2; i++) {
			t.ld_we = 1;
			t.ld_font = 0;
			t.ld_addr = 0x472 + i;
			t.ld_data = flag[i];
			m.tick();
		}
	}
	t.ld_we = 0;
	for (int i = 0; i < 16; i++)
		m.tick();
	t.rst = 0;
	}

	bool keys_queued = keys.empty();
	const uint64_t end = uint64_t(ms / 1000.0 * CLK_HZ);

#ifdef XTCE_LOCKSTEP
	auto ref = std::make_unique<Cpu<Bus>>();
	ref->reset();
	ref->getBus()->reset();
	ref->setBusCycleCapture(true);
	// XTCE-Blue's XT with our floppy controller: its port reads and DMA bytes
	// are ours from the same CPU clock, its DREQ2 and IRQ6 follow ours
	uint8_t fdc_port_data = 0xff, fdc_dma_byte = 0xff;
	bool fdc_drq_ref = false, fdc_irq_ref = false;
	ref->bus_.ext_fdc_read = [&](uint16_t) { return fdc_port_data; };
	ref->bus_.ext_fdc_dma_read = [&]() { return fdc_dma_byte; };
	uint64_t cpu_clocks = 0;
	// Per clock: XTCE-Blue's bus cycle, both CGA states
	struct HistoryEntry { uint64_t clock, cycle, ref_cga, rtl_cga; };
	std::deque<HistoryEntry> history;
	size_t history_max = 16;
	// Snapshots: forked children blocked on a pipe ('r' replays, EOF quits)
	struct Checkpoint { pid_t pid; int fd; uint64_t clock; };
	std::deque<Checkpoint> ckpts;
	double next_ckpt = ckpt_ms;
	bool replay = false, diverged = false;
	uint64_t diverged_at = 0;
	auto quit_checkpoint = [](const Checkpoint &c) {
		close(c.fd);
		waitpid(c.pid, nullptr, 0);
	};
	static const char *lk_ts[] = { "Ti", "T1", "T2", "T3", "T4", "Tw" };
	static const char *lk_bs[] = { "INTA", "IOR", "IOW", "HALT", "CODE", "MEMR", "MEMW", "PASV" };
	auto fmt_cycle = [&](unsigned phase, bool ale, unsigned addr, unsigned bs, unsigned seg, unsigned mem,
			     unsigned io, bool dv, unsigned data, unsigned qs, unsigned qb) {
		return std::format("{} {}{:05x} {} seg{} mem{} io{} {}{:02x} q{} {:02x}", lk_ts[phase % 6],
				   ale ? "A:" : "  ", addr, lk_bs[bs & 7], seg, mem, io, dv ? "D:" : "  ", data,
				   "-FES"[qs & 3], qb);
	};
#endif

	std::vector<int16_t> audio;
	while (m.cycles < end) {
		m.tick();
#ifdef XTCE_LOCKSTEP
		if (t.dbg_cpu_ce) {
			if (ckpt_ms > 0 && m.cycles / CLK_HZ * 1000 >= next_ckpt) {
				next_ckpt += ckpt_ms;
				int p[2];
				fflush(stdout);
				if (pipe(p) == 0) {
					const pid_t pid = fork();
					if (pid == 0) {
						// The snapshot: only this pipe keeps it waiting
						close(p[1]);
						for (const auto &c : ckpts)
							close(c.fd);
						ckpts.clear();
						char cmd;
						if (read(p[0], &cmd, 1) != 1 || cmd != 'r')
							_exit(0);
						close(p[0]);
						replay = true;
						ckpt_ms = 0;
						history_max = replay_history;
						printf("replay from CPU clock %llu (%.3f ms)\n",
						       (unsigned long long)cpu_clocks, m.cycles / CLK_HZ * 1000);
					} else if (pid > 0) {
						close(p[0]);
						ckpts.push_back({ pid, p[1], cpu_clocks });
						if (ckpts.size() > 3) {
							quit_checkpoint(ckpts.front());
							ckpts.pop_front();
						}
					} else {
						perror("fork");
						close(p[0]);
						close(p[1]);
					}
				}
			}
			// The floppy: DREQ2 as our board took it in this clock's tick,
			// the data of this clock; IRQ6 after the clock (as our PIC)
			fdc_port_data = uint8_t(t.dbg_cpu >> 11);
			fdc_dma_byte = uint8_t(t.dbg_fdc);
			const bool drq = t.dbg_fdc >> 9 & 1, irq6 = t.dbg_fdc >> 10 & 1;
			if (drq != fdc_drq_ref) {
				ref->bus_.dmac_.setDMARequestLine(2, drq);
				fdc_drq_ref = drq;
			}
			ref->run_for(1);
			if (irq6 != fdc_irq_ref) {
				ref->bus_.pic_.setIRQLine(6, irq6);
				fdc_irq_ref = irq6;
			}
			const CpuBusCycle b = ref->getBusCycle();
			// Both bus cycles packed as dbg_cpu, formatted only to print
			const uint64_t rtl = t.dbg_cpu & 0x00fffffffffffffeull;
			const uint64_t rf = (uint64_t(unsigned(b.phase) & 7) << 53) | (uint64_t(b.ale) << 52) |
				(uint64_t(b.address & 0xfffff) << 32) | (uint64_t(b.bus_status & 7) << 29) |
				(uint64_t(b.segment_status & 7) << 26) | (uint64_t(b.memory_status & 7) << 23) |
				(uint64_t(b.io_status & 7) << 20) | (uint64_t(b.data_valid) << 19) |
				(uint64_t(b.data & 0xff) << 11) | (uint64_t(unsigned(b.queue_status) & 3) << 9) |
				(uint64_t(b.queue_byte & 0xff) << 1);
			auto fmt_packed = [&](uint64_t c) {
				return fmt_cycle(c >> 53 & 7, c >> 52 & 1, c >> 32 & 0xfffff, c >> 29 & 7, c >> 26 & 7,
						 c >> 23 & 7, c >> 20 & 7, c >> 19 & 1, c >> 11 & 0xff, c >> 9 & 3,
						 c >> 1 & 0xff);
			};
			// The CGA's state (cgax's dbg), the same fields from XTCE-Blue's
			const auto &cga = ref->bus_.cga_;
			const auto &cr = cga.crtc_;
			const uint64_t rcga = (uint64_t(cga.ticks_ & 15) << 54) | (uint64_t(cga.clock_divisor_ == 2) << 53) |
				(uint64_t(cr.in_hsync_) << 52) | (uint64_t(cr.in_vsync_) << 51) |
				(uint64_t(cr.horizontal_de_) << 50) | (uint64_t(cr.vertical_de_) << 49) |
				(uint64_t(cr.hsc_c3l_ & 15) << 45) | (uint64_t(cr.vsc_c3h_ & 31) << 40) |
				(uint64_t(cr.hcc_c0_) << 32) | (uint64_t(cr.vlc_c9_) << 24) | (uint64_t(cr.vcc_c4_) << 16) |
				uint64_t(cr.vma_ & 0x3fff);
			auto fmt_cga = [](uint64_t v) {
				return std::format("ticks {:2} lchar {} hs {} vs {} hde {} vde {} hsc {:2} vsc {:2} hcc {:3} "
						   "vlc {:2} vcc {:3} vma {:04x}",
						   v >> 54 & 15, v >> 53 & 1, v >> 52 & 1, v >> 51 & 1, v >> 50 & 1,
						   v >> 49 & 1, v >> 45 & 15, v >> 40 & 31, v >> 32 & 255, v >> 24 & 255,
						   v >> 16 & 255, v & 0x3fff);
			};
			const uint64_t rcga2 = (uint64_t(cr.vtac_c5_ & 63) << 56) | (uint64_t(cr.in_vta_) << 55) |
				(uint64_t(cr.last_line_) << 54) | (uint64_t(cr.last_row_) << 53) |
				(uint64_t(cr.previous_last_line_) << 52) | (uint64_t(cr.in_last_vblank_line_) << 51) |
				(uint64_t(unsigned(cr.reg_select_) & 31) << 46) | (uint64_t(cr.vma_t_ & 0x3fff) << 32) |
				(uint64_t(cr.start_address_latch_ & 0x3fff) << 16) | (uint64_t(cr.cursor_active_) << 15);
			auto fmt_cga2 = [](uint64_t v) {
				return std::format("vtac {:2} in_vta {} last_line {} last_row {} prev_last {} last_vbl {} "
						   "sel {:2} vma_t {:04x} sal {:04x} cursor {}",
						   v >> 56 & 63, v >> 55 & 1, v >> 54 & 1, v >> 53 & 1, v >> 52 & 1,
						   v >> 51 & 1, v >> 46 & 31, v >> 32 & 0x3fff, v >> 16 & 0x3fff, v >> 15 & 1);
			};
			history.push_back({ cpu_clocks, rf, rcga, uint64_t(t.dbg_cga) });
			if (history.size() > history_max)
				history.pop_front();
			auto print_history = [&]() {
				for (const auto &h : history)
					printf("    ref clock %9llu  %s\n        ref %s\n        rtl %s\n",
					       (unsigned long long)h.clock, fmt_packed(h.cycle).c_str(),
					       fmt_cga(h.ref_cga).c_str(), fmt_cga(h.rtl_cga).c_str());
			};
			if (uint64_t(t.dbg_cga) != rcga || uint64_t(t.dbg_cga2) != rcga2 || cpu_clocks == stop_at) {
				printf("%s at CPU clock %llu (%.3f ms)\n    ref %s\n    rtl %s\n",
				       cpu_clocks == stop_at ? "stop" : "first CGA difference", (unsigned long long)cpu_clocks, m.cycles / CLK_HZ * 1000, fmt_cga(rcga).c_str(),
				       fmt_cga(t.dbg_cga).c_str());
				printf("    ref %s\n    rtl %s\n", fmt_cga2(rcga2).c_str(), fmt_cga2(t.dbg_cga2).c_str());
				for (int r = 0; r < 18; r++)
					printf("%s%02x", r ? " " : "    ref regs ", cr.reg_[r]);
				printf("\n");
				for (int r = 0; r < 18; r++)
					printf("%s%02x", r ? " " : "    rtl regs ", unsigned(t.dbg_crtc[r / 4] >> (r % 4 * 8) & 0xff));
				printf("\n");
				print_history();
				diverged = true;
				diverged_at = cpu_clocks;
				break;
			}
			if (rtl != rf) {
				printf("first difference at CPU clock %llu (%.3f ms), CS:IP %04x:%04x\n",
				       (unsigned long long)cpu_clocks, m.cycles / CLK_HZ * 1000,
				       unsigned(ref->registers_[1]), unsigned(ref->getRealIP()));
				print_history();
				printf("    rtl clock %9llu  %s\n", (unsigned long long)cpu_clocks, fmt_packed(rtl).c_str());
				diverged = true;
				diverged_at = cpu_clocks;
				break;
			}
			cpu_clocks++;
			if (cpu_clocks % 1000000 == 0)
				printf("%llu CPU clocks in step, CS:IP %04x:%04x\n", (unsigned long long)cpu_clocks,
				       unsigned(ref->registers_[1]), unsigned(ref->getRealIP()));
		}
#endif
		if (t.aud_valid && !wav.empty()) {
			audio.push_back(int16_t(t.aud_l));
			audio.push_back(int16_t(t.aud_r));
		}

#ifdef VM_SAVABLE_SNAPSHOTS
		if (save_at >= 0 && mb == MB_IDLE && !t.blk_pending && m.cycles / CLK_HZ * 1000 >= save_at) {
			VerilatedSave os;
			os.open(save_file.c_str());
			save(os);
			os.close();
			printf("saved %s at %.3f ms\n", save_file.c_str(), m.cycles / CLK_HZ * 1000);
			save_at = -1;
		}
#endif

		// Disk mailbox, host side: one buffer word per cycle
		t.blk_we = 0;
		t.blk_ack = 0;
#ifdef TB_AT
		t.net_rx = net.waiting();
#endif
		switch (mb) {
		case MB_IDLE:
#ifdef TB_AT
			// A network event: a transmitted frame needs the buffer first
			if (t.blk_pending && t.blk_kind && pc::NetEvent::is_net(t.blk_ext)) {
				pc::NetEvent ev = pc::NetEvent::decode(t.blk_ext);
				mb_net = true;
				mb_err = false;
				mb_i = 0;
				if (ev.type == pc::NetEvent::Transmit && ev.length) {
					mb_dn = (ev.length + 3) / 4;
					t.blk_addr = 0;
					mb = MB_IDE_DRAIN;
				} else {
					net_n = net.handle(ev, ide_buf);
					mb_n = (net_n + 3) / 4;
					mb = mb_n ? MB_IDE_FILL : MB_ACK;
				}
				if (trace > 0 || iotrace > 0)
					printf("net: %s %u\n", ev.type == pc::NetEvent::Transmit ? "transmit" : "receive",
					       ev.type == pc::NetEvent::Transmit ? ev.length : net_n);
				break;
			}
			// An IDE event: data out needs the buffer first
			if (t.blk_pending && t.blk_kind) {
				mb_net = false;
				mb_dn = pc::IDE_BUF / 4;
				pc::IdeEvent ev = pc::IdeEvent::decode(t.blk_ext);
				mb_err = false;
				mb_i = 0;
				if (ev.type == pc::IdeEvent::Out) {
					t.blk_addr = 0;
					mb = MB_IDE_DRAIN;
				} else {
					ide_r = ide.handle(ev, ide_buf);
					mb_n = ide_r.phase == pc::IdeResponse::In ? (ide_r.bytes + 3) / 4 : 0;
					mb = mb_n ? MB_IDE_FILL : MB_ACK;
				}
				if (trace > 0 || iotrace > 0)
					printf("ide %u.%u: event %d command %02x\n", ev.chan, ev.drive, int(ev.type), ev.command);
				break;
			}
#endif
			// --disk-delay: each request waits a random 0..MAX us first,
			// as pc-run's polling on the board makes it wait
			if (t.blk_pending && disk_delay_us > 0) {
				if (!mb_delaying) {
					mb_delaying = true;
					mb_serve_at = m.cycles + uint64_t(double(disk_rng() % (disk_delay_us + 1)) * CLK_HZ / 1e6);
				}
				if (m.cycles < mb_serve_at)
					break;
				mb_delaying = false;
			}
			if (t.blk_pending) {
				mb_n = t.blk_count * 128;
				mb_lba = t.blk_lba;
				mb_buf.assign(mb_n, 0);
				mb_i = 0;
				mb_dev = t.blk_dev;
				mb_err = mb_dev > 3 || !disk[mb_dev] || t.blk_count < 1 || t.blk_count > 8 ||
					 mb_lba + t.blk_count > disk_sectors[mb_dev];
				if (mb_err) {
					mb = MB_ACK;
				} else if (t.blk_write) {
					t.blk_addr = 0;
					mb = MB_DRAIN;
				} else {
					fseek(disk[mb_dev], long(mb_lba) * 512, SEEK_SET);
					mb_err = fread(mb_buf.data(), 4, mb_n, disk[mb_dev]) != mb_n;
					mb = mb_err ? MB_ACK : MB_FILL;
				}
				if (trace > 0 || iotrace > 0)
					printf("disk %u: %s lba %u count %u%s\n", mb_dev,
					       t.blk_write ? "write" : "read", mb_lba, (unsigned)t.blk_count,
					       mb_err ? " ERROR" : "");
			}
			break;
		case MB_FILL:
			t.blk_we = 1;
			t.blk_addr = mb_i;
			t.blk_wdata = mb_buf[mb_i];
			if (++mb_i == mb_n)
				mb = MB_ACK;
			break;
		case MB_DRAIN:
			// h_rdata follows blk_addr by a cycle (word 0's was set on entry)
			mb_buf[mb_i] = t.blk_rdata;
			if (++mb_i == mb_n) {
				fseek(disk[mb_dev], long(mb_lba) * 512, SEEK_SET);
				mb_err = fwrite(mb_buf.data(), 4, mb_n, disk[mb_dev]) != mb_n;
				fflush(disk[mb_dev]);
				mb = MB_ACK;
			} else {
				t.blk_addr = mb_i;
			}
			break;
#ifdef TB_AT
		case MB_IDE_DRAIN:
			// h_rdata follows blk_addr by a cycle (word 0's was set on entry)
			{
				uint32_t v = t.blk_rdata;
				memcpy(&ide_buf[4 * mb_i], &v, 4);
			}
			if (++mb_i == mb_dn && mb_net) {
				if (trace > 0 || iotrace > 0) {
					printf("net: sent");
					for (unsigned k = 0; k < 16; k++)
						printf(" %02x", ide_buf[k]);
					printf("\n");
				}
				net_n = net.handle(pc::NetEvent::decode(t.blk_ext), ide_buf);
				mb_n = 0;
				mb = MB_ACK;
			} else if (mb_i == mb_dn) {
				ide_r = ide.handle(pc::IdeEvent::decode(t.blk_ext), ide_buf);
				if (trace > 0 || iotrace > 0)
					printf("ide out: %02x %02x %02x %02x %02x %02x -> phase %d bytes %u status %02x\n",
					       ide_buf[0], ide_buf[1], ide_buf[2], ide_buf[3], ide_buf[4], ide_buf[5],
					       int(ide_r.phase), ide_r.bytes, ide_r.status);
				mb_n = ide_r.phase == pc::IdeResponse::In ? (ide_r.bytes + 3) / 4 : 0;
				mb_i = 0;
				mb = mb_n ? MB_IDE_FILL : MB_ACK;
			} else {
				t.blk_addr = mb_i;
			}
			break;
		case MB_IDE_FILL: {
			uint32_t v;
			memcpy(&v, &ide_buf[4 * mb_i], 4);
			t.blk_we = 1;
			t.blk_addr = mb_i;
			t.blk_wdata = v;
			if (++mb_i == mb_n)
				mb = MB_ACK;
			break;
		}
#endif
		case MB_ACK:
#ifdef TB_AT
			if (t.blk_kind && mb_net) {
				t.blk_resp[0] = net_n;
				t.blk_resp[1] = 0;
				t.blk_resp[2] = 0;
			} else if (t.blk_kind) {
				uint32_t w[3];
				ide_r.encode(w);
				t.blk_resp[0] = w[0];
				t.blk_resp[1] = w[1];
				t.blk_resp[2] = w[2];
			}
#endif
			t.blk_ack = 1;
			t.blk_err = mb_err;
			mb = MB_WAIT;
			break;
		case MB_WAIT:
			if (!t.blk_pending)
				mb = MB_IDLE;
			break;
		}

		bool io = t.dbg_type == 1 || t.dbg_type == 2 || t.dbg_type == 0;
		const bool tracing = trace > 0 && (trace_at == 0 || m.cycles / CLK_HZ * 1000 >= trace_at);
		const bool iotracing = iotrace > 0 && (iotrace_at == 0 || m.cycles / CLK_HZ * 1000 >= iotrace_at);
		if (t.dbg_cyc && (tracing || (iotracing && io))) {
			static const char *types[] = { "INTA", "IOR ", "IOW ", "HALT", "CODE", "MEMR", "MEMW", "PASV" };
			printf("%10.3f us  %s %05x %02x", m.cycles / CLK_HZ * 1e6, types[t.dbg_type],
			       t.dbg_addr, t.dbg_data);
			// (the CGA's ports: the 6845's state too, from cgax's debug port)
			if (io && (t.dbg_addr & 0xffff0) == 0x3d0 && t.dbg_cga) {
				uint64_t v = t.dbg_cga, w = t.dbg_cga2;
				printf("  hs %d vs %d hde %d vde %d hcc %3d vlc %2d vcc %3d vtac %2d in_vta %d last_row %d last_line %d",
				       int(v >> 52 & 1), int(v >> 51 & 1), int(v >> 50 & 1), int(v >> 49 & 1),
				       int(v >> 32 & 255), int(v >> 24 & 255), int(v >> 16 & 255),
				       int(w >> 56 & 63), int(w >> 55 & 1), int(w >> 53 & 1), int(w >> 54 & 1));
			}
			printf("\n");
			if (tracing)
				trace--;
			else
				iotrace--;
		}

		// DMA handshake changes (not the refresh on channel 0)
		static uint8_t dma_d = 0;
		if (iotracing && t.dbg_dma != dma_d && (t.dbg_dma & 0x80 || dma_d & 0x80 || t.dbg_dma & 0x0e)) {
			printf("%10.3f us  DMA drq2 %d hrq %d hlda %d mw_n %d dack %x\n", m.cycles / CLK_HZ * 1e6,
			       t.dbg_dma >> 7 & 1, t.dbg_dma >> 6 & 1, t.dbg_dma >> 5 & 1,
			       t.dbg_dma >> 4 & 1, t.dbg_dma & 15);
		}
		dma_d = t.dbg_dma;

		// Port E9h: lines of text from test programs
		static std::string e9;
		if (t.e9_valid) {
			if (t.e9_data == '\n') {
				printf("%8.3f ms  e9: %s\n", m.cycles / CLK_HZ * 1000, e9.c_str());
				e9.clear();
			} else if (t.e9_data != '\r') {
				e9 += char(t.e9_data);
			}
		}

		if (t.post_code != post) {
			post = t.post_code;
			printf("%8.3f ms  POST %02x\n", m.cycles / CLK_HZ * 1000, post);
		}

		if (!keys_queued && m.cycles / CLK_HZ * 1000 >= keys_at) {
			for (char c : keys)
				for (uint8_t b : scancodes(c))
					kbd.push_back(b);
			keys_queued = true;
		}
		// The mouse: a packet every 40 ms
		static std::deque<uint8_t> mouse;
		double now_ms = m.cycles / CLK_HZ * 1000;
		if (mouse_at >= 0 && now_ms >= mouse_at + 40.0 * mouse_n) {
			bool left = mouse_n / 25 % 2;
			// back and forth (2 s each way), so the pointer stays in view
			const int dir = mouse_n / 50 % 2 ? -1 : 1, dx = 4 * dir, dy = 2 * dir;
			if (mouse_ps2) {
				// a PS/2 packet (+y up) and the wheel
				mouse.push_back(uint8_t(0x08 | 0x20 | left));
				mouse.push_back(uint8_t(dx));
				mouse.push_back(uint8_t(-dy));
				mouse.push_back(uint8_t(mouse_n % 8 == 0 ? 1 : 0));
			} else {
				mouse.push_back(uint8_t(0x40 | left << 5 | (dy >> 6 & 3) << 2 | (dx >> 6 & 3)));
				mouse.push_back(dx & 0x3f);
				mouse.push_back(dy & 0x3f);
			}
			mouse_n++;
		}
#ifdef TB_AT
		t.mouse_ps2 = mouse_ps2;
#endif
		t.mouse_valid = !mouse.empty();
		t.mouse_data = mouse.empty() ? 0 : mouse.front();
		if (t.mouse_ready && !mouse.empty())
			mouse.pop_front();

		t.kbd_valid = !kbd.empty();
		t.kbd_data = kbd.empty() ? 0 : kbd.front();
		if (t.kbd_ready && !kbd.empty())
			kbd.pop_front();

		if (t.vid_ce) {
			bool hs = t.vid_hs, vs = t.vid_vs;
			if (vs && !vs_d) {
				if (!frames.empty() && nframes % every == 0) {
					char name[64];
					snprintf(name, sizeof(name), "/frame%05d.ppm", nframes);
					write_ppm(frames + name, frame, FW, FH);
				}
				nframes++;
				fy = 0;
			}
			if (hs && !hs_d) {
				fx = 0;
				fy++;
			}
			if (fx < FW && fy < FH) {
				uint8_t *p = &frame[(fy * FW + fx) * 3];
				uint32_t c = t.vid_blank ? 0 : t.vid_rgb;
				p[0] = c >> 16;
				p[1] = c >> 8;
				p[2] = c;
			}
			fx++;
			hs_d = hs;
			vs_d = vs;
		}
	}
	printf("%.0f ms, %u frames, POST %02x\n", m.cycles / CLK_HZ * 1000, nframes, post);
#ifdef XTCE_LOCKSTEP
	if (replay) {
		// A forked copy: the exit handlers would wait for threads it lacks
		fflush(stdout);
		_exit(0);
	}
	if (diverged && !ckpts.empty()) {
		// The latest snapshot far enough back for the long history
		auto c = ckpts.begin();
		for (auto i = ckpts.begin(); i != ckpts.end(); ++i)
			if (i->clock + replay_history <= diverged_at)
				c = i;
		fflush(stdout);
		if (write(c->fd, "r", 1) != 1)
			perror("checkpoint");
	}
	for (const auto &c : ckpts)
		quit_checkpoint(c);
#endif
	if (!frames.empty())
		write_ppm(frames + "/last.ppm", frame, FW, FH);
	if (!wav.empty()) {
		// 48 kHz 16-bit stereo WAV
		FILE *f = fopen(wav.c_str(), "wb");
		if (f) {
			uint32_t data = audio.size() * 2, v32;
			uint16_t v16;
			fwrite("RIFF", 1, 4, f);
			v32 = 36 + data; fwrite(&v32, 4, 1, f);
			fwrite("WAVEfmt ", 1, 8, f);
			v32 = 16; fwrite(&v32, 4, 1, f);
			v16 = 1; fwrite(&v16, 2, 1, f);
			v16 = 2; fwrite(&v16, 2, 1, f);
			v32 = 48000; fwrite(&v32, 4, 1, f);
			v32 = 48000 * 4; fwrite(&v32, 4, 1, f);
			v16 = 4; fwrite(&v16, 2, 1, f);
			v16 = 16; fwrite(&v16, 2, 1, f);
			fwrite("data", 1, 4, f);
			fwrite(&data, 4, 1, f);
			fwrite(audio.data(), 2, audio.size(), f);
			fclose(f);
			printf("%s: %zu samples\n", wav.c_str(), audio.size() / 2);
		}
	}
	return 0;
}
