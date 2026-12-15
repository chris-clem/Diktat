import AVFoundation
import CoreAudio

@MainActor
final class MeetingMic {
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var sink: MeetingMicSink?

    func start(
        receive: @escaping @Sendable (Data) -> Void,
        interrupted: @escaping @Sendable () -> Void
    ) throws {
        guard engine == nil else { throw DictationError("The meeting microphone is already in use.") }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw DictationError("Allow Diktat to use your microphone.")
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        guard input.inputFormat(forBus: 0).sampleRate > 0 else {
            throw DictationError("No microphone available.")
        }
        if !Self.headphoneOutput() {
            try input.setVoiceProcessingEnabled(true)
            input.isVoiceProcessingAGCEnabled = false
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(
                enableAdvancedDucking: false, duckingLevel: .min)
        }
        let sink = try MeetingMicSink(
            format: input.outputFormat(forBus: 0), receive: receive, interrupted: interrupted)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil, block: sink.tap)
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        self.sink = sink
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { _ in sink.interrupt() }
        if !engine.isRunning { sink.interrupt() }
    }

    func stop() {
        guard let engine else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        sink?.finish()
        sink = nil
        self.engine = nil
    }

    // Avoid voice-processing side effects on Bluetooth and wired headphone routes.
    private static func headphoneOutput() -> Bool {
        func property(
            _ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
            _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
        ) -> UInt32? {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
            return value
        }

        guard
            let device = property(
                AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
        else { return false }
        let transport = property(device, kAudioDevicePropertyTransportType)
        if transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
        {
            return true
        }
        guard let stream = property(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        else { return false }
        return property(stream, kAudioStreamPropertyTerminalType) == kAudioStreamTerminalTypeHeadphones
    }
}

/// Callbacks only enqueue data or an interruption. Neither may synchronously stop the engine.
final class MeetingMicSink: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: MeetingPCMConverter
    private let receive: @Sendable (Data) -> Void
    private let interrupted: @Sendable () -> Void
    private var ended = false

    init(
        format: AVAudioFormat, receive: @escaping @Sendable (Data) -> Void,
        interrupted: @escaping @Sendable () -> Void
    ) throws {
        converter = try MeetingPCMConverter(format: format)
        self.receive = receive
        self.interrupted = interrupted
    }

    var tap: AVAudioNodeTapBlock {
        { [self] buffer, _ in append(buffer) }
    }

    func interrupt() {
        lock.withLock {
            guard !ended else { return }
            ended = true
            interrupted()
        }
    }

    func finish() { append(nil) }

    func append(_ buffer: AVAudioPCMBuffer?) {
        lock.withLock {
            guard !ended else { return }
            do {
                let bytes = try converter.convert(buffer)
                if !bytes.isEmpty { receive(bytes) }
                if buffer == nil { ended = true }
            } catch {
                ended = true
                interrupted()
            }
        }
    }
}
