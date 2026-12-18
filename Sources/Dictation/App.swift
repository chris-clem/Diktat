import AVFoundation
import Combine
import ServiceManagement
import SwiftUI

@main
struct Diktat: App {
    @NSApplicationDelegateAdaptor(Controller.self) var app

    var body: some Scene {
        MenuBarExtra {
            Button(app.recording ? "Stop and Paste" : "Start Dictation") {
                if app.recording { app.stop() } else { app.start(fromMenu: true) }
            }.disabled(app.busy || app.pending != nil || app.meeting.active)
            if app.busy || app.recording { Button("Cancel") { app.escape() } }
            if app.pending != nil && !app.busy {
                Button("Retry Transcription") { app.retry() }
                Button("Discard Recording") { app.cancel() }
            }
            HistoryMenu(history: app.history) { app.showSettings() }
            Divider()
            MeetingMenu(meeting: app.meeting, app: app)
            Divider()
            if !app.error.isEmpty { Button("View Error…") { app.showSettings() } }
            Button("Settings…") { app.showSettings(app.tab) }.keyboardShortcut(",")
            Button("Quit Diktat") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            MeetingLabel(meeting: app.meeting, symbol: app.symbol)
        }
    }
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, ObservableObject {
    enum Tab { case dictation, meetings }
    @Published var tab: Tab = .dictation
    private let detector = MeetingDetection()
    private let suggestion = MeetingSuggestion()
    @Published var detectMeetings = UserDefaults.standard.object(forKey: "detectMeetings") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(detectMeetings, forKey: "detectMeetings")
            configureDetection()
        }
    }

    private func configureDetection() {
        detector.stop()
        suggestion.hide()
        guard detectMeetings else { return }
        detector.start { [weak self] candidate in
            guard let self, !self.meeting.active, !self.recording, !self.busy,
                self.ready, self.microphone, !candidate.isTerminated
            else { return }
            self.suggestion.show(candidate.localizedName ?? "Browser") { [weak self] in
                guard let self, !candidate.isTerminated, !self.meeting.active else { return }
                self.meeting.source = candidate
                self.showSettings(.meetings)
            }
        }
    }

    @Published private(set) var mode =
        DictationMode(rawValue: UserDefaults.standard.string(forKey: "dictationMode") ?? "openAI") ?? .nano
    let nano = LocalModel()
    var ready: Bool { mode.usesCloud ? hasKey : nano.ready }
    var modeLocked: Bool { recording || busy || pending != nil || meeting.active }

    func selectMode(_ value: DictationMode) {
        guard !modeLocked, mode != value else { return }
        meeting.consent = false
        mode = value
        UserDefaults.standard.set(value.rawValue, forKey: "dictationMode")
        error = ""
        if value.usesCloud { loadKey() }
        configureDetection()
    }

    @Published var recording = false
    @Published var busy = false
    @Published var pending: Data?
    let history = History()
    @Published var error = ""
    @Published var hasKey = false
    @Published var microphone = false
    @Published var access = false
    @Published var listening = false
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var minimalMode = UserDefaults.standard.object(forKey: "minimalMode") as? Bool ?? true {
        didSet { UserDefaults.standard.set(minimalMode, forKey: "minimalMode") }
    }
    @Published var liveEnabled = UserDefaults.standard.object(forKey: "liveEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(liveEnabled, forKey: "liveEnabled") }
    }
    private var live: Live?
    private var sessionID = UUID()
    private var words: [String] {
        keywords.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    @Published var keywords =
        UserDefaults.standard.string(forKey: "keywords")
        ?? ""
    {
        didSet { UserDefaults.standard.set(keywords, forKey: "keywords") }
    }

    var symbol: String {
        if recording { return "mic.fill" }
        if busy { return "ellipsis.circle" }
        return error.isEmpty ? "mic" : "exclamationmark.triangle"
    }

    let meeting = Meeting(
        localRoot: URL.applicationSupportDirectory.appending(
            path: (Bundle.main.bundleIdentifier ?? "Diktat") + "/MeetingAudio"))
    private var meetingEngine: MeetingEngine? {
        guard ready else { return nil }
        switch mode {
        case .openAI: return .openAI(key: key)
        case .nano: return .local(folder: nano.folder)
        }
    }

    func startMeeting() {
        guard !recording, !busy, pending == nil, let engine = meetingEngine else { return }
        history.stop()
        suggestion.hide()
        meeting.start(engine: engine)
    }
    func retryMeeting() {
        if let engine = meetingEngine { meeting.retry(engine: engine) }
    }
    func recoverMeeting(_ url: URL) {
        guard !recording, !busy, pending == nil, let engine = meetingEngine else { return }
        history.stop()
        suggestion.hide()
        meeting.recover(url, engine: engine)
    }
    private var key = ""
    private let recorder = Recorder()
    private let overlay = Overlay()
    private var target: Insertion?
    private var request: Task<Void, Never>?
    private var timer: Timer?
    private var window: NSWindow?
    private lazy var hotkey: Hotkey = Hotkey(
        start: { [weak self] in
            guard let self else { return }
            guard self.ready, self.microphone, self.access else {
                self.hotkey.reset()
                if !self.ready && !self.mode.usesCloud { self.showSettings() }
                return
            }
            self.start()
        },
        stop: { [weak self] in self?.stop() },
        cancel: { [weak self] in self?.escape() },
        preserve: { [weak self] in self?.stop(upload: false) })

    private func loadKey() {
        do {
            key = try Keychain.read()
            hasKey = !key.isEmpty
        } catch { self.error = error.localizedDescription }
    }

    private var readiness: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        readiness = nano.$ready.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if mode.usesCloud { loadKey() }
        configureDetection()
        hotkey.openMeeting = { [weak self] in
            guard let self else { return }
            self.meeting.show(self)
        }
        refresh()
        if !ready || !microphone || !access || !listening || !error.isEmpty { showSettings() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sleeping),
            name: NSWorkspace.willSleepNotification, object: nil)
    }

    @objc private func sleeping() {
        suggestion.hide()
        meeting.pause(reason: "Your Mac went to sleep. Resume when you’re ready.")
        stop(upload: false)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if meeting.active {
            meeting.pause()
            let alert = NSAlert()
            alert.messageText = "Finish this meeting later?"
            alert.informativeText =
                "Saved audio will stay in your meeting folder. Quitting discards any audio that couldn’t be saved."
            alert.addButton(withTitle: "Back to Meeting")
            alert.addButton(withTitle: "Quit Diktat")
            if alert.runModal() != .alertSecondButtonReturn {
                meeting.show(self)
                return .terminateCancel
            }
        }
        guard recording || pending != nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Discard this dictation?"
        alert.informativeText = "Quitting will delete the unfinished recording."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Discard and Quit")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        meeting.pause()
        Insertion.restoreClipboard()
        cancel()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        access = AXIsProcessTrusted()
        listening = (CGPreflightListenEventAccess() || access) && hotkey.install()
        login = SMAppService.mainApp.status == .enabled
    }

    func showSettings(_ destination: Tab = .dictation) {
        refresh()
        if destination == .meetings {
            suggestion.hide()
            meeting.prepare()
        }
        tab = destination
        if window == nil {
            let w = NSWindow(
                contentViewController: NSHostingController(
                    rootView: Preferences(app: self).environment(\.locale, Locale(identifier: "en"))))
            w.title = "Diktat"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 600, height: 680))
            w.setFrameAutosaveName("DiktatMain")
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func save(_ value: String) {
        do {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            try Keychain.save(trimmed)
            key = trimmed
            hasKey = !key.isEmpty
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch { self.error = error.localizedDescription }
        refresh()
    }

    func start(fromMenu: Bool = false) {
        guard !meeting.active else {
            hotkey.reset()
            return
        }
        guard !busy, !recording, pending == nil else {
            hotkey.reset()
            if !busy && !recording { overlay.show("Recording pending · Check the menu", transient: true) }
            return
        }
        refresh()
        guard ready, microphone, access, listening else {
            hotkey.reset()
            showSettings()
            return
        }
        error = ""
        history.stop()
        target = Insertion()
        do {
            let id = UUID()
            sessionID = id
            if mode.streams(live: liveEnabled) {
                live = Live(key: key, keywords: words) { [weak self] text in
                    await self?.preview(text, for: id)
                }
            }
            try recorder.start(onPCM: live?.append)
            if fromMenu { hotkey.lock() }
            recording = true
            overlay.beginRecording(minimal: minimalMode)
            let deadline = ProcessInfo.processInfo.systemUptime + 1200
            let tick = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.recording else { return }
                    let status = self.recorder.status
                    if status.interrupted {
                        self.stop(upload: false)
                        return
                    }
                    if let level = status.level { self.overlay.update(level) }
                    if ProcessInfo.processInfo.systemUptime >= deadline { self.stop() }
                }
            }
            timer = tick
            RunLoop.main.add(tick, forMode: .common)
        } catch {
            cancel()
            fail(error)
        }
    }

    private func preview(_ text: String?, for id: UUID) {
        guard id == sessionID, recording, live != nil else { return }
        if let text { overlay.preview(text) } else { overlay.previewUnavailable() }
    }

    func stop(upload: Bool = true) {
        guard recording else { return }
        timer?.invalidate()
        hotkey.reset()
        recording = false
        overlay.hide()
        do {
            pending = try recorder.stop()
            if upload { submit() } else { preserveAudio() }
        } catch let interruption as InterruptedRecording {
            pending = interruption.audio
            preserveAudio()
            error = "Microphone disconnected. You can still transcribe the recorded part."
        } catch {
            cancel()
            fail(error)
        }
    }

    func escape() {
        if recording { cancel() } else if busy { preserveAudio() }
    }

    private func preserveAudio() {
        live?.cancel()
        live = nil
        request?.cancel()
        busy = false
        target = nil
        error = "Recording interrupted. You can retry transcription."
        overlay.show("Recording kept · Check the menu", transient: true)
    }

    func cancel() {
        timer?.invalidate()
        hotkey.reset()
        if pending != nil { error = "" }
        live?.cancel()
        live = nil
        request?.cancel()
        recorder.cancel()
        pending = nil
        target = nil
        recording = false
        busy = false
        overlay.hide()
    }

    func retry() {
        guard ready, !busy, pending != nil else { return }
        target = nil
        submit()
    }

    private func submit() {
        guard let data = pending else { return }
        busy = true
        error = ""
        overlay.processing(minimal: minimalMode)
        let localFolder = mode.usesCloud ? nil : nano.folder
        let stream = live
        live = nil
        request = Task {
            do {
                let text: String
                if let localFolder {
                    text = try await LocalSpeech().transcribe(data, model: localFolder)
                } else if let stream, let final = try? await stream.finish() {
                    text = final
                } else {
                    try Task.checkCancellation()
                    if stream != nil { overlay.processing(minimal: minimalMode, fallback: true) }
                    text = try await Transcriber(format: .dictation(keywords: words)).transcribe(
                        audio: data, key: key)
                }
                guard !Task.isCancelled else { return }
                pending = nil
                busy = false
                if target?.paste(text) == true {
                    overlay.hide()
                } else {
                    overlay.show("Ready · Copy from the menu", transient: true)
                }
                target = nil
                history.remember(text, audio: data)
            } catch {
                if !Task.isCancelled { fail(error) }
            }
        }
    }

    private func fail(_ cause: Error) {
        busy = false
        target = nil
        error = cause.localizedDescription
        overlay.show("Error · Check the Diktat menu", transient: true)
    }
}
