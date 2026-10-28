#include "isapnp.h"

namespace pc {

std::vector<uint8_t> pnp_eisa_id(const std::string &id)
{
	// Three letters in 5 bits each, then four hex digits
	uint16_t v = 0;
	for (int i = 0; i < 3; i++)
		v = uint16_t(v << 5 | ((id.size() > size_t(i) ? id[i] : '@') - '@'));
	uint16_t p = uint16_t(std::stoul(id.size() >= 7 ? id.substr(3, 4) : "0", nullptr, 16));
	return { uint8_t(v >> 8), uint8_t(v), uint8_t(p >> 8), uint8_t(p) };
}

uint8_t pnp_checksum(const uint8_t *id8)
{
	uint8_t sum = 0x6a;
	for (int i = 0; i < 8; i++)
		for (int j = 0; j < 8; j++) {
			uint8_t bit = id8[i] >> j & 1;
			sum = uint8_t(((((sum ^ (sum >> 1)) & 1) ^ bit) << 7) | (sum >> 1));
		}
	return sum;
}

std::vector<uint8_t> PnpCard::describe() const
{
	std::vector<uint8_t> d(PNP_CARD_BYTES, 0);
	// The serial identifier: the card's ID, the serial number (low byte
	// first), the checksum
	std::vector<uint8_t> id = pnp_eisa_id(card_id);
	for (int i = 0; i < 4; i++) {
		d[i] = id[i];
		d[4 + i] = uint8_t(serial >> (8 * i));
	}
	d[8] = pnp_checksum(d.data());

	// The resource data: version, name, the logical device, its resources
	std::vector<uint8_t> r = { 0x0a, 0x10, 0x10 };     // PnP 1.0, vendor 1.0
	r.push_back(0x82);                                  // ANSI identifier
	r.push_back(uint8_t(name.size()));
	r.push_back(0);
	r.insert(r.end(), name.begin(), name.end());
	std::vector<uint8_t> dev = pnp_eisa_id(device_id);
	r.push_back(0x15);                                  // logical device ID
	r.insert(r.end(), dev.begin(), dev.end());
	r.push_back(0x00);
	if (!compatible_id.empty()) {
		std::vector<uint8_t> c = pnp_eisa_id(compatible_id);
		r.push_back(0x1c);                          // compatible device ID
		r.insert(r.end(), c.begin(), c.end());
	}
	for (const Io &p : io)                              // fixed: min = max
		r.insert(r.end(), { 0x47, 0x01, uint8_t(p.base), uint8_t(p.base >> 8),
				    uint8_t(p.base), uint8_t(p.base >> 8), 0x01, uint8_t(p.length) });
	for (uint8_t q : irq)
		r.insert(r.end(), { 0x22, uint8_t(1u << q & 0xff), uint8_t(1u << q >> 8) });
	for (const Dma &m : dma)                            // 8-bit by bytes, 16-bit by words
		r.insert(r.end(), { 0x2a, uint8_t(1u << m.channel), uint8_t(m.wide ? 0x12 : 0x08) });
	r.insert(r.end(), { 0x79, 0x00 });                  // end (checksum 0: none)
	for (size_t i = 0; i < r.size() && 9 + i < 0x1b0; i++)
		d[9 + i] = r[i];

	// The configuration registers 30h-7Fh at 1B0h: I/O bases at 60h,
	// IRQs at 70h (edge, high), DMA at 74h (4: none)
	auto reg = [&d](unsigned n) -> uint8_t & { return d[0x1b0 + n - 0x30]; };
	for (size_t i = 0; i < io.size() && i < 4; i++) {
		reg(0x60 + 2 * unsigned(i)) = uint8_t(io[i].base >> 8);
		reg(0x61 + 2 * unsigned(i)) = uint8_t(io[i].base);
	}
	for (size_t i = 0; i < 2; i++) {
		reg(0x70 + 2 * unsigned(i)) = i < irq.size() ? irq[i] : 0;
		reg(0x71 + 2 * unsigned(i)) = i < irq.size() ? 0x02 : 0;
	}
	for (size_t i = 0; i < 2; i++)
		reg(0x74 + unsigned(i)) = i < dma.size() ? dma[i].channel : 4;
	return d;
}

std::vector<PnpCard> pnp_cards_at()
{
	PnpCard sb;
	sb.card_id = "CTL0028";
	sb.serial = 0x4b323601;
	sb.name = "Creative SB16 PnP";
	sb.device_id = "CTL0031";
	sb.compatible_id = "PNPB003";       // Windows 95's Sound Blaster 16
	sb.io = { { 0x220, 16 }, { 0x388, 4 } };
	sb.irq = { 5 };
	sb.dma = { { 1, false }, { 5, true } };

	PnpCard ne;
	ne.card_id = "KRN2000";
	ne.serial = 0x4b323602;
	ne.name = "NE2000 Compatible";
	ne.device_id = "PNP80D6";           // Windows 95's NE2000 compatible
	ne.io = { { 0x340, 32 } };
	ne.irq = { 3 };
	return { sb, ne };
}

}  // namespace pc
