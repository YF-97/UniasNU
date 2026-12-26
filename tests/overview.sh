#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
set -eu
cd "$(dirname "$0")/.."
out=${OUT:-build/tests}
mkdir -p "$out"
cp -R resources/*.lproj "$out/"
xcrun clang -Wall -Wextra -Werror -mmacosx-version-min=14.0 -fobjc-arc -Isrc tests/overview_test.m \
    src/{StatusPopoverView,NUOverviewView,Controls,Prefs,Profile,Registry,SystemMetrics}.m \
    -framework AppKit -framework Foundation -framework CoreGraphics -framework QuartzCore -framework IOKit \
    -framework ApplicationServices -framework SystemConfiguration -o "$out/overview_test"
for lang in zh-Hant en zh-Hans; do
    if [[ -n "${NU_SNAPSHOTS:-}" ]]; then
        mkdir -p "$NU_SNAPSHOTS/$lang"
        NU_SNAPSHOTS="$NU_SNAPSHOTS/$lang" "$out/overview_test" -AppleLanguages "($lang)"
    else
        "$out/overview_test" -AppleLanguages "($lang)"
    fi
done
