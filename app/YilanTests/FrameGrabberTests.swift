import AVFoundation
import AppKit
import CryptoKit
import Foundation
import ImageIO
import Testing
import VideoToolbox
@testable import Yilan

// v0.7 A11：把当前画面存为图片、拷贝当前画面（VT3；技术方案第二部分 3.10、第 5 节第 1–7 行、第 7 节 VT3 两行、附录实验 4）。
// 会新建用户文件：所有写文件的测试只在 /tmp 下自己建的文件夹里做，不动仓库素材

/// /tmp 下的临时文件夹（可以先放几个样例的副本：样例名 → 新名字）
private func tmpFolder(_ files: [(String, String)] = []) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp").appendingPathComponent("yilan-frame-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (source, name) in files {
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(source), to: dir.appendingPathComponent(name))
    }
    return dir
}

/// 文件夹里全部名字（含隐藏的临时文件）
private func everything(_ dir: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
}

/// 内容摘要 + 大小 + 修改时间
private func fingerprint(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let mtime = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "/\(data.count)@\(mtime)"
}

/// 读回 JPEG 的属性
private func properties(_ url: URL) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}

/// 当地墙上时间当成 GMT 的秒数（CaptureRecord.wallClock 的写法）
private func wall(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int) -> Double {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!.timeIntervalSince1970
}

/// 测试里现造的视频：竖拍（带 90° 转向）或 10 位 HLG
private enum OddVideo {
    static func portrait(in dir: URL) async throws -> URL {
        try await make(dir.appendingPathComponent("portrait.mov"), width: 160, height: 96, hlg: false,
                       transform: CGAffineTransform(rotationAngle: .pi / 2))
    }

    static func hlg(in dir: URL) async throws -> URL {
        try await make(dir.appendingPathComponent("hlg.mov"), width: 320, height: 180, hlg: true, transform: .identity)
    }

    private static func make(_ url: URL, width: Int, height: Int, hlg: Bool, transform: CGAffineTransform) async throws -> URL {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [AVVideoCodecKey: hlg ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: width, AVVideoHeightKey: height]
        if hlg {
            settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String]
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        let format = hlg ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if hlg {
                // 亮度从左到右的渐变（10 位放在 16 位的高位），色度居中 = 灰阶
                let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt16.self)
                let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) / 2
                for y in 0..<height { for x in 0..<width { luma[y * lumaRow + x] = UInt16(64 + x * 876 / width) << 6 } }
                let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt16.self)
                let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) / 2
                for y in 0..<(height / 2) { for x in 0..<width { chroma[y * chromaRow + x] = 512 << 6 } }
                CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            } else {
                memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(40 + i * 10), CVPixelBufferGetBytesPerRow(buffer) * height)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 30)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 10, timescale: 30))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }
}

@Suite("存当前画面：纯函数和写文件（A11）")
struct FrameGrabberTests {
    @Test("VT-60：文件名「视频名 时-分-秒.jpg」，时不补零，秒以下舍去")
    func baseNames() {
        let video = URL(fileURLWithPath: "/tmp/x/IMG_0042.MOV")
        #expect(FrameGrabber.baseName(video: video, seconds: 83.7) == "IMG_0042 0-01-23.jpg")
        #expect(FrameGrabber.baseName(video: video, seconds: 3723) == "IMG_0042 1-02-03.jpg")
        #expect(FrameGrabber.baseName(video: video, seconds: 0) == "IMG_0042 0-00-00.jpg")
        #expect(FrameGrabber.baseName(video: video, seconds: 14.999) == "IMG_0042 0-00-14.jpg")
        #expect(FrameGrabber.baseName(video: URL(fileURLWithPath: "/tmp/x/a.b.mp4"), seconds: 36_000) == "a.b 10-00-00.jpg")
    }

    @Test("VT-70：拍摄时间 = 视频拍摄时间 + 时间位置，三位毫秒，跨零点进到第二天，时区只在视频带时才写")
    func stamps() {
        let ten = wall(2026, 5, 1, 10, 0, 0)
        #expect(FrameGrabber.captureStamp(wallClock: ten, zoneOffset: nil, position: 83.7)
                == FrameStamp(dateTime: "2026:05:01 10:01:23", subsec: "700", offset: nil))
        #expect(FrameGrabber.captureStamp(wallClock: ten, zoneOffset: 8 * 3600, position: 0).offset == "+08:00")
        #expect(FrameGrabber.captureStamp(wallClock: ten, zoneOffset: -(5 * 3600 + 30 * 60), position: 0).offset == "-05:30")
        let late = wall(2026, 12, 31, 23, 59, 59) + 0.5
        #expect(FrameGrabber.captureStamp(wallClock: late, zoneOffset: nil, position: 1)
                == FrameStamp(dateTime: "2027:01:01 00:00:00", subsec: "500", offset: nil))
    }

    @Test("VT-71、VT-65：读不出拍摄时间时一项都不写；有时写进 EXIF 再读回一致，不写方向")
    func exifRoundTrip() throws {
        let none = FrameGrabber.properties(stamp: nil)
        #expect(none[kCGImagePropertyExifDictionary] == nil)
        #expect(none[kCGImagePropertyTIFFDictionary] == nil)
        #expect(none[kCGImageDestinationLossyCompressionQuality] as? Double == JPEGExporter.quality)

        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let stamp = FrameGrabber.captureStamp(wallClock: wall(2026, 11, 10, 9, 30, 18) + 0.833, zoneOffset: 8 * 3600, position: 0)
        let url = try FrameGrabber.write(try FrameGrabber.jpegData(image, stamp: stamp), named: "s.jpg", in: dir)
        let props = try properties(url)
        let exif = try #require(props[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:11:10 09:30:18")
        #expect(exif[kCGImagePropertyExifSubsecTimeOriginal] as? String == "833")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String == "+08:00")
        #expect(exif[kCGImagePropertyExifDateTimeDigitized] as? String == "2026:11:10 09:30:18")
        #expect(props[kCGImagePropertyOrientation] == nil)
        #expect(exif[kCGImagePropertyExifLensModel] == nil)
        // 一览自己读回来的拍摄时间（排序、筛选用）
        let record = CaptureReader.readImage(try MetaFixtures.item(url))
        #expect(record.wallClock == wall(2026, 11, 10, 9, 30, 18) + 0.833)
        #expect(record.zoneOffset == 8 * 3600)

        let bare = try FrameGrabber.write(try FrameGrabber.jpegData(image, stamp: nil), named: "n.jpg", in: dir)
        #expect((try properties(bare))[kCGImagePropertyExifDictionary].flatMap { ($0 as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] } == nil)
    }

    @Test("第 5 节第 1 行、VT-61：重名（不分大小写）换序号，原有文件逐字节不变；同一帧连存两次得到两个文件；不留临时文件")
    func numbering() throws {
        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("X 0-00-01.jpg")
        let second = dir.appendingPathComponent("X 0-00-01 2.JPG")
        try Data("原有的一".utf8).write(to: first)
        try Data("原有的二".utf8).write(to: second)
        let before = [try fingerprint(first), try fingerprint(second)]
        let data = Data(repeating: 7, count: 4096)
        let a = try FrameGrabber.write(data, named: "X 0-00-01.jpg", in: dir)
        let b = try FrameGrabber.write(data, named: "X 0-00-01.jpg", in: dir)
        #expect(a.lastPathComponent == "X 0-00-01 3.jpg")
        #expect(b.lastPathComponent == "X 0-00-01 4.jpg")
        #expect(a.deletingLastPathComponent().path == dir.path)
        #expect(try Data(contentsOf: a) == data)
        #expect([try fingerprint(first), try fingerprint(second)] == before)
        #expect(try everything(dir) == ["X 0-00-01 2.JPG", "X 0-00-01 3.jpg", "X 0-00-01 4.jpg", "X 0-00-01.jpg"])
    }

    @Test("第 5 节第 2 行、VT-63：只读文件夹（555）里存：只读错误，目录内容逐项不变")
    func readOnlyFolder() throws {
        let dir = try tmpFolder()
        let existing = dir.appendingPathComponent("已有.jpg")
        try Data("已有".utf8).write(to: existing)
        let before = try fingerprint(existing)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        #expect(throws: FrameGrabber.Failure.write(.notWritable)) {
            try FrameGrabber.write(Data(repeating: 1, count: 100), named: "X 0-00-01.jpg", in: dir)
        }
        #expect(try everything(dir) == ["已有.jpg"])
        #expect(try fingerprint(existing) == before)
        #expect(BrowserModel.frameSaveFailureText(.write(.notWritable)) == String(localized: "无法存为图片：这个文件夹是只读的"))
    }

    @Test("第 5 节第 2 行、VT-64：写到一半报空间不足：磁盘满的错误，目录里没有多出任何文件（含隐藏的临时文件）")
    func diskFullHalfway() throws {
        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data(repeating: 9, count: 10_000)
        #expect(throws: FrameGrabber.Failure.write(.diskFull)) {
            try FrameGrabber.write(data, named: "X 0-00-01.jpg", in: dir) { data, temp in
                try data.prefix(3000).write(to: temp)   // 写了一部分
                throw CocoaError(.fileWriteOutOfSpace)
            }
        }
        #expect(try everything(dir).isEmpty)
        // 写出来的大小不对（被截短）：同样不留文件
        #expect(throws: FrameGrabber.Failure.self) {
            try FrameGrabber.write(data, named: "X 0-00-01.jpg", in: dir) { data, temp in try data.prefix(10).write(to: temp) }
        }
        #expect(try everything(dir).isEmpty)
    }

    @Test("VT-63：错误种类到文字")
    func failureTexts() {
        #expect(BrowserModel.frameSaveFailureText(.write(.diskFull)) == String(localized: "无法存为图片：磁盘空间不足"))
        #expect(BrowserModel.frameSaveFailureText(.undecodable) == String(localized: "无法存为图片：读不出这一帧画面"))
        let reason = "原因"
        #expect(BrowserModel.frameSaveFailureText(.write(.other(reason))) == String(localized: "无法存为图片：\(reason)"))
    }

    @Test("色彩：8 位、有名字的 RGB 原样用；不是的画进 8 位 Display P3")
    func colorNormalize() throws {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let plain = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        #expect(FrameGrabber.normalized(plain) === plain)
        let wide = try #require(CGColorSpace(name: CGColorSpace.itur_2020))
        let deep = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 16, bytesPerRow: 0, space: wide,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let out = FrameGrabber.normalized(deep)
        #expect(out.bitsPerComponent == 8)
        #expect(out.colorSpace?.name == CGColorSpace.displayP3)
    }
}

@Suite("存当前画面：取帧（A11）", .serialized)
struct FrameGrabTests {
    @Test("FR6-04：拖至视频末尾取最后一帧，不退到倒数第二帧")
    func finalFrame() async throws {
        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await FrameVideo.make(FrameVideo.h264, in: dir)
        let last = try await FrameGrabber.grab(url, at: CMTime(value: 44, timescale: 30))
        let end = try await FrameGrabber.grab(url, at: CMTime(value: 45, timescale: 30))
        #expect(abs(end.seconds - last.seconds) < 0.001)
        #expect(FrameComposition.sample(end.image) == FrameComposition.sample(last.image))
    }

    @Test("VT-35：零容差取到请求的那一帧，原始尺寸")
    func exactFrame() async throws {
        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await FrameVideo.make(FrameVideo.h264, in: dir)
        let frame = try await FrameGrabber.grab(url, at: CMTime(value: 20, timescale: 30))
        #expect(frame.image.width == 160 && frame.image.height == 96)
        #expect(abs(frame.seconds - 20.0 / 30) < 0.001)
        // 帧中间：取到的是这一帧（灰度和第 20 帧相同）
        let middle = try await FrameGrabber.grab(url, at: CMTime(value: 41, timescale: 60))
        #expect(abs(middle.seconds - 41.0 / 60) < 0.02)
    }

    @Test("VT-35：竖拍的视频存出来是竖的（宽高对调）")
    func portrait() async throws {
        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await OddVideo.portrait(in: dir)
        let frame = try await FrameGrabber.grab(url, at: CMTime(value: 3, timescale: 30))
        #expect(frame.image.width == 96 && frame.image.height == 160)
    }

    @Test("实验 4 发现二：IMG_2036.mov 8.3083 秒那一帧解不出，退一帧存成功，时间用实际取到的那一帧")
    func undecodableFrameFallsBack() async throws {
        let url = MetaFixtures.sample.appendingPathComponent("IMG_2036.mov")
        let frame = try await FrameGrabber.grab(url, at: CMTime(seconds: 8.32, preferredTimescale: 600))
        #expect(frame.image.width == 1280 && frame.image.height == 720)
        #expect(frame.seconds > 8.2 && frame.seconds < 8.3084)
    }

    @Test("读不出（文件不在了）：undecodable")
    func missingFile() async throws {
        await #expect(throws: FrameGrabber.Failure.undecodable) {
            _ = try await FrameGrabber.grab(URL(fileURLWithPath: "/tmp/yilan-frame-none-\(UUID().uuidString).mov"), at: .zero)
        }
    }

    @Test("HDR（自造的 10 位 HLG）：取出来不是普通 8 位，存出来是 8 位 Display P3 的 JPEG")
    func hlgToP3() async throws {
        let dir = try tmpFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await OddVideo.hlg(in: dir)
        let frame = try await FrameGrabber.grab(url, at: CMTime(value: 2, timescale: 30))
        let image = FrameGrabber.normalized(frame.image)
        #expect(image.bitsPerComponent == 8)
        #expect(FrameGrabber.isPlain(image))
        if !FrameGrabber.isPlain(frame.image) { #expect(image.colorSpace?.name == CGColorSpace.displayP3) }
        let saved = try FrameGrabber.write(try FrameGrabber.jpegData(image, stamp: nil), named: "hlg 0-00-00.jpg", in: dir)
        let props = try properties(saved)
        #expect(props[kCGImagePropertyDepth] as? Int == 8)
        #expect((props[kCGImagePropertyProfileName] as? String)?.contains("P3") == true)
    }
}

@Suite("存当前画面：模型（A11）", .serialized)
@MainActor
struct FrameSaveModelTests {
    /// /tmp 下放一段视频（river.mp4 改名 clip.mp4）和一张照片，停在视频上、准备好
    private func setUp(_ extra: [(String, String)] = []) async throws -> (BrowserModel, URL, URL) {
        let dir = try tmpFolder([("river.mp4", "clip.mp4"), ("aurora.jpg", "aurora.jpg")] + extra)
        let m = try T5.model(dir)
        m.select(try #require(m.items.firstIndex { $0.name == "clip.mp4" }))
        try #require(await T5.waitFor { m.video.isReady })
        return (m, dir, try #require(m.current).url)
    }

    private func seek(_ m: BrowserModel, _ seconds: Double) async {
        m.video.seek(to: seconds, precise: true)
        _ = await T5.waitFor { abs((m.video.player.currentItem?.currentTime().seconds ?? 0) - seconds) < 0.01 }
    }

    private func save(_ m: BrowserModel) async throws -> URL {
        let serial = m.toast?.serial
        m.saveCurrentFrame()
        #expect(m.frameSave.busy)
        try #require(await T5.waitFor { !m.frameSave.busy && m.toast?.serial != serial })
        guard case .showFile(let url)? = m.toast?.action else {
            Issue.record("没有存好的提示条：\(m.toast?.text ?? "nil")")
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    @Test("VT-35 至 VT-39、VT-58 至 VT-62、VT-66 至 VT-68：存在视频旁边、进列表不跳、视频逐字节不变、不进撤销、同步不再提示、不合成")
    func saveBesideVideo() async throws {
        let (m, dir, video) = try await setUp()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let videoBefore = try fingerprint(video)
        let undoBefore = m.undoHistory.entries
        let countBefore = m.items.count
        await seek(m, 1.5)
        let url = try await save(m)
        #expect(url.lastPathComponent == "clip 0-00-01.jpg")
        #expect(url.deletingLastPathComponent().resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path)
        // 原始分辨率（river.mp4 是 1280 × 720）、JPEG
        let props = try properties(url)
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 1280 && props[kCGImagePropertyPixelHeight] as? Int == 720)
        // 仍停在视频上，播放状态和进度不变（VT-37）
        #expect(m.current?.url == video)
        #expect(!m.video.isPlaying)
        #expect(abs(m.video.currentTime - 1.5) < 0.05)
        // 进列表、高亮、计数加 1（VT-38）
        #expect(m.items.count == countBefore + 1)
        #expect(m.items.contains { $0.url == url })
        #expect(m.freshURLs.contains(url))
        // 提示条（VT-39）
        #expect(m.toast?.bottom == true)
        // v0.7 CW-11 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已把当前画面存为“\(url.lastPathComponent)”"))
        #expect(m.toast?.detail == String(localized: "显示"))
        // 视频本身逐字节不变、修改时间不变（VT-62）；不进撤销（VT-66）
        #expect(try fingerprint(video) == videoBefore)
        #expect(m.undoHistory.entries == undoBefore)
        // 同一帧再存一次：第二个文件（VT-61）
        let again = try await save(m)
        #expect(again.lastPathComponent == "clip 0-00-01 2.jpg")
        #expect(try everything(dir) == ["aurora.jpg", "clip 0-00-01 2.jpg", "clip 0-00-01.jpg", "clip.mp4"])
        // 文件夹同步：不当成外部新增再提示一次（VT-68）
        let toast = m.toast
        m.applySync(try FolderScanner.scan(folder: dir))
        #expect(m.toast == toast)
        // 不和视频合成一项（VT-67）
        let saved = try #require(m.allFiles.first { $0.url == url })
        #expect(m.grouping.group(for: saved) == nil)
        #expect(try fingerprint(video) == videoBefore)
    }

    @Test("VT-62：视频锁定时照常存，视频不变")
    func lockedVideo() async throws {
        let (m, dir, video) = try await setUp()
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: video.path)
        defer {
            m.video.stop()
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: video.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let before = try fingerprint(video)
        let url = try await save(m)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try fingerprint(video) == before)
    }

    @Test("VT-70：拍摄时间 = 视频拍摄时间 + 实际取到那一帧的位置，带视频的时区")
    func captureTimeFromVideo() async throws {
        let (m, dir, video) = try await setUp()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        _ = await T5.waitFor { m.captureRecords[video] != nil }
        m.captureRecords[video] = CaptureRecord(wallClock: wall(2026, 5, 1, 10, 0, 0), zoneOffset: 8 * 3600)
        await seek(m, 2.0)
        let position = try #require(m.video.player.currentItem?.currentTime().seconds)
        let url = try await save(m)
        let exif = try #require(try properties(url)[kCGImagePropertyExifDictionary] as? [CFString: Any])
        // 实际取到的那一帧的开头：不晚于播放器的时间，早不过一帧（river.mp4 约 29.97 帧）
        let text = try #require(exif[kCGImagePropertyExifDateTimeOriginal] as? String)
        #expect(text.hasPrefix("2026:05:01 10:00:0"))
        let seconds = Double(text.suffix(2)) ?? -1
        let millis = Double(exif[kCGImagePropertyExifSubsecTimeOriginal] as? String ?? "") ?? -1
        let written = seconds + millis / 1000
        #expect(written <= position + 0.002 && written > position - 0.04)
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String == "+08:00")
    }

    @Test("VT-63：只读文件夹里存：顶部警告条带「拷贝当前画面」，点了拷的是那一帧；文件夹不变、列表不变")
    func readOnlyKeepsFrameForCopy() async throws {
        let (m, dir, _) = try await setUp()
        let board = NSPasteboard(name: NSPasteboard.Name("yilan-frame-test-\(UUID().uuidString)"))
        BrowserModel.framePasteboard = board
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer {
            BrowserModel.framePasteboard = nil
            board.releaseGlobally()
            m.video.stop()
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let listing = try everything(dir)
        let count = m.items.count
        m.saveCurrentFrame()
        try #require(await T5.waitFor { !m.frameSave.busy && m.toast?.action == .copyFrame })
        #expect(m.toast?.text == String(localized: "无法存为图片：这个文件夹是只读的"))
        #expect(m.toast?.bottom == false && m.toast?.solid == true && m.toast?.tone == .warning)
        #expect(try everything(dir) == listing)
        #expect(m.items.count == count)
        m.performToastAction(.copyFrame)
        let image = try #require(NSImage(pasteboard: board))
        #expect(image.size == NSSize(width: 1280, height: 720))
        #expect(m.toast?.text == String(localized: "已拷贝当前画面"))
    }

    @Test("VT-45 至 VT-47：拷贝当前画面进剪贴板、不产生文件；读不出时剪贴板原样不动")
    func copyFrame() async throws {
        let (m, dir, _) = try await setUp()
        let board = NSPasteboard(name: NSPasteboard.Name("yilan-frame-test-\(UUID().uuidString)"))
        BrowserModel.framePasteboard = board
        defer { BrowserModel.framePasteboard = nil; board.releaseGlobally(); m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let listing = try everything(dir)
        m.copyCurrentFrame()
        try #require(await T5.waitFor { m.toast?.text == String(localized: "已拷贝当前画面") })
        #expect(NSImage(pasteboard: board)?.size == NSSize(width: 1280, height: 720))
        #expect(try everything(dir) == listing)
        // 视频被删掉、读不出：警告条，剪贴板里原来的内容不变
        board.clearContents()
        board.setString("原来的", forType: .string)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("clip.mp4"))
        m.copyCurrentFrame()
        try #require(await T5.waitFor { m.toast?.text == String(localized: "无法拷贝当前画面") })
        #expect(m.toast?.tone == .warning)
        #expect(board.string(forType: .string) == "原来的")
    }

    @Test("VT-40 至 VT-42：「显示」跳到新图片；被类型挡住先切到「全部」；被筛选挡住清除筛选")
    func showSaved() async throws {
        let (m, dir, video) = try await setUp()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        // 类型「只看视频」
        m.setFilter(.videos)
        #expect(m.current?.url == video)
        let first = try await save(m)
        #expect(!m.items.contains { $0.url == first })
        m.performToastAction(.showFile(first))
        #expect(m.filter == .all)
        #expect(m.current?.url == first)
        // 筛选条件「只看 MP4」
        m.select(try #require(m.items.firstIndex { $0.url == video }))
        try #require(await T5.waitFor { m.video.isReady && m.video.item?.url == video })
        var only = BrowseFilter()
        only.format.selected = [.mp4]
        m.setChosenFilter(only)
        #expect(m.current?.url == video)
        let second = try await save(m)
        #expect(!m.items.contains { $0.url == second })
        m.performToastAction(.showFile(second))
        #expect(!m.chosenFilter.isActive)
        #expect(m.current?.url == second)
        #expect(m.toast?.action == .restoreFilter)
    }

    @Test("VA5、VA6：快捷键取当前静帧，按住不重复；改键与清空同步到两个菜单")
    func frameShortcuts() async throws {
        let (m, dir, video) = try await setUp()
        let board = NSPasteboard(name: .init("frame-keys-\(UUID().uuidString)"))
        BrowserModel.framePasteboard = board
        defer { BrowserModel.framePasteboard = nil; board.releaseGlobally(); m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        m.keymapStore = KeymapStore(keymap: .standard, layout: layout)
        func key(_ code: UInt16, repeated: Bool = false) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift, .command], timestamp: 0,
                                          windowNumber: 0, context: nil, characters: layout.char(code),
                                          charactersIgnoringModifiers: layout.char(code), isARepeat: repeated, keyCode: code))
        }
        await seek(m, 2)
        #expect(m.handleKey(try key(1, repeated: true)))
        #expect(!m.frameSave.busy)
        #expect(m.handleKey(try key(1)))
        #expect(m.frameSave.busy)
        #expect(!m.isShortcutEnabled(.videoCopyFrame))
        try #require(await T5.waitFor { !m.frameSave.busy })
        guard case .showFile(let saved)? = m.toast?.action else { Issue.record("存帧未成功"); return }
        #expect(saved.deletingLastPathComponent() == video.deletingLastPathComponent())
        #expect(m.current?.url == video)
        let listing = try everything(dir)
        #expect(m.handleKey(try key(8)))
        #expect(!m.isShortcutEnabled(.videoSaveFrame))
        #expect(m.frameMenuItems(.more).allSatisfy { !$0.enabled })
        try #require(await T5.waitFor { NSImage(pasteboard: board) != nil })
        #expect(try everything(dir) == listing)
        // 同一主线程上紧接着一次拷贝，必定先于后台取帧结果写回。
        #expect(m.handleKey(try key(8)))
        board.clearContents()
        board.setString("较新的内容", forType: .string)
        try #require(await T5.waitFor { !m.frameSave.busy })
        #expect(board.string(forType: .string) == "较新的内容")
        let remap = Keymap(overrides: [.videoSaveFrame: [], .videoCopyFrame: [.char("k", 40, [.shift, .command])]])
        m.keymapStore = KeymapStore(keymap: remap, layout: layout)
        #expect(m.shortcutMatch(try key(8)) == nil)
        #expect(m.shortcutMatch(try key(40))?.action == .videoCopyFrame)
        for context in [FileMenuContext.single, .more] {
            let items = m.frameMenuItems(context)
            try #require(items.count == 2)
            #expect(items[0].shortcut == nil)
            #expect(items[1].shortcut == MenuShortcut(key: "k", command: true, shift: true))
        }
        m.setViewMode(.grid)
        #expect(!m.isShortcutEnabled(.videoCopyFrame))
        #expect(!m.isShortcutEnabled(.videoSaveFrame))
    }

    @Test("VT-31 至 VT-34：菜单两项只在视频的大图右键和「⋯」里；别的缩略图、图标视图、菜单栏没有；存的时候是灰的")
    func menuEntries() async throws {
        let (m, dir, _) = try await setUp()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let frameActions: [FileAction] = [.saveFrame, .copyFrame]
        #expect(m.frameMenuItems(.single).compactMap(\.action) == frameActions)
        #expect(m.frameMenuItems(.more).compactMap(\.action) == frameActions)
        let enabled = m.frameMenuItems(.single).map(\.enabled)
        #expect(enabled == [true, true])
        #expect(m.frameMenuItems(.single).map(\.title) == [String(localized: "把当前画面存为图片"), String(localized: "拷贝当前画面")])
        for context in [FileMenuContext.single, .more] {
            #expect(m.frameMenuItems(context).map(\.shortcut) == [
                m.menuShortcut(.videoSaveFrame), m.menuShortcut(.videoCopyFrame)
            ])
        }
        #expect(m.frameMenuItems(.menuBarFile).isEmpty)
        #expect(m.frameMenuItems(.menuBarView).isEmpty)
        #expect(m.frameMenuItems(.gridItem).isEmpty)
        m.frameSave.menuOnCurrent = false
        #expect(m.frameMenuItems(.single).isEmpty)
        m.frameSave.menuOnCurrent = true
        m.saveCurrentFrame()
        #expect(m.frameMenuItems(.single).allSatisfy { !$0.enabled })
        _ = await T5.waitFor { !m.frameSave.busy }
        // 照片上没有
        m.select(try #require(m.items.firstIndex { $0.name == "aurora.jpg" }))
        #expect(m.frameMenuItems(.single).isEmpty)
        #expect(m.frameMenuItems(.more).isEmpty)
    }

    @Test("VT-31、VT-32、MN-22：大图右键里在「幻灯片播放」那组下面单独一组；「⋯」里单独一组排在「移到废纸篓」上面；两个菜单键位一致")
    func menuPlacement() async throws {
        let (m, dir, _) = try await setUp()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let single = m.fileMenu(.single)
        let save = try #require(single.firstIndex { $0.action == .saveFrame })
        #expect(single[save - 2].action == .toggleSlideshow)
        #expect(single[save - 1].isSeparator)
        #expect(single[save + 1].action == .copyFrame)
        #expect(single[save + 2].isSeparator)
        #expect(single[save + 3].action == .copyTo)
        #expect(single[save].shortcut == m.menuShortcut(.videoSaveFrame))
        #expect(single[save + 1].shortcut == m.menuShortcut(.videoCopyFrame))
        let more = m.fileMenu(.more)
        let moreSave = try #require(more.firstIndex { $0.action == .saveFrame })
        #expect(more[moreSave - 1].isSeparator)
        #expect(more[moreSave + 1].action == .copyFrame)
        #expect(more[moreSave].shortcut == single[save].shortcut)
        #expect(more[moreSave + 1].shortcut == single[save + 1].shortcut)
        #expect(more[moreSave + 2].isSeparator)
        #expect(more[moreSave + 3].action == .trash)
        // 「⋯」其余各项和照片时相同（0.6 不变）
        let videoRest = more.compactMap(\.action).filter { $0 != .saveFrame && $0 != .copyFrame }
        // 图标视图、菜单栏没有（VT-33）
        for context in [FileMenuContext.menuBarFile, .gridItem] {
            #expect(!Self.flatten(m.fileMenu(context)).contains { $0.action == .saveFrame || $0.action == .copyFrame })
        }
        #expect(!m.viewMenuStageItems().contains { $0.action == .saveFrame || $0.action == .copyFrame })
        // 菜单项转到存当前画面（perform）
        m.perform(.saveFrame)
        #expect(m.frameSave.busy)
        _ = await T5.waitFor { !m.frameSave.busy }
        m.select(try #require(m.items.firstIndex { $0.name == "aurora.jpg" }))
        #expect(m.fileMenu(.more).compactMap(\.action) == videoRest)
    }

    @Test("VT-33：缩略图栏里右键别的视频没有这两项；右键当前这一段视频有；菜单拼好后恢复，大图右键照常有")
    func stripContextMenu() async throws {
        let (m, dir, _) = try await setUp([("river.mp4", "other.mp4")])
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let here = try #require(m.currentIndex)
        let onCurrent = m.stripContextMenu(at: here)
        #expect(onCurrent.contains { $0.action == .saveFrame })
        #expect(m.frameSave.menuOnCurrent)
        let other = try #require(m.items.firstIndex { $0.name == "other.mp4" })
        let onOther = m.stripContextMenu(at: other)
        #expect(m.currentIndex == other)   // 先切过去（spec M2-01）
        #expect(!onOther.contains { $0.action == .saveFrame || $0.action == .copyFrame })
        #expect(m.frameSave.menuOnCurrent)
        // 切过去之后，大图上右键这一段有（准备好前是灰的）
        #expect(m.fileMenu(.single).contains { $0.action == .saveFrame })
    }

    private static func flatten(_ items: [FileMenuItem]) -> [FileMenuItem] {
        items.flatMap { [$0] + flatten($0.submenu ?? []) }
    }
}

