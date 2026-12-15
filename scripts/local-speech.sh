#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
derived="$root/.build/local-speech"
products="$derived/Build/Products/Release"
app="$root/.build/Diktat.app/Contents"

# Xcode compiles MLX's Metal library. Use precise arithmetic for Cohere's encoder.
(
    cd LocalSpeech
    xcodebuild -quiet -scheme LocalSpeech -configuration Release -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$derived" -onlyUsePackageVersionsFromResolvedFile \
        "OTHER_CPLUSPLUSFLAGS=\$(inherited) \"-ffile-prefix-map=$root=./Diktat\"" \
        'LD_RUNPATH_SEARCH_PATHS=$(inherited) @executable_path/../Frameworks' \
        MTL_FAST_MATH=NO MTL_MATH_MODE=SAFE MTL_MATH_FP32_FUNCTIONS=PRECISE CODE_SIGNING_ALLOWED=NO build
)
mkdir -p "$app/Helpers" "$app/Resources"
cp "$products/LocalSpeech" "$app/Helpers/"
xcrun strip -S "$app/Helpers/LocalSpeech"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app/Helpers/LocalSpeech"
# Older macOS releases lack some Swift runtime libraries provided by the build host.
mkdir -p "$app/Frameworks"
xcrun swift-stdlib-tool --copy --platform macosx --scan-executable "$app/Helpers/LocalSpeech" \
    --scan-executable "$app/MacOS/Dictation" --destination "$app/Frameworks"
for library in "$app"/Frameworks/*.dylib; do
    [[ -f "$library" ]] || continue
    codesign --force --sign "${SIGN_IDENTITY:--}" "$library"
done
ditto "$products/mlx-swift_Cmlx.bundle" "$app/Resources/mlx-swift_Cmlx.bundle"
test -s "$app/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"

(
    cd "$derived/SourcePackages/checkouts"
    echo 'Optional Transcribe 2 Nano model by Cohere, Apache-2.0, converted to 8-bit MLX by mlx-community'
    echo 'https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano'
    for file in */LICENSE* */NOTICE* mlx-swift/Source/Cmlx/{mlx/LICENSE,mlx/ACKNOWLEDGMENTS.md,fmt/LICENSE,json/LICENSE.MIT,metal-cpp/LICENSE.txt,mlx-c/LICENSE}; do
        printf '\n--- %s ---\n\n' "$file"
        cat "$file"
    done
) > "$app/Resources/ThirdPartyNotices.txt"
