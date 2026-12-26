#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Produce local assets only. No git, GitHub or network operations.
set -euo pipefail
cd "$(dirname "$0")"
bash build.sh
bash tests/run
version=$(cat VERSION)
actual=$(plutil -extract CFBundleShortVersionString raw build/UniasNU.app/Contents/Info.plist)
test "$actual" = "$version"
test "$(lipo -archs build/UniasNU.app/Contents/MacOS/UniasNU)" = arm64
mkdir -p build/release
name="UniasNU-v$version-sheng-arm64.zip"
ditto -c -k --norsrc --keepParent build/UniasNU.app "build/release/$name"
(cd build/release && shasum -a 256 "$name" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
