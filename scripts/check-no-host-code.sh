#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Fails when this repo names a launcher or asks a host for a function. A
# host sets each value through easyrpg_core.h. The core must never reach
# up to a name that the host defines, which a weak name would do.
set -eu

cd "$(dirname "$0")/.."

status=0

if git grep -niIE '(^|[^[:alnum:]_])(empo|mkxp-ios)([^[:alnum:]_]|$)' -- . ':!scripts/check-no-host-code.sh'; then
    echo "error: the lines above name a launcher" >&2
    status=1
fi

if git grep -nE '__attribute__ *\(\( *weak|weak_import|#pragma weak' -- src patches; then
    echo "error: src/ or patches/ has a weak name" >&2
    status=1
fi

exit "$status"
