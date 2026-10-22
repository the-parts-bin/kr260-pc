// Picture settings of the emulated displays.
#pragma once

#include <cstdint>

namespace pc {

// The CGA composite decoder's YIQ to RGB coefficients
// (rtl/video/cga/cga_composite.sv) for a TV's saturation (percent, 100:
// default) and hue (degrees, 0: default): ri rq gi gq bi bq for modes
// other than 80-column text, then the same for 80-column text. Follows
// scripts/cga_composite.py.
void cga_composite_coefficients(int saturation, int hue, int16_t k[12]);

}  // namespace pc
