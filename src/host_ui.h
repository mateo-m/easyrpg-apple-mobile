// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

// The display, the input and the sound of EasyRPG Player for a host that
// calls it through easyrpg_core.h.
#ifndef HOST_UI_H
#define HOST_UI_H

#include <cstdint>
#include <memory>
#include <stdexcept>

#include "baseui.h"

class HostAudio;

class HostUi final : public BaseUi {
public:
	HostUi(int width, int height, const Game_Config& cfg);
	~HostUi() override;

	bool ProcessEvents() override;
	void UpdateDisplay() override;
	AudioInterface& GetAudio() override;

protected:
	void vGetConfig(Game_ConfigVideo& cfg) const override;
	bool vChangeDisplaySurfaceResolution(int new_width, int new_height) override;

private:
	bool CreateSurface(int width, int height);
	void WaitForNextFrame();

	std::unique_ptr<HostAudio> audio;
	uint64_t next_frame = 0;
};

namespace Host {
	// The reason that the game cannot go on. The game thread catches it.
	struct Failure : std::runtime_error {
		using runtime_error::runtime_error;
	};

	// How many times faster than normal the game runs.
	int GetSpeed();
}

#endif
