#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Builds build/test-host for this Mac from out/macosx/libeasyrpg.a. With
# address or thread as $1, it builds build/test-host-$1 from the library of
# make SDK=macosx SANITIZE=$1.
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
variant=${1:+-$1}
xcrun --sdk macosx clang++ -std=c++17 -O1 -g -target arm64-apple-macos14.0 -Isrc ${1:+"-fsanitize=$1"} \
    tools/test-host/host.cpp "out/macosx$variant/libeasyrpg.a" \
    -lz -framework AudioToolbox -framework CoreFoundation -framework Foundation \
    -o "build/test-host$variant"
