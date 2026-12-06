import Foundation
import ImageIO
import Testing
@testable import Yilan

// v0.7 B3：读一个文件的拍摄信息（技术方案第三部分 3.1.1、3.1.2、第 5 节、第 7 节 CaptureReaderTests）。
// 纯函数直接喂字典；真实文件用 app/Fixtures 里的公开授权素材（RAW 样张只在维护者本机，没有时跳过），视频在测试里现造

/// 「年-月-日 时:分:秒」当成 GMT 的秒数
private func gmt(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int) -> Double {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!.timeIntervalSince1970
}

private func mediaItem(_ url: URL) throws -> MediaItem { try MetaFixtures.item(url) }

private func approx(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.0005 } ?? false }

@Suite("拍摄信息：纯函数（B3）")
struct CaptureReaderPureTests {
    @Test("wallClock(exif:subsec:)：两位、三位、六位、没有亚秒；0000 年、格式不对返回 nil")
    func exifWallClock() {
        let base = gmt(2026, 10, 14, 11, 20, 36)
        #expect(CaptureReader.wallClock(exif: "2026:10:14 11:20:36", subsec: nil) == base)
        #expect(approx(CaptureReader.wallClock(exif: "2026:10:14 11:20:36", subsec: "750"), base + 0.75))
        #expect(approx(CaptureReader.wallClock(exif: "2026:10:14 11:20:36", subsec: "89"), base + 0.89))
        #expect(approx(CaptureReader.wallClock(exif: "2026:10:14 11:20:36", subsec: "063"), base + 0.063))
        #expect(approx(CaptureReader.wallClock(exif: "2026:10:14 11:20:36", subsec: "178072"), base + 0.178072))
        #expect(CaptureReader.wallClock(exif: "2026:10:14 11:20:36", subsec: "") == base)
        #expect(CaptureReader.wallClock(exif: "2026:10:14 11:20:36\u{0}", subsec: "  ") == base)   // 结尾 NUL
        #expect(CaptureReader.wallClock(exif: "2026-10-14T11:20:36", subsec: nil) == base)
        #expect(CaptureReader.wallClock(exif: "1970:01:01 00:00:00", subsec: nil) == 0)
        #expect(CaptureReader.wallClock(exif: "2000:02:29 23:59:59", subsec: nil) == gmt(2000, 2, 29, 23, 59, 59))
        for bad in ["0000:00:00 00:00:00", "2026:13:14 11:20:36", "2026:10:14 24:00:00", "2026:10:14", "", "    ",
                    "2026/10/14 11:20:36", "abcd:10:14 11:20:36", "2026:10:00 11:20:36"] {
            #expect(CaptureReader.wallClock(exif: bad, subsec: "5") == nil, "\(bad)")
        }
    }

    @Test("wallClock(of:zone:)：修改时间换到同一刻度（加那一刻的时区偏移）")
    func modifiedWallClock() {
        let instant = Date(timeIntervalSince1970: gmt(2026, 10, 14, 8, 0, 0))
        #expect(CaptureReader.wallClock(of: instant, zone: TimeZone(identifier: "Asia/Shanghai")!) == gmt(2026, 10, 14, 16, 0, 0))
        #expect(CaptureReader.wallClock(of: instant, zone: TimeZone(identifier: "America/New_York")!) == gmt(2026, 10, 14, 4, 0, 0))
        // 夏令时按那一刻算：1 月纽约是 -5
        let winter = Date(timeIntervalSince1970: gmt(2026, 1, 14, 8, 0, 0))
        #expect(CaptureReader.wallClock(of: winter, zone: TimeZone(identifier: "America/New_York")!) == gmt(2026, 1, 14, 3, 0, 0))
    }

    @Test("时区偏移：EXIF 的 ±HH:MM、视频原文结尾的 ±HHMM；Z、没有偏移、不合理的返回 nil")
    func offsets() {
        #expect(CaptureReader.zoneOffset("+08:00") == 28_800)
        #expect(CaptureReader.zoneOffset("-05:00") == -18_000)
        #expect(CaptureReader.zoneOffset("+05:45") == 20_700)
        #expect(CaptureReader.zoneOffset("+0530") == 19_800)
        #expect(CaptureReader.zoneOffset("   ") == nil)
        #expect(CaptureReader.zoneOffset("+15:00") == nil)
        #expect(CaptureReader.zoneOffset("08:00") == nil)
        #expect(CaptureReader.isoZoneOffset("2026-10-14T16:02:12+0800") == 28_800)
        #expect(CaptureReader.isoZoneOffset("2026-10-14T16:02:12-05:00") == -18_000)
        #expect(CaptureReader.isoZoneOffset("2026-10-14T16:02:12.250+0000") == 0)
        #expect(CaptureReader.isoZoneOffset("2026-10-14T16:02:12Z") == nil)
        #expect(CaptureReader.isoZoneOffset("2026-10-14T16:02:12") == nil)
        #expect(CaptureReader.isoZoneOffset("2026-10-14") == nil)
    }

    @Test("clean：去首尾空白和结尾的 NUL；空的是 nil")
    func clean() {
        #expect(CaptureReader.clean("OM Digital Solutions   ") == "OM Digital Solutions")
        #expect(CaptureReader.clean("  PENTAX K-3 Mark III             ") == "PENTAX K-3 Mark III")
        #expect(CaptureReader.clean("Canon\u{0}\u{0}") == "Canon")
        #expect(CaptureReader.clean("   ") == nil)
        #expect(CaptureReader.clean(nil) == nil)
    }

    @Test("record(imageProperties:)：尾部空格的厂商型号、等效焦距优先、方向 5–8 宽高互换、实况标记；只取 DateTimeOriginal")
    func imageProperties() {
        let props: [CFString: Any] = [
            kCGImagePropertyPixelWidth: 6000, kCGImagePropertyPixelHeight: 4000, kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "RICOH IMAGING COMPANY, LTD.     ",
                                             kCGImagePropertyTIFFModel: "PENTAX K-3 Mark III             "],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2022:08:03 20:56:05",
                                             kCGImagePropertyExifSubsecTimeOriginal: "750",
                                             kCGImagePropertyExifOffsetTimeOriginal: "+09:00",
                                             kCGImagePropertyExifLensModel: "HD PENTAX-DA 16-50mm ",
                                             kCGImagePropertyExifFocalLength: 31, kCGImagePropertyExifFocalLenIn35mmFilm: 47],
            kCGImagePropertyMakerAppleDictionary: ["17": "6F8C3895-A4E6-4B26-9564-8ACE285F9659"],
        ]
        let r = CaptureReader.record(imageProperties: props)
        #expect(r.make == "RICOH IMAGING COMPANY, LTD." && r.model == "PENTAX K-3 Mark III")
        #expect(r.camera == "RICOH IMAGING COMPANY, LTD. PENTAX K-3 Mark III")
        #expect(r.lens == "HD PENTAX-DA 16-50mm")
        #expect(r.focalLength == 47)
        #expect(approx(r.wallClock, gmt(2022, 8, 3, 20, 56, 5) + 0.75))
        #expect(r.zoneOffset == 32_400)
        #expect(r.displayWidth == 4000 && r.displayHeight == 6000)
        #expect(r.livePhotoID == "6F8C3895-A4E6-4B26-9564-8ACE285F9659")

        // 等效焦距是 0：用实际焦距；都没有：nil。没有 DateTimeOriginal 时不拿 DateTimeDigitized 顶替，也不记时区
        let other: [CFString: Any] = [
            kCGImagePropertyPixelWidth: 1000, kCGImagePropertyPixelHeight: 1040, kCGImagePropertyOrientation: 3,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeDigitized: "2019-05-31T14:59:00",
                                             kCGImagePropertyExifOffsetTimeOriginal: "+02:00",
                                             kCGImagePropertyExifFocalLength: 4.67, kCGImagePropertyExifFocalLenIn35mmFilm: 0],
        ]
        let o = CaptureReader.record(imageProperties: other)
        #expect(o.wallClock == nil && o.zoneOffset == nil)
        #expect(o.focalLength == 4.67)
        #expect(o.make == nil && o.camera == nil && o.lens == nil && o.livePhotoID == nil)
        #expect(o.displayWidth == 1000 && o.displayHeight == 1040)
        #expect(CaptureReader.record(imageProperties: [:]) == CaptureRecord())
    }

    @Test("镜头名和信息面板同一种写法：iPhone 的镜头去掉重复的机型")
    func lensLikeInfoPanel() {
        let props: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 12 Pro"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: "iPhone 12 Pro back triple camera 4.2mm f/1.6"],
        ]
        let r = CaptureReader.record(imageProperties: props)
        #expect(r.camera == "iPhone 12 Pro" && r.lens == "back triple camera 4.2mm f/1.6")
        var meta = MetadataReader.basic(MediaItem(url: URL(fileURLWithPath: "/x.jpg"), format: .standard, fileSize: 1, modificationDate: .now))
        MetadataReader.apply(imageProperties: props, to: &meta)
        #expect(meta.capture?.camera == r.camera && meta.capture?.lens == r.lens)
    }

    @Test("只有 HEIC / HEIF 调主图下标；RAW、JPEG、PNG 直接读第 0 张")
    func primaryIndexOnlyForHEIC() {
        var calls = 0
        func index(_ name: String) -> Int {
            let url = URL(fileURLWithPath: "/tmp/\(name)")
            let item = MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1, modificationDate: .now)
            return CaptureReader.imageIndex(for: item) { calls += 1; return 2 }
        }
        for name in ["a.NEF", "a.CR3", "a.DNG", "a.ARW", "a.RAF", "a.jpg", "a.png", "a.tif", "a.gif"] {
            #expect(index(name) == 0)
        }
        #expect(calls == 0)
        for name in ["a.heic", "a.HEIF", "a.hif"] { #expect(index(name) == 2) }
        #expect(calls == 3)
    }

    @Test("record(videoCreation:…)：带时区用拍摄地时间、不带用本机时区；竖拍宽高互换；视频没有镜头和焦距")
    func videoRecord() {
        let instant = Date(timeIntervalSince1970: gmt(2026, 10, 14, 8, 2, 12))
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        let rotate = CGAffineTransform(rotationAngle: .pi / 2)
        let zoned = CaptureReader.record(videoCreation: instant, creationString: "2026-10-14T16:02:12+0800", make: "Apple ",
                                         model: "iPhone 15 Pro", contentID: "ABC", naturalSize: CGSize(width: 1920, height: 1080),
                                         transform: rotate, localZone: TimeZone(identifier: "America/New_York")!)
        #expect(zoned.wallClock == gmt(2026, 10, 14, 16, 2, 12) && zoned.zoneOffset == 28_800)
        #expect(zoned.make == "Apple" && zoned.camera == "iPhone 15 Pro" && zoned.livePhotoID == "ABC")
        #expect(zoned.displayWidth == 1080 && zoned.displayHeight == 1920)
        #expect(zoned.lens == nil && zoned.focalLength == nil)
        for string in [nil, "2026-10-14T08:02:12Z", "2026-10-14T08:02:12"] as [String?] {
            let plain = CaptureReader.record(videoCreation: instant, creationString: string, make: nil, model: nil, contentID: nil,
                                             naturalSize: CGSize(width: 1280, height: 720), transform: .identity, localZone: shanghai)
            #expect(plain.wallClock == gmt(2026, 10, 14, 16, 2, 12) && plain.zoneOffset == nil, "\(String(describing: string))")
            #expect(plain.displayWidth == 1280 && plain.displayHeight == 720)
        }
        let none = CaptureReader.record(videoCreation: nil, creationString: "2026-10-14T16:02:12+0800", make: nil, model: nil,
                                        contentID: nil, naturalSize: .zero, transform: .identity, localZone: shanghai)
        #expect(none == CaptureRecord())
    }

    @Test("源码扫描：CaptureIndex.swift 里没有会写文件的接口")
    func readOnlySource() throws {
        let file = try #require(try T5.sources().first { $0.path == "Metadata/CaptureIndex.swift" })
        for banned in ["CGImageDestination", "write(", "createFile", "removeItem", "moveItem", "copyItem", "replaceItem"] {
            #expect(!file.lines.contains { $0.contains(banned) }, "\(banned)")
        }
    }
}

@Suite("拍摄信息：读真实文件（B3）")
struct CaptureReaderFileTests {
    private struct Expect {
        var make: String?
        var model: String?
        var camera: String?
        var lens: String?
        var focal: Double?
        var wall: Double?
        var zone: Int?
        var size: (Int, Int)?
        var live: String?
    }

    private static let samples: [String: Expect] = [
        "IMG_2052.jpg": Expect(make: "Apple", model: "iPhone 11 Pro", camera: "iPhone 11 Pro", lens: "back triple camera 1.54mm f/2.4",
                               focal: 14, wall: gmt(2020, 8, 1, 9, 12, 12) + 0.063, zone: 7200, size: (4032, 3024),
                               live: "6F8C3895-A4E6-4B26-9564-8ACE285F9659"),
        "aurora.jpg": Expect(make: "Google", model: "Pixel 4a", camera: "Google Pixel 4a", focal: 27,
                             wall: gmt(2024, 10, 10, 22, 54, 2) + 0.155, zone: 7200, size: (4032, 3024)),
        "IMG_2031.heic": Expect(make: "OnePlus", model: "ONEPLUS A6003", camera: "ONEPLUS A6003", focal: 25,
                                wall: gmt(2019, 7, 23, 20, 14, 45) + 0.178072, size: (4608, 3456)),
        "IMG_2035.heic": Expect(focal: 4.67, wall: gmt(2018, 11, 1, 14, 5, 16) + 0.413822, size: (4032, 3024)),
        "IMG_2034.jpg": Expect(size: (2400, 1800)),
        "harbor_night.png": Expect(size: (1600, 1200)),
        "gears.gif": Expect(size: (800, 450)),
        "old_scan.bmp": Expect(size: (1400, 854)),
        "scan_003.tif": Expect(size: (1920, 1080)),
        "broken.jpg": Expect(),
        "mountains.svg": Expect(),
    ]

    /// 维护者本机的 RAW 样张（app/Fixtures/raw，不进仓库）。时区一律 nil
    private static let raws: [String: Expect] = [
        "_DSC0009.ARW": Expect(make: "SONY", model: "ILCE-7M3", camera: "SONY ILCE-7M3", lens: "FE 16-35mm F2.8 GM", focal: 32,
                               wall: gmt(2018, 3, 13, 16, 38, 13), size: (6000, 4000)),
        "AFXT2720.RAF": Expect(make: "FUJIFILM", model: "X-T3", camera: "FUJIFILM X-T3", lens: "XF35mmF2 R WR", focal: 53,
                               wall: gmt(2018, 9, 25, 16, 54, 3), size: (6240, 4160)),
        "DSC_0750.NEF": Expect(make: "NIKON CORPORATION", model: "NIKON Z 6", camera: "NIKON Z 6", lens: "NIKKOR Z 24-70mm f/4 S",
                               focal: 52, wall: gmt(2019, 11, 29, 17, 13, 55) + 0.99, size: (6048, 4024)),
        "IMG_1361.DNG": Expect(make: "Apple", model: "iPhone 12 Pro", camera: "iPhone 12 Pro", lens: "back triple camera 4.2mm f/1.6",
                               focal: 26, wall: gmt(2020, 12, 29, 14, 24, 45) + 0.7, size: (3024, 4032)),   // 方向 6：转正
        "IMG_6310.CR3": Expect(make: "Canon", model: "Canon EOS R10", camera: "Canon EOS R10",
                               lens: "150-600mm F5-6.3 DG OS HSM | Contemporary 015", focal: 600,
                               wall: gmt(2025, 5, 5, 17, 15, 8) + 0.89, size: (6000, 4000)),
    ]

    private static func check(_ r: CaptureRecord, _ e: Expect, _ name: String) {
        #expect(r.make == e.make && r.model == e.model && r.camera == e.camera, "\(name) \(r)")
        #expect(r.lens == e.lens && r.focalLength == e.focal, "\(name) \(r)")
        if let wall = e.wall { #expect(approx(r.wallClock, wall), "\(name) \(r)") } else { #expect(r.wallClock == nil, "\(name)") }
        #expect(r.zoneOffset == e.zone && r.livePhotoID == e.live, "\(name) \(r)")
        #expect(r.displayWidth == e.size?.0 && r.displayHeight == e.size?.1, "\(name) \(r)")
    }

    @Test("仓库素材：JPEG、HEIC、PNG、GIF、BMP、TIFF、损坏的 JPEG、SVG")
    func samples() async throws {
        for (name, expect) in Self.samples {
            let r = await CaptureReader.read(try mediaItem(MetaFixtures.sample.appendingPathComponent(name)))
            Self.check(r, expect, name)
        }
    }

    @Test("各家 RAW（本机样张，没有时跳过）：厂商型号、镜头、焦距、只取 DateTimeOriginal、时区 nil、方向转正")
    func raws() async throws {
        let present = Set(MetaFixtures.rawSamples)
        for (name, expect) in Self.raws where present.contains(name) {
            let r = await CaptureReader.read(try mediaItem(MetaFixtures.raw.appendingPathComponent(name)))
            Self.check(r, expect, name)
        }
    }

    @Test("仓库里的两段视频：没有拍摄时间和相机，宽高读得出")
    func sampleVideos() async throws {
        for name in ["IMG_2036.mov", "river.mp4"] {
            let r = await CaptureReader.read(try mediaItem(MetaFixtures.sample.appendingPathComponent(name)))
            #expect(r.make == nil && r.camera == nil && r.lens == nil && r.focalLength == nil && r.livePhotoID == nil, "\(name)")
            #expect((r.displayWidth ?? 0) > 0 && (r.displayHeight ?? 0) > 0, "\(name)")
        }
    }

    @Test("现造的视频：带时区（MOV +0800、MP4 -0500）用拍摄地时间；Z 按本机时区；竖拍转正；实况标记")
    func generatedVideos() async throws {
        let dir = try CaptureFixtures.folder()
        let zoned = dir.appendingPathComponent("IMG_1.MOV")
        try await CaptureFixtures.movie(at: zoned, creation: "2026-10-14T16:02:12+0800", make: "Apple ", model: "iPhone 15 Pro",
                                        contentID: "A1B2-C3", rotated: true)
        let r = await CaptureReader.read(try mediaItem(zoned))
        #expect(r.wallClock == gmt(2026, 10, 14, 16, 2, 12) && r.zoneOffset == 28_800)
        #expect(r.make == "Apple" && r.model == "iPhone 15 Pro" && r.camera == "iPhone 15 Pro" && r.livePhotoID == "A1B2-C3")
        #expect(r.displayWidth == 48 && r.displayHeight == 64)
        #expect(r.lens == nil && r.focalLength == nil)

        let ny = dir.appendingPathComponent("NY.mp4")
        try await CaptureFixtures.movie(at: ny, creation: "2026-10-14T16:02:12-0500")
        let n = await CaptureReader.read(try mediaItem(ny))
        #expect(n.wallClock == gmt(2026, 10, 14, 16, 2, 12) && n.zoneOffset == -18_000)

        let utc = dir.appendingPathComponent("CAM.MOV")
        try await CaptureFixtures.movie(at: utc, creation: "2026-10-14T08:02:12Z", make: "SomeCam", model: "X1")
        let u = await CaptureReader.read(try mediaItem(utc))
        let instant = Date(timeIntervalSince1970: gmt(2026, 10, 14, 8, 2, 12))
        #expect(u.wallClock == CaptureReader.wallClock(of: instant) && u.zoneOffset == nil)
        #expect(u.camera == "SomeCam X1" && u.livePhotoID == nil)
    }

    @Test("信息面板和索引同一个时间：带时区的视频显示拍摄地时间，不带的按本机时区（和 0.6 相同）")
    func infoPanelVideoTime() async throws {
        let dir = try CaptureFixtures.folder()
        let ny = dir.appendingPathComponent("NY.MOV")
        try await CaptureFixtures.movie(at: ny, creation: "2026-10-14T16:02:12-0500", make: "Apple", model: "iPhone 15 Pro")
        let meta = await MetadataReader.read(try mediaItem(ny))
        #expect(meta.capture?.date == "2026-10-14 16:02")
        #expect(meta.capture?.camera == "iPhone 15 Pro")
        let record = await CaptureReader.read(try mediaItem(ny))
        #expect(meta.capture?.date == record.wallClock.map(InfoFormat.wallClockDate))

        let plain = dir.appendingPathComponent("CAM.MOV")
        try await CaptureFixtures.movie(at: plain, creation: "2026-10-14T08:02:12Z")
        let local = await MetadataReader.read(try mediaItem(plain))
        #expect(local.capture?.date == InfoFormat.captureDate(Date(timeIntervalSince1970: gmt(2026, 10, 14, 8, 2, 12))))
    }

    @Test("现造的 JPEG：亚秒、时区、方向 6、等效焦距；读得出的 DateTimeDigitized 不顶替")
    func generatedJPEG() async throws {
        let dir = try CaptureFixtures.folder()
        let a = dir.appendingPathComponent("a.jpg")
        try CaptureFixtures.jpeg(at: a, width: 40, height: 30, orientation: 6, make: "OM Digital Solutions   ", model: "OM-3            ",
                                 original: "2025:05:04 08:36:50", subsec: "30", offset: "+08:00", lens: "M.Zuiko 12-40mm",
                                 focal: 12, focal35: 24)
        let r = await CaptureReader.read(try mediaItem(a))
        #expect(r.make == "OM Digital Solutions" && r.model == "OM-3" && r.camera == "OM-3", "\(r)")   // 型号里已经带了厂商名
        #expect(approx(r.wallClock, gmt(2025, 5, 4, 8, 36, 50) + 0.3) && r.zoneOffset == 28_800)
        #expect(r.lens == "M.Zuiko 12-40mm" && r.focalLength == 24, "\(r)")
        #expect(r.displayWidth == 30 && r.displayHeight == 40)

        let b = dir.appendingPathComponent("b.jpg")
        try CaptureFixtures.jpeg(at: b, digitized: "2025:05:04 08:36:50", focal: 50)
        let s = await CaptureReader.read(try mediaItem(b))
        #expect(s.wallClock == nil && s.focalLength == 50 && s.displayWidth == 40 && s.displayHeight == 30)
    }

    @Test("读取前后所有文件不变：内容、大小、修改时间、目录里的文件名（FL-02）")
    func readingLeavesFilesUntouched() async throws {
        let dir = try MetaFixtures.copy(Self.samples.keys.sorted() + ["IMG_2036.mov", "river.mp4", "notes.txt"])
        for name in MetaFixtures.rawSamples {
            try FileManager.default.copyItem(at: MetaFixtures.raw.appendingPathComponent(name), to: dir.appendingPathComponent(name))
        }
        try await CaptureFixtures.movie(at: dir.appendingPathComponent("IMG_9.MOV"), creation: "2026-10-14T16:02:12+0800", contentID: "X")
        try Data().write(to: dir.appendingPathComponent("empty.NEF"))
        try Data(repeating: 7, count: 4096).write(to: dir.appendingPathComponent("garbage.CR3"))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let before = try T5.snapshot(dir)
        for name in names {
            let url = dir.appendingPathComponent(name)
            guard SupportedFormats.format(forExtension: url.pathExtension) != nil else { continue }
            _ = await CaptureReader.read(try mediaItem(url))
        }
        #expect(try T5.snapshot(dir) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == names)
        // 0 字节和乱码的 RAW：空记录，不出错
        #expect(await CaptureReader.read(try mediaItem(dir.appendingPathComponent("empty.NEF"))) == CaptureRecord())
        #expect(await CaptureReader.read(try mediaItem(dir.appendingPathComponent("garbage.CR3"))) == CaptureRecord())
    }
}

/// 读 1,000 个文件要多久（技术方案附录实验 1 的方法：APFS 克隆出新文件 = 冷，同一批再读 = 热；4 路并发）。
/// 默认跳过；手动开：TEST_RUNNER_YILAN_CAPTURE_PERF=1 scripts/run-tests.sh -only-testing:YilanTests/CaptureReadPerformanceTests
@Suite("拍摄信息：1,000 个文件的读取时间（手动开）", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["YILAN_CAPTURE_PERF"] != nil))
struct CaptureReadPerformanceTests {
    /// 用素材轮流克隆出 count 个文件
    private static func folder(_ sources: [URL], count: Int) throws -> (URL, [MediaItem]) {
        let dir = try CaptureFixtures.folder()
        var items: [MediaItem] = []
        for i in 0..<count {
            let source = sources[i % sources.count]
            let url = dir.appendingPathComponent(String(format: "F%05d.", i) + source.pathExtension)
            try FileManager.default.copyItem(at: source, to: url)   // APFS 上是克隆，不在系统的文件缓存里
            items.append(try MetaFixtures.item(url))
        }
        return (dir, items)
    }

    /// lanes 路并发读完，返回秒数
    private static func readAll(_ items: [MediaItem], lanes: Int) async -> (seconds: Double, withCamera: Int) {
        let start = ContinuousClock.now
        let counts = await withTaskGroup(of: Int.self) { group in
            for lane in 0..<lanes {
                group.addTask {
                    var n = 0
                    for i in stride(from: lane, to: items.count, by: lanes) {
                        if await CaptureReader.read(items[i]).camera != nil { n += 1 }
                    }
                    return n
                }
            }
            return await group.reduce(0, +)
        }
        let d = ContinuousClock.now - start
        return (Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18, counts)
    }

    private static func measure(_ label: String, _ sources: [URL]) async throws {
        try #require(!sources.isEmpty)
        for lanes in [4, 1] {
            let (dir, items) = try folder(sources, count: 1000)
            defer { try? FileManager.default.removeItem(at: dir) }
            let cold = await readAll(items, lanes: lanes)
            let warm = await readAll(items, lanes: lanes)
            #expect(cold.withCamera == warm.withCamera)
            print(String(format: "CAPTURE-PERF %@ 1000 个，%d 路：冷 %.3f 秒，热 %.3f 秒（读出相机的 %d 个）",
                         label, lanes, cold.seconds, warm.seconds, cold.withCamera))
        }
    }

    @Test("1,000 JPEG（带相机 EXIF 的 IMG_2052、aurora 轮流）")
    func jpeg1000() async throws {
        try await Self.measure("JPEG", ["IMG_2052.jpg", "aurora.jpg"].map { MetaFixtures.sample.appendingPathComponent($0) })
    }

    @Test("1,000 RAW（本机样张轮流：ARW、RAF、NEF、DNG、CR3）")
    func raw1000() async throws {
        try await Self.measure("RAW", MetaFixtures.rawSamples.map { MetaFixtures.raw.appendingPathComponent($0) })
    }

    @Test("1,000 混合（JPEG、HEIC、PNG、RAW、视频）")
    func mixed1000() async throws {
        let sample = ["IMG_2052.jpg", "aurora.jpg", "IMG_2031.heic", "harbor_night.png", "IMG_2036.mov", "river.mp4"]
            .map { MetaFixtures.sample.appendingPathComponent($0) }
        try await Self.measure("混合", sample + MetaFixtures.rawSamples.map { MetaFixtures.raw.appendingPathComponent($0) })
    }
}
