#include "input.h"

#include <linux/input-event-codes.h>

#include <algorithm>

namespace pc {

namespace {

// Linux key codes 1..88 are the set 1 make codes of the 83-key keyboard
// plus 0x56 (102nd key), 0x57 (F11) and 0x58 (F12).
constexpr unsigned SET1_DIRECT_MAX = KEY_F12;

// Set 1 -> set 2 for the codes above (index: set 1 code)
constexpr uint8_t set1_to_set2[0x59] = {
	0x00, 0x76, 0x16, 0x1e, 0x26, 0x25, 0x2e, 0x36,  // 00
	0x3d, 0x3e, 0x46, 0x45, 0x4e, 0x55, 0x66, 0x0d,
	0x15, 0x1d, 0x24, 0x2d, 0x2c, 0x35, 0x3c, 0x43,  // 10
	0x44, 0x4d, 0x54, 0x5b, 0x5a, 0x14, 0x1c, 0x1b,
	0x23, 0x2b, 0x34, 0x33, 0x3b, 0x42, 0x4b, 0x4c,  // 20
	0x52, 0x0e, 0x12, 0x5d, 0x1a, 0x22, 0x21, 0x2a,
	0x32, 0x31, 0x3a, 0x41, 0x49, 0x4a, 0x59, 0x7c,  // 30
	0x11, 0x29, 0x58, 0x05, 0x06, 0x04, 0x0c, 0x03,
	0x0b, 0x83, 0x0a, 0x01, 0x09, 0x77, 0x7e, 0x6c,  // 40
	0x75, 0x7d, 0x7b, 0x6b, 0x73, 0x74, 0x79, 0x69,
	0x72, 0x7a, 0x70, 0x71, 0x84, 0x00, 0x61, 0x78,  // 50
	0x07,
};

struct Extended {
	unsigned key;
	uint8_t set1;   // after E0
	uint8_t set2;   // after E0
	uint8_t xt83;   // 83-key equivalent (no prefix), 0: none
};

// Keys with an E0 prefix on 101/102-key keyboards
constexpr Extended extended[] = {
	{ KEY_KPENTER,    0x1c, 0x5a, 0x1c },
	{ KEY_RIGHTCTRL,  0x1d, 0x14, 0x1d },
	{ KEY_KPSLASH,    0x35, 0x4a, 0x35 },
	{ KEY_RIGHTALT,   0x38, 0x11, 0x38 },
	{ KEY_HOME,       0x47, 0x6c, 0x47 },
	{ KEY_UP,         0x48, 0x75, 0x48 },
	{ KEY_PAGEUP,     0x49, 0x7d, 0x49 },
	{ KEY_LEFT,       0x4b, 0x6b, 0x4b },
	{ KEY_RIGHT,      0x4d, 0x74, 0x4d },
	{ KEY_END,        0x4f, 0x69, 0x4f },
	{ KEY_DOWN,       0x50, 0x72, 0x50 },
	{ KEY_PAGEDOWN,   0x51, 0x7a, 0x51 },
	{ KEY_INSERT,     0x52, 0x70, 0x52 },
	{ KEY_DELETE,     0x53, 0x71, 0x53 },
	{ KEY_LEFTMETA,   0x5b, 0x1f, 0x00 },
	{ KEY_RIGHTMETA,  0x5c, 0x27, 0x00 },
	{ KEY_COMPOSE,    0x5d, 0x2f, 0x00 },
};

std::vector<uint8_t> set1_key(unsigned key, bool down, bool xt83)
{
	if (key >= 1 && key <= SET1_DIRECT_MAX && key != 0x54 && key != 0x55) {
		// The 83-key keyboard has no F11, F12 or 102nd key
		if (xt83 && key > KEY_KPDOT)
			return {};
		return { uint8_t(key | (down ? 0 : 0x80)) };
	}
	for (const Extended &e : extended) {
		if (e.key != key)
			continue;
		if (xt83)
			return e.xt83 ? std::vector<uint8_t>{ uint8_t(e.xt83 | (down ? 0 : 0x80)) }
				      : std::vector<uint8_t>{};
		return { 0xe0, uint8_t(e.set1 | (down ? 0 : 0x80)) };
	}
	if (key == KEY_SYSRQ) {
		if (xt83)   // Shift + keypad *
			return down ? std::vector<uint8_t>{ 0x2a, 0x37 }
				    : std::vector<uint8_t>{ 0xb7, 0xaa };
		return down ? std::vector<uint8_t>{ 0xe0, 0x2a, 0xe0, 0x37 }
			    : std::vector<uint8_t>{ 0xe0, 0xb7, 0xe0, 0xaa };
	}
	if (key == KEY_PAUSE && !xt83) {
		// Make and break in one go when pressed, nothing on release
		if (down)
			return { 0xe1, 0x1d, 0x45, 0xe1, 0x9d, 0xc5 };
		return {};
	}
	return {};
}

std::vector<uint8_t> set2_key(unsigned key, bool down)
{
	if (key >= 1 && key <= SET1_DIRECT_MAX && set1_to_set2[key]) {
		uint8_t c = set1_to_set2[key];
		return down ? std::vector<uint8_t>{ c } : std::vector<uint8_t>{ 0xf0, c };
	}
	for (const Extended &e : extended) {
		if (e.key != key)
			continue;
		return down ? std::vector<uint8_t>{ 0xe0, e.set2 }
			    : std::vector<uint8_t>{ 0xe0, 0xf0, e.set2 };
	}
	if (key == KEY_SYSRQ)
		return down ? std::vector<uint8_t>{ 0xe0, 0x12, 0xe0, 0x7c }
			    : std::vector<uint8_t>{ 0xe0, 0xf0, 0x7c, 0xe0, 0xf0, 0x12 };
	if (key == KEY_PAUSE) {
		if (down)
			return { 0xe1, 0x14, 0x77, 0xe1, 0xf0, 0x14, 0xf0, 0x77 };
		return {};
	}
	return {};
}

int take(int &v, int lo, int hi)
{
	int t = std::clamp(v, lo, hi);
	v -= t;
	return t;
}

}  // namespace

std::vector<uint8_t> key_bytes(Scancodes set, unsigned key, bool down)
{
	switch (set) {
	case Scancodes::XT83:
		return set1_key(key, down, true);
	case Scancodes::Set1:
		return set1_key(key, down, false);
	case Scancodes::Set2:
		return set2_key(key, down);
	}
	return {};
}

std::vector<uint8_t> mouse_packet(MouseProtocol proto, MouseState &m)
{
	if (proto == MouseProtocol::Microsoft) {
		// Byte 0: 1 L R Y7 Y6 X7 X6, bytes 1/2: X5..X0, Y5..Y0 (7-bit
		// characters, bit 6 marks the first one). +y is down.
		int dx = take(m.dx, -128, 127), dy = take(m.dy, -128, 127);
		return {
			uint8_t(0x40 | m.left << 5 | m.right << 4 | (dy >> 6 & 3) << 2 | (dx >> 6 & 3)),
			uint8_t(dx & 0x3f),
			uint8_t(dy & 0x3f),
		};
	}
	// PS/2: Yov Xov Ys Xs 1 M R L, X, Y (9-bit two's complement, +y is
	// up), the wheel (+towards the user)
	int dx = take(m.dx, -255, 255), dy = -take(m.dy, -255, 255), dz = -take(m.dz, -127, 127);
	return {
		uint8_t((dy < 0) << 5 | (dx < 0) << 4 | 0x08 | m.middle << 2 | m.right << 1 | m.left),
		uint8_t(dx),
		uint8_t(dy),
		uint8_t(dz),
	};
}

}  // namespace pc
