// Verilator harness for the platform shell (tb_shell.sv): runs a raster
// through capture, DDR (a C++ AXI memory model) and scanout, and writes the
// DisplayPort output frames and the captured frame buffers as PPM images.
//
//   obj/Vtb_shell tc|ext [frames] [outdir]      (see sim/Makefile)
//
// tc:  the shell's own test card (CGA timing, 100 MHz clock domain)
// ext: the machine raster input, from a test card in a 57.27 MHz domain
//      (VGA 640x480 timing), through the clock domain crossing
// ilace: the same, interlaced: fields of that timing, the one ending field 0
//      with its vsync half a line late; the capture weaves them (994 lines)

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>

#include "Vtb_shell.h"
#include "verilated.h"

namespace {

constexpr uint64_t CLK_HALF_PS = 5000;  // 100 MHz
constexpr uint64_t VID_HALF_PS = 3367;  // 148.5 MHz
constexpr uint64_t M_HALF_PS = 8730;    // 57.27 MHz

constexpr uint64_t FB_BASE = 0x60000000;
constexpr int STRIDE = 8192;
constexpr int BUF_BYTES = STRIDE * 1024;
constexpr int NBUF = 4;

// Register offsets (core/rtl/shell_regs.sv)
enum : uint32_t {
	REG_ID = 0x000, REG_CTRL = 0x008, REG_STATUS = 0x00c,
	REG_FB_LO = 0x010, REG_FB_HI = 0x014,
	REG_CAP_SIZE = 0x020, REG_CAP_TOTAL = 0x024, REG_CAP_ORIGIN = 0x028,
	REG_CAP_LINE = 0x02c, REG_CAP_FRAME = 0x030, REG_CAP_FRAMES = 0x034,
	REG_CAP_OVERRUNS = 0x038, REG_OUT_FRAMES = 0x048, REG_OUT_UNDERRUNS = 0x04c,
	REG_IN0 = 0x080, REG_OUT0 = 0x088, REG_CHAN_STATUS = 0x090,
	REG_BLK_REQ = 0x0a0, REG_BLK_LBA = 0x0a4, REG_BLK_DONE = 0x0a8, REG_BLK_BUF = 0x1000,
	REG_IRQ_ENABLE = 0x104,
};

struct Burst {
	uint64_t addr;
	int beats;
	uint64_t ready;  // reads: cycle the data may start
};

class Harness {
public:
	Harness(const std::string &outdir) : outdir_(outdir), mem_(BUF_BYTES * NBUF)
	{
		top_.clk = 0;
		top_.dp_ref_clk = 0;
		top_.m_clk = 0;
		top_.m_ilace = 0;
		top_.resetn = 0;
		top_.eval();
	}

	// Advances to the next clock edge (either clock)
	void step()
	{
		uint64_t t_clk = next_clk_, t_vid = next_vid_, t_m = next_m_;
		if (t_m < t_clk && t_m < t_vid) {
			now_ = t_m;
			next_m_ += M_HALF_PS;
			top_.m_clk = !top_.m_clk;
			top_.eval();
		} else if (t_clk <= t_vid) {
			now_ = t_clk;
			next_clk_ += CLK_HALF_PS;
			if (!top_.clk) {
				clk_rising();
			} else {
				top_.clk = 0;
				top_.eval();
			}
		} else {
			now_ = t_vid;
			next_vid_ += VID_HALF_PS;
			top_.dp_ref_clk = !top_.dp_ref_clk;
			if (top_.dp_ref_clk)
				vid_sample();
			top_.eval();
		}
	}

	void clocks(int n)
	{
		uint64_t target = cycle_ + n;
		while (cycle_ < target)
			step();
	}

	void interlace(bool on) { top_.m_ilace = on; }

	void reset()
	{
		top_.resetn = 0;
		clocks(20);
		top_.resetn = 1;
		clocks(5);
	}

	void write(uint32_t addr, uint32_t data)
	{
		top_.s_axi_awaddr = addr;
		top_.s_axi_wdata = data;
		top_.s_axi_awvalid = 1;
		top_.s_axi_wvalid = 1;
		top_.s_axi_bready = 1;
		top_.eval();
		while (!(top_.s_axi_awready && top_.s_axi_wready))
			clocks(1);
		clocks(1);
		top_.s_axi_awvalid = 0;
		top_.s_axi_wvalid = 0;
		top_.eval();
		while (!top_.s_axi_bvalid)
			clocks(1);
		clocks(1);
		top_.s_axi_bready = 0;
		top_.eval();
	}

	uint32_t read(uint32_t addr)
	{
		top_.s_axi_araddr = addr;
		top_.s_axi_arvalid = 1;
		top_.s_axi_rready = 1;
		top_.eval();
		while (!top_.s_axi_arready)
			clocks(1);
		clocks(1);
		top_.s_axi_arvalid = 0;
		top_.eval();
		while (!top_.s_axi_rvalid)
			clocks(1);
		uint32_t v = top_.s_axi_rdata;
		clocks(1);
		top_.s_axi_rready = 0;
		top_.eval();
		return v;
	}

	int out_frames() const { return out_frames_; }
	bool blk_pass() const { return top_.blk_pass; }
	bool blk_fail() const { return top_.blk_fail; }
	unsigned cd_got() const { return top_.cd_got; }
	unsigned cd_bad() const { return top_.cd_bad; }
	bool irq() const { return top_.irq; }
	uint64_t now_ps() const { return now_; }

	void dump_fb(int buf, int w, int h)
	{
		std::vector<uint8_t> rgb(size_t(w) * h * 3);
		for (int y = 0; y < h; y++)
			for (int x = 0; x < w; x++) {
				const uint8_t *p = &mem_[size_t(buf) * BUF_BYTES + size_t(y) * STRIDE + x * 4];
				uint8_t *q = &rgb[(size_t(y) * w + x) * 3];
				q[0] = p[2];
				q[1] = p[1];
				q[2] = p[0];
			}
		write_ppm(outdir_ + "/fb" + std::to_string(buf) + ".ppm", w, h, rgb);
	}

	int mem_errors = 0;

private:
	// --- AXI memory model, sampled at the clk rising edge ---

	void clk_rising()
	{
		// Handshakes happen on this edge with the values driven before it
		bool aw = top_.m_axi_awvalid && top_.m_axi_awready;
		bool w = top_.m_axi_wvalid && top_.m_axi_wready;
		bool b = top_.m_axi_bvalid && top_.m_axi_bready;
		bool ar = top_.m_axi_arvalid && top_.m_axi_arready;
		bool r = top_.m_axi_rvalid && top_.m_axi_rready;

		if (aw)
			wq_.push_back({top_.m_axi_awaddr, top_.m_axi_awlen + 1, 0});
		if (w) {
			if (wq_.empty()) {
				fprintf(stderr, "W beat without AW\n");
				mem_errors++;
			} else {
				Burst &bu = wq_.front();
				store(bu.addr, top_.m_axi_wdata.data());
				bu.addr += 16;
				bool last = --bu.beats == 0;
				if (last != bool(top_.m_axi_wlast)) {
					fprintf(stderr, "WLAST mismatch\n");
					mem_errors++;
				}
				if (last) {
					wq_.pop_front();
					bq_.push_back(cycle_ + 20);
				}
			}
		}
		if (b)
			bq_.pop_front();
		if (ar)
			rq_.push_back({top_.m_axi_araddr, top_.m_axi_arlen + 1, cycle_ + 40});
		if (r) {
			Burst &bu = rq_.front();
			bu.addr += 16;
			if (--bu.beats == 0)
				rq_.pop_front();
		}

		top_.clk = 1;
		top_.eval();
		cycle_++;

		// New outputs of the memory, valid until the next edge
		top_.m_axi_awready = 1;
		top_.m_axi_wready = (cycle_ % 7) != 0;      // some backpressure
		top_.m_axi_arready = (cycle_ % 5) != 0;
		top_.m_axi_bvalid = !bq_.empty() && bq_.front() <= cycle_;
		if (!rq_.empty() && rq_.front().ready <= cycle_ && (cycle_ % 9) != 0) {
			top_.m_axi_rvalid = 1;
			load(rq_.front().addr, top_.m_axi_rdata.data());
			top_.m_axi_rlast = rq_.front().beats == 1;
		} else {
			top_.m_axi_rvalid = 0;
		}
		top_.eval();
	}

	uint8_t *at(uint64_t addr)
	{
		if (addr < FB_BASE || addr + 16 > FB_BASE + mem_.size()) {
			fprintf(stderr, "access outside the frame buffer: %#llx\n",
				(unsigned long long)addr);
			mem_errors++;
			return nullptr;
		}
		return &mem_[addr - FB_BASE];
	}

	void store(uint64_t addr, const uint32_t *words)
	{
		if (uint8_t *p = at(addr))
			memcpy(p, words, 16);
	}

	void load(uint64_t addr, uint32_t *words)
	{
		if (uint8_t *p = at(addr))
			memcpy(words, p, 16);
		else
			memset(words, 0, 16);
	}

	// --- DisplayPort output ---

	void vid_sample()
	{
		// Outputs as registered by the previous edge
		bool vs = top_.vid_vs, de = top_.vid_de;
		if (vs && !vid_vs_d_) {
			if (vid_y_ > 0) {
				write_ppm(outdir_ + "/out" + std::to_string(out_frames_) + ".ppm",
					  1920, 1080, frame_);
				out_frames_++;
			}
			vid_y_ = 0;
		}
		if (de) {
			if (vid_x_ < 1920 && vid_y_ < 1080) {
				uint64_t p = top_.vid_pixel;
				uint8_t *q = &frame_[(size_t(vid_y_) * 1920 + vid_x_) * 3];
				q[0] = p >> 28;
				q[1] = p >> 16;
				q[2] = p >> 4;
			}
			vid_x_++;
		} else if (vid_de_d_) {
			vid_x_ = 0;
			vid_y_++;
		}
		vid_vs_d_ = vs;
		vid_de_d_ = de;
	}

	static void write_ppm(const std::string &path, int w, int h, const std::vector<uint8_t> &rgb)
	{
		FILE *f = fopen(path.c_str(), "wb");
		if (!f) {
			perror(path.c_str());
			return;
		}
		fprintf(f, "P6\n%d %d\n255\n", w, h);
		fwrite(rgb.data(), 1, size_t(w) * h * 3, f);
		fclose(f);
	}

	Vtb_shell top_;
	std::string outdir_;
	uint64_t now_ = 0, next_clk_ = CLK_HALF_PS, next_vid_ = VID_HALF_PS, next_m_ = M_HALF_PS;
	uint64_t cycle_ = 0;

	std::vector<uint8_t> mem_;
	std::deque<Burst> wq_, rq_;
	std::deque<uint64_t> bq_;

	std::vector<uint8_t> frame_ = std::vector<uint8_t>(1920 * 1080 * 3);
	int vid_x_ = 0, vid_y_ = 0, out_frames_ = 0;
	bool vid_vs_d_ = false, vid_de_d_ = false;
};

int check(const char *what, uint32_t got, uint32_t want)
{
	bool ok = got == want;
	printf("%-14s %#010x %s\n", what, got, ok ? "ok" : "MISMATCH");
	return ok ? 0 : 1;
}

// Disk mailbox: serves blk_tester's requests (tb_shell.sv) from a RAM disk,
// the way pc-run serves image files
int test_disk(Harness &h)
{
	std::vector<uint8_t> disk(512 * 256);
	int requests = 0, bad = 0;
	// The interrupt for disk requests (IRQ_ENABLE [0])
	h.write(REG_IRQ_ENABLE, 1);
	for (int i = 0; i < 200000 && !h.blk_pass() && !h.blk_fail(); i++) {
		uint32_t req = h.read(REG_BLK_REQ);
		if (!(req & 1))
			continue;
		if (!h.irq())
			bad++;
		bool write = req & 2;
		unsigned dev = req >> 2 & 3, count = req >> 4 & 15;
		uint32_t lba = h.read(REG_BLK_LBA);
		printf("disk: dev %u %s lba %u count %u\n", dev, write ? "write" : "read", lba, count);
		if (dev != 1 || count < 1 || count > 8 || (lba + count) * 512 > disk.size()) {
			h.write(REG_BLK_DONE, 1);
			bad++;
			continue;
		}
		for (unsigned w = 0; w < count * 128; w++) {
			uint8_t *p = &disk[lba * 512 + w * 4];
			if (write) {
				uint32_t v = h.read(REG_BLK_BUF + 4 * w);
				memcpy(p, &v, 4);
			} else {
				uint32_t v;
				memcpy(&v, p, 4);
				h.write(REG_BLK_BUF + 4 * w, v);
			}
		}
		h.write(REG_BLK_DONE, 0);
		requests++;
	}
	// The written pattern, as blk_tester generates it
	for (int n = 0; n < 1024; n++)
		bad += disk[100 * 512 + n] != uint8_t(n * 7 + n / 251);
	printf("disk: %d requests, tester %s, %d errors\n", requests,
	       h.blk_pass() ? "passed" : h.blk_fail() ? "FAILED" : "timed out", bad);
	return !h.blk_pass() || bad || requests != 3;
}

// Byte channels, looped back in the machine domain (tb_shell.sv): sends more
// bytes than one FIFO holds, waiting for room, and checks what comes back
int test_channels(Harness &h)
{
	int fail = check("CHAN_STATUS", h.read(REG_CHAN_STATUS), 0x1010);
	for (int ch = 0; ch < 2; ch++) {
		const int n = 40;
		int sent = 0, got = 0, bad = 0;
		for (int i = 0; i < 100000 && got < n; i++) {
			uint32_t free = h.read(REG_CHAN_STATUS) >> (8 * ch) & 0xff;
			if (sent < n && free > 0)
				h.write(REG_IN0 + 4 * ch, uint8_t(sent++ * 7));
			uint32_t v = h.read(REG_OUT0 + 4 * ch);
			if (v & 0x100) {
				uint8_t want = ch ? uint8_t(~(got * 7)) : uint8_t(got * 7 + 1);
				bad += (v & 0xff) != want;
				got++;
			}
		}
		printf("channel %d: sent %d, got %d, %d wrong\n", ch, sent, got, bad);
		fail += got != n || bad;
	}
	return fail;
}

// CD audio (CD_PCM, CD_STATUS): more samples than the FIFO holds, written
// while there is room, all taken in order on the machine side (tb_shell.sv)
int test_cd_audio(Harness &h)
{
	int fail = check("CD_STATUS", h.read(0x114), 1024);
	const unsigned n = 3000;
	unsigned sent = 0;
	for (int i = 0; i < 400000 && h.cd_got() < n; i++) {
		unsigned room = h.read(0x114) & 0xfff;
		for (unsigned k = 0; k < room && sent < n; k++, sent++)
			h.write(0x110, (sent & 0xffff) << 16 | (~sent & 0xffff));
	}
	printf("CD audio: sent %u, taken %u, %u wrong\n", sent, h.cd_got(), h.cd_bad());
	return fail + (h.cd_got() != n || h.cd_bad() != 0);
}

}  // namespace

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	bool ilace = argc > 1 && !strcmp(argv[1], "ilace");
	bool ext = ilace || (argc > 1 && !strcmp(argv[1], "ext"));
	int frames = argc > 2 ? atoi(argv[2]) : 4;
	std::string outdir = argc > 3 ? argv[3] : ".";

	Harness h(outdir);
	h.interlace(ilace);
	h.reset();

	int fail = check("ID", h.read(REG_ID), 0x50435348);
	h.write(REG_FB_LO, FB_BASE & 0xffffffff);
	h.write(REG_FB_HI, FB_BASE >> 32);
	fail += test_channels(h);
	fail += test_cd_audio(h);
	fail += test_disk(h);
	h.write(REG_CTRL, ext ? 3 : 7);  // capture, scanout (, test card)

	while (h.out_frames() < frames)
		h.clocks(10000);

	uint32_t size = h.read(REG_CAP_SIZE);
	uint32_t status = h.read(REG_STATUS);
	int w = size & 0xfff, ht = (size >> 16) & 0x7ff;
	printf("time %.1f ms, %d output frames\n", h.now_ps() / 1e9, h.out_frames());
	printf("status %#x  size %dx%d  total %#x  origin %#x\n", status, w, ht,
	       h.read(REG_CAP_TOTAL), h.read(REG_CAP_ORIGIN));
	printf("line %u clk  frame %u clk  frames %u  overruns %u  out frames %u  underruns %u\n",
	       h.read(REG_CAP_LINE), h.read(REG_CAP_FRAME), h.read(REG_CAP_FRAMES),
	       h.read(REG_CAP_OVERRUNS), h.read(REG_OUT_FRAMES), h.read(REG_OUT_UNDERRUNS));

	// Lines run from hsync to hsync, so the first visible line is the one
	// whose hsync precedes the first unblanked pixel.
	if (ext) {
		// VGA 640x480 plus an 8-pixel border: 656 x 497 visible (the last
		// line holds only the left border of active line 487, which follows
		// its hsync), 800 x 525 total, active-low syncs
		// (interlaced: the woven frame, twice the lines)
		fail += check("CAP_SIZE", size, ((ilace ? 994u : 497u) << 16) | 656);
		fail += check("CAP_TOTAL", h.read(REG_CAP_TOTAL), (525u << 16) | 800);
		fail += check("CAP_ORIGIN", h.read(REG_CAP_ORIGIN), (26u << 16) | 136);
		fail += check("STATUS", status & 0xf, 0x7);  // signal, -hsync, -vsync, no overflow
	} else {
		// CGA: 752 x 248 visible (640 x 200 plus border), 912 x 262 total
		fail += check("CAP_SIZE", size, (248u << 16) | 752);
		fail += check("CAP_TOTAL", h.read(REG_CAP_TOTAL), (262u << 16) | 912);
		fail += check("CAP_ORIGIN", h.read(REG_CAP_ORIGIN), (13u << 16) | 136);
		fail += check("STATUS", status & 0xf, 0x1);
	}
	fail += check("CAP_OVERRUNS", h.read(REG_CAP_OVERRUNS), 0);
	fail += check("OUT_UNDERRUNS", h.read(REG_OUT_UNDERRUNS), 0);
	if (ext) {
		// The crossing's frame checksums: compared, none differing (the
		// first may be partial)
		uint32_t checked = h.read(0x054), bad = h.read(0x058);
		printf("raster frames checked %u, differing %u\n", checked, bad);
		fail += checked < 2 || bad > 1;
	}
	fail += h.mem_errors != 0;

	for (int b = 0; b < NBUF; b++)
		h.dump_fb(b, w ? w : 1, ht ? ht : 1);

	printf("%s\n", fail ? "FAIL" : "PASS");
	return fail ? 1 : 0;
}
