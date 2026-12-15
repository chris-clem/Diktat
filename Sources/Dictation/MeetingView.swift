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
            if meeting.active {
                HStack {
                    Label(meeting.seconds < 0 ? "Recovering" : meeting.clock, systemImage: "waveform")
                        .font(.title2.bold()).monospacedDigit()
                    Spacer()
                    Text(app.mode.title).foregroundStyle(.secondary)
                }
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
                            Button("Try Again") { app.retryMeeting() }.disabled(!app.ready)
                        }
                        if meeting.phase != .failed {
                            Button("End Meeting") { meeting.finish() }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("Meeting title (optional)", text: $meeting.title).textFieldStyle(
                            .roundedBorder)
                        Picker("Audio source", selection: $meeting.source) {
                            Text("Choose an app").tag(nil as NSRunningApplication?)
                            ForEach(meeting.apps, id: \.processIdentifier) { source in
                                Text(source.localizedName ?? "App").tag(Optional(source))
                            }
                        }.frame(maxWidth: 250).onChange(of: meeting.source) { meeting.consent = false }
                    }
                    Text(
                        "For web calls, select your browser. Diktat records all its tabs and the system mic, even if you mute yourself in the call."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    HStack {
                        Toggle(
                            app.mode.usesCloud
                                ? "Everyone agreed to recording and OpenAI transcription"
                                : "Everyone agreed to recording and local transcription",
                            isOn: $meeting.consent
                        )
                        .toggleStyle(.checkbox)
                        Spacer()
                        Button("Start Recording") { app.startMeeting() }
                            .buttonStyle(.borderedProminent)
                            .disabled(
                                !meeting.consent || meeting.source == nil || !app.ready || !app.microphone
                                    || app.recording || app.busy || app.pending != nil)
                    }
                }.padding(8)
            }
            HStack {
                Text("Meeting reminders")
                Spacer()
                Toggle("Meeting reminders", isOn: $app.detectMeetings).labelsHidden().toggleStyle(.switch)
                    .help("Suggest recording when a meeting app uses the microphone.")
            }
            Divider()
            MeetingHistoryView(meeting: meeting, app: app)
        }
    }
}

private struct MeetingHistoryView: View {
    @ObservedObject var meeting: Meeting
    @ObservedObject var app: Controller
    @State private var exports: [MeetingExport] = []
    @State private var issue = false
    @State private var recovering: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Button("Show Folder") { meeting.openFolder() }.help(meeting.folder.path)
                Button("Change Folder…") { meeting.chooseFolder() }.help("Change transcript folder")
            }
            if issue { Text("Couldn’t read the transcript folder.").foregroundStyle(.red) }
            if exports.isEmpty && meeting.unfinished.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text").font(.largeTitle).foregroundStyle(.secondary)
                    Text("No transcripts yet").font(.headline)
                    Text("Completed meetings appear here as Markdown files.")
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(meeting.unfinished, id: \.self) { url in
                        unfinished(url)
                    }
                    ForEach(exports) { item in
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: item.title).lineLimit(1)
                                Text(
                                    "\(item.date.formatted(.dateTime.month().day().year().hour().minute().locale(Locale(identifier: "en")))) · \(item.duration) · \(item.source)"
                                )
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button("Open") { NSWorkspace.shared.open(item.url) }
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            } label: {
                                Label("Show in Finder", systemImage: "folder").labelStyle(.iconOnly)
                            }.help("Show in Finder")
                        }.buttonStyle(.borderless).padding(.vertical, 5)
                    }
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .task(id: meeting.folder) { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            Task { await reload() }
        }
        .alert(
            "Send remaining audio to OpenAI?",
            isPresented: Binding(get: { recovering != nil }, set: { if !$0 { recovering = nil } }),
            presenting: recovering
        ) { url in
            Button("Transcribe with OpenAI") { app.recoverMeeting(url) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Only continue if everyone agreed to cloud transcription.")
        }
    }

    private func reload() async {
        let store = meeting.store
        let result = await Task.detached { try? store.recent() }.value
        guard !Task.isCancelled, store.folder == meeting.folder else { return }
        exports = result ?? []
        issue = result == nil
    }

    private func unfinished(_ url: URL) -> some View {
        let mode = try? meeting.store.mode(in: url)
        let date = try? meeting.store.date(in: url)
        return HStack {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.orange)
            VStack(alignment: .leading) {
                Text(verbatim: (try? meeting.store.title(in: url)) ?? "Meeting").lineLimit(1)
                Text(
                    "Unfinished · \(mode?.title ?? "Unknown model") · \(date?.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "en"))) ?? "")"
                ).font(.caption).foregroundStyle(
                    .secondary)
            }
            Spacer()
            if mode != app.mode {
                Text("Select \(mode?.title ?? "original model") above").font(.callout).foregroundStyle(
                    .secondary)
            } else {
                Button("Recover") {
                    if app.mode.usesCloud { recovering = url } else { app.recoverMeeting(url) }
                }.disabled(!app.ready || app.modeLocked)
            }
        }.padding(.vertical, 4)
    }
}
