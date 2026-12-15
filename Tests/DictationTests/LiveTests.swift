import Foundation
import Testing

@testable import Dictation

private final class FakeSocket: LiveSocket, @unchecked Sendable {
    enum Mode { case success, error, timeout, mismatch, earlyCompletion }
    private let events = AsyncStream<Data>.makeStream()
    private let lock = NSLock()
    private var sent = [String]()
    private var previews = [String]()
    let mode: Mode

    init(_ mode: Mode = .success) { self.mode = mode }
    var messages: [String] { lock.withLock { sent } }
    var captions: [String] { lock.withLock { previews } }
    func preview(_ text: String?) { lock.withLock { previews.append(text ?? "offline") } }

    func sendText(_ text: String) async throws {
        lock.withLock { sent.append(text) }
        func emit(_ json: String) { events.continuation.yield(Data(json.utf8)) }
        if text.contains("session.update") {
            if mode == .error {
                emit(#"{"type":"error"}"#)
                return
            }
            emit(#"{"type":"session.created"}"#)
            emit(#"{"type":"session.updated"}"#)
        } else if text.contains("buffer.append") {
            emit(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"a","delta":"Hi "}"#)
        } else if text.contains("buffer.commit") && mode != .timeout {
            let ack = #"{"type":"input_audio_buffer.committed","item_id":"a"}"#
            if mode != .earlyCompletion { emit(ack) }
            let id = mode == .mismatch ? "b" : "a"
            emit(
                #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"\#(id)","transcript":" Hallo! "}"#
            )
            if mode == .earlyCompletion { emit(ack) }
        }
    }

    func nextEvent() async throws -> Data {
        for await event in events.stream { return event }
        throw URLError(.cancelled)
    }

    func close() { events.continuation.finish() }
}

@Test(arguments: [FakeSocket.Mode.success, .earlyCompletion])
private func orderedLiveTranscription(mode: FakeSocket.Mode) async throws {
    let socket = FakeSocket(mode)
    let live = Live(socket: socket, keywords: ["T3 Code"]) { socket.preview($0) }
    live.append(Data([0, 1]))
    live.append(Data([2, 3]))
    let final = try await live.finish()
    #expect(final == "Hallo!")
    #expect(socket.captions == ["Hi ", "Hi Hi "])
    let messages = socket.messages
    try #require(messages.count == 4)
    #expect(messages[0].contains("gpt-live-transcribe"))
    #expect(messages[0].contains("T3 Code"))
    #expect(messages[1].contains("AAE="))
    #expect(messages[2].contains("AgM="))
    #expect(messages[3].contains("buffer.commit"))
}

@Test(arguments: [FakeSocket.Mode.timeout, .error, .mismatch])
private func liveFailureNeverReturnsPartialText(mode: FakeSocket.Mode) async {
    let socket = FakeSocket(mode)
    let live = Live(socket: socket, keywords: []) { socket.preview($0) }
    live.append(Data([1, 2]))
    let final = try? await live.finish(timeout: .milliseconds(150))
    #expect(final == nil)
    #expect(socket.captions.last == "offline")
}

@Test func cancelledStreamNeverCommits() async {
    let socket = FakeSocket()
    let live = Live(socket: socket, keywords: []) { socket.preview($0) }
    live.cancel()
    let final = try? await live.finish()
    #expect(final == nil)
    #expect(!socket.messages.contains { $0.contains("buffer.commit") })
}

@Test func previewArrivesBeforeStop() async throws {
    let socket = FakeSocket()
    let live = Live(socket: socket, keywords: []) { socket.preview($0) }
    defer { live.cancel() }
    live.append(Data(repeating: 0, count: 4800))
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(2)
    while socket.captions.isEmpty && clock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(socket.captions == ["Hi "])
    #expect(!socket.messages.contains { $0.contains("buffer.commit") })
    let final = try await live.finish()
    #expect(final == "Hallo!")
    #expect(socket.messages.filter { $0.contains("buffer.commit") }.count == 1)
}
