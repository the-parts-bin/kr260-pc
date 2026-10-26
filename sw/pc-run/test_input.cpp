// Host unit tests for input.cpp:  make test
#include "input.h"

#include <linux/input-event-codes.h>

#include <cstdio>
#include <vector>

using namespace pc;
using Bytes = std::vector<uint8_t>;

static int failures = 0;

static void expect(const char *what, const Bytes &got, const Bytes &want)
{
	if (got == want)
		return;
	failures++;
	printf("FAIL %s: got", what);
	for (uint8_t b : got)
		printf(" %02x", b);
	printf(", want");
	for (uint8_t b : want)
		printf(" %02x", b);
	printf("\n");
}

int main()
{
	// Set 1: Linux key codes are the 83-key make codes
	expect("set1 A", key_bytes(Scancodes::Set1, KEY_A, true), { 0x1e });
	expect("set1 A up", key_bytes(Scancodes::Set1, KEY_A, false), { 0x9e });
	expect("set1 F12", key_bytes(Scancodes::Set1, KEY_F12, true), { 0x58 });
	expect("set1 Up", key_bytes(Scancodes::Set1, KEY_UP, true), { 0xe0, 0x48 });
	expect("set1 Up up", key_bytes(Scancodes::Set1, KEY_UP, false), { 0xe0, 0xc8 });
	expect("set1 RCtrl", key_bytes(Scancodes::Set1, KEY_RIGHTCTRL, true), { 0xe0, 0x1d });
	expect("set1 PrtSc", key_bytes(Scancodes::Set1, KEY_SYSRQ, true), { 0xe0, 0x2a, 0xe0, 0x37 });
	expect("set1 Pause", key_bytes(Scancodes::Set1, KEY_PAUSE, true),
	       { 0xe1, 0x1d, 0x45, 0xe1, 0x9d, 0xc5 });
	expect("set1 Pause up", key_bytes(Scancodes::Set1, KEY_PAUSE, false), {});

	// 83-key: no prefixes, keys it lacks are dropped
	expect("xt83 Up", key_bytes(Scancodes::XT83, KEY_UP, true), { 0x48 });
	expect("xt83 KPEnter", key_bytes(Scancodes::XT83, KEY_KPENTER, false), { 0x9c });
	expect("xt83 F11", key_bytes(Scancodes::XT83, KEY_F11, true), {});
	expect("xt83 LWin", key_bytes(Scancodes::XT83, KEY_LEFTMETA, true), {});
	expect("xt83 NumLock", key_bytes(Scancodes::XT83, KEY_NUMLOCK, true), { 0x45 });

	// Set 2
	expect("set2 A", key_bytes(Scancodes::Set2, KEY_A, true), { 0x1c });
	expect("set2 A up", key_bytes(Scancodes::Set2, KEY_A, false), { 0xf0, 0x1c });
	expect("set2 Esc", key_bytes(Scancodes::Set2, KEY_ESC, true), { 0x76 });
	expect("set2 F7", key_bytes(Scancodes::Set2, KEY_F7, true), { 0x83 });
	expect("set2 F12", key_bytes(Scancodes::Set2, KEY_F12, true), { 0x07 });
	expect("set2 102nd", key_bytes(Scancodes::Set2, KEY_102ND, true), { 0x61 });
	expect("set2 Del up", key_bytes(Scancodes::Set2, KEY_DELETE, false), { 0xe0, 0xf0, 0x71 });
	expect("set2 KP/", key_bytes(Scancodes::Set2, KEY_KPSLASH, true), { 0xe0, 0x4a });
	expect("set2 PrtSc up", key_bytes(Scancodes::Set2, KEY_SYSRQ, false),
	       { 0xe0, 0xf0, 0x7c, 0xe0, 0xf0, 0x12 });
	expect("set2 Pause", key_bytes(Scancodes::Set2, KEY_PAUSE, true),
	       { 0xe1, 0x14, 0x77, 0xe1, 0xf0, 0x14, 0xf0, 0x77 });
	expect("set2 unknown", key_bytes(Scancodes::Set2, KEY_MUTE, true), {});

	// Mice
	MouseState m;
	m.dx = 5;
	m.dy = -3;
	m.left = true;
	expect("ms move", mouse_packet(MouseProtocol::Microsoft, m), { 0x6c, 0x05, 0x3d });
	m.dx = 300;   // beyond one packet: the rest stays for the next
	expect("ms big", mouse_packet(MouseProtocol::Microsoft, m), { 0x61, 0x3f, 0x00 });
	expect("ms more", mouse_packet(MouseProtocol::Microsoft, m), { 0x61, 0x3f, 0x00 });
	expect("ms rest", mouse_packet(MouseProtocol::Microsoft, m), { 0x60, 0x2e, 0x00 });
	m = MouseState{};
	m.dx = -2;
	m.dy = 4;     // down, which is -y for PS/2
	m.right = true;
	m.dz = 1;     // the wheel up: -1
	expect("ps2 move", mouse_packet(MouseProtocol::PS2, m), { 0x3a, 0xfe, 0xfc, 0xff });

	printf("%s\n", failures ? "FAIL" : "PASS");
	return failures != 0;
}
