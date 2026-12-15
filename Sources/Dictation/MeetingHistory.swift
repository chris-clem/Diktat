import Darwin
import Foundation

struct MeetingExport: Identifiable, Sendable {
    let url: URL
    let title: String
    let date: Date
    let duration: String
    let source: String
    var id: URL { url }
}

extension MeetingStore {
    func recent() throws -> [MeetingExport] {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return [] }
        let urls = try files.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let exports = urls.compactMap { url -> MeetingExport? in
            guard url.lastPathComponent.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6}_.+\.md/) != nil,
                (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            else { return nil }
            return try? MeetingExport(headerOf: url, formatter: formatter)
        }
        return Array(exports.sorted { ($0.date, $0.url.path) > ($1.date, $1.url.path) }.prefix(20))
    }
}

extension MeetingExport {
    // Read only a bounded prefix. Never follow a link substituted after directory enumeration.
    fileprivate init?(headerOf url: URL, formatter: DateFormatter) throws {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 4096) else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(
            maxSplits: 7, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count >= 7, lines[0].hasPrefix("# "), lines[0].count > 2, lines[1].isEmpty,
            lines[5].isEmpty, lines[6] == "## Transcript" || lines[6] == "## Transkript"
        else { return nil }
        let legacy = lines[6] == "## Transkript"
        let startPrefix = legacy && lines[2].hasPrefix("- Beginn: ") ? "- Beginn: " : "- Start: "
        guard lines[2].hasPrefix(startPrefix),
            let start = formatter.date(from: String(lines[2].dropFirst(startPrefix.count)))
        else { return nil }
        let lengthPrefix = legacy ? "- Dauer: " : "- Duration: "
        let sourcePrefix = legacy ? "- Quelle: " : "- Source: "
        guard lines[3].hasPrefix(lengthPrefix), lines[4].hasPrefix(sourcePrefix) else { return nil }
        let length = String(lines[3].dropFirst(lengthPrefix.count))
        self.url = url
        title = String(lines[0].dropFirst(2))
        date = start
        duration = length == "Unbekannt (wiederhergestellt)" ? "Unknown (recovered)" : length
        source = String(lines[4].dropFirst(sourcePrefix.count))
    }
}
