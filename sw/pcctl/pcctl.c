// pcctl: controls the KR260 PC platform shell through its UIO device
// (sw/kmod/pcshell.c).
//
//   pcctl status             registers and measured signal
//   pcctl start              frame buffer base, capture + scanout on
//   pcctl stop               all DMA off
//   pcctl mode <name>        test card on (debug), timing: cga mda vga400 vga480
//   pcctl mode off           test card off
//   pcctl dump <file.ppm>    last captured frame
//   pcctl peek <off>         read a register
//   pcctl poke <off> <val>   write a register

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

enum {
	REG_ID = 0x000, REG_VERSION = 0x004, REG_CTRL = 0x008, REG_STATUS = 0x00c,
	REG_FB_LO = 0x010, REG_FB_HI = 0x014,
	REG_CAP_SIZE = 0x020, REG_CAP_TOTAL = 0x024, REG_CAP_ORIGIN = 0x028,
	REG_CAP_LINE = 0x02c, REG_CAP_FRAME = 0x030, REG_CAP_FRAMES = 0x034,
	REG_CAP_OVERRUNS = 0x038,
	REG_OUT_H = 0x040, REG_OUT_V = 0x044, REG_OUT_FRAMES = 0x048,
	REG_OUT_UNDERRUNS = 0x04c,
	REG_TC_DOT = 0x060, REG_TC_H0 = 0x064, REG_TC_H1 = 0x068, REG_TC_H2 = 0x06c,
	REG_TC_V0 = 0x070, REG_TC_V1 = 0x074, REG_TC_V2 = 0x078, REG_TC_MISC = 0x07c,
	REG_VID_AXI = 0x10c,	/* the frame buffer port's handshakes (debug) */
};

#define SHELL_ID	0x50435348
#define CLK_HZ		100000000.0
#define STRIDE		8192
#define BUF_BYTES	(STRIDE * 1024)

static volatile uint32_t *regs;
static uint8_t *buf;
static uint64_t regs_size, buf_phys, buf_size;

static uint32_t rd(uint32_t off) { return regs[off / 4]; }
static void wr(uint32_t off, uint32_t v) { regs[off / 4] = v; }

static int read_sysfs_u64(const char *path, uint64_t *v)
{
	FILE *f = fopen(path, "r");
	if (!f)
		return -1;
	int ok = fscanf(f, "%lli", (long long *)v) == 1;
	fclose(f);
	return ok ? 0 : -1;
}

// Finds the pcshell UIO device and maps its registers and buffer
static int open_shell(void)
{
	DIR *d = opendir("/sys/class/uio");
	struct dirent *e;
	char path[512], name[64];
	int found = -1;

	if (!d) {
		perror("/sys/class/uio");
		return -1;
	}
	while ((e = readdir(d))) {
		if (strncmp(e->d_name, "uio", 3))
			continue;
		snprintf(path, sizeof(path), "/sys/class/uio/%s/name", e->d_name);
		FILE *f = fopen(path, "r");
		if (!f)
			continue;
		if (fgets(name, sizeof(name), f) && !strncmp(name, "pcshell", 7))
			found = atoi(e->d_name + 3);
		fclose(f);
		if (found >= 0)
			break;
	}
	closedir(d);
	if (found < 0) {
		fprintf(stderr, "pcshell UIO device not found (bitstream or driver not loaded?)\n");
		return -1;
	}

	snprintf(path, sizeof(path), "/sys/class/uio/uio%d/maps/map0/size", found);
	if (read_sysfs_u64(path, &regs_size))
		return -1;
	snprintf(path, sizeof(path), "/sys/class/uio/uio%d/maps/map1/addr", found);
	if (read_sysfs_u64(path, &buf_phys))
		return -1;
	snprintf(path, sizeof(path), "/sys/class/uio/uio%d/maps/map1/size", found);
	if (read_sysfs_u64(path, &buf_size))
		return -1;

	snprintf(path, sizeof(path), "/dev/uio%d", found);
	int fd = open(path, O_RDWR | O_SYNC);
	if (fd < 0) {
		perror(path);
		return -1;
	}
	long page = sysconf(_SC_PAGESIZE);
	regs = mmap(NULL, regs_size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	buf = mmap(NULL, buf_size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, page);
	close(fd);
	if (regs == MAP_FAILED || buf == MAP_FAILED) {
		perror("mmap");
		return -1;
	}
	if (rd(REG_ID) != SHELL_ID) {
		fprintf(stderr, "unexpected shell ID %08x\n", rd(REG_ID));
		return -1;
	}
	return 0;
}

static void status(void)
{
	uint32_t st = rd(REG_STATUS), size = rd(REG_CAP_SIZE), total = rd(REG_CAP_TOTAL);
	uint32_t org = rd(REG_CAP_ORIGIN), line = rd(REG_CAP_LINE), frame = rd(REG_CAP_FRAME);
	uint32_t oh = rd(REG_OUT_H), ov = rd(REG_OUT_V);

	printf("shell v%u  ctrl %#x (capture %s, scanout %s, test card %s)\n",
	       rd(REG_VERSION), rd(REG_CTRL), rd(REG_CTRL) & 1 ? "on" : "off",
	       rd(REG_CTRL) & 2 ? "on" : "off", rd(REG_CTRL) & 4 ? "on" : "off");
	printf("buffer %#llx, %llu MiB; frame buffer base %#llx\n",
	       (unsigned long long)buf_phys, (unsigned long long)(buf_size >> 20),
	       (unsigned long long)rd(REG_FB_LO) | (unsigned long long)rd(REG_FB_HI) << 32);
	if (!(st & 1)) {
		printf("signal: none\n");
	} else {
		printf("signal: %u x %u visible of %u x %u, origin %u,%u, last buffer %u\n",
		       size & 0xfff, size >> 16 & 0x7ff, total & 0xfff, total >> 16 & 0x7ff,
		       org & 0xfff, org >> 16 & 0x7ff, st >> 4 & 3);
		printf("        %.3f kHz %chsync, %.3f Hz %cvsync\n",
		       line ? CLK_HZ / line / 1000 : 0.0, st & 2 ? '-' : '+',
		       frame ? CLK_HZ / frame : 0.0, st & 4 ? '-' : '+');
	}
	printf("frames captured %u, lines dropped %u; output frames %u, fetches dropped %u\n",
	       rd(REG_CAP_FRAMES), rd(REG_CAP_OVERRUNS), rd(REG_OUT_FRAMES),
	       rd(REG_OUT_UNDERRUNS));
	printf("output window %u,%u %u x %u\n", oh & 0xfff, ov & 0x7ff, oh >> 16 & 0xfff,
	       ov >> 16 & 0x7ff);
	/* What the frame buffer port waits on now: a capture or scanout stuck
	 * shows the same handshake every time (bitstreams before this
	 * register read 0) */
	uint32_t a = rd(REG_VID_AXI);
	printf("frame buffer port: aw %c%c w %c%c b %c%c ar %c%c r %c%c (valid/ready)\n",
	       a & 0x200 ? 'V' : '-', a & 0x100 ? 'R' : '-', a & 0x80 ? 'V' : '-',
	       a & 0x40 ? 'R' : '-', a & 0x20 ? 'V' : '-', a & 0x10 ? 'R' : '-',
	       a & 0x08 ? 'V' : '-', a & 0x04 ? 'R' : '-', a & 0x02 ? 'V' : '-',
	       a & 0x01 ? 'R' : '-');
}

struct mode {
	const char *name;
	double dot_mhz;
	unsigned h_total, h_active, h_blank_start, h_blank_end, h_sync_start, h_sync_end;
	unsigned v_total, v_active, v_blank_start, v_blank_end, v_sync_start, v_sync_end;
	int hs_neg, vs_neg;
	uint32_t border;
};

// Test card timings. Horizontal and vertical positions count from the
// first active pixel/line; the border is everything outside the active area
// and the blanking.
static const struct mode modes[] = {
	// IBM CGA 80 columns (also the reset default)
	{ "cga", 14.31818, 912, 640, 696, 856, 720, 784,
	  262, 200, 224, 238, 224, 227, 0, 0, 0x0000aa },
	// IBM MDA: 720 x 350, 18.4 kHz, 50 Hz
	{ "mda", 16.257, 882, 720, 729, 873, 738, 873,
	  370, 350, 352, 370, 354, 370, 0, 1, 0x000000 },
	// VGA text: 720 x 400, 31.5 kHz, 70 Hz
	{ "vga400", 28.322, 900, 720, 729, 891, 738, 846,
	  449, 400, 407, 442, 412, 414, 1, 0, 0x00aa00 },
	// VGA graphics: 640 x 480, 31.5 kHz, 60 Hz
	{ "vga480", 25.175, 800, 640, 648, 792, 656, 752,
	  525, 480, 488, 517, 490, 492, 1, 1, 0xaa0000 },
};

static int set_mode(const char *name)
{
	if (!strcmp(name, "off")) {
		wr(REG_CTRL, rd(REG_CTRL) & ~4u);
		return 0;
	}
	for (size_t i = 0; i < sizeof(modes) / sizeof(modes[0]); i++) {
		const struct mode *m = &modes[i];
		if (strcmp(m->name, name))
			continue;
		uint32_t ctrl = rd(REG_CTRL);
		wr(REG_CTRL, ctrl & ~4u);       // restart the test card
		wr(REG_TC_DOT, (uint32_t)(m->dot_mhz * 1e6 / CLK_HZ * 4294967296.0 + 0.5));
		wr(REG_TC_H0, m->h_total | m->h_active << 16);
		wr(REG_TC_H1, m->h_blank_start | m->h_blank_end << 16);
		wr(REG_TC_H2, m->h_sync_start | m->h_sync_end << 16);
		wr(REG_TC_V0, m->v_total | m->v_active << 16);
		wr(REG_TC_V1, m->v_blank_start | m->v_blank_end << 16);
		wr(REG_TC_V2, m->v_sync_start | m->v_sync_end << 16);
		wr(REG_TC_MISC, m->hs_neg | m->vs_neg << 1 | m->border << 8);
		wr(REG_CTRL, ctrl | 4u);
		return 0;
	}
	fprintf(stderr, "unknown mode %s\n", name);
	return 1;
}

static int dump(const char *file)
{
	uint32_t st = rd(REG_STATUS), size = rd(REG_CAP_SIZE);
	unsigned w = size & 0xfff, h = size >> 16 & 0x7ff, b = st >> 4 & 3;

	if (!(st & 1) || !w || !h) {
		fprintf(stderr, "no captured frame\n");
		return 1;
	}
	if ((uint64_t)(b + 1) * BUF_BYTES > buf_size) {
		fprintf(stderr, "buffer %u outside the mapping\n", b);
		return 1;
	}
	/* A copy with the capture paused: reading 2 MB here takes longer than
	 * the capture takes to reuse the buffer, and a moving picture's dump
	 * would mix frames (the scanout keeps showing the frame it has) */
	uint8_t *copy = malloc((size_t)h * STRIDE);
	if (!copy) {
		perror("malloc");
		return 1;
	}
	uint32_t ctrl = rd(REG_CTRL);
	wr(REG_CTRL, ctrl & ~1u);
	usleep(30000);                  /* the line in flight written */
	/* (aligned 64-bit reads: the mapping is device memory) */
	const volatile uint64_t *src = (const volatile uint64_t *)(buf + (size_t)b * BUF_BYTES);
	uint64_t *dst = (uint64_t *)copy;
	for (size_t i = 0; i < (size_t)h * STRIDE / 8; i++)
		dst[i] = src[i];
	wr(REG_CTRL, ctrl);
	FILE *f = fopen(file, "wb");
	if (!f) {
		perror(file);
		free(copy);
		return 1;
	}
	fprintf(f, "P6\n%u %u\n255\n", w, h);
	for (unsigned y = 0; y < h; y++) {
		const uint8_t *p = copy + (size_t)y * STRIDE;
		for (unsigned x = 0; x < w; x++, p += 4) {
			uint8_t rgb[3] = { p[2], p[1], p[0] };
			fwrite(rgb, 1, 3, f);
		}
	}
	fclose(f);
	free(copy);
	printf("%s: %u x %u from buffer %u\n", file, w, h, b);
	return 0;
}

static void usage(void)
{
	fprintf(stderr,
		"usage: pcctl status | start | stop | mode <cga|mda|vga400|vga480|off>\n"
		"             | dump <file.ppm> | peek <off> | poke <off> <val>\n");
}

int main(int argc, char **argv)
{
	if (argc < 2) {
		usage();
		return 2;
	}
	if (open_shell())
		return 1;

	const char *cmd = argv[1];
	if (!strcmp(cmd, "status")) {
		status();
	} else if (!strcmp(cmd, "start")) {
		if (buf_size < 3ull * BUF_BYTES) {
			fprintf(stderr, "buffer too small for three frame buffers\n");
			return 1;
		}
		wr(REG_CTRL, 0);
		wr(REG_FB_LO, (uint32_t)buf_phys);
		wr(REG_FB_HI, (uint32_t)(buf_phys >> 32));
		wr(REG_CTRL, 3);
	} else if (!strcmp(cmd, "stop")) {
		wr(REG_CTRL, 0);
	} else if (!strcmp(cmd, "mode") && argc == 3) {
		return set_mode(argv[2]);
	} else if (!strcmp(cmd, "dump") && argc == 3) {
		return dump(argv[2]);
	} else if (!strcmp(cmd, "peek") && argc == 3) {
		printf("%#010x\n", rd(strtoul(argv[2], NULL, 0) & (regs_size - 4)));
	} else if (!strcmp(cmd, "poke") && argc == 4) {
		wr(strtoul(argv[2], NULL, 0) & (regs_size - 4), strtoul(argv[3], NULL, 0));
	} else {
		usage();
		return 2;
	}
	return 0;
}
