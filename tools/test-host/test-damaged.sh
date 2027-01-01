#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Runs small games, most of them damaged, on build/test-host, or on the host
# that $1 gives. None may crash, hang or fill the memory, because a game
# shares the process of its host.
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
    mkdir -p "$work/$1/Music"
    # shellcheck disable=SC2059 # The bytes are printf escapes.
    printf "$2" >"$work/$1/RPG_RT.ldb"
    # shellcheck disable=SC2059
    printf "${3:-}" >"$work/$1/Map0001.lmu"
    printf '\012LcfMapTree\001\001\000\001\001\001\001\001\001\000' >"$work/$1/RPG_RT.lmt"
    printf '[RPG_RT]\nGameTitle=Test\n' >"$work/$1/RPG_RT.ini"
}

# The sound font that the host gives to the next games.
font=

# try <name> <line that the log must have> <steps after the start>
try() {
    log=$work/$1.log
    mkdir "$work/$1.config"
    # perl ends the host when a game hangs. macOS has no timeout command.
    if ! printf "start %s\n$3" "$work/$1" |
        /usr/bin/time -l perl -e 'alarm 120; exec @ARGV' "$host" "$work/$1.config" "$PWD/out/support/rtp" ${font:+"$font"} >"$log" 2>&1; then
        echo "$1: the host crashed or hung"
        tail -50 "$log"
        return 1
    fi
    if ! grep -q '^\[start 0\]' "$log" || ! grep -Eq "$2" "$log"; then
        echo "$1: the log has no line like $2"
        tail -50 "$log"
        return 1
    fi
    memory=$(awk '/peak memory footprint/ { print int($1 / 1000000) }' "$log")
    if [ "$memory" -gt 2000 ]; then
        echo "$1: the host used $memory MB"
        return 1
    fi
    echo "$1: ok, $memory MB"
}

tries=
failed=0
finish() {
    for id in $tries; do wait "$id" || failed=1; done
    tries=
}

# check <the same as try>: tries six games at a time
check() {
    try "$@" &
    tries="$tries $!"
    # shellcheck disable=SC2086 # Each word is a process.
    set -- $tries
    if [ $# -eq 6 ]; then finish; fi
}

runs='^\[wait\] [1-9][0-9]* pictures'
title='until Resolution changed\nwait 1\n'
new_game='press 40 Starting new game\nuntil Map0001.lmu\nwait 1\n'
load_game='press 40 Loading Save\nuntil Map0001.lmu\nwait 1\n'

game empty ''
check empty '^\[ended\] This is not a valid RPG2000 database' 'until [ended]\n'
game cut-off "$database"'\013\201\110\001\001\001\144abc'
check cut-off "$runs" "$title"
game negative-count "$database"'\013\005\217\377\377\377\177'
check negative-count "$runs" "$title"
game negative-header '\217\377\377\377\177LcfDataBase'
check negative-header "$runs" "$title"

# The title plays a MIDI file that ends after the header of its track.
game cut-music "$database"'\026\007\037\004\001\001m\000\000'
printf 'MThd\000\000\000\006\000\000\000\001\000\140MTrk\000\000\000\100\000' >"$work/cut-music/Music/m.mid"
check cut-music "$runs" "$title"'wait 1\n'

# The title plays an MP3 file that has a tag and no sound.
game silent-music "$database"'\026\007\037\004\001\001m\000\000'
printf 'ID3\003\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000' >"$work/silent-music/Music/m.mp3"
check silent-music "Couldn't play BGM .*/m.mp3" "until Couldn't play BGM\n"

# These games are not damaged. The title plays one note, and each sound font is
# of another format. macOS has the DLS file.
midi='MThd\000\000\000\006\000\000\000\001\000\140MTrk\000\000\000'
note=$midi'\015\000\220\074\144\203\140\200\074\100\000\377\057\000'
# music <name>
music() {
    game "$1" "$database"'\026\007\037\004\001\001m\000\000'
    # shellcheck disable=SC2059
    printf "$note" >"$work/$1/Music/m.mid"
}
# Without a note, the synthesizer gives samples of 1.
plays='^\[sound\] [1-9][0-9][0-9]'
falls_back='Fluidsynth: Could not load soundfont'
music sf2-font
font=$work/font.sf2
perl tools/test-host/sound-font.pl >"$font"
check sf2-font "$plays" "$title"'sound\n'

# The music is one long rest, and the cursor plays the note. So two MIDI files
# play at the same time, and only the second one has a sound. The core finds
# the format of a sound in its bytes, but only looks for some extensions.
game second-midi "$database"'\026\015\037\004\001\001m\000\051\004\001\001s\000\000'
mkdir "$work/second-midi/Sound"
# shellcheck disable=SC2059
printf "$midi"'\005\377\177\377\057\000' >"$work/second-midi/Music/m.mid"
# shellcheck disable=SC2059
printf "$note" >"$work/second-midi/Sound/s.wav"
check second-midi "$plays" "$title"'sound\nkey 81\nwait 2\nsound\n'

music dls-font
font=/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls
check dls-font "$plays" "$title"'sound\n'

# The sound font stops in the middle, so the small synthesizer plays.
music cut-font
font=$work/cut.sf2
head -c 9000 "$work/font.sf2" >"$font"
check cut-font "$falls_back" "$title"'sound\n'
music no-font
font=
check no-font "$plays" "$title"'sound\n'
finish
if grep -l "$falls_back" "$work/sf2-font.log" "$work/dls-font.log" || ! grep -Eq "$plays" "$work/cut-font.log"; then
    echo "a sound font did not play, or a game with a cut sound font has no music"
    failed=1
fi

game huge-screen "$database"
printf 'WinW=20000\nWinH=20000\n' >>"$work/huge-screen/RPG_RT.ini"
check huge-screen 'Screen size 20000x20000 is not supported' 'until Screen size\n'

game cut-map "$database" "$map"'\002\001\024\003\001\017\107\004\001\000\001\000'
check cut-map '^\[ended\] Loading of Map Map0001.lmu failed' "$new_game"'until [ended]\n'

# An event moves with a list of commands that is longer than the file.
game cut-moves "$database" "$map"'\121\022\001\001\005\016\001\001\051\012\014\001\040\201\001\001\001\000\000\000\000'
check cut-moves '^\[ended\] Loading of Map Map0001.lmu failed' "$new_game"'until [ended]\n'

# number <n>: the bytes of a number
number() {
    value=$1
    bytes=$(printf '\\%03o' $((value & 127)))
    while value=$((value >> 7)) && [ "$value" -gt 0 ]; do
        bytes=$(printf '\\%03o' $((value & 127 | 128)))$bytes
    done
    printf %s "$bytes"
}

# text_command <code> <level> <text> [number...]: a command of an event
text_command() {
    number "$1"
    number "$2"
    number ${#3}
    printf %s "$3"
    shift 3
    number $#
    for parameter; do number "$parameter"; done
}

# command <code> <level> [number...]: a command with no text
# shellcheck disable=SC2329 # shellcheck takes the calls for the builtin.
command() {
    code=$1
    level=$2
    shift 2
    text_command "$code" "$level" '' "$@"
}

# repeat <count> <text>
repeat() {
    perl -e 'print $ARGV[1] x $ARGV[0]' -- "$1" "$2"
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
check many-digits '^\[wait\] [1-9][0-9]+ pictures' "$new_game"'wait 2\n'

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
check huge-numbers 'MovePicture: Picture id 2147483647 is too high' "$new_game"'until MovePicture\n'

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
check fast-taps '^\[ended\]' "$title"'wait 2\nkey 81\nkey 81\nwait 0.5\nkey 40\nuntil [ended]\n'

# Shift skips the logo of the second game before its title exists.
game second-start "$database"
check second-start 'Starting new game' "${title}stop\nstart $work/second-start\nwait 0.2\ndown 225\nuntil Patch configuration\nwait 1\nup 225\npress 40 Starting new game\n"

# Maps 2 and 3 are the parents of each other, and map 1 is in map 2.
game parent-loop "$database" "$(event "$(command 12010 0 1 0 0 0 0)")"
printf '\012LcfMapTree\003\001\002\001\002\000\002\002\001\003\000\003\002\001\002\000\003\001\002\003\001\001\001\001\000' \
    >"$work/parent-loop/RPG_RT.lmt"
check parent-loop "$runs" "$new_game"'wait 1\n'

# maniac <name> <commands>: a game with the Maniac Patch and one event
maniac() {
    game "$1" "$database" "$(event "$2")"
    printf '[Game]\nEngine=rpg2k3e\n[Patch]\nManiac=1\n' >"$work/$1/EasyRPG.ini"
}

# An event adds the variables after 2147483647 to others.
maniac far-variables "$(
    command 3013 0 6 0 1 3 $max
    command 3013 0 6 0 $max 1 1
    command 3013 0 0 0 1 3 $max
)"
check far-variables "$runs" "$new_game"'wait 1\n'

# An event fills all strings with 99999 letters, and joins 2147483647 of them.
maniac long-strings "$(
    text_command 3020 0 a 1 1 99999 0 0 99999 0
    text_command 3020 0 a 0 1 0 2560 0 1 $max
)"
check long-strings "$runs" "$new_game"'wait 3\n'

# An event reads a list of 100 ranges that have 9000001 numbers each.
# shellcheck disable=SC2046 # Each word is a number.
maniac long-ranges "$(command 10220 0 0 1 1 0 21 201 1678972952 $(repeat 100 '50397506 9000000 '))"
check long-ranges "$runs" "$new_game"'wait 3\n'

# An event negates a number 100000 times.
maniac deep-expression "$(
    for parameter in 10220 0 0 25006 0 1 1 0 21 25000; do number $parameter; done
    repeat 25000 "$(number 404232216)"
)"
check deep-expression 'Expression has more than 1000 levels' "$new_game"'until Expression has\n'

# An event searches with 60000 groups inside each other.
maniac deep-search "$(text_command 3020 0 "$(repeat 60000 '(')" 0 1 0 9 0 1 0)"
check deep-search '^\[ended\] The game stopped because of an internal error' "$new_game"'until [ended]\n'

# An event reads the date of a save that has the day 1e300. The title does not
# look for save 99, so its cursor stays on New Game.
maniac wrong-date "$(command 3001 0 0 99 1 2 3 4 0 0 0 0 0 0)"
printf '\013LcfSaveData\144\013\001\010\234\165\000\210\074\344\067\176\000\000' >"$work/wrong-date/Save99.lsd"
check wrong-date 'has no valid date' "$new_game"'until has no valid date\n'

# Two common events have the numbers 0 and 2147483647, not 1 and 2.
game wrong-events "$database"'\031\012\002\000\000\207\377\377\377\177\000\000' "$(event '')"
check wrong-events "$runs" "$new_game"

# A 2003 game has no title and no map to start on.
game no-start "$database"'\026\004\157\001\000\000'
printf '[Game]\nEngine=rpg2k3e\n' >"$work/no-start/EasyRPG.ini"
printf '\012LcfMapTree\001\000\000\001\000' >"$work/no-start/RPG_RT.lmt"
check no-start '^\[ended\] The game has no start location set' 'until [ended]\n'

# damaged_save <name> <chunks>: a game with an actor and an event, and a save
# where the hero stands on map 1. The title starts on Load, because there is a
# save.
damaged_save() {
    game "$1" "$database"'\013\003\001\001\000' "$(event "$(command 12010 0 1 0 0 0 0)")"
    # shellcheck disable=SC2059
    printf '\013LcfSaveData'"$2" >"$work/$1/Save01.lsd"
    check "$1" "$runs" "$load_game"'key 80\nwait 1\n'
}

# hero <chunks>: the place of the hero, with more chunks
hero() {
    chunk 104 "$(chunk 11 '\001')$(chunk 12 '\005')$(chunk 13 '\005')$1"'\000'
}

# The hero is in vehicle 9, or gets into it.
damaged_save in-lost-vehicle "$(hero "$(chunk 102 '\001')$(chunk 103 '\011')")"
damaged_save gets-in-lost-vehicle "$(hero "$(chunk 101 '\001')$(chunk 103 '\011')")"

# The hero jumps with the speed -2147483648.
damaged_save fast-jump "$(hero "$(chunk 31 '\001')$(chunk 37 '\210\200\200\200\000')$(chunk 61 '\001')")"

# The first actor has the class 9 and the level 2147483647.
damaged_save lost-class "$(hero '')$(chunk 108 '\001\001'"$(chunk 31 '\207\377\377\377\177')$(chunk 90 '\011')"'\000')"

# A picture shows a window that the save does not have.
damaged_save lost-window "$(chunk 103 '\001\001'"$(chunk 1 a)$(chunk 202 '\001')"'\000')$(hero '')"

# The first actor wears 300000 things that do not exist.
damaged_save long-equipment "$(hero '')$(chunk 108 '\001\001'"$(chunk 61 "$(repeat 300000 '\011\000')")"'\000')"

# menu_save <name> <chunks of the database> <chunks of the actor> <chunks of the
# inventory> <steps in the menu>: a save as above, and an event that opens the
# menu, which starts on the items
menu_save() {
    game "$1" "$database"'\013\003\001\001\000'"$2" "$(event "$(command 11950 0)")"
    # shellcheck disable=SC2059
    printf '\013LcfSaveData'"$(hero '')$(chunk 108 '\001\001'"$3"'\000')$(chunk 109 "$(chunk 1 '\001')$(chunk 2 '\001\000')$4"'\000')" >"$work/$1/Save01.lsd"
    check "$1" "$runs" "$load_game"'wait 1\n'"$5"'wait 1\n'
}
open_skills='key 81\nwait 0.5\nkey 40\nwait 0.5\nkey 40\n'

# The first actor has the skills 9, 8 and 7, which do not exist.
menu_save lost-skills '' "$(chunk 51 '\003')$(chunk 52 '\011\000\010\000\007\000')" '' "$open_skills"

# The first actor has a skill with an attribute that does not exist.
menu_save lost-attribute "$(chunk 12 '\001\001'"$(chunk 43 '\001')$(chunk 44 '\001')"'\000')" \
    "$(chunk 51 '\001')$(chunk 52 '\001\000')" '' "$open_skills"

# This game is not damaged. A special item has the flag of equipment that uses a
# skill, and the skill goes to a place, but there is no place to go to.
menu_save no-destination \
    "$(chunk 12 '\001\001'"$(chunk 8 '\001')$(chunk 12 '\002')"'\000')$(chunk 13 '\001\001'"$(chunk 3 '\011')$(chunk 71 '\001')"'\000')" '' \
    "$(chunk 11 '\001')$(chunk 12 '\001\000')$(chunk 13 '\001')$(chunk 14 '\000')" \
    'key 40\nwait 0.7\nkey 40\nwait 0.7\nkey 40\n'

# battle <name> <engine> <chunks of the actor> <chunks of the database>: a game
# that starts a battle with two strong enemies
battle() {
    enemy=$(chunk 4 "$(number 9999)")$(chunk 6 "$(number 999)")$(chunk 9 "$(number 999)")$(chunk 42 '\001\001\000')
    members='\002\001'$(chunk 1 '\001')'\000\002'$(chunk 1 '\001')'\000'
    game "$1" "$database$(chunk 11 '\001\001'"$3"'\000')$(chunk 14 '\001\001'"$enemy"'\000')$(
        chunk 15 '\001\001'"$(chunk 2 "$members")"'\000'
    )$4" "$(event "$(command 10710 0 0 1 0 0 0 0)")"
    printf '[Game]\nEngine=%s\n' "$2" >"$work/$1/EasyRPG.ini"
}
fight="$new_game"'wait 2\n'$(repeat 12 'key 40\nwait 0.8\n')'wait 3\n'

# The hero dies, and the state for that lets a battler act.
for engine in rpg2k rpg2k3; do
    battle "weak-death-$engine" "$engine" '' "$(chunk 18 '\001\001\000')"
    check "weak-death-$engine" "$runs" "$fight"
done

# The first pose of the hero shows battle animation 9, which does not exist.
pose=$(chunk 4 '\001')$(chunk 5 '\011')
battle lost-animation rpg2k3 '' "$(chunk 32 '\001\001'"$(chunk 10 '\001\001'"$pose"'\000')"'\000')"
check lost-animation 'Invalid battle animation ID 9' "$fight"'until Invalid battle animation\n'

# This game is not damaged. The hero starts with a cursed shield, and the game
# stops in a battle.
curse=$(chunk 3 '\002')$(chunk 63 '\002')$(chunk 64 '\000\001')$(chunk 68 '\001')
battle cursed-battle rpg2k3 "$(chunk 51 '\000\000\001\000\000\000\000\000\000\000')" \
    "$(chunk 13 '\001\001'"$curse"'\000')$(chunk 18 '\002\001\000\002'"$(chunk 2 '\001')"'\000')"
check cursed-battle "$runs" "$new_game"'wait 2\nstop\n'

# This game is not damaged. The weapon of the hero shoots at all enemies, and the
# picture of the shot goes to one enemy.
bow=$(chunk 3 '\001')$(chunk 23 '\001')$(chunk 70 '\001\001'"$(chunk 8 '\001')"'\000')
poses=$(chunk 10 '\004\001\000\002\000\003\000\004\000')$(chunk 11 '\001\001\000')
weak=$(chunk 42 '\001\001\000')
strong=$(chunk 8 '\001')$(chunk 31 "$(repeat 6 '\347\003')")
battle shot-at-all rpg2k3 "$strong$(chunk 23 '\001')$(chunk 51 '\001\000\000\000\000\000\000\000\000\000')" \
    "$(chunk 13 '\001\001'"$bow"'\000')$(chunk 14 '\001\001'"$weak"'\000')$(chunk 32 '\001\001'"$poses"'\000')"
check shot-at-all "$runs" "$new_game"'wait 6\n'

# This game is not damaged. The only hero leaves the party, and then enemies
# attack from behind, so they act first.
battle no-hero rpg2k3 '' "$(chunk 18 '\001\001\000')"
# shellcheck disable=SC2059
printf "$(event "$(command 10330 0 1 0 1)$(command 10710 0 0 1 0 0 1 0 2 0 0 0)")" >"$work/no-hero/Map0001.lmu"
check no-hero "$runs" "$new_game"'wait 4\n'

# This game is not damaged. The hero has two weapons, and steps forward only for
# the second one, which ends the battle.
sword=$(chunk 3 '\001')
step=$(chunk 5 '\001')
battle step-second rpg2k3 "$strong$(chunk 21 '\001')$(chunk 23 '\001')$(chunk 51 '\001\000\002\000\000\000\000\000\000\000')" \
    "$(chunk 13 '\002\001'"$sword"'\000\002'"$sword$(chunk 70 '\001\001'"$step"'\000')"'\000')$(chunk 14 '\001\001'"$weak"'\000')$(chunk 32 '\001\001'"$poses"'\000')"
check step-second "$runs" "$new_game"'wait 6\n'

# This game is not damaged. The hero steps forward and uses a skill that turns on
# a switch, and then an event of the battle removes the hero.
skill=$(chunk 8 '\003')$(chunk 19 '\001')$(chunk 50 '\001\001'"$step"'\000')
caster=$strong$(chunk 63 '\001\001\000')$(chunk 80 '\001\000\000\000')
leave=$(command 10330 0 1 0 1)'\000\000\000\000'
# shellcheck disable=SC2059
page=$(chunk 2 "$(chunk 1 '\001\000')"'\000')$(chunk 11 "$(number "$(printf "$leave" | wc -c)")")$(chunk 12 "$leave")
battle leaves-in-skill rpg2k3 '' "$(chunk 11 '\002\001'"$caster"'\000\002\000')$(chunk 12 '\001\001'"$skill"'\000')$(
    chunk 14 '\001\001'"$(chunk 4 "$(number 9999)")$weak"'\000'
)$(chunk 15 '\001\001'"$(chunk 2 "$members")$(chunk 11 '\001\001'"$page"'\000')"'\000')$(chunk 29 "$(
    chunk 10 '\001\001'"$(chunk 2 '\001')"'\000'
)"'\000')$(chunk 32 '\001\001'"$poses"'\000')"
# shellcheck disable=SC2059
printf "$(event "$(command 10330 0 0 0 2)$(command 10710 0 0 1 0 0 0 0)")" >"$work/leaves-in-skill/Map0001.lmu"
check leaves-in-skill "$runs" "$fight"

finish
exit $failed
