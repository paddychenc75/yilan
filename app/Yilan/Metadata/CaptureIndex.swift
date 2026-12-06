import AVFoundation
import Foundation
import ImageIO

// 拍摄信息（v0.7 FL9、ST、PR1，技术方案第一部分 2.2、第三部分 3.1）：一个文件只打开一次，把筛选、排序、配对要的字段一起读出来。
// 这个文件只读不写：只用 CGImageSourceCreateWithURL、CGImageSourceCopyPropertiesAtIndex、AVURLAsset、
// EmbeddedPreview.largestInfo（只读映射）四个只读入口（技术方案第三部分第 5 节，有源码扫描测试守着）。
// 阶段 0（B3）只有读一个文件的函数和类型；后台索引的驱动、并发、CaptureMemo 是 B4。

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
    static func read(_ item: MediaItem) async -> CaptureRecord {
        switch item.format {
        case .video:
            return await readVideo(item.url)
        case .svg:
            return CaptureRecord()   // ImageIO 读不了 SVG，不属于任何方向（FL-45、FL-114）
        case .standard, .raw, .gif:
            return await withCheckedContinuation { continuation in
                imageQueue.async { continuation.resume(returning: readImage(item)) }
            }
        }
    }

    /// 读一张图片（同步，会碰磁盘，不要在主线程调）
    static func readImage(_ item: MediaItem) -> CaptureRecord {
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
        // 要把整个文件读一遍（冷读 14–90 毫秒），B4 的索引把这一步排在最后
        if record.displayWidth == nil, let preview = EmbeddedPreview.largestInfo(url: item.url) {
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
