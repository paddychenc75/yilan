import CoreImage
import Foundation
import ImageIO

/// 整数像素尺寸
struct PixelSize: Equatable, Hashable, Sendable {
    var width: Int
    var height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    init(_ size: CGSize) {
        width = max(1, Int(size.width.rounded()))
        height = max(1, Int(size.height.rounded()))
    }

}

/// 导出失败的原因（spec C6-11）
enum ExportError: Error, Equatable {
    case notWritable(folder: String)
    case diskFull
    case vanished
    case other(String)

    var message: String {
        switch self {
        case .notWritable(let folder): String(localized: "“\(folder)”文件夹不允许写入。", comment: "导出失败的原因；%@ 是文件夹名")
        case .diskFull: String(localized: "磁盘空间不足。")
        case .vanished: String(localized: "原图已被移走或改名。")
        case .other(let reason): reason
        }
    }

    static func from(_ error: Error, folder: URL) -> ExportError {
        if let e = error as? ExportError { return e }
        switch SafeReplace.map(error) {
        case .notWritable: return .notWritable(folder: FolderDisplayName.name(of: folder))
        case .diskFull: return .diskFull
        case .vanished: return .vanished
        case .other(let reason), .unsupported(let reason): return .other(reason)
        }
    }
}

/// 把一张图写成 JPEG（RAW「导出为 JPEG」用，spec C6）。只写调用方给的位置，不碰原文件。
/// 全部是同步函数，必须在后台线程调用
enum JPEGExporter {
    /// 压缩质量（PRD：高质量）；存视频画面、设桌面壁纸也用它
    static let quality = 0.92
    static let typeIdentifier = "public.jpeg"
    static let pathExtension = "jpg"

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// 完整解码并按文件记录的方向转正。size 是转正后的标称尺寸；实际解出来的可能差几个像素（RAW），按比例补齐
    static func render(_ url: URL, size: PixelSize) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let raw = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw ExportError.other(String(localized: "无法读取原图。")) }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let o = UInt32(props[kCGImagePropertyOrientation] as? Int ?? 1)
        var ci = CIImage(cgImage: raw).oriented(CGImagePropertyOrientation(rawValue: o) ?? .up)
        ci = ci.transformed(by: CGAffineTransform(translationX: -ci.extent.minX, y: -ci.extent.minY))
        let kx = CGFloat(size.width) / ci.extent.width, ky = CGFloat(size.height) / ci.extent.height
        if abs(kx - 1) > 0.000_1 || abs(ky - 1) > 0.000_1 {
            let filter = CIFilter(name: "CILanczosScaleTransform")
            filter?.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(ky, forKey: kCIInputScaleKey)
            filter?.setValue(kx / ky, forKey: kCIInputAspectRatioKey)
            guard let scaled = filter?.outputImage else { throw ExportError.other(String(localized: "无法生成图片。")) }
            ci = scaled
        }
        let space = raw.colorSpace?.model == .rgb ? raw.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        let out = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        guard let image = ciContext.createCGImage(ci, from: out, format: raw.bitsPerComponent > 8 ? .RGBA16 : .RGBA8, colorSpace: space) else {
            throw ExportError.other(String(localized: "无法生成图片。"))
        }
        return image
    }

    /// 编码写出：沿用原图的拍摄信息（Exif、GPS、TIFF、IPTC），方向改成 1，Exif 像素尺寸改成新值。
    /// 不复制 XMP（里面可能有其他软件的裁切、调色参数，放到新图上会错，技术方案 13.3）
    static func encode(_ image: CGImage, from source: URL, to dest: URL) throws {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ExportError.other(String(localized: "无法写入这个格式。")) }
        let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] ?? [:]
        try encode(image, properties: p, to: dest)
    }

    /// 同上，拍摄信息由调用方给（相机预览图导出时，系统读不了 RAW 的信息就用内嵌 JPEG 自己带的，spec C6-05）。
    /// 先编码到内存再写文件：磁盘满、没有写权限时得到系统的错误码，能说清原因（spec C6-11）
    static func encode(_ image: CGImage, properties: [String: Any], to dest: URL) throws {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, typeIdentifier as CFString, 1, nil)
        else { throw ExportError.other(String(localized: "无法写入这个格式。")) }
        var p = properties
        for key in ["PixelWidth", "PixelHeight", "Depth", "HasAlpha", "ColorModel", "ProfileName", "IsFloat", "IsIndexed",
                    "{DNG}", "{CIFF}", "{Raw}", "{HEICS}", "{GIF}", "{PNG}", "{ExifAux}", "{8BIM}", "{MakerFujiFilm}"] {
            p[key] = nil
        }
        // 去掉相机厂商私有数据（spec C6-04）
        for key in p.keys where key.hasPrefix("{Maker") { p[key] = nil }
        p[kCGImagePropertyOrientation as String] = 1
        if var tiff = p[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            tiff[kCGImagePropertyTIFFCompression as String] = nil
            tiff[kCGImagePropertyTIFFPhotometricInterpretation as String] = nil
            p[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var exif = p[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = image.width
            exif[kCGImagePropertyExifPixelYDimension as String] = image.height
            p[kCGImagePropertyExifDictionary as String] = exif
        }
        p[kCGImageDestinationLossyCompressionQuality as String] = quality
        // JPEG 没有透明通道：去掉渲染时加上的 alpha
        let final = opaque(image) ?? image
        CGImageDestinationAddImage(out, final, p as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw ExportError.other(String(localized: "无法写入这个格式。")) }
        try (data as Data).write(to: dest)
    }

    /// 去掉 alpha 通道的副本
    private static func opaque(_ image: CGImage) -> CGImage? {
        let deep = image.bitsPerComponent > 8
        guard let space = image.colorSpace,
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: deep ? 16 : 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                                      | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0))
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// 文件按方向转正后的像素尺寸
    static func orientedSize(_ url: URL) -> PixelSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let o = p[kCGImagePropertyOrientation] as? Int ?? 1
        return o >= 5 ? PixelSize(width: h, height: w) : PixelSize(width: w, height: h)
    }
}
