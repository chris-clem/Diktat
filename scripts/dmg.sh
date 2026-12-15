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
codesign --verify --deep --strict "$app"
for binary in "$app/Contents/MacOS/Dictation" "$app/Contents/Helpers/LocalSpeech"; do
    if [[ ! -x "$binary" || "$(lipo -archs "$binary")" != arm64 ]]; then
        echo "Expected an Apple Silicon executable at $binary." >&2
        exit 1
    fi
    if LC_ALL=C grep -aq '/Users/' "$binary"; then
        echo "$binary still contains a local user path." >&2
        exit 1
    fi
done

helper="$app/Contents/Helpers/LocalSpeech"
test -s "$app/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
otool -l "$helper" | grep -F 'path @executable_path/../Frameworks ' >/dev/null
for dylib in $(otool -L "$helper" | awk '/@rpath\/libswift/ {sub("@rpath/", "", $1); print $1}'); do
    test -s "$app/Contents/Frameworks/$dylib" || { echo "Missing $dylib" >&2; exit 1; }
done

work=$(mktemp -d .build/dmg.XXXXXX)
trap 'rm -rf "$work"' EXIT
name="Diktat-$version-arm64.dmg"
mkdir "$work/volume"
ditto --noextattr --noqtn "$app" "$work/volume/Diktat.app"
codesign --verify --deep --strict "$work/volume/Diktat.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -quiet -volname Diktat -srcfolder "$work/volume" -format UDZO "$work/$name"
hdiutil verify -quiet "$work/$name"
(cd "$work" && shasum -a 256 "$name" > "$name.sha256")
mv "$work/$name" "$work/$name.sha256" .build/
echo ".build/$name"
echo ".build/$name.sha256"
