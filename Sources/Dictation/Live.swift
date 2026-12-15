import Foundation

protocol LiveSocket: Sendable {
    func sendText(_ text: String) async throws
    func nextEvent() async throws -> Data
    func close()
}

private final class Socket: NSObject, LiveSocket, URLSessionTaskDelegate {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(key: String) {
        let session = URLSession(configuration: .ephemeral)
        self.session = session
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        task = session.webSocketTask(with: request)
        super.init()
        task.delegate = self
        task.resume()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func sendText(_ text: String) async throws { try await task.send(.string(text)) }
    func nextEvent() async throws -> Data {
        switch try await task.receive() {
        case .string(let value): return Data(value.utf8)
        case .data(let data): return data
        @unknown default: throw LiveError.invalid
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

private enum LiveError: Error { case invalid, overflow }

private struct Event: Decodable {
    let type: String
    let itemID: String?
    private enum CodingKeys: String, CodingKey {
        case type, delta, transcript
        case itemID = "item_id"
    }
    let delta: String?
    let transcript: String?

    func check() throws {
        if type == "error" || type.hasSuffix(".failed") { throw LiveError.invalid }
    }
}

// One socket per recording. A single ordered producer drains the microphone queue
// before committing. Only a completion for that commit can be pasted.
final class Live: Sendable {
    private let socket: LiveSocket
    private let worker: Task<String, Error>
    private let input: AsyncThrowingStream<Data, Error>.Continuation
    let append: @Sendable (Data) -> Void

    init(socket: LiveSocket, keywords: [String], preview: @escaping @Sendable (String?) async -> Void) {
        self.socket = socket
        let (audio, input) = AsyncThrowingStream<Data, Error>.makeStream(
            bufferingPolicy: .bufferingOldest(512))
        self.input = input
        append = { data in
            if case .dropped = input.yield(data) {
                input.finish(throwing: LiveError.overflow)
                socket.close()
            }
        }
        worker = Task {
            defer {
                input.finish()
                socket.close()
            }
            do {
                try await Self.configure(socket, keywords: keywords)
                return try await Self.stream(socket, audio: audio, preview: preview)
            } catch {
                if !Task.isCancelled { await preview(nil) }
                throw error
            }
        }
    }

    convenience init(key: String, keywords: [String], preview: @escaping @Sendable (String?) async -> Void) {
        self.init(socket: Socket(key: key), keywords: keywords, preview: preview)
    }

    func cancel() {
        worker.cancel()
        input.finish()
        socket.close()
    }

    func finish(timeout: Duration = .seconds(5)) async throws -> String {
        input.finish()
        let deadline = Task { [socket] in
            do {
                try await Task.sleep(for: timeout)
                socket.close()
            } catch {}
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            self.cancel()
        }
    }

    private static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private static func configure(_ socket: LiveSocket, keywords: [String]) async throws {
        let timeout = Task {
            do {
                try await Task.sleep(for: .seconds(8))
                socket.close()
            } catch {}
        }
        defer { timeout.cancel() }
        var config: [String: Any] = [
            "model": "gpt-live-transcribe", "languages": ["de", "en"], "delay": "low",
        ]
        if !keywords.isEmpty { config["keywords"] = keywords }
        let audio: [String: Any] = [
            "format": ["type": "audio/pcm", "rate": 24000] as [String: Any],
            "turn_detection": NSNull(), "transcription": config,
        ]
        try await socket.sendText(
            json([
                "type": "session.update",
                "session": [
                    "type": "transcription", "audio": ["input": audio],
                ] as [String: Any],
            ]))
        while true {
            try Task.checkCancellation()
            let event = try JSONDecoder().decode(Event.self, from: await socket.nextEvent())
            try event.check()
            if event.type == "session.updated" || event.type == "transcription_session.updated" { return }
        }
    }

    private static func stream(
        _ socket: LiveSocket, audio: AsyncThrowingStream<Data, Error>,
        preview: @escaping @Sendable (String?) async -> Void
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask {
                for try await chunk in audio {
                    try Task.checkCancellation()
                    try await socket.sendText(
                        json([
                            "type": "input_audio_buffer.append",
                            "audio": chunk.base64EncodedString(),
                        ]))
                }
                try Task.checkCancellation()
                try await socket.sendText(json(["type": "input_audio_buffer.commit"]))
                return nil
            }
            group.addTask {
                var committed: String?
                var completed: (id: String, text: String)?
                var partial = ""
                while true {
                    try Task.checkCancellation()
                    let event = try JSONDecoder().decode(Event.self, from: await socket.nextEvent())
                    try event.check()
                    switch event.type {
                    case "input_audio_buffer.committed":
                        committed = event.itemID
                    case "conversation.item.input_audio_transcription.delta":
                        if let delta = event.delta {
                            partial = String((partial + delta).suffix(600))
                            await preview(partial)
                        }
                    case "conversation.item.input_audio_transcription.completed":
                        guard let id = event.itemID,
                            let text = event.transcript?.trimmingCharacters(in: .whitespacesAndNewlines),
                            !text.isEmpty
                        else { throw LiveError.invalid }
                        completed = (id, text)
                    default: break
                    }
                    if let committed, let completed {
                        guard committed == completed.id else { throw LiveError.invalid }
                        return completed.text
                    }
                }
            }
            defer {
                group.cancelAll()
                socket.close()
            }
            while let next = try await group.next() {
                if let text = next { return text }
            }
            throw LiveError.invalid
        }
    }
}
