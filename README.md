# easyrpg-apple-mobile

Runs an RPG Maker 2000 or 2003 game on iOS and macOS. The core is [EasyRPG Player](https://easyrpg.org/) 0.8.2 and the libraries it needs, built as one static library.

## Use a release

Each release has `easyrpg-ios.tar.gz`:

```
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

`support/rtp` is the [EasyRPG RTP](https://github.com/EasyRPG/RTP), a free replacement for some of the pictures and sounds of the RPG Maker run-time packages. Put the folder in the app and give its path to `easyrpg_start`, so a game that came without the package of its maker finds them. It does not replace every file of the original packages.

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

`patches/easyrpg-player-host.patch` adds the `host` platform to EasyRPG Player, and limits what a damaged game file can do to it. The build applies it to a copy of the source, so `sources/easyrpg-player` stays at the released version. `patches/liblcf-damaged-files.patch` is applied to a copy of liblcf in the same way. It keeps a damaged game file from filling the memory or holding the game thread without end.

## Test

`tools/test-host` builds a command-line program that runs a game on this Mac. It reads its steps from standard input:

```sh
make SDK=macosx
tools/test-host/build.sh
printf 'start %s\nwait 3\nkey 40\nwait 2\nshot title.bmp\nstop\n' ~/Games/MyGame | build/test-host /tmp/easyrpg-config out/support/rtp
```

`scripts/check-no-host-code.sh` fails when the core names a launcher or asks the host for a function. A host sets each value through `easyrpg_core.h`.

## License

Copyright (C) 2026 Mateo M.

The code that Mateo M. wrote is under the [GPLv3](LICENSE), with [additional terms](ADDITIONAL-TERMS.md) that GPLv3 section 7 permits. Each of these files says so in its header. Code from other projects keeps its own license.

If you ship this core in an app, keep the text "easyrpg-apple-mobile, Copyright (C) 2026 Mateo M., https://github.com/mateo-m/easyrpg-apple-mobile" on the licenses or credits screen of the app, and do not say that you wrote this code.
