import AVFoundation
import IOKit.audio

struct MicrophoneDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let isBuiltIn: Bool
}

enum Microphones {
    static func connected() -> [MicrophoneDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices
            .map {
                MicrophoneDevice(id: $0.uniqueID, name: $0.localizedName,
                                 isBuiltIn: $0.transportType == Int32(kIOAudioDeviceTransportTypeBuiltIn))
            }
    }

    /// Uses the chosen microphone while it is connected. Otherwise the Mac's own
    /// microphone wins over the system default, which may be a headset or a display.
    static func resolve(preferredID: String, connected: [MicrophoneDevice],
                        defaultID: String? = AVCaptureDevice.default(for: .audio)?.uniqueID) -> MicrophoneDevice? {
        connected.first { $0.id == preferredID }
            ?? connected.first { $0.isBuiltIn }
            ?? connected.first { $0.id == defaultID }
            ?? connected.first
    }
}
