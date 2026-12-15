#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)"
app=".build/Diktat.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Diktat.iconset
cp scripts/Info.plist "$app/Contents/Info.plist"
if [[ -n "${DIKTAT_BUNDLE_ID:-}" ]]; then
    plutil -replace CFBundleIdentifier -string "$DIKTAT_BUNDLE_ID" "$app/Contents/Info.plist"
fi
cp "$bin/Dictation" "$app/Contents/MacOS/"
# Remove debug records containing absolute paths before signing the bundle.
xcrun strip -S "$app/Contents/MacOS/Dictation"
swift scripts/icon.swift .build/Diktat.iconset
iconutil -c icns .build/Diktat.iconset -o "$app/Contents/Resources/Diktat.icns"
scripts/local-speech.sh
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict "$app"
