import AVFoundation

/// One converter per stream, used serially. Pass nil once to flush the resampler at EOF.
final class MeetingPCMConverter {
    private let converter: AVAudioConverter
    private let output: AVAudioPCMBuffer

    init(format: AVAudioFormat) throws {
        guard format.channelCount > 0, format.sampleRate > 0,
            let pcm = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: pcm),
            let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 4096)
        else { throw DictationError("Unsupported meeting audio format.") }
        if format.channelCount > 2 {
            // Voice processing may expose discrete channels with no standard mono mix.
            converter.channelMap = [0]
        } else {
            converter.downmix = true
        }
        self.converter = converter
        self.output = output
    }

    func convert(_ input: AVAudioPCMBuffer?) throws -> Data {
        if let input {
            guard input.format == converter.inputFormat else {
                throw DictationError("The audio source changed format.")
            }
            if input.frameLength == 0 { return Data() }
        }
        var pending = input
        var data = Data()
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
            guard status != .error, let samples = output.int16ChannelData?[0] else {
                throw DictationError("Couldn’t convert the meeting audio.")
            }
            // AVAudioPCMFormatInt16 is native-endian, little-endian on all macOS 14+ platforms.
            let count = Int(output.frameLength) * MemoryLayout<Int16>.size
            data.append(UnsafeRawPointer(samples).assumingMemoryBound(to: UInt8.self), count: count)
            if status != .haveData || count == 0 { return data }
        }
    }
}
