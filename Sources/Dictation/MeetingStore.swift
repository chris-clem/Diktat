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
    private var files: FileManager { .default }
    private let prefix = ".diktat-"
    private let manifest = "meeting.json"

    private struct Meeting: Codable {
        let title: String
        let source: String
        let date: Date
    }

    private static func singleLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func create(title: String, source: String, date: Date) throws -> URL {
        let name = Self.singleLine(title)
        let meeting = Meeting(
            title: name.isEmpty ? "Meeting" : name, source: Self.singleLine(source), date: date)
        let directory = folder.appending(path: prefix + UUID().uuidString, directoryHint: .isDirectory)
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try files.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(meeting).write(to: directory.appending(path: manifest), options: .atomic)
        return directory
    }

    private func check(_ directory: URL) throws {
        let name = directory.lastPathComponent
        guard name.hasPrefix(prefix), UUID(uuidString: String(name.dropFirst(prefix.count))) != nil,
            directory.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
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
        return try JSONDecoder().decode(
            Meeting.self, from: Data(contentsOf: directory.appending(path: manifest)))
    }

    func title(in directory: URL) throws -> String { try metadata(in: directory).title }

    func unfinished() throws -> [URL] {
        guard files.fileExists(atPath: folder.path) else { return [] }
        return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .compactMap { directory in (try? metadata(in: directory)).map { ($0.date, directory) } }
            .sorted { $0.0 > $1.0 }.map { $0.1 }
    }

    // Publish only complete files. RENAME_EXCL protects existing recordings and user-edited exports.
    private func publish(_ data: Data, in directory: URL, to destination: URL) throws {
        let staging = directory.appending(path: UUID().uuidString)
        try data.write(to: staging, options: .withoutOverwriting)
        defer { try? files.removeItem(at: staging) }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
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
        var suffix = 1
        while true {
            let name = suffix == 1 ? filename : "\(filename)-\(suffix)"
            let destination = folder.appending(path: name + ".md")
            do {
                try publish(data, in: directory, to: destination)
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
