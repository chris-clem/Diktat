import Foundation
import Testing

@testable import Dictation

struct MeetingStoreTests {
    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func recoverAndExport() throws {
        defer { try? files.removeItem(at: root) }
        let store = MeetingStore(folder: root)
        #expect(try store.unfinished().isEmpty)
        let date = Date()
        let dir = try store.create(title: " Team / Sync\n Q&A ", source: "Meet", date: date, mode: .openAI)
        try store.saveAudio(in: dir, index: 3601, track: "remote", data: Data(count: 48_045))
        try store.saveAudio(in: dir, index: 7, track: "remote", data: Data(count: 125))
        try store.saveAudio(in: dir, index: 7, track: "local", data: Data(count: 125))
        let items = try store.pending(in: dir)
        #expect(items.map(\.index) == [7, 7, 3601])
        #expect(items.map(\.track) == ["local", "remote", "remote"])
        try store.saveTranscript(in: dir, chunk: items[0], text: "Good morning!")
        #expect(throws: (any Error).self) { try store.export(in: dir, duration: 3603) }
        for item in items { #expect(files.fileExists(atPath: item.url.path)) }
        let restored = MeetingStore(folder: root)
        let resume = try #require(try restored.unfinished().first)
        #expect(try restored.title(in: resume) == "Team / Sync Q&A")
        #expect(try restored.duration(in: resume) == 3603)
        let pending = try restored.pending(in: resume)
        #expect(pending.count == 2)
        try restored.saveTranscript(in: resume, chunk: pending[0], text: "Hi, how are you?")
        try restored.saveTranscript(in: resume, chunk: pending[1], text: "Bye!")
        let output = try restored.export(in: resume, duration: 3603)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.contains("- Start: "))
        #expect(text.contains("- Duration: 01:00:03"))
        #expect(text.contains("- Source: Meet"))
        #expect(text.contains("## Transcript"))
        #expect(text.contains("[00:00:07] Local**\n\nGood morning!"))
        #expect(text.contains("[00:00:07] Online**\n\nHi, how are you?"))
        #expect(text.contains("[01:00:01] Online**\n\nBye!"))
        #expect(!files.fileExists(atPath: dir.path))
        #expect(try restored.unfinished().isEmpty)
        #expect(output.lastPathComponent.hasSuffix("_Team-Sync-Q-A.md"))
        let next = try restored.create(title: "Team / Sync Q&A", source: "Meet", date: date, mode: .openAI)
        let other = try restored.export(in: next, duration: -1)
        #expect(other != output)
        #expect(try String(contentsOf: output, encoding: .utf8) == text)
        #expect(try String(contentsOf: other, encoding: .utf8).contains("recovered"))
    }

    @Test func silentChunkDoesNotCreateAnEmptyTurnOrDeleteUnrelatedFiles() throws {
        defer { try? files.removeItem(at: root) }
        let store = MeetingStore(folder: root)
        let dir = try store.create(title: "", source: "Meet", date: Date(), mode: .openAI)
        let unrelated = dir.appending(path: "notes.md")
        try Data([1]).write(to: unrelated)
        try store.saveAudio(in: dir, index: 0, track: "remote", data: MeetingAudio.wav(Data(count: 48_000)))
        let chunk = try #require(try store.pending(in: dir).first)
        try store.saveTranscript(in: dir, chunk: chunk, text: "")
        #expect(try store.pending(in: dir).isEmpty)
        let markdown = try store.export(in: dir, duration: store.duration(in: dir))
        let text = try String(contentsOf: markdown, encoding: .utf8)
        #expect(text.contains("No speech detected."))
        #expect(text.contains("00:00:01"))
        #expect(!text.contains("Online"))
        #expect(try Data(contentsOf: unrelated) == Data([1]))
        #expect(try store.unfinished().isEmpty)
    }

    @Test func retiredFullModelCanOnlyRecoverLocally() throws {
        defer { try? files.removeItem(at: root) }
        let store = MeetingStore(
            folder: root.appending(path: "Exports"), localRoot: root.appending(path: "Local"))
        let dir = try store.create(title: "Private", source: "Meet", date: Date(), mode: .nano)
        let manifest = dir.appending(path: "meeting.json")
        try Data(#"{"title":"Private","source":"Meet","date":0,"mode":"full"}"#.utf8).write(to: manifest)
        #expect(try store.mode(in: dir) == .nano)
        #expect(try store.unfinished().count == 1)
        try Data(#"{"title":"Private","source":"Meet","date":0,"mode":"unknown"}"#.utf8).write(to: manifest)
        #expect(throws: DecodingError.self) { try store.mode(in: dir) }
    }

    @Test func onlyCloudRecordingsCanUseLegacyManifests() throws {
        defer { try? files.removeItem(at: root) }
        let privateRoot = root.appending(path: "MeetingAudio")
        let store = MeetingStore(folder: root.appending(path: "Exports"), localRoot: privateRoot)
        let cloud = try store.create(title: "Old", source: "Meet", date: Date(), mode: .openAI)
        let local = try store.create(title: "Private", source: "Meet", date: Date(), mode: .nano)
        #expect(local.deletingLastPathComponent().path == privateRoot.path)
        #expect(try local.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try store.mode(in: local) == .nano)
        let legacy = Data(#"{"title":"Old","source":"Meet","date":0}"#.utf8)
        try legacy.write(to: cloud.appending(path: "meeting.json"))
        try legacy.write(to: local.appending(path: "meeting.json"))
        #expect(try store.mode(in: cloud) == .openAI)
        #expect(throws: (any Error).self) { try store.mode(in: local) }
        #expect(try store.unfinished().map(\.standardizedFileURL.path) == [cloud.standardizedFileURL.path])
    }

    @Test func rejectUnsafePathsAndDuplicateAudio() throws {
        defer { try? files.removeItem(at: root) }
        let store = MeetingStore(folder: root)
        let dir = try store.create(title: "../secret", source: "Meet", date: Date(), mode: .openAI)
        #expect(throws: (any Error).self) {
            try store.saveAudio(in: dir, index: 1, track: "../other", data: Data())
        }
        try store.saveAudio(in: dir, index: 0, track: "local", data: Data([1]))
        #expect(throws: (any Error).self) {
            try store.saveAudio(in: dir, index: 0, track: "local", data: Data([2]))
        }
        let item = try #require(try store.pending(in: dir).first)
        #expect(try Data(contentsOf: item.url) == Data([1]))
        let symlink = root.appending(path: ".diktat-" + UUID().uuidString)
        try files.createSymbolicLink(at: symlink, withDestinationURL: dir)
        #expect(throws: (any Error).self) { try store.pending(in: symlink) }
        #expect(try store.unfinished().count == 1)
        let foreign = root.appending(path: "foreign")
        try Data([0]).write(to: foreign)
        try files.createSymbolicLink(at: dir.appending(path: "1-remote.wav"), withDestinationURL: foreign)
        #expect(throws: (any Error).self) { try store.pending(in: dir) }
        #expect(try Data(contentsOf: foreign) == Data([0]))
    }
}
