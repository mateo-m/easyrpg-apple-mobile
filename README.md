# easyrpg-apple-mobile

Runs an RPG Maker 2000 or 2003 game on iOS and macOS. The core is [EasyRPG Player](https://easyrpg.org/) 0.8.2 and the libraries it needs, built as one static library.

## Use a release

Each release has `easyrpg-ios.tar.gz`:

```text
MANIFEST
licenses.json
include/easyrpg_core.h
iphoneos/libeasyrpg.a
iphonesimulator/libeasyrpg.a
macosx/libeasyrpg.a
support/rtp
```

`src/easyrpg_core.h` is the whole interface. The library defines the names in that header and no other name. The core draws in software and gives each picture to the host, so it opens no window and needs no graphics API.

Link these next to the library:

- `-lc++ -lz`
- The frameworks AudioToolbox, CoreFoundation and Foundation.

`support/rtp` is the [EasyRPG RTP](https://github.com/EasyRPG/RTP), a free replacement for some of the pictures and sounds of the RPG Maker run-time packages. Put the folder in the app and give its path to `easyrpg_start`, so a game that came without the package of its maker finds them. It does not replace every file of the original packages. If you have an original package too, give both folders with `:` between them, the original one first.

MIDI music plays on a small synthesizer in the core. Give `easyrpg_start` a sound font (`.sf2` or `.dls`) to play it with [FluidSynth](https://www.fluidsynth.org/) instead. A game that has a file `easyrpg.soundfont` uses that one when you give none.

`licenses.json` lists the license notice of each library in the core, as `name`, `license` and `text`. Show the notices in the app. `tools/licenses.rb` writes the file from `licenses/manifest.json` and the source trees. The build fails when a linked archive has no entry in the manifest.

## Build

You need Xcode with the iOS 26 and macOS 26 SDKs, and `cmake`, `ninja`, `meson` and `pkg-config` from Homebrew.

```sh
git submodule update --init
make SDK=iphonesimulator
make SDK=iphoneos
make SDK=macosx
```

The results go to `out/`. Build one SDK at a time, because the builds share `build/src` and `out/support`. With `CCACHE=ccache`, the build compiles through ccache.

`patches/easyrpg-player-host.patch` adds the `host` platform to EasyRPG Player. The build applies it to a copy of the source, so `sources/easyrpg-player` stays at the released version. `patches/liblcf-damaged-files.patch` is applied to a copy of liblcf in the same way. Both patches also stop the known cases where a damaged game file fills the memory, holds the game thread without end or crashes the game.

## Test

`tools/test-host` builds a command-line program that runs a game on this Mac. It reads its steps from standard input:

```sh
make SDK=macosx
tools/test-host/build.sh
printf 'start %s\nwait 3\nkey 40\nwait 2\nshot title.bmp\nstop\n' ~/Games/MyGame | build/test-host /tmp/easyrpg-config out/support/rtp
```

Two scripts run games on it, and both fail when a game crashes or hangs:

- `tools/test-host/test-games.sh` plays, saves and loads the 2000 and 2003 games of [EasyRPG's TestGame](https://github.com/EasyRPG/TestGame), which is a submodule.
- `tools/test-host/test-damaged.sh` runs small games, most of them damaged. Some play music with a sound font, which the test checks in the samples that the core gives to the system.

To run them with a sanitizer, build with `make SDK=macosx SANITIZE=address` (or `thread`) and `tools/test-host/build.sh address`. Then give `build/test-host-address` to a script. CI runs both scripts on the normal build and with both sanitizers.

`scripts/check-no-host-code.sh` fails when the core names a launcher or asks the host for a function. A host sets each value through `easyrpg_core.h`.

## License

Copyright (C) 2026 Mateo M.

The code that Mateo M. wrote is under the [GPLv3](LICENSE), with [additional terms](ADDITIONAL-TERMS.md) that GPLv3 section 7 permits. Each of these files says so in its header. Code from other projects keeps its own license.

If you ship this core in an app, keep the text "easyrpg-apple-mobile, Copyright (C) 2026 Mateo M., https://github.com/mateo-m/easyrpg-apple-mobile" on the licenses or credits screen of the app, and do not say that you wrote this code.
