import SwiftUI

struct HistoryMenu: View {
    @ObservedObject var history: History
    let open: () -> Void

    var body: some View {
        Button("Copy Last Dictation") {
            if let text = history.lastText { Insertion.copy(text) }
        }.disabled(history.lastText == nil)
        if history.enabled { Button("History…", action: open) }
    }
}

struct HistoryView: View {
    @ObservedObject var history: History
    @ObservedObject var meeting: Meeting
    let recording: Bool
    @State private var confirmClear = false
    @State private var deleting: Recording?
    @State private var expanded: UUID?
    @State private var selection: UUID?
    @State private var copied: UUID?
    @State private var feedback: Task<Void, Never>?

    private var canPlay: Bool { !recording && !meeting.active }
    private var selected: Recording? { history.entries.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("History").font(.title2.bold())
                    Text("Save the last 20 dictations with audio in local storage.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    "Save dictation history",
                    isOn: Binding(
                        get: { history.enabled },
                        set: {
                            if $0 { history.setEnabled(true) } else { confirmClear = true }
                        })
                ).toggleStyle(.switch).labelsHidden()
                    .confirmationDialog(
                        "Turn off history and delete all saved dictations?", isPresented: $confirmClear,
                        titleVisibility: .visible
                    ) {
                        Button("Delete All and Turn Off", role: .destructive) { history.setEnabled(false) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "This deletes saved text and audio from Diktat. Meeting transcripts and backups are unaffected."
                        )
                    }
            }
            if let issue = history.issue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(
                    .secondary)
            }
            if history.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform").font(.largeTitle).foregroundStyle(.secondary)
                    Text(history.enabled ? "No dictations yet" : "History is off").font(.headline)
                    Text(
                        history.enabled
                            ? "Your next dictation will appear here."
                            : "You can still copy your last dictation from the menu bar."
                    )
                    .foregroundStyle(.secondary).font(.callout)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert(
            "Delete this dictation?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("Delete", role: .destructive) { history.delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the text and audio from Diktat.")
        }
        .onDisappear {
            history.stop()
            feedback?.cancel()
            copied = nil
        }
        .onChange(of: history.enabled) {
            selection = nil
            expanded = nil
        }
    }

    private var list: some View {
        let calendar = Calendar.current
        let days = Dictionary(grouping: history.entries) { calendar.startOfDay(for: $0.date) }
        return List(selection: $selection) {
            ForEach(days.keys.sorted(by: >), id: \.self) { date in
                Section(dayTitle(date)) {
                    ForEach(days[date] ?? []) { item in
                        row(item).tag(item.id)
                    }
                }
            }
        }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 10))
            .onCopyCommand { selected.map { [NSItemProvider(object: $0.text as NSString)] } ?? [] }
            .onDeleteCommand { deleting = selected }
            .onKeyPress(.space) {
                guard let selected, canPlay else { return .ignored }
                play(selected)
                return .handled
            }
            .onKeyPress(.return) {
                guard let selected else { return .ignored }
                toggle(selected)
                return .handled
            }
    }

    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.wide).day().year().locale(Locale(identifier: "en")))
    }

    private func toggle(_ item: Recording) {
        selection = item.id
        if history.currentID != nil { history.stop() }
        expanded = expanded == item.id ? nil : item.id
    }

    private func play(_ item: Recording) {
        selection = item.id
        expanded = item.id
        history.togglePlayback(item)
    }

    private func copy(_ item: Recording) {
        Insertion.copy(item.text)
        copied = item.id
        feedback?.cancel()
        feedback = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func row(_ item: Recording) -> some View {
        let open = expanded == item.id
        let time = item.date.formatted(
            .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB")))
        let active = history.currentID == item.id
        let action = active && history.playing ? "Pause" : "Play"
        return HStack(alignment: .top, spacing: 12) {
            Button {
                toggle(item)
            } label: {
                Text(time).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }.accessibilityLabel("\(open ? "Collapse" : "Expand") dictation at \(time)")
            VStack(alignment: .leading, spacing: 8) {
                if open {
                    let text = Text(verbatim: item.text).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ViewThatFits(in: .vertical) {
                        text
                        ScrollView { text }.frame(height: 150)
                    }.frame(maxHeight: 150).fixedSize(horizontal: false, vertical: true)
                } else {
                    Button {
                        toggle(item)
                    } label: {
                        Text(verbatim: item.text).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                }
                if open || active {
                    HStack(spacing: 9) {
                        Button {
                            play(item)
                        } label: {
                            Label(action, systemImage: active && history.playing ? "pause.fill" : "play.fill")
                        }.disabled(!canPlay).accessibilityLabel("\(action) dictation at \(time)")
                        if active {
                            ProgressView(
                                value: min(history.position, history.duration),
                                total: max(history.duration, 0.01)
                            )
                            .progressViewStyle(.linear)
                            Text("\(clock(history.position)) / \(clock(history.duration))")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }.font(.callout)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button {
                copy(item)
            } label: {
                Label("Copy", systemImage: copied == item.id ? "checkmark" : "doc.on.doc").labelStyle(
                    .iconOnly)
            }.help(copied == item.id ? "Copied" : "Copy text").accessibilityLabel("Copy dictation at \(time)")
            Menu {
                Button(action) { play(item) }.disabled(!canPlay)
                Button(open ? "Collapse" : "Show Full Text") { toggle(item) }
                Divider()
                Button("Delete…", role: .destructive) { deleting = item }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More options for dictation at \(time)")
        }.buttonStyle(.plain).padding(.vertical, 8)
    }

    private func clock(_ time: Double) -> String {
        String(format: "%d:%02d", Int(time) / 60, Int(time) % 60)
    }
}
