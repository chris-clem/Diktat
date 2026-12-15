import Foundation
import XCTest

@testable import Dictation

final class AudioTests: XCTestCase {
    let client = Transcriber()

    func testFileUploadPreservesBinaryDataAndUsesRepeatedArrayFields() throws {
        let audio = Data([0, 0xFF, 0x0D, 0x0A, 42])
        let request = try client.makeRequest(
            audio: audio, key: " test-token\n", keywords: [" T3 Code ", "", "Kürzel"]
        )
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/audio/transcriptions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        let boundary = try XCTUnwrap(contentType.components(separatedBy: "boundary=").last)
        let body = try XCTUnwrap(request.httpBody)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--\(boundary)\r\n"))
        XCTAssertTrue(text.contains("name=\"model\"\r\n\r\ngpt-transcribe\r\n"))
        XCTAssertTrue(text.contains("name=\"languages[]\"\r\n\r\nde\r\n"))
        XCTAssertTrue(text.contains("name=\"languages[]\"\r\n\r\nen\r\n"))
        XCTAssertEqual(text.components(separatedBy: "name=\"keywords[]\"").count, 3)
        XCTAssertTrue(text.contains("name=\"keywords[]\"\r\n\r\nT3 Code\r\n"))
        XCTAssertTrue(text.contains("name=\"keywords[]\"\r\n\r\nKürzel\r\n"))
        XCTAssertFalse(text.contains("test-token"))
        let suffix =
            Data("Content-Type: audio/mp4\r\n\r\n".utf8) + audio + Data("\r\n--\(boundary)--\r\n".utf8)
        XCTAssertEqual(body.suffix(suffix.count), suffix)
    }

    func testInvalidInputBlockedBeforeUpload() {
        let audio = Data([1])
        for word in ["a<b", "a>b", "a\rb", "a\nb"] {
            XCTAssertThrowsError(try client.makeRequest(audio: audio, key: "token", keywords: [word]))
        }
        XCTAssertThrowsError(try client.makeRequest(audio: Data(), key: "token", keywords: []))
        XCTAssertThrowsError(try client.makeRequest(audio: audio, key: " ", keywords: []))
        XCTAssertThrowsError(try client.makeRequest(audio: audio, key: "a\r\nb", keywords: []))
        XCTAssertThrowsError(try client.makeRequest(audio: Data(count: 25_000_001), key: "t", keywords: []))
    }

    func testDecodingPreservesInternalLineBreaks() throws {
        let response = Data(#"{"text":"  Heute\nMünchen!  ","usage":{}}"#.utf8)
        XCTAssertEqual(try client.transcript(from: response, status: 200), "Heute\nMünchen!")
        for invalid in ["{}", "Bad Gateway", #"{"text":"  "}"#] {
            XCTAssertThrowsError(try client.transcript(from: Data(invalid.utf8), status: 200))
        }
    }

    func testErrorsNeverExposeResponseBody() {
        for status in [302, 400, 401, 403, 413, 429, 500] {
            let response = Data(#"{"text":"secret"}"#.utf8)
            XCTAssertThrowsError(try client.transcript(from: response, status: status)) { error in
                XCTAssertFalse(error.localizedDescription.contains("secret"))
            }
        }
    }

    func testIdleRecorder() async throws {
        try await MainActor.run {
            let recorder = Recorder()
            recorder.cancel()
            XCTAssertNil(recorder.status.level)
            XCTAssertThrowsError(try recorder.stop())
        }
    }
}
