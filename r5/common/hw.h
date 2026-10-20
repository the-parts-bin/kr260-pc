#ifndef HW_H
#define HW_H

#include <stdint.h>

#define REG32(addr)	(*(volatile uint32_t *)(addr))

#define dmb()		__asm__ volatile("dmb" ::: "memory")
#define dsb()		__asm__ volatile("dsb" ::: "memory")

/* 0 for RPU0, 1 for RPU1 */
static inline unsigned int core_id(void)
{
	uint32_t mpidr;

	__asm__ volatile("mrc p15, 0, %0, c0, c0, 5" : "=r"(mpidr));
	return mpidr & 0xff;
}

/*
 * Inter-processor interrupts. RPU0 owns IPI channel 1, RPU1 channel 2;
 * Linux talks to both from APU channel 7 (see kr260-rpu-split.dtso).
 */
#define IPI_CH1_BASE	0xff310000u
#define IPI_CH2_BASE	0xff320000u
#define IPI_TRIG	0x00
#define IPI_OBS		0x04
#define IPI_ISR		0x10
#define IPI_IMR		0x14
#define IPI_IER		0x18
#define IPI_IDR		0x1c
#define IPI_MASK_CH7	(1u << 24)

static inline uintptr_t ipi_base(void)
{
	return core_id() ? IPI_CH2_BASE : IPI_CH1_BASE;
}

#endif
