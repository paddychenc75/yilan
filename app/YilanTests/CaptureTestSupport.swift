import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// v0.7 拍摄信息测试用的素材：在测试里现造，不入库（技术方案第三部分第 7 节）
enum CaptureFixtures {
    /// 临时目录
    static func folder() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-capture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 写一张带指定 EXIF 的小 JPEG（宽高是存进去的像素尺寸，方向另给）
    static func jpeg(at url: URL, width: Int = 40, height: Int = 30, orientation: Int? = nil,
                     make: String? = nil, model: String? = nil, original: String? = nil, subsec: String? = nil,
                     offset: String? = nil, digitized: String? = nil, lens: String? = nil,
                     focal: Double? = nil, focal35: Double? = nil) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        ctx.setFillColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        var tiff: [CFString: Any] = [:]
        if let make { tiff[kCGImagePropertyTIFFMake] = make }
        if let model { tiff[kCGImagePropertyTIFFModel] = model }
        var exif: [CFString: Any] = [:]
        if let original { exif[kCGImagePropertyExifDateTimeOriginal] = original }
        if let subsec { exif[kCGImagePropertyExifSubsecTimeOriginal] = subsec }
        if let offset { exif[kCGImagePropertyExifOffsetTimeOriginal] = offset }
        if let digitized { exif[kCGImagePropertyExifDateTimeDigitized] = digitized }
        if let lens { exif[kCGImagePropertyExifLensModel] = lens }
        if let focal { exif[kCGImagePropertyExifFocalLength] = focal }
        if let focal35 { exif[kCGImagePropertyExifFocalLenIn35mmFilm] = Int(focal35) }   // 规格里是整数，给小数 ImageIO 不写
        var props: [CFString: Any] = [kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: exif]
        if let orientation { props[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// 写一段 3 帧的小 MOV / MP4，带 QuickTime 元数据：创建时间原文、厂商、型号、实况标记。rotated：竖拍（转 90°）
    static func movie(at url: URL, creation: String? = nil, make: String? = nil, model: String? = nil,
                      contentID: String? = nil, width: Int = 64, height: Int = 48, rotated: Bool = false) async throws {
        let mp4 = url.pathExtension.lowercased() == "mp4"
        let writer = try AVAssetWriter(outputURL: url, fileType: mp4 ? .mp4 : .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        input.expectsMediaDataInRealTime = false
        if rotated { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        func item(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.dataType = kCMMetadataBaseDataType_UTF8 as String
            return m
        }
        var items: [AVMetadataItem] = []
        if let creation { items.append(item(.quickTimeMetadataCreationDate, creation)) }
        if let make { items.append(item(.quickTimeMetadataMake, make)) }
        if let model { items.append(item(.quickTimeMetadataModel, model)) }
        if let contentID { items.append(item(.quickTimeMetadataContentIdentifier, contentID)) }
        writer.metadata = items
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<3 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer
            else { throw CocoaError(.fileWriteUnknown) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
