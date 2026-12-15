import AppKit

struct MeetingActivity {
    private var first: TimeInterval?
    private var last: TimeInterval?
    private var notified = false

    mutating func update(active: Bool, now: TimeInterval) -> Bool {
        if let last, now - last >= 30 { notified = false }
        guard active else {
            first = nil
            return false
        }
        if let last, now - last > 6 { first = nil }
        last = now
        guard let first else {
            self.first = now
            return false
        }
        guard !notified, now - first >= 3 else { return false }
        notified = true
        return true
    }
}

@MainActor
final class MeetingDetection {
    private static let supported: Set<String> = [
        "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "com.apple.Safari",
        "org.mozilla.firefox", "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams",
        "company.thebrowser.Browser",
    ]
    private var monitor: Task<Void, Never>?
    private var activity = [String: MeetingActivity]()

    func start(onCandidate: @escaping @MainActor (NSRunningApplication) -> Void) {
        stop()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2), tolerance: .milliseconds(300)) } catch { return }
                let apps = NSWorkspace.shared.runningApplications.filter {
                    Self.supported.contains($0.bundleIdentifier ?? "") && $0.activationPolicy == .regular
                }
                guard !apps.isEmpty else { continue }
                let active = await TapSource.microphoneUsers(
                    among: apps.map {
                        TapSource(
                            pid: $0.processIdentifier, bundle: $0.bundleURL, identifier: $0.bundleIdentifier)
                    })
                guard let self, !Task.isCancelled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                for app in apps where !app.isTerminated {
                    guard let id = app.bundleIdentifier else { continue }
                    if self.activity[id, default: MeetingActivity()].update(
                        active: active.contains(app.processIdentifier), now: now)
                    {
                        onCandidate(app)
                    }
                }
            }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        activity.removeAll()
    }

    deinit { monitor?.cancel() }
}
