import Foundation

// Each tap only appends PCM. File writes and transcription never run on an audio thread.
final class MeetingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    private var overflow = false
    func append(_ data: Data) {
        lock.withLock {
            if bytes.count + data.count <= 48_000 * 60 { bytes.append(data) } else { overflow = true }
        }
    }

    func take() -> (Data, Bool) {
        lock.withLock {
            defer {
                bytes = Data()
                overflow = false
            }
            return (bytes, overflow)
        }
    }
}

struct MeetingAudio {
    struct Meter: Equatable {
        private(set) var level = 0.0
        private var lastSignal: Double?
        private var hadLevel = false

        var silentSinceStart: Bool { !hadLevel }

        mutating func update(peak: UInt16, at seconds: Double) -> Bool {
            // Map the peak logarithmically so quiet speech is visible.
            level = max(0, 1 + 20 * log10(Double(max(peak, 1)) / 32768) / 60)
            if level > 0 { hadLevel = true }
            guard peak > 200 else { return false }
            lastSignal = seconds
            return true
        }

        func needsCheck(after seconds: Double, since start: Double = 0) -> Bool {
            if let lastSignal { return seconds - lastSignal >= 180 }
            return seconds - start >= 60
        }
    }

    static let rate = 48_000  // bytes per second, PCM16 mono at 24 kHz
    let track: String
    let input = MeetingBuffer()
    private var pcm = Data()
    private var start = 0
    private var lastSound: Int?
    private var firstSound: Int?
    private(set) var lastPacket = 0.0
    private(set) var hasGap = false
    private(set) var meter = Meter()

    init(_ track: String) { self.track = track }

    mutating func resetMeter() { meter = Meter() }

    mutating func flush(at seconds: Double, force: Bool, save: (Int, String, Data) throws -> Void) throws
        -> Bool
    {
        let (packet, overflow) = input.take()
        hasGap = overflow
        let peak = packet.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count - 1, by: 2).reduce(UInt16(0)) {
                max($0, bytes.loadUnaligned(fromByteOffset: $1, as: Int16.self).magnitude)
            }
        }
        let signal = meter.update(peak: peak, at: seconds)
        if !packet.isEmpty {
            lastPacket = seconds
            if pcm.isEmpty {
                start = max(start, Int(max(0, seconds - Double(packet.count) / Double(Self.rate))))
            }
            pcm.append(packet)
            // Cut at quiet boundaries to avoid splitting words. Preserve quiet speech.
            if signal {
                if firstSound == nil {
                    firstSound = max(start, Int(seconds - Double(packet.count) / Double(Self.rate)))
                }
                lastSound = pcm.count
            }
        }
        guard !pcm.isEmpty else { return false }
        let quietEnd = lastSound.map { pcm.count - $0 >= Self.rate / 2 } ?? false
        guard force || pcm.count >= Self.rate * 24 || (quietEnd && pcm.count >= Self.rate * 3)
        else { return false }
        let audible = lastSound != nil || pcm.contains(where: { $0 != 0 })
        if audible { try save(firstSound ?? start, track, Self.wav(pcm)) }
        start = firstSound ?? start
        firstSound = nil
        start = max(start + 1, Int(seconds))
        pcm = Data()
        lastSound = nil
        return audible
    }

    static func wav(_ pcm: Data) -> Data {
        var file = Data()
        func ascii(_ text: String) { file.append(contentsOf: text.utf8) }
        func number<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { file.append(contentsOf: $0) }
        }
        ascii("RIFF")
        number(UInt32(36 + pcm.count))
        ascii("WAVEfmt ")
        number(UInt32(16))
        number(UInt16(1))
        number(UInt16(1))
        number(UInt32(24_000))
        number(UInt32(rate))
        number(UInt16(2))
        number(UInt16(16))
        ascii("data")
        number(UInt32(pcm.count))
        file.append(pcm)
        return file
    }
}
