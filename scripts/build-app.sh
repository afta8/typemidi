#!/usr/bin/env bash
# Copyright (C) 2026 Aftab Hussain — SPDX-License-Identifier: GPL-3.0-or-later
# Builds TypeMIDI.app — the menu-bar / background-agent bundle.
#
# Output: builds/TypeMIDI.app  (builds/ is gitignored)
#
# The quick CLI build still works for terminal testing:
#   swiftc src/typemidi.swift -o builds/typemidi \
#       -framework CoreMIDI -framework CoreGraphics -framework AppKit
# This script is the app-bundle equivalent and is what you actually run/install.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/builds/TypeMIDI.app"
MACOS="$APP/Contents/MacOS"
RESOURCES="$APP/Contents/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"

# Compile straight into the bundle.
swiftc "$ROOT/src/typemidi.swift" \
    -o "$MACOS/TypeMIDI" \
    -framework CoreMIDI -framework CoreGraphics -framework AppKit -framework Carbon

cp "$ROOT/packaging/Info.plist" "$APP/Contents/Info.plist"

# App icon: render the iconset from code, then pack it into an .icns. The
# generator and iconset are throwaway build artifacts under builds/.
ICONSET="$ROOT/builds/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swiftc "$ROOT/scripts/make-icns.swift" -o "$ROOT/builds/make-icns" -framework AppKit
"$ROOT/builds/make-icns" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$RESOURCES/AppIcon.icns"

# Code signature. A stable signing identity keeps the app's code identity
# constant across rebuilds, so the Accessibility (TCC) grant persists instead of
# breaking every build. Create a free self-signed "Code Signing" cert in
# Keychain Access named "TypeMIDI Dev" (or set SIGN_IDENTITY to another). The
# cert shows as untrusted (it's self-signed) — that's fine; codesign still uses
# it, and TCC stability doesn't need trust. We look it up WITHOUT `-v` for
# exactly that reason. With no such identity we fall back to ad-hoc, whose hash
# changes every build — then macOS keeps forgetting the grant. See NOTES.md.
#
# Releases are signed with the same `TypeMIDI Dev` cert (created without an
# email, so nothing personal travels in the binary). The stable identity means
# end users keep their Accessibility grant across updates. `SIGN_IDENTITY=-`
# forces a throwaway ad-hoc signature instead — avoid it for releases, since
# ad-hoc changes identity every build and makes users re-grant on each update.
SIGN_IDENTITY="${SIGN_IDENTITY:-TypeMIDI Dev}"
if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --sign - "$APP"
    echo "Signed ad-hoc (release build — no identity embedded)"
elif security find-identity -p codesigning | grep -qF "$SIGN_IDENTITY"; then
    codesign --force --sign "$SIGN_IDENTITY" "$APP"
    echo "Signed with: $SIGN_IDENTITY"
else
    codesign --force --sign - "$APP" >/dev/null 2>&1 || true
    echo "Signed ad-hoc — no '$SIGN_IDENTITY' identity found (Accessibility grant"
    echo "  will reset on each rebuild; see NOTES.md to create a stable cert)."
fi

echo "Built $APP"
echo "Launch it with:  open \"$APP\""
