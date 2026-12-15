import AVFoundation
import XCTest

@testable import Dictation

final class MeetingMicTests: XCTestCase {
    private final class Capture: @unchecked Sendable {
        var data = Data()
        var interruptions = 0
    }

    private func signal(rate: Double = 48_000, channels: AVAudioChannelCount = 1) throws -> AVAudioPCMBuffer {
        let format: AVAudioFormat
        if channels > 2 {
            let layout = try XCTUnwrap(
                AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels))
            format = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
        } else {
            format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        }
        let count = AVAudioFrameCount(rate / 2)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        let samples = try XCTUnwrap(buffer.floatChannelData)
        buffer.frameLength = count
        for channel in 0..<Int(channels) {
            for i in 0..<Int(count) {
                samples[channel][i] = Float(0.25 * sin(2 * Double.pi * 440 * Double(i) / rate))
            }
        }
        return buffer
    }

    func testResamplingAndFinish() throws {
        for rate in [16_000.0, 24_000, 44_100, 48_000, 96_000] {
            let buffer = try signal(rate: rate, channels: rate > 24_000 ? 2 : 1)
            let capture = Capture()
            let sink = try MeetingMicSink(
                format: buffer.format, receive: { capture.data.append($0) },
                interrupted: { capture.interruptions += 1 })
            sink.append(buffer)
            sink.append(buffer)
            sink.finish()
            let count = capture.data.count
            sink.append(buffer)
            sink.interrupt()
            sink.finish()
            XCTAssertEqual(capture.interruptions, 0)
            XCTAssertEqual(capture.data.count, count)
            XCTAssertEqual(count, 48_000, accuracy: 100)
            let samples = capture.data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            let crossings = zip(samples, samples.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
            XCTAssertEqual(crossings, 440, accuracy: 3)
        }
    }

    func testMultiChannelMic() throws {
        for channels: AVAudioChannelCount in [3, 5, 9] {
            let buffer = try signal(channels: channels)
            let converter = try MeetingPCMConverter(format: buffer.format)
            let bytes = try converter.convert(buffer)
            XCTAssertGreaterThan(bytes.count, 20000)
            XCTAssertTrue(bytes.contains { $0 != 0 })
        }
    }

    func testDeviceChangeReportsOnceAndEndsDelivery() throws {
        let buffer = try signal()
        let capture = Capture()
        let sink = try MeetingMicSink(
            format: buffer.format, receive: { capture.data.append($0) },
            interrupted: { capture.interruptions += 1 })
        sink.append(buffer)
        let count = capture.data.count
        XCTAssertGreaterThan(count, 0)
        sink.append(try signal(rate: 16_000))
        sink.interrupt()
        sink.append(buffer)
        sink.finish()
        XCTAssertEqual(capture.interruptions, 1)
        XCTAssertEqual(capture.data.count, count)
    }
}
