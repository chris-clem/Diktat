import Foundation
import Testing

@testable import Dictation

@MainActor private final class FakePlayback: RecordingPlayer {
    let duration = 7.0
    var currentTime = 0.0
    var isPlaying = false
    func play() -> Bool {
        isPlaying = true
        return true
    }
    func pause() { isPlaying = false }
    func stop() {
        isPlaying = false
        currentTime = 0
    }
}

@MainActor
private func withHistory(_ run: (History, Archive, FakePlayback) throws -> Void) throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appending(path: name))
    defer {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: archive.folder)
    }
    let player = FakePlayback()
    let history = History(archive: archive, defaults: defaults, makePlayer: { _ in player })
    defer { history.stop() }
    try run(history, archive, player)
}

@Test @MainActor func historyOffKeepsLastTextOnlyAndDeletionUsesIdentity() throws {
    try withHistory { history, archive, _ in
        #expect(history.lastText == nil)
        history.remember("Private", audio: Data([1]))
        #expect(history.lastText == "Private")
        #expect(!FileManager.default.fileExists(atPath: archive.folder.path))
        history.setEnabled(true)
        history.remember("Yes", audio: Data([1]))
        let a = try #require(history.latest)
        history.remember("Yes", audio: Data([2]))
        let b = try #require(history.latest)
        history.delete(a)
        #expect(history.latest?.id == b.id)
        history.delete(b)
        #expect(history.latest == nil)
        history.remember("Test", audio: Data([3]))
        history.setEnabled(false)
        #expect(history.entries.isEmpty)
        #expect(history.latest == nil)
        #expect(try archive.load().isEmpty)
    }
}

@Test @MainActor func historySwitchesPausesResumesAndFinishes() throws {
    try withHistory { history, _, player in
        history.setEnabled(true)
        history.remember("First", audio: Data([0]))
        let a = try #require(history.latest)
        history.remember("Second", audio: Data([1]))
        let b = try #require(history.latest)
        history.togglePlayback(a)
        history.togglePlayback(b)
        #expect(history.currentID == b.id && history.playing)
        history.delete(a)
        #expect(player.isPlaying)
        player.currentTime = 2
        history.updateProgress()
        history.togglePlayback(b)
        #expect(!history.playing && history.position == 2)
        history.togglePlayback(b)
        #expect(player.isPlaying && player.currentTime == 2)
        player.stop()
        history.updateProgress()
        #expect(history.currentID == nil && !history.playing)
    }
}

@Test @MainActor func historyFailureKeepsLatestText() throws {
    try withHistory { history, archive, _ in
        history.setEnabled(true)
        try Data([0]).write(to: archive.folder)
        history.remember("Copy this", audio: Data([1]))
        #expect(history.lastText == "Copy this")
        #expect(history.issue != nil)
        #expect(history.entries.isEmpty)
    }
}

@Test @MainActor func enablingLoadsExistingArchiveAndEmptyResultsAreIgnored() throws {
    try withHistory { history, archive, _ in
        let first = try #require(try archive.add("First", data: Data([1])).first)
        #expect(history.entries.isEmpty)
        history.setEnabled(true)
        #expect(history.entries.first?.id == first.id)
        history.remember("  \n ", audio: Data([0]))
        #expect(history.latest == nil)
        #expect(history.entries.count == 1)
    }
}

@Test @MainActor func failureToClearDoesNotClaimHistoryIsOff() throws {
    try withHistory { history, archive, _ in
        history.setEnabled(true)
        try Data([0]).write(to: archive.folder)
        history.setEnabled(false)
        #expect(history.enabled && history.issue != nil)
    }
}

@Test @MainActor func missingAudioKeepsHistoryTextAndClearsPlayback() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appending(path: name))
    defer {
        defaults.removePersistentDomain(forName: name)
        try? archive.clear()
    }
    let history = History(
        archive: archive, defaults: defaults,
        makePlayer: { _ in
            throw CocoaError(.fileReadNoSuchFile)
        })
    history.setEnabled(true)
    history.remember("Keep the transcript", audio: Data([1]))
    let item = try #require(history.entries.first)
    try FileManager.default.removeItem(at: archive.audio(item))
    history.togglePlayback(item)
    #expect(history.currentID == nil && !history.playing)
    #expect(history.issue != nil)
    #expect(history.entries.first?.text == "Keep the transcript")
}

@Test @MainActor func copyLastRestoresOnlySavedTextsAndFollowsDeletion() throws {
    try withHistory { history, archive, _ in
        _ = try archive.add("Saved", data: Data([1]))
        #expect(history.lastText == nil)
        history.setEnabled(true)
        #expect(history.lastText == "Saved")
        history.remember("New", audio: Data([2]))
        history.remember("   ", audio: Data())
        #expect(history.lastText == "New")
        history.delete(try #require(history.latest))
        #expect(history.lastText == "Saved")
        history.setEnabled(false)
        #expect(history.lastText == nil)
    }
}
