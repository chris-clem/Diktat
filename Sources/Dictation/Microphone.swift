import AVFoundation
import CoreAudio

enum Microphone {
    static let preferenceKey = "dictationMicrophone"
    static let builtIn = "builtIn"
    static let system = "system"

    struct Option: Identifiable {
        let id: String
        let name: String
        let deviceID: String?
    }

    private static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices.filter { $0.isConnected && $0.hasMediaType(.audio) }
    }

    static func options() -> [Option] {
        let inputs = devices()
        let internalMic = inputs.first {
            UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeBuiltIn
        }
        let external = inputs.filter { $0.uniqueID != internalMic?.uniqueID }
        return choices(
            builtInName: internalMic?.localizedName, builtInID: internalMic?.uniqueID,
            systemID: AVCaptureDevice.default(for: .audio)?.uniqueID,
            other: external.map { ($0.uniqueID, $0.localizedName) })
    }

    static func choices(
        builtInName: String?, builtInID: String?, systemID: String?, other: [(String, String)]
    ) -> [Option] {
        [
            Option(
                id: builtIn, name: builtInName ?? "Built-in unavailable (using system default)",
                deviceID: builtInID ?? systemID),
            Option(id: system, name: "System default", deviceID: systemID),
        ] + other.map { Option(id: "device:" + $0.0, name: $0.1, deviceID: $0.0) }
    }

    // Keep the preferred device ID so reconnecting restores it on the next dictation.
    static func resolvedOption(_ preference: String?, options: [Option]) -> Option? {
        let id = preference ?? builtIn
        if let match = options.first(where: { $0.id == id }) { return match }
        guard id.hasPrefix("device:"),
            let fallback = options.first(where: { $0.id == builtIn }),
            let deviceID = fallback.deviceID
        else { return nil }
        return Option(id: id, name: "\(fallback.name) (fallback)", deviceID: deviceID)
    }

    static func selectedID(_ preference: String?, options: [Option]) throws -> String {
        guard let id = resolvedOption(preference, options: options)?.deviceID else {
            throw DictationError(
                "The selected microphone is unavailable. Reconnect it or choose another one.")
        }
        return id
    }

    static func selected() throws -> AVCaptureDevice {
        let id = try selectedID(UserDefaults.standard.string(forKey: preferenceKey), options: options())
        guard let device = AVCaptureDevice(uniqueID: id), device.isConnected, device.hasMediaType(.audio)
        else { throw DictationError("Microphone disconnected.") }
        return device
    }
}
