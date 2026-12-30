import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 缩略图磁盘缓存的文件名：由 路径 + 修改时间 + 文件大小 算出，任何一个变了就重新生成
enum ThumbnailCacheKey {
    /// 生成规则的版本号，改动缩略图尺寸或格式时加 1，旧缓存自动失效
    static let version = 2

    static func make(path: String, modificationDate: Date, fileSize: Int64) -> String {
        // 修改时间取到毫秒，避免浮点误差导致同一文件算出不同的键
        let mtime = Int64((modificationDate.timeIntervalSince1970 * 1000).rounded())
        let raw = "v\(version)|\(path)|\(mtime)|\(fileSize)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func make(for item: MediaItem) -> String {
        make(path: item.url.standardizedFileURL.path, modificationDate: item.modificationDate, fileSize: item.fileSize)
    }

    /// 大缩略图（图标视图最大两档用，spec V5-04）另存一份：文件名后面带尺寸；320 的沿用原来的名字，旧缓存不失效
    static func fileName(for item: MediaItem, maxPixel: Int) -> String {
        maxPixel == ThumbnailGenerator.maxPixel ? make(for: item) + ".jpg" : make(for: item) + "-\(maxPixel).jpg"
    }
}

/// 仅为网格留白取相邻边缘的颜色。把两条窄边各采成一行或一列，让图层插值平滑铺开。
/// 不改变 ThumbnailStore 中的原图，滚动、悬停和选择时也不跑实时模糊。
struct GridEdgeSamples {
    // 行宽按 16 字节对齐。左右两列各 12 × 16 字节，上下两行各 1 × 80 字节。
    static let reservedBytes = 2 * 12 * 16
    let leading: CGImage
    let trailing: CGImage

    init?(image: CGImage, horizontalBands: Bool) {
        let w = image.width, h = image.height
        let bandWidth = horizontalBands ? w : max(1, w / 18)
        let bandHeight = horizontalBands ? max(1, h / 18) : h
        let width = horizontalBands ? 18 : 1, height = horizontalBands ? 1 : 12
        let rowBytes = (width * 4 + 15) / 16 * 16
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.setBlendMode(.copy)
        func sample(x: Int, y: Int) -> CGImage? {
            guard let edge = image.cropping(to: CGRect(x: x, y: y, width: bandWidth, height: bandHeight)) else { return nil }
            context.draw(edge, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
        guard let first = sample(x: 0, y: 0), let last = sample(x: w - bandWidth, y: h - bandHeight) else { return nil }
        leading = first
        trailing = last
    }
}

/// 一张缩略图。原始内容不可变，只有网格的派生色带由主线程按需生成。
final class Thumbnail: @unchecked Sendable {
    let image: CGImage?
    /// 视频时长（秒）
    let duration: Double?
    /// 文件无法读取
    var failed: Bool { image == nil }
    /// 系统生成不了这张 RAW 的缩略图，用的是文件里的内嵌 JPEG（v0.6 PV1 判断②：系统基本也解不了大图，实验 P1）
    let isCameraPreview: Bool

    init(image: CGImage?, duration: Double?, isCameraPreview: Bool = false) {
        self.image = image
        self.duration = duration
        self.isCameraPreview = isCameraPreview
    }

    // 只留最近一个方向的两条小位图，随缩略图一起淘汰。上面裁出的原图切片不保留。
    @MainActor private var cachedEdges: (horizontal: Bool, samples: GridEdgeSamples)?

    @MainActor
    func gridEdges(horizontalBands: Bool) -> GridEdgeSamples? {
        if let cachedEdges, cachedEdges.horizontal == horizontalBands { return cachedEdges.samples }
        guard let image, let samples = GridEdgeSamples(image: image, horizontalBands: horizontalBands) else { return nil }
        cachedEdges = (horizontalBands, samples)
        return samples
    }
}

/// 缩略图右下角的类型角标（v0.5 设计稿 .bdg；v0.6 PV1）
enum TypeBadge: Equatable, Sendable {
    /// 灰色「RAW」
    case raw
    /// 黄色「预览」：处在相机预览图状态的 RAW
    case cameraPreview
    case gif
    /// 视频时长（秒）
    case duration(Double)
    /// 合成的一项（v0.7 PR-50）：「RAW + J」/「RAW + H」
    case rawPlus(heif: Bool)
    /// 实况照片：实况图标 +「实况」
    case live

    /// 合成的一项用哪个角标
    static func pair(of group: ItemGroup) -> TypeBadge {
        switch group.kind {
        case .rawPlusJPEG: .rawPlus(heif: PairSummary.isHEIF(group.shown))
        case .livePhoto: .live
        }
    }

    /// 画哪个角标。缩略图还没生成时先不画（spec PV1-02）。
    /// RAW 是黄色「预览」的条件：① 这次运行里大图显示过它的相机预览图（previewSeen），或 ② 它的缩略图取自内嵌 JPEG。
    /// previewSeen 只增不减，所以变黄以后这次运行期间不会变回灰色。
    /// pair：合成的一项的角标，有就直接用它，不走 RAW / 预览那一支（PR-300：不出黄色的相机预览图角标）
    static func make(for item: MediaItem, thumbnail: Thumbnail?, previewSeen: Bool, pair: TypeBadge? = nil) -> TypeBadge? {
        guard let thumbnail else { return nil }
        if let pair { return thumbnail.image == nil ? nil : pair }
        switch item.format {
        case .video: return thumbnail.duration.map { .duration($0) }
        case .raw:
            guard thumbnail.image != nil else { return nil }
            return previewSeen || thumbnail.isCameraPreview ? .cameraPreview : .raw
        case .gif: return thumbnail.image == nil ? nil : .gif
        case .standard, .svg: return nil
        }
    }
}

/// 缩略图生成和磁盘缓存。位置：~/Library/Caches/com.yilan.viewer/thumbs
enum ThumbnailGenerator {
    /// 缩略图长边像素：76 × 52 的格子在 2x 屏幕、选中放大 1.12 倍时仍然清晰
    static let maxPixel = 320
    /// 图标视图最大两档（缩略图区宽 196、232）用的大缩略图：2 倍屏上也清楚（spec V5-04）
    static let largeMaxPixel = 640

    static let directory: URL = {
        let base: URL
        if AppDefaults.isTestHost {
            // 脚本为每轮分配独立目录。直接从 Xcode 测试也不能回退到用户缓存。
            let scratch = ProcessInfo.processInfo.environment["YILAN_TEST_CACHE"]
            base = scratch.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("yilan-tests-" + UUID().uuidString)
        } else {
            base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        }
        let dir = base.appendingPathComponent("com.yilan.viewer/thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func cacheURL(for item: MediaItem, maxPixel: Int = maxPixel) -> URL {
        directory.appendingPathComponent(ThumbnailCacheKey.fileName(for: item, maxPixel: maxPixel))
    }

    /// 先读磁盘缓存，没有再生成并写入
    static func thumbnail(for item: MediaItem, maxPixel: Int = maxPixel) async -> Thumbnail {
        let url = cacheURL(for: item, maxPixel: maxPixel)
        if let cached = readCache(url) {
            touch(url)
            return cached
        }
        if Task.isCancelled { return Thumbnail(image: nil, duration: nil) }
        let made = await generate(item, maxPixel: maxPixel)
        if let image = made.image { writeCache(url, image: image, duration: made.duration, cameraPreview: made.isCameraPreview) }
        return made
    }

    static func generate(_ item: MediaItem, maxPixel: Int = maxPixel) async -> Thumbnail {
        guard item.fileSize > 0 else { return Thumbnail(image: nil, duration: nil) }
        switch item.format {
        case .video:
            return await videoThumbnail(item, maxPixel: maxPixel)
        case .svg:
            let image = try? ImageDecoder.decodeSVG(item, maxPixel: maxPixel).image
            return Thumbnail(image: image, duration: nil)
        case .standard, .raw, .gif:
            guard let source = CGImageSourceCreateWithURL(item.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) > 0 else {
                let preview = cameraPreviewThumbnail(item, maxPixel: maxPixel)
                return Thumbnail(image: preview, duration: nil, isCameraPreview: preview != nil)
            }
            // 有内嵌缩略图且足够大就直接用（RAW、相机 JPEG 都有），否则从原图缩小
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            // 内嵌缩略图太小（比如 160 × 120）时，改用完整图缩小，保证清晰。大缩略图：小于要的一半也重取（RAW 也是）
            if let i = image, max(i.width, i.height) < 200 && item.format != .raw
                || (maxPixel > Self.maxPixel && max(i.width, i.height) < maxPixel / 2) {
                var always = options
                always[kCGImageSourceCreateThumbnailFromImageAlways] = true
                image = CGImageSourceCreateThumbnailAtIndex(source, 0, always as CFDictionary) ?? i
            }
            // 系统解不了这张 RAW（spec C1-15）：用相机存在文件里的预览图
            var fromPreview = false
            if image == nil {
                image = cameraPreviewThumbnail(item, maxPixel: maxPixel)
                fromPreview = image != nil
            }
            return Thumbnail(image: image, duration: nil, isCameraPreview: fromPreview)
        }
    }

    /// RAW 的缩略图生成不出来时，取文件里的内嵌 JPEG 缩小；别的格式不试
    static func cameraPreviewThumbnail(_ item: MediaItem, maxPixel: Int = maxPixel) -> CGImage? {
        guard item.format == .raw else { return nil }
        let orientation = CGImageSourceCreateWithURL(item.url as CFURL, nil).flatMap { source -> Int? in
            guard CGImageSourceGetCount(source) > 0 else { return nil }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            return (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue
        }
        return EmbeddedPreview.largestJPEG(url: item.url, maxPixel: maxPixel, orientation: orientation)?.image
    }

    /// 视频缩略图取哪一秒：时长的 40%，最多 6 秒。第 0 秒常常是黑帧、淡入或还没对好焦的画面
    /// （有的视频开头只有一片几乎没有细节的画面，缩成 76 × 52 就是一块灰），取靠后一点更有代表性
    static func videoFrameTime(duration: Double?) -> CMTime {
        guard let duration, duration.isFinite, duration > 0 else { return .zero }
        return CMTime(seconds: min(duration * 0.4, 6), preferredTimescale: 600)
    }

    static func videoThumbnail(_ item: MediaItem, maxPixel: Int = maxPixel) async -> Thumbnail {
        let asset = AVURLAsset(url: item.url)
        let duration = try? await asset.load(.duration)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        let seconds = duration.map(\.seconds).flatMap { $0.isFinite ? $0 : nil }
        // 取帧失败（时间点解码不出来）时退回第 0 秒
        var image = try? await generator.image(at: videoFrameTime(duration: seconds)).image
        if image == nil { image = try? await generator.image(at: .zero).image }
        return Thumbnail(image: image, duration: seconds)
    }

    // MARK: - 磁盘缓存清理

    /// 磁盘缓存的上限：超过后从最久没用的开始删
    static let diskLimit: Int64 = 1024 * 1024 * 1024
    /// 超过这么久没用过的缓存直接删
    static let maxAge: TimeInterval = 90 * 24 * 3600

    /// 用到一个缓存时把它的修改时间更新为现在（一天内只更新一次），清理时按修改时间判断新旧
    static func touch(_ url: URL, now: Date = Date()) {
        let fm = FileManager.default
        guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(modified) > 24 * 3600 else { return }
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }

    /// 清理磁盘缓存：先删 maxAge 之前的，剩下的总大小超过 limit 时从最旧的开始删。返回删掉的文件数
    @discardableResult
    static func prune(directory: URL = directory, limit: Int64 = diskLimit, maxAge: TimeInterval = maxAge, now: Date = Date()) -> Int {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return 0 }
        var entries: [(url: URL, date: Date, size: Int64)] = []
        var removed = 0
        for url in urls {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let date = v.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(date) > maxAge {
                if (try? fm.removeItem(at: url)) != nil { removed += 1 }
                continue
            }
            entries.append((url, date, Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)))
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > limit else { return removed }
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > limit {
            if (try? fm.removeItem(at: entry.url)) != nil {
                removed += 1
                total -= entry.size
            }
        }
        return removed
    }

    // MARK: - 磁盘缓存（JPEG；视频时长写在 TIFF ImageDescription 里，一个文件搞定）

    private static let durationPrefix = "yilan-duration="
    /// 缩略图取自内嵌 JPEG（PV1 判断②）：同样记在 ImageDescription 里，下次从磁盘读回来还知道
    private static let cameraPreviewMark = "yilan-camera-preview"

    static func readCache(_ url: URL) -> Thumbnail? {
        // 未命中是正常路径。一次读到完整快照后再解码，避免抢读正在替换的文件。
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        var duration: Double?
        var cameraPreview = false
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            // 写进 JPEG 的 TIFF ImageDescription，ImageIO 读回来时会放在 IPTC 的 Caption/Abstract 里，
            // 两处都要找（只找 TIFF 的话，从磁盘缓存读回的视频缩略图会丢掉时长角标）
            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
            let desc = (tiff?[kCGImagePropertyTIFFImageDescription] as? String)
                ?? (iptc?[kCGImagePropertyIPTCCaptionAbstract] as? String)
            if let desc, desc.hasPrefix(durationPrefix) {
                duration = Double(desc.dropFirst(durationPrefix.count))
            }
            cameraPreview = desc == cameraPreviewMark
        }
        return Thumbnail(image: image, duration: duration, isCameraPreview: cameraPreview)
    }

    static func writeCache(_ url: URL, image: CGImage, duration: Double?, cameraPreview: Bool = false) {
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        if let duration {
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFImageDescription: "\(durationPrefix)\(duration)"]
        } else if cameraPreview {
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFImageDescription: cameraPreviewMark]
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return }
        // 网格、侧栏和底片可能同时请求同一张图。原子写入为每次提交使用独立临时文件。
        try? (bytes as Data).write(to: url, options: .atomic)
    }
}

/// 限制同时生成的缩略图数量，滚动上千张时不会把 CPU 占满
actor AsyncLimiter {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }
}

/// 主线程上的缩略图内存缓存，缩略图格子可以同步读取，避免闪一下占位格。
/// 按路径存，同时记下生成时文件的修改时间和大小：文件在原地被改写（保存旋转、替换原图、撤销）后，
/// 旧的缩略图不会再被当成新的用（F2-02）
@MainActor
final class ThumbnailStore {
    static let shared = ThumbnailStore()
    /// 图标视图最大两档用的大缩略图（长边 640）。数量少一些：一张约 1 MB
    static let large = ThumbnailStore(maxPixel: ThumbnailGenerator.largeMaxPixel, countLimit: 800, costLimit: 200 * 1024 * 1024)

    let maxPixel: Int

    /// 文件的哪个版本：路径相同、修改时间或大小不同就是另一个版本
    struct Version: Hashable {
        let modificationDate: Date
        let fileSize: Int64
        init(_ item: MediaItem) {
            modificationDate = item.modificationDate
            fileSize = item.fileSize
        }
    }

    private final class Entry {
        let thumb: Thumbnail
        let version: Version
        init(_ thumb: Thumbnail, _ version: Version) {
            self.thumb = thumb
            self.version = version
        }
    }

    /// 正在生成的一张：几个格子（图标视图、缩略图栏、列表重建前后的新旧格子）可以合用。
    /// 只有等它的全部取消了，才真的取消生成；一个格子滚出去不能连累还在等的另一个（0.6.0 回归：第一张变空框）
    @MainActor private final class Request {
        let version: Version
        let task: Task<Thumbnail?, Never>
        var waiters = 0
        var cancelled = 0
        init(_ version: Version, _ task: Task<Thumbnail?, Never>) {
            self.version = version
            self.task = task
        }
    }

    private let memory = NSCache<NSURL, Entry>()
    /// 内存缓存里放过的路径（NSCache 不能列出内容；被系统淘汰的也还在这里，清的时候多删一次没关系）
    private var keys: Set<URL> = []
    private var inFlight: [URL: Request] = [:]
    private let limiter = AsyncLimiter(limit: max(2, ProcessInfo.processInfo.activeProcessorCount / 2))
    typealias Generator = @Sendable (MediaItem, Int) async -> Thumbnail
    private let generate: Generator

    /// 320px 的缩略图约 0.3 MB；成本上限 250 MB（F2-06：原来是 400 MB）
    init(maxPixel: Int = ThumbnailGenerator.maxPixel, countLimit: Int = 3000, costLimit: Int = 250 * 1024 * 1024,
         generate: @escaping Generator = { await ThumbnailGenerator.thumbnail(for: $0, maxPixel: $1) }) {
        self.maxPixel = maxPixel
        self.generate = generate
        memory.countLimit = countLimit
        memory.totalCostLimit = costLimit
    }

    /// 内存里这个文件、这个版本的缩略图
    func cached(_ item: MediaItem) -> Thumbnail? {
        guard let entry = memory.object(forKey: item.url as NSURL), entry.version == Version(item) else { return nil }
        return entry.thumb
    }

    /// 这些文件变了：内存里的缩略图删掉（磁盘缓存按修改时间、大小区分，变了自然用不上）
    func forget(_ urls: Set<URL>) {
        for url in urls {
            // 旧请求仍可回应已在等待的格子，但不再复用或写回。
            inFlight[url] = nil
            memory.removeObject(forKey: url as NSURL)
        }
        keys.subtract(urls)
    }

    /// 有缩略图上次没读出来、可以再试了（v0.8.1 BF15）：还停在“读不出来”的格子收到后重新取
    static let retryNotification = Notification.Name("yilan.thumbnail.retry")

    /// 忘掉读不出来的那几张，让格子再取一次
    func retryFailed() {
        let failed = keys.filter { memory.object(forKey: $0 as NSURL)?.thumb.failed == true }
        guard !failed.isEmpty else { return }
        forget(failed)
        NotificationCenter.default.post(name: Self.retryNotification, object: self)
    }

    /// 内存紧张：清空内存缓存（磁盘缓存还在，需要时很快能读回来）
    func trimMemory() {
        inFlight.removeAll()
        memory.removeAllObjects()
        keys.removeAll()
    }

    /// 换文件夹后只留这个文件夹里的缩略图（实验 X12 的退路）：别的文件夹的从内存里清掉，磁盘缓存不动
    func retainOnly(folder: String) {
        inFlight = inFlight.filter { $0.key.deletingLastPathComponent().standardizedFileURL.path == folder }
        let drop = keys.filter { $0.deletingLastPathComponent().standardizedFileURL.path != folder }
        for url in drop { memory.removeObject(forKey: url as NSURL) }
        keys.subtract(drop)
    }

    /// 内存缓存里记着的路径数（测试用）
    var keyCount: Int { keys.count }

    /// 取缩略图；调用方被取消（格子滚出可见区域）时返回 nil。
    /// 合用同一次生成的调用方全部取消了，还没开始的生成才随之取消；没被取消的调用方一定拿到结果（读不了的文件是 failed 的那种）
    func thumbnail(for item: MediaItem) async -> Thumbnail? {
        // 合用的生成被别人取消了（极少：取消和加入刚好错开）时重来，最多三次
        for _ in 0..<3 {
            if let hit = cached(item) { return hit }
            if Task.isCancelled { return nil }
            let version = Version(item)
            let request: Request
            // 正在生成的是同一个版本、而且没有被取消才合用；文件改过了就重新生成
            if let running = inFlight[item.url], running.version == version, !running.task.isCancelled {
                request = running
            } else {
                let limiter = self.limiter
                let maxPixel = self.maxPixel
                let generate = self.generate
                let task = Task.detached(priority: .utility) { () -> Thumbnail? in
                    await limiter.acquire()
                    if Task.isCancelled {
                        await limiter.release()
                        return nil
                    }
                    let result = await generate(item, maxPixel)
                    await limiter.release()
                    return Task.isCancelled && result.failed ? nil : result
                }
                request = Request(version, task)
                inFlight[item.url] = request
            }
            request.waiters += 1
            let task = request.task
            let result = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                // 取消处理在别的线程上：回主线程记一笔，等它的全都取消了才取消生成
                Task { @MainActor in
                    request.cancelled += 1
                    if request.cancelled >= request.waiters { request.task.cancel() }
                }
            }
            // 等待期间可能已经换过文件或释放了缓存。只有当前请求的首个完成者可以写回。
            if inFlight[item.url] === request {
                inFlight[item.url] = nil
                if let result {
                    // 采样发生在格子首次排版，写入缓存时先为两条色带预留像素成本。
                    let cost = result.image.map { $0.bytesPerRow * $0.height + GridEdgeSamples.reservedBytes } ?? 1
                    memory.setObject(Entry(result, version), forKey: item.url as NSURL, cost: cost)
                    keys.insert(item.url)
                }
            }
            if Task.isCancelled { return nil }
            if let result { return result }
        }
        return nil
    }
}
