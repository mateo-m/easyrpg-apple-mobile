// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

#include "host_audio.h"

#include <AudioToolbox/AudioToolbox.h>

#include "output.h"

namespace {
	constexpr int kSampleRate = 48000;
	constexpr int kChannels = 2;
	constexpr int kBytesPerFrame = kChannels * sizeof(int16_t);
	constexpr int kBuffers = 3;
	constexpr int kBufferBytes = 1024 * kBytesPerFrame;
}

HostAudio::HostAudio(const Game_ConfigAudio& cfg) : GenericAudio(cfg) {
	SetFormat(kSampleRate, AudioDecoder::Format::S16, kChannels);

	AudioStreamBasicDescription format = {};
	format.mSampleRate = kSampleRate;
	format.mFormatID = kAudioFormatLinearPCM;
	format.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
	format.mBytesPerPacket = kBytesPerFrame;
	format.mFramesPerPacket = 1;
	format.mBytesPerFrame = kBytesPerFrame;
	format.mChannelsPerFrame = kChannels;
	format.mBitsPerChannel = 16;

	OSStatus status = AudioQueueNewOutput(&format, FillBuffer, this, nullptr, nullptr, 0, &queue);
	if (status != noErr) {
		queue = nullptr;
		Output::Debug("Sound output is off: AudioQueueNewOutput gave {}", status);
		return;
	}
	for (int i = 0; i < kBuffers; ++i) {
		AudioQueueBufferRef buffer = nullptr;
		if (AudioQueueAllocateBuffer(queue, kBufferBytes, &buffer) == noErr) {
			FillBuffer(this, queue, buffer);
		}
	}
	Resume();
}

HostAudio::~HostAudio() {
	if (queue) {
		// Waits for the callback, so the decoders outlive the last use.
		AudioQueueDispose(queue, true);
	}
}

void HostAudio::FillBuffer(void* self, AudioQueueRef queue, AudioQueueBufferRef buffer) {
	auto* audio = static_cast<HostAudio*>(self);
	audio->LockMutex();
	audio->Decode(static_cast<uint8_t*>(buffer->mAudioData), kBufferBytes);
	audio->UnlockMutex();
	buffer->mAudioDataByteSize = kBufferBytes;
	AudioQueueEnqueueBuffer(queue, buffer, 0, nullptr);
}

void HostAudio::BGM_Play(Filesystem_Stream::InputStream stream, int volume, int pitch, int fadein, int balance) {
	std::lock_guard lock(mutex);
	GenericAudio::BGM_Play(std::move(stream), volume, pitch, fadein, balance);
}

void HostAudio::BGM_Pause() {
	std::lock_guard lock(mutex);
	GenericAudio::BGM_Pause();
}

void HostAudio::BGM_Resume() {
	std::lock_guard lock(mutex);
	GenericAudio::BGM_Resume();
}

bool HostAudio::BGM_PlayedOnce() const {
	std::lock_guard lock(mutex);
	return GenericAudio::BGM_PlayedOnce();
}

bool HostAudio::BGM_IsPlaying() const {
	std::lock_guard lock(mutex);
	return GenericAudio::BGM_IsPlaying();
}

void HostAudio::SE_Play(std::unique_ptr<AudioSeCache> se, int volume, int pitch, int balance) {
	std::lock_guard lock(mutex);
	GenericAudio::SE_Play(std::move(se), volume, pitch, balance);
}

void HostAudio::SE_Stop() {
	std::lock_guard lock(mutex);
	GenericAudio::SE_Stop();
}

void HostAudio::LockMutex() const {
	mutex.lock();
}

void HostAudio::UnlockMutex() const {
	mutex.unlock();
}

void HostAudio::Pause() {
	if (queue) {
		AudioQueuePause(queue);
	}
}

void HostAudio::Resume() {
	if (!queue) {
		return;
	}
	OSStatus status = AudioQueueStart(queue, nullptr);
	if (status != noErr) {
		Output::Debug("AudioQueueStart gave {}", status);
	}
}
