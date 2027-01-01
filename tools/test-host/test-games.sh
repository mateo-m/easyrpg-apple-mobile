#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Plays the 2000 and 2003 games of EasyRPG on build/test-host, or on the host
# that $1 gives. In each one the hero walks, the game pauses, the hero saves in
# the menu, and a second start loads the save.
set -eu
cd "$(dirname "$0")/../.."
host=${1:-build/test-host}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/config"
cp -R tools/test-host/games/TestGame-2000 tools/test-host/games/TestGame-2003 "$work"

steps() {
    for game in TestGame-2000 TestGame-2003; do
        cat <<STEPS
start $work/$game
press 40 Starting new game
until Loaded Map
wait 2
down 79
wait 0.5
up 79
pause
until [paused
wait 0.5
resume
wait 1
audio
speed 4
wait 1
speed 1
key 41
wait 1
key 81
wait 0.3
key 81
wait 0.3
key 81
wait 0.3
press 40 Saving to
wait 1
stop
start $work/$game
press 40 Loading Save
until Loaded Map
wait 1
stop
STEPS
    done
}

# perl ends the host when a game hangs. macOS has no timeout command.
if ! steps | perl -e 'alarm 240; exec @ARGV' "$host" "$work/config" "$PWD/out/support/rtp" >"$work/log" 2>&1; then
    echo "the host crashed or hung"
    tail -50 "$work/log"
    exit 1
fi
# In both games, the wait in the pause has no pictures and the next one has some.
waits=$(awk '/^\[paused/ { n = 2 } /^\[wait/ && n { n--; printf $2 ? "some " : "none " }' "$work/log")
if [ "$waits" != "none some none some " ]; then
    echo "a game does not pause, or does not go on"
    tail -50 "$work/log"
    exit 1
fi
for game in TestGame-2000 TestGame-2003; do
    if [ ! -s "$work/$game/Save01.lsd" ]; then
        echo "$game: no save"
        tail -50 "$work/log"
        exit 1
    fi
    echo "$game: ok"
done
