import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main struct MakeLivePhotoFixture {
    static func main() async throws {
        let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        let folder = URL(fileURLWithPath: CommandLine.arguments[2])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let identifier = UUID().uuidString
        let videoURL = folder.appendingPathComponent("live.mov")
        let photoURL = folder.appendingPathComponent("live.jpg")
        let time = CMTime(seconds: 1, preferredTimescale: 600)
        let image = try await AVAssetImageGenerator(asset: asset).image(at: time).image
        let destination = CGImageDestinationCreateWithURL(photoURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyMakerAppleDictionary: ["17": identifier]] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { fatalError("Photo encoding failed") }

        try? FileManager.default.removeItem(at: videoURL)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
        let contentID = AVMutableMetadataItem()
        contentID.identifier = .quickTimeMetadataContentIdentifier
        contentID.dataType = kCMMetadataBaseDataType_UTF8 as String
        contentID.value = identifier as NSString
        writer.metadata = [contentID]
        var streams: [(AVAssetReaderTrackOutput, AVAssetWriterInput)] = []
        for type in [AVMediaType.video, .audio] {
            let track = try await asset.loadTracks(withMediaType: type)[0]
            let format = try await track.load(.formatDescriptions)[0]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            let input = AVAssetWriterInput(mediaType: type, outputSettings: nil, sourceFormatHint: format)
            reader.add(output); writer.add(input); streams.append((output, input))
        }
        let metadataID = "mdta/com.apple.quicktime.still-image-time"
        let specification: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: metadataID,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataBaseDataType_SInt8
        ]
        var format: CMMetadataFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [specification] as CFArray, formatDescriptionOut: &format)
        guard status == noErr else { fatalError("Metadata format failed") }
        let metadataInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        writer.add(metadataInput)
        writer.startWriting(); writer.startSession(atSourceTime: .zero); reader.startReading()
        let stillTime = AVMutableMetadataItem()
        stillTime.identifier = AVMetadataIdentifier(rawValue: metadataID)
        stillTime.dataType = kCMMetadataBaseDataType_SInt8 as String
        stillTime.value = 0 as NSNumber
        adaptor.append(AVTimedMetadataGroup(items: [stillTime], timeRange: CMTimeRange(start: time, duration: CMTime(value: 1, timescale: 30))))
        metadataInput.markAsFinished()
        var finished = Set<Int>()
        while finished.count < streams.count {
            guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            for (index, stream) in streams.enumerated() where !finished.contains(index) {
                let (output, input) = stream
                guard input.isReadyForMoreMediaData else { continue }
                if let sample = output.copyNextSampleBuffer() {
                    guard input.append(sample) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                } else {
                    input.markAsFinished(); finished.insert(index)
                }
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        print("Live Photo pair: \(folder.path)")
    }
}
