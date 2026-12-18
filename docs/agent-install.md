# Install Diktat with a coding agent

Use the published DMG. No Xcode, GitHub login or source checkout is required. This is a **fresh install** on an Apple Silicon Mac with macOS 14 or newer. Meetings require 14.2 or newer.

Explain both options before setup. Nano works offline after a one-time 567 MB download and needs no key. OpenAI is selected by default, sends audio to OpenAI and requires an [API key and API funding](https://github.com/chris-clem/Diktat#openai-api-key-and-credits). ChatGPT Plus does not include API credits. Leave model selection, billing and key creation to the user.

If Diktat is already installed in Applications or the user's Applications folder, stop. Check its version and bundle ID before proposing an update. Replacing a custom build with a different bundle ID changes which settings, Keychain item and history folder the app uses. Never quit an active dictation or meeting.

## Copy and verify

Run this block in Bash or Zsh. If /Applications is read-only for your account, the block uses ~/Applications. For an isolated installation test, change only the first line inside the subshell to point to an empty temporary Applications directory. The script leaves the app closed.

```sh
(
  dest=/Applications
  set -eu
  [ "$(sysctl -n hw.optional.arm64)" = 1 ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] ||
    { echo "Requires Apple Silicon and macOS 14+"; exit 1; }
  if [ "$dest" = /Applications ] && [ ! -w "$dest" ]; then
    [ ! -e /Applications/Diktat.app ] || { echo "Existing system install"; exit 1; }
    dest="$HOME/Applications"
    mkdir -p "$dest"
  fi
  app="$dest/Diktat.app"
  [ -d "$dest" ] && [ -w "$dest" ] || { echo "Destination is not writable"; exit 1; }
  for path_to_app in "$app" "$HOME/Applications/Diktat.app"; do
    if [ -e "$path_to_app" ] || [ -L "$path_to_app" ]; then
      echo "Already installed at $path_to_app. Stop and review before updating."
      exit 1
    fi
  done

  tmp=$(mktemp -d)
  mount="$tmp/volume"
  dmg=Diktat-1.8.1-arm64.dmg
  sha256=f0dd3811cf69d9605c92ead7e9ec5709ae03ee4e52f71754dea75f5f0a6b3133
  url=https://github.com/chris-clem/Diktat/releases/download/v1.8.1
  trap 'rm -f "$tmp/$dmg"; rmdir "$tmp"' EXIT
  curl -fsSL "$url/$dmg" -o "$tmp/$dmg"
  (cd "$tmp" && printf '%s  %s\n' "$sha256" "$dmg" | shasum -a 256 -c -)
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$tmp/$dmg"
  trap 'hdiutil detach "$mount" && rm -f "$tmp/$dmg" && rmdir "$tmp"' EXIT

  verify_app() {
    plist="$1/Contents/Info.plist"
    codesign --verify --deep --strict "$1"
    [ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" = io.github.chris-clem.Diktat ]
    [ "$(plutil -extract CFBundleShortVersionString raw -o - "$plist")" = 1.8.1 ]
    executable=$(plutil -extract CFBundleExecutable raw -o - "$plist")
    test -x "$1/Contents/MacOS/$executable"
    test -x "$1/Contents/Helpers/LocalSpeech"
    test -s "$1/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
  }
  verify_app "$mount/Diktat.app"
  (
    stage=$(mktemp -d "$dest/.diktat.XXXXXX")
    trap 'rm -rf "$stage"' EXIT
    ditto "$mount/Diktat.app" "$stage/Diktat.app"
    verify_app "$stage/Diktat.app"
    [ ! -e "$app" ] && [ ! -L "$app" ] || exit 1
    mv -n "$stage/Diktat.app" "$app"
    test ! -e "$stage/Diktat.app"
  )
  verify_app "$app"
  echo "Verified Diktat 1.8.1 at $app"
)
```

If any check fails, stop and report the failed step. The checksum verifies the download against the release. The ad-hoc signature checks integrity but does not authenticate the publisher. Never remove quarantine attributes or disable Gatekeeper.

## Hand back to the user

Report the installed path, version and verification result. Leave [first launch and macOS approvals](https://github.com/chris-clem/Diktat#install) to the user. For local transcription, choose **Model → Nano · On-device → Download Nano** and wait for **Ready**. For OpenAI, have them [set up their API key](https://github.com/chris-clem/Diktat#openai-api-key-and-credits) directly in Diktat. Never request the key in chat, read it from Keychain or put it in a command.

For an end-to-end check, the user can dictate a short, non-sensitive phrase into TextEdit and try **Copy Last Dictation**. Only OpenAI mode sends audio to OpenAI and may incur charges. Report transcription as untested until confirmed.
