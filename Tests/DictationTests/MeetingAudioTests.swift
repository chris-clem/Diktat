import AVFoundation
import Testing

@testable import Dictation

@Test func meetingChunksKeepTrackAndTime() throws {
    var track = MeetingAudio("remote")
    let audio = Data(repeating: 14, count: MeetingAudio.rate)
    var chunks: [(Int, String, Data)] = []
    func save(_ time: Int, _ source: String, _ wav: Data) { chunks.append((time, source, wav)) }
    track.input.append(Data(count: MeetingAudio.rate * 6))
    _ = try track.flush(at: 6, force: false, save: save)
    track.input.append(audio)
    _ = try track.flush(at: 7, force: false, save: save)
    #expect(chunks.isEmpty)
    track.input.append(Data(count: MeetingAudio.rate))
    _ = try track.flush(at: 8, force: false, save: save)
    try #require(chunks.count == 1)
    #expect(chunks[0].0 == 6)
    #expect(chunks[0].1 == "remote")
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try chunks[0].2.write(to: url)
    let file = try AVAudioFile(forReading: url)
    #expect(file.length == 8 * 24000)
    #expect(file.fileFormat.sampleRate == 24000)
    #expect(file.fileFormat.channelCount == 1)
    track.input.append(audio)
    _ = try track.flush(at: 9, force: true, save: save)
    #expect(chunks.last?.0 == 8)
}

@Test func meetingWriteFailureRetainsAudio() throws {
    var track = MeetingAudio("local")
    let input = Data(repeating: 5, count: MeetingAudio.rate * 24)
    track.input.append(input)
    do {
        _ = try track.flush(at: 24, force: false) { _, _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        Issue.record("Expected failure")
    } catch {}
    let saved = try track.flush(at: 24, force: true) { _, _, data in
        #expect(data.dropFirst(44) == input)
    }
    #expect(saved)
}

@Test func meetingUploadSupportsSilenceAndWAV() throws {
    let client = Transcriber(format: .meeting)
    let request = try client.makeRequest(
        audio: MeetingAudio.wav(Data(count: 4800)), key: "fake")
    let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
    #expect(!body.contains("keywords[]"))
    #expect(body.contains("meeting.wav"))
    #expect(body.contains("Content-Type: audio/wav"))
    #expect(body.contains("gpt-transcribe"))
    #expect(try client.transcript(from: Data(#"{"text":""}"#.utf8), status: 200) == "")
}

@MainActor
private func waitForExport(_ meeting: Meeting) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(2)
    while meeting.phase == .finishing && clock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Test @MainActor func chunksSavedDuringUploadDrainInOrderWithoutRescanning() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = MeetingStore(folder: root)
    let dir = try store.create(title: "Test", source: "Browser", date: Date(), mode: .openAI)
    let unrelated = dir.appending(path: "notes.wav")
    let audio = MeetingAudio.wav(Data([1, 0]))
    try store.saveAudio(in: dir, index: 4, track: "local", data: audio)
    var received = [UInt8]()
    weak var recorder: Meeting?
    let meeting = Meeting(folder: root) { data, _ in
        let sample = data[44]
        received.append(sample)
        if sample == 1 {
            // A directory scan would reject this unrelated filename before the next request.
            try Data().write(to: unrelated)
            let active = try #require(recorder)
            try active.saveAudio(index: 1, track: "remote", data: MeetingAudio.wav(Data([2, 0])))
            try active.saveAudio(index: 8, track: "local", data: MeetingAudio.wav(Data([3, 0])))
            await Task.yield()
            #expect(received == [1])
        } else if sample == 2 {
            try FileManager.default.removeItem(at: unrelated)
        } else {
            #expect(recorder?.lines.map(\.index) == [1, 4])
        }
        return "Turn \(sample)"
    }
    recorder = meeting
    meeting.refreshFiles()
    meeting.recover(try #require(meeting.unfinished.first), engine: .openAI(key: "fake"))
    try await waitForExport(meeting)
    #expect(received == [1, 2, 3])
    #expect(meeting.phase == .idle)
    let output = try #require(meeting.result)
    let text = try String(contentsOf: output, encoding: .utf8)
    #expect(text.contains("[00:00:01] Online**\n\nTurn 2"))
    #expect(text.contains("[00:00:08] Local**\n\nTurn 3"))
}

@Test(arguments: DictationMode.allCases)
@MainActor func interruptedMeetingRecoversOnlyMissingAudio(mode: DictationMode) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var received = [UInt8]()
    let folder = root.appending(path: "exports")
    let localRoot = root.appending(path: "private")
    let cloud = MeetingEngine.openAI(key: "fake")
    let local = MeetingEngine.local(folder: root)
    let engine = mode.usesCloud ? cloud : local
    let wrong = mode.usesCloud ? local : cloud
    let meeting = Meeting(folder: folder, localRoot: localRoot) { data, selected in
        #expect(selected.mode == mode)
        let sample = data[44]
        received.append(sample)
        if (2...3).contains(received.count) { throw URLError(.notConnectedToInternet) }
        return sample == 1 ? "Presentation" : "Reply"
    }
    let dir = try meeting.store.create(title: "Test", source: "Browser", date: Date(), mode: mode)
    for (time, track, value) in [(0, "local", UInt8(1)), (10, "remote", UInt8(2))] {
        try meeting.store.saveAudio(
            in: dir, index: time, track: track,
            data: MeetingAudio.wav(Data(repeating: value, count: 48000)))
    }
    meeting.refreshFiles()
    let url = try #require(meeting.unfinished.first)
    meeting.recover(url, engine: wrong)
    #expect(meeting.phase == .idle)
    #expect(!meeting.problem.isEmpty)
    #expect(received.isEmpty)
    meeting.recover(url, engine: engine)
    try await waitForExport(meeting)
    try #require(meeting.phase == .failed)
    #expect(meeting.lines.map(\.text) == ["Presentation"])
    #expect(meeting.lines.first?.track == "local")
    #expect(try meeting.store.pending(in: dir).count == 1)
    meeting.retry(engine: wrong)
    #expect(meeting.phase == .failed)
    #expect(received == [1, 2])
    if !mode.usesCloud {
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
    meeting.retry(engine: engine)
    try await waitForExport(meeting)
    try #require(meeting.phase == .failed)
    #expect(try meeting.store.pending(in: dir).map(\.track) == ["remote"])
    #expect(meeting.lines.map(\.text) == ["Presentation"])
    meeting.retry(engine: engine)
    try await waitForExport(meeting)
    #expect(meeting.phase == .idle)
    #expect(meeting.lines.isEmpty)
    #expect(received == [1, 2, 2, 2])
    let output = try #require(meeting.result)
    #expect(output.deletingLastPathComponent().path == folder.path)
    let markdown = try String(contentsOf: output, encoding: .utf8)
    #expect(markdown.contains("Local**\n\nPresentation"))
    #expect(markdown.contains("Online**\n\nReply"))
    #expect(meeting.unfinished.isEmpty)
}

@Test func silentOnlineTrackIsDifferentFromMissingAudio() throws {
    var track = MeetingAudio("remote")
    #expect(track.lastPacket == 0)
    track.input.append(Data(count: MeetingAudio.rate * 16))
    _ = try track.flush(at: 16, force: false) { _, _, _ in Issue.record("Silent upload") }
    #expect(track.lastPacket == 16)
    track.input.append(Data(repeating: 3, count: MeetingAudio.rate))
    _ = try track.flush(at: 17, force: false) { _, _, _ in }
    #expect(track.lastPacket == 17)
}

@Test func silentOnlinePacketsPromptOnceUntilSignalOrResume() throws {
    var track = MeetingAudio("remote")
    for second in 1...60 {
        track.input.append(Data(count: MeetingAudio.rate))
        _ = try track.flush(at: Double(second), force: false) { _, _, _ in Issue.record("Silent upload") }
        #expect(track.meter.level == 0)
        #expect(track.meter.needsCheck(after: Double(second)) == (second == 60))
    }
    #expect(track.lastPacket == 60)
    track.input.append(Data(repeating: 3, count: MeetingAudio.rate))
    _ = try track.flush(at: 61, force: false) { _, _, _ in }
    #expect(track.meter.level > 0)
    #expect(!track.meter.needsCheck(after: 61))
    track.input.append(Data(count: MeetingAudio.rate))
    _ = try track.flush(at: 62, force: true) { _, _, _ in }
    #expect(track.meter.level == 0)
    #expect(!track.meter.needsCheck(after: 125))

    track.resetMeter()
    #expect(!track.meter.needsCheck(after: 0))
    #expect(track.meter.needsCheck(after: 60))
}

@Test func localPeaksDoNotHideOnlineSilence() throws {
    var local = MeetingAudio("local")
    var remote = MeetingAudio("remote")
    local.input.append(Data([0, 0x80]))  // Int16.min
    remote.input.append(Data([1, 0]))
    _ = try local.flush(at: 60, force: false) { _, _, _ in }
    _ = try remote.flush(at: 60, force: false) { _, _, _ in }
    #expect(local.meter.level == 1)
    #expect(remote.meter.level == 0)
    #expect(remote.meter.needsCheck(after: 60))
}

@Test func initialToneDoesNotHideLaterSilence() throws {
    var track = MeetingAudio("remote")
    track.input.append(Data([0, 0x40]))
    _ = try track.flush(at: 31, force: false) { _, _, _ in }
    #expect(!track.meter.silentSinceStart)
    #expect(!track.meter.needsCheck(after: 210))
    #expect(track.meter.needsCheck(after: 211))
    track.resetMeter()
    #expect(track.meter.silentSinceStart)
    #expect(!track.meter.needsCheck(after: 215, since: 211))
    track.input.append(Data([1, 0]))
    _ = try track.flush(at: 217, force: false) { _, _, _ in }
    #expect(track.meter.silentSinceStart)
    #expect(track.meter.needsCheck(after: 271, since: 211))
}

@Test func replacementTapDropsOverlapBeforeHandoff() {
    let input = MeetingBuffer()
    let gate = TapGate(input: input)
    input.append(Data([1, 2]))
    gate.receive(Data([1, 2]))
    gate.activate()
    gate.receive(Data([3, 4]))
    #expect(input.take().0 == Data([1, 2, 3, 4]))
}
