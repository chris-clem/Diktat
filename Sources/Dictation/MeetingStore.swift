import Darwin
import Foundation

struct MeetingChunk: Sendable {
    let index: Int
    let track: String
    let url: URL

    fileprivate var transcript: URL { url.deletingPathExtension().appendingPathExtension("txt") }
}

struct MeetingStore: Sendable {
    let folder: URL
    private let localRoot: URL

    init(folder: URL, localRoot: URL? = nil) {
        self.folder = folder
        self.localRoot = localRoot ?? folder
    }

    private var files: FileManager { .default }
    private let prefix = ".diktat-"
    // A cloud-only version of Diktat must never discover local recordings as legacy uploads.
    private let localPrefix = ".diktat-local-"
    private let manifest = "meeting.json"

    private struct Meeting: Codable {
        let title: String
        let source: String
        let date: Date
        let mode: DictationMode?  // Pre-1.7 manifests used OpenAI exclusively.
    }

    private static func singleLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func ensureFolder(_ url: URL) throws {
        if !files.fileExists(atPath: url.path) {
            try files.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    func create(title: String, source: String, date: Date, mode: DictationMode) throws -> URL {
        let name = Self.singleLine(title)
        let meeting = Meeting(
            title: name.isEmpty ? "Meeting" : name, source: Self.singleLine(source), date: date, mode: mode)
        let root = mode.usesCloud ? folder : localRoot
        let marker = mode.usesCloud ? prefix : localPrefix
        var directory = root.appending(path: marker + UUID().uuidString, directoryHint: .isDirectory)
        try ensureFolder(root)
        if !mode.usesCloud,
            try files.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType != .typeDirectory
        {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try files.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            if !mode.usesCloud {
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
            }
            try JSONEncoder().encode(meeting).write(to: directory.appending(path: manifest), options: .atomic)
        } catch {
            _ = rmdir(directory.path)
            throw error
        }
        return directory
    }

    private func check(_ directory: URL) throws {
        let name = directory.lastPathComponent
        let local = name.hasPrefix(localPrefix)
        let marker = local ? localPrefix : prefix
        let root = local ? localRoot : folder
        guard name.hasPrefix(marker), UUID(uuidString: String(name.dropFirst(marker.count))) != nil,
            directory.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
            try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory,
            try regular(directory.appending(path: manifest))
        else {
            throw CocoaError(.fileReadInvalidFileName)
        }
    }

    private func regular(_ url: URL) throws -> Bool {
        let attributes = try files.attributesOfItem(atPath: url.path)
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    private func metadata(in directory: URL) throws -> Meeting {
        try check(directory)
        let meeting = try JSONDecoder().decode(
            Meeting.self, from: Data(contentsOf: directory.appending(path: manifest)))
        guard directory.lastPathComponent.hasPrefix(localPrefix) == !(meeting.mode ?? .openAI).usesCloud
        else { throw CocoaError(.fileReadCorruptFile) }
        return meeting
    }

    func title(in directory: URL) throws -> String { try metadata(in: directory).title }

    func date(in directory: URL) throws -> Date { try metadata(in: directory).date }

    func mode(in directory: URL) throws -> DictationMode { try metadata(in: directory).mode ?? .openAI }

    func unfinished() throws -> [URL] {
        var found: [(Date, URL)] = []
        for root in Set([folder, localRoot]) where files.fileExists(atPath: root.path) {
            for directory in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where directory.lastPathComponent.hasPrefix(prefix) {
                if let date = try? date(in: directory) { found.append((date, directory)) }
            }
        }
        return found.sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    // Publish only complete files. RENAME_EXCL protects existing recordings and user-edited exports.
    private func publish(_ data: Data, in directory: URL, to destination: URL) throws {
        let staging = directory.appending(path: "." + UUID().uuidString)
        let fd = open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { try? files.removeItem(at: staging) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.close()
        guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func chunk(in directory: URL, index: Int, track: String) throws -> MeetingChunk {
        guard index >= 0, track == "local" || track == "remote" else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let url = directory.appending(path: "\(index)-\(track).wav")
        return MeetingChunk(index: index, track: track, url: url)
    }

    @discardableResult
    func saveAudio(in directory: URL, index: Int, track: String, data: Data) throws -> MeetingChunk {
        try check(directory)
        let item = try chunk(in: directory, index: index, track: track)
        try publish(data, in: directory, to: item.url)
        return item
    }

    private func chunks(in directory: URL) throws -> [MeetingChunk] {
        try check(directory)
        let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try urls.filter { $0.pathExtension == "wav" }.map { url in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            guard parts.count == 2, let index = Int(parts[0]), try regular(url) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let item = try chunk(in: directory, index: index, track: String(parts[1]))
            guard item.url.lastPathComponent == url.lastPathComponent else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return item
        }.sorted { ($0.index, $0.track) < ($1.index, $1.track) }
    }

    func pending(in directory: URL) throws -> [MeetingChunk] {
        try chunks(in: directory).filter { !files.fileExists(atPath: $0.transcript.path) }
    }

    private func validate(in directory: URL, chunk item: MeetingChunk) throws {
        try check(directory)
        let expected = try chunk(in: directory, index: item.index, track: item.track)
        guard expected.url.path == item.url.path, try regular(expected.url) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
    }

    func audio(in directory: URL, chunk item: MeetingChunk) throws -> Data {
        try validate(in: directory, chunk: item)
        let data = try Data(contentsOf: item.url)
        guard data.count > 44, data.count <= 25_000_000,
            data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8)
        else { throw DictationError("Invalid meeting recording.") }
        return data
    }

    func saveTranscript(in directory: URL, chunk item: MeetingChunk, text: String) throws {
        try validate(in: directory, chunk: item)
        try publish(Data(text.utf8), in: directory, to: item.transcript)
    }

    // Estimate a recovered recording's duration from the app's 24 kHz mono PCM16 WAV chunks.
    func duration(in directory: URL) throws -> Int {
        var end = -1
        for item in try chunks(in: directory) {
            let size = try item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 44 else { continue }
            let length = Int(ceil(Double(size - 44) / Double(MeetingAudio.rate)))
            guard item.index <= Int.max - length else { throw CocoaError(.fileReadCorruptFile) }
            end = max(end, item.index + length)
        }
        return end
    }

    private static func timestamp(_ seconds: Int) -> String {
        String(format: "%02ld:%02ld:%02ld", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    func export(in directory: URL, duration: Int) throws -> URL {
        let meeting = try metadata(in: directory)
        let items = try chunks(in: directory)
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let length = duration < 0 ? "Unknown (recovered)" : Self.timestamp(duration)
        var lines = [
            "# \(meeting.title)", "", "- Start: \(date.string(from: meeting.date))",
            "- Duration: \(length)", "- Source: \(meeting.source)", "", "## Transcript", "",
        ]
        var hasText = false
        for item in items {
            guard files.fileExists(atPath: item.transcript.path) else {
                throw DictationError("Some parts of the meeting still need transcription.")
            }
            guard try regular(item.transcript) else { throw CocoaError(.fileReadCorruptFile) }
            let text = try String(contentsOf: item.transcript, encoding: .utf8).trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            hasText = true
            let label = item.track == "local" ? "Local" : "Online"
            lines += ["**[\(Self.timestamp(item.index))] \(label)**", "", text, ""]
        }
        if !hasText { lines += ["No speech detected.", ""] }
        let slug = meeting.title.unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined(separator: "-").unicodeScalars.prefix(44)
        date.dateFormat = "yyyy-MM-dd_HHmmss"
        let filename = date.string(from: meeting.date) + "_" + (slug.isEmpty ? "Meeting" : String(slug))
        let data = Data(lines.joined(separator: "\n").utf8)
        // The user-selected export folder may live on a different volume from the WAVs.
        try ensureFolder(folder)
        var suffix = 1
        while true {
            let name = suffix == 1 ? filename : "\(filename)-\(suffix)"
            let destination = folder.appending(path: name + ".md")
            do {
                try publish(data, in: folder, to: destination)
            } catch let error as POSIXError where error.code == .EEXIST {
                suffix += 1
                continue
            }
            // Only remove files belonging to this export, even if the user added other files.
            // Retire the recovery manifest first so a partial cleanup cannot publish a truncated retry.
            try files.removeItem(at: directory.appending(path: manifest))
            for item in items {
                try? files.removeItem(at: item.url)
                try? files.removeItem(at: item.transcript)
            }
            _ = rmdir(directory.path)
            return destination
        }
    }
}
