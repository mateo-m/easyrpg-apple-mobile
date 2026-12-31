#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Starts and stops games with a damaged database on build/test-host. None
# may crash or hang, because a game shares the process of its host.
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Each case is the start of RPG_RT.ldb: the header, then a chunk with its
# number, its length and its bytes. \013 is the chunk of the actors.
check() {
    game="$work/$1"
    mkdir -p "$game" "$work/config"
    # shellcheck disable=SC2059 # The bytes are printf escapes.
    printf "$2" >"$game/RPG_RT.ldb"
    printf '\012LcfMapTree\000\000\000' >"$game/RPG_RT.lmt"
    printf '[RPG_RT]\nGameTitle=Test\n' >"$game/RPG_RT.ini"
    # perl ends the host when a game hangs. macOS has no timeout command.
    if ! printf 'start %s\nwait 1\n' "$game" |
        perl -e 'alarm 10; exec @ARGV' build/test-host "$work/config" "$PWD/out/support/rtp" >"$work/log" 2>&1; then
        echo "$1: the host crashed or hung"
        tail -5 "$work/log"
        exit 1
    fi
    echo "$1: ok"
}

check empty ''
check cut-off '\013LcfDataBase\013\201\110\001\001\001\144abc'
check negative-count '\013LcfDataBase\013\005\217\377\377\377\177'
check negative-header '\217\377\377\377\177LcfDataBase'
