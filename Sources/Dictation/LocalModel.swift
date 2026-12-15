import Combine
import CryptoKit
import Foundation

enum Nano {
    static let repository = "cohere-transcribe-2.0-nano-8bit"
    private static let revision = "a672c2ff33b580749bd81473b4526a1a0b021e9f"
    static let source = URL(
        string: "https://huggingface.co/mlx-community/\(repository)/resolve/\(revision)/")!

    // Only the files read by CohereTranscribe2Model.fromModelDirectory.
    static let assets = [
        ModelAsset(
            "config.json", 2422,
            "1d19bb6e8606415cc7471971fc8dd9fb06793167c2205a926584f1e98a73bc59"),
        ModelAsset(
            "processor_config.json", 1187,
            "c6b8badb39b4621af0348edf9c2fca088ff178d8b6e664933c5023ced493b773"),
        ModelAsset(
            "tokenizer_config.json", 4238,
            "9acb489676f6933e83f121cb0974d1f055b283dca5b7bf7c99cc647c7942abc3"),
        ModelAsset(
            "tokenizer.json", 1_816_684,
            "e1d0e811976d86979b8d4320d26b52c626b45588b1d9bb39846613bdb054fee5"),
        ModelAsset(
            "model.safetensors", 564_756_357,
            "f2f6c7d47702ff49b4b17d94f1876d92e136d6abfd74cc2364ddf0769764790f"),
    ]
}

struct ModelAsset: Sendable {
    let name: String
    let bytes: Int
    let digest: String

    init(_ name: String, _ bytes: Int, _ digest: String) {
        self.name = name
        self.bytes = bytes
        self.digest = digest
    }

    func present(in folder: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appending(path: name).path)
        return attributes?[.type] as? FileAttributeType == .typeRegular && attributes?[.size] as? Int == bytes
    }

    private func verify(in folder: URL) throws {
        guard present(in: folder) else { throw URLError(.cannotDecodeContentData) }
        let file = try FileHandle(forReadingFrom: folder.appending(path: name))
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1 << 20) {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else {
            throw URLError(.cannotDecodeContentData)
        }
    }

    static func install(
        _ assets: [Self], in folder: URL,
        fetch: @Sendable (ModelAsset, URL, Int) async throws -> Void
    ) async throws {
        let files = FileManager.default
        let root = folder.deletingLastPathComponent()
        let prefix = ".diktat-download-"
        // Only reclaim our own abandoned downloads, never another active install.
        for url
            in (try? files.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        {
            let name = url.lastPathComponent
            guard name.hasPrefix(prefix), UUID(uuidString: String(name.dropFirst(prefix.count))) != nil,
                let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate,
                date.timeIntervalSinceNow < -86400
            else { continue }
            try? files.removeItem(at: url)
        }
        var stage = root.appending(path: prefix + UUID().uuidString)
        try files.createDirectory(
            at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: stage) }
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try stage.setResourceValues(flags)
        var completed = 0
        for asset in assets {
            try Task.checkCancellation()
            try await fetch(asset, stage.appending(path: asset.name), completed)
            try asset.verify(in: stage)
            completed += asset.bytes
        }
        try Task.checkCancellation()
        if files.fileExists(atPath: folder.path) {
            _ = try files.replaceItemAt(folder, withItemAt: stage)
        } else {
            try files.moveItem(at: stage, to: folder)
        }
    }
}

@MainActor
final class LocalModel: ObservableObject {
    let folder: URL
    @Published private(set) var ready: Bool
    @Published private(set) var progress: Double?
    @Published private(set) var issue: String?
    private var task: Task<Void, Never>?

    init(
        root: URL = URL.applicationSupportDirectory
            .appending(path: (Bundle.main.bundleIdentifier ?? "Diktat") + "/Models")
    ) {
        let folder = root.appending(path: Nano.repository, directoryHint: .isDirectory)
        self.folder = folder
        ready = Nano.assets.allSatisfy { $0.present(in: folder) }
    }

    func download() {
        guard !ready, task == nil else { return }
        issue = nil
        progress = 0
        let total = Nano.assets.reduce(0) { $0 + $1.bytes }
        task = Task {
            defer {
                progress = nil
                task = nil
            }
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            do {
                try await ModelAsset.install(Nano.assets, in: folder) {
                    [weak self] asset, url, offset in
                    // URLSession's async download API does not deliver delegate progress consistently.
                    let monitor = Task { @MainActor [weak self] in
                        while !Task.isCancelled {
                            try await Task.sleep(for: .milliseconds(150))
                            guard let transfer = await session.allTasks.first else { continue }
                            try Task.checkCancellation()
                            let received = Int(transfer.countOfBytesReceived)
                            self?.progress = min(0.999, Double(offset + received) / Double(total))
                        }
                    }
                    defer { monitor.cancel() }
                    let (temporary, response) = try await session.download(
                        from: Nano.source.appending(path: asset.name))
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw URLError(.badServerResponse)
                    }
                    try FileManager.default.moveItem(at: temporary, to: url)
                }
                ready = true
            } catch {
                if !Task.isCancelled {
                    issue = "Model download failed. Check your connection and free space, then try again."
                }
            }
        }
    }

    func cancel() { task?.cancel() }

    func remove() {
        guard task == nil else { return }
        do {
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
            ready = false
            issue = nil
        } catch { issue = "Couldn’t remove the model. Check folder permissions." }
    }
}
