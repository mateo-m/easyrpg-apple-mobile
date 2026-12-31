// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

// Runs games on the core without a window and does the steps that stdin
// gives, one for each line:
//
//   start <game folder>   wait <seconds>      key <usage>
//   down <usage>          up <usage>          mouse <x> <y> <0 or 1>
//   speed <n>             pause               resume
//   audio                 stop                shot <file.bmp>
//   fps
//
// "key" is a press and a release with no time between them.

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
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

int main(int argc, char** argv) {
	if (argc != 3) {
		fprintf(stderr, "usage: test-host <config folder> <rtp folder or \"\"> < steps\n");
		return 2;
	}

	EasyrpgCallbacks callbacks = {};
	callbacks.frame = OnFrame;
	callbacks.paused = [](int request, void*) { fprintf(stderr, "[paused %d]\n", request); };
	callbacks.ended = [](const char* error, void*) { fprintf(stderr, "[ended] %s\n", error ? error : "no error"); };
	callbacks.log = [](const char* line, void*) { fprintf(stderr, "%s\n", line); };

	std::string line;
	while (std::getline(std::cin, line)) {
		std::istringstream words(line);
		std::string step;
		words >> step;
		if (step == "start") {
			std::string folder;
			std::getline(words >> std::ws, folder);
			const EasyrpgGame game = {folder.c_str(), argv[1], *argv[2] ? argv[2] : nullptr};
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
		} else if (step == "fps") {
			fprintf(stderr, "[fps] %.1f\n", easyrpg_fps());
		} else if (!step.empty() && step[0] != '#') {
			fprintf(stderr, "unknown step: %s\n", step.c_str());
			return 2;
		}
	}
	easyrpg_stop();
	return 0;
}
