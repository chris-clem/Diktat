import Foundation
import Testing

@testable import Dictation

@Test func onlyOpenAIStreams() {
    #expect(DictationMode.allCases == [.openAI, .nano])
    #expect(!DictationMode.nano.usesCloud)
    #expect(!DictationMode.nano.streams(live: true))
    #expect(DictationMode.openAI.streams(live: true))
    #expect(!DictationMode.openAI.streams(live: false))
}

@Test func localHelperReceivesAudioAndCleansUpAfterErrors() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: dir) }
    let script = dir.appending(path: "LocalSpeech")
    let helper = LocalSpeech(executable: script)
    let source = #"""
        #!/bin/sh
        echo "$2" > "$1/path"
        [ "$HF_HUB_OFFLINE" = 1 ] || exit 1
        [ "$(cat "$2")" = hello ] || exit 1
        echo '"Hallo, keep it simple!"'
        """#
    try source.write(to: script, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    func checkCleanup() throws {
        let path = try String(contentsOf: dir.appending(path: "path"), encoding: .utf8)
            .trimmingCharacters(in: .newlines)
        #expect(!path.isEmpty && !files.fileExists(atPath: path))
    }
    let text = try await helper.transcribe(Data("hello".utf8), model: dir)
    #expect(text == "Hallo, keep it simple!")
    try checkCleanup()
    await #expect(throws: DictationError.self) {
        try await helper.transcribe(Data("invalid".utf8), model: dir)
    }
    try checkCleanup()
}

@Test func localMeetingAcceptsSilentWavWithoutChangingDictation() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: dir) }
    let script = dir.appending(path: "helper")
    let source = #"""
        #!/bin/sh
        case "$2" in
            *.wav) echo '""' ;;
            *.m4a) echo '"dictation"' ;;
            *) exit 1 ;;
        esac
        """#
    try source.write(to: script, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    let helper = LocalSpeech(executable: script)
    let wav = MeetingAudio.wav(Data(count: 48000))
    #expect(try await helper.transcribe(wav, model: dir, meeting: true).isEmpty)
    #expect(try await helper.transcribe(Data(), model: dir) == "dictation")
}

@Test func localHelperHandlesConcurrentExits() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: dir) }
    let script = dir.appending(path: "helper")
    try "#!/bin/sh\ncat \"$2\"\n".write(to: script, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    let helper = LocalSpeech(executable: script)
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<8 {
            group.addTask {
                let input = try JSONEncoder().encode(String(index))
                let result = try await helper.transcribe(input, model: dir)
                #expect(result == String(index))
            }
        }
        try await group.waitForAll()
    }
}
