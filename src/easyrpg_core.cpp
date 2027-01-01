// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

#include "easyrpg_core.h"

#include <array>
#include <atomic>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <exception>
#include <mach/mach_time.h>
#include <mutex>
#include <optional>
#include <pthread.h>
#include <string>
#include <variant>
#include <vector>

#include <lcf/data.h>

#include "async_handler.h"
#include "audio_midi.h"
#include "audio_secache.h"
#include "bitmap.h"
#include "font.h"
#include "game_clock.h"
#include "graphics.h"
#include "host_audio.h"
#include "host_ui.h"
#include "input.h"
#include "output.h"
#include "player.h"
#include "scene.h"
#include "scene_logo.h"
#include "transition.h"

namespace {
	struct KeyEvent {
		Input::Keys::InputKey key;
		bool pressed;
	};
	struct MouseEvent {
		int x;
		int y;
		bool pressed;
	};
	using Event = std::variant<KeyEvent, MouseEvent>;

	// What the threads of the host share with the game thread.
	struct Shared {
		std::mutex mutex;
		std::condition_variable wake;
		std::deque<Event> events;
		bool pause = false;
		int pause_request = 0;
		bool stop = false;
		bool restart_audio = false;
	};

	Shared shared;
	std::atomic<int> speed{1};
	std::atomic<double> fps{0};

	// easyrpg_start and easyrpg_stop change these under `lifecycle`. The
	// game thread only reads them.
	std::mutex lifecycle;
	std::optional<pthread_t> game_thread;
	std::vector<std::string> arguments;
	EasyrpgCallbacks callbacks = {};

	// Game thread only.
	std::array<int, Input::Keys::KEYS_COUNT> changed_in_frame;
	Game_Clock::time_point fps_since;
	int fps_pictures = 0;

	Input::Keys::InputKey KeyFromUsage(int usage) {
		using namespace Input::Keys;
		if (usage >= 4 && usage <= 29) {
			return static_cast<InputKey>(A + (usage - 4));
		}
		if (usage >= 30 && usage <= 38) {
			return static_cast<InputKey>(N1 + (usage - 30));
		}
		if (usage >= 58 && usage <= 69) {
			return static_cast<InputKey>(F1 + (usage - 58));
		}
		if (usage >= 89 && usage <= 97) {
			return static_cast<InputKey>(KP1 + (usage - 89));
		}
		switch (usage) {
			case 39: return N0;
			case 40: return RETURN;
			case 41: return ESCAPE;
			case 42: return BACKSPACE;
			case 43: return TAB;
			case 44: return SPACE;
			case 47: return LEFT_BRACKET;
			case 48: return RIGHT_BRACKET;
			case 49: return BACKSLASH;
			case 51: return SEMICOLON;
			case 52: return APOSTROPH;
			case 54: return COMMA;
			case 55: return PERIOD;
			case 56: return SLASH;
			case 57: return CAPS_LOCK;
			case 70: return SNAPSHOT;
			case 71: return SCROLL_LOCK;
			case 72: return PAUSE;
			case 73: return INSERT;
			case 74: return HOME;
			case 75: return PGUP;
			case 76: return DEL;
			case 77: return ENDS;
			case 78: return PGDN;
			case 79: return RIGHT;
			case 80: return LEFT;
			case 81: return DOWN;
			case 82: return UP;
			case 83: return NUM_LOCK;
			case 84: return KP_DIVIDE;
			case 85: return KP_MULTIPLY;
			case 86: return KP_SUBTRACT;
			case 87: return KP_ADD;
			case 88: return RETURN;
			case 98: return KP0;
			case 99: return KP_PERIOD;
			case 101: return MENU;
			case 224: return LCTRL;
			case 225: return LSHIFT;
			case 226: return LALT;
			case 227: return LOS;
			case 228: return RCTRL;
			case 229: return RSHIFT;
			case 230: return RALT;
			case 231: return ROS;
			default: return NONE;
		}
	}

	void LogLine(LogLevel level, std::string const& message, LogCallbackUserData) {
		if (callbacks.log) {
			callbacks.log((Output::LogLevelToString(level) + ": " + message).c_str(), callbacks.userdata);
		}
	}

	void RunGame() {
		// The Player keeps these from the last game.
		Player::screen_width = SCREEN_TARGET_WIDTH;
		Player::screen_height = SCREEN_TARGET_HEIGHT;
		Player::menu_offset_x = 0;
		Player::menu_offset_y = 0;
		Player::message_box_offset_x = 0;
		Player::has_custom_resolution = false;

		Player::Init(arguments);

		// Player::Run without its loop condition, which goes on after
		// Player::Exit when a transition is active.
		Scene::Push(std::make_shared<Scene_Logo>());
		Graphics::UpdateSceneCallback();
		Player::reset_flag = false;
		Game_Clock::ResetFrame(Game_Clock::now());
		while (DisplayUi) {
			Player::MainLoop();
			if (Scene::instance && Scene::instance->type == Scene::GameBrowser) {
				throw Host::Failure{"The folder has no RPG Maker 2000 or 2003 game."};
			}
		}
	}

	void FreeGame() {
		try {
			if (DisplayUi) {
				Scene::PopUntil(Scene::Null);
				Player::Exit();
			}
		} catch (std::exception const& failure) {
			LogLine(LogLevel::Warning, std::string("The game did not close cleanly: ") + failure.what(), nullptr);
			DisplayUi.reset();
		}
		Scene::old_instances.clear();
		Scene::instance_ready = false;
		Transition::instance().Reset();
		AsyncHandler::ClearRequests();
		AudioSeCache::Clear();
		MidiDecoder::Reset();
		lcf::Data::Clear();
		Player::translation.Reset();
		Player::game_title.clear();
		Player::game_title_original.clear();
		Font::ResetDefault();
	}

	void* GameThread(void*) {
		pthread_setname_np("EasyRPG game");
		Output::SetLogCallback(LogLine);
		changed_in_frame.fill(-1);
		fps_since = Game_Clock::now();
		fps_pictures = 0;

		std::optional<std::string> error;
		try {
			RunGame();
		} catch (Host::Failure const& failure) {
			error = failure.what();
		} catch (std::exception const& failure) {
			// liblcf trusts the lengths in a game file, so a damaged file
			// makes a standard container throw.
			LogLine(LogLevel::Error, std::string("Exception: ") + failure.what(), nullptr);
			error = "The game stopped because of an internal error. A damaged game file can cause this.";
		}
		FreeGame();
		fps = 0;

		bool stopped;
		{
			std::lock_guard lock(shared.mutex);
			stopped = shared.stop;
		}
		if (!stopped && callbacks.ended) {
			callbacks.ended(error ? error->c_str() : nullptr, callbacks.userdata);
		}
		return nullptr;
	}

	void StopLocked() {
		if (!game_thread) {
			return;
		}
		{
			std::lock_guard lock(shared.mutex);
			shared.stop = true;
		}
		shared.wake.notify_all();
		pthread_join(*game_thread, nullptr);
		game_thread.reset();
		callbacks = {};
	}
}

int Host::GetSpeed() {
	return speed;
}

HostUi::HostUi(int width, int height, const Game_Config& cfg) : BaseUi(cfg) {
	SetIsFullscreen(true);
	// WaitForNextFrame keeps the frame rate.
	SetFrameRateSynchronized(true);
	mouse_focus = true;
	current_display_mode.bpp = 32;

	// B, G, R, unused in memory.
	const DynamicFormat format(32, 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000, PF::NoAlpha);
	Bitmap::SetFormat(Bitmap::ChooseFormat(format));
	if (!CreateSurface(width, height)) {
		throw Host::Failure{"There is not enough memory for the picture."};
	}
	audio = std::make_unique<HostAudio>(cfg.audio);
}

HostUi::~HostUi() = default;

AudioInterface& HostUi::GetAudio() {
	return *audio;
}

bool HostUi::CreateSurface(int width, int height) {
	auto surface = Bitmap::Create(width, height, false, current_display_mode.bpp);
	if (!surface) {
		return false;
	}
	main_surface = surface;
	current_display_mode.width = width;
	current_display_mode.height = height;
	return true;
}

bool HostUi::vChangeDisplaySurfaceResolution(int new_width, int new_height) {
	return CreateSurface(new_width, new_height);
}

void HostUi::vGetConfig(Game_ConfigVideo& cfg) const {
	cfg.renderer.Lock("Host");
	cfg.game_resolution.SetOptionVisible(true);
}

bool HostUi::ProcessEvents() {
	std::unique_lock lock(shared.mutex);

	if (shared.pause && !shared.stop) {
		lock.unlock();
		audio->Pause();
		lock.lock();
		// A resume and a new pause can both come before this thread wakes,
		// and the new pause needs its own report.
		int reported = 0;
		while (shared.pause && !shared.stop) {
			if (reported == shared.pause_request) {
				shared.wake.wait(lock);
				continue;
			}
			reported = shared.pause_request;
			lock.unlock();
			if (callbacks.paused) {
				callbacks.paused(reported, callbacks.userdata);
			}
			lock.lock();
		}
		if (!shared.stop) {
			audio->Resume();
			shared.restart_audio = false;
			Game_Clock::ResetFrame(Game_Clock::now());
			fps_since = Game_Clock::now();
			fps_pictures = 0;
		}
	}
	if (shared.stop) {
		return false;
	}
	if (shared.restart_audio) {
		shared.restart_audio = false;
		audio->Pause();
		audio->Resume();
	}

	// The game reads the keys once for each game frame. A change of a key
	// waits until the game had a frame to read the last change of it. Without
	// this a short tap is lost, and two fast taps are one long press.
	auto apply = [this](Input::Keys::InputKey key, bool pressed) {
		if (keys[key] == pressed) {
			return true;
		}
		if (changed_in_frame[key] == Player::GetFrames()) {
			return false;
		}
		changed_in_frame[key] = Player::GetFrames();
		keys[key] = pressed;
		return true;
	};
	while (!shared.events.empty()) {
		const Event event = shared.events.front();
		if (auto* key = std::get_if<KeyEvent>(&event)) {
			if (!apply(key->key, key->pressed)) {
				break;
			}
		} else if (auto* mouse = std::get_if<MouseEvent>(&event)) {
			if (!apply(Input::Keys::MOUSE_LEFT, mouse->pressed)) {
				break;
			}
			mouse_pos = {mouse->x, mouse->y};
		}
		shared.events.pop_front();
	}
	return true;
}

void HostUi::UpdateDisplay() {
	if (callbacks.frame) {
		callbacks.frame(main_surface->pixels(), main_surface->width(), main_surface->height(),
			main_surface->pitch(), callbacks.userdata);
	}

	++fps_pictures;
	const auto now = Game_Clock::now();
	const double seconds = std::chrono::duration<double>(now - fps_since).count();
	if (seconds >= 1) {
		fps = fps_pictures / seconds;
		fps_pictures = 0;
		fps_since = now;
	}
	WaitForNextFrame();
}

// The Player's own limit sleeps for a time from the start of the frame, so
// each late wake-up makes the next frame late too. A fixed schedule does not.
void HostUi::WaitForNextFrame() {
	static const uint64_t frame_ticks = [] {
		mach_timebase_info_data_t base;
		mach_timebase_info(&base);
		return uint64_t{1000000000} / 60 * base.denom / base.numer;
	}();
	const uint64_t now = mach_absolute_time();
	next_frame += frame_ticks;
	if (next_frame < now) {
		next_frame = now;
		return;
	}
	mach_wait_until(next_frame);
}

int easyrpg_start(const EasyrpgGame* game, const EasyrpgCallbacks* host_callbacks) {
	std::lock_guard lock(lifecycle);
	StopLocked();

	arguments = {"easyrpg-player", "--project-path", game->gameDir, "--config-path", game->configDir,
		"--rtp-path", game->rtpDir ? game->rtpDir : "",
		// Always there, because the settings file can hold an older path.
		"--soundfont", game->soundFont ? game->soundFont : "",
		// The log goes to the callback.
		"--log-file", "/dev/null"};
	callbacks = *host_callbacks;
	speed = 1;
	{
		std::lock_guard shared_lock(shared.mutex);
		shared.events.clear();
		shared.pause = false;
		shared.stop = false;
		shared.restart_audio = false;
	}

	pthread_attr_t attributes;
	pthread_attr_init(&attributes);
	// The size of a main thread, which the Player expects. Another thread
	// gets 512 KB from the system.
	pthread_attr_setstacksize(&attributes, 8 * 1024 * 1024);
	pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INTERACTIVE, 0);
	pthread_t thread;
	const int failed = pthread_create(&thread, &attributes, GameThread, nullptr);
	pthread_attr_destroy(&attributes);
	if (failed) {
		callbacks = {};
		return -1;
	}
	game_thread = thread;
	return 0;
}

void easyrpg_stop(void) {
	std::lock_guard lock(lifecycle);
	StopLocked();
}

int easyrpg_pause(void) {
	int request;
	{
		std::lock_guard lock(shared.mutex);
		shared.pause = true;
		request = ++shared.pause_request;
	}
	shared.wake.notify_all();
	return request;
}

void easyrpg_resume(void) {
	{
		std::lock_guard lock(shared.mutex);
		shared.pause = false;
	}
	shared.wake.notify_all();
}

void easyrpg_restart_audio(void) {
	std::lock_guard lock(shared.mutex);
	shared.restart_audio = true;
}

void easyrpg_inject_key(int usage, int pressed) {
	const auto key = KeyFromUsage(usage);
	if (key == Input::Keys::NONE) {
		return;
	}
	std::lock_guard lock(shared.mutex);
	shared.events.push_back(KeyEvent{key, pressed != 0});
}

void easyrpg_inject_mouse(int x, int y, int pressed) {
	std::lock_guard lock(shared.mutex);
	shared.events.push_back(MouseEvent{x, y, pressed != 0});
}

void easyrpg_set_speed(int multiplier) {
	speed = multiplier < 1 ? 1 : multiplier;
}

double easyrpg_fps(void) {
	return fps;
}
