// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

// Runs games on the core without a window and does the steps that stdin
// gives, one for each line:
//
//   start <game folder>   wait <seconds>      key <usage>
//   down <usage>          up <usage>          mouse <x> <y> <0 or 1>
//   speed <n>             pause               resume
//   audio                 stop                shot <file.bmp>
//   fps                   until <text>        press <usage> <text>
//   sound
//
// "key" is a press and a release with no time between them. "until" waits for
// a new log line that has the text. "press" does the same, and sends the key
// once a second while it waits. "sound" prints the loudest sample that the core
// played since the last "sound", from 0 to 32768.

#include <AudioToolbox/AudioToolbox.h>
#include <dlfcn.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "easyrpg_core.h"

namespace {
	std::mutex frame_mutex;
	std::vector<uint8_t> frame;
	int frame_width = 0;
	int frame_height = 0;
	std::atomic<int> frames{0};

	std::atomic<int> loudest{0};

	std::mutex log_mutex;
	std::condition_variable log_changed;
	std::vector<std::string> log_lines;
	// The number of lines that the steps have looked at.
	size_t log_read = 0;

	void Log(const std::string& line) {
		fprintf(stderr, "%s\n", line.c_str());
		{
			std::lock_guard lock(log_mutex);
			log_lines.push_back(line);
		}
		log_changed.notify_one();
	}

	bool FindNewLine(const std::string& text) {
		while (log_read < log_lines.size()) {
			if (log_lines[log_read++].find(text) != std::string::npos) {
				return true;
			}
		}
		return false;
	}

	bool WaitForLine(const std::string& text, int usage) {
		for (int second = 0; second < 60; ++second) {
			if (usage) {
				easyrpg_inject_key(usage, 1);
				easyrpg_inject_key(usage, 0);
			}
			std::unique_lock lock(log_mutex);
			if (log_changed.wait_for(lock, std::chrono::seconds(1), [&text] { return FindNewLine(text); })) {
				return true;
			}
		}
		return false;
	}

	void OnFrame(const void* pixels, int width, int height, size_t bytes_per_row, void*) {
		std::lock_guard lock(frame_mutex);
		frame.resize(static_cast<size_t>(width) * height * 4);
		for (int y = 0; y < height; ++y) {
			std::copy_n(static_cast<const uint8_t*>(pixels) + y * bytes_per_row, width * 4,
				frame.data() + static_cast<size_t>(y) * width * 4);
		}
		frame_width = width;
		frame_height = height;
		++frames;
	}

	void SaveBmp(const std::string& path) {
		std::lock_guard lock(frame_mutex);
		std::ofstream out(path, std::ios::binary);
		auto put = [&out](uint32_t value, int bytes) {
			for (int i = 0; i < bytes; ++i) {
				out.put(static_cast<char>(value >> (8 * i)));
			}
		};
		out << "BM";
		put(54 + frame.size(), 4);
		put(0, 4);
		put(54, 4);
		put(40, 4);
		put(frame_width, 4);
		put(-frame_height, 4);
		put(1, 2);
		put(32, 2);
		for (int i = 0; i < 6; ++i) {
			put(0, 4);
		}
		out.write(reinterpret_cast<const char*>(frame.data()), frame.size());
	}
}

// The linker takes this one for the core too, so the host sees each piece of
// sound on its way to the system.
extern "C" OSStatus AudioQueueEnqueueBuffer(AudioQueueRef queue, AudioQueueBufferRef buffer,
		UInt32 packets, const AudioStreamPacketDescription* descriptions) {
	static const auto enqueue = reinterpret_cast<decltype(&AudioQueueEnqueueBuffer)>(
		dlsym(RTLD_NEXT, "AudioQueueEnqueueBuffer"));
	const auto* samples = static_cast<const int16_t*>(buffer->mAudioData);
	int peak = 0;
	for (size_t i = 0; i < buffer->mAudioDataByteSize / sizeof(int16_t); ++i) {
		peak = std::max(peak, std::abs(int{samples[i]}));
	}
	for (int before = loudest; before < peak && !loudest.compare_exchange_weak(before, peak);) {
	}
	return enqueue(queue, buffer, packets, descriptions);
}

// The names in the core are local, and so is its copy of the flag with which
// AddressSanitizer registers the globals of a program only once. The globals of
// the core are then there twice, which is not an error.
extern "C" const char* __asan_default_options() {
	return "detect_odr_violation=0";
}

int main(int argc, char** argv) {
	if (argc != 3 && argc != 4) {
		fprintf(stderr, "usage: test-host <config folder> <rtp folder or \"\"> [sound font] < steps\n");
		return 2;
	}

	EasyrpgCallbacks callbacks = {};
	callbacks.frame = OnFrame;
	callbacks.paused = [](int request, void*) { Log("[paused " + std::to_string(request) + "]"); };
	callbacks.ended = [](const char* error, void*) { Log(std::string("[ended] ") + (error ? error : "no error")); };
	callbacks.log = [](const char* line, void*) { Log(line); };

	int result = 0;
	std::string line;
	while (result == 0 && std::getline(std::cin, line)) {
		std::istringstream words(line);
		std::string step;
		words >> step;
		if (step == "start") {
			std::string folder;
			std::getline(words >> std::ws, folder);
			const EasyrpgGame game = {folder.c_str(), argv[1], *argv[2] ? argv[2] : nullptr, argv[3]};
			fprintf(stderr, "[start %d] %s\n", easyrpg_start(&game, &callbacks), folder.c_str());
		} else if (step == "wait") {
			double seconds = 0;
			words >> seconds;
			const int before = frames;
			std::this_thread::sleep_for(std::chrono::duration<double>(seconds));
			fprintf(stderr, "[wait] %d pictures in %.1f s\n", frames - before, seconds);
		} else if (step == "key" || step == "down" || step == "up") {
			int usage = 0;
			words >> usage;
			if (step != "up") {
				easyrpg_inject_key(usage, 1);
			}
			if (step != "down") {
				easyrpg_inject_key(usage, 0);
			}
		} else if (step == "until" || step == "press") {
			int usage = 0;
			if (step == "press") {
				words >> usage;
			}
			std::string text;
			std::getline(words >> std::ws, text);
			if (!WaitForLine(text, usage)) {
				fprintf(stderr, "no new log line has: %s\n", text.c_str());
				result = 1;
			}
		} else if (step == "mouse") {
			int x = 0, y = 0, pressed = 0;
			words >> x >> y >> pressed;
			easyrpg_inject_mouse(x, y, pressed);
		} else if (step == "speed") {
			int speed = 1;
			words >> speed;
			easyrpg_set_speed(speed);
		} else if (step == "pause") {
			fprintf(stderr, "[pause %d]\n", easyrpg_pause());
		} else if (step == "resume") {
			easyrpg_resume();
		} else if (step == "audio") {
			easyrpg_restart_audio();
		} else if (step == "stop") {
			easyrpg_stop();
			fprintf(stderr, "[stopped]\n");
		} else if (step == "shot") {
			std::string path;
			std::getline(words >> std::ws, path);
			SaveBmp(path);
		} else if (step == "sound") {
			fprintf(stderr, "[sound] %d\n", loudest.exchange(0));
		} else if (step == "fps") {
			fprintf(stderr, "[fps] %.1f\n", easyrpg_fps());
		} else if (!step.empty() && step[0] != '#') {
			fprintf(stderr, "unknown step: %s\n", step.c_str());
			result = 2;
		}
	}
	easyrpg_stop();
	return result;
}
