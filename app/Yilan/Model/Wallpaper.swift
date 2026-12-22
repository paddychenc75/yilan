import AppKit
import ImageIO
import UniformTypeIdentifiers

// 设为桌面壁纸（v0.6 PRD WP，技术方案 3.4）。
// 壁纸用的是一览另存的副本：原图只读，副本放在一览自己的数据目录里，系统不引用原文件（spec WP4-01）

/// 设壁纸失败的原因（spec WP2-05）
enum WallpaperError: Error, Equatable, Sendable {
    /// 文件已经不在原处（TX-W05）
    case vanished
    /// 存副本时磁盘空间不足（TX-W06）
    case diskFull
    /// 文件读不出来、解码失败（TX-W07）
    case unreadable
    /// 其他情况：系统给的原因
    case other(String)

    /// 提示条里冒号后面的原因
    var reason: String {
        switch self {
        // 和别处的「文件已经不在原处」中文相同，英文要小写（跟在冒号后面，TX-W05），所以单独一个键
        case .vanished: String(localized: "wallpaper.reason.vanished", defaultValue: "文件已经不在原处")
        case .diskFull: String(localized: "磁盘空间不足")
        case .unreadable: String(localized: "这张图片读不出来")
        case .other(let text): text
        }
    }

    /// 把写文件、系统接口抛的错归到上面几类
    static func from(_ error: Error) -> WallpaperError {
        if let own = error as? WallpaperError { return own }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return .diskFull }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return .diskFull }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain, underlying.code == Int(ENOSPC) { return .diskFull }
        if ns.domain == NSCocoaErrorDomain, [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(ns.code) { return .vanished }
        return .other(ns.localizedDescription)
    }
}

/// 生成好的副本内容
struct WallpaperImage: Equatable, Sendable {
    let data: Data
    /// 副本的扩展名（jpg、heic、png…）
    let pathExtension: String
}

/// 生成壁纸副本（技术方案 3.4.2、spec WP5、WP6）。同步函数，必须在后台线程调用；只读原文件
enum WallpaperRenderer {
    /// 原样拷贝数据的格式（系统壁纸直接认，也认 EXIF 方向：实验 W3、W4）
    static let copyAsIs: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff"]
    /// 转了显示方向后存 JPEG 的格式（spec WP6-01），其余存 PNG
    static let rotatedAsJPEG: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif", "tif", "tiff"]

    /// item：要设的文件；quarterTurns：按 R / ⇧R 转过、没保存的显示方向（顺时针为正，WP6）；
    /// maxLongSide：解码时长边的上限（这台显示器像素长边的 2 倍，spec WP5-02）；screenPixels：这台显示器的像素尺寸（SVG 用）；
    /// cameraPreview：已经知道这张 RAW 处在相机预览图状态，直接取内嵌 JPEG
    static func render(_ item: MediaItem, quarterTurns: Int, maxLongSide: Int, screenPixels: CGSize,
                       cameraPreview: Bool) throws -> WallpaperImage {
        let url = item.url
        guard FileManager.default.fileExists(atPath: url.path) else { throw WallpaperError.vanished }
        let ext = url.pathExtension.lowercased()
        let turns = ((quarterTurns % 4) + 4) % 4

        // 1. 系统壁纸直接认的格式、没转过：读出数据原样写成副本（spec WP5-01）。
        //    不用 copyItem：它会把锁定和访达标签一起拷过去（WP4-05）。动态 PNG / HEIC 取第一帧（WP5-04）
        if turns == 0, copyAsIs.contains(ext), item.format == .standard, !isAnimated(url) {
            do { return WallpaperImage(data: try Data(contentsOf: url), pathExtension: ext) }
            catch { throw readFailure(url, error) }
        }

        // 2. 其余：解码 → 转正（按显示方向）→ 编码
        let image: CGImage
        let hasAlpha: Bool
        switch item.format {
        case .video:
            throw WallpaperError.unreadable
        case .svg:
            // 按这台显示器的像素尺寸、完整放进屏幕渲染（spec WP5-05）
            guard let svg = NSImage(contentsOf: url), svg.size.width > 0, svg.size.height > 0 else { throw WallpaperError.unreadable }
            let s = svg.size
            let fit = min(max(screenPixels.width, 1) / s.width, max(screenPixels.height, 1) / s.height)
            guard let rendered = ImageDecoder.render(svg, width: max(1, Int((s.width * fit).rounded())),
                                                     height: max(1, Int((s.height * fit).rounded()))) else { throw WallpaperError.unreadable }
            image = rendered
            hasAlpha = true
        case .raw:
            image = try rawImage(item, maxLongSide: maxLongSide, cameraPreview: cameraPreview)
            hasAlpha = false
        case .gif, .standard:
            image = try firstFrame(url, maxLongSide: maxLongSide)
            // 解出来的位图常带一个用不上的透明通道：以文件自己说的为准
            hasAlpha = sourceHasAlpha(url)
        }
        let turned = turns == 0 ? image : try rotate(image, clockwiseQuarterTurns: turns)
        // RAW 存 JPEG（WP5-02、WP5-03）；转过方向的 JPEG / HEIC / TIFF 存 JPEG（WP6-01）；其余（GIF、WebP、BMP、SVG、PNG…）存 PNG
        //（带透明的 TIFF 转过方向时也存 PNG，免得透明处变黑）
        let asJPEG = item.format == .raw || (turns != 0 && rotatedAsJPEG.contains(ext) && !hasAlpha)
        return WallpaperImage(data: try encode(turned, jpeg: asJPEG), pathExtension: asJPEG ? "jpg" : "png")
    }

    /// 文件有不止一帧（动态 PNG、HEIC 图像序列）
    static func isAnimated(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return false }
        return CGImageSourceGetCount(src) > 1
    }

    /// 文件里的图带不带透明
    static func sourceHasAlpha(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        return (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
    }

    /// 第一帧，按 EXIF 方向转正；长边不超过 maxLongSide，原图更小时不放大
    static func firstFrame(_ url: URL, maxLongSide: Int) throws -> CGImage {
        guard FileManager.default.fileExists(atPath: url.path) else { throw WallpaperError.vanished }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw WallpaperError.unreadable }
        let size = ImageDecoder.orientedPixelSize(src)
        let longSide = Int(max(size.width, size.height))
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if longSide > 0 { options[kCGImageSourceThumbnailMaxPixelSize] = min(longSide, maxLongSide) }
        else { options[kCGImageSourceThumbnailMaxPixelSize] = maxLongSide }
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { throw WallpaperError.unreadable }
        return image
    }

    /// RAW：能完整解码就用完整解码的画面，否则用相机预览图（spec WP5-02、WP5-03）；都已按方向转正
    static func rawImage(_ item: MediaItem, maxLongSide: Int, cameraPreview: Bool) throws -> CGImage {
        guard FileManager.default.fileExists(atPath: item.url.path) else { throw WallpaperError.vanished }
        if !cameraPreview, let full = try? ImageDecoder.decodeStill(item, maxPixel: maxLongSide) { return full.image }
        do { return try ImageDecoder.decodeCameraPreview(item, maxPixel: maxLongSide).image }
        catch let failure as DecodeFailure where failure.kind == .missing { throw WallpaperError.vanished }
        catch { throw WallpaperError.unreadable }
    }

    /// 顺时针转 90° 的 n 倍
    static func rotate(_ image: CGImage, clockwiseQuarterTurns n: Int) throws -> CGImage {
        let w = image.width, h = image.height
        let swap = n % 2 == 1
        let (outW, outH) = swap ? (h, w) : (w, h)
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw WallpaperError.unreadable }
        // CGContext 的原点在左下角：顺时针转 = 逆着数学方向转
        ctx.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
        ctx.rotate(by: -CGFloat(n) * .pi / 2)
        ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        guard let out = ctx.makeImage() else { throw WallpaperError.unreadable }
        return out
    }

    static func encode(_ image: CGImage, jpeg: Bool) throws -> Data {
        let data = NSMutableData()
        let type = (jpeg ? UTType.jpeg : UTType.png).identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(data, type, 1, nil) else { throw WallpaperError.unreadable }
        let props: [CFString: Any] = jpeg ? [kCGImageDestinationLossyCompressionQuality: JPEGExporter.quality] : [:]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw WallpaperError.unreadable }
        return data as Data
    }

    private static func readFailure(_ url: URL, _ error: Error) -> WallpaperError {
        FileManager.default.fileExists(atPath: url.path) ? .unreadable : .vanished
    }
}

/// 壁纸副本放在哪里、留几份（技术方案 3.4.3；PRD 第 6 节「开发前实验后的调整」①）。
/// 每次用新的文件名（同一路径系统不会刷新，实验 W1）；只留最近 8 份：别的桌面空间可能还在用以前的副本（实验 W2）
struct WallpaperStore: Sendable {
    static let keep = 8
    let directory: URL

    /// 正式位置：~/Library/Application Support/<程序标识>/Wallpapers。不放缓存目录：系统清理磁盘时可能删掉（WP4-04）
    static var standardDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.yilan.viewer", isDirectory: true)
            .appendingPathComponent("Wallpapers", isDirectory: true)
    }

    /// 存一份新的副本，返回它的位置。文件名带时间和随机串，绝不覆盖已有的
    func save(_ image: WallpaperImage, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Int64((now.timeIntervalSince1970 * 1000).rounded())
        let name = "wallpaper-\(stamp)-\(UUID().uuidString.prefix(8)).\(image.pathExtension)"
        let url = directory.appendingPathComponent(name)
        // withoutOverwriting：万一重名也不会覆盖；新文件不带任何扩展属性（没有锁定、没有标签）
        try image.data.write(to: url, options: [.withoutOverwriting])
        return url
    }

    /// 目录里的副本，按存的时间从新到旧
    func copies() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("wallpaper-") }
            .sorted { Self.stamp($0) > Self.stamp($1) || (Self.stamp($0) == Self.stamp($1) && $0 > $1) }
            .map { directory.appendingPathComponent($0) }
    }

    /// 只留最近 keep 份，更早的删除
    func prune(keep: Int = Self.keep) {
        for url in copies().dropFirst(keep) { try? FileManager.default.removeItem(at: url) }
    }

    func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    private static func stamp(_ name: String) -> Int64 {
        let parts = name.split(separator: "-")
        return parts.count > 1 ? Int64(parts[1]) ?? 0 : 0
    }
}

/// 把副本设成某台显示器的壁纸。正式用系统接口；测试进程里换成假的，绝不改真正的桌面（技术方案 3.4.5）
@MainActor
protocol DesktopImageSetting: AnyObject {
    func setImage(_ url: URL, for screen: NSScreen) throws
}

/// 系统接口：只换这台显示器当前桌面空间的壁纸，不改填充方式（spec WP3-03、WP3-04）
@MainActor
final class SystemDesktopImage: DesktopImageSetting {
    func setImage(_ url: URL, for screen: NSScreen) throws {
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
    }
}

/// 假实现：只记下调用，可以指定让它失败
@MainActor
final class FakeDesktopImage: DesktopImageSetting {
    private(set) var calls: [(url: URL, screen: String)] = []
    var failure: Error?

    func setImage(_ url: URL, for screen: NSScreen) throws {
        if let failure { throw failure }
        calls.append((url, screen.localizedName))
    }
}

/// 设壁纸用的两样东西：系统接口和副本目录
@MainActor
final class WallpaperService {
    var desktop: DesktopImageSetting
    var store: WallpaperStore

    init(desktop: DesktopImageSetting, store: WallpaperStore) {
        self.desktop = desktop
        self.store = store
    }

    /// 测试进程（测试宿主）里自动用假实现和临时目录，哪个测试忘了注入也不会真的改桌面
    static var underTests: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil || NSClassFromString("XCTestCase") != nil
    }

    static func makeDefault() -> WallpaperService {
        if underTests {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("yilan-test-wallpapers-\(UUID().uuidString)", isDirectory: true)
            return WallpaperService(desktop: FakeDesktopImage(), store: WallpaperStore(directory: dir))
        }
        return WallpaperService(desktop: SystemDesktopImage(), store: WallpaperStore(directory: WallpaperStore.standardDirectory))
    }
}
