import AVFoundation
import SwiftUI

struct Preferences: View {
    @ObservedObject var app: Controller

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Transcription(app: app, meeting: app.meeting, nano: app.nano)
            if !app.error.isEmpty {
                Text(app.error).foregroundStyle(.red).textSelection(.enabled).lineLimit(2).help(app.error)
            }
            if !app.microphone || !app.access || !app.listening {
                permissions
            }
            Picker("Section", selection: $app.tab) {
                Text("Dictation").tag(Controller.Tab.dictation)
                Text("Meetings").tag(Controller.Tab.meetings)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity)
            if app.tab == .dictation {
                if app.pending != nil && !app.busy {
                    HStack {
                        Button("Retry Transcription") { app.retry() }.disabled(!app.ready)
                        Button("Discard") {
                            app.cancel()
                            app.error = ""
                        }
                    }.padding(.top, 8)
                }

                GroupBox {
                    VStack(spacing: 10) {
                        HStack {
                            Label("Right ⌥", systemImage: "keyboard")
                            Spacer()
                            Text("Hold to dictate or double-tap for hands-free").foregroundStyle(
                                .secondary)
                        }
                        Divider()
                        HStack {
                            Label("Microphone", systemImage: "mic")
                            Spacer()
                            MicrophonePicker().labelsHidden().frame(width: 260).disabled(app.recording)
                        }
                        Divider()
                        HStack {
                            Label("Minimal mode", systemImage: "waveform")
                            Spacer()
                            Toggle("Minimal mode", isOn: $app.minimalMode).labelsHidden()
                                .toggleStyle(.switch).disabled(app.recording || app.busy)
                                .help("Show only the microphone level while dictating.")
                        }
                        Divider()
                        HStack {
                            Label("Transcribe as you speak", systemImage: "text.bubble")
                            Spacer()
                            if !app.mode.usesCloud {
                                Text("OpenAI only").font(.callout).foregroundStyle(.secondary)
                            }
                            Toggle(
                                "Transcribe as you speak",
                                isOn: Binding(
                                    get: { app.mode.usesCloud && app.liveEnabled },
                                    set: { app.liveEnabled = $0 }
                                )
                            ).labelsHidden().toggleStyle(.switch)
                                .disabled(!app.mode.usesCloud || app.recording || app.busy)
                        }.help(
                            "Stream audio to OpenAI during dictation. Turn off Minimal mode to see live text."
                        )
                        if app.mode.usesCloud {
                            Divider()
                            HStack {
                                Label("Custom vocabulary", systemImage: "book")
                                TextField(
                                    "Custom vocabulary", text: $app.keywords,
                                    prompt: Text("Names and terms, separated by commas")
                                )
                                .labelsHidden().textFieldStyle(.roundedBorder).disabled(
                                    app.recording || app.busy)
                            }
                        }
                    }.labelStyle(.titleAndIcon).padding(8)
                }
                HistoryView(history: app.history, meeting: app.meeting, recording: app.recording)

            } else {
                MeetingView(meeting: app.meeting, app: app)
            }
            Divider()
            Toggle("Launch at login", isOn: Binding(get: { app.login }, set: { app.setLogin($0) }))
                .toggleStyle(.checkbox).font(.callout)
        }
        .padding(20)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 610, idealHeight: 680, alignment: .topLeading)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            app.refresh()
            if app.tab == .meetings { app.meeting.refreshFiles() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow, window.title == "Diktat" else { return }
            app.history.stop()
        }
    }

    private var permissions: some View {
        HStack {
            Text("Allow access").foregroundStyle(.secondary)
            permission("Microphone", app.microphone) {
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: .audio)
                        app.refresh()
                    }
                } else {
                    privacy("Microphone")
                }
            }
            permission("Accessibility", app.access) {
                _ = AXIsProcessTrustedWithOptions(
                    ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                privacy("Accessibility")
            }
            permission("Global shortcuts", app.listening) {
                _ = CGRequestListenEventAccess()
                app.refresh()
                if !app.listening { privacy("ListenEvent") }
            }

            Spacer()
            Button("Check Again") { app.refresh() }
        }.controlSize(.small)
    }

    @ViewBuilder private func permission(_ title: String, _ granted: Bool, action: @escaping () -> Void)
        -> some View
    {
        if !granted { Button(title, action: action) }
    }
    private func privacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

}

private struct Transcription: View {
    @ObservedObject var app: Controller
    @ObservedObject var meeting: Meeting
    @ObservedObject var nano: LocalModel
    @State private var key = ""
    @State private var editing = false
    @State private var removeKey = false
    @State private var removeModel = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("Model", selection: Binding(get: { app.mode }, set: { app.selectMode($0) })) {
                    ForEach(DictationMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }.fixedSize().disabled(app.modeLocked || nano.progress != nil)
                    .help("Applies to dictation and meetings")
                Spacer()
                if app.mode.usesCloud {
                    keyControls.disabled(
                        app.recording || app.busy || (meeting.active && meeting.phase != .failed))
                } else {
                    modelControls
                }
            }
            if app.mode.usesCloud {
                Text("OpenAI receives audio for both features and custom vocabulary only for dictation.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let issue = nano.issue {
                Text(issue).foregroundStyle(.red)
            } else {
                Text("Nano transcribes dictation and meetings on this Mac. No audio is uploaded.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .onChange(of: app.mode) { clearDraft() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if (note.object as? NSWindow)?.title == "Diktat" { clearDraft() }
        }
    }

    private func clearDraft() {
        key = ""
        editing = false
    }

    @ViewBuilder private var keyControls: some View {
        if app.hasKey && !editing {
            Label("API key saved", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            Button("Change") { editing = true }
            Button {
                removeKey = true
            } label: {
                Label("Remove API key", systemImage: "trash").labelStyle(.iconOnly)
            }.help("Remove API key")
                .confirmationDialog(
                    "Remove the OpenAI API key from this Mac?", isPresented: $removeKey,
                    titleVisibility: .visible
                ) {
                    Button("Remove Key", role: .destructive) {
                        app.save("")
                        clearDraft()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This won’t revoke the key at OpenAI.")
                }
        } else {
            SecureField("OpenAI API key", text: $key).textFieldStyle(.roundedBorder)
            Button("Save") {
                app.save(key)
                clearDraft()
            }
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if app.hasKey { Button("Cancel") { clearDraft() } }
        }
    }

    @ViewBuilder private var modelControls: some View {
        if let progress = nano.progress {
            ProgressView(value: progress).progressViewStyle(.linear)
            Text(progress, format: .percent).monospacedDigit()
            Button("Cancel") { nano.cancel() }
        } else if nano.ready {
            Label("Ready", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            Button("Remove…") { removeModel = true }.disabled(app.modeLocked)
                .confirmationDialog(
                    "Remove Nano from your Mac?", isPresented: $removeModel, titleVisibility: .visible
                ) {
                    Button("Remove Model", role: .destructive) { if !app.modeLocked { nano.remove() } }
                }
        } else {
            Button("Download Nano (567 MB)") { nano.download() }.help("Download from Hugging Face")
        }
    }
}

private struct MicrophonePicker: View {
    @AppStorage(Microphone.preferenceKey) private var selection = Microphone.builtIn
    @State private var options: [Microphone.Option] = []

    var body: some View {
        Picker("Microphone", selection: $selection) {
            ForEach(options) { option in
                Text(option.name).tag(option.id)
            }
            if !options.contains(where: { $0.id == selection }) {
                Text(Microphone.resolvedOption(selection, options: options)?.name ?? "Unavailable").tag(
                    selection)
            }
        }
        .onAppear { options = Microphone.options() }
        .onReceive(
            NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
                .merge(
                    with: NotificationCenter.default.publisher(
                        for: AVCaptureDevice.wasDisconnectedNotification)
                )
                .merge(
                    with: NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
                )
                .receive(on: DispatchQueue.main)
        ) { _ in options = Microphone.options() }
    }
}
