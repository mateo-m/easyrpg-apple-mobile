#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Builds build/test-host for this Mac from out/macosx/libeasyrpg.a.
# Arguments go to the compiler, for example -fsanitize=address.
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
xcrun --sdk macosx clang++ -std=c++17 -O1 -g -target arm64-apple-macos14.0 -Isrc "$@" \
    tools/test-host/host.cpp out/macosx/libeasyrpg.a \
    -lz -framework AudioToolbox -framework CoreFoundation -framework Foundation \
    -o build/test-host
