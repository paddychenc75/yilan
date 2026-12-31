import AVFoundation
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 图片里写的拍摄时间（EXIF 原文）：「2026:05:01 10:01:23」「700」「+08:00」
struct FrameStamp: Equatable, Sendable {
    let dateTime: String
    /// 三位毫秒
    let subsec: String
    /// 只有视频自己带拍摄地时区时才有（VT-70）
    let offset: String?
}

/// 把当前画面存为图片、拷贝当前画面（v0.7 VT3，技术方案第二部分 3.10、第 5 节第 1–7 行、附录实验 4）。
/// 全部是静态函数，在后台调用。视频只经 AVURLAsset 读，整个流程里视频的地址只出现在读的调用里（不改视频，VT-62）；
/// 唯一写用户文件的是 `write`：同目录隐藏临时文件 → 核对大小 → 不覆盖地改名，名字被占用就换序号（VT-61、VT-63、VT-64）
enum FrameGrabber {
    /// 取到的一帧。seconds = 实际取到的那一帧的时间（文件名和 EXIF 都用它）
    struct Frame: @unchecked Sendable {
        let image: CGImage
        let seconds: Double
    }

    enum Failure: Error, Equatable {
        /// 读不出这一帧（退一帧也不行；或者视频已经被删、硬盘被拔）
        case undecodable
        /// 编码或写文件失败；原因分类复用 SafeReplace.map
        case write(RatingWriteError)
    }

    // MARK: - 取帧

    /// 零容差取 time 这一刻屏幕上的那一帧，按视频本身的方向转正、原始分辨率（VT-35）。
    /// 必须零容差：默认容差取到的是附近的关键帧，差 0.4–5 秒（实验 4）。
    /// 这一帧解不出（实验 4 发现二，-11821）时退一帧再取：播放器遇到这种帧时屏幕上本来就是上一帧。
    /// 前面没有帧（剪辑表开头有一段空白，例如 river.mp4 的头 0.033 秒）：屏幕上是第一帧，往后最多 0.25 秒取最近的一帧
    static func grab(_ url: URL, at time: CMTime) async throws -> Frame {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.appliesPreferredTrackTransform = true
        let requested = time.isValid && time.isNumeric && time.seconds >= 0 ? time : .zero
        if let frame = try? await image(generator, at: requested) { return frame }
        if let previous = await previousFrameTime(asset, before: requested) {
            if let frame = try? await image(generator, at: previous) { return frame }
            throw Failure.undecodable
        }
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 4)
        guard let frame = try? await image(generator, at: requested) else { throw Failure.undecodable }
        return frame
    }

    private static func image(_ generator: AVAssetImageGenerator, at time: CMTime) async throws -> Frame {
        let (image, actual) = try await generator.image(at: time)
        let seconds = actual.isValid && actual.isNumeric ? actual.seconds : time.seconds
        return Frame(image: image, seconds: max(0, seconds))
    }

    /// 上一帧中间的时间：游标先找到 time 所在的那一帧，再往前一帧。
    /// 游标给的是轨道自己的时间，和影片时间线可以差一点（实验 4，1.7 毫秒），取两帧开头的中点，差的这一点落不到相邻那一帧
    private static func previousFrameTime(_ asset: AVURLAsset, before time: CMTime) async -> CMTime? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let cursor = track.makeSampleCursor(presentationTimeStamp: time) else { return nil }
        if CMTimeCompare(cursor.presentationTimeStamp, time) > 0, cursor.stepInPresentationOrder(byCount: -1) == 0 { return nil }
        let containing = cursor.presentationTimeStamp
        guard cursor.stepInPresentationOrder(byCount: -1) != 0 else { return nil }
        let previous = cursor.presentationTimeStamp
        let middle = CMTimeMultiplyByRatio(CMTimeAdd(previous, containing), multiplier: 1, divisor: 2)
        return middle.isValid && middle.isNumeric ? middle : previous
    }

    // MARK: - 色彩

    /// 8 位、色彩空间有名字的普通 RGB（普通视频是 kCGColorSpaceCoreMedia709）原样用，像素不变；
    /// 其余（HDR：16 位、BT.2020、没有名字的色彩空间，实验 4）画进 8 位 Display P3 的位图，存出来是普通的 JPEG
    static func normalized(_ image: CGImage) -> CGImage {
        if isPlain(image) { return image }
        guard let p3 = CGColorSpace(name: CGColorSpace.displayP3),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: p3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }

    static func isPlain(_ image: CGImage) -> Bool {
        guard image.bitsPerComponent == 8, let space = image.colorSpace else { return false }
        return space.model == .rgb && space.name != nil
    }

    // MARK: - 编码

    /// JPEG 质量：和「另存为副本」同一档
    static let quality = JPEGExporter.quality

    /// 在内存里编码成 JPEG（编码失败不会碰磁盘）。EXIF 只写拍摄时间（VT-65、VT-70）；stamp 为 nil 时一项都不写（VT-71）。
    /// 不写方向标记：画面已经转正
    static func jpegData(_ image: CGImage, stamp: FrameStamp?) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure.write(.other(encodeFailedReason))
        }
        CGImageDestinationAddImage(destination, image, properties(stamp: stamp) as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { throw Failure.write(.other(encodeFailedReason)) }
        return data as Data
    }

    private static var encodeFailedReason: String {
        String(localized: "无法生成 JPEG", comment: "存当前画面时编码失败的原因，接在「无法存为图片：」后面")
    }

    /// 编码用的属性（测试直接看）：质量，加上拍摄时间那几项
    static func properties(stamp: FrameStamp?) -> [CFString: Any] {
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        guard let stamp else { return props }
        var exif: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: stamp.dateTime,
            kCGImagePropertyExifSubsecTimeOriginal: stamp.subsec,
            kCGImagePropertyExifDateTimeDigitized: stamp.dateTime,
            kCGImagePropertyExifSubsecTimeDigitized: stamp.subsec,
        ]
        if let offset = stamp.offset {
            exif[kCGImagePropertyExifOffsetTimeOriginal] = offset
            exif[kCGImagePropertyExifOffsetTimeDigitized] = offset
        }
        props[kCGImagePropertyExifDictionary] = exif
        props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFDateTime: stamp.dateTime]
        return props
    }

    /// 图片的拍摄时间 = 视频的拍摄时间（当地墙上时间当成 GMT 的秒数，CaptureRecord.wallClock）+ 这一帧的时间位置（VT-70）。
    /// 秒以下一起写（三位毫秒）；跨零点自然进到第二天。zoneOffset 只在视频自己带时区时给（秒）
    static func captureStamp(wallClock: Double, zoneOffset: Int?, position: Double) -> FrameStamp {
        let millis = Int64((max(0, wallClock + max(0, position)) * 1000).rounded())
        let date = Date(timeIntervalSince1970: Double(millis / 1000))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let text = String(format: "%04d:%02d:%02d %02d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let offset = zoneOffset.map { seconds -> String in
            let total = abs(seconds) / 60
            return String(format: "%@%02d:%02d", seconds < 0 ? "-" : "+", total / 60, total % 60)
        }
        return FrameStamp(dateTime: text, subsec: String(format: "%03d", Int(millis % 1000)), offset: offset)
    }

    // MARK: - 文件名

    /// 「视频名 时-分-秒.jpg」：时不补零，分、秒各两位，秒以下舍去（VT-60）。不本地化
    static func baseName(video: URL, seconds: Double) -> String {
        let whole = seconds.isFinite ? max(0, Int((seconds + 1e-6).rounded(.down))) : 0
        let stem = video.deletingPathExtension().lastPathComponent
        return String(format: "%@ %d-%02d-%02d.jpg", stem, whole / 3600, whole / 60 % 60, whole % 60)
    }

    // MARK: - 写文件

    /// 把 data 写进 folder，名字是 name；被占用（不分大小写，VT-61）就「name 2.jpg」「name 3.jpg」……任何情况下不覆盖已有文件。
    /// 先写同目录的隐藏临时文件（.yilan-<UUID>.jpg），核对大小，再用「目标存在就失败」的改名放到正式名字上；
    /// 任何一步失败都删掉临时文件，文件夹里不留东西（VT-63、VT-64）。writeTemp 只给测试注入写到一半失败用
    static func write(_ data: Data, named name: String, in folder: URL,
                      writeTemp: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .withoutOverwriting) }) throws -> URL {
        // 盘断开以后文件夹整个不见，不能说成“只读”（EX5-01）
        guard FileManager.default.fileExists(atPath: folder.path) else { throw Failure.write(.vanished) }
        guard SafeReplace.isWritable(folder: folder) else { throw Failure.write(.notWritable) }
        let temp = SafeReplace.tempURL(for: folder.appendingPathComponent(name))
        do {
            try writeTemp(data, temp)
            guard try BatchTransfer.size(of: temp) == Int64(data.count) else {
                throw Failure.write(.other(String(localized: "写入的文件不完整", comment: "存当前画面时临时文件大小不对的原因，接在「无法存为图片：」后面")))
            }
            // 已有的名字（不分大小写）：区分大小写的磁盘上「…jpg」和「…JPG」也算重名
            let taken = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
            for n in 1...9999 {
                let candidate = BatchTransfer.numbered(name, n)
                guard !taken.contains(candidate.lowercased()) else { continue }
                let dest = folder.appendingPathComponent(candidate)
                do {
                    try BatchTransfer.renameExclusive(temp, to: dest)
                    return dest
                } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
                    continue   // 列目录之后刚被别人占用：换下一个序号
                }
            }
            throw Failure.write(SafeReplace.map(posix: EEXIST))   // 一万个序号都被占用：实际遇不到
        } catch {
            try? FileManager.default.removeItem(at: temp)   // 只删自己的临时文件
            guard FileManager.default.fileExists(atPath: folder.path) else { throw Failure.write(.vanished) }
            if let failure = error as? Failure { throw failure }
            throw Failure.write(SafeReplace.map(error))
        }
    }
}
