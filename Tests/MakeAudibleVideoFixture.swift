import AVFoundation
import Foundation

@main struct MakeAudibleVideoFixture {
    static func main() async throws {
        let video = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        let audio = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[2]))
        let output = URL(fileURLWithPath: CommandLine.arguments[3])
        let videoTrack = try await video.loadTracks(withMediaType: .video)[0]
        let audioTrack = try await audio.loadTracks(withMediaType: .audio)[0]
        let duration = try await video.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)
        let composition = AVMutableComposition()
        try composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
            .insertTimeRange(range, of: videoTrack, at: .zero)
        try composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
            .insertTimeRange(range, of: audioTrack, at: .zero)
        try? FileManager.default.removeItem(at: output)
        let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)!
        try await exporter.export(to: output, as: .mov)
        let result = AVURLAsset(url: output)
        guard try await result.loadTracks(withMediaType: .audio).count == 1 else {
            fatalError("Missing audio track")
        }
        print("Audible fixture exported: \(output.path)")
    }
}
