import AVFoundation

enum RecordingTrimmer {
    /// Copies part of a recording to a new file. The video is not re-encoded, so it
    /// keeps its quality and finishes quickly.
    static func export(_ source: URL, range: CMTimeRange, to destination: URL) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough) else {
            throw CocoaError(.fileReadUnknown)
        }
        session.timeRange = range
        try await session.export(to: destination, as: .mp4)
    }
}
