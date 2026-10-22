// Host unit tests for picture.cpp:  make test
#include "picture.h"

#include <cstdio>

using namespace pc;

int main()
{
	int failures = 0;
	// The defaults are the RTL's reset values (cga_composite_tables.svh)
	const int16_t want[12] = { 845, 43, -415, -314, -77, 1506, 840, -104, -463, -237, 185, 1497 };
	int16_t k[12];
	cga_composite_coefficients(100, 0, k);
	for (int i = 0; i < 12; i++)
		if (k[i] != want[i]) {
			printf("FAIL default k[%d] = %d, want %d\n", i, k[i], want[i]);
			failures++;
		}
	// No saturation: no chroma
	cga_composite_coefficients(0, 0, k);
	for (int i = 0; i < 12; i++)
		if (k[i] != 0) {
			printf("FAIL saturation 0: k[%d] = %d\n", i, k[i]);
			failures++;
		}
	// 180 degrees of hue: every coefficient negated (within rounding)
	int16_t r[12];
	cga_composite_coefficients(100, 0, k);
	cga_composite_coefficients(100, 180, r);
	for (int i = 0; i < 12; i++)
		if (k[i] + r[i] < -1 || k[i] + r[i] > 1) {
			printf("FAIL hue 180: k[%d] = %d, %d\n", i, k[i], r[i]);
			failures++;
		}
	if (failures)
		return 1;
	printf("PASS\n");
	return 0;
}
