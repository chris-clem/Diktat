# Diktat

[Download Diktat 1.8.1 for Apple Silicon](https://github.com/chris-clem/Diktat/releases/download/v1.8.1/Diktat-1.8.1-arm64.dmg) · [SHA-256](https://github.com/chris-clem/Diktat/releases/download/v1.8.1/Diktat-1.8.1-arm64.dmg.sha256) · [Agent install](docs/agent-install.md) · [Release notes and checksums](https://github.com/chris-clem/Diktat/releases)

Hold **Right Option (⌥)** to dictate into the active text field. Release to paste. Double-tap for hands-free dictation. Missed the cursor? Choose **Copy Last Dictation** from the menu bar.

Diktat runs on Apple Silicon Macs with macOS 14 or later. [Meeting recording](#record-a-meeting-beta) (beta) requires 14.2 or later and exports a timestamped Markdown transcript with separate microphone and app audio tracks.

Choose one model for both dictation and meetings in **Settings**.

- **[Nano · On-device](#on-device-dictation)** works offline after a one-time 567 MB download. No API key, account or Python required. It detects 14 languages, including German and English.
- **[OpenAI](#openai-api-key-and-credits)** is selected by default. It supports live dictation previews and custom vocabulary for German and English. OpenAI receives audio for both features and custom vocabulary only for dictation. You need a funded API key. ChatGPT Plus does not include API credits.

The interface is in English. See [Data and costs](#data-and-costs) before recording sensitive material.

<p>
  <img src="assets/settings.png" alt="Dictation settings with microphone selection and minimal mode" width="46%">
  <img src="assets/history.png" alt="On-device meeting setup and history with sample Markdown transcripts" width="46%">
</p>

## Install

**Using a coding agent?** Give it this prompt:

> Install Diktat using https://github.com/chris-clem/Diktat/blob/main/docs/agent-install.md. Verify the download before opening it. Stop if Diktat is already installed. Leave macOS approvals and model selection to me.

**Installing manually?** Save the DMG and its SHA-256 file linked above in Downloads. Before opening the DMG, run:

```sh
cd ~/Downloads
shasum -a 256 -c Diktat-1.8.1-arm64.dmg.sha256
```

1. Continue only if the result is `Diktat-1.8.1-arm64.dmg: OK`. Open the DMG and drag **Diktat** onto **Applications**. Eject the disk image.
2. Open **Diktat** from Applications. This build is ad-hoc signed and **not notarized by Apple**. If macOS cannot verify the developer, first check that you downloaded it from this repository. Only if you trust the app, go to **System Settings → Privacy & Security → Open Anyway** and confirm. See [Apple’s instructions](https://support.apple.com/en-us/102445). If macOS reports malware or a damaged file, stop.
3. Follow [First launch](#first-launch) below. Updates are manual. Quit Diktat before replacing it.

## OpenAI API key and credits

Skip this section for on-device dictation. You can use it without a ChatGPT subscription. **A ChatGPT login alone does not activate API credits.**

- **Free, Go and Plus** do not include this API credit benefit. Check [API billing](https://platform.openai.com/account/billing/overview) and add funding if your organization has no available balance.
- **Eligible Pro and Business plans** can claim credits after seven days on a paid plan. For example, the $200 Pro tier includes $200 per full monthly cycle. In ChatGPT, open **Settings → Billing** (workspace billing for Business) and claim the benefit. The owner must use the same email for both accounts and link an API organization they own. Business credits are shared. [Eligibility and plan amounts](https://developers.openai.com/api/docs/guides/chatgpt-api-credits)

Check [Credit grants](https://platform.openai.com/settings/organization/billing/credit-grants) in the linked organization. The first grant is prorated. Credits renew automatically while eligible and expire at the end of the billing cycle. Paid credits can be used once the grant runs out.

1. Open [OpenAI API keys](https://platform.openai.com/api-keys). Select the funded organization and project. For a team, ask the owner for access to that API project.
2. Click **Create new secret key**, name it **Diktat** and copy it while it is visible. [OpenAI only shows the full key once](https://help.openai.com/en/articles/4936850-where-do-i-find-my-openai-api-key).
3. Open **Settings** from the Diktat menu. Choose **OpenAI** under **Model**. Paste the key and click **Save**. Diktat stores it in macOS Keychain. Keep it out of chats, screenshots, shell commands and issue reports.

## Build from source

Use Xcode with Swift 6.3 or later and the Metal toolchain. The first build fetches the pinned MLX dependencies and compiles the helper. Run these commands from the repository root.

```sh
xcrun metal --version || xcodebuild -downloadComponent MetalToolchain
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
2. Choose [on-device dictation](#on-device-dictation) or follow [OpenAI API key and credits](#openai-api-key-and-credits) to set up transcription.
3. Grant **Microphone** access for recording and **Accessibility** for pasting. If **Global shortcuts** still appears under **Allow access**, allow Diktat under **Input Monitoring**. Click **Check Again** or restart Diktat if prompted.
4. Disable conflicting Right Option shortcuts in other apps. Try a short sentence in TextEdit.

The build script signs locally by default. To use an installed signing identity, set `SIGN_IDENTITY` when running the script. After an ad-hoc update, macOS may require fresh approvals. If pasting fails even with Accessibility enabled, restart Diktat. If needed, remove only Diktat from **System Settings → Privacy & Security → Accessibility** and add the installed copy again.

## On-device dictation

Open **Settings…** (⌘,) from the menu bar. One **Model** menu applies to both **Dictation** and **Meetings**. Each has its own history. Missing permissions appear above the two sections. **Launch at login** is at the bottom.

For offline transcription choose **Nano · On-device**, click **Download Nano (567 MB)** and wait for **Ready**. Nano detects 14 languages automatically, including German and English. Press Right Option as usual. Text appears after you finish.

Diktat downloads the 8-bit MLX version of Cohere’s [Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) (Apache-2.0) from Hugging Face, verifies SHA-256 checksums and stores the files under `~/Library/Application Support/<bundle ID>/Models`. Use **Remove…** to free space.

After download, dictation runs offline without Python or an API key. The helper reads a temporary audio file on your Mac. A failed transcription stays local, including retries. Finish or discard a pending recording before changing modes. Meetings and reminders also work offline. Live dictation previews and custom vocabulary require OpenAI. History and clipboard settings apply in either mode.

## Dictate

| Action | How |
| --- | --- |
| Push to talk | Hold Right ⌥, wait for the dots to turn white, speak and release. |
| Hands-free | Double-tap Right ⌥ to start. Tap it again to finish. |
| Cancel recording | Press Escape while recording. A key combination while holding Right ⌥ also cancels dictation. |
| Retry a failed transcription | Choose **Retry Transcription**, then **Copy Last Dictation**. A retry skips automatic paste. |
| Recover a missed paste | Choose **Copy Last Dictation** from the menu bar, focus the intended field and press ⌘V. |

**Copy Last Dictation** is always visible and disabled until a transcript is available. It copies text, even with history off. Diktat keeps the latest successful result in memory for the session. With history on, the newest saved dictation is available after a restart.

Dictations stop after 20 minutes. Pressing Escape during transcription cancels the request and keeps the recording in memory for retry. Discarding the recording or quitting the app clears pending audio.

### Settings

- **Microphone** defaults to the built-in mic, even with Bluetooth headphones. Macs without a built-in mic use the system default. If your preferred external microphone is disconnected, the next dictation uses the built-in mic (or the system default on Macs without one). Reconnecting the preferred mic restores it for subsequent dictations. Unplugging mid-dictation stops capture and keeps the recorded portion available for transcription. Bluetooth can take a moment to start. This selection only affects dictation.
- **Minimal mode** shows just the microphone level. Turn it off to see progress and live text when streaming is enabled. **Dictation → Transcribe as you speak** separately controls when Diktat sends audio.
- **Dictation → Custom vocabulary** applies only to OpenAI dictation. Meeting uploads never include this list, even on retry or recovery. Separate names and technical terms with commas. Nano does not use this list.
- **History** is off by default. Enable it under **Dictation → History** to save up to 20 dictations with audio. Open **Dictation History…** from the menu bar, click a preview to expand it or use the copy icon. With a row selected, use Return to expand, Space to play or pause, ⌘C to copy and Delete to request removal. Turning history off requires confirmation and clears saved dictations and the latest result. Meeting files are separate.

## Record a meeting (beta)

1. **Ask everyone for permission to record and transcribe.** For OpenAI mode, also ask for permission to send audio to OpenAI. Join the call, then choose **Record Meeting…** or press ⌃⇧M. The shortcut also reaches the active app.
2. Check the model shown at the top. Choose the app playing the call. For a browser call, choose the browser and pause audio in unrelated tabs. Check the destination folder, confirm consent and click **Start Recording**. Allow system audio capture when prompted.
3. Check both meters while people speak. **Local** captures the macOS default microphone **even when you mute yourself in the call**. **Online** captures the selected app’s output, including other tabs and windows. These labels identify audio sources. Multiple people on one track share a label.
4. If you hear others but the Online meter stays flat, click ↻ to reconnect that source. Diktat also retries once if the app reports active output but the initial signal stays silent. Silence during a solo call can trigger the same warning.
5. Close the window to continue in the background. Use the menu to pause, resume or **End Meeting and Export**. Right Option and Escape do not end meetings. Ordinary dictation is unavailable while a meeting is active.

**Meeting reminders** check locally whether a supported app is using the microphone. Detection reads no audio samples, calendars or web pages. Other microphone use can trigger a suggestion, and muted calls may be missed. Recording always requires a manual start.

**Transcript limits.** Diktat splits each track at pauses or after about 24 seconds. Timestamps are approximate and exclude pauses. Overlapping turns may appear out of order. Speaker playback can bleed into the microphone. Try a short two-person call and verify both tracks before relying on meeting capture.

**Meeting history.** The Meetings view lists the 20 most recent recognizable Diktat Markdown exports in the selected folder, including older German exports. Open a file or reveal it in Finder. Older files stay in the folder. Changing folders changes the list. Dictation history settings do not affect meetings.

**Recovery.** Diktat saves each section before queuing it for transcription. If a request fails, recording continues locally. **Try Again** rebuilds the queue from disk and skips sections with a saved transcript. After an interruption, choose the original provider and click **Recover** in Meetings. On-device recordings can be recovered into the currently selected export folder. For OpenAI recordings, select the original folder and confirm the upload. Recordings from 1.5.1 use OpenAI. Diktat never switches a local recording to cloud transcription. A crash can lose the last unsaved section.

## Data and costs

- **OpenAI mode.** By default, dictation streams audio to OpenAI using `gpt-live-transcribe`. If streaming fails or no final text arrives within five seconds of stopping, Diktat can resend the entire recording using `gpt-transcribe`. Both requests may incur charges. Disable **Transcribe as you speak** to upload only after stopping. Meetings use `gpt-transcribe` for each track. Canceling cannot recall audio already sent.
- **Clipboard.** Automatic paste temporarily replaces the general clipboard and sends ⌘V. Diktat restores the previous contents unless the clipboard changed. Some apps cannot reliably report focus or accept paste. Manual copies stay on the clipboard. Clipboard managers may retain text.
- **Dictation files.** Diktat removes temporary M4A files on normal stop or cancellation. Optional history stores unencrypted text and audio under `~/Library/Application Support/<bundle-id>/History`. Backups may retain copies after deletion.
- **Meeting files.** Markdown exports default to `~/Documents/Meetings`. On-device mode stages unencrypted WAV files and text in backup-excluded folders under `~/Library/Application Support/<bundle-id>/MeetingAudio`. OpenAI mode stages them in a hidden `.diktat-<UUID>` subfolder of the export folder. Diktat attempts to remove the working files after export. Two continuous tracks take about 346 MB per hour. Synced folders can copy exported text and any temporary files in that folder to the cloud.

See [Security](SECURITY.md) for key removal and private reporting.

## Development

`scripts/check.sh` validates the bundle metadata and build script, runs strict formatting checks with `xcrun swift-format` and runs the tests. CI runs the same checks, builds the release app and verifies the disk image. Branch pushes and pull requests skip macOS CI when all changes are Markdown files, files under `docs/` or the two README screenshots. Tag pushes always run CI. To package a clean Apple Silicon build locally, run `scripts/dmg.sh` after `scripts/build.sh` with the default bundle identifier. The DMG and SHA-256 file appear in `.build/`.

For a manual smoke test, dictate into TextEdit with and without live preview. Switch fields during transcription, check clipboard restoration and copy the last result with history off. Enable history, restart and verify that the newest saved result is available. Try offline retry, Escape, hands-free mode and a headset. For meetings, test pause and resume in a consented two-person call and verify both tracks in the exported Markdown.

### Testing automatic paste

Run `scripts/check.sh` for the non-interactive tests. For an end-to-end paste check on a Mac with a desktop session, run the following from a terminal with Accessibility access. The test briefly focuses its own window, enables Secure Input and temporarily replaces the clipboard. Leave focus in that window until it exits.

```sh
mkdir -p .build
swiftc -swift-version 6 Sources/Dictation/Insertion.swift scripts/PasteSmoke.swift -o .build/PasteSmoke
.build/PasteSmoke
```

The test checks delivery to an editable text area and rejects a changed target and a password field. If Secure Input is active and Diktat cannot verify the editor, use **Copy Last Dictation**.

## License

Diktat is distributed under the [MIT license](LICENSE). The app includes third-party notices in `Contents/Resources/ThirdPartyNotices.txt`. The optional [Nano model](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) is licensed separately under Apache-2.0.
