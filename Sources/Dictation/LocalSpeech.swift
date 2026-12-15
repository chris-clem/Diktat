import Foundation

enum DictationMode: String, CaseIterable, Codable {
    case openAI, nano

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let raw = try value.decode(String.self)
        // Recover unfinished Full recordings from 1.7 with Nano, always on device.
        guard let mode = Self(rawValue: raw == "full" ? "nano" : raw) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown transcription mode")
        }
        self = mode
    }

    var title: String {
        switch self {
        case .openAI: "OpenAI"
        case .nano: "Nano · On-device"
        }
    }

    var usesCloud: Bool { self == .openAI }
    func streams(live: Bool) -> Bool { usesCloud && live }
}

// A separate process isolates Metal failures and releases model memory after each dictation.
struct LocalSpeech: Sendable {
    let executable: URL
    init(executable: URL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/LocalSpeech")) {
        self.executable = executable
    }

    func transcribe(_ audio: Data, model: URL, meeting: Bool = false) async throws -> String {
        let process = Process()
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: meeting ? "audio.wav" : "audio.m4a")
        try audio.write(to: file)
        process.executableURL = executable
        process.arguments = [model.path, file.path]
        process.environment = ["HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1"]
        let output = dir.appending(path: "result.json")
        try Data().write(to: output)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        // A termination handler avoids blocking a worker's run loop in waitUntilExit.
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { finished in
                    continuation.resume(returning: finished.terminationStatus)
                }
                do {
                    try process.run()
                    if Task.isCancelled && process.isRunning { process.terminate() }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard status == 0, let data = try? Data(contentsOf: output),
            let result = try? JSONDecoder().decode(String.self, from: data)
        else {
            throw DictationError("On-device transcription failed. Your recording is available for retry.")
        }
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard meeting || !text.isEmpty else { throw DictationError("No speech detected.") }
        return text
    }
}
