#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app=.build/Diktat.app
plist="$app/Contents/Info.plist"
# A local upgrade may use a private bundle identifier. Never ship that build.
if ! cmp -s scripts/Info.plist "$plist"; then
    echo "Build the current release with scripts/build.sh and no DIKTAT_BUNDLE_ID override." >&2
    exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid release version." >&2; exit 1; }
codesign --verify --strict "$app"
if [[ "$(lipo -archs "$app/Contents/MacOS/Dictation")" != arm64 ]]; then
    echo "Expected an Apple Silicon build." >&2
    exit 1
fi

if LC_ALL=C grep -aq '/Users/' "$app/Contents/MacOS/Dictation"; then
    echo "The executable still contains a local user path." >&2
    exit 1
fi

work=$(mktemp -d .build/dmg.XXXXXX)
trap 'rm -rf "$work"' EXIT
name="Diktat-$version-arm64.dmg"
mkdir "$work/volume"
ditto --noextattr --noqtn "$app" "$work/volume/Diktat.app"
codesign --verify --strict "$work/volume/Diktat.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -quiet -volname Diktat -srcfolder "$work/volume" -format UDZO "$work/$name"
hdiutil verify -quiet "$work/$name"
(cd "$work" && shasum -a 256 "$name" > "$name.sha256")
mv "$work/$name" "$work/$name.sha256" .build/
echo ".build/$name"
echo ".build/$name.sha256"
