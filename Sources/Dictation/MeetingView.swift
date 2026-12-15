import SwiftUI

struct MeetingMenu: View {
    @ObservedObject var meeting: Meeting
    @ObservedObject var app: Controller
    var body: some View {
        Button(meeting.active ? "Show Meeting…" : "Record Meeting…") {
            meeting.show(app)
        }.keyboardShortcut("m", modifiers: [.control, .shift])
        if meeting.phase == .capturing {
            Button("Pause Meeting") { meeting.pause() }
        }
        if meeting.phase == .paused {
            Button("Resume Meeting") { meeting.resume() }
        }
        if meeting.phase == .capturing || meeting.phase == .paused {
            Button("End Meeting and Export") { meeting.finish() }
        }

    }
}

struct MeetingLabel: View {
    @ObservedObject var meeting: Meeting
    let symbol: String
    var body: some View {
        switch meeting.phase {
        case .idle: Image(systemName: symbol).accessibilityLabel("Diktat")
        case .capturing:
            let warning = meeting.checkOnlineAudio || !meeting.notice.isEmpty || !meeting.problem.isEmpty
            Text("🔴 " + meeting.clock + (warning ? " ⚠" : ""))
                .monospacedDigit()
        case .paused: Text("Ⅱ " + meeting.clock).monospacedDigit()
        case .finishing: Image(systemName: "text.badge.checkmark")
        case .failed: Image(systemName: "exclamationmark.triangle")
        }
    }
}

struct MeetingView: View {
    @ObservedObject var meeting: Meeting
    @ObservedObject var app: Controller
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill").font(.title2)
                Text(
                    meeting.active
                        ? "Meeting · " + (meeting.seconds < 0 ? "Recovering" : meeting.clock)
                        : "Record Meeting"
                )
                .font(.title2.bold()).monospacedDigit()
                Spacer()
            }
            if !meeting.problem.isEmpty {
                Text(meeting.problem).foregroundStyle(.red).textSelection(.enabled)
            }
            if !meeting.notice.isEmpty { Text(meeting.notice).foregroundStyle(.orange) }
            if !meeting.active {
                setup
            } else {
                if meeting.phase == .capturing {
                    HStack(spacing: 24) {
                        meter("Local", level: meeting.meters.local.level)
                        meter("Online", level: meeting.meters.remote.level)
                        Button {
                            meeting.reconnectOnline()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }.disabled(meeting.reconnecting).help("Reconnect online audio")
                            .accessibilityLabel("Reconnect online audio")
                    }
                    if meeting.checkOnlineAudio {
                        Label(
                            "No online audio detected. If you can hear others, click ↻ to reconnect.",
                            systemImage: "exclamationmark.triangle"
                        ).font(.callout).foregroundStyle(.secondary)
                    }
                }
                transcript
                if meeting.phase == .finishing {
                    ProgressView("Saving transcript…").controlSize(.small)
                } else {
                    HStack {
                        if meeting.phase == .failed {
                            Button("Finish Later") { meeting.leaveForLater() }
                        } else if meeting.phase == .paused {
                            Button("Resume") { meeting.resume() }
                        } else {
                            Button("Pause") { meeting.pause() }
                        }
                        Spacer()
                        if !meeting.problem.isEmpty {
                            Button("Try Again") { app.retryMeeting() }.disabled(!app.hasKey)
                        }
                        if meeting.phase != .failed {
                            Button("End Meeting") { meeting.finish() }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onAppear { meeting.prepare() }
    }

    private func meter(_ name: String, level: Double) -> some View {
        HStack {
            Text(name).font(.callout).foregroundStyle(.secondary)
            ProgressView(value: level).progressViewStyle(.linear).tint(.green)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(level * 100)) percent")
    }

    private var transcript: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(meeting.lines) { line in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(line.track == "local" ? "Local" : "Online").fontWeight(.semibold)
                                Text(String(format: "%02d:%02d", line.index / 60, line.index % 60))
                                    .monospacedDigit()
                            }.font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: line.text).textSelection(.enabled).fixedSize(
                                horizontal: false, vertical: true)
                        }.id(line.id)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if meeting.lines.isEmpty {
                    Text(
                        meeting.phase == .paused
                            ? "Paused" : "Your transcript will appear here in sections."
                    )
                    .foregroundStyle(.secondary)
                }
            }
            .onChange(of: meeting.lines.count, initial: true) {
                if let last = meeting.lines.last { reader.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var setup: some View {
        Group {
            if let result = meeting.result {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([result])
                } label: {
                    Label(result.lastPathComponent, systemImage: "doc.text")
                }.buttonStyle(.link)
            }
            TextField("Meeting title (optional)", text: $meeting.title).textFieldStyle(.roundedBorder)
            Picker("Audio source", selection: $meeting.source) {
                Text("Choose an app").tag(nil as NSRunningApplication?)
                ForEach(meeting.apps, id: \.processIdentifier) { source in
                    Text(source.localizedName ?? "App").tag(Optional(source))
                }
            }
            .onChange(of: meeting.source) { meeting.consent = false }
            Text(
                "For Google Meet, choose your browser. Other tabs may be recorded. Muting yourself in the meeting won’t mute your mic in Diktat."
            ).foregroundStyle(.secondary)
            Divider()
            HStack {
                Button {
                    meeting.openFolder()
                } label: {
                    Label(meeting.folder.lastPathComponent, systemImage: "folder")
                }.buttonStyle(.link).help(meeting.folder.path)
                Spacer()
                Button("Change Folder…") { meeting.chooseFolder() }
            }
            if !meeting.unfinished.isEmpty {
                Menu("Recover Unfinished Meetings") {
                    ForEach(meeting.unfinished, id: \.self) { url in
                        Button((try? meeting.store.title(in: url)) ?? "Meeting") { app.recoverMeeting(url) }
                    }
                }.disabled(!app.hasKey || app.recording || app.busy || app.pending != nil)
            }
            Text(
                "OpenAI transcribes the audio. Diktat keeps only the transcript after export."
            ).foregroundStyle(.secondary)
            Toggle(
                "Everyone agreed to recording and transcription.", isOn: $meeting.consent)
            HStack {
                if !app.hasKey || !app.microphone { Button("Set Up Diktat…") { app.showSettings() } }
                Spacer()
                Button("Start Recording") { app.startMeeting() }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        !meeting.consent || meeting.source == nil || !app.hasKey || !app.microphone
                            || app.recording || app.busy || app.pending != nil)
            }
        }
    }
}
