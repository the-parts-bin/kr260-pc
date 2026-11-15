// Client of pc-run's control socket (see sw/pc-run/main.cpp): follows the
// machine's state (drives, whether the menu has the input) and sends it
// commands.
#pragma once

#include <cstdint>
#include <string>

class PcLink {
public:
	static constexpr int DRIVES = 5;    // fd0, fd1, hd0, hd1, cd
	static constexpr int CD = 4;        // the (first) IDE CD-ROM drive

	explicit PcLink(std::string path) : path_(std::move(path)) {}
	~PcLink();

	// Connects (retrying every second while pc-run is not there) and reads
	// what it sent
	void poll(uint32_t now_ms);

	bool connected() const { return fd_ >= 0; }
	bool menu() const { return menu_; }
	int floppies() const { return floppies_; }
	bool composite() const { return composite_; }
	bool vga_only() const { return vga_only_; }
	int saturation() const { return saturation_; }
	int hue() const { return hue_; }
	const std::string &image(int drive) const { return image_[drive]; }   // empty: none
	bool read_only(int drive) const { return read_only_[drive]; }
	bool has_cd() const { return has_cd_; }    // pc-run reported a CD-ROM drive
	const std::string &last_error() const { return error_; }
	void clear_error() { error_.clear(); }

	void insert(int drive, const std::string &path);
	void eject(int drive);
	void reset();
	void set_composite(bool on);
	void set_vga_only(bool on);
	void set_picture(int saturation, int hue);
	void set_menu(bool on);

private:
	void send(const std::string &line);
	void handle(const std::string &line);
	void disconnect();

	std::string path_;
	int fd_ = -1;
	uint32_t last_try_ = 0;
	bool tried_ = false;
	std::string in_;
	bool menu_ = false;
	int floppies_ = 0;
	bool composite_ = false;
	bool vga_only_ = false;
	int saturation_ = 100, hue_ = 0;
	std::string image_[DRIVES];
	bool read_only_[DRIVES] = {};
	bool has_cd_ = false;
	std::string error_;
};
