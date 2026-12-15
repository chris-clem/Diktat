import AVFoundation
import XCTest

@testable import Dictation

final class MeetingTapTests: XCTestCase {
    private final class Packets: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        var data: Data { lock.withLock { bytes } }
        func add(_ packet: Data) { lock.withLock { bytes.append(packet) } }
    }

    func testProcessScopeIncludesBrowserHelpersOnly() {
        let source = TapSource(
            pid: 100, bundle: URL(fileURLWithPath: "/Applications/Browser.app"),
            identifier: "com.example.browser")
        XCTAssertTrue(source.includes(100, executable: nil, audioBundle: nil))
        XCTAssertTrue(
            source.includes(
                102, executable: "/Applications/Browser.app/Contents/Frameworks/Audio Helper",
                audioBundle: "com.example.browser.helper"))
        XCTAssertTrue(source.includes(103, executable: nil, audioBundle: "com.example.browser"))
        XCTAssertFalse(
            source.includes(
                104, executable: "/Applications/Browser.app.copy/Contents/Frameworks/Audio Helper",
                audioBundle: "com.example.browser2"))
        XCTAssertFalse(source.includes(105, executable: nil, audioBundle: nil))
        XCTAssertFalse(source.includes(0, executable: nil, audioBundle: "com.example.browser"))
    }

    @MainActor
    func testInvalidPIDFailsBeforeOpeningTap() {
        let tap = MeetingTap()
        for pid in [0, -1, getpid()] {
            XCTAssertThrowsError(
                try tap.start(pid: pid, receive: { _ in XCTFail() }, interrupted: { XCTFail() }))
        }
        tap.stop()
        tap.stop()
    }

    func testPacketsOwnAudioAfterCallbackAndDrainOnStop() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        input.frameLength = 480
        let samples = try XCTUnwrap(input.floatChannelData)[0]
        let result = Packets()
        let sink = try TapPackets(input: format) { result.add($0) }
        for _ in 0..<20 {
            samples.update(repeating: 0.25, count: 480)
            sink.enqueue(input.audioBufferList)
            samples.update(repeating: 0, count: 480)
        }
        sink.finish()
        XCTAssertTrue(sink.healthy)
        let data = result.data
        XCTAssertEqual(data.count, 9600, accuracy: 100)
        let values = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        XCTAssertGreaterThan(values.filter { $0 > 7000 }.count, 4500)
    }
}
