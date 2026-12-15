import Foundation
import Testing

@testable import Dictation

struct LocalModelTests {
    private let files = FileManager.default
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"  // abc

    @Test @MainActor func onlyCompleteModelsAreAvailableAndRemovalIsScoped() throws {
        defer { try? files.removeItem(at: root) }
        let nano = LocalModel(root: root)
        let unrelated = root.appending(path: "other")
        #expect(!nano.ready && nano.progress == nil)
        #expect(!files.fileExists(atPath: root.path))
        try files.createDirectory(at: unrelated, withIntermediateDirectories: true)
        try files.createDirectory(at: nano.folder, withIntermediateDirectories: true)
        // Sparse placeholders, no weights or network access.
        for asset in Nano.assets {
            let url = nano.folder.appending(path: asset.name)
            try Data().write(to: url)
            #expect(!LocalModel(root: root).ready)
            let file = try FileHandle(forWritingTo: url)
            try file.truncate(atOffset: UInt64(asset.bytes))
            try file.close()
        }
        let restored = LocalModel(root: root)
        #expect(restored.ready)
        restored.remove()
        #expect(!restored.ready && !files.fileExists(atPath: nano.folder.path))
        #expect(files.fileExists(atPath: unrelated.path))
    }

    @Test func verifiesBeforePublishingAndLeavesNoPartialFiles() async throws {
        defer { try? files.removeItem(at: root) }
        let folder = root.appending(path: "model")
        let assets = [ModelAsset("config.json", 3, digest), ModelAsset("model.safetensors", 3, digest)]
        for invalid in ["xyz", "ab"] {
            await #expect(throws: URLError.self) {
                try await ModelAsset.install(assets, in: folder) { _, url, offset in
                    try Data((offset == 0 ? "abc" : invalid).utf8).write(to: url)
                }
            }
            #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let old = folder.appending(path: "old")
        try Data().write(to: old)
        try await ModelAsset.install(assets, in: folder) { _, url, _ in
            #expect(FileManager.default.fileExists(atPath: old.path))
            try Data("abc".utf8).write(to: url)
        }
        #expect(!files.fileExists(atPath: old.path))
        #expect(assets.allSatisfy { $0.present(in: folder) })
    }

    @Test func installReclaimsOnlyStaleDownloadFolders() async throws {
        defer { try? files.removeItem(at: root) }
        let stale = root.appending(path: ".diktat-download-" + UUID().uuidString)
        let active = root.appending(path: ".diktat-download-" + UUID().uuidString)
        let other = root.appending(path: "other")
        for url in [stale, active, other] {
            try files.createDirectory(at: url, withIntermediateDirectories: true)
            if url != active {
                try files.setAttributes(
                    [.modificationDate: Date(timeIntervalSinceNow: -172800)], ofItemAtPath: url.path)
            }
        }
        try await ModelAsset.install([ModelAsset("weights", 3, digest)], in: root.appending(path: "model")) {
            _, url, _ in
            try Data("abc".utf8).write(to: url)
        }
        #expect(!files.fileExists(atPath: stale.path))
        #expect(files.fileExists(atPath: active.path))
        #expect(files.fileExists(atPath: other.path))
    }

    @Test func cancellationDiscardsStaging() async throws {
        defer { try? files.removeItem(at: root) }
        let folder = root.appending(path: "model")
        let task = Task { [digest] in
            try await ModelAsset.install([ModelAsset("weights", 3, digest)], in: folder) { _, url, _ in
                try Data("abc".utf8).write(to: url)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
