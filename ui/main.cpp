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
// monitor, reset), and Menu or Esc gives the input back to the PC. Without
// pc-run, the UI shows its own windows: the "Video" window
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
#include <cstdint>
#include <cstdio>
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

// The emulated PC's menu, through pc-run's control socket
struct PcMenu {
	static constexpr const char *IMAGE_DIR = "/data/pc/images";

	PcLink link{"/run/pc-run.sock"};
	std::vector<std::string> floppy_images;     // paths in IMAGE_DIR
	bool was_open = false;

	static std::string base_name(const std::string &path)
	{
		size_t slash = path.rfind('/');
		return slash == std::string::npos ? path : path.substr(slash + 1);
	}

	// Floppy images: the files whose size is that of a floppy format
	void scan()
	{
		static const long kb[] = { 160, 180, 320, 360, 720, 1200, 1440, 2880 };
		floppy_images.clear();
		DIR *d = opendir(IMAGE_DIR);
		if (!d)
			return;
		while (dirent *e = readdir(d)) {
			std::string path = std::string(IMAGE_DIR) + "/" + e->d_name;
			struct stat st;
			if (e->d_name[0] == '.' || stat(path.c_str(), &st) || !S_ISREG(st.st_mode))
				continue;
			if (std::find(std::begin(kb), std::end(kb), st.st_size / 1024) != std::end(kb) &&
			    st.st_size % 1024 == 0)
				floppy_images.push_back(path);
		}
		closedir(d);
		std::sort(floppy_images.begin(), floppy_images.end());
	}

	// Returns true when power off was confirmed
	bool draw(const ImGuiIO &io)
	{
		bool opening = !was_open;
		was_open = true;
		if (opening) {
			scan();
			link.clear_error();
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
		for (int d = 2; d < PcLink::DRIVES; d++) {
			if (link.image(d).empty())
				continue;
			ImGui::Text("Hard disk %d", d - 2);
			ImGui::SameLine(label_w);
			ImGui::TextUnformatted(base_name(link.image(d)).c_str());
		}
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
		if (!link.last_error().empty())
			ImGui::TextColored(ImVec4(1.0f, 0.4f, 0.4f, 1.0f), "%s", link.last_error().c_str());

		ImGui::Separator();
		if (ImGui::Button("Back to the PC (Menu key)"))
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
			    (ev.key.keysym.sym == SDLK_APPLICATION ||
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
