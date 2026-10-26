// Translation of Linux input events into what the emulated machine's
// keyboard and mouse send: scancodes (XT set 1 or AT set 2) and mouse
// packets (Microsoft serial or PS/2).
#pragma once

#include <cstdint>
#include <vector>

namespace pc {

enum class Scancodes {
	XT83,   // IBM PC/XT 83-key keyboard: set 1 without E0 extensions
	Set1,   // set 1 with the 101/102-key E0/E1 extensions
	Set2,   // AT/PS/2 set 2 (the 8042 may translate it to set 1)
};

// Bytes the keyboard sends when the key with Linux code `key` (KEY_*) is
// pressed (or auto-repeats) or released. Empty for keys the keyboard does
// not have.
std::vector<uint8_t> key_bytes(Scancodes set, unsigned key, bool down);

enum class MouseProtocol {
	Microsoft,  // 3-byte serial (1200 baud, 7N1), two buttons
	PS2,        // for the AT's PS/2 mouse (the 8042's aux port): a 3-byte
	            // PS/2 packet and the wheel (8-bit, +towards the user, as
	            // the IntelliMouse's 4th byte); the machine sends the
	            // guest what its mode asks for
};

struct MouseState {
	int dx = 0, dy = 0;     // accumulated motion, +y down (Linux REL_Y)
	int dz = 0;             // the wheel, +up (Linux REL_WHEEL)
	bool left = false, right = false, middle = false;
};

// One packet for the accumulated motion, which it consumes (motion beyond
// what one packet carries stays in `m` for the next).
std::vector<uint8_t> mouse_packet(MouseProtocol proto, MouseState &m);

}  // namespace pc
