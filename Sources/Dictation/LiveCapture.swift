import AVFoundation
import Foundation

/// A device-specific session keeps dictation independent of the system input and playback route.
/// After setup, the sessions queue owns capture control and the samples queue owns the stream.
/// Observer tokens and teardown are owned by the main actor.
final class LiveCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private static let sessions = DispatchQueue(label: "Diktat.microphone", qos: .userInitiated)
    private let samples = DispatchQueue(label: "Diktat.samples", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let stream: MicrophoneStream
    @MainActor private var observers: [NSObjectProtocol] = []

    @MainActor init(device: AVCaptureDevice, url: URL, onPCM: (@Sendable (Data) -> Void)?) throws {
        stream = MicrophoneStream(url: url, onPCM: onPCM)
        super.init()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw DictationError("Microphone unavailable.") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw DictationError("Couldn’t set up audio capture.") }
        // Keep the stream stable across hardware sample-rate changes.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: samples)
        for (name, object) in [
            (AVCaptureSession.runtimeErrorNotification, session as NSObject),
            (AVCaptureDevice.wasDisconnectedNotification, device as NSObject),
        ] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) {
                    [weak self] _ in
                    self?.samples.async { [weak self] in self?.stream.failed = true }
                })
        }
        Self.sessions.async { [weak self] in
            guard let self, self.samples.sync(execute: { !self.stream.closed }) else { return }
            self.session.startRunning()
        }
    }

    @MainActor var status: (interrupted: Bool, level: Double?) {
        samples.sync { (stream.interrupted, stream.sink?.level) }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        stream.append(sample)
    }

    @MainActor private func detach() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        Self.sessions.async { [self] in
            output.setSampleBufferDelegate(nil, queue: nil)
            session.stopRunning()
        }
    }

    @MainActor func stop() throws -> Data {
        detach()
        return try samples.sync { try stream.finish() }
    }

    @MainActor func cancel() {
        detach()
        samples.sync { stream.cancel() }
    }
}

/// Confined to the sample queue. Bluetooth can negotiate its format until the first real packet.
final class MicrophoneStream {
    private let url: URL
    private let onPCM: ((Data) -> Void)?
    private(set) var sink: LiveAudioSink?
    private(set) var closed = false
    var failed = false
    private(set) var lastPacket = ProcessInfo.processInfo.systemUptime
    var interrupted: Bool {
        failed || sink?.interrupted == true || timedOut(at: ProcessInfo.processInfo.systemUptime)
    }

    func timedOut(at now: TimeInterval) -> Bool {
        now - lastPacket > (sink == nil ? 12 : 5)
    }

    init(url: URL, onPCM: ((Data) -> Void)?) {
        self.url = url
        self.onPCM = onPCM
    }

    func append(_ sample: CMSampleBuffer) {
        guard !closed, !failed, sample.numSamples > 0 else { return }
        guard let description = sample.formatDescription,
            CMFormatDescriptionGetMediaSubType(description) == kAudioFormatLinearPCM
        else {
            failed = true
            return
        }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else {
            failed = true
            return
        }
        buffer.frameLength = buffer.frameCapacity
        guard
            CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(sample.numSamples),
                into: buffer.mutableAudioBufferList) == noErr
        else {
            failed = true
            return
        }
        lastPacket = ProcessInfo.processInfo.systemUptime
        do {
            if sink == nil { sink = try LiveAudioSink(url: url, input: format, onPCM: onPCM) }
            sink?.append(buffer)
        } catch { failed = true }
    }

    func finish() throws -> Data {
        closed = true
        guard let sink else {
            try? FileManager.default.removeItem(at: url)
            throw DictationError("No audio received. Check your microphone and try again.")
        }
        let audio = try sink.finish()
        if interrupted { throw InterruptedRecording(audio: audio) }
        return audio
    }

    func cancel() {
        closed = true
        sink?.cancel()
        try? FileManager.default.removeItem(at: url)
    }
}

struct InterruptedRecording: Error {
    let audio: Data
}

/// Owned by MicrophoneStream on the same serial sample queue.
/// The PCM handler should only enqueue bytes, never block on a network operation.
final class LiveAudioSink {
    private static var settings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
    }

    private let output: AVAudioPCMBuffer
    private let url: URL
    private let converter: AVAudioConverter
    private let onPCM: ((Data) -> Void)?
    private var file: AVAudioFile?
    private(set) var interrupted = false
    private var receivedAudio = false
    private(set) var level = 0.0

    init(url: URL, input: AVAudioFormat, onPCM: ((Data) -> Void)?) throws {
        self.url = url
        self.onPCM = onPCM
        let file = try AVAudioFile(
            forWriting: url, settings: Self.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        guard let converter = AVAudioConverter(from: input, to: file.processingFormat) else {
            throw DictationError("Unsupported microphone format.")
        }
        guard let output = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else {
            throw DictationError("Couldn’t allocate the audio buffer.")
        }
        converter.downmix = true
        self.converter = converter
        self.output = output
        self.file = file
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let file, !interrupted, buffer.frameLength > 0 else { return }
        guard buffer.format == converter.inputFormat else {
            interrupted = true
            return
        }
        do { try convert(buffer, to: file) } catch { interrupted = true }
    }

    // Supply each input buffer exactly once. A nil buffer drains delayed resampler frames.
    private func convert(_ input: AVAudioPCMBuffer?, to file: AVAudioFile) throws {
        var pending = input
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, flag in
                if let buffer = pending {
                    pending = nil
                    flag.pointee = .haveData
                    return buffer
                }
                flag.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            }
            guard status != .error else { throw DictationError("Couldn’t convert the audio.") }
            let count = Int(output.frameLength)
            if count > 0, let samples = output.int16ChannelData?[0] {
                try file.write(from: output)
                receivedAudio = true
                var squares = 0.0
                for sample in UnsafeBufferPointer(start: samples, count: count) {
                    let amplitude = Double(sample) / 32768
                    squares += amplitude * amplitude
                }
                let db = 10 * log10(max(1e-10, squares / Double(count)))
                level = min(1, max(0, (db + 55) / 50))
                onPCM?(Data(bytes: samples, count: count * MemoryLayout<Int16>.size))
            }
            if status != .haveData || count == 0 { return }
        }
    }

    func finish() throws -> Data {
        defer { cancel() }
        guard file != nil else { throw DictationError("Recording failed.") }
        if let file, !interrupted {
            do { try convert(nil, to: file) } catch { interrupted = true }
        }
        file = nil  // Finalize AAC before reading the container, including on macOS 14.
        guard receivedAudio, let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw DictationError("Couldn’t read the recording.")
        }
        return data
    }

    func cancel() {
        file = nil
        try? FileManager.default.removeItem(at: url)
    }
}
