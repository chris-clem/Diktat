import Darwin
import Foundation
import Security

private let appID = Bundle.main.bundleIdentifier ?? "Diktat"

enum Keychain {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: appID,
            kSecAttrAccount as String: "OpenAI",
        ]
    }

    static func read() throws -> String {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        try check(status)
        return (item as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func save(_ key: String) throws {
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            entry[kSecValueData as String] = Data(key.utf8)
            try check(SecItemAdd(entry as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    private static func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        throw NSError(
            domain: NSOSStatusErrorDomain, code: Int(status),
            userInfo: [NSLocalizedDescriptionKey: "Keychain unavailable (\(status))."])
    }
}

struct Recording: Codable, Identifiable {
    let id: UUID
    let date: Date
    let text: String
}

struct Archive {
    var folder = URL.applicationSupportDirectory.appending(path: appID + "/History")
    private let files = FileManager.default
    private func url(_ id: UUID, _ ext: String) -> URL {
        folder.appending(path: id.uuidString).appendingPathExtension(ext)
    }
    func audio(_ item: Recording) -> URL { url(item.id, "m4a") }

    private static let limit = 20

    // Only manage plain files named exactly as this archive writes them. Never follow a
    // symlink, treat a directory as a recording, or trust an ID from damaged metadata.
    private func managedFiles() throws -> [URL] {
        guard files.fileExists(atPath: folder.path) else { return [] }
        guard try files.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw CocoaError(.fileReadInvalidFileName) }
        return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { file in
            let name = file.deletingPathExtension().lastPathComponent
            guard ["json", "m4a"].contains(file.pathExtension), UUID(uuidString: name)?.uuidString == name
            else { return false }
            return try files.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular
        }
    }

    private func recordings(in files: [URL]) throws -> [Recording] {
        let decoder = JSONDecoder()
        var items: [Recording] = []
        for file in files where file.pathExtension == "json" {
            let data = try Data(contentsOf: file)
            guard let item = try? decoder.decode(Recording.self, from: data),
                file.lastPathComponent == url(item.id, "json").lastPathComponent
            else { continue }
            items.append(item)
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(Self.limit))
    }

    func load() throws -> [Recording] {
        try recordings(in: managedFiles())
    }

    func add(_ text: String, data: Data, id: UUID = UUID(), date: Date = Date()) throws -> [Recording] {
        try files.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let existing = try managedFiles()
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let item = Recording(id: id, date: date, text: text)
        let metadata = url(id, "json")
        guard !files.fileExists(atPath: metadata.path), !files.fileExists(atPath: audio(item).path)
        else { throw CocoaError(.fileWriteFileExists) }
        try data.write(to: audio(item), options: .atomic)
        do {
            try JSONEncoder().encode(item).write(to: metadata, options: .atomic)
            let all = existing + [metadata, audio(item)]
            let items = try recordings(in: all)
            let keep = Set(items.map { $0.id.uuidString })
            // Also clean up interrupted writes and audio whose sidecar cannot be decoded.
            for file in all where !keep.contains(file.deletingPathExtension().lastPathComponent) {
                try files.removeItem(at: file)
            }
            return items
        } catch {
            try? files.removeItem(at: audio(item))
            try? files.removeItem(at: metadata)
            throw error
        }
    }

    func remove(_ item: Recording) throws {
        for file in try managedFiles()
        where file.deletingPathExtension().lastPathComponent == item.id.uuidString {
            try files.removeItem(at: file)
        }
    }

    func clear() throws {
        for file in try managedFiles() { try files.removeItem(at: file) }
        // rmdir only removes an empty directory, preserving anything the user put there.
        _ = rmdir(folder.path)
    }
}
