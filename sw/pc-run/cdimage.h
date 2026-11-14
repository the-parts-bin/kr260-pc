// A CD-ROM disc for the emulated ATAPI drive (ide.cpp): an ISO image (one
// data track of 2048-byte sectors) or a CUE sheet with its BIN files (data
// tracks of 2048 or raw 2352-byte sectors, audio tracks of 2352-byte frames:
// 588 stereo 16-bit samples at 44.1 kHz). Addresses are LBAs from the start
// of track 1's index 1 (MSF 00:02:00).
#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace pc {

constexpr unsigned CD_DATA = 2048;          // user data of a data sector
constexpr unsigned CD_RAW = 2352;           // a raw sector, or an audio frame
constexpr unsigned CD_FRAME_SAMPLES = CD_RAW / 4;

struct CdTrack {
	unsigned number = 0;
	bool audio = false;
	uint32_t start = 0;                 // LBA of index 1
	uint32_t length = 0;                // sectors to the next track (or the end)
	int file = -1;                      // which open file
	uint64_t offset = 0;                // file offset of the start sector
	unsigned sector = CD_DATA;          // bytes per sector in the file
	unsigned data_offset = 0;           // user data within a raw sector (16 for MODE1/2352)
};

class CdImage {
public:
	~CdImage();
	// PATH: a .cue sheet, else an ISO image
	bool open(const std::string &path, std::string &err);

	const std::vector<CdTrack> &tracks() const { return tracks_; }
	uint32_t leadout() const { return leadout_; }   // LBA after the last track
	const CdTrack *track_at(uint32_t lba) const;   // null past the end

	// N data sectors' 2048 bytes from LBA (false on an audio track, past the
	// end, or a read error)
	bool read_data(uint32_t lba, unsigned n, uint8_t *buf);
	// N audio frames (2352 bytes each) from LBA (false on a data track ...)
	bool read_audio(uint32_t lba, unsigned n, uint8_t *buf);

private:
	std::vector<int> fds_;
	std::vector<CdTrack> tracks_;
	uint32_t leadout_ = 0;
	bool read_file(int file, uint64_t off, unsigned n, uint8_t *buf);
	bool parse_cue(const std::string &path, std::string &err);
};

// MSF (minutes, seconds, frames) of an LBA and back (150 frames of lead-in)
inline uint32_t cd_msf_to_lba(unsigned m, unsigned s, unsigned f)
{
	return (m * 60 + s) * 75 + f - 150;
}

}  // namespace pc
