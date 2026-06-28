#!/usr/bin/env bash
# Copyright (C) 2026 Aftab Hussain — SPDX-License-Identifier: GPL-3.0-or-later
# Builds the release artifact for a GitHub Release: a signed TypeMIDI.app,
# zipped. Signs with the `TypeMIDI Dev` cert by default (stable identity, so
# users keep their Accessibility grant across updates — see build-app.sh).
#
# Output: builds/TypeMIDI-<version>.zip   (version from Info.plist)
#
# `ditto` is used, not `zip`: it preserves the bundle's structure and code
# signature, which a plain `zip` can corrupt.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT/packaging/Info.plist")
APP="$ROOT/builds/TypeMIDI.app"
ZIP="$ROOT/builds/TypeMIDI-$VERSION.zip"

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Release artifact: $ZIP"
