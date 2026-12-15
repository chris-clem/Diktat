import AVFoundation
import AppKit
import CoreAudio

/// Captures only the chosen application's output, including its browser helpers.
/// A process tap cannot distinguish individual tabs inside that application.
@MainActor
final class MeetingTap {
    private var session: TapSession?
    private var source: TapSource?
    var hasActiveOutput: Bool {
        guard let source, let ids = try? source.processes() else { return false }
        return ids.contains { id in
            var running: UInt32 = 0
            return tapRead(id, kAudioProcessPropertyIsRunningOutput, &running) == noErr && running != 0
        }
    }
    private var monitor: Task<Void, Never>?

    func start(
        pid: pid_t, receive: @escaping @Sendable (Data) -> Void,
        interrupted: @escaping @Sendable () -> Void
    ) throws {
        guard #available(macOS 14.2, *) else {
            throw DictationError("Meeting audio requires macOS 14.2 or later.")
        }
        guard session == nil, pid > 0, pid != getpid(),
            let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated
        else { throw DictationError("Choose a running meeting app.") }

        let source = TapSource(pid: pid, bundle: app.bundleURL, identifier: app.bundleIdentifier)
        let active = TapSession()
        do {
            try active.start(source: source, receive: receive)
        } catch {
            active.stop()
            throw error
        }
        self.source = source
        session = active
        monitor = Task { [weak self, weak active] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let active, self?.session === active else { return }
                do {
                    if !app.isTerminated, try active.refresh(source: source) { continue }
                } catch {}
                interrupted()
                return
            }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        session?.stop()
        session = nil
        source = nil
    }

    deinit { monitor?.cancel() }
}

struct TapSource: Sendable {
    let pid: pid_t
    let bundle: URL?
    let identifier: String?

    func includes(_ candidate: pid_t, executable: String?, audioBundle: String?) -> Bool {
        guard candidate > 0 else { return false }
        if candidate == pid { return true }
        // Chromium renders audio in a separately bundled helper inside the app.
        if let bundle, let executable, executable.hasPrefix(bundle.path + "/Contents/") { return true }
        // Some out-of-process services are attributed to the responsible app by Core Audio.
        return identifier != nil && identifier == audioBundle
    }

    func processes() throws -> [AudioObjectID] {
        try Self.processIDs().filter { id in
            guard let process = Self.process(id) else { return false }
            return includes(process.pid, executable: process.executable, audioBundle: process.bundle)
        }.sorted()
    }

    // One Core Audio snapshot per poll, regardless of how many browsers are open.
    static func microphoneUsers(among sources: [TapSource]) async -> Set<pid_t> {
        guard let ids = try? processIDs() else { return [] }
        var active = Set<pid_t>()
        for id in ids {
            var running: UInt32 = 0
            guard tapRead(id, kAudioProcessPropertyIsRunningInput, &running) == noErr, running != 0 else {
                continue
            }
            guard let process = process(id) else { continue }
            for source in sources
            where source.includes(process.pid, executable: process.executable, audioBundle: process.bundle) {
                active.insert(source.pid)
            }
        }
        return active
    }

    private static func processIDs() throws -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = tapAddress(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        try tapCheck(AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size))
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard !ids.isEmpty else { return [] }
        try tapCheck(AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids))
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride).filter { $0 != 0 }
    }

    private static func process(_ id: AudioObjectID) -> (pid: pid_t, executable: String?, bundle: String?)? {
        var candidate: pid_t = -1
        guard tapRead(id, kAudioProcessPropertyPID, &candidate) == noErr, candidate > 0 else {
            return nil
        }
        var path = [CChar](repeating: 0, count: 4096)
        let executable =
            proc_pidpath(candidate, &path, UInt32(path.count)) > 0
            ? String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
        var value: Unmanaged<CFString>?
        let status = tapRead(id, kAudioProcessPropertyBundleID, &value)
        let audioBundle = status == noErr ? value?.takeRetainedValue() as String? : nil
        return (candidate, executable, audioBundle)
    }
}

private func tapAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
}

private func tapRead<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T)
    -> OSStatus
{
    var address = tapAddress(selector)
    var size = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutableBytes(of: &value) { storage in
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, storage.baseAddress!)
    }
}

private func tapCheck(_ status: OSStatus) throws {
    guard status == noErr else {
        throw DictationError(
            "App audio unavailable (\(status)). Check system audio permission.")
    }
}

private final class TapSession {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var io: AudioDeviceIOProcID?
    private var description: CATapDescription?
    private var packets: TapPackets?
    private var format = AudioStreamBasicDescription()

    @available(macOS 14.2, *)
    func start(source: TapSource, receive: @escaping @Sendable (Data) -> Void) throws {
        let processes = try source.processes()
        guard !processes.isEmpty else {
            throw DictationError("No audio from the selected app. Join the meeting first.")
        }
        let spec = CATapDescription(monoMixdownOfProcesses: processes)
        spec.name = "Diktat – Meeting"
        spec.isPrivate = true
        spec.muteBehavior = .unmuted
        description = spec
        try tapCheck(AudioHardwareCreateProcessTap(spec, &tap))
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: spec.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: spec.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
                    as [String: Any]
            ],
        ]
        try tapCheck(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device))
        try tapCheck(tapRead(tap, kAudioTapPropertyFormat, &format))
        guard format.mFormatID == kAudioFormatLinearPCM, format.mChannelsPerFrame == 1,
            format.mSampleRate > 0, format.mBytesPerFrame > 0,
            let input = AVAudioFormat(streamDescription: &format)
        else { throw DictationError("The meeting app’s audio format is unsupported.") }
        let sink = try TapPackets(input: input, receive: receive)
        packets = sink
        try tapCheck(
            AudioDeviceCreateIOProcIDWithBlock(&io, device, nil) { _, buffers, _, _, _ in
                sink.enqueue(buffers)
            })
        try tapCheck(AudioDeviceStart(device, io))
    }

    @available(macOS 14.2, *)
    func refresh(source: TapSource) throws -> Bool {
        guard let description, packets?.healthy == true else { return false }
        var current = AudioStreamBasicDescription()
        try tapCheck(tapRead(tap, kAudioTapPropertyFormat, &current))
        guard current.mSampleRate == format.mSampleRate, current.mFormatID == format.mFormatID,
            current.mFormatFlags == format.mFormatFlags, current.mBytesPerFrame == format.mBytesPerFrame,
            current.mChannelsPerFrame == format.mChannelsPerFrame
        else { return false }
        let ids = try source.processes()
        guard !ids.isEmpty else { return false }
        if ids != description.processes.sorted() {
            description.processes = ids
            var ref = Unmanaged.passUnretained(description)
            var address = tapAddress(kAudioTapPropertyDescription)
            try tapCheck(
                AudioObjectSetPropertyData(
                    tap, &address, 0, nil,
                    UInt32(MemoryLayout.size(ofValue: ref)), &ref))
        }
        return true
    }

    func stop() {
        if let io {
            AudioDeviceStop(device, io)
            AudioDeviceDestroyIOProcID(device, io)
            self.io = nil
        }
        packets?.finish()
        packets = nil
        if device != 0 {
            AudioHardwareDestroyAggregateDevice(device)
            device = 0
        }
        if #available(macOS 14.2, *), tap != 0 {
            AudioHardwareDestroyProcessTap(tap)
            tap = 0
        }
        description = nil
    }

    deinit { stop() }
}

/// Never perform resampling or application callbacks on the Core Audio I/O thread.
final class TapPackets: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Diktat.meeting.tap", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 64)
    private let input: AVAudioFormat
    private let converter: MeetingPCMConverter
    private let receive: @Sendable (Data) -> Void
    private let lock = NSLock()
    private var failed = false
    private var lastPacket = ProcessInfo.processInfo.systemUptime

    init(input: AVAudioFormat, receive: @escaping @Sendable (Data) -> Void) throws {
        self.input = input
        self.receive = receive
        converter = try MeetingPCMConverter(format: input)
    }

    var healthy: Bool {
        lock.withLock { !failed && ProcessInfo.processInfo.systemUptime - lastPacket < 6 }
    }

    func enqueue(_ list: UnsafePointer<AudioBufferList>) {
        let buffer = list.pointee.mBuffers
        guard list.pointee.mNumberBuffers == 1, buffer.mNumberChannels == 1,
            buffer.mDataByteSize > 0, let bytes = buffer.mData
        else { return }
        guard slots.wait(timeout: .now()) == .success else {
            lock.withLock { failed = true }
            return
        }
        let packet = Data(bytes: bytes, count: Int(buffer.mDataByteSize))
        queue.async { [self] in
            defer { slots.signal() }
            let stride = Int(input.streamDescription.pointee.mBytesPerFrame)
            guard packet.count.isMultiple(of: stride),
                let pcm = AVAudioPCMBuffer(
                    pcmFormat: input, frameCapacity: AVAudioFrameCount(packet.count / stride)),
                let dst = pcm.mutableAudioBufferList.pointee.mBuffers.mData
            else {
                lock.withLock { failed = true }
                return
            }
            pcm.frameLength = pcm.frameCapacity
            packet.copyBytes(to: dst.assumingMemoryBound(to: UInt8.self), count: packet.count)
            do {
                let converted = try converter.convert(pcm)
                if !converted.isEmpty { receive(converted) }
                lock.withLock { lastPacket = ProcessInfo.processInfo.systemUptime }
            } catch { lock.withLock { failed = true } }
        }
    }

    func finish() {
        queue.sync {
            if let tail = try? converter.convert(nil), !tail.isEmpty { receive(tail) }
        }
    }
}

/// Keep the new tap muted until the old tap's converter has drained.
final class TapGate: @unchecked Sendable {
    private let input: MeetingBuffer
    private let lock = NSLock()
    private var active = false

    init(input: MeetingBuffer) { self.input = input }
    func activate() { lock.withLock { active = true } }
    func receive(_ data: Data) {
        if lock.withLock({ active }) { input.append(data) }
    }
}
