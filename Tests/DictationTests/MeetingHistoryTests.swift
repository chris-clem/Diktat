import Foundation
import Testing

@testable import Dictation

struct MeetingHistoryTests {
    private let files = FileManager.default
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func recentUsesStartTimeAndKeepsOnlyTwentyWithoutDeletingFiles() throws {
        defer { try? files.removeItem(at: root) }
        let store = MeetingStore(folder: root)
        #expect(try store.recent().isEmpty)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for i in (0...20).reversed() {
            let folder = try store.create(
                title: "Café \(i)", source: "Meet", date: date.addingTimeInterval(Double(i)), mode: .openAI)
            _ = try store.export(in: folder, duration: 123)
        }
        let recent = try store.recent()
        #expect(recent.count == 20)
        let first = try #require(recent.first)
        #expect(first.title == "Café 20")
        #expect(first.date == date.addingTimeInterval(20))
        #expect(first.duration == "00:02:03")
        #expect(first.source == "Meet")
        #expect(recent.last?.title == "Café 1")
        #expect(try files.contentsOfDirectory(atPath: root.path).count == 21)
    }

    @Test func readsLegacyExportsButSkipsLinksAndOtherMarkdown() throws {
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let header = """
            # Team / sync

            - Beginn: 2026-03-01 10:00:00 +0100
            - Dauer: Unbekannt (wiederhergestellt)
            - Quelle: Chrome

            ## Transkript

            """
        let legacy = root.appending(path: "2026-03-01_100000_Team-sync-2.md")
        try Data((header + String(repeating: "ä", count: 5000)).utf8).write(to: legacy)
        try Data(header.utf8).write(to: root.appending(path: "Notes.md"))
        try Data("# To do".utf8).write(to: root.appending(path: "2026-03-02_100000_Notes.md"))
        try files.createSymbolicLink(
            at: root.appending(path: "2026-03-02_100000_Link.md"), withDestinationURL: legacy)
        let recent = try MeetingStore(folder: root).recent()
        #expect(recent.map(\.url.lastPathComponent) == [legacy.lastPathComponent])
        let first = try #require(recent.first)
        #expect(first.duration == "Unknown (recovered)")
        #expect(first.title == "Team / sync")
        #expect(first.source == "Chrome")
        #expect(first.date == (try Date("2026-03-01T09:00:00Z", strategy: .iso8601)))
    }
}
