// Full-screen Dear ImGui UI on the KR260's DisplayPort output.
//
// SDL2 drives the display directly through KMS/DRM (no X or Wayland) and
// renders with OpenGL ES 2 on the Mali-400 (Mesa lima). The surface is
// ARGB8888: wherever the UI leaves alpha below 1, the DisplayPort blender
// shows the PL's live video underneath (kernel "live video underlay").
//
// While pc-run runs an emulated PC (its control socket is up), the UI stays
// out of sight and the PC has the keyboard and mouse; the Menu key (next to
// the right Windows key; it only came with the Windows 95 keyboards, so DOS
// era software never needs it) brings up the PC's menu (floppy images,
// monitor, the machine, reset), and Menu or Esc gives the input back to the
// PC. Without pc-run, the UI shows its own windows (with the machine
// selector, so another one can be started): the "Video" window
// controls the PL pattern generator through R5 core 1 (RPMsg "vid"
// commands, see r5/core1/main.c).
//
// Run on the board:  kr260-ui      (Esc quits when no PC runs, or Ctrl-C)

#include <SDL.h>
#include <SDL_opengles2.h>

#include <sys/stat.h>
#include <dirent.h>
#include <unistd.h>

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "imgui.h"
#include "imgui_impl_opengl3.h"
#include "imgui_impl_sdl2.h"
#include "pclink.h"
#include "r5link.h"

namespace {

// PL video pattern generator, reached through R5 core 1
struct VideoControl {
	R5Link link{"ffe90000.r5f"};
	bool connected = false;
	uint32_t ctrl = 0;
	uint32_t status = 0;
	uint32_t last_poll = 0;

	// Sends "vid" or "vid 0x..." and takes the ctrl/status from the reply
	bool exchange(const char *cmd)
	{
		std::string reply;
		unsigned int c, st;
		connected = link.transact(cmd, reply) &&
			    std::sscanf(reply.c_str(), "vid ctrl=0x%x status=0x%x", &c, &st) == 2;
		if (connected) {
			ctrl = c;
			status = st;
		}
		return connected;
	}

	void set(uint32_t new_ctrl)
	{
		char cmd[32];
		std::snprintf(cmd, sizeof(cmd), "vid 0x%08x", static_cast<unsigned int>(new_ctrl));
		exchange(cmd);
	}

	void poll(uint32_t now_ms)
	{
		if (now_ms - last_poll >= 200) {
			last_poll = now_ms;
			exchange("vid");
		}
	}

	void draw()
	{
		ImGui::SetNextWindowPos(ImVec2(40, 420), ImGuiCond_FirstUseEver);
		ImGui::Begin("Video");
		if (!connected) {
			ImGui::TextDisabled("R5 core 1 not available (firmware or PL not up)");
			ImGui::End();
			return;
		}

		uint32_t c = ctrl;
		static const char *patterns[] = { "Colour bars + ramp", "Checkerboard", "Grid", "Flat grey" };
		int pattern = static_cast<int>(c & 3);
		bool square = !(c & (1u << 3));
		int speed = static_cast<int>((c >> 4) & 0xf);
		float rgb[3] = { ((c >> 24) & 0xff) / 255.0f, ((c >> 16) & 0xff) / 255.0f,
				 ((c >> 8) & 0xff) / 255.0f };

		bool changed = false;
		changed |= ImGui::Combo("pattern", &pattern, patterns, IM_ARRAYSIZE(patterns));
		changed |= ImGui::Checkbox("square", &square);
		changed |= ImGui::SliderInt("speed", &speed, 0, 15);
		changed |= ImGui::ColorEdit3("square colour", rgb);
		if (changed) {
			auto byte = [](float f) { return static_cast<uint32_t>(f * 255.0f + 0.5f) & 0xff; };
			c = static_cast<uint32_t>(pattern) | (square ? 0u : 1u << 3) |
			    static_cast<uint32_t>(speed) << 4 |
			    byte(rgb[0]) << 24 | byte(rgb[1]) << 16 | byte(rgb[2]) << 8;
			set(c);
		}

		uint32_t st = status;
		ImGui::Separator();
		ImGui::Text("square at %4u, %4u  moving %s%s", st & 0xfff, (st >> 12) & 0x7ff,
			    (st >> 24) & 1 ? "down" : "up", (st >> 23) & 1 ? "-right" : "-left");
		ImGui::Text("frame %3u (mod 128), ctrl 0x%08x", st >> 25, static_cast<unsigned int>(ctrl));
		ImGui::End();
	}
};

// "Power off..." with its confirmation; true once confirmed
bool power_off_button()
{
	bool confirmed = false;
	if (ImGui::Button("Power off..."))
		ImGui::OpenPopup("Power off?");
	if (ImGui::BeginPopupModal("Power off?", nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
		ImGui::Text("Shut down the board?");
		if (ImGui::Button("Power off"))
			confirmed = true;
		ImGui::SameLine();
		if (ImGui::Button("Cancel"))
			ImGui::CloseCurrentPopup();
		ImGui::EndPopup();
	}
	return confirmed;
}

// The lines a command prints, each split at tabs
static std::vector<std::vector<std::string>> command_lines(const char *cmd)
{
	std::vector<std::vector<std::string>> lines;
	FILE *p = popen(cmd, "r");
	if (!p)
		return lines;
	char line[1024];
	while (std::fgets(line, sizeof(line), p)) {
		std::string l(line);
		while (!l.empty() && (l.back() == '\n' || l.back() == '\r'))
			l.pop_back();
		std::vector<std::string> f;
		size_t a = 0, b;
		while ((b = l.find('\t', a)) != std::string::npos) {
			f.push_back(l.substr(a, b - a));
			a = b + 1;
		}
		f.push_back(l.substr(a));
		lines.push_back(f);
	}
	pclose(p);
	return lines;
}

// The machines (pc-machine, /usr/share/pc/machine.sh): which one runs, and
// switching to another, which reloads the PL with its bitstream and
// restarts the PC
struct Machines {
	struct Entry {
		std::string id, name, missing;
		bool selected = false;
	};
	std::vector<Entry> list;
	Entry pending;
	bool ask = false;
	std::string status;
	uint32_t loaded_ms = 0;

	// pc-machine's list: "*" or " ", ID, name, "missing FILE" (tabs)
	void load(uint32_t now_ms)
	{
		loaded_ms = now_ms;
		list.clear();
		for (const std::vector<std::string> &f : command_lines("pc-machine 2>/dev/null")) {
			if (f.size() < 3 || f[1].find('\'') != std::string::npos)
				continue;
			Entry e;
			e.selected = f[0] == "*";
			e.id = f[1];
			e.name = f[2];
			if (f.size() > 3 && f[3].rfind("missing ", 0) == 0)
				e.missing = f[3].substr(8);
			list.push_back(e);
		}
	}

	const Entry *current() const
	{
		for (const Entry &e : list)
			if (e.selected)
				return &e;
		return nullptr;
	}

	void draw(float label_w)
	{
		ImGui::Text("Machine");
		ImGui::SameLine(label_w);
		const Entry *cur = nullptr;
		for (const Entry &e : list)
			if (e.selected)
				cur = &e;
		ImGui::SetNextItemWidth(ImGui::GetFontSize() * 20);
		if (ImGui::BeginCombo("##machine", cur ? cur->name.c_str() : "(none)")) {
			for (const Entry &e : list) {
				ImGui::BeginDisabled(!e.missing.empty());
				if (ImGui::Selectable(e.name.c_str(), e.selected) && !e.selected) {
					pending = e;
					ask = true;
				}
				ImGui::EndDisabled();
				if (!e.missing.empty() && ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled))
					ImGui::SetTooltip("needs %s", e.missing.c_str());
			}
			ImGui::EndCombo();
		}
		if (ask) {
			ImGui::OpenPopup("Switch machine?");
			ask = false;
		}
		if (ImGui::BeginPopupModal("Switch machine?", nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
			ImGui::Text("Switch to %s?", pending.name.c_str());
			ImGui::Text("The PC restarts; unsaved work in it is lost.");
			if (ImGui::Button("Switch")) {
				// In the background: it stops pc-run (this menu goes) and
				// reloads the PL
				std::string cmd = "pc-machine '" + pending.id +
						  "' </dev/null >/var/log/pc-machine.log 2>&1 &";
				status = std::system(cmd.c_str()) == 0 ? "Switching to " + pending.name + "..."
								       : "pc-machine failed";
				ImGui::CloseCurrentPopup();
			}
			ImGui::SameLine();
			if (ImGui::Button("Cancel"))
				ImGui::CloseCurrentPopup();
			ImGui::EndPopup();
		}
		if (!status.empty())
			ImGui::TextDisabled("%s", status.c_str());
	}
};

// Disk images (pc-disk): the selected machine's hard disk, and sharing
// images over SMB (only while the PC does not use them)
struct Disks {
	struct Image {
		std::string name, uses;
		long kb = 0;
		bool floppy = false, open = false, shared = false;
	};
	std::vector<Image> list;
	std::string hd;                 // the machine's hard disk (a path; empty: none)
	std::string pending;            // the image to switch to ("none": no disk)
	bool ask = false;
	std::string status;

	static bool has_word(const std::string &s, const char *w)
	{
		size_t n = std::strlen(w);
		for (size_t a = 0; a < s.size();) {
			size_t b = s.find(' ', a);
			if (b == std::string::npos)
				b = s.size();
			if (s.compare(a, b - a, w) == 0 && b - a == n)
				return true;
			a = b + 1;
		}
		return false;
	}

	// pc-disk's list: name, KB, floppy/disk, uses ("open", "shared", "hd:IDs")
	void load()
	{
		list.clear();
		for (const std::vector<std::string> &f : command_lines("pc-disk 2>/dev/null")) {
			if (f.size() < 3 || f[0].find('\'') != std::string::npos)
				continue;
			Image i;
			i.name = f[0];
			i.kb = std::atol(f[1].c_str());
			i.floppy = f[2] == "floppy";
			if (f.size() > 3)
				i.uses = f[3];
			i.open = has_word(i.uses, "open");
			i.shared = has_word(i.uses, "shared");
			list.push_back(i);
		}
		hd.clear();
		for (const std::vector<std::string> &f : command_lines("pc-disk hd 2>/dev/null"))
			if (!f.empty())
				hd = f[0];
	}

	bool is_shared(const std::string &name) const
	{
		for (const Image &i : list)
			if (i.name == name)
				return i.shared;
		return false;
	}

	// The command's first line of output, or its error
	static std::string run(const std::string &cmd)
	{
		std::vector<std::vector<std::string>> out = command_lines((cmd + " 2>&1").c_str());
		return out.empty() || out[0].empty() ? std::string() : out[0][0];
	}

	void draw(float label_w, const std::string &machine)
	{
		ImGui::Text("Hard disk");
		ImGui::SameLine(label_w);
		std::string shown = hd.empty() ? "(none)" : hd.substr(hd.rfind('/') + 1);
		ImGui::SetNextItemWidth(ImGui::GetFontSize() * 20);
		if (ImGui::BeginCombo("##hd", shown.c_str())) {
			if (ImGui::Selectable("(none)", hd.empty()) && !hd.empty()) {
				pending = "none";
				ask = true;
			}
			for (const Image &i : list) {
				if (i.floppy)
					continue;
				bool cur = !hd.empty() && hd.substr(hd.rfind('/') + 1) == i.name;
				ImGui::BeginDisabled(i.shared);
				char label[300];
				std::snprintf(label, sizeof(label), "%s (%ld MB)%s", i.name.c_str(),
					      i.kb / 1024, i.shared ? " shared" : "");
				if (ImGui::Selectable(label, cur) && !cur) {
					pending = i.name;
					ask = true;
				}
				ImGui::EndDisabled();
			}
			ImGui::EndCombo();
		}
		if (ask) {
			ImGui::OpenPopup("Change hard disk?");
			ask = false;
		}
		if (ImGui::BeginPopupModal("Change hard disk?", nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
			ImGui::Text("Give %s the hard disk %s?", machine.c_str(),
				    pending == "none" ? "(none)" : pending.c_str());
			ImGui::Text("The PC restarts; unsaved work in it is lost.");
			if (ImGui::Button("Change")) {
				// In the background: it restarts pc-run (this menu goes)
				std::string cmd = "pc-disk use '" + pending +
						  "' </dev/null >/var/log/pc-disk.log 2>&1 &";
				status = std::system(cmd.c_str()) == 0 ? "Changing the hard disk..."
								       : "pc-disk failed";
				ImGui::CloseCurrentPopup();
			}
			ImGui::SameLine();
			if (ImGui::Button("Cancel"))
				ImGui::CloseCurrentPopup();
			ImGui::EndPopup();
		}

		if (ImGui::CollapsingHeader("Share disk images (SMB)")) {
			ImGui::TextDisabled("Copy files onto an image from another computer: smb://%s/NAME",
					    "kr260.local");
			ImGui::TextDisabled("Only images the PC is not using; unshare before it uses one.");
			for (const Image &i : list) {
				ImGui::PushID(i.name.c_str());
				ImGui::TextUnformatted(i.name.c_str());
				ImGui::SameLine(ImGui::GetFontSize() * 14);
				if (i.shared) {
					if (ImGui::Button("Unshare")) {
						std::string r = run("pc-disk unshare '" + i.name + "'");
						status = r.empty() ? i.name + " unshared" : r;
						load();
					}
				} else {
					ImGui::BeginDisabled(i.open);
					if (ImGui::Button("Share")) {
						std::string r = run("pc-disk share '" + i.name + "'");
						status = r.rfind("pc-disk:", 0) == 0 ? r : "shared as " + r;
						load();
					}
					ImGui::EndDisabled();
					if (i.open)
						ImGui::SameLine(), ImGui::TextDisabled("in use by the PC");
				}
				ImGui::PopID();
			}
		}
		if (!status.empty())
			ImGui::TextDisabled("%s", status.c_str());
	}
};

// The emulated PC's menu, through pc-run's control socket
struct PcMenu {
	static constexpr const char *IMAGE_DIR = "/data/pc/images";

	PcLink link{"/run/pc-run.sock"};
	Machines machines;
	Disks disks;
	std::vector<std::string> floppy_images;     // paths in IMAGE_DIR
	std::vector<std::string> cd_images;         // .iso and .cue files in IMAGE_DIR
	bool was_open = false;
	std::string bitstream;                      // what S80pl loaded: file, MD5, date
	std::string os_version;                     // the image's commit and build time

	static std::string first_line(const char *path)
	{
		char buf[256] = "";
		if (FILE *f = std::fopen(path, "r")) {
			if (!std::fgets(buf, sizeof buf, f))
				buf[0] = 0;
			std::fclose(f);
		}
		std::string s = buf;
		while (!s.empty() && (s.back() == '\n' || s.back() == '\r'))
			s.pop_back();
		return s;
	}

	static std::string base_name(const std::string &path)
	{
		size_t slash = path.rfind('/');
		return slash == std::string::npos ? path : path.substr(slash + 1);
	}

	static bool has_suffix(const std::string &name, const char *suffix)
	{
		size_t n = std::strlen(suffix);
		if (name.size() < n)
			return false;
		for (size_t i = 0; i < n; i++)
			if (std::tolower((unsigned char)name[name.size() - n + i]) != suffix[i])
				return false;
		return true;
	}

	// Floppy images: the files whose size is that of a floppy format; CD
	// images: .iso files and .cue sheets
	void scan()
	{
		static const long kb[] = { 160, 180, 320, 360, 720, 1200, 1440, 2880 };
		floppy_images.clear();
		cd_images.clear();
		DIR *d = opendir(IMAGE_DIR);
		if (!d)
			return;
		while (dirent *e = readdir(d)) {
			std::string path = std::string(IMAGE_DIR) + "/" + e->d_name;
			struct stat st;
			if (e->d_name[0] == '.' || stat(path.c_str(), &st) || !S_ISREG(st.st_mode))
				continue;
			// (not the shared ones: Linux writes to those)
			if (std::find(std::begin(kb), std::end(kb), st.st_size / 1024) != std::end(kb) &&
			    st.st_size % 1024 == 0 && !disks.is_shared(e->d_name))
				floppy_images.push_back(path);
			if (has_suffix(e->d_name, ".iso") || has_suffix(e->d_name, ".cue"))
				cd_images.push_back(path);
		}
		closedir(d);
		std::sort(floppy_images.begin(), floppy_images.end());
		std::sort(cd_images.begin(), cd_images.end());
	}

	// Returns true when power off was confirmed
	bool draw(const ImGuiIO &io)
	{
		bool opening = !was_open;
		was_open = true;
		if (opening) {
			machines.load(SDL_GetTicks());
			disks.load();
			disks.status.clear();
			scan();
			machines.status.clear();
			link.clear_error();
			bitstream = first_line("/run/pc-bitstream");
			os_version = first_line("/etc/pc-version");
			ImGui::SetNextWindowFocus();
		}
		ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.5f),
					ImGuiCond_Always, ImVec2(0.5f, 0.5f));
		ImGui::Begin("PC", nullptr,
			     ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse |
				     ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings);
		const float label_w = ImGui::CalcTextSize("Hard disk 0  ").x;
		for (int d = 0; d < link.floppies(); d++) {
			ImGui::PushID(d);
			ImGui::Text("Floppy %c", 'A' + d);
			ImGui::SameLine(label_w);
			const std::string &cur = link.image(d);
			std::string shown = cur.empty() ? "(empty)" : base_name(cur);
			if (link.read_only(d))
				shown += " (read-only)";
			ImGui::SetNextItemWidth(ImGui::GetFontSize() * 20);
			if (ImGui::BeginCombo("##image", shown.c_str())) {
				if (floppy_images.empty())
					ImGui::TextDisabled("no floppy images in %s", IMAGE_DIR);
				for (const std::string &img : floppy_images)
					if (ImGui::Selectable(base_name(img).c_str(), img == cur))
						link.insert(d, img);
				ImGui::EndCombo();
			}
			ImGui::SameLine();
			ImGui::BeginDisabled(cur.empty());
			if (ImGui::Button("Eject"))
				link.eject(d);
			ImGui::EndDisabled();
			ImGui::PopID();
		}
		if (link.has_cd()) {
			ImGui::PushID("cd");
			ImGui::Text("CD-ROM");
			ImGui::SameLine(label_w);
			const std::string &cur = link.image(PcLink::CD);
			ImGui::SetNextItemWidth(ImGui::GetFontSize() * 20);
			if (ImGui::BeginCombo("##image", cur.empty() ? "(empty)" : base_name(cur).c_str())) {
				if (cd_images.empty())
					ImGui::TextDisabled("no .iso or .cue files in %s", IMAGE_DIR);
				// (choosing the disc in the drive puts it in again: the
				// machine sees a disc change)
				for (const std::string &img : cd_images)
					if (ImGui::Selectable(base_name(img).c_str(), img == cur))
						link.insert(PcLink::CD, img);
				ImGui::EndCombo();
			}
			ImGui::SameLine();
			ImGui::BeginDisabled(cur.empty());
			if (ImGui::Button("Eject"))
				link.eject(PcLink::CD);
			ImGui::EndDisabled();
			ImGui::PopID();
		}
		// Hard disk 0 is the machine's (Disks); any others as pc-run has them
		for (int d = 3; d < PcLink::CD; d++) {
			if (link.image(d).empty())
				continue;
			ImGui::Text("Hard disk %d", d - 2);
			ImGui::SameLine(label_w);
			ImGui::TextUnformatted(base_name(link.image(d)).c_str());
		}
		machines.draw(label_w);
		const Machines::Entry *m = machines.current();
		disks.draw(label_w, m ? m->name : std::string("the machine"));
		ImGui::Text("Monitor");
		ImGui::SameLine(label_w);
		int monitor = link.composite() ? 1 : 0;
		bool changed = ImGui::RadioButton("RGB", &monitor, 0);
		ImGui::SameLine();
		changed |= ImGui::RadioButton("Composite (TV)", &monitor, 1);
		if (changed)
			link.set_composite(monitor == 1);
		if (link.composite()) {
			int sat = link.saturation(), hue = link.hue();
			ImGui::SetNextItemWidth(ImGui::GetFontSize() * 12);
			bool pic = ImGui::SliderInt("Saturation", &sat, 0, 300, "%d %%");
			ImGui::SetNextItemWidth(ImGui::GetFontSize() * 12);
			pic |= ImGui::SliderInt("Hue", &hue, -60, 60, "%d deg");
			ImGui::SameLine();
			if (ImGui::Button("Default")) {
				sat = 100;
				hue = 0;
				pic = true;
			}
			if (pic)
				link.set_picture(sat, hue);
		}
		ImGui::Text("Display");
		ImGui::SameLine(label_w);
		bool vga_only = link.vga_only();
		if (ImGui::Checkbox("VGA only (hide the Voodoo)", &vga_only))
			link.set_vga_only(vga_only);
		if (!link.last_error().empty())
			ImGui::TextColored(ImVec4(1.0f, 0.4f, 0.4f, 1.0f), "%s", link.last_error().c_str());

		// Which bitstream and image run (the bitstream's path shortened to
		// its file name)
		ImGui::Text("Bitstream");
		ImGui::SameLine(label_w);
		ImGui::TextDisabled("%s", bitstream.empty() ? "(unknown)" : base_name(bitstream).c_str());
		ImGui::Text("Image");
		ImGui::SameLine(label_w);
		ImGui::TextDisabled("%s", os_version.empty() ? "(unknown)" : os_version.c_str());

		ImGui::Separator();
		if (ImGui::Button("Back to the PC (Menu key, Scroll Lock)"))
			link.set_menu(false);
		ImGui::SameLine();
		if (ImGui::Button("Reset..."))
			ImGui::OpenPopup("Reset?");
		if (ImGui::BeginPopupModal("Reset?", nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
			ImGui::Text("Reset the PC? Unsaved work in it is lost.");
			if (ImGui::Button("Reset")) {
				link.reset();
				link.set_menu(false);
				ImGui::CloseCurrentPopup();
			}
			ImGui::SameLine();
			if (ImGui::Button("Cancel"))
				ImGui::CloseCurrentPopup();
			ImGui::EndPopup();
		}
		ImGui::SameLine();
		bool power_off = power_off_button();
		ImGui::End();
		return power_off;
	}
};

} // namespace

int main(int, char **)
{
	SDL_SetHint(SDL_HINT_VIDEODRIVER, "kmsdrm");
	if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_TIMER | SDL_INIT_EVENTS) != 0) {
		std::fprintf(stderr, "SDL_Init: %s\n", SDL_GetError());
		return 1;
	}

	SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 2);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
	SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
	SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 8);

	SDL_DisplayMode mode;
	SDL_GetDesktopDisplayMode(0, &mode);
	SDL_Window *window = SDL_CreateWindow("kr260-ui", 0, 0, mode.w, mode.h,
					      SDL_WINDOW_OPENGL | SDL_WINDOW_FULLSCREEN);
	if (!window) {
		std::fprintf(stderr, "SDL_CreateWindow: %s\n", SDL_GetError());
		return 1;
	}
	SDL_GLContext gl = SDL_GL_CreateContext(window);
	if (!gl) {
		std::fprintf(stderr, "SDL_GL_CreateContext: %s\n", SDL_GetError());
		return 1;
	}
	SDL_GL_MakeCurrent(window, gl);
	SDL_GL_SetSwapInterval(1);
	std::printf("%dx%d@%dHz, GL_RENDERER: %s\n", mode.w, mode.h, mode.refresh_rate,
		    glGetString(GL_RENDERER));

	IMGUI_CHECKVERSION();
	ImGui::CreateContext();
	ImGuiIO &io = ImGui::GetIO();
	io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard;
	io.IniFilename = nullptr;
	// KMS has no hardware cursor plane here; let ImGui draw it
	io.MouseDrawCursor = true;

	ImGui::StyleColorsDark();
	ImGuiStyle &style = ImGui::GetStyle();
	style.ScaleAllSizes(1.5f);
	style.FontScaleDpi = 1.5f;

	ImGui_ImplSDL2_InitForOpenGL(window, gl);
	ImGui_ImplOpenGL3_Init("#version 100");

	// Fully transparent: the PL video shows through outside the UI windows
	ImVec4 clear = ImVec4(0.10f, 0.12f, 0.16f, 0.00f);
	VideoControl video;
	PcMenu pc;
	bool show_demo = false;
	bool running = true;
	bool power_off = false;
	bool hidden = false;            // a fully transparent frame is up
	while (running) {
		pc.link.poll(SDL_GetTicks());
		const bool pc_mode = pc.link.connected();

		SDL_Event ev;
		while (SDL_PollEvent(&ev)) {
			ImGui_ImplSDL2_ProcessEvent(&ev);
			if (ev.type == SDL_QUIT)
				running = false;
			// Inside an ImGui popup, Esc closes the popup instead
			bool key = ev.type == SDL_KEYDOWN && !ev.key.repeat;
			bool in_popup = ImGui::GetCurrentContext() &&
					ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId);
			if (key && pc_mode && pc.link.menu() &&
			    (ev.key.keysym.sym == SDLK_APPLICATION || ev.key.keysym.sym == SDLK_SCROLLLOCK ||
			     (ev.key.keysym.sym == SDLK_ESCAPE && !in_popup)))
				pc.link.set_menu(false);
			else if (key && !pc_mode && ev.key.keysym.sym == SDLK_ESCAPE && !in_popup)
				running = false;
		}

		// The PC has the screen: show nothing (the PL video), and idle
		if (pc_mode && !pc.link.menu()) {
			pc.was_open = false;
			if (!hidden) {
				glClearColor(0, 0, 0, 0);
				glClear(GL_COLOR_BUFFER_BIT);
				SDL_GL_SwapWindow(window);
				hidden = true;
			}
			SDL_Delay(20);
			continue;
		}
		hidden = false;

		ImGui_ImplOpenGL3_NewFrame();
		ImGui_ImplSDL2_NewFrame();
		ImGui::NewFrame();

		if (pc_mode) {
			if (pc.draw(io)) {
				power_off = true;
				running = false;
			}
			ImGui::Render();
			glViewport(0, 0, static_cast<int>(io.DisplaySize.x),
				   static_cast<int>(io.DisplaySize.y));
			glClearColor(0, 0, 0, 0);
			glClear(GL_COLOR_BUFFER_BIT);
			ImGui_ImplOpenGL3_RenderDrawData(ImGui::GetDrawData());
			SDL_GL_SwapWindow(window);
			continue;
		}

		ImGui::SetNextWindowPos(ImVec2(40, 40), ImGuiCond_FirstUseEver);
		ImGui::Begin("KR260");
		ImGui::Text("%.0fx%.0f, %.1f FPS (%.2f ms)", io.DisplaySize.x, io.DisplaySize.y,
			    io.Framerate, 1000.0f / io.Framerate);
		ImGui::Text("GL: %s", reinterpret_cast<const char *>(glGetString(GL_RENDERER)));
		ImGui::ColorEdit4("background", &clear.x);
		ImGui::TextDisabled("background alpha < 1 shows the PL video");
		ImGui::Checkbox("ImGui demo window", &show_demo);
		if (ImGui::Button("Quit"))
			running = false;
		ImGui::SameLine();
		if (power_off_button()) {
			power_off = true;
			running = false;
		}
		ImGui::End();
		if (show_demo)
			ImGui::ShowDemoWindow(&show_demo);

		video.poll(SDL_GetTicks());
		video.draw();

		// No PC running (stopped, starting, or a machine that did not
		// start): the machine selector
		if (SDL_GetTicks() - pc.machines.loaded_ms > 2000)
			pc.machines.load(SDL_GetTicks());
		ImGui::SetNextWindowPos(ImVec2(40, 260), ImGuiCond_FirstUseEver);
		ImGui::Begin("PC");
		ImGui::TextDisabled("The PC is not running (pc-run, /var/log/pc-run.log)");
		pc.machines.draw(ImGui::CalcTextSize("Machine  ").x);
		ImGui::End();

		ImGui::Render();
		glViewport(0, 0, static_cast<int>(io.DisplaySize.x),
			   static_cast<int>(io.DisplaySize.y));
		glClearColor(clear.x * clear.w, clear.y * clear.w, clear.z * clear.w, clear.w);
		glClear(GL_COLOR_BUFFER_BIT);
		ImGui_ImplOpenGL3_RenderDrawData(ImGui::GetDrawData());
		SDL_GL_SwapWindow(window);
	}

	ImGui_ImplOpenGL3_Shutdown();
	ImGui_ImplSDL2_Shutdown();
	ImGui::DestroyContext();
	SDL_GL_DeleteContext(gl);
	SDL_DestroyWindow(window);
	SDL_Quit();

	if (power_off) {
		// Display released above; init's shutdown (rcK) does the rest
		execl("/sbin/poweroff", "poweroff", static_cast<char *>(nullptr));
		std::perror("poweroff");
		return 1;
	}
	return 0;
}
