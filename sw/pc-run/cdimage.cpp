#include "cdimage.h"

#include <dirent.h>
#include <fcntl.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cctype>
#include <cerrno>
#include <cstring>
#include <fstream>
#include <sstream>

namespace pc {

CdImage::~CdImage()
{
	for (int fd : fds_)
		::close(fd);
}

namespace {

bool ends_with_ci(const std::string &s, const std::string &suffix)
{
	if (s.size() < suffix.size())
		return false;
	for (size_t i = 0; i < suffix.size(); i++)
		if (tolower(s[s.size() - suffix.size() + i]) != tolower(suffix[i]))
			return false;
	return true;
}

uint64_t file_size(int fd)
{
	struct stat st;
	return fstat(fd, &st) == 0 ? uint64_t(st.st_size) : 0;
}

// Opens PATH, or a file in its directory whose name differs only in case
// (CUE sheets made on Windows often name their BIN so)
int open_ci(const std::string &path)
{
	int fd = ::open(path.c_str(), O_RDONLY);
	if (fd >= 0 || errno != ENOENT)
		return fd;
	size_t slash = path.find_last_of('/');
	std::string dir = slash == std::string::npos ? "." : path.substr(0, slash);
	std::string name = slash == std::string::npos ? path : path.substr(slash + 1);
	if (DIR *d = opendir(dir.c_str())) {
		while (dirent *e = readdir(d)) {
			if (strcasecmp(e->d_name, name.c_str()) == 0) {
				fd = ::open((dir + "/" + e->d_name).c_str(), O_RDONLY);
				break;
			}
		}
		closedir(d);
	}
	if (fd < 0)
		errno = ENOENT;
	return fd;
}

// "mm:ss:ff" to frames
bool parse_msf(const std::string &s, uint32_t &frames)
{
	unsigned m, sec, f;
	char c1, c2;
	std::istringstream in(s);
	if (!(in >> m >> c1 >> sec >> c2 >> f) || c1 != ':' || c2 != ':' || sec >= 60 || f >= 75)
		return false;
	frames = (m * 60 + sec) * 75 + f;
	return true;
}

}  // namespace

bool CdImage::open(const std::string &path, std::string &err)
{
	if (ends_with_ci(path, ".cue"))
		return parse_cue(path, err);
	int fd = ::open(path.c_str(), O_RDONLY);
	if (fd < 0) {
		err = path + ": " + strerror(errno);
		return false;
	}
	fds_.push_back(fd);
	CdTrack t;
	t.number = 1;
	t.file = 0;
	t.length = uint32_t(file_size(fd) / CD_DATA);
	tracks_.push_back(t);
	leadout_ = t.length;
	return true;
}

// FILE "name" BINARY, then TRACK nn MODE1/2048|MODE1/2352|MODE2/2352|AUDIO
// with INDEX 01 mm:ss:ff (from the start of its file); a track runs to the
// next one in its file, or to the file's end. Other lines (INDEX 00, PREGAP,
// FLAGS, CATALOG, TITLE ...) are ignored.
bool CdImage::parse_cue(const std::string &path, std::string &err)
{
	std::ifstream in(path);
	if (!in) {
		err = path + ": " + strerror(errno);
		return false;
	}
	std::string dir = path.substr(0, path.find_last_of('/') + 1);
	struct Pending { CdTrack t; uint32_t index1 = ~0u; };
	std::vector<std::vector<Pending>> files;    // tracks, per file
	std::vector<uint64_t> sizes;
	std::string line;
	unsigned n = 0;
	while (std::getline(in, line)) {
		n++;
		std::istringstream ls(line);
		std::string kw;
		ls >> kw;
		for (auto &c : kw)
			c = char(toupper(c));
		if (kw == "FILE") {
			std::string rest;
			std::getline(ls, rest);
			size_t q0 = rest.find('"'), q1 = rest.rfind('"');
			std::string name;
			if (q0 != std::string::npos && q1 > q0)
				name = rest.substr(q0 + 1, q1 - q0 - 1);
			else {
				std::istringstream rs(rest);
				rs >> name;
			}
			std::string full = !name.empty() && name[0] == '/' ? name : dir + name;
			int fd = open_ci(full);
			if (fd < 0) {
				err = full + ": " + strerror(errno);
				return false;
			}
			fds_.push_back(fd);
			sizes.push_back(file_size(fd));
			files.emplace_back();
		} else if (kw == "TRACK") {
			if (files.empty()) {
				err = path + ":" + std::to_string(n) + ": TRACK before FILE";
				return false;
			}
			unsigned num;
			std::string mode;
			ls >> num >> mode;
			for (auto &c : mode)
				c = char(toupper(c));
			Pending p;
			p.t.number = num;
			p.t.file = int(fds_.size() - 1);
			if (mode == "AUDIO") {
				p.t.audio = true;
				p.t.sector = CD_RAW;
			} else if (mode == "MODE1/2048") {
				p.t.sector = CD_DATA;
			} else if (mode == "MODE1/2352") {
				p.t.sector = CD_RAW;
				p.t.data_offset = 16;
			} else if (mode == "MODE2/2352") {          // (form 1: XA's subheader too)
				p.t.sector = CD_RAW;
				p.t.data_offset = 24;
			} else {
				err = path + ":" + std::to_string(n) + ": track mode " + mode + " not supported";
				return false;
			}
			files.back().push_back(p);
		} else if (kw == "INDEX") {
			unsigned idx;
			std::string msf;
			ls >> idx >> msf;
			uint32_t fr;
			if (files.empty() || files.back().empty() || !parse_msf(msf, fr)) {
				err = path + ":" + std::to_string(n) + ": bad INDEX";
				return false;
			}
			if (idx == 1)
				files.back().back().index1 = fr;
		}
	}
	// Lay the files end to end
	uint32_t lba = 0;
	for (size_t f = 0; f < files.size(); f++) {
		auto &ts = files[f];
		uint32_t file_start = lba;
		for (size_t k = 0; k < ts.size(); k++) {
			auto &p = ts[k];
			if (p.index1 == ~0u) {
				err = path + ": track " + std::to_string(p.t.number) + " has no INDEX 01";
				return false;
			}
			p.t.offset = uint64_t(p.index1) * p.t.sector;
			p.t.start = file_start + p.index1;
			uint32_t end;
			if (k + 1 < ts.size())
				end = file_start + ts[k + 1].index1;
			else
				end = file_start + uint32_t(sizes[f] / p.t.sector);
			if (end < p.t.start) {
				err = path + ": track " + std::to_string(p.t.number) + " ends before it starts";
				return false;
			}
			p.t.length = end - p.t.start;
			tracks_.push_back(p.t);
			lba = end;
		}
	}
	if (tracks_.empty()) {
		err = path + ": no tracks";
		return false;
	}
	leadout_ = lba;
	return true;
}

const CdTrack *CdImage::track_at(uint32_t lba) const
{
	for (const auto &t : tracks_)
		if (lba >= t.start && lba < t.start + t.length)
			return &t;
	return nullptr;
}

bool CdImage::read_file(int file, uint64_t off, unsigned n, uint8_t *buf)
{
	if (file < 0 || size_t(file) >= fds_.size())
		return false;
	return pread(fds_[file], buf, n, off_t(off)) == ssize_t(n);
}

bool CdImage::read_data(uint32_t lba, unsigned n, uint8_t *buf)
{
	for (unsigned i = 0; i < n; i++) {
		const CdTrack *t = track_at(lba + i);
		if (!t || t->audio)
			return false;
		uint64_t off = t->offset + uint64_t(lba + i - t->start) * t->sector + t->data_offset;
		if (!read_file(t->file, off, CD_DATA, buf + i * CD_DATA))
			return false;
	}
	return true;
}

bool CdImage::read_audio(uint32_t lba, unsigned n, uint8_t *buf)
{
	for (unsigned i = 0; i < n; i++) {
		const CdTrack *t = track_at(lba + i);
		if (!t || !t->audio)
			return false;
		uint64_t off = t->offset + uint64_t(lba + i - t->start) * CD_RAW;
		if (!read_file(t->file, off, CD_RAW, buf + i * CD_RAW))
			return false;
	}
	return true;
}

}  // namespace pc
