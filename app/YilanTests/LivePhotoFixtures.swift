import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// 测试运行时现造的一对实况照片（v0.7 C13，技术方案第四部分 7.5「测试里现造的成对实况」）。
/// 不新增素材：照片用仓库里公开授权的 `IMG_2031.heic`、视频用 `IMG_2036.mov`（见 Fixtures/CREDITS.md），
/// 复制到临时目录后按系统认得的方式写入同一个实况标记：
/// - 照片：MakerApple 字典的键 17（content identifier），图像数据原样带过去（`CGImageDestinationAddImageFromSource`）；
/// - 视频：直通复制前 `seconds` 秒的画面和声音（不重新编码），容器元数据 `com.apple.quicktime.content.identifier`，
///   另加一条定时元数据轨 `com.apple.quicktime.still-image-time`（静态图在视频里的那一刻），和 iPhone 拍的一样。
/// 系统认不认用 `PHLivePhoto.request(withResourceFileURLs:…)` 检查（只读这两个文件，不碰「照片」图库）
enum LivePhotoFixtures {
    struct Pair {
        let photo: URL
        let video: URL
        let id: String
    }

    /// 在 folder 里造 `name.HEIC` + `name.MOV`。videoID 不给时和照片同一个标记；给 nil 以外的别的值就是「碰巧同名」
    static func make(in folder: URL, name: String = "IMG_9001", id: String = UUID().uuidString,
                     videoID: String? = nil, seconds: Double = 1.5, stillAt: Double? = nil) async throws -> Pair {
        let photo = folder.appendingPathComponent("\(name).HEIC")
        let video = folder.appendingPathComponent("\(name).MOV")
        try writePhoto(from: MetaFixtures.sample.appendingPathComponent("IMG_2031.heic"), to: photo, id: id)
        try await writeVideo(from: MetaFixtures.sample.appendingPathComponent("IMG_2036.mov"), to: video,
                             id: videoID ?? id, seconds: seconds, stillAt: stillAt ?? seconds / 2)
        return Pair(photo: photo, video: video, id: id)
    }

    /// 照片：原图数据不动，只在属性里加 MakerApple 键 17
    static func writePhoto(from source: URL, to url: URL, id: String) throws {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileReadUnknown) }
        let props: [CFString: Any] = [kCGImagePropertyMakerAppleDictionary: ["17": id]]
        CGImageDestinationAddImageFromSource(dest, src, CGImageSourceGetPrimaryImageIndex(src), props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// 视频：直通复制前 seconds 秒（画面 + 声音），写容器的实况标记和静态图时间
    static func writeVideo(from source: URL, to url: URL, id: String, seconds: Double, stillAt: Double) async throws {
        try? FileManager.default.removeItem(at: url)
        let asset = AVURLAsset(url: source)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var pairs: [(AVAssetReaderTrackOutput, AVAssetWriterInput)] = []
        for type in [AVMediaType.video, .audio] {
            guard let track = try await asset.loadTracks(withMediaType: type).first else { continue }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            let input = AVAssetWriterInput(mediaType: type, outputSettings: nil,
                                           sourceFormatHint: try await track.load(.formatDescriptions).first)
            if type == .video { input.transform = try await track.load(.preferredTransform) }
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            pairs.append((output, input))
        }
        let content = AVMutableMetadataItem()
        content.keySpace = .quickTimeMetadata
        content.key = "com.apple.quicktime.content.identifier" as NSString
        content.value = id as NSString
        content.dataType = "com.apple.metadata.datatype.UTF-8"
        writer.metadata = [content]

        // 静态图时间：一条定时元数据轨，值是 int8 的 0（iPhone 的写法）
        let spec: [String: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: "com.apple.metadata.datatype.int8",
        ]
        var description: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
                                                                    metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &description)
        let metaInput = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: description)
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metaInput)
        writer.add(metaInput)

        guard writer.startWriting(), reader.startReading() else { throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let still = AVMutableMetadataItem()
        still.keySpace = AVMetadataKeySpace(rawValue: "mdta")
        still.key = "com.apple.quicktime.still-image-time" as NSString
        still.value = 0 as NSNumber
        still.dataType = "com.apple.metadata.datatype.int8"
        let at = CMTime(seconds: stillAt, preferredTimescale: 600)
        adaptor.append(AVTimedMetadataGroup(items: [still], timeRange: CMTimeRange(start: at, duration: CMTime(value: 1, timescale: 600))))
        metaInput.markAsFinished()
        // 画面、声音交替喂：一条轨等着时去喂另一条，免得写入器为了交错等不到数据
        var open = pairs
        while !open.isEmpty {
            var progressed = false
            for (i, (output, input)) in open.enumerated().reversed() where input.isReadyForMoreMediaData {
                if let buffer = output.copyNextSampleBuffer() {
                    input.append(buffer)
                    progressed = true
                } else {
                    input.markAsFinished()
                    open.remove(at: i)
                    progressed = true
                }
            }
            if !progressed { try await Task.sleep(for: .milliseconds(2)) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// 系统认不认这一对是实况照片：PHLivePhoto 从这两个文件拼得出最终结果（不是降级的占位）就算认得
    @MainActor
    static func systemAccepts(_ photo: URL, _ video: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            let once = Once()
            PHLivePhoto.request(withResourceFileURLs: [photo, video], placeholderImage: nil, targetSize: .zero,
                                contentMode: .aspectFit) { live, info in
                let degraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
                guard !degraded, once.claim() else { return }
                continuation.resume(returning: live != nil)
            }
        }
    }

    /// 只放行第一次（结果回调可能来不止一次）
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}
