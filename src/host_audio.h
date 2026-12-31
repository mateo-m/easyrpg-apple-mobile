// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

#ifndef HOST_AUDIO_H
#define HOST_AUDIO_H

#include <mutex>

#include "audio_generic.h"

// AudioToolbox.h has a Point and a Rect of its own, so only host_audio.cpp
// includes it.
struct OpaqueAudioQueue;
struct AudioQueueBuffer;

class HostAudio final : public GenericAudio {
public:
	explicit HostAudio(const Game_ConfigAudio& cfg);
	~HostAudio() override;

	// GenericAudio starts and pauses sounds without its lock, while the audio
	// thread reads the same fields. These take the lock around it.
	void BGM_Play(Filesystem_Stream::InputStream stream, int volume, int pitch, int fadein, int balance) override;
	void BGM_Pause() override;
	void BGM_Resume() override;
	bool BGM_PlayedOnce() const override;
	bool BGM_IsPlaying() const override;
	void SE_Play(std::unique_ptr<AudioSeCache> se, int volume, int pitch, int balance) override;
	void SE_Stop() override;

	void LockMutex() const override;
	void UnlockMutex() const override;

	void Pause();
	void Resume();

private:
	static void FillBuffer(void* self, OpaqueAudioQueue* queue, AudioQueueBuffer* buffer);

	// Recursive, because some of the GenericAudio functions above lock again.
	mutable std::recursive_mutex mutex;
	OpaqueAudioQueue* queue = nullptr;
};

#endif
