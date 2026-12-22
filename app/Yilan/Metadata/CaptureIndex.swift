import AVFoundation
import Foundation
import ImageIO

// 拍摄信息（v0.7 FL9、ST、PR1，技术方案第一部分 2.2、第三部分 3.1）：一个文件只打开一次，把筛选、排序、配对要的字段一起读出来。
// 这个文件只读不写：只用 CGImageSourceCreateWithURL、CGImageSourceCopyPropertiesAtIndex、AVURLAsset、
// EmbeddedPreview.largestInfo（只读映射）四个只读入口（技术方案第三部分第 5 节，有源码扫描测试守着）。
// 读一个文件是 B3；后台索引的调度（CaptureScheduler）、本次运行里记住读过的（CaptureMemo）是 B4，
// 驱动和增量对账在 Model/BrowserModel+Capture.swift。

/// 一个文件的拍摄信息。读不出来的字段是 nil；整个文件读不出来就是全空的记录（FL-09）
struct CaptureRecord: Sendable, Equatable, Codable {
    /// 当地墙上时间当成 GMT 折成的秒数，带小数（亚秒）。照片**只取 DateTimeOriginal**（+ SubsecTimeOriginal），
    /// 读不出就是 nil，不放任何顶替值；视频有拍摄地时区用它，没有用这台 Mac 的时区（FL-14）
    var wallClock: Double?
    /// 秒；只有文件自己带时区时才有值：照片是 OffsetTimeOriginal（RAW 一律 nil），视频是创建时间原文里的偏移
    var zoneOffset: Int?
    /// 厂商、型号：去掉首尾空白和结尾的 NUL（配对用）
    var make: String?
    var model: String?
    /// 相机名、镜头名：信息面板（InfoFormat）的写法，筛选用；视频的 lens 恒为 nil
    var camera: String?
    var lens: String?
    /// 焦距（mm）：有 35mm 等效焦距用等效值（FL-12）；视频恒为 nil
    var focalLength: Double?
    /// 已按方向转正的宽高
    var displayWidth: Int?
    var displayHeight: Int?
    /// 实况照片的标记：照片是 MakerApple 键 17，视频是 com.apple.quicktime.content.identifier
    var livePhotoID: String?
}

enum CaptureReader {
    /// 图片的同步读取放在这个专用的并发队列上，不占 Swift 并发的线程池（慢盘上一次读可能卡很久）
    private static let imageQueue = DispatchQueue(label: "yilan.capture-reader", qos: .utility, attributes: .concurrent)

    /// 读一个文件。图片在专用队列上同步读，视频走 AVFoundation 的异步接口。读不出来返回空记录（FL-09），不抛错。
    /// 不依赖索引：不排索引的队、不读不写索引和 CaptureMemo。C 的当场验明、A 的「存当前画面」（VT-70）可以直接调
    /// embeddedFallback：系统读不出属性的 RAW 要不要接着扫整个文件找内嵌预览（索引第一遍传 false，排到最后单独补，见 CaptureScheduler）
    static func read(_ item: MediaItem, embeddedFallback: Bool = true) async -> CaptureRecord {
        switch item.format {
        case .video:
            return await readVideo(item.url)
        case .svg:
            return CaptureRecord()   // ImageIO 读不了 SVG，不属于任何方向（FL-45、FL-114）
        case .standard, .raw, .gif:
            return await withCheckedContinuation { continuation in
                imageQueue.async { continuation.resume(returning: readImage(item, embeddedFallback: embeddedFallback)) }
            }
        }
    }

    /// 这条记录是系统读不出属性的 RAW 读出来的，还要走内嵌预览补（索引把它们排在最后）
    static func needsEmbeddedFallback(_ item: MediaItem, _ record: CaptureRecord) -> Bool {
        item.format == .raw && record.displayWidth == nil
    }

    /// 读一张图片（同步，会碰磁盘，不要在主线程调）
    static func readImage(_ item: MediaItem, embeddedFallback: Bool = true) -> CaptureRecord {
        var record = CaptureRecord()
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(item.url as CFURL, noCache) {
            let index = imageIndex(for: item) { CGImageSourceGetPrimaryImageIndex(source) }
            if let props = CGImageSourceCopyPropertiesAtIndex(source, index, noCache) as? [CFString: Any] {
                record = self.record(imageProperties: props)
            }
        }
        guard item.format == .raw else { return record }
        // RAW 读不出时区偏移（实验 2 结论 3），一律 nil
        record.zoneOffset = nil
        // 系统读不出属性的 RAW（本机的适马 X3F；macOS 15 上的富士压缩 RAW 等）：用最大那张内嵌 JPEG 自己带的属性，宽高用它的（FL-17）。
        // 要把整个文件读一遍（冷读 14–90 毫秒），索引把这一步排在最后（embeddedFallback 为 false 时不做）
        if embeddedFallback, record.displayWidth == nil, let preview = EmbeddedPreview.largestInfo(url: item.url) {
            var fallback = self.record(imageProperties: preview.properties)
            fallback.displayWidth = Int(preview.size.width.rounded())
            fallback.displayHeight = Int(preview.size.height.rounded())
            fallback.zoneOffset = nil
            record = record.filling(from: fallback)
        }
        return record
    }

    /// 取哪一张的属性：只有 HEIC / HEIF 调 `CGImageSourceGetPrimaryImageIndex`（primary），其余（包括全部 RAW）直接用 0。
    /// 实测 RAW 上调它冷读贵 2.9 倍、内存峰值高一倍，JPEG / PNG 上不花时间（实验 1 结论 2）
    static func imageIndex(for item: MediaItem, primary: () -> Int) -> Int {
        FormatGroup.of(item) == .heic ? primary() : 0
    }

    /// ImageIO 的属性字典 → 记录（纯函数，测试直接喂字典）。信息面板的相机、镜头、焦距也用它（FL-10）
    static func record(imageProperties props: [CFString: Any]) -> CaptureRecord {
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        var r = CaptureRecord()
        r.make = clean(tiff[kCGImagePropertyTIFFMake] as? String)
        r.model = clean(tiff[kCGImagePropertyTIFFModel] as? String)
        r.camera = InfoFormat.cameraName(make: r.make, model: r.model)
        r.lens = clean(exif[kCGImagePropertyExifLensModel] as? String).map { InfoFormat.lensName($0, model: r.model) }
        let focal35 = MetadataReader.number(exif[kCGImagePropertyExifFocalLenIn35mmFilm]).flatMap { $0 > 0 ? $0 : nil }
        r.focalLength = focal35 ?? MetadataReader.number(exif[kCGImagePropertyExifFocalLength]).flatMap { $0 > 0 ? $0 : nil }
        // 拍摄时间只用 DateTimeOriginal（DateTimeDigitized 各家写法不一，实验 2 结论 6）
        if let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            r.wallClock = wallClock(exif: original, subsec: text(exif[kCGImagePropertyExifSubsecTimeOriginal]))
            if r.wallClock != nil { r.zoneOffset = (exif[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(zoneOffset) }
        }
        if let w = MetadataReader.number(props[kCGImagePropertyPixelWidth]), let h = MetadataReader.number(props[kCGImagePropertyPixelHeight]),
           w > 0, h > 0 {
            // 方向 5–8 是转了 90°：显示出来的宽高互换（FL-15）
            let swapped = (5...8).contains(Int(MetadataReader.number(props[kCGImagePropertyOrientation]) ?? 1))
            r.displayWidth = Int(swapped ? h : w)
            r.displayHeight = Int(swapped ? w : h)
        }
        r.livePhotoID = clean((props[kCGImagePropertyMakerAppleDictionary] as? NSDictionary)?["17"] as? String)
        return r
    }

    // MARK: - 视频

    /// 读一段视频：创建时间（原文和时刻）、厂商、型号、实况标记、视频轨的尺寸和方向。不取时长、编码、码率
    static func readVideo(_ url: URL, localZone: TimeZone = .autoupdatingCurrent) async -> CaptureRecord {
        let asset = AVURLAsset(url: url)
        let items = (try? await asset.load(.metadata)) ?? []
        var creation: Date?
        if let item = (try? await asset.load(.creationDate)) ?? nil { creation = try? await item.load(.dateValue) }
        var size = CGSize.zero, transform = CGAffineTransform.identity
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (s, t) = try? await track.load(.naturalSize, .preferredTransform) {
            size = s
            transform = t
        }
        return record(videoCreation: creation,
                      creationString: await MetadataReader.string(items, [.quickTimeMetadataCreationDate, .isoUserDataDate]),
                      make: await MetadataReader.string(items, [.quickTimeMetadataMake, .commonIdentifierMake]),
                      model: await MetadataReader.string(items, [.quickTimeMetadataModel, .commonIdentifierModel]),
                      contentID: await MetadataReader.string(items, [.quickTimeMetadataContentIdentifier]),
                      naturalSize: size, transform: transform, localZone: localZone)
    }

    /// 视频的各项 → 记录（纯函数）。
    /// `wallClock`（FL-14）：创建时间的原文带时区偏移（iPhone 写的是 `2026-10-14T16:02:12+0800`）时 = 那个时刻 + 这个偏移；
    /// 不带（没有原文、结尾是 Z、只有时刻）时 = 那个时刻 + `localZone` 在那一刻的偏移
    static func record(videoCreation: Date?, creationString: String?, make: String?, model: String?,
                       contentID: String?, naturalSize: CGSize, transform: CGAffineTransform,
                       localZone: TimeZone) -> CaptureRecord {
        var r = CaptureRecord()
        r.make = clean(make)
        r.model = clean(model)
        r.camera = InfoFormat.cameraName(make: r.make, model: r.model)
        r.livePhotoID = clean(contentID)
        if let videoCreation {
            if let offset = creationString.flatMap(isoZoneOffset) {
                r.zoneOffset = offset
                r.wallClock = videoCreation.timeIntervalSince1970 + Double(offset)
            } else {
                r.wallClock = wallClock(of: videoCreation, zone: localZone)
            }
        }
        if naturalSize.width > 0, naturalSize.height > 0 {
            let shown = CGRect(origin: .zero, size: naturalSize).applying(transform)
            r.displayWidth = Int(abs(shown.width).rounded())
            r.displayHeight = Int(abs(shown.height).rounded())
        }
        return r
    }

    // MARK: - 时间

    /// 「2026:10:14 11:20:36」+「750」→ 当成 GMT 的秒数（带小数，「750」是 0.75，「89」是 0.89）。
    /// 只看前 19 个字符；年份 0000、格式不对、数不在范围里返回 nil
    static func wallClock(exif: String, subsec: String?) -> Double? {
        guard let text = clean(exif) else { return nil }
        let c = Array(text.utf8)
        guard c.count >= 19 else { return nil }
        func digits(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                guard (48...57).contains(c[i]) else { return nil }
                value = value * 10 + Int(c[i] - 48)
            }
            return value
        }
        let dateSeparators: Set<UInt8> = [58, 45]   // : -
        guard dateSeparators.contains(c[4]), dateSeparators.contains(c[7]), c[10] == 32 || c[10] == 84,   // 空格或 T
              c[13] == 58, c[16] == 58,
              let year = digits(0..<4), let month = digits(5..<7), let day = digits(8..<10),
              let hour = digits(11..<13), let minute = digits(14..<16), let second = digits(17..<19),
              year > 0, (1...12).contains(month), (1...31).contains(day),
              (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second)
        else { return nil }
        var seconds = Double(daysFromCivil(year, month, day)) * 86_400 + Double(hour * 3600 + minute * 60 + second)
        if let subsec {
            let fraction = subsec.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }
            if !fraction.isEmpty, let value = Double("0." + fraction) { seconds += value }
        }
        return seconds
    }

    /// 文件修改时间换到同一个刻度上（加本机时区在那一刻的偏移），按拍摄时间排序时顶替用（ST-06）
    static func wallClock(of date: Date, zone: TimeZone = .autoupdatingCurrent) -> Double {
        date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))
    }

    /// EXIF 的 OffsetTimeOriginal「+08:00」「-05:00」→ 秒
    static func zoneOffset(_ text: String) -> Int? {
        parseOffset(Substring(clean(text) ?? ""))
    }

    /// ISO 8601 时间原文结尾的偏移：「…T16:02:12+0800」「…T16:02:12-05:00」→ 秒；「Z」、没有偏移返回 nil（当成不带时区）
    static func isoZoneOffset(_ text: String) -> Int? {
        guard let text = clean(text), let t = text.firstIndex(of: "T") else { return nil }
        let time = text[text.index(after: t)...]
        guard let sign = time.lastIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        return parseOffset(time[sign...])
    }

    /// 「±HH:MM」「±HHMM」「±HH」→ 秒；超出 ±14 小时的不认
    private static func parseOffset(_ text: Substring) -> Int? {
        guard let first = text.first, first == "+" || first == "-" else { return nil }
        let digits = text.dropFirst().filter { $0 != ":" }
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), digits.count == 2 || digits.count == 4,
              let hours = Int(digits.prefix(2)), let minutes = Int(digits.dropFirst(2).isEmpty ? "0" : String(digits.dropFirst(2))),
              minutes < 60, hours * 60 + minutes <= 14 * 60 else { return nil }
        let seconds = (hours * 60 + minutes) * 60
        return first == "-" ? -seconds : seconds
    }

    /// 公历日期 → 距 1970-01-01 的天数（Howard Hinnant 的 days_from_civil）
    private static func daysFromCivil(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    // MARK: - 小工具

    /// 去首尾空白和结尾的 NUL（实验 2：OM、宾得、理光的厂商和型号尾部补了空格）；空的返回 nil
    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let trimmed = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{0}")))
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 字符串或数字（SubsecTimeOriginal 个别文件给的是数字）
    private static func text(_ value: Any?) -> String? {
        switch value {
        case let s as String: s
        case let n as NSNumber: n.stringValue
        default: nil
        }
    }
}

private extension CaptureRecord {
    /// 自己读不出的字段用另一份补上
    func filling(from other: CaptureRecord) -> CaptureRecord {
        CaptureRecord(wallClock: wallClock ?? other.wallClock, zoneOffset: zoneOffset ?? other.zoneOffset,
                      make: make ?? other.make, model: model ?? other.model,
                      camera: camera ?? other.camera, lens: lens ?? other.lens,
                      focalLength: focalLength ?? other.focalLength,
                      displayWidth: displayWidth ?? other.displayWidth, displayHeight: displayHeight ?? other.displayHeight,
                      livePhotoID: livePhotoID ?? other.livePhotoID)
    }
}

// MARK: - 本次运行里记住读过的（B4）

/// 拍摄信息记录对应文件的哪个版本：大小 + 修改时间（路径是表的键，改名时记录跟着搬，版本不变）
struct CaptureStamp: Hashable, Sendable {
    let size: Int64
    let modificationDate: Date

    init(_ item: MediaItem) {
        size = item.fileSize
        modificationDate = item.modificationDate
    }
}

/// 本次运行里读过的结果（技术方案第三部分 3.1.1）：键是路径 + 大小 + 修改时间，文件一变键就对不上，自然作废。只在内存里，
/// 不落盘。回到看过的文件夹、撤销删除都不用重读。超过上限按整个文件夹丢最久没用过的
final class CaptureMemo: @unchecked Sendable {
    static let shared = CaptureMemo()
    /// 一条约 200 字节，上限约 4 MB
    static let limit = 20_000

    private struct Key: Hashable {
        let name: String
        let stamp: CaptureStamp
    }

    private let lock = NSLock()
    private let limit: Int
    /// 文件夹路径 → 这个文件夹里的记录
    private var folders: [String: [Key: CaptureRecord]] = [:]
    /// 文件夹从最久没用到最近用过
    private var order: [String] = []
    private var total = 0

    init(limit: Int = CaptureMemo.limit) {
        self.limit = limit
    }

    func lookup(_ item: MediaItem) -> CaptureRecord? {
        let (folder, key) = Self.key(item)
        return lock.withLock {
            guard let record = folders[folder]?[key] else { return nil }
            touch(folder)
            return record
        }
    }

    func store(_ record: CaptureRecord, for item: MediaItem) {
        let (folder, key) = Self.key(item)
        lock.withLock {
            touch(folder)
            if folders[folder]?[key] == nil {
                // 满了：先丢别的文件夹（最久没用过的先丢）；只剩这一个文件夹还满着就不再记
                while total >= limit, let oldest = order.first, oldest != folder {
                    total -= folders.removeValue(forKey: oldest)?.count ?? 0
                    order.removeFirst()
                }
                guard total < limit else { return }
                total += 1
            }
            folders[folder, default: [:]][key] = record
        }
    }

    /// 忘掉这几个（没真的读到，下次要重读，v0.8.1 BF13）
    func forget(_ items: [MediaItem]) {
        lock.withLock {
            for item in items {
                let (folder, key) = Self.key(item)
                if folders[folder]?.removeValue(forKey: key) != nil { total -= 1 }
            }
        }
    }

    /// 记了多少条（测试用）
    var count: Int { lock.withLock { total } }

    /// 只留这几个文件夹的记录（换文件夹 2 秒后：当前和上一个，实验 X12 的退路）
    func retain(folders keep: [String]) {
        let norm = { (p: String) in URL(fileURLWithPath: p).standardizedFileURL.path }
        let keepSet = Set(keep.map(norm))
        lock.withLock {
            for folder in folders.keys where !keepSet.contains(norm(folder)) {
                total -= folders.removeValue(forKey: folder)?.count ?? 0
            }
            order.removeAll { !keepSet.contains(norm($0)) }
        }
    }

    private func touch(_ folder: String) {
        if order.last == folder { return }
        order.removeAll { $0 == folder }
        order.append(folder)
    }

    private static func key(_ item: MediaItem) -> (String, Key) {
        (item.url.deletingLastPathComponent().path, Key(name: item.url.lastPathComponent, stamp: CaptureStamp(item)))
    }
}

// MARK: - 后台读取的调度（B4）

/// 把一组文件的拍摄信息读出来（技术方案第三部分 3.1.3、3.1.5、3.1.6）：
/// - N 路抢同一个队列，优先级 .utility；图片的同步读取在 CaptureReader 的专用队列上，不占 Swift 并发的线程池；
/// - 用户在翻图时（noteUserActivity 之后 0.3 秒内）只留第 0 路继续读，其余几路睡到不忙为止；
/// - 系统读不出属性的 RAW 第一遍只记下，全部读完后再单独几路走内嵌预览补；
/// - 单个文件 fileTimeout 没回来就放弃（空记录）；连续 2 个超时认为盘不在了，剩下的全部记成空记录，结束；
/// - 读出来的攒够 flushEvery 个或过了 flushInterval 交一次（deliver）。
/// 不碰索引的表和 CaptureMemo，读到什么都交给 deliver
final class CaptureScheduler: @unchecked Sendable {
    /// 读一个文件：(文件, 是否走内嵌预览的退路) → 记录。测试换成假的
    typealias Reader = @Sendable (MediaItem, Bool) async -> CaptureRecord
    typealias Deliver = @Sendable ([(MediaItem, CaptureRecord)]) async -> Void

    /// 开始读之后过了这么久还没读完，才显示进度（FL-07、ST-24）
    static let progressDelay: Duration = .milliseconds(300)
    /// 单个文件读这么久没回来就放弃（FL-108，方案定的数）
    static let fileTimeout: Duration = .seconds(10)
    /// 连续这么多个文件超时，认为盘不在了（FL-108，方案定的数）
    static let timeoutsMeaningGone = 2
    /// 用户翻一张图后，这么久之内算在忙
    static let yieldWindow: Duration = .milliseconds(300)
    /// 第一遍读取时回主线程的节奏：攒够 200 个或过了 0.25 秒
    static let batchSize = 200
    static let batchInterval: Duration = .milliseconds(250)
    /// 内置盘的并发：核数的一半，最多 4 路
    static var internalLanes: Int { min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2)) }

    /// 一次读取的结果
    struct Outcome: Sendable, Equatable {
        var read = 0
        var timedOut = 0
        var diskGone = false
        var cancelled = false
        /// 没真的读到的（超时、盘不在了）：先按无记录算，不记进 CaptureMemo（v0.8.1 BF13）
        var unread: [MediaItem] = []
    }

    let reader: Reader
    let fileTimeout: Duration
    let yieldWindow: Duration
    private let lock = NSLock()
    private var busyUntil: ContinuousClock.Instant?
    private var reading = 0
    private var peak = 0

    init(fileTimeout: Duration = CaptureScheduler.fileTimeout, yieldWindow: Duration = CaptureScheduler.yieldWindow,
         reader: @escaping Reader = { await CaptureReader.read($0, embeddedFallback: $1) }) {
        self.reader = reader
        self.fileTimeout = fileTimeout
        self.yieldWindow = yieldWindow
    }

    // MARK: 让位

    /// 用户在翻图（BrowserModel.select 里调）：接下来 yieldWindow 之内只留 1 路
    func noteUserActivity() {
        let until = ContinuousClock.now + yieldWindow
        lock.withLock { busyUntil = until }
    }

    var isBusy: Bool { lock.withLock { busyUntil.map { $0 > .now } ?? false } }

    /// 正在读的文件数、上次清零以来同时在读的最多个数（测试用）
    var activeReads: Int { lock.withLock { reading } }
    func takePeakReads() -> Int { lock.withLock { defer { peak = reading }; return peak } }

    // MARK: 读

    /// 读 items（已按先读哪个排好）。第 0 路不让位；fallbackLanes 是内嵌预览那一遍的并发
    func run(_ items: [MediaItem], lanes: Int, fallbackLanes: Int, flushEvery: Int = CaptureScheduler.batchSize,
             flushInterval: Duration = CaptureScheduler.batchInterval, deliver: @escaping Deliver) async -> Outcome {
        let state = RunState(items)
        await pass(state, lanes: lanes, embeddedFallback: false, flushEvery: flushEvery, flushInterval: flushInterval, deliver: deliver)
        if !Task.isCancelled, !state.gone {
            state.startFallbackPass()
            await pass(state, lanes: fallbackLanes, embeddedFallback: true, flushEvery: flushEvery, flushInterval: flushInterval,
                       deliver: deliver)
        }
        var outcome = state.outcome
        if Task.isCancelled {
            outcome.cancelled = true
            return outcome
        }
        // 盘不在了：没读到的全部记成空记录（FL-108）
        var rest = state.takeAll()
        if state.gone {
            let unread = state.takeUnread()
            outcome.unread += unread
            rest += unread.map { ($0, CaptureRecord()) }
        }
        if !rest.isEmpty { await deliver(rest) }
        return outcome
    }

    private func pass(_ state: RunState, lanes: Int, embeddedFallback: Bool, flushEvery: Int, flushInterval: Duration,
                      deliver: @escaping Deliver) async {
        await withTaskGroup(of: Void.self) { group in
            for lane in 0..<max(1, lanes) {
                group.addTask(priority: .utility) {
                    while !Task.isCancelled {
                        if lane > 0 { await self.waitWhileBusy() }
                        guard !Task.isCancelled, let item = state.next() else { return }
                        switch await self.readWithTimeout(item, embeddedFallback: embeddedFallback) {
                        case .cancelled:
                            return
                        case .timedOut:
                            state.finish(item, CaptureRecord(), timedOut: true)
                        case .record(let record):
                            if !embeddedFallback, CaptureReader.needsEmbeddedFallback(item, record) {
                                state.deferToFallback(item)
                            } else {
                                state.finish(item, record, timedOut: false)
                            }
                        }
                        if let batch = state.takeBatch(every: flushEvery, interval: flushInterval) { await deliver(batch) }
                    }
                }
            }
        }
    }

    private func waitWhileBusy() async {
        while !Task.isCancelled {
            guard let until = lock.withLock({ busyUntil }), until > .now else { return }
            try? await Task.sleep(until: until, clock: .continuous)
        }
    }

    private enum ReadResult: Sendable {
        case record(CaptureRecord)
        case timedOut
        case cancelled
    }

    /// 读一个文件，最多等 fileTimeout；被取消时不等它读完。卡住的那次读取留在读取队列上自己结束，结果丢掉
    private func readWithTimeout(_ item: MediaItem, embeddedFallback: Bool) async -> ReadResult {
        let reader = self.reader, timeout = fileTimeout
        lock.withLock {
            reading += 1
            peak = max(peak, reading)
        }
        defer { lock.withLock { reading -= 1 } }
        let once = ResumeOnce<ReadResult>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.set(continuation)
                let timer = Task.detached(priority: .utility) {
                    do {
                        try await Task.sleep(for: timeout)
                        once.resume(.timedOut)
                    } catch {}
                }
                Task.detached(priority: .utility) {
                    let record = await reader(item, embeddedFallback)
                    timer.cancel()
                    once.resume(.record(record))
                }
            }
        } onCancel: {
            once.resume(.cancelled)
        }
    }

    /// 一次 run 的共享状态（几路一起用，一把锁）
    private final class RunState: @unchecked Sendable {
        private let lock = NSLock()
        private var queue: [MediaItem]
        private var nextIndex = 0
        private var fallback: [MediaItem] = []
        private var buffer: [(MediaItem, CaptureRecord)] = []
        private var lastFlush = ContinuousClock.now
        private var consecutiveTimeouts = 0
        private var stats = Outcome()
        private var isGone = false

        init(_ items: [MediaItem]) { queue = items }

        var gone: Bool { lock.withLock { isGone } }
        var outcome: Outcome { lock.withLock { var o = stats; o.diskGone = isGone; return o } }

        func next() -> MediaItem? {
            lock.withLock {
                guard !isGone, nextIndex < queue.count else { return nil }
                defer { nextIndex += 1 }
                return queue[nextIndex]
            }
        }

        func finish(_ item: MediaItem, _ record: CaptureRecord, timedOut: Bool) {
            lock.withLock {
                buffer.append((item, record))
                if timedOut {
                    stats.timedOut += 1
                    stats.unread.append(item)
                    consecutiveTimeouts += 1
                    if consecutiveTimeouts >= CaptureScheduler.timeoutsMeaningGone { isGone = true }
                } else {
                    stats.read += 1
                    consecutiveTimeouts = 0
                }
            }
        }

        func deferToFallback(_ item: MediaItem) {
            lock.withLock {
                fallback.append(item)
                consecutiveTimeouts = 0
            }
        }

        /// 第一遍读完：换成内嵌预览那一批
        func startFallbackPass() {
            lock.withLock {
                queue = fallback
                fallback = []
                nextIndex = 0
            }
        }

        func takeBatch(every: Int, interval: Duration) -> [(MediaItem, CaptureRecord)]? {
            lock.withLock {
                guard !buffer.isEmpty, buffer.count >= every || ContinuousClock.now - lastFlush >= interval else { return nil }
                lastFlush = .now
                defer { buffer = [] }
                return buffer
            }
        }

        func takeAll() -> [(MediaItem, CaptureRecord)] {
            lock.withLock {
                defer { buffer = [] }
                return buffer
            }
        }

        /// 还没读到的：队列里没取的 + 等着补内嵌预览的
        func takeUnread() -> [MediaItem] {
            lock.withLock {
                defer {
                    nextIndex = queue.count
                    fallback = []
                }
                return Array(queue[min(nextIndex, queue.count)...]) + fallback
            }
        }
    }
}

/// 只接第一次 resume：读完、超时、取消谁先到算谁的
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var early: T?
    private var done = false

    func set(_ c: CheckedContinuation<T, Never>) {
        lock.lock()
        if let early {
            lock.unlock()
            c.resume(returning: early)
            return
        }
        continuation = c
        lock.unlock()
    }

    func resume(_ value: T) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        if let c = continuation {
            continuation = nil
            lock.unlock()
            c.resume(returning: value)
        } else {
            early = value
            lock.unlock()
        }
    }
}
