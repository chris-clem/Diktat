import AVFoundation
import Foundation

struct DictationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor
final class Recorder {
    private var live: LiveCapture?

    func start(onPCM: (@Sendable (Data) -> Void)? = nil) throws {
        guard live == nil else { throw DictationError("A recording is already in progress.") }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw DictationError("Allow microphone access in System Settings.")
        }
        let device = try Microphone.selected()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        live = try LiveCapture(device: device, url: url, onPCM: onPCM)
    }

    var status: (interrupted: Bool, level: Double?) { live?.status ?? (false, nil) }

    func stop() throws -> Data {
        guard let live else { throw DictationError("No recording in progress.") }
        self.live = nil
        return try live.stop()
    }

    func cancel() {
        live?.cancel()
        live = nil
    }
}

struct Transcriber {
    enum Format: Equatable {
        case dictation(keywords: [String])
        case meeting
        var filename: String { self == .meeting ? "meeting.wav" : "dictation.m4a" }
        var mime: String { self == .meeting ? "audio/wav" : "audio/mp4" }
    }
    let format: Format

    // Don't forward an audio upload or credentials to a redirect target.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static let session = URLSession(configuration: .ephemeral)

    func transcribe(audio: Data, key: String) async throws -> String {
        let request = try makeRequest(audio: audio, key: key)
        let result: (Data, URLResponse)
        do {
            result = try await Self.session.data(for: request, delegate: NoRedirect())
        } catch {
            try Task.checkCancellation()
            throw DictationError(
                "Couldn’t reach OpenAI. Check your connection and try again.")
        }
        try Task.checkCancellation()
        guard let response = result.1 as? HTTPURLResponse else {
            throw DictationError("Invalid response from OpenAI.")
        }
        return try transcript(from: result.0, status: response.statusCode)
    }

    func makeRequest(audio: Data, key: String) throws -> URLRequest {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains(where: \.isWhitespace) else {
            throw DictationError("Enter a valid OpenAI API key.")
        }
        guard !audio.isEmpty else { throw DictationError("The recording is empty.") }
        guard audio.count <= 25_000_000 else { throw DictationError("The recording exceeds 25 MB.") }

        let boundary = UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(
                Data(
                    "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
                        .utf8))
        }
        field("model", "gpt-transcribe")
        field("languages[]", "de")
        field("languages[]", "en")
        if case .dictation(let keywords) = format {
            for raw in keywords {
                let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !word.isEmpty else { continue }
                guard word.rangeOfCharacter(from: CharacterSet(charactersIn: "<>\r\n")) == nil else {
                    throw DictationError(
                        "Keywords can’t contain line breaks or angle brackets.")
                }
                field("keywords[]", word)
            }
        }
        body.append(
            Data(
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(format.filename)\"\r\nContent-Type: \(format.mime)\r\n\r\n"
                    .utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    func transcript(from data: Data, status: Int) throws -> String {
        struct Transcript: Decodable { let text: String }
        switch status {
        case 200...299:
            guard let result = try? JSONDecoder().decode(Transcript.self, from: data) else {
                throw DictationError("Unexpected response from OpenAI.")
            }
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard format == .meeting || !text.isEmpty else { throw DictationError("No speech detected.") }
            return text
        case 401, 403:
            throw DictationError("Check your OpenAI API key and permissions.")
        case 429:
            throw DictationError("OpenAI usage limit reached. Try again later or check your balance.")
        case 400, 413:
            throw DictationError("OpenAI rejected the request. Check the recording and try again.")
        default:
            throw DictationError("Transcription failed (HTTP \(status)). Try again.")
        }
    }
}
