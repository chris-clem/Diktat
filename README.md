# Diktat

[Download Diktat 1.5.1 for Apple Silicon](https://github.com/chris-clem/Diktat/releases/download/v1.5.1/Diktat-1.5.1-arm64.dmg) · [SHA-256](https://github.com/chris-clem/Diktat/releases/download/v1.5.1/Diktat-1.5.1-arm64.dmg.sha256) · [Agent install](docs/agent-install.md) · [Release notes and checksums](https://github.com/chris-clem/Diktat/releases)

Hold **Right Option (⌥)** to dictate into the active Mac app. Release the key to paste. If the text lands in the wrong field, choose **Copy Last Dictation** from the menu bar and paste it where you want it.

The optional meeting recorder (beta) captures audio from your microphone and a selected app, then exports a timestamped Markdown transcript. The interface is in English. Transcription is configured for English and German.

**Before you start** — Diktat requires macOS 14 or later (14.2 for meetings), an internet connection and your own [OpenAI API key](#openai-api-key-and-credits).

**ChatGPT Plus does not include API credits.** You can keep Plus and [fund API usage separately](https://platform.openai.com/account/billing/overview). No ChatGPT upgrade is required. [Check which plans include credits](https://help.openai.com/en/articles/20001626-api-credits-benefit-for-eligible-chatgpt-subscriptions).

Audio and custom vocabulary go directly to OpenAI. [API usage can incur charges](https://openai.com/api/pricing/), including for retries and both meeting tracks. See [Data and costs](#data-and-costs) before recording sensitive material.

<p>
  <img src="assets/settings.png" alt="Dictation settings with microphone selection and minimal mode" width="46%">
  <img src="assets/history.png" alt="History with an expanded sample dictation, playback and copy controls" width="46%">
</p>

## Install

**Using a coding agent?** Give it this prompt:

> Install Diktat using https://github.com/chris-clem/Diktat/blob/main/docs/agent-install.md. Verify the download before opening it. Stop if Diktat is already installed. Leave permissions and API key entry to me.

**Installing manually?** Save the DMG and its SHA-256 file linked above in Downloads. Before opening the DMG, run:

```sh
cd ~/Downloads
shasum -a 256 -c Diktat-1.5.1-arm64.dmg.sha256
```

1. Continue only if the result is `Diktat-1.5.1-arm64.dmg: OK`. Open the DMG and drag **Diktat** onto **Applications**. Eject the disk image.
2. Open **Diktat** from Applications. This build is ad-hoc signed and **not notarized by Apple**. If macOS cannot verify the developer, first check that you downloaded it from this repository. Only if you trust the app, go to **System Settings → Privacy & Security → Open Anyway** and confirm. See [Apple’s instructions](https://support.apple.com/en-us/102445). If macOS reports malware or a damaged file, stop.
3. Follow [First launch](#first-launch) below. Updates are manual. Quit Diktat before replacing it.

## OpenAI API key and credits

Diktat uses the OpenAI API. You can use it without a ChatGPT subscription. **A ChatGPT login alone does not activate API credits.**

- **Free, Go and Plus** do not include this API credit benefit. Check [API billing](https://platform.openai.com/account/billing/overview) and add funding if your organization has no available balance.
- **Eligible Pro and Business plans** can claim credits after seven days on a paid plan. For example, the $200 Pro tier includes $200 per full monthly cycle. In ChatGPT, open **Settings → Billing** (workspace billing for Business) and claim the benefit. The owner must use the same email for both accounts and link an API organization they own. Business credits are shared. [Eligibility and plan amounts](https://developers.openai.com/api/docs/guides/chatgpt-api-credits)

Check [Credit grants](https://platform.openai.com/settings/organization/billing/credit-grants) in the linked organization. The first grant is prorated. Credits renew automatically while eligible and expire at the end of the billing cycle. Paid credits can be used once the grant runs out.

1. Open [OpenAI API keys](https://platform.openai.com/api-keys). Select the funded organization and project. For a team, ask the owner for access to that API project.
2. Click **Create new secret key**, name it **Diktat** and copy it while it is visible. [OpenAI only shows the full key once](https://help.openai.com/en/articles/4936850-where-do-i-find-my-openai-api-key).
3. Paste it directly into **Diktat → Settings → OpenAI** and click **Save**. Diktat stores it in macOS Keychain. Keep it out of chats, screenshots, shell commands and issue reports.

## Build from source

Build from source on a Mac with Xcode and Swift 6. Run these commands from the repository root.

```sh
scripts/check.sh
scripts/build.sh
open -R .build/Diktat.app
```

**Upgrading an existing build?** The default bundle identifier is `io.github.chris-clem.Diktat`. To keep your settings, Keychain lookup and history location, use the installed app’s identifier. Replace the `scripts/build.sh` line above with the following before replacing the installed copy.

```sh
bundle_id="$(plutil -extract CFBundleIdentifier raw -o - /Applications/Diktat.app/Contents/Info.plist)" &&
  DIKTAT_BUNDLE_ID="$bundle_id" scripts/build.sh
```

Quit any running copy of Diktat. In Finder, drag the highlighted app to **Applications** and open it there.

## First launch

1. Look for the microphone in the menu bar.
2. Follow [OpenAI API key and credits](#openai-api-key-and-credits) to set up transcription.
3. Grant **Microphone** access for recording and **Accessibility** for pasting. If the **Global shortcuts** row still shows **Allow…**, allow Diktat under **Input Monitoring**. Click **Check Again** or restart Diktat if prompted.
4. Disable conflicting Right Option shortcuts in other apps. Try a short sentence in TextEdit.

The build script signs locally by default. To use an installed signing identity, set `SIGN_IDENTITY` when running the script. After an ad-hoc update, macOS may require fresh approvals. If pasting fails even with Accessibility enabled, restart Diktat. If needed, remove only Diktat from **System Settings → Privacy & Security → Accessibility** and add the installed copy again.

## Dictate

| Action | How |
| --- | --- |
| Push to talk | Hold Right ⌥, wait for the dots to turn white, speak and release. |
| Hands-free | Double-tap Right ⌥ to start. Tap it again to finish. |
| Cancel recording | Press Escape while recording. A key combination while holding Right ⌥ also cancels dictation. |
| Retry a failed upload | Choose **Retry Transcription**, then **Copy Last Dictation**. A retry skips automatic paste. |
| Recover a missed paste | Choose **Copy Last Dictation** from the menu bar, focus the intended field and press ⌘V. |

**Copy Last Dictation** is always visible and disabled until a transcript is available. It copies text, even with history off. Diktat keeps the latest successful result in memory for the session. With history on, the newest saved dictation is available after a restart.

Dictations stop after 20 minutes. Pressing Escape during transcription cancels the request and keeps the recording in memory for retry. Discarding the recording or quitting the app clears pending audio.

### Settings

- **Microphone** defaults to the built-in mic, even with Bluetooth headphones. Macs without a built-in mic use the system default. If a device you selected disconnects, reconnect it or pick another. Bluetooth can take a moment to start. This selection only affects dictation.
- **Minimal mode** shows just the microphone level. Turn it off to see progress and live text when streaming is enabled. **OpenAI → Transcribe as you speak** separately controls when Diktat sends audio.
- **Custom vocabulary** accepts names and technical terms separated by commas or newlines.
- **History** is off by default. Enable it in the History tab to save up to 20 dictations with audio. Open **History…** from the menu bar, click a preview to expand it or use the copy icon. With a row selected, use Return to expand, Space to play or pause, ⌘C to copy and Delete to request removal. Turning history off requires confirmation and clears saved dictations and the latest result. Meeting files are separate.

## Record a meeting (beta)

1. **Ask everyone for permission to record and send audio to OpenAI.** Join the call, then choose **Record Meeting…** or press ⌃⇧M. The shortcut also reaches the active app.
2. Choose the app playing the call. For a browser call, choose the browser and pause audio in unrelated tabs. Check the destination folder, confirm consent and click **Start Recording**. Allow system audio capture when prompted.
3. Check both meters while people speak. **Local** captures the macOS default microphone **even when you mute yourself in the call**. **Online** captures the selected app’s output, including other tabs and windows. These labels identify audio sources. Multiple people on one track share a label.
4. If you hear others but the Online meter stays flat, click ↻ to reconnect that source. Diktat also retries once if the app reports active output but the initial signal stays silent. Silence during a solo call can trigger the same warning.
5. Close the window to continue in the background. Use the menu to pause, resume or **End Meeting and Export**. Right Option and Escape do not end meetings. Ordinary dictation is unavailable while a meeting is active.

**Meeting reminders** check locally whether a supported app is using the microphone. Detection reads no audio samples, calendars or web pages. Other microphone use can trigger a suggestion, and muted calls may be missed. Recording always requires a manual start.

**Transcript limits.** Diktat splits each track at pauses or after about 24 seconds. Timestamps are approximate and exclude pauses. Overlapping turns may appear out of order. Speaker playback can bleed into the microphone. Try a short two-person call and verify both tracks before relying on meeting capture.

**Recovery.** Diktat saves each section before queuing it for transcription. If a request fails, recording continues locally. **Try Again** rebuilds the queue from disk and skips sections with a saved transcript. After an interruption, select the original folder and use **Recover Unfinished Meetings** in the Meetings tab. A crash can lose the last unsaved section.

## Data and costs

- **Network.** By default, dictation streams audio to OpenAI using `gpt-live-transcribe`. If streaming fails or no final text arrives within five seconds of stopping, Diktat can resend the entire recording using `gpt-transcribe`. Both requests may incur charges. Disable **Transcribe as you speak** to upload only after stopping. Meetings use `gpt-transcribe` for each track. Canceling cannot recall audio already sent.
- **Clipboard.** Automatic paste temporarily replaces the general clipboard and sends ⌘V. Diktat restores the previous contents unless the clipboard changed. Some apps cannot reliably report focus or accept paste. Manual copies stay on the clipboard. Clipboard managers may retain text.
- **Dictation files.** Diktat removes temporary M4A files on normal stop or cancellation. Optional history stores unencrypted text and audio under `~/Library/Application Support/<bundle-id>/History`. Backups may retain copies after deletion.
- **Meeting files.** Markdown exports default to `~/Documents/Meetings`. Diktat stages unencrypted WAV files and text in a hidden `.diktat-<UUID>` subfolder and attempts to remove them after export. Two continuous tracks take about 346 MB per hour. Synced folders may copy temporary files to the cloud.

See [Security](SECURITY.md) for key removal and private reporting.

## Development

`scripts/check.sh` validates the bundle metadata and build script, runs strict formatting checks with `xcrun swift-format` and runs the tests. CI runs the same checks, builds the release app and verifies the disk image. Branch pushes and pull requests skip macOS CI when all changes are Markdown files, files under `docs/` or the two README screenshots. Tag pushes always run CI. To package a clean Apple Silicon build locally, run `scripts/dmg.sh` after `scripts/build.sh` with the default bundle identifier. The DMG and SHA-256 file appear in `.build/`.

For a manual smoke test, dictate into TextEdit with and without live preview. Switch fields during transcription, check clipboard restoration and copy the last result with history off. Enable history, restart and verify that the newest saved result is available. Try offline retry, Escape, hands-free mode and a headset. For meetings, test pause and resume in a consented two-person call and verify both tracks in the exported Markdown.

## License

[MIT](LICENSE)
