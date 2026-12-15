import AVFoundation
import XCTest

@testable import Dictation

final class LiveCaptureTests: XCTestCase {
    private func tone(rate: Double, channels: AVAudioChannelCount, duration: Double = 0.1) throws
        -> AVAudioPCMBuffer
    {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let count = AVAudioFrameCount(rate * duration)
        let block = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        block.frameLength = count
        let samples = try XCTUnwrap(block.floatChannelData)
        for channel in 0..<Int(channels) {
            for i in 0..<Int(count) {
                samples[channel][i] = Float(0.25 * sin(2 * Double.pi * 440 * Double(i) / rate))
            }
        }
        return block
    }

    func testResamplingAndAAC() throws {
        for rate in [16_000.0, 24_000, 44_100, 48_000, 96_000] {
            let buffer = try tone(rate: rate, channels: rate > 24_000 ? 2 : 1)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            var pcm = Data()
            let sink = try LiveAudioSink(url: url, input: buffer.format) { pcm.append($0) }
            sink.append(buffer)
            XCTAssertGreaterThan(
                pcm.count, 4000, "Audio should be available on the first callback")
            XCTAssertGreaterThan(sink.level, 0)
            for _ in 1..<10 { sink.append(buffer) }
            let audio = try sink.finish()
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            XCTAssertEqual(pcm.count, 48_000, accuracy: 100, "input \(rate) Hz")
            let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            let crossings = zip(samples, samples.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
            XCTAssertEqual(crossings, 440, accuracy: 2)
            try audio.write(to: url)
            let file = try AVAudioFile(forReading: url)
            XCTAssertEqual(file.fileFormat.sampleRate, 24_000)
            XCTAssertEqual(file.fileFormat.channelCount, 1)
            XCTAssertEqual(file.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
            XCTAssertEqual(file.length, 24_000, accuracy: 2048)
        }
    }

    func testLargeThenShortPacketDrainsWithoutRepeatingSamples() throws {
        let buffer = try tone(rate: 48_000, channels: 1, duration: 0.5)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        var pcm = Data()
        let sink = try LiveAudioSink(url: url, input: buffer.format) { pcm.append($0) }
        sink.append(buffer)
        sink.append(try tone(rate: 48_000, channels: 1, duration: 0.02))
        _ = try sink.finish()
        XCTAssertEqual(pcm.count, 24_960, accuracy: 100)
    }

    func testFormatChangePreservesRecordedPart() throws {
        let buffer = try tone(rate: 48_000, channels: 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try LiveAudioSink(url: url, input: buffer.format) { _ in }
        for _ in 0..<5 { sink.append(buffer) }
        sink.append(try tone(rate: 44_100, channels: 2))
        XCTAssertTrue(sink.interrupted)
        try sink.finish().write(to: url)
        let file = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(file.length, 8000)
    }

    func testCancelDiscardsRecordingAndIgnoresLateInput() throws {
        let buffer = try tone(rate: 48_000, channels: 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        var pcm = Data()
        let sink = try LiveAudioSink(url: url, input: buffer.format) { pcm.append($0) }
        sink.append(buffer)
        let count = pcm.count
        sink.cancel()
        sink.append(buffer)
        XCTAssertEqual(pcm.count, count)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertThrowsError(try sink.finish())
    }

    private func sample(rate: Double) throws -> CMSampleBuffer {
        let buffer = try tone(rate: rate, channels: 1)
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: Int32(rate)),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let status = CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription,
            sampleCount: Int(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        XCTAssertEqual(status, noErr)
        let packet = try XCTUnwrap(sample)
        XCTAssertEqual(
            CMSampleBufferSetDataBufferFromAudioBufferList(
                packet, blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList), noErr)
        return packet
    }

    func testCaptureNegotiatesFormatAtFirstPacket() throws {
        for rate in [16_000.0, 24_000, 48_000] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
            var pcm = Data()
            let stream = MicrophoneStream(url: url) { pcm.append($0) }
            XCTAssertFalse(stream.interrupted)
            XCTAssertFalse(stream.timedOut(at: stream.lastPacket + 7))
            XCTAssertTrue(stream.timedOut(at: stream.lastPacket + 13))
            let packet = try sample(rate: rate)
            for _ in 0..<10 { stream.append(packet) }
            XCTAssertFalse(stream.interrupted)
            XCTAssertTrue(stream.timedOut(at: stream.lastPacket + 6))
            let audio = try stream.finish()
            XCTAssertGreaterThan(audio.count, 1000)
            XCTAssertEqual(pcm.count, 48000, accuracy: 100)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testLateBluetoothPacketCannotReopenCanceledRecording() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        let stream = MicrophoneStream(url: url) { _ in XCTFail("Unexpected PCM") }
        stream.cancel()
        stream.append(try sample(rate: 16000))
        XCTAssertNil(stream.sink)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testDisconnectionKeepsPartialCapture() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        let stream = MicrophoneStream(url: url, onPCM: nil)
        stream.append(try sample(rate: 48000))
        stream.failed = true
        XCTAssertThrowsError(try stream.finish()) { error in
            XCTAssertFalse((error as? InterruptedRecording)?.audio.isEmpty ?? true)
        }
    }
}
