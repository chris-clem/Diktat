import Foundation
import Testing

@testable import Dictation

@Test func historyRetainsNewestTwentyAndCleansUpAudio() throws {
    let store = Archive(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? store.clear() }
    #expect(try store.load().isEmpty)
    for i in 0...21 {
        _ = try store.add(
            "Dictation \(i)", data: Data([UInt8(i)]), date: Date(timeIntervalSince1970: Double(i)))
    }
    let items = try store.load()
    #expect(items.count == 20)
    #expect(items.last?.text == "Dictation 2")
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.folder.path).count == 40)
    let newest = try #require(items.first)
    #expect(try Data(contentsOf: store.audio(newest)) == Data([21]))
    try store.remove(newest)
    #expect(!FileManager.default.fileExists(atPath: store.audio(newest).path))
    #expect(try store.load().count == 19)
    try store.clear()
    #expect(!FileManager.default.fileExists(atPath: store.folder.path))
}

@Test func damagedMetadataCannotDisableRetention() throws {
    let store = Archive(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.folder) }
    for i in 0..<20 {
        _ = try store.add("Sample", data: Data([UInt8(i)]), date: Date(timeIntervalSince1970: Double(i)))
    }
    let damaged = try #require(try store.load().first)
    let audio = store.audio(damaged)
    try Data("{".utf8).write(to: audio.deletingPathExtension().appendingPathExtension("json"))
    #expect(try store.load().count == 19)
    for i in 20..<23 {
        let id = UUID()
        let updated = try store.add(
            "Sample", data: Data([UInt8(i)]), id: id, date: Date(timeIntervalSince1970: Double(i)))
        #expect(updated.count == 20)
        #expect(updated.first?.id == id)
    }
    #expect(!FileManager.default.fileExists(atPath: audio.path))
    let files = try FileManager.default.contentsOfDirectory(at: store.folder, includingPropertiesForKeys: nil)
    #expect(files.filter { $0.pathExtension == "m4a" }.count == 20)
    #expect(files.filter { $0.pathExtension == "json" }.count == 20)
}

@Test func archiveIgnoresMismatchedIDsAndPreservesUnrelatedFiles() throws {
    let fm = FileManager.default
    let store = Archive(folder: fm.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? fm.removeItem(at: store.folder) }
    let item = try #require(try store.add("First", data: Data([1])).first)
    let permissions = try fm.attributesOfItem(atPath: store.folder.path)[.posixPermissions] as? NSNumber
    #expect(permissions?.intValue == 0o700)
    let orphan = store.folder.appending(path: UUID().uuidString + ".m4a")
    try Data([2]).write(to: orphan)
    let mismatched = store.folder.appending(path: UUID().uuidString + ".json")
    try JSONEncoder().encode(item).write(to: mismatched)
    let unrelated = store.folder.appending(path: "notes.json")
    try Data([3]).write(to: unrelated)
    let linked = store.folder.appending(path: UUID().uuidString + ".json")
    try fm.createSymbolicLink(at: linked, withDestinationURL: unrelated)
    let directory = store.folder.appending(path: UUID().uuidString + ".m4a")
    try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    #expect(try store.load().map(\.id) == [item.id])
    #expect(throws: (any Error).self) { try store.add("Duplicate", data: Data([4]), id: item.id) }
    #expect(try Data(contentsOf: store.audio(item)) == Data([1]))
    try fm.removeItem(at: store.audio(item))
    #expect(try store.add("Second", data: Data([5])).count == 2)
    #expect(!fm.fileExists(atPath: orphan.path))
    #expect(!fm.fileExists(atPath: mismatched.path))
    try store.clear()
    #expect(try Data(contentsOf: unrelated) == Data([3]))
    #expect(fm.fileExists(atPath: linked.path))
    #expect(fm.fileExists(atPath: directory.path))
}
