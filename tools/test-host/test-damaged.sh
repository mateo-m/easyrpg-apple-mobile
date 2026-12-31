#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Runs small games with a damaged file on build/test-host, or on the host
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

game cut-map "$database" "$map"'\002\001\024\003\001\017\107\004\001\000\001\000'
check cut-map '^\[ended\] Loading of Map Map0001.lmu failed' "$new_game"

# An event moves with a list of commands that is longer than the file.
game cut-moves "$database" "$map"'\121\022\001\001\005\016\001\001\051\012\014\001\040\201\001\001\001\000\000\000\000'
check cut-moves '^\[ended\] Loading of Map Map0001.lmu failed' "$new_game"

# Shift skips the logo of the second game before its title exists.
game second-start "$database"
check second-start "$runs" "wait 1\nstop\nstart $work/second-start\nwait 0.2\ndown 225\nwait 1\nup 225\nwait 1\n"
