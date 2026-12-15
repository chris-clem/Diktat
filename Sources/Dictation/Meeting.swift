import AVFoundation
import SwiftUI

enum MeetingEngine {
    case openAI(key: String, words: [String])
    case local(folder: URL)

    var mode: DictationMode {
        switch self {
        case .openAI: .openAI
        case .local: .nano
        }
    }

    var isValid: Bool {
        switch self {
        case .openAI(let key, _): !key.isEmpty
        case .local: true
        }
    }

    func transcribe(_ data: Data) async throws -> String {
        switch self {
        case .openAI(let key, let words):
            try await Transcriber(format: .meeting).transcribe(audio: data, key: key, keywords: words)
        case .local(let folder):
            try await LocalSpeech().transcribe(data, model: folder, meeting: true)
        }
    }
}

struct MeetingLine: Identifiable {
    let index: Int
    let track: String
    let text: String
    var id: String { "\(index)-\(track)" }
}

@MainActor
final class Meeting: ObservableObject {
    enum Phase { case idle, capturing, paused, finishing, failed }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var seconds = 0
    @Published private(set) var problem = ""
    @Published private(set) var notice = ""
    @Published private(set) var result: URL?
    @Published private(set) var unfinished: [URL] = []
    @Published private(set) var folder: URL
    private let localRoot: URL?
    private let transcribe: @MainActor (Data, MeetingEngine) async throws -> String

    init(
        folder: URL = UserDefaults.standard.url(forKey: "meetingFolder")
            ?? URL.homeDirectory.appending(path: "Documents/Meetings"),
        localRoot: URL? = nil,
        transcribe: @escaping @MainActor (Data, MeetingEngine) async throws -> String = {
            data, engine in try await engine.transcribe(data)
        }
    ) {
        self.folder = folder
        self.localRoot = localRoot
        self.transcribe = transcribe
    }
    @Published var title = ""
    @Published var consent = false
    @Published var source: NSRunningApplication?
    @Published var apps: [NSRunningApplication] = []

    var active: Bool { phase != .idle }
    var clock: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }
    var store: MeetingStore { MeetingStore(folder: folder, localRoot: localRoot) }
    private var directory: URL?
    private var engine: MeetingEngine?
    private var mic: MeetingMic?
    private var tap: MeetingTap?
    private var local = MeetingAudio("local")
    private var remote = MeetingAudio("remote")
    @Published private(set) var meters = (local: MeetingAudio.Meter(), remote: MeetingAudio.Meter())
    var checkOnlineAudio: Bool {
        phase == .capturing && !reconnecting
            && meters.remote.needsCheck(after: Double(seconds), since: offset)
    }
    private var generation = UUID()
    private var tapGeneration = UUID()
    private var retriedSilentTap = false
    private var retryTime: Double?
    @Published private(set) var reconnecting = false
    private var timer: Timer?
    private var startTime = 0.0
    private var offset = 0.0
    private var elapsed: Double {
        offset + (phase == .capturing ? ProcessInfo.processInfo.systemUptime - startTime : 0)
    }
    private var worker: Task<Void, Never>?
    private var pendingChunks: ArraySlice<MeetingChunk> = []
    @Published private(set) var lines: [MeetingLine] = []

    func show(_ app: Controller) {
        app.showSettings(.meetings)
    }

    func prepare() {
        if !active {
            problem = ""
            apps = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && $0 != .current && !$0.isTerminated
            }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            if source == nil || source?.isTerminated == true {
                source = apps.first {
                    $0.bundleIdentifier == UserDefaults.standard.string(forKey: "meetingApp")
                }
            }
            consent = false
            refreshFiles()
        }
    }

    func openFolder() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        } catch { problem = error.localizedDescription }
    }

    func chooseFolder() {
        guard !active else { return }
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.canCreateDirectories = true
        if dialog.runModal() == .OK, let url = dialog.url {
            folder = url
            UserDefaults.standard.set(url, forKey: "meetingFolder")
            refreshFiles()
        }
    }

    func refreshFiles() {
        guard !active else { return }
        do {
            unfinished = try store.unfinished()
        } catch { problem = error.localizedDescription }
    }

    func start(engine: MeetingEngine) {
        guard !active, consent, let source, !source.isTerminated, engine.isValid else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            problem = "Allow microphone access in Diktat settings."
            return
        }
        self.engine = engine
        offset = 0
        seconds = 0
        lines = []
        result = nil
        problem = ""
        notice = ""
        local = MeetingAudio("local")
        remote = MeetingAudio("remote")
        do {
            try attach(source)
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            directory = try store.create(
                title: name.isEmpty ? "Meeting" : name,
                source: source.localizedName ?? "Online", date: Date(), mode: engine.mode)
            UserDefaults.standard.set(source.bundleIdentifier, forKey: "meetingApp")
            consent = false
            beginClock()

        } catch {
            detach()
            self.engine = nil
            local = MeetingAudio("local")
            remote = MeetingAudio("remote")
            problem = error.localizedDescription
        }
    }

    private func attach(_ source: NSRunningApplication) throws {
        guard !source.isTerminated else { throw DictationError("The meeting app has quit.") }
        let mic = MeetingMic()
        self.mic = mic
        let id = UUID()
        generation = id
        let interrupted: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == id else { return }
                self.pause(reason: "Audio interrupted. Check your devices and meeting app.")
            }
        }
        try connectOnline(source)
        try mic.start(receive: { [input = local.input] in input.append($0) }, interrupted: interrupted)
    }

    // Build the replacement before retiring the old tap. A failed retry leaves the original
    // stream, microphone, elapsed time and queued transcription work untouched.
    private func connectOnline(_ source: NSRunningApplication) throws {
        let next = MeetingTap()
        let id = UUID()
        let gate = TapGate(input: remote.input)
        try next.start(
            pid: source.processIdentifier, receive: { gate.receive($0) },
            interrupted: { [weak self] in
                Task { @MainActor in
                    guard let self, self.tapGeneration == id else { return }
                    self.pause(reason: "Online audio interrupted. Check your meeting app.")
                }
            })
        tapGeneration = id
        tap?.stop()
        gate.activate()
        tap = next
    }

    func reconnectOnline() {
        guard phase == .capturing, let source, !reconnecting else { return }
        retriedSilentTap = true
        do {
            try connectOnline(source)
            notice = ""
            retryTime = elapsed
            reconnecting = true
        } catch {
            notice = "Couldn’t reconnect online audio. Recording continues."
        }
    }

    private func beginClock() {
        retriedSilentTap = false
        retryTime = nil
        reconnecting = false
        local.resetMeter()
        remote.resetMeter()
        meters = (local.meter, remote.meter)
        startTime = ProcessInfo.processInfo.systemUptime
        phase = .capturing
        let tick = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }

    private func tick() {
        guard phase == .capturing else { return }
        let time = elapsed
        let newSecond = seconds != Int(time)
        if newSecond { seconds = Int(time) }
        do {
            try flush(force: false)
            if meters != (local.meter, remote.meter) { meters = (local.meter, remote.meter) }
            if let retryTime, time - retryTime >= 2 { reconnecting = false }
            if local.hasGap || remote.hasGap {
                pause(reason: "Audio buffer full. Part of the recording is missing.")
            } else if time - max(local.lastPacket, offset) > 5 {
                pause(reason: "No audio from the microphone. Check your input device.")
            } else if time - max(remote.lastPacket, retryTime ?? offset) > 10 {
                pause(
                    reason:
                        "No audio from the meeting app. Check the source and system audio permission."
                )
            } else if newSecond, !retriedSilentTap, time - offset >= 12, remote.meter.silentSinceStart,
                tap?.hasActiveOutput == true
            {
                reconnectOnline()
            }
        } catch {
            pause(reason: "Couldn’t save. Check the folder and available disk space.")
        }
    }

    private func detach() {
        generation = UUID()
        tapGeneration = UUID()
        reconnecting = false
        timer?.invalidate()
        mic?.stop()
        tap?.stop()
        mic = nil
        tap = nil
    }

    private func flush(force: Bool) throws {
        let time = elapsed
        _ = try local.flush(at: time, force: force, save: saveAudio)
        _ = try remote.flush(at: time, force: force, save: saveAudio)
    }

    func saveAudio(index: Int, track: String, data: Data) throws {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        let chunk = try store.saveAudio(in: directory, index: index, track: track, data: data)
        pendingChunks.append(chunk)
        pump()
    }

    func pause(reason: String = "") {
        guard phase == .capturing else { return }
        offset = elapsed
        seconds = Int(offset)
        phase = .paused
        detach()
        notice = reason
        do {
            try flush(force: true)
        } catch { problem = error.localizedDescription }
    }

    func resume() {
        guard phase == .paused, let source else { return }
        do {
            try flush(force: true)
            try attach(source)
            notice = ""
            beginClock()
        } catch {
            detach()
            notice = error.localizedDescription
        }
    }

    func finish() {
        guard phase == .capturing || phase == .paused else { return }
        pause()
        do {
            try flush(force: true)
            phase = .finishing
            problem = ""
            pump()
        } catch { problem = error.localizedDescription }
    }

    func recover(_ url: URL, engine: MeetingEngine) {
        guard !active, unfinished.contains(url), engine.isValid else { return }
        reload(url, engine: engine)
    }

    func retry(engine: MeetingEngine) {
        guard let directory, worker == nil, engine.isValid else { return }
        reload(directory, engine: engine)
    }

    private func reload(_ url: URL, engine: MeetingEngine) {
        do {
            let mode = try store.mode(in: url)
            guard mode == engine.mode, self.engine == nil || self.engine?.mode == mode else {
                problem = "Select \(mode.title) to finish this meeting."
                return
            }
            if phase == .idle {
                directory = url
                lines = []
                result = nil
                notice = ""
                seconds = (try? store.duration(in: url)) ?? -1
            }
            self.engine = engine
            if phase == .failed || phase == .idle { phase = .finishing }
            problem = ""
            pendingChunks = try store.pending(in: url)[...]
            pump()
        } catch {
            problem = error.localizedDescription
            if phase == .finishing { phase = .failed }
        }
    }

    // Only one transcription at a time. More audio can arrive while a request is suspended.
    private func pump() {
        guard let directory, let engine, problem.isEmpty, worker == nil else { return }
        let store = store
        worker = Task {
            defer { worker = nil }
            do {
                while let chunk = pendingChunks.first {
                    let data = try store.audio(in: directory, chunk: chunk)
                    let text = try await transcribe(data, engine)
                    try Task.checkCancellation()
                    try store.saveTranscript(in: directory, chunk: chunk, text: text)
                    pendingChunks.removeFirst()
                    if !text.isEmpty {
                        let line = MeetingLine(index: chunk.index, track: chunk.track, text: text)
                        let position = lines.lastIndex {
                            ($0.index, $0.track) < (line.index, line.track)
                        }
                        lines.insert(line, at: position.map { $0 + 1 } ?? 0)
                    }
                }
                pendingChunks = []
                if phase == .finishing {
                    result = try store.export(in: directory, duration: seconds)
                    complete()
                }
            } catch {
                problem = error.localizedDescription
                if phase == .finishing { phase = .failed }
            }
        }
    }

    func leaveForLater() {
        guard phase == .failed else { return }
        complete()
    }

    private func complete() {
        lines = []
        pendingChunks = []
        directory = nil
        engine = nil
        title = ""
        notice = ""
        seconds = 0
        consent = false
        phase = .idle
        problem = ""
        refreshFiles()
    }
}
