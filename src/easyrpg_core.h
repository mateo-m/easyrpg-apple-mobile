// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

// EasyRPG core: runs an RPG Maker 2000 or 2003 game on EasyRPG Player.
//
// libeasyrpg.a defines every name below and no other name. README.md
// lists the system libraries that a host links next to it.
//
// The game runs on a thread of the core. A callback runs on that thread
// unless its comment says otherwise, and must not call easyrpg_start or
// easyrpg_stop.
// Every function is safe from any other thread.
#ifndef EASYRPG_CORE_H
#define EASYRPG_CORE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    // The folder that holds RPG_RT.ldb. The game writes its saves here.
    const char *gameDir;
    // A folder that the core can write to, for the settings of
    // EasyRPG Player.
    const char *configDir;
    // The run-time package (RTP): the pictures and sounds that a game can
    // use without a copy of its own. It can be more than one folder with ':'
    // between them, and then the first folder that has a file wins. NULL when
    // there is none.
    const char *rtpDir;
    // The sound font (.sf2 or .dls) that plays MIDI music. NULL plays it with
    // the small synthesizer in the core, and so does a file that the core
    // cannot read.
    const char *soundFont;
} EasyrpgGame;

typedef struct {
    // A new picture: 4 bytes for each pixel in the order B, G, R, unused.
    // The pixels are valid until the callback returns.
    void (*frame)(const void *pixels, int width, int height, size_t bytesPerRow, void *userdata);
    // The game holds. request is the number that easyrpg_pause returned.
    void (*paused)(int request, void *userdata);
    // The game ended without a call of easyrpg_stop. error is NULL when
    // the game closed itself, or the reason that it cannot go on.
    void (*ended)(const char *error, void *userdata);
    // One line of the log. It can also come from the audio thread.
    void (*log)(const char *line, void *userdata);
    void *userdata;
} EasyrpgCallbacks;

// Starts a game and returns at once. A game that still runs stops first.
// Returns 0, or -1 when the game thread cannot start.
int easyrpg_start(const EasyrpgGame *game, const EasyrpgCallbacks *callbacks);

// Stops the game and frees what it made. No callback runs after the
// return. Does nothing when no game runs.
void easyrpg_stop(void);

// Holds the game and its sound at the next frame. Returns the number of
// the request, which is never 0. A host that resumes and pauses again can
// still get the report of the first request.
int easyrpg_pause(void);
void easyrpg_resume(void);

// Starts the sound output again after the system stopped it. A paused
// game stays silent.
void easyrpg_restart_audio(void);

// Presses or releases one key. usage is the USB HID usage ID of the key
// on the keyboard page (0x07). A key that the Player does not read does
// nothing.
void easyrpg_inject_key(int usage, int pressed);

// Moves the mouse to a pixel of the picture and sets its left button.
void easyrpg_inject_mouse(int x, int y, int pressed);

// Runs the game this many times faster. 1 is normal. A new game starts
// at 1.
void easyrpg_set_speed(int multiplier);

// Pictures for each second, or 0 when no game runs.
double easyrpg_fps(void);

#ifdef __cplusplus
}
#endif

#endif
