#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Runs small games, most of them damaged, on build/test-host, or on the host
# that $1 gives. None may crash or hang, because a game shares the process
# of its host.
set -eu
cd "$(dirname "$0")/../.."
host=${1:-build/test-host}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# A file is a header, then chunks with a number, a length and the bytes.
# Lengths and numbers have 7 bits a byte.
database='\013LcfDataBase'
map='\012LcfMapUnit'

# game <name> <database> [map]: a game that starts on map 1
game() {
    mkdir -p "$work/$1/Music" "$work/config"
    # shellcheck disable=SC2059 # The bytes are printf escapes.
    printf "$2" >"$work/$1/RPG_RT.ldb"
    # shellcheck disable=SC2059
    printf "${3:-}" >"$work/$1/Map0001.lmu"
    printf '\012LcfMapTree\001\001\000\001\001\001\001\001\001\000' >"$work/$1/RPG_RT.lmt"
    printf '[RPG_RT]\nGameTitle=Test\n' >"$work/$1/RPG_RT.ini"
}

# check <name> <line that the log must have> <steps after the start>
check() {
    # perl ends the host when a game hangs. macOS has no timeout command.
    if ! printf "start %s\n$3" "$work/$1" |
        perl -e 'alarm 20; exec @ARGV' "$host" "$work/config" "$PWD/out/support/rtp" >"$work/log" 2>&1; then
        echo "$1: the host crashed or hung"
        tail -5 "$work/log"
        exit 1
    fi
    if ! grep -q '^\[start 0\]' "$work/log" || ! grep -Eq "$2" "$work/log"; then
        echo "$1: the log has no line like $2"
        tail -5 "$work/log"
        exit 1
    fi
    echo "$1: ok"
}

runs='^\[wait\] [1-9][0-9]* pictures'
# The first Enter can come before the title takes keys.
new_game='wait 1.5\nkey 40\nwait 1\nkey 40\nwait 1.5\n'

game empty ''
check empty '^\[ended\] This is not a valid RPG2000 database' 'wait 1\n'
game cut-off "$database"'\013\201\110\001\001\001\144abc'
check cut-off "$runs" 'wait 1\n'
game negative-count "$database"'\013\005\217\377\377\377\177'
check negative-count "$runs" 'wait 1\n'
game negative-header '\217\377\377\377\177LcfDataBase'
check negative-header "$runs" 'wait 1\n'

# The title plays a MIDI file that ends after the header of its track.
game cut-music "$database"'\026\007\037\004\001\001m\000\000'
printf 'MThd\000\000\000\006\000\000\000\001\000\140MTrk\000\000\000\100\000' >"$work/cut-music/Music/m.mid"
check cut-music "$runs" 'wait 2\n'

# The title plays an MP3 file that has a tag and no sound.
game silent-music "$database"'\026\007\037\004\001\001m\000\000'
printf 'ID3\003\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000' >"$work/silent-music/Music/m.mp3"
check silent-music "Couldn't play BGM .*/m.mp3" 'wait 2\n'

game huge-screen "$database"
printf 'WinW=20000\nWinH=20000\n' >>"$work/huge-screen/RPG_RT.ini"
check huge-screen 'Screen size 20000x20000 is not supported' 'wait 1\n'

game cut-map "$database" "$map"'\002\001\024\003\001\017\107\004\001\000\001\000'
check cut-map '^\[ended\] Loading of Map Map0001.lmu failed' "$new_game"

# An event moves with a list of commands that is longer than the file.
game cut-moves "$database" "$map"'\121\022\001\001\005\016\001\001\051\012\014\001\040\201\001\001\001\000\000\000\000'
check cut-moves '^\[ended\] Loading of Map Map0001.lmu failed' "$new_game"

# number <n>: the bytes of a number
number() {
    value=$1
    bytes=$(printf '\\%03o' $((value & 127)))
    while value=$((value >> 7)) && [ "$value" -gt 0 ]; do
        bytes=$(printf '\\%03o' $((value & 127 | 128)))$bytes
    done
    printf %s "$bytes"
}

# command <code> <level> [number...]: a command of an event
command() {
    number "$1"
    number "$2"
    shift 2
    number 0
    number $#
    for parameter; do number "$parameter"; done
}

# chunk <number> <bytes>
chunk() {
    number "$1"
    # shellcheck disable=SC2059
    number "$(printf "$2" | wc -c)"
    printf %s "$2"
}

# event <commands> [trigger]: a map with one tile, and an event that starts
# alone, or beside the hero with the trigger 4
event() {
    commands=$1'\000\000\000\000'
    # shellcheck disable=SC2059
    size=$(number "$(printf "$commands" | wc -c)")
    page=$(chunk 33 "\\00${2:-3}")$(chunk 51 "$size")$(chunk 52 "$commands")'\000'
    event=$(chunk 5 '\001\001'"$page")'\000'
    printf %s "$map"'\002\001\001\003\001\001\107\002\000\000\110\002\020\047'
    chunk 81 '\001\001'"$event"
    printf %s '\000'
}

# An event asks for a number with 2147483647 digits.
max=2147483647
game many-digits "$database" "$(event "$(command 10150 0 $max 1)")"
check many-digits '^\[wait\] 1[0-9][0-9] pictures' "$new_game"'wait 2\n'

# An event changes the last of 2147483647 switches, variables and pictures,
# has a branch at level 2147483647, and moves the hero with a list that ends
# inside a file name.
game huge-numbers "$database" "$(event "$(
    command 10210 0 0 $max $max 0
    command 10210 0 1 1 $max 0
    command 10220 0 0 $max $max 0 0 1
    command 10220 0 1 1 $max 0 0 1
    command 12010 $max 0 1 0 0 0 0
    command 11330 0 10001 8 0 0 34 135 255 255 255 127
    command 11110 0 $max 0 0 0 0 100 0 0 100 100 100 100 0 0
    command 11120 0 $max 0 0 0 0 100 0 0 100 100 100 100 0 0 0 0
)")"
check huge-numbers 'MovePicture: Picture id 2147483647 is too high' "$new_game"'wait 1\n'

# An event calls the hero as if it were an event, then runs commands that
# have no parameters.
game wrong-commands "$database" "$(event "$(
    command 12330 0 1 10001 1
    for code in 10210 10220 10230 10810 10860 11110 11210 11330 11550 12010 12330; do command $code 0; done
    command 11110 0 1 0 0 0 0 100 0 0 100 100 100 100 0 0
)")"
check wrong-commands "$runs" "$new_game"'wait 1\n'

# An event goes to its own map each time the map starts.
game teleport-loop "$database" "$(event "$(command 10810 0 1 0 0)" 4)"
check teleport-loop "$runs" "$new_game"'wait 3\n'

# Two taps of Down with no time between them go to the last line of the
# title, which ends the game.
game fast-taps "$database"
check fast-taps '^\[ended\]' 'wait 2.5\nkey 81\nkey 81\nwait 0.5\nkey 40\nwait 1.5\n'

# Shift skips the logo of the second game before its title exists.
game second-start "$database"
check second-start "$runs" "wait 1\nstop\nstart $work/second-start\nwait 0.2\ndown 225\nwait 1\nup 225\nwait 1\n"
