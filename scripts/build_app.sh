#!/usr/bin/env bash
# Builds LP Deck and packs it as build/LPDeck.app, signed for this Mac only.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
bin="$(swift build -c release --show-bin-path)/LPDeck"
app="build/LPDeck.app"

rm -rf "$app"
install -d "$app/Contents/MacOS" "$app/Contents/Resources"
install "$bin" "$app/Contents/MacOS/LPDeck"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
echo "Done: $app"
