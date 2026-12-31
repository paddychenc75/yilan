import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 C5：合成的一项怎么显示——角标、信息行、信息面板、拷贝信息、选中合计（spec PR-49 至 PR-82、PR-149、PR-206 至 PR-209）

private let dir = URL(fileURLWithPath: "/tmp/yilan-pair-display")

private func file(_ name: String, size: Int64 = 1000) -> MediaItem {
    let url = dir.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: size,
                     modificationDate: Date(timeIntervalSince1970: 1_000))
}

private func group(_ shown: String, _ other: String, kind: GroupKind, shownSize: Int64 = 18_400_000,
                   otherSize: Int64 = 61_200_000) -> ItemGroup {
    ItemGroup(kind: kind, shown: file(shown, size: shownSize), other: file(other, size: otherSize), state: .candidate)
}

private func image() throws -> CGImage {
    try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
}

private func en(_ key: String, _ args: CVarArg...) throws -> String {
    let bundle = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
    let format = bundle.localizedString(forKey: key, value: nil, table: nil)
    return String(format: format, locale: Locale(identifier: "en"), arguments: args)
}

@Suite("合成的一项的显示：纯函数（C5）")
struct PairDisplayTests {
    @Test("PR-49、PR-50、PR-300：合成的一项角标优先；缩略图没出来不画；显示 RAW 的实况照片也不出黄色「预览」")
    func badges() throws {
        let thumb = Thumbnail(image: try image(), duration: nil)
        let rawJ = group("A.JPG", "A.ARW", kind: .rawPlusJPEG), rawH = group("B.HIF", "B.NEF", kind: .rawPlusJPEG)
        let live = group("C.HEIC", "C.MOV", kind: .livePhoto), rawLive = group("D.DNG", "D.MOV", kind: .livePhoto)
        #expect(TypeBadge.pair(of: rawJ) == .rawPlus(heif: false) && TypeBadge.pair(of: rawH) == .rawPlus(heif: true))
        #expect(TypeBadge.pair(of: live) == .live)
        #expect(TypeBadge.make(for: rawJ.shown, thumbnail: thumb, previewSeen: false, pair: .rawPlus(heif: false)) == .rawPlus(heif: false))
        #expect(TypeBadge.make(for: rawLive.shown, thumbnail: Thumbnail(image: try image(), duration: nil, isCameraPreview: true),
                               previewSeen: true, pair: .live) == .live)
        #expect(TypeBadge.make(for: rawJ.shown, thumbnail: nil, previewSeen: false, pair: .rawPlus(heif: false)) == nil)
        #expect(TypeBadge.make(for: rawJ.shown, thumbnail: Thumbnail(image: nil, duration: nil), previewSeen: false, pair: .live) == nil)
        // 没有分组：和 0.6 一样
        #expect(TypeBadge.make(for: rawJ.other, thumbnail: thumb, previewSeen: false) == .raw)
    }

    @Test("PR-54、PR-298：格式段「RAW + JPEG」「RAW + HEIF」「实况 · HEIF」「实况 · RAW」")
    func formatSegment() {
        #expect(PairSummary.formatSegment(group("A.JPG", "A.ARW", kind: .rawPlusJPEG)) == "RAW + JPEG")
        #expect(PairSummary.formatSegment(group("A.heic", "A.ARW", kind: .rawPlusJPEG)) == "RAW + HEIF")
        #expect(PairSummary.formatSegment(group("C.HEIC", "C.MOV", kind: .livePhoto)) == T5.ui("实况 · HEIF", "Live · HEIF"))
        #expect(PairSummary.formatSegment(group("C.JPG", "C.MOV", kind: .livePhoto)) == T5.ui("实况 · JPEG", "Live · JPEG"))
        #expect(PairSummary.formatSegment(group("D.DNG", "D.MOV", kind: .livePhoto)) == T5.ui("实况 · RAW", "Live · RAW"))
    }

    @Test("PR-74 至 PR-78、PR-80：标题下的小字、两行的类型和顺序、合计、说明、拷贝信息一行")
    func summary() {
        let raw = PairSummary(group: group("DSC_0812.JPG", "DSC_0812.ARW", kind: .rawPlusJPEG), protected: [])
        // v0.7 CW-42 文案统一，负责人 2026-12-08 同意
        #expect(raw.subtitle == T5.ui("照片 · RAW + JPEG", "Photo · RAW + JPEG"))
        #expect(raw.files.map(\.label) == ["JPEG", "RAW"] && raw.files.map(\.item.name) == ["DSC_0812.JPG", "DSC_0812.ARW"])
        #expect(raw.totalBytes == 79_600_000 && raw.totalText == T5.ui("共 \(Formatting.fileSize(79_600_000))", "\(Formatting.fileSize(79_600_000)) total"))
        #expect(raw.note == T5.ui("显示的是 JPEG。删除、移动、复制到文件夹时两个文件一起走。", "Showing the JPEG. Both files are deleted, moved, or copied to a folder together."))
        #expect(raw.copyLine == T5.ui("文件：DSC_0812.JPG（\(Formatting.fileSize(18_400_000))）、DSC_0812.ARW（\(Formatting.fileSize(61_200_000))）", "Files: DSC_0812.JPG (\(Formatting.fileSize(18_400_000))), DSC_0812.ARW (\(Formatting.fileSize(61_200_000)))"))
        #expect(raw.protectionText == nil)
        let heif = PairSummary(group: group("DSC_0842.HIF", "DSC_0842.ARW", kind: .rawPlusJPEG), protected: [])
        // v0.7 CW-42 文案统一，负责人 2026-12-08 同意
        #expect(heif.subtitle == T5.ui("照片 · RAW + HEIF", "Photo · RAW + HEIF") && heif.files[0].label == "HEIF")
        #expect(heif.note == T5.ui("显示的是 HEIF。删除、移动、复制到文件夹时两个文件一起走。", "Showing the HEIF. Both files are deleted, moved, or copied to a folder together."))
        let live = PairSummary(group: group("IMG_2034.HEIC", "IMG_2034.MOV", kind: .livePhoto), protected: [])
        // v0.7 CW-42 文案统一，负责人 2026-12-08 同意
        #expect(live.subtitle == T5.ui("照片 · 实况照片", "Photo · Live Photo") && live.files.map(\.label) == [T5.ui("照片", "Photo"), T5.ui("视频", "Video")])
        #expect(live.files[1].isVideo && !live.files[0].isVideo)
        #expect(live.note == T5.ui("显示的是照片。删除、移动、复制到文件夹时两个文件一起走。", "Showing the photo. Both files are deleted, moved, or copied to a folder together."))
    }

    @Test("PR-208：保护一行写明哪个文件锁定；两个都锁定另一种写法")
    func protection() {
        let g = group("DSC_0815.JPG", "DSC_0815.ARW", kind: .rawPlusJPEG)
        #expect(PairSummary(group: g, protected: [g.other.url]).protectionText == T5.ui("已保护（DSC_0815.ARW 已锁定）", "Protected (DSC_0815.ARW is locked)"))
        #expect(PairSummary(group: g, protected: [g.shown.url]).protectionText == T5.ui("已保护（DSC_0815.JPG 已锁定）", "Protected (DSC_0815.JPG is locked)"))
        #expect(PairSummary(group: g, protected: [g.shown.url, g.other.url]).protectionText == T5.ui("已保护（两个文件都已锁定）", "Protected (both files are locked)"))
        let s = PairSummary(group: g, protected: [g.other.url])
        #expect(s.files.map(\.locked) == [false, true])
    }

    @Test("实况小视频的时长：一位小数加单位")
    func seconds() {
        #expect(PairFormatting.seconds(2.83, locale: Locale(identifier: "zh-Hans")) == T5.ui("2.8 秒", "2.8 s"))
    }

    @Test("文案表的英文：格式段、小字、说明、保护、拷贝信息、星级不一致（1 星单数）")
    func english() throws {
        #expect(try en("实况 · %@", "HEIF") == "Live · HEIF")
        #expect(try en("badge.live") == "LIVE")
        // v0.7 CW-42 文案统一，负责人 2026-12-08 同意
        #expect(try en(T5.ui("照片 · 实况照片", "Photo · Live Photo")) == "Photo · Live Photo")
        #expect(try en("这一项的两个文件") == "Files in This Item")
        #expect(try en("共 %@", "79.6 MB") == "79.6 MB total")
        #expect(try en("已保护（%@ 已锁定）", "DSC_0815.ARW") == "Protected (DSC_0815.ARW is locked)")
        #expect(try en("文件：%@", "a") == "Files: a")
        #expect(try en("%@（%@）", "DSC_0812.JPG", "18.4 MB") == "DSC_0812.JPG (18.4 MB)")
        #expect(try en("%@ 秒", "2.8") == "2.8 s")
        let key = "RAW 是 %lld 星，%@ 是 %lld 星，显示较高的。下次改星级时两个文件写成一样。"
        #expect(try en(key, 2, "JPEG", 4)
                == "The RAW has 2 stars and the JPEG has 4. The higher rating is shown. Both files will match the next time you change it.")
        #expect(try en(key, 1, "HEIF", 3).hasPrefix("The RAW has 1 star and the HEIF has 3."))
    }

    @Test("PR-56、设计稿 443：合成的一项窗口窄时尺寸先让位，「大小 · RAW + JPEG」留着；普通文件仍按 0.6 先收右边")
    func narrowInfoRow() {
        // v0.8 SP-29 中间不再给星留位置，负责人 2026-12-14 定（SP11）；第二轮界面 UI-54 中间是竖线那一段 25：
        // 640 宽窗口（信息行 552 宽、每一半 263.5）
        // 两样都放得下；让位顺序不变，换成更窄的 440 宽（每一半 207.5）来看
        #expect(InfoRowLayout.decide(width: 552, dims: 80, trailing: 135, keepsTrailing: true) == .init(showDims: true, showTrailing: true, side: 263.5))
        let pair = InfoRowLayout.decide(width: 440, dims: 80, trailing: 135, keepsTrailing: true)
        #expect(!pair.showDims && pair.showTrailing)
        let plain = InfoRowLayout.decide(width: 440, dims: 80, trailing: 135)
        #expect(plain.showDims && !plain.showTrailing)
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 135, keepsTrailing: true) == .init(showDims: true, showTrailing: true, side: 487.5))
    }

    @Test("选中合计按项算：合成的一项算两个文件（PR-55）")
    func gridSummary() {
        let g = group("A.JPG", "A.ARW", kind: .rawPlusJPEG, shownSize: 10, otherSize: 30)
        let solo = file("B.JPG", size: 5)
        let summary = GridSummary([g.shown, solo]) { $0 == g.shown ? 40 : $0.fileSize }
        #expect(summary.bytes == 45 && summary.count == 2 && summary.images == 2)
        #expect(GridSummary([g.shown, solo]).bytes == 15)
    }
}

@Suite("合成的一项的显示：模型（C5）", .serialized)
@MainActor
struct PairDisplayModelTests {
    private let good = CaptureRecord(wallClock: 1_000, make: "SONY", model: "ILCE-7M4", displayWidth: 60, displayHeight: 40)

    private func model() async throws -> (BrowserModel, URL) {
        let folder = try CaptureFixtures.folder()
        let names = ["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "C.JPG"]
        for name in names { try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent(name)) }
        let reader = NamedCaptureReader(["A.ARW": good, "A.JPG": good, "B.HEIC": CaptureRecord(livePhotoID: "L"),
                                         "B.MOV": CaptureRecord(livePhotoID: "L"), "C.JPG": good])
        let m = BrowserModel(settings: pairSettings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(reader: reader.reader)
        m.captureMemo = CaptureMemo()
        let sizes: [String: Int64] = ["A.ARW": 300, "A.JPG": 100, "B.HEIC": 40, "B.MOV": 60, "C.JPG": 7]
        let items = names.map { name -> MediaItem in
            let url = folder.appendingPathComponent(name)
            return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: sizes[name]!,
                             modificationDate: Date(timeIntervalSince1970: 1_000))
        }
        m.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: 0))
        #expect(await T5.waitFor { m.captureComplete })
        return (m, folder)
    }

    @Test("PR-49、PR-53、PR-55：角标表、一项一个名字、大小是合计；关掉开关后都没有了（PR-59）")
    func badgesAndBytes() async throws {
        let (m, folder) = try await model()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.items.map(\.name) == ["A.JPG", "B.HEIC", "C.JPG"])
        let a = m.items[0], b = m.items[1], c = m.items[2]
        #expect(m.displayPairBadges == [a.url: .rawPlus(heif: false), b.url: .live])
        #expect(m.entryBytes(a) == 400 && m.entryBytes(b) == 100 && m.entryBytes(c) == 7)
        #expect(m.currentPairFormat?.text == "RAW + JPEG" && m.currentPairFormat?.live == false)
        #expect(m.gridItemTrailing?.rest.hasSuffix("RAW + JPEG") == true)
        m.select(1)
        #expect(m.currentPairFormat?.text == T5.ui("实况 · HEIF", "Live · HEIF") && m.currentPairFormat?.live == true)
        #expect(m.gridItemTrailing?.live == T5.ui("实况 · HEIF", "Live · HEIF"))
        m.settings.pairRawJPEG = false
        m.settings.pairLivePhoto = false
        m.rebuildList()
        #expect(m.displayPairBadges.isEmpty && m.currentPair == nil && m.currentPairFormat == nil)
        #expect(m.items.count == 5)
    }

    @Test("PR-148、PR-149：星级取较高的；不一样时出小字，一样时没有；实况照片不出（PR-305）")
    func ratingMismatch() async throws {
        let (m, folder) = try await model()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpg = try #require(m.allFiles.first { $0.name == "A.JPG" }), raw = try #require(m.allFiles.first { $0.name == "A.ARW" })
        m.ratings[jpg.url] = 4
        m.ratings[raw.url] = 2
        #expect(m.displayRating(for: jpg) == 4)
        #expect(m.currentRatingMismatch == T5.ui("RAW 是 2 星，JPEG 是 4 星，显示较高的。下次改星级时两个文件写成一样。", "The RAW has 2 stars and the JPEG has 4. The higher rating is shown. Both files will match the next time you change it."))
        m.ratings[raw.url] = 4
        #expect(m.currentRatingMismatch == nil)
        let heic = try #require(m.allFiles.first { $0.name == "B.HEIC" }), mov = try #require(m.allFiles.first { $0.name == "B.MOV" })
        m.ratings[heic.url] = 5
        m.ratings[mov.url] = 1
        m.select(1)
        #expect(m.currentRatingMismatch == nil && m.displayRating(for: heic) == 5)
    }

    @Test("设计稿对照（2026-12-07）：两个文件星级不一样、有一个是 0 星时写「未评星」，不写「0 星」")
    func ratingMismatchUnrated() async throws {
        let (m, folder) = try await model()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpg = try #require(m.allFiles.first { $0.name == "A.JPG" }), raw = try #require(m.allFiles.first { $0.name == "A.ARW" })
        m.ratings[jpg.url] = 0
        m.ratings[raw.url] = 3
        #expect(m.currentRatingMismatch == T5.ui("RAW 是 3 星，JPEG 未评星，显示较高的。下次改星级时两个文件写成一样。", "The RAW has 3 stars and the JPEG is not rated. The higher rating is shown. Both files will match the next time you change it."))
        m.ratings[jpg.url] = 4
        m.ratings[raw.url] = 0
        #expect(m.currentRatingMismatch == T5.ui("RAW 未评星，JPEG 是 4 星，显示较高的。下次改星级时两个文件写成一样。", "The RAW is not rated and the JPEG has 4 stars. The higher rating is shown. Both files will match the next time you change it."))
        #expect(m.currentRatingMismatch?.contains(T5.ui("0 星", "0 stars")) == false)
    }

    @Test("PR-206 至 PR-208、PR-80：任何一个文件锁定就显示小锁；保护一行和拷贝信息写明哪个文件；拷贝信息多一行两个文件")
    func protectionAndCopy() async throws {
        let (m, folder) = try await model()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpg = try #require(m.current), raw = try #require(m.allFiles.first { $0.name == "A.ARW" })
        #expect(!m.currentShowsProtected && m.currentProtectionText == nil)
        m.protectedURLs = [raw.url]
        #expect(m.currentShowsProtected && m.displayProtected.contains(jpg.url))
        #expect(m.currentProtectionText == T5.ui("已保护（A.ARW 已锁定）", "Protected (A.ARW is locked)"))
        m.info = InfoContent.make(MetadataReader.basic(jpg))
        let text = try #require(m.copyInfoText())
        let lines = text.components(separatedBy: "\n")
        let header = try #require(lines.firstIndex(of: T5.ui("文件", "File")))
        #expect(lines[header + 1] == T5.ui("文件：A.JPG（\(Formatting.fileSize(100))）、A.ARW（\(Formatting.fileSize(300))）", "Files: A.JPG (\(Formatting.fileSize(100))), A.ARW (\(Formatting.fileSize(300)))"))
        #expect(lines.last == T5.ui("保护：已保护（A.ARW 已锁定）", "Protection: Protected (A.ARW is locked)"))
        // 普通文件：和 0.6 一样，没有多出来的一行
        m.select(2)
        m.info = InfoContent.make(MetadataReader.basic(try #require(m.current)))
        #expect(m.currentPair == nil)
        #expect(m.copyInfoText()?.contains(T5.ui("文件：", "Files:")) == false)
    }

    @Test("选中合计：多选里合成的一项算两个文件（PR-55）")
    func selectionBytes() async throws {
        let (m, folder) = try await model()
        defer { try? FileManager.default.removeItem(at: folder) }
        m.setViewMode(.grid)
        m.grid = GridSelectionState(selection: Set(m.items.map(\.url)), focus: m.items[0].url)
        #expect(m.selectionSummary.bytes == 507 && m.selectionSummary.count == 3)
        #expect(m.listSummary.bytes == 507)
    }
}
