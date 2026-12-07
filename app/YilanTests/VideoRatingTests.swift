import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 A7：视频评星（spec VR-01 至 VR-33；技术方案第二部分 3.11、第 5 节第 8–14 行）。
// 视频的星级只记在旁边的「完整文件名.xmp」，永远不碰视频文件。
// 写文件的测试全部在临时目录的样例副本上做，不动仓库素材；移到废纸篓用的是测试进程的假废纸篓。

/// 临时目录：把样例按新名字复制进去（样例名 → 新名字）
private func folder(_ files: [(String, String)]) throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-vr-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (source, name) in files {
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(source), to: dir.appendingPathComponent(name))
    }
    return dir
}

private func tempFolder(_ label: String) throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-vr-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func listing(_ dir: URL, hidden: Bool = false) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { hidden || !$0.hasPrefix(".") }.sorted()
}

/// 从磁盘重新读一个文件的星级（新建索引，相当于退出再打开）
private func diskRating(_ dir: URL, _ name: String) throws -> Int {
    let items = try FolderScanner.scan(folder: dir)
    let item = try #require(items.first { $0.name == name })
    return RatingFileIO.read(item, sidecars: SidecarIndex.scan(folder: dir, media: items)).value
}

/// 一个文件的内容哈希和修改时间
private func stamp(_ url: URL) throws -> String {
    let mtime = (try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    return try MetaFixtures.sha(url) + "@\(mtime)"
}

@MainActor
private func model(_ dir: URL, select name: String? = nil, settings: AppSettings? = nil) async throws -> BrowserModel {
    let m = try T5.model(dir, settings: settings)
    if let name { m.select(try #require(m.items.firstIndex { $0.name == name })) }
    _ = await T5.waitFor { m.ratingsLoaded }
    return m
}

@MainActor
private func idle(_ m: BrowserModel) async {
    await m.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { m.pendingRatingWrites == 0 && m.ratingBatches.isEmpty }
}

@MainActor
private func rating(_ m: BrowserModel, _ name: String) -> Int? {
    m.allFiles.first { $0.name == name }.flatMap { m.ratings[$0.url] }
}

/// 别的软件放在视频旁边的同名小文件（不带视频扩展名）
private let foreignXMP = lightroomStyleXMP

@Suite("视频评星：小文件的规则", .serialized)
struct VideoSidecarRuleTests {
    private let dir = URL(fileURLWithPath: "/tmp/vr-naming")
    private func item(_ name: String) -> MediaItem {
        MediaItem(url: dir.appendingPathComponent(name), format: SupportedFormats.format(forExtension: (name as NSString).pathExtension)!,
                  fileSize: 1, modificationDate: .distantPast)
    }
    private func entry(_ name: String) -> SidecarIndex.Entry {
        .init(url: dir.appendingPathComponent(name), modificationDate: .distantPast, size: 1)
    }

    @Test("VR-07、VR-09：视频只认「完整文件名.xmp」；旁边的 IMG_1.xmp 不读、不写、不跟着走")
    func fullNameOnly() {
        let mov = item("IMG_1.MOV")
        let bare = SidecarIndex(folder: dir, sidecars: [], media: [mov])
        #expect(bare.readURL(for: mov) == nil)
        #expect(bare.writeURL(for: mov).lastPathComponent == "IMG_1.MOV.xmp")
        #expect(bare.sidecarToMoveWith(mov) == nil)
        let foreign = SidecarIndex(folder: dir, sidecars: [entry("IMG_1.xmp")], media: [mov])
        #expect(foreign.readURL(for: mov) == nil)
        #expect(foreign.writeURL(for: mov).lastPathComponent == "IMG_1.MOV.xmp")
        #expect(foreign.sidecarToMoveWith(mov) == nil)
        // 大小写不同也认（访达里常见 IMG_1.mov.XMP 这种写法）
        let own = SidecarIndex(folder: dir, sidecars: [entry("img_1.mov.XMP"), entry("IMG_1.xmp")], media: [mov])
        #expect(own.readURL(for: mov)?.lastPathComponent == "img_1.mov.XMP")
        #expect(own.writeURL(for: mov).lastPathComponent == "img_1.mov.XMP")
        #expect(own.sidecarToMoveWith(mov)?.lastPathComponent == "img_1.mov.XMP")
        #expect(own.owners(ofSidecarNamed: "img_1.mov.xmp", in: [mov]) == [mov])
        #expect(own.owners(ofSidecarNamed: "img_1.xmp", in: [mov]).isEmpty)
    }

    @Test("VR-14、VR-30：同名的照片和视频、A.MOV 和 A.MP4 各用各的小文件；照片的规则不变")
    func sameNameKeepsApart() {
        let heic = item("IMG_1.HEIC"), mov = item("IMG_1.MOV"), a = item("A.MOV"), b = item("A.MP4")
        let index = SidecarIndex(folder: dir, sidecars: [entry("IMG_1.xmp")], media: [heic, mov, a, b])
        #expect(index.writeURL(for: heic).lastPathComponent == "IMG_1.HEIC.xmp")   // 0.6 的规则：同名有视频时用全名
        #expect(index.readURL(for: heic) == nil)                                    // IMG_1.xmp 可能是别的软件给 MOV 写的
        #expect(index.writeURL(for: mov).lastPathComponent == "IMG_1.MOV.xmp")
        #expect(index.writeURL(for: a).lastPathComponent == "A.MOV.xmp")
        #expect(index.writeURL(for: b).lastPathComponent == "A.MP4.xmp")
        // 只有一张照片时照旧用「去掉扩展名.xmp」
        let lone = item("solo.jpg")
        #expect(SidecarIndex(folder: dir, sidecars: [], media: [lone]).writeURL(for: lone).lastPathComponent == "solo.xmp")
    }

    @Test("碰巧叫 IMG_1.MOV.jpg 的图片：不会读到、写进视频 IMG_1.MOV 的小文件")
    func imageNamedLikeVideoSidecar() {
        let mov = item("IMG_1.MOV"), odd = item("IMG_1.MOV.jpg")
        let index = SidecarIndex(folder: dir, sidecars: [entry("IMG_1.MOV.xmp")], media: [mov, odd])
        #expect(index.readURL(for: mov)?.lastPathComponent == "IMG_1.MOV.xmp")
        #expect(index.readURL(for: odd) == nil)
        #expect(index.writeURL(for: odd).lastPathComponent == "IMG_1.MOV.jpg.xmp")
        #expect(index.sidecarToMoveWith(odd) == nil)
    }

    @Test("PR-306：同一个 IMG_1.MOV，单独一项和作为实况照片的小视频时，跟着走的小文件相同")
    func sameAnswerInsideLivePhoto() {
        let heic = item("IMG_1.HEIC"), mov = item("IMG_1.MOV")
        let index = SidecarIndex(folder: dir, sidecars: [entry("IMG_1.MOV.xmp")], media: [heic, mov])
        let single = FileOps.expand([mov], action: .trash, grouping: .empty, sidecars: index, protected: [])
        let grouping = FileGrouping.make(files: [heic, mov], companionNames: [],
                                         settings: PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true),
                                         verified: [PairKey(shown: heic, other: mov)], rejected: [])
        let whole = FileOps.expand([heic], action: .trash, grouping: grouping, sidecars: index, protected: [])
        let movInSingle = single.units.flatMap(\.files).first { $0.item == mov }
        let movInWhole = whole.units.flatMap(\.files).first { $0.item == mov }
        #expect(movInSingle?.sidecars.map(\.lastPathComponent) == ["IMG_1.MOV.xmp"])
        #expect(movInWhole?.sidecars == movInSingle?.sidecars)
        // 实况照片打星只展开照片，小视频的小文件不在这次要写的文件里（VR-15）
        let rate = FileOps.expand([heic], action: .rate, grouping: grouping, sidecars: index, protected: [])
        #expect(rate.units.flatMap(\.files).map(\.item) == [heic])
    }

    @Test("VR-07、VR-08：视频永远只写小文件；设置成写进文件内部也一样")
    func alwaysSidecarOnly() {
        let movie = item("IMG_1.MOV")
        #expect(RatingFileIO.isRatable(movie))
        #expect(RatingFileIO.kind(for: movie) == .sidecarOnly)
        #expect(RatingFileIO.kind(for: item("clip.mp4")) == .sidecarOnly)
    }
}

@Suite("视频评星：读写小文件，视频本身不动", .serialized)
struct VideoRatingFileTests {
    @Test("VR-07、VR-08、VR-11、VR2 验收：打星、改星、清除，两种保存方式下视频逐字节相同、修改时间不变")
    func videoUntouched() throws {
        for mode in [RatingStorageMode.sidecar, .embedded] {
            let dir = try folder([("IMG_2036.mov", "IMG_1.MOV"), ("river.mp4", "river.mp4")])
            defer { try? FileManager.default.removeItem(at: dir) }
            for name in ["IMG_1.MOV", "river.mp4"] {
                let url = dir.appendingPathComponent(name)
                let before = try stamp(url)
                let movie = try MetaFixtures.item(url)
                let side = dir.appendingPathComponent(name + ".xmp")
                var result = try RatingFileIO.write(4, for: movie, mode: mode, sidecars: try MetaFixtures.index(dir))
                #expect(result.location == .sidecar(side) && result.createdSidecar == side)
                #expect(result.touched == [side])
                #expect(try XMPPacket(data: Data(contentsOf: side)).rating == 4)
                #expect(try stamp(url) == before, "\(mode) \(name) 打星")
                #expect(try diskRating(dir, name) == 4)
                result = try RatingFileIO.write(2, for: movie, mode: mode, sidecars: try MetaFixtures.index(dir))
                #expect(result.createdSidecar == nil && result.touched == [side])
                #expect(try diskRating(dir, name) == 2)
                #expect(try stamp(url) == before, "\(mode) \(name) 改星")
                // 清除：小文件是一览建的、只有星级，删掉，不留一个「0 星」
                result = try RatingFileIO.write(0, for: movie, mode: mode, sidecars: try MetaFixtures.index(dir))
                #expect(result.removedSidecar == side && !exists(side))
                #expect(try diskRating(dir, name) == 0)
                #expect(try stamp(url) == before, "\(mode) \(name) 清除")
            }
            #expect(try listing(dir, hidden: true) == ["IMG_1.MOV", "river.mp4"])
        }
    }

    @Test("新建的视频小文件记着视频的扩展名（SidecarForExtension）")
    func sidecarForExtension() throws {
        let dir = try folder([("IMG_2036.mov", "IMG_1.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let movie = try MetaFixtures.item(dir.appendingPathComponent("IMG_1.MOV"))
        _ = try RatingFileIO.write(3, for: movie, mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        let text = try String(contentsOf: dir.appendingPathComponent("IMG_1.MOV.xmp"), encoding: .utf8)
        #expect(text.contains("SidecarForExtension=\"MOV\""))
    }

    @Test("VR-09、VR-25：别的软件放的 IMG_1.xmp 不读；打星、清除之后它的内容和位置都不变")
    func foreignBareSidecar() throws {
        let dir = try folder([("IMG_2036.mov", "IMG_1.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let foreign = dir.appendingPathComponent("IMG_1.xmp")
        try Data(foreignXMP.utf8).write(to: foreign)
        let before = try stamp(foreign)
        let movie = try MetaFixtures.item(dir.appendingPathComponent("IMG_1.MOV"))
        #expect(RatingFileIO.read(movie, sidecars: try MetaFixtures.index(dir)).value == 0)   // 里面写着 2 星，不认
        _ = try RatingFileIO.write(5, for: movie, mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        #expect(try diskRating(dir, "IMG_1.MOV") == 5)
        _ = try RatingFileIO.write(0, for: movie, mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        #expect(try stamp(foreign) == before)
        #expect(try listing(dir) == ["IMG_1.MOV", "IMG_1.xmp"])
    }

    @Test("VR-31、VR-11：已有的 X.MOV.xmp（别的软件写的、带关键词和调色参数）：读它的星级，打星只改星级，清除后文件还在")
    func existingFullNameSidecar() throws {
        let dir = try folder([("IMG_2036.mov", "IMG_1.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let side = dir.appendingPathComponent("IMG_1.MOV.xmp")
        try Data(foreignXMP.utf8).write(to: side)
        let original = try XMPPacket(data: Data(contentsOf: side)).flattened()
        let movie = try MetaFixtures.item(dir.appendingPathComponent("IMG_1.MOV"))
        let video = try stamp(movie.url)
        #expect(RatingFileIO.read(movie, sidecars: try MetaFixtures.index(dir)).value == 2)
        let isRating: (String) -> Bool = { $0.hasPrefix("/\(XMPPacket.xmpNS)|Rating=") }
        let result = try RatingFileIO.write(5, for: movie, mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        #expect(result.createdSidecar == nil)
        let after = try XMPPacket(data: Data(contentsOf: side))
        #expect(after.rating == 5)
        #expect(original.filter { !isRating($0) }.isSubset(of: after.flattened()))
        _ = try RatingFileIO.write(0, for: movie, mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        #expect(exists(side))
        let cleared = try XMPPacket(data: Data(contentsOf: side))
        #expect(cleared.rating == nil)
        #expect(original.filter { !isRating($0) }.isSubset(of: cleared.flattened()))
        #expect(try stamp(movie.url) == video)
    }

    @Test("VR-13：受保护（已锁定）的视频可以打星：小文件照常写，视频不动、仍然锁定")
    func lockedVideo() throws {
        let dir = try folder([("river.mp4", "river.mp4")])
        let url = dir.appendingPathComponent("river.mp4")
        defer {
            try? FileLock.setLocked(false, ownFile: url)
            try? FileManager.default.removeItem(at: dir)
        }
        try FileLock.setLocked(true, ownFile: url)
        #expect(FileLock.isLocked(url))
        let before = try stamp(url)
        let movie = try MetaFixtures.item(url)
        for mode in [RatingStorageMode.embedded, .sidecar] {
            _ = try RatingFileIO.write(3, for: movie, mode: mode, sidecars: try MetaFixtures.index(dir))
            #expect(try diskRating(dir, "river.mp4") == 3)
        }
        #expect(try stamp(url) == before && FileLock.isLocked(url))
    }

    @Test("VR-32：读视频的星级不打开视频文件（没有小文件时什么都不读）")
    func readsOnlySidecar() throws {
        // 视频文件本身换成读不了的（权限 000）：读星级照常，只看小文件
        let dir = try folder([("river.mp4", "river.mp4")])
        let url = dir.appendingPathComponent("river.mp4")
        defer {
            chmod(url.path, 0o644)
            try? FileManager.default.removeItem(at: dir)
        }
        let movie = try MetaFixtures.item(url)
        _ = try RatingFileIO.write(4, for: movie, mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        chmod(url.path, 0o000)
        #expect(RatingFileIO.read(movie, sidecars: try MetaFixtures.index(dir)).value == 4)
        _ = try RatingFileIO.write(1, for: movie, mode: .embedded, sidecars: try MetaFixtures.index(dir))
        #expect(RatingFileIO.read(movie, sidecars: try MetaFixtures.index(dir)).value == 1)
    }
}

@Suite("视频评星：浏览模型", .serialized)
@MainActor
struct VideoRatingModelTests {
    @Test("VR-01、VR-02、VR1 验收：按 4 显示 4 星、旁边出现 X.MOV.xmp，重新打开还在；⌘Z 恢复、删掉小文件")
    func rateCurrentVideo() async throws {
        let dir = try folder([("IMG_2036.mov", "IMG_1.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await model(dir)
        let movie = try #require(m.current)
        let before = try stamp(movie.url)
        #expect(m.currentIsRatable && m.canRateCurrent)
        #expect(m.currentRating == 0)
        m.rateCurrent(4, fromKeyboard: true)
        #expect(m.currentRating == 4)                         // 不等写盘
        #expect(m.ratingFlash?.value == 4)
        #expect(m.toast == nil)                               // 不再提示「视频暂不支持评星」
        #expect(m.undoMenuTitle == String(localized: "撤销“评星”"))
        await idle(m)
        let side = dir.appendingPathComponent("IMG_1.MOV.xmp")
        #expect(try XMPPacket(data: Data(contentsOf: side)).rating == 4)
        #expect(try stamp(movie.url) == before)
        // 退出再打开：新建模型从磁盘读
        let reopened = try await model(dir)
        #expect(reopened.currentRating == 4)
        // 信息面板「评星」一组写记在哪个小文件里（VR-04）
        #expect(m.ratingLocationDescription(for: movie) == "IMG_1.MOV.xmp")
        await m.undoLast()
        await idle(m)
        #expect(m.currentRating == 0 && !exists(side))
        #expect(try stamp(movie.url) == before)
    }

    @Test("VR-11：按 0 清除：已清除星级的提示同照片，小文件删掉")
    func clearVideo() async throws {
        let dir = try folder([("river.mp4", "river.mp4")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await model(dir)
        m.rateCurrent(3, fromKeyboard: true)
        await idle(m)
        #expect(exists(dir.appendingPathComponent("river.mp4.xmp")))
        m.rateCurrent(0, fromKeyboard: true)
        #expect(m.toast?.text == String(localized: "已清除星级"))
        await idle(m)
        #expect(try listing(dir, hidden: true) == ["river.mp4"])
    }

    @Test("VR-10：第一次给视频建小文件出一次说明；看过照片那张的人也出；之后不再出")
    func videoHintOnce() async throws {
        let dir = try folder([("river.mp4", "a.mp4"), ("IMG_2036.mov", "b.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = T5.settings()
        settings.didShowSidecarHint = true                    // 照片的说明已经看过
        let m = try await model(dir, settings: settings)
        m.rateCurrent(2, fromKeyboard: false)
        await idle(m)
        #expect(m.hint == .videoSidecarCreated("a.mp4.xmp"))
        #expect(settings.didShowVideoSidecarHint)
        m.dismissHint()
        m.next()
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(m.hint == nil)
        // 只出过视频的说明：第一次给照片建小文件仍然出照片的那张（两边分开记）
        let fresh = T5.settings()
        fresh.didShowVideoSidecarHint = true
        #expect(!fresh.didShowSidecarHint)
    }

    @Test("VR-05：打星后自动跳到下一张同照片（不叫出控制条见 FloatingBarTests 的 VX-72）")
    func autoAdvanceAndBar() async throws {
        let dir = try folder([("river.mp4", "a.mp4"), ("IMG_2036.mov", "b.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = T5.settings()
        settings.autoAdvanceAfterRating = true
        let m = try await model(dir, settings: settings)
        _ = m.handleKey(try T5.key(T5.digitKeyCodes[4]!, "4"))
        #expect(m.current?.name == "b.MOV")
        #expect(rating(m, "a.mp4") == 4)
        await idle(m)
        #expect(try diskRating(dir, "a.mp4") == 4)
    }

    @Test("VR-12：位置不可写：提示同照片，星级不变，不进撤销记录，目录不变")
    func readOnlyFolder() async throws {
        let dir = try folder([("river.mp4", "river.mp4")])
        chmod(dir.path, 0o555)
        defer {
            chmod(dir.path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        let before = try T5.snapshot(dir)
        let m = try await model(dir)
        #expect(!m.canRateCurrent)
        m.rateCurrent(3, fromKeyboard: true)
        #expect(m.currentRating ?? 0 == 0 && !m.canUndo)
        #expect(m.toast?.text == String(localized: "无法保存星级：此位置不可写"))
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("VR-12：打开后才变成不可写（写的那一刻失败）：星级回到原值、提示、不留半个文件、撤销记录拿掉")
    func writeFailsLater() async throws {
        let dir = try folder([("river.mp4", "river.mp4")])
        defer {
            chmod(dir.path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        let m = try await model(dir)
        m.rateCurrent(2, fromKeyboard: false)
        await idle(m)
        let before = try T5.snapshot(dir)
        chmod(dir.path, 0o555)
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(m.currentRating == 2)
        #expect(m.toast?.text == String(localized: "无法保存星级：此位置不可写"))
        #expect(m.undoHistory.entries.count == 1)              // 只剩写成了的那一次
        #expect(try T5.snapshot(dir) == before)
        #expect(try listing(dir, hidden: true) == ["river.mp4", "river.mp4.xmp"])
    }

    @Test("VR-14、VR3 验收：合成关着，IMG_1.HEIC 5 星、IMG_1.MOV 2 星各显示各的，互不影响")
    func samePhotoAndVideo() async throws {
        let dir = try folder([("IMG_2035.heic", "IMG_1.HEIC"), ("IMG_2036.mov", "IMG_1.MOV"), ("river.mp4", "A.MOV"), ("river.mp4", "A.MP4")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await model(dir, select: "IMG_1.HEIC")
        let photoBefore = try stamp(dir.appendingPathComponent("IMG_1.HEIC"))
        m.rateCurrent(5, fromKeyboard: false)
        m.select(try #require(m.items.firstIndex { $0.name == "IMG_1.MOV" }))
        m.rateCurrent(2, fromKeyboard: false)
        m.select(try #require(m.items.firstIndex { $0.name == "A.MOV" }))
        m.rateCurrent(1, fromKeyboard: false)
        m.select(try #require(m.items.firstIndex { $0.name == "A.MP4" }))
        m.rateCurrent(3, fromKeyboard: false)
        await idle(m)
        #expect(rating(m, "IMG_1.HEIC") == 5 && rating(m, "IMG_1.MOV") == 2)
        #expect(rating(m, "A.MOV") == 1 && rating(m, "A.MP4") == 3)
        #expect(try listing(dir).filter { $0.hasSuffix(".xmp") } == ["A.MOV.xmp", "A.MP4.xmp", "IMG_1.HEIC.xmp", "IMG_1.MOV.xmp"])
        #expect(try stamp(dir.appendingPathComponent("IMG_1.HEIC")) == photoBefore)
        for (name, value) in [("IMG_1.HEIC", 5), ("IMG_1.MOV", 2), ("A.MOV", 1), ("A.MP4", 3)] {
            #expect(try diskRating(dir, name) == value, "\(name)")
        }
        // 清掉视频的不影响同名照片
        m.select(try #require(m.items.firstIndex { $0.name == "IMG_1.MOV" }))
        m.rateCurrent(0, fromKeyboard: false)
        await idle(m)
        #expect(try diskRating(dir, "IMG_1.HEIC") == 5 && diskRating(dir, "IMG_1.MOV") == 0)
    }

    @Test("VR-15、VR-16：合成着的实况照片打星只写照片，IMG_1.MOV.xmp 逐字节不变、不决定显示；关掉合成后 MOV 显示它里面的星级")
    func livePhotoLeavesVideoSidecar() async throws {
        let dir = try folder([("IMG_2035.heic", "IMG_1.HEIC"), ("IMG_2036.mov", "IMG_1.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        // 合成关着的时候给 MOV 单独打过 2 星
        let movURL = dir.appendingPathComponent("IMG_1.MOV")
        _ = try RatingFileIO.write(2, for: try MetaFixtures.item(movURL), mode: .sidecar, sidecars: try MetaFixtures.index(dir))
        let side = dir.appendingPathComponent("IMG_1.MOV.xmp")
        let sideBefore = try stamp(side)
        let videoBefore = try stamp(movURL)
        let m = try await model(dir, select: "IMG_1.HEIC")
        let heic = try #require(m.current)
        let mov = try #require(m.allFiles.first { $0.name == "IMG_1.MOV" })
        #expect(rating(m, "IMG_1.MOV") == 2)                  // 后台读进了内存
        // 合成打开（验明了的一对）
        m.grouping = FileGrouping.make(files: m.allFiles, companionNames: [],
                                       settings: PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true),
                                       verified: [PairKey(shown: heic, other: mov)], rejected: [])
        #expect(m.grouping.group(for: heic)?.kind == .livePhoto)
        #expect(m.displayRating(for: heic) == m.ratings[heic.url])   // 只看照片，不看 MOV.xmp 里的 2
        #expect(m.displayRating(for: heic) != 2)
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(m.displayRating(for: heic) == 5)
        #expect(try stamp(side) == sideBefore && stamp(movURL) == videoBefore)
        #expect(try diskRating(dir, "IMG_1.HEIC") == 5)
        // 关掉合成：MOV 又是单独的一项，显示它小文件里的 2 星，不用重读
        m.grouping = .empty
        #expect(m.displayRating(for: mov) == 2)
        #expect(m.displayRating(for: heic) == 5)
    }

    @Test("VR-17、VR3 验收：带 0.6 星级的文件夹打开一次，什么文件都不新建、不改；照片的星级和 0.6 读到的相同")
    func upgradeTouchesNothing() async throws {
        let dir = try folder([("IMG_2035.heic", "IMG_1.HEIC"), ("IMG_2036.mov", "IMG_1.MOV"), ("aurora.jpg", "aurora.jpg"),
                              ("IMG_2034.jpg", "IMG_2034.jpg"), ("river.mp4", "river.mp4")])
        defer { try? FileManager.default.removeItem(at: dir) }
        // 0.6 留下的：HEIC 的全名小文件 3 星、aurora 的同名小文件 4 星；别的软件给视频写的 IMG_1.xmp、river.xmp
        func xmp(_ rating: Int) -> Data {
            Data(lightroomStyleXMP.replacingOccurrences(of: "xmp:Rating=\"2\"", with: "xmp:Rating=\"\(rating)\"").utf8)
        }
        try xmp(3).write(to: dir.appendingPathComponent("IMG_1.HEIC.xmp"))
        try xmp(4).write(to: dir.appendingPathComponent("aurora.xmp"))
        try xmp(1).write(to: dir.appendingPathComponent("IMG_1.xmp"))
        try xmp(5).write(to: dir.appendingPathComponent("river.xmp"))
        let before = try T5.snapshot(dir)
        let m = try await model(dir)
        await idle(m)
        #expect(rating(m, "IMG_1.HEIC") == 3 && rating(m, "aurora.jpg") == 4 && rating(m, "IMG_2034.jpg") == 0)
        #expect(rating(m, "IMG_1.MOV") == 0 && rating(m, "river.mp4") == 0)   // 不带视频扩展名的不认
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("VR-22、VR5 验收：打过星的视频移到废纸篓，小文件一起进去；⌘Z 一起回到原位，星级还在；IMG_1.xmp 不动")
    func trashAndUndo() async throws {
        let dir = try folder([("IMG_2036.mov", "IMG_1.MOV"), ("aurora.jpg", "aurora.jpg")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let foreign = dir.appendingPathComponent("IMG_1.xmp")
        try Data(foreignXMP.utf8).write(to: foreign)
        let foreignBefore = try stamp(foreign)
        let m = try await model(dir, select: "IMG_1.MOV")
        let movie = try #require(m.current)
        m.rateCurrent(4, fromKeyboard: false)
        await idle(m)
        let side = dir.appendingPathComponent("IMG_1.MOV.xmp")
        let sideBefore = try stamp(side)
        let videoBefore = try stamp(movie.url)
        await m.performDelete(movie)
        #expect(!exists(movie.url) && !exists(side))
        #expect(try stamp(foreign) == foreignBefore)          // 别的软件的小文件留在原处
        await m.undoLast()
        #expect(try stamp(movie.url) == videoBefore && stamp(side) == sideBefore)
        #expect(try stamp(foreign) == foreignBefore)
        #expect(try diskRating(dir, "IMG_1.MOV") == 4)
        #expect(await T5.waitFor { rating(m, "IMG_1.MOV") == 4 })
    }

    @Test("VR-23、VR-25：复制到有重名的文件夹，副本 X 2.MOV 旁边是 X 2.MOV.xmp、星级相同；移动时小文件跟着走；IMG_1.xmp 不动")
    func copyAndMove() async throws {
        let dir = try folder([("IMG_2036.mov", "IMG_1.MOV")])
        let dest = try tempFolder("dest")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let foreign = dir.appendingPathComponent("IMG_1.xmp")
        try Data(foreignXMP.utf8).write(to: foreign)
        let m = try await model(dir)
        m.rateCurrent(3, fromKeyboard: false)
        await idle(m)
        try Data("someone else's".utf8).write(to: dest.appendingPathComponent("IMG_1.MOV"))
        let sourceBefore = try T5.snapshot(dir)
        await m.performTransfer(.copy, [try #require(m.current)], to: dest)
        #expect(try listing(dest) == ["IMG_1 2.MOV", "IMG_1 2.MOV.xmp", "IMG_1.MOV"])
        #expect(try diskRating(dest, "IMG_1 2.MOV") == 3)
        #expect(try T5.snapshot(dir) == sourceBefore)
        // 移动：视频和它的小文件一起过去，IMG_1.xmp 留在原处、内容不变
        let moveTo = try tempFolder("move")
        defer { try? FileManager.default.removeItem(at: moveTo) }
        await m.performTransfer(.move, [try #require(m.allFiles.first { $0.name == "IMG_1.MOV" })], to: moveTo)
        #expect(try listing(moveTo) == ["IMG_1.MOV", "IMG_1.MOV.xmp"])
        #expect(try diskRating(moveTo, "IMG_1.MOV") == 3)
        #expect(try listing(dir) == ["IMG_1.xmp"])
        #expect(try T5.snapshot(dir)["IMG_1.xmp"] == sourceBefore["IMG_1.xmp"])
        // ⌘Z：一起移回来
        await m.undoLast()
        #expect(try listing(dir) == ["IMG_1.MOV", "IMG_1.MOV.xmp", "IMG_1.xmp"])
        #expect(try T5.snapshot(dir) == sourceBefore)
    }

    @Test("VR-24：视频在访达里被改名：按新名字找不到小文件就显示未评星，一览不替用户改小文件的名字")
    func renamedOutside() async throws {
        let dir = try folder([("river.mp4", "clip.mp4"), ("aurora.jpg", "aurora.jpg")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await model(dir, select: "clip.mp4")
        m.rateCurrent(4, fromKeyboard: false)
        await idle(m)
        try FileManager.default.moveItem(at: dir.appendingPathComponent("clip.mp4"), to: dir.appendingPathComponent("renamed.mp4"))
        let items = try FolderScanner.scan(folder: dir)
        m.applySync(items, sidecars: SidecarIndex.scan(folder: dir, media: items))
        #expect(await T5.waitFor { rating(m, "renamed.mp4") == 0 })
        #expect(try listing(dir) == ["aurora.jpg", "clip.mp4.xmp", "renamed.mp4"])
        // 别的软件改了视频的小文件：文件夹同步重读这个视频的星级
        let side = dir.appendingPathComponent("renamed.mp4.xmp")
        try Data(lightroomStyleXMP.utf8).write(to: side)
        let again = try FolderScanner.scan(folder: dir)
        m.applySync(again, sidecars: SidecarIndex.scan(folder: dir, media: again))
        #expect(await T5.waitFor { rating(m, "renamed.mp4") == 2 })
    }

    @Test("VR-26、VR-33：拷贝只带视频，不带小文件；小文件不进列表、不计数")
    func copyAndList() async throws {
        let dir = try folder([("river.mp4", "river.mp4")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await model(dir)
        m.rateCurrent(4, fromKeyboard: false)
        await idle(m)
        let items = try FolderScanner.scan(folder: dir)
        m.applySync(items, sidecars: SidecarIndex.scan(folder: dir, media: items))
        #expect(m.allItems.map(\.name) == ["river.mp4"] && m.counts[.all] == 1)
        let board = NSPasteboard(name: NSPasteboard.Name("yilan-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        m.copyFiles(m.allItems, pasteboard: board)
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        #expect(urls.map(\.lastPathComponent) == ["river.mp4"])
    }
}

@Suite("视频评星：批量和筛选", .serialized)
@MainActor
struct VideoRatingBatchFilterTests {
    @Test("VR-21：多选批量打星，视频一起打；提示条「已给 N 项评 M 星」；一次 ⌘Z 全部撤销")
    func batchIncludesVideos() async throws {
        let dir = try folder([("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg"), ("river.mp4", "river.mp4"), ("IMG_2036.mov", "IMG_1.MOV")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await model(dir)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        _ = m.handleKey(try T5.key(T5.digitKeyCodes[4]!, "4"))
        for name in ["aurora.jpg", "IMG_2034.jpg", "river.mp4", "IMG_1.MOV"] { #expect(rating(m, name) == 4, "\(name)") }
        #expect(m.ratingFlash?.count == 4)
        #expect(m.toast?.text == String(localized: "已给 \(4) 项评 \(4) 星"))
        await idle(m)
        for name in ["river.mp4", "IMG_1.MOV"] { #expect(try diskRating(dir, name) == 4) }
        await m.undoLast()
        await idle(m)
        for name in ["aurora.jpg", "IMG_2034.jpg", "river.mp4", "IMG_1.MOV"] { #expect(try diskRating(dir, name) == 0, "\(name)") }
        #expect(try listing(dir).filter { $0.hasSuffix(".xmp") }.isEmpty)
        // 只选了视频也照常打
        m.deselectAllInGrid()
        for (n, name) in ["river.mp4", "IMG_1.MOV"].enumerated() {
            m.gridClick(try #require(m.items.first { $0.name == name }).url, command: n > 0, shift: false)
        }
        _ = m.handleKey(try T5.key(T5.digitKeyCodes[2]!, "2"))
        #expect(m.toast?.text == String(localized: "已给 \(2) 项评 \(2) 星"))
        await idle(m)
        #expect(try diskRating(dir, "river.mp4") == 2 && diskRating(dir, "IMG_1.MOV") == 2)
    }

    @Test("批量打星有视频写不进去：提示「有 N 项的星级无法保存」，视频的星恢复原状，其余照常（负责人 2026-12-07 同意改成「项」）")
    func batchFailureSaysItems() async throws {
        let dir = try folder([("aurora.jpg", "aurora.jpg"), ("river.mp4", "river.mp4")])
        defer { try? FileManager.default.removeItem(at: dir) }
        // river.mp4 的小文件位置被一个同名文件夹占着：这一项写不进去
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("river.mp4.xmp"), withIntermediateDirectories: false)
        let video = try stamp(dir.appendingPathComponent("river.mp4"))
        let m = try await model(dir)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        _ = m.handleKey(try T5.key(T5.digitKeyCodes[3]!, "3"))
        await idle(m)
        #expect(rating(m, "river.mp4") == 0 && rating(m, "aurora.jpg") == 3)
        #expect(m.toast?.text == String(localized: "有 \(1) 项的星级无法保存：此位置不可写"))
        #expect(try stamp(dir.appendingPathComponent("river.mp4")) == video)
    }

    private func item(_ name: String) -> MediaItem {
        let url = URL(fileURLWithPath: "/tmp/yilan-vr-filter/\(name)")
        return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                         modificationDate: Date(timeIntervalSince1970: 1_000))
    }

    private func fakeModel(_ names: [String], ratings: [Int]) -> BrowserModel {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        let list = names.map(item)
        m.apply(FolderScanner.Result(folder: URL(fileURLWithPath: "/tmp/yilan-vr-filter"), items: list, initialIndex: 0))
        m.ratingLoadTask?.cancel()
        for (i, it) in list.enumerated() { m.ratings[it.url] = ratings[i] }
        m.ratingsLoaded = true
        return m
    }

    @Test("VR-18、VR4 验收：4 星的视频在「4 星及以上」「仅 4 星」的结果里；没打星的视频算「未评星」")
    func filterIncludesVideos() {
        let m = fakeModel(["a.jpg", "b.mov", "c.mp4", "d.jpg"], ratings: [4, 4, 0, 2])
        m.setRatingCriterion(.stars(4))
        #expect(m.items.map(\.name) == ["a.jpg", "b.mov"])
        m.setRatingComparison(.exactly)
        #expect(m.items.map(\.name) == ["a.jpg", "b.mov"])
        m.setRatingCriterion(.unrated)
        #expect(m.items.map(\.name) == ["c.mp4"])
        #expect(RatingCriterion(mode: .stars(3)).matches(ItemFacts(item: item("x.mov"), rating: 5)))
        #expect(RatingCriterion(mode: .unrated).matches(ItemFacts(item: item("x.mov"), rating: nil)))
    }

    @Test("VR-19：「只看视频」时星级照常可用：点星、数字键都起作用")
    func videosTypeCanFilterByRating() throws {
        let m = fakeModel(["a.jpg", "b.mov", "c.mp4"], ratings: [3, 4, 0])
        m.setFilter(.videos)
        #expect(m.filter == .videos)
        m.setRatingCriterion(.stars(4))
        #expect(m.browseFilter.rating.mode == .stars(4))
        #expect(m.items.map(\.name) == ["b.mov"])
        m.filterPanelOpen = true
        #expect(m.handleKey(try T5.key(T5.digitKeyCodes[0]!, "0")))
        #expect(!m.browseFilter.rating.isActive)
        #expect(m.handleKey(try T5.key(T5.digitKeyCodes[5]!, "5")))
        #expect(m.browseFilter.rating.mode == .stars(5))
        #expect(m.items.isEmpty)
        // 数字键只选星级，没有给视频打星
        #expect(m.ratings.values.sorted() == [0, 3, 4] && !m.canUndo)
        // 有星级条件时也能切到「视频」（视频有符合的）
        m.filterPanelOpen = false
        m.clearBrowseFilter()
        m.setFilter(.all)
        m.setRatingCriterion(.stars(4))
        m.setFilter(.videos)
        #expect(m.filter == .videos && m.items.map(\.name) == ["b.mov"])
    }

    @Test("VR-20：星级的各个数量把视频算进去（各档、未评星、类型上的数字）")
    func countsIncludeVideos() {
        let items = ["a.jpg", "b.mov", "c.mp4", "d.jpg", "e.mov"].map(item)
        let ratings: [URL: Int] = [items[0].url: 4, items[1].url: 4, items[3].url: 2]
        var f = BrowseFilter()
        f.rating.mode = .stars(4)
        let all = FilterFacets.compute(items: items, ratings: ratings, type: .all, filter: f)
        #expect(all.exactCounts[4] == 2 && all.exactCounts[2] == 1)
        #expect(all.atLeastCount(4) == 2)
        #expect(all.unratedCount == 2)                        // c.mp4（没读到）和 e.mov
        let videos = FilterFacets.compute(items: items, ratings: ratings, type: .videos, filter: f)
        #expect(videos.exactCounts[4] == 1 && videos.unratedCount == 2 && videos.resultCount == 1)
        let types = FilterFacets.typeCounts(items: items, ratings: ratings, filter: f)
        #expect(types[.all] == 2 && types[.images] == 1 && types[.videos] == 1)
    }

    @Test("VR-28：0.6 的三句话不再出现在字符串表里，新文案有中英文")
    func strings() throws {
        let dir = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
            ?? MetaFixtures.appDir.appendingPathComponent("Yilan/Resources")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Localizable.xcstrings"))) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: Any])
        for gone in ["视频暂不支持评星", "视频不支持星级", "已给 %lld 张图片评 %lld 星，%lld 个视频已跳过"] {
            #expect(strings[gone] == nil, "\(gone)")
        }
        #expect(strings["视频本身不会被改动，星级记在旁边的 .xmp 小文件里。"] != nil)
        #expect(strings["已给 %lld 项评 %lld 星"] != nil)
        let bundle = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        func en(_ key: String, _ args: CVarArg...) -> String {
            String(format: bundle.localizedString(forKey: key, value: nil, table: nil), locale: Locale(identifier: "en"), arguments: args)
        }
        #expect(en("已给 %lld 项评 %lld 星", 1, 1) == "Rated 1 item 1 star")
        #expect(en("已给 %lld 项评 %lld 星", 3, 4) == "Rated 3 items 4 stars")
        #expect(strings["有 %lld 张的星级无法保存：此位置不可写"] == nil)
        #expect(en("有 %lld 项的星级无法保存：此位置不可写", 1) == "Couldn’t save the rating for 1 item: this location is read-only")
        #expect(en("有 %lld 项的星级无法保存：此位置不可写", 2) == "Couldn’t save the rating for 2 items: this location is read-only")
        #expect(en("视频本身不会被改动，星级记在旁边的 .xmp 小文件里。")
                == "The video itself isn’t changed. The rating is stored in an .xmp file next to it.")
    }
}
