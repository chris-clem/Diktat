import AVFoundation
import SwiftUI

struct Preferences: View {
    @ObservedObject var app: Controller
    @State private var expanded = false
    @State private var key = ""
    @State private var removeKey = false

    var body: some View {
        VStack(spacing: 0) {
            if !app.error.isEmpty {
                Text(app.error).foregroundStyle(.red).textSelection(.enabled).padding(.horizontal)
            }
            if app.pending != nil && !app.busy {
                HStack {
                    Button("Retry Transcription") { app.retry() }.disabled(!app.hasKey)
                    Button("Discard") {
                        app.cancel()
                        app.error = ""
                    }
                }.padding(.top, 8)
            }
            TabView(selection: $app.tab) {
                setup.tabItem { Label("Settings", systemImage: "gearshape") }.tag(
                    Controller.Tab.settings)
                MeetingView(meeting: app.meeting, app: app)
                    .tabItem { Label("Meetings", systemImage: "person.2") }.tag(Controller.Tab.meetings)
                HistoryView(history: app.history, meeting: app.meeting, recording: app.recording).tabItem {
                    Label("History", systemImage: "clock")
                }.tag(Controller.Tab.history)
            }.padding(12)
        }
        .frame(width: 564, height: 590)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            app.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow, window.title == "Diktat" else { return }
            key = ""
            app.history.stop()
        }
    }

    private var setup: some View {
        Form {
            Section("Dictation") {
                LabeledContent("Right ⌥") {
                    Text("Hold to dictate or double-tap for hands-free").foregroundStyle(.secondary)
                }
                MicrophonePicker().disabled(app.recording)
                Toggle("Minimal mode", isOn: $app.minimalMode)
                    .disabled(app.recording || app.busy).help(
                        "Show only the microphone level while dictating.")
                TextField(
                    "Custom vocabulary", text: $app.keywords, prompt: Text("Names, terms, acronyms"),
                    axis: .vertical
                ).lineLimit(1...3)
            }
            Section {
                Toggle("Meeting reminders", isOn: $app.detectMeetings)
                Toggle("Launch at login", isOn: Binding(get: { app.login }, set: { app.setLogin($0) }))
            } footer: {
                Text("Diktat can suggest recording when a meeting app uses your microphone.")
            }
            Section {
                DisclosureGroup(
                    "OpenAI",
                    isExpanded: Binding(
                        get: { expanded || !app.hasKey }, set: { expanded = $0 }
                    )
                ) {
                    HStack {
                        SecureField(app.hasKey ? "New API key" : "OpenAI API key", text: $key)
                            .textFieldStyle(.roundedBorder)
                        Button("Save") {
                            app.save(key)
                            key = ""
                        }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if app.hasKey {
                            Button("Remove Key…") { removeKey = true }
                                .confirmationDialog(
                                    "Remove the OpenAI API key from this Mac?", isPresented: $removeKey,
                                    titleVisibility: .visible
                                ) {
                                    Button("Remove Key", role: .destructive) {
                                        app.save("")
                                        key = ""
                                    }
                                    Button("Cancel", role: .cancel) {}
                                } message: {
                                    Text(
                                        "You’ll need to enter a key again to transcribe. This won’t revoke the key at OpenAI."
                                    )
                                }
                        }
                    }
                    Toggle("Transcribe as you speak", isOn: $app.liveEnabled)
                        .disabled(app.recording || app.busy)
                }
            } footer: {
                Text(
                    app.liveEnabled
                        ? "Audio and vocabulary are sent to OpenAI as you speak."
                        : "Audio and vocabulary are sent to OpenAI when you finish.")
            }
            if !app.microphone || !app.access || !app.listening {
                Section("Permissions") {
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
                    permission("Accessibility for pasting", app.access) {
                        _ = AXIsProcessTrustedWithOptions(
                            ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                        privacy("Accessibility")
                    }
                    permission("Global shortcuts", app.listening) {
                        _ = CGRequestListenEventAccess()
                        app.refresh()
                        if !app.listening { privacy("ListenEvent") }
                    }
                    Button("Check Again") { app.refresh() }
                }
            }
        }.formStyle(.grouped)
    }

    private func permission(_ title: String, _ granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…", action: action)
            }
        }
    }

    private func privacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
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
                Text("Disconnected").tag(selection)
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
