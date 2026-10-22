#include "picture.h"

#include <cmath>

namespace pc {

void cga_composite_coefficients(int saturation, int hue, int16_t k[12])
{
	const double tau = 6.28318531;
	// Chroma of colour 6 (the burst's) in the composite table, I and Q
	const double ci = 22, cq = -181;
	const double m[3][2] = { { 0.9563, 0.6210 }, { -0.2721, -0.6474 }, { -1.1069, 1.7046 } };
	for (int text80 = 0; text80 < 2; text80++) {
		double a = tau * (33 + 90 + hue + (text80 ? 14 : 4)) / 360.0;
		double c = std::cos(a), s = std::sin(a);
		double r = 256 * 2.9 * saturation / 100 / std::sqrt(ci * ci + cq * cq);
		double adj_i = -(ci * c + cq * s) * r;
		double adj_q = (cq * c - ci * s) * r;
		for (int n = 0; n < 3; n++) {
			k[text80 * 6 + 2 * n] = int16_t(int(m[n][0] * adj_i + m[n][1] * adj_q));
			k[text80 * 6 + 2 * n + 1] = int16_t(int(-m[n][0] * adj_q + m[n][1] * adj_i));
		}
	}
}

}  // namespace pc
