#ifndef PL_H
#define PL_H

#include <stdint.h>
#include "hw.h"

/*
 * AXI GPIO in the PL on M_AXI_HPM0_LPD (see core/scripts/create_project.tcl):
 *   channel 1: 10 outputs -> the KR260 carrier's LEDs on the PL (pc-run's
 *              disk lights; core/constraints/kr260.xdc lists them)
 *   channel 2: 32 inputs <- pl_counter (pl_clk0 cycles, 100 MHz)
 *
 * Only touch these once Linux has loaded the bitstream (it sends "pl on"):
 * an access to an unconfigured PL hangs the bus.
 */
#define PL_GPIO_BASE	0x80000000u
#define PL_GPIO_DATA	0x00
#define PL_GPIO2_DATA	0x08

#define PL_CLK_HZ	100000000u

/*
 * Video pattern generator control/status (second AXI GPIO, see
 * core/rtl/video_pattern.v):
 *   status: {frame[6:0], box_dy, box_dx, box_y[10:0], box_x[11:0]}
 *   ctrl:   [1:0] pattern, [3] hide square, [7:4] speed, [31:8] 0xRRGGBB
 */
#define PL_VPG_BASE	0x80010000u
#define PL_VPG_STATUS	0x00
#define PL_VPG_CTRL	0x08

static inline void pl_set_leds(uint32_t mask)
{
	REG32(PL_GPIO_BASE + PL_GPIO_DATA) = mask & 0x3ff;
}

static inline uint32_t pl_counter(void)
{
	return REG32(PL_GPIO_BASE + PL_GPIO2_DATA);
}

static inline uint32_t pl_vpg_status(void)
{
	return REG32(PL_VPG_BASE + PL_VPG_STATUS);
}

static inline uint32_t pl_vpg_ctrl(void)
{
	return REG32(PL_VPG_BASE + PL_VPG_CTRL);
}

static inline void pl_vpg_set_ctrl(uint32_t ctrl)
{
	REG32(PL_VPG_BASE + PL_VPG_CTRL) = ctrl;
}

#endif
