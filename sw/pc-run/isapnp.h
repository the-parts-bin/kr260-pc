// ISA Plug and Play descriptions of the AT's cards (rtl/io/isapnp.sv): each
// card's serial identifier, resource data and starting configuration, 512
// bytes loaded through the load port at 4000h + 200h * card. One fixed
// configuration each (the machine's decoders do not move): Windows 95's
// enumerator finds the cards and loads their drivers by the compatible IDs.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace pc {

constexpr unsigned PNP_CARD_BYTES = 512;
constexpr uint32_t PNP_LOAD = 0x4000;       // in the load port's font space

// An EISA ID ("CTL0031") as the four bytes PnP stores
std::vector<uint8_t> pnp_eisa_id(const std::string &id);
// The serial identifier's checksum over its first 8 bytes (the spec's LFSR)
uint8_t pnp_checksum(const uint8_t *id8);

struct PnpCard {
	std::string card_id;        // the card's EISA ID
	uint32_t serial;
	std::string name;           // the ANSI identifier string
	std::string device_id;      // logical device 0's
	std::string compatible_id;  // and the ID Windows' drivers know it by
	struct Io { uint16_t base, length; };
	std::vector<Io> io;         // up to 4
	std::vector<uint8_t> irq;   // up to 2
	struct Dma { uint8_t channel; bool wide; };
	std::vector<Dma> dma;       // up to 2

	// The 512 bytes the hardware takes
	std::vector<uint8_t> describe() const;
};

// The 486's: the Sound Blaster 16 and the NE2000
std::vector<PnpCard> pnp_cards_at();

}  // namespace pc
