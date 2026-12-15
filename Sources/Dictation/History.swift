import AVFoundation
import Combine

@MainActor
protocol RecordingPlayer: AnyObject {
    var duration: TimeInterval { get }
    var currentTime: TimeInterval { get }
    var isPlaying: Bool { get }
    func play() -> Bool
    func pause()
    func stop()
}
extension AVAudioPlayer: RecordingPlayer {}

@MainActor
final class History: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var entries: [Recording] = []
    @Published private(set) var latest: Recording?
    var lastText: String? { latest?.text ?? entries.first?.text }
    @Published private(set) var issue: String?
    @Published private(set) var currentID: UUID?
    @Published private(set) var playing = false
    @Published private(set) var position: TimeInterval = 0

    private let archive: Archive
    private let defaults: UserDefaults
    private let makePlayer: (URL) throws -> RecordingPlayer
    private var player: RecordingPlayer?
    private var progressTask: Task<Void, Never>?
    var duration: TimeInterval { player?.duration ?? 0 }

    init(
        archive: Archive = Archive(), defaults: UserDefaults = .standard,
        makePlayer: @escaping (URL) throws -> RecordingPlayer = { try AVAudioPlayer(contentsOf: $0) }
    ) {
        self.archive = archive
        self.defaults = defaults
        self.makePlayer = makePlayer
        enabled = defaults.bool(forKey: "history")
        if enabled {
            do { entries = try archive.load() } catch {
                issue = "Couldn’t load history. Check access to your history folder."
            }
        }
    }

    func setEnabled(_ value: Bool) {
        if value {
            do { entries = try archive.load() } catch {
                issue = "Couldn’t open history. Check folder permissions and try again."
                return
            }
        } else {
            stop()
            do { try archive.clear() } catch {
                issue = "Couldn’t clear history. Check folder permissions and try again."
                return
            }
            entries = []
            latest = nil
        }
        issue = nil
        enabled = value
        defaults.set(value, forKey: "history")
    }

    func remember(_ text: String, audio: Data) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let item = Recording(id: UUID(), date: Date(), text: text)
        latest = item
        guard enabled else { return }
        do {
            entries = try archive.add(text, data: audio, id: item.id, date: item.date)
            issue = nil
        } catch { issue = "Couldn’t update history. Your latest text is still available from the menu." }
    }

    func delete(_ item: Recording) {
        if currentID == item.id { stop() }
        do {
            try archive.remove(item)
            entries.removeAll { $0.id == item.id }
            if latest?.id == item.id { latest = nil }
            issue = nil
        } catch { issue = "Couldn’t delete this dictation. Please try again." }
    }

    func togglePlayback(_ item: Recording) {
        if currentID == item.id, playing {
            player?.pause()
            progressTask?.cancel()
            playing = false
            return
        }
        if currentID != item.id {
            stop()
            player = try? makePlayer(archive.audio(item))
        }
        guard let player, player.play() else {
            stop()
            issue = "Audio unavailable. You can still copy the text."
            return
        }
        currentID = item.id
        playing = true
        issue = nil
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.updateProgress()
            }
        }
    }

    deinit { progressTask?.cancel() }

    func updateProgress() {
        guard playing, let player else { return }
        guard player.isPlaying else {
            stop()
            return
        }
        position = player.currentTime
    }

    func stop() {
        progressTask?.cancel()
        progressTask = nil
        player?.stop()
        player = nil
        currentID = nil
        playing = false
        position = 0
    }

}
