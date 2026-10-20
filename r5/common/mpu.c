#include <stdint.h>

/* DRACR attributes */
#define AP_FULL		(3u << 8)
#define XN		(1u << 12)
#define NORMAL_NC	((1u << 3) | (1u << 2))	/* TEX=001 C=0 B=0, shareable */
#define DEVICE		(1u << 0)		/* TEX=000 C=0 B=1, shareable */

/* DRSR size field: region size is 2^(n+1) bytes */
#define SIZE_256K	(17u << 1)
#define SIZE_1G		(29u << 1)
#define SIZE_2G		(30u << 1)
#define ENABLE		1u

static void mpu_region(uint32_t n, uint32_t base, uint32_t size, uint32_t attr)
{
	__asm__ volatile("mcr p15, 0, %0, c6, c2, 0" :: "r"(n));
	__asm__ volatile("mcr p15, 0, %0, c6, c1, 0" :: "r"(base));
	__asm__ volatile("mcr p15, 0, %0, c6, c1, 4" :: "r"(attr));
	__asm__ volatile("mcr p15, 0, %0, c6, c1, 2" :: "r"(size | ENABLE));
}

/*
 * Caches stay off: everything shared with Linux (vrings, buffers) must be
 * uncached anyway, and code/data live in TCM, which is never cached.
 * Higher-numbered regions take priority.
 */
void mpu_init(void)
{
	uint32_t sctlr;

	mpu_region(0, 0x00000000, SIZE_2G,   AP_FULL | NORMAL_NC);	/* DDR + TCM */
	mpu_region(1, 0x80000000, SIZE_1G,   AP_FULL | XN | DEVICE);	/* PL (M_AXI_HPM0_LPD) */
	mpu_region(2, 0xc0000000, SIZE_1G,   AP_FULL | XN | DEVICE);	/* QSPI, PCIe, peripherals */
	mpu_region(3, 0xfffc0000, SIZE_256K, AP_FULL | NORMAL_NC);	/* OCM */

	__asm__ volatile("mrc p15, 0, %0, c1, c0, 0" : "=r"(sctlr));
	sctlr |= (1u << 17) | 1u;	/* background region for privileged, MPU on */
	__asm__ volatile("dsb\n mcr p15, 0, %0, c1, c0, 0\n isb" :: "r"(sctlr) : "memory");
}
