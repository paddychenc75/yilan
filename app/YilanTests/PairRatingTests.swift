import Darwin
import Foundation
import Testing
@testable import Yilan

// v0.7 C10：合成一项的打星（技术方案第四部分 3.12、5.2「打星」三行；spec PR-146 至 PR-153、PR-161、PR-214、PR-305、PR-309）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做。合成开关由测试自己打开，后台读拍摄信息卡住，一对只由当场验来判
// （见 PairCheckTests 的 pairModel）。星级默认存到 .xmp 小文件：JPEG 是 A.JPG.xmp，RAW 是 A.xmp

/// /tmp 下的新文件夹：JPEG / HEIC 用样例里的真图（写进文件内部时要解析），其余是占位内容
private func ratingFolder(_ label: String, _ files: [String: String]) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/yilan-pair-rating-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, source) in files {
        let dest = dir.appendingPathComponent(name)
        if source.isEmpty {
            try Data("body of \(name)".utf8).write(to: dest)
        } else {
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(source), to: dest)
        }
    }
    return dir
}

private func cleanup(_ dir: URL) {
    // 测试里锁过的文件先解锁，才删得掉
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
        _ = chflags(dir.appendingPathComponent(name).path, 0)
    }
    chmod(dir.path, 0o755)
    try? FileManager.default.removeItem(at: dir)
}

/// 磁盘上这个文件的星级（重新扫一遍文件夹的小文件索引再读）
private func diskRating(_ dir: URL, _ name: String) throws -> Int {
    let items = try FolderScanner.scan(folder: dir)
    let item = try #require(items.first { $0.name == name })
    return RatingFileIO.read(item, sidecars: SidecarIndex.scan(folder: dir, media: items)).value
}

/// 开打之前直接在磁盘上写好星级
private func preRate(_ dir: URL, _ name: String, _ value: Int, mode: RatingStorageMode = .sidecar) throws {
    let items = try FolderScanner.scan(folder: dir)
    let item = try #require(items.first { $0.name == name })
    _ = try RatingFileIO.write(value, for: item, mode: mode, sidecars: SidecarIndex.scan(folder: dir, media: items))
}

@MainActor
private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem {
    try #require(m.allFiles.first { $0.name == name })
}

@MainActor
private func loaded(_ dir: URL, reader: PairTestReader, settings: AppSettings = pairSettings(), grid: Bool = false) async throws -> BrowserModel {
    let m = try pairModel(dir, reader: reader, settings: settings, grid: grid)
    #expect(await T5.waitFor { m.ratingsLoaded })
    return m
}

@MainActor
private func idle(_ m: BrowserModel) async {
    await m.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { m.pendingRatingWrites == 0 && m.ratingBatches.isEmpty && m.pairRatingOps.isEmpty }
}

/// 先当场验一次，把这一对记成已验明（打星走「已验明、不用等」的那条路）
@MainActor
private func verify(_ m: BrowserModel) async {
    _ = await m.planUnits(for: m.items, action: .rate)
}

private let sameShot = ["A.JPG": pcCam, "A.ARW": pcCam]

@Suite("合成一项的打星（C10）", .serialized)
@MainActor
struct PairRatingTests {
    @Test("PR-146、PR-148、PR-151：RAW 2 星、JPEG 4 星显示 4；改 5 星两个都写 5；⌘Z 各回各的（2 和 4）")
    func bothFilesAndUndo() async throws {
        let dir = try ratingFolder("both", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 2)
        try preRate(dir, "A.JPG", 4)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        await verify(m)
        let a = try item(m, "A.JPG")
        #expect(m.items.map(\.name) == ["A.JPG"])
        #expect(m.displayRating(for: a) == 4 && m.currentRating == 4)
        #expect(m.currentRatingMismatch != nil)   // 信息面板的小字（PR-149）
        m.rateCurrent(5, fromKeyboard: false)
        #expect(m.currentRating == 5)
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 5 && diskRating(dir, "A.ARW") == 5)
        #expect(m.currentRatingMismatch == nil)
        guard case .rating(let change)? = m.undoHistory.last else {
            Issue.record("撤销记录里应该有这次打星")
            return
        }
        #expect(change.item.name == "A.JPG" && change.old == 4 && change.others.map(\.old) == [2])
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 4 && diskRating(dir, "A.ARW") == 2)
        #expect(m.currentRating == 4)
    }

    @Test("PR-150：两个文件星级不一样时，新值等于显示值也要写，两个文件写成一样")
    func sameAsShownStillWrites() async throws {
        let dir = try ratingFolder("same", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 2)
        try preRate(dir, "A.JPG", 4)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        await verify(m)
        m.rateCurrent(4, fromKeyboard: true)
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 4 && diskRating(dir, "A.JPG") == 4)
        // 两个都已经是 4：再按 4 不写、不进撤销记录（0.6 的规则）
        let entries = m.undoHistory.entries.count
        m.rateCurrent(4, fromKeyboard: true)
        await idle(m)
        #expect(m.undoHistory.entries.count == entries)
    }

    @Test("PR-4 验收：打 4 星后关掉合成，两项各自显示 4 星")
    func switchOffKeepsBoth() async throws {
        let dir = try ratingFolder("off", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        let settings = pairSettings()
        let m = try await loaded(dir, reader: PairTestReader(sameShot), settings: settings)
        await verify(m)
        m.rateCurrent(4, fromKeyboard: false)
        await idle(m)
        settings.pairRawJPEG = false
        m.pairingSettingsChanged()
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG"])
        #expect(try m.displayRatings[item(m, "A.ARW").url] == 4 && m.displayRatings[item(m, "A.JPG").url] == 4)
    }

    @Test("PR-152：降星时 JPEG 没写上：显示两边较高的（5），警告条写明哪个没写上、另一个记成几星；撤销只恢复 RAW；重开仍是 5")
    func oneFails() async throws {
        let dir = try ratingFolder("one", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        // JPEG 的 5 星写在文件内部；它的小文件位置被一个同名文件夹占着，这次写不进去
        try preRate(dir, "A.JPG", 5, mode: .embedded)
        try preRate(dir, "A.ARW", 5)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("A.JPG.xmp"), withIntermediateDirectories: false)
        let jpegBefore = try MetaFixtures.sha(dir.appendingPathComponent("A.JPG"))
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        await verify(m)
        #expect(m.currentRating == 5)
        m.rateCurrent(2, fromKeyboard: false)
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 2)
        #expect(try MetaFixtures.sha(dir.appendingPathComponent("A.JPG")) == jpegBefore)
        #expect(m.currentRating == 5)
        let text = try #require(m.toast?.text)
        #expect(text.hasPrefix(String(localized: "\("A.JPG") 的星级没写上：\("Ω")。").components(separatedBy: "Ω")[0]))
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(text.hasSuffix(OpSummary.endSentence(String(localized: "\("A.ARW") 已记为 \(2) 星"))))
        #expect(m.toast?.tone == .warning)
        guard case .rating(let change)? = m.undoHistory.last else {
            Issue.record("这一次仍然进撤销记录（PR-152）")
            return
        }
        #expect(change.item.name == "A.ARW" && change.old == 5 && change.others.isEmpty)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 5)
        #expect(try MetaFixtures.sha(dir.appendingPathComponent("A.JPG")) == jpegBefore)
        // 重开文件夹：磁盘上的实际情况仍显示较高的 5
        try preRate(dir, "A.ARW", 2)
        let again = try await loaded(dir, reader: PairTestReader(sameShot))
        #expect(again.currentRating == 5)
    }

    @Test("PR-152 文字：一个没写上的警告条前后两半，清除星级时换后半句")
    func partialText() {
        let text = BrowserModel.pairRatingPartialText(failed: "DSC_0812.ARW", reason: "R", written: "DSC_0812.JPG", value: 1)
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(text == OpSummary.endSentence(String(localized: "\("DSC_0812.ARW") 的星级没写上：\("R")。") + String(localized: "\("DSC_0812.JPG") 已记为 \(1) 星")))
        let cleared = BrowserModel.pairRatingPartialText(failed: "DSC_0812.ARW", reason: "R", written: "DSC_0812.JPG", value: 0)
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(cleared.hasSuffix(OpSummary.endSentence(String(localized: "\("DSC_0812.JPG") 的星级已清除"))))
    }

    @Test("PR-153：两个都没写上：0.6 的「无法保存星级」，显示不变，不进撤销记录")
    func bothFail() async throws {
        let dir = try ratingFolder("bothfail", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("A.JPG.xmp"), withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("A.xmp"), withIntermediateDirectories: false)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        await verify(m)
        let entries = m.undoHistory.entries.count
        m.rateCurrent(3, fromKeyboard: false)
        await idle(m)
        #expect((m.currentRating ?? 0) == 0)
        #expect(m.undoHistory.entries.count == entries)
        #expect(m.toast?.text.hasPrefix(String(localized: "无法保存星级：\("Ω")", comment: "%@ 是系统给出的原因").components(separatedBy: "Ω")[0]) == true)
    }

    @Test("PR-147、PR-305：实况照片打星只写照片；小视频和它旁边的 IMG_1.MOV.xmp 逐字节不变，文件夹里不多出文件")
    func livePhotoOnlyPhoto() async throws {
        let dir = try ratingFolder("live", ["IMG_1.JPG": "aurora.jpg", "IMG_1.MOV": ""])
        defer { cleanup(dir) }
        // 合成关着时给小视频单独打过 2 星（VR-07）
        try preRate(dir, "IMG_1.MOV", 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(names.contains("IMG_1.MOV.xmp"))
        let movSHA = try MetaFixtures.sha(dir.appendingPathComponent("IMG_1.MOV"))
        let movXMP = try MetaFixtures.sha(dir.appendingPathComponent("IMG_1.MOV.xmp"))
        let live = CaptureRecord(livePhotoID: "L1")
        let m = try await loaded(dir, reader: PairTestReader(["IMG_1.JPG": live, "IMG_1.MOV": live]))
        await verify(m)
        #expect(m.items.map(\.name) == ["IMG_1.JPG"])
        // 显示的只看照片（照片没有星级 → 未评星），不读小视频的 .xmp
        #expect((m.currentRating ?? 0) == 0)
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(try diskRating(dir, "IMG_1.JPG") == 5)
        #expect(try MetaFixtures.sha(dir.appendingPathComponent("IMG_1.MOV")) == movSHA)
        #expect(try MetaFixtures.sha(dir.appendingPathComponent("IMG_1.MOV.xmp")) == movXMP)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == (names + ["IMG_1.JPG.xmp"]).sorted())
        guard case .rating(let change)? = m.undoHistory.last else {
            Issue.record("撤销记录里应该有这次打星")
            return
        }
        #expect(change.others.isEmpty)
    }

    @Test("PR-214：RAW 锁定时照常打星：RAW 文件本身一个字节都不动，星级写到旁边的 A.xmp")
    func lockedRAW() async throws {
        let dir = try ratingFolder("locked", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        let raw = dir.appendingPathComponent("A.ARW")
        let rawSHA = try MetaFixtures.sha(raw)
        let rawTime = MetaFixtures.mtime(raw)
        #expect(chflags(raw.path, UInt32(UF_IMMUTABLE)) == 0)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        #expect(await T5.waitFor { m.protectedURLs.count == 1 })
        await verify(m)
        m.rateCurrent(3, fromKeyboard: false)
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 3 && diskRating(dir, "A.JPG") == 3)
        #expect(try MetaFixtures.sha(raw) == rawSHA)
        #expect(MetaFixtures.mtime(raw).tv_sec == rawTime.tv_sec && MetaFixtures.mtime(raw).tv_nsec == rawTime.tv_nsec)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.xmp").path))
    }

    @Test("PR-309：还没验明就打星：星星立刻亮，验明之前 RAW 一个字节都没写；验得过两个都写")
    func unverifiedThenVerified() async throws {
        let dir = try ratingFolder("pending", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        let reader = PairTestReader(sameShot, delays: ["A.ARW": .milliseconds(400)])
        let m = try await loaded(dir, reader: reader)
        #expect(m.grouping.groups.map(\.state) == [.candidate])
        m.rateCurrent(4, fromKeyboard: true)
        // 界面先变（信息行、缩略图、闪现读的都是它）
        #expect(m.currentRating == 4 && m.ratingFlash?.value == 4)
        #expect(m.pendingRatingWrites > 0)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.xmp").path))
        await idle(m)
        #expect(m.grouping.groups.map(\.state) == [.verified])
        #expect(try diskRating(dir, "A.JPG") == 4 && diskRating(dir, "A.ARW") == 4)
        guard case .rating(let change)? = m.undoHistory.last else {
            Issue.record("撤销记录里应该有这次打星")
            return
        }
        #expect(change.others.map(\.item.name) == ["A.ARW"])
    }

    @Test("PR-309、PR-21：还没验明、验不过：拆成两项，只写显示的那个，RAW 的显示撤回、文件不变，警告条带撤销；撤销只恢复 JPEG")
    func unverifiedRejected() async throws {
        let dir = try ratingFolder("reject", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 1)
        let xmp = dir.appendingPathComponent("A.xmp")
        let rawSHA = try MetaFixtures.sha(dir.appendingPathComponent("A.ARW"))
        let xmpSHA = try MetaFixtures.sha(xmp)
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcOther], delays: ["A.ARW": .milliseconds(200)])
        let m = try await loaded(dir, reader: reader)
        m.rateCurrent(4, fromKeyboard: false)
        #expect(m.currentRating == 4)
        await idle(m)
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG"])
        #expect(m.current?.name == "A.JPG")
        #expect(try diskRating(dir, "A.JPG") == 4)
        #expect(try m.ratings[item(m, "A.ARW").url] == 1)
        #expect(try MetaFixtures.sha(dir.appendingPathComponent("A.ARW")) == rawSHA)
        #expect(try MetaFixtures.sha(xmp) == xmpSHA)
        #expect(m.toast?.text == OpSummary.splitRated(name: "A.JPG"))
        #expect(m.toast?.action == .undo && m.toast?.tone == .warning)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 0)
        #expect(try MetaFixtures.sha(xmp) == xmpSHA)
    }

    @Test("PR-161、PR-23：多选批量打星：合成的一项两个文件都写，提示条按项数；撤销一次全部回来")
    func batch() async throws {
        let dir = try ratingFolder("batch", ["A.JPG": "aurora.jpg", "A.ARW": "", "B.jpg": "IMG_2034.jpg"])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 2)
        let reader = PairTestReader(sameShot)
        let m = try await loaded(dir, reader: reader, grid: true)
        m.selectAllInGrid()
        #expect(m.selectedItems.map(\.name) == ["A.JPG", "B.jpg"])
        // 一对还没验明：先核对再写（PR-23）
        m.rateSelection(3)
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 3 && diskRating(dir, "A.ARW") == 3 && diskRating(dir, "B.jpg") == 3)
        #expect(m.toast?.text == String(localized: "已给 \(2) 项评 \(3) 星"))
        guard case .ratingBatch(let batch)? = m.undoHistory.last else {
            Issue.record("撤销记录里应该有这次批量评星")
            return
        }
        #expect(Set(batch.changes.map(\.item.name)) == ["A.JPG", "A.ARW", "B.jpg"])
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 0 && diskRating(dir, "A.ARW") == 2 && diskRating(dir, "B.jpg") == 0)
    }

    @Test("VR3：关掉实况合成时给小视频单独打的星，打开合成后不影响显示（只看照片）")
    func videoRatingStaysSeparate() async throws {
        let dir = try ratingFolder("vr3", ["IMG_1.JPG": "aurora.jpg", "IMG_1.MOV": ""])
        defer { cleanup(dir) }
        try preRate(dir, "IMG_1.JPG", 3)
        let settings = pairSettings(live: false)
        let live = CaptureRecord(livePhotoID: "L1")
        let m = try await loaded(dir, reader: PairTestReader(["IMG_1.JPG": live, "IMG_1.MOV": live]), settings: settings)
        #expect(m.items.map(\.name) == ["IMG_1.JPG", "IMG_1.MOV"])
        let mov = try #require(m.items.firstIndex { $0.name == "IMG_1.MOV" })
        m.select(mov)
        m.rateCurrent(1, fromKeyboard: false)
        await idle(m)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("IMG_1.MOV.xmp").path))
        settings.pairLivePhoto = true
        m.pairingSettingsChanged()
        #expect(m.items.map(\.name) == ["IMG_1.JPG"])
        #expect(m.currentRating == 3)
    }

    // MARK: - C7–C12 审查修正

    @Test("审查第 1 条：还没验明就打星、马上 ⌘Z（还在核对）：撤销先不接、菜单置灰；写完后撤销两个文件各回原样")
    func undoWhileChecking() async throws {
        let dir = try ratingFolder("undo-check", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 2)
        let m = try await loaded(dir, reader: PairTestReader(sameShot, delays: ["A.ARW": .milliseconds(300)]))
        #expect(m.grouping.groups.map(\.state) == [.candidate])
        m.rateCurrent(5, fromKeyboard: false)
        #expect(!m.canUndo)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 5 && diskRating(dir, "A.ARW") == 5)
        guard case .rating(let change)? = m.undoHistory.last else {
            Issue.record("撤销没有被随后的写入盖掉：这次打星的记录应该还在")
            return
        }
        #expect(change.old == 0 && change.others.map(\.old) == [2])
        #expect(m.canUndo)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 0 && diskRating(dir, "A.ARW") == 2)
    }

    @Test("审查第 1 条：已验明、但文件夹变化还没同步（走先同步再写的路）时马上 ⌘Z：同样先不接")
    func undoWhileSyncing() async throws {
        let dir = try ratingFolder("undo-sync", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 2)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        await verify(m)
        m.folderDidChange()
        #expect(m.syncPending)
        m.rateCurrent(5, fromKeyboard: false)
        #expect(!m.canUndo)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 5 && diskRating(dir, "A.ARW") == 5)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 0 && diskRating(dir, "A.ARW") == 2)
    }

    @Test("审查第 2 条：同步还没做完时连按两次星级：后一次等前一次核对完，不被当成 Esc；两次都进撤销记录")
    func twoQuickRatings() async throws {
        let dir = try ratingFolder("twice", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        let m = try await loaded(dir, reader: PairTestReader(sameShot, delays: ["A.ARW": .milliseconds(300)]))
        m.folderDidChange()
        m.rateCurrent(4, fromKeyboard: false)
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(m.currentRating == 5)
        #expect(try diskRating(dir, "A.JPG") == 5 && diskRating(dir, "A.ARW") == 5)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 4 && diskRating(dir, "A.ARW") == 4)
    }

    @Test("审查第 2 条：排着队等别人核对时按 Esc：排着的这一次也取消，什么都不写")
    func escCancelsQueued() async throws {
        let dir = try ratingFolder("esc-queued", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        let m = try await loaded(dir, reader: PairTestReader(sameShot, delays: ["A.ARW": .seconds(30)]))
        m.folderDidChange()
        m.rateCurrent(4, fromKeyboard: false)
        m.rateCurrent(5, fromKeyboard: false)
        #expect(await T5.waitFor { m.pairCheckRunning })
        try await Task.sleep(for: .milliseconds(100))
        m.cancelPairCheck()
        await idle(m)
        #expect(m.ratingPlansPending == 0)
        #expect((m.currentRating ?? 0) == 0)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.JPG.xmp").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.xmp").path))
    }

    @Test("审查第 2 条：打星后核对还没完就换了文件夹：照 0.6 按旧文件夹写完（验得过两个都写），不静默丢掉")
    func folderChangedWhileChecking() async throws {
        let dir = try ratingFolder("leave", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        let next = try ratingFolder("leave-next", ["B.jpg": "IMG_2034.jpg"])
        defer {
            cleanup(dir)
            cleanup(next)
        }
        let m = try await loaded(dir, reader: PairTestReader(sameShot, delays: ["A.ARW": .milliseconds(300)]))
        m.rateCurrent(5, fromKeyboard: false)
        let items = try FolderScanner.scan(folder: next)
        m.apply(FolderScanner.Result(folder: next, items: items, initialIndex: 0, sidecars: SidecarIndex.scan(folder: next, media: items)))
        #expect(m.current?.name == "B.jpg")
        try await Task.sleep(for: .milliseconds(100))
        await idle(m)
        #expect(try diskRating(dir, "A.JPG") == 5 && diskRating(dir, "A.ARW") == 5)
        #expect(try diskRating(next, "B.jpg") == 0)
    }

    @Test("审查第 3 条：另一个文件的星级还没读到时打星：当场读出旧值，撤销回到它原有的星级")
    func otherNotLoadedYet() async throws {
        let dir = try ratingFolder("unread", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 3)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        await verify(m)
        let raw = try item(m, "A.ARW")
        // 模拟后台还没读到 RAW 的星级
        m.ratings[raw.url] = nil
        m.persistedRatings[raw.url] = nil
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 5)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 3 && diskRating(dir, "A.JPG") == 0)
    }

    @Test("审查第 3 条：还没验明的一对、另一个文件星级没读到：撤销同样回到它原有的星级")
    func otherNotLoadedUnverified() async throws {
        let dir = try ratingFolder("unread-pending", ["A.JPG": "aurora.jpg", "A.ARW": ""])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 3)
        let m = try await loaded(dir, reader: PairTestReader(sameShot))
        let raw = try item(m, "A.ARW")
        m.ratings[raw.url] = nil
        m.persistedRatings[raw.url] = nil
        m.rateCurrent(5, fromKeyboard: false)
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 5)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 3)
    }

    @Test("审查第 3 条：批量清除星级时 RAW 的星级还没读到：不当成已是 0 跳过；撤销回到原有的星级")
    func batchClearNotLoaded() async throws {
        let dir = try ratingFolder("batch-unread", ["A.JPG": "aurora.jpg", "A.ARW": "", "B.jpg": "IMG_2034.jpg"])
        defer { cleanup(dir) }
        try preRate(dir, "A.ARW", 3)
        try preRate(dir, "A.JPG", 3)
        let m = try await loaded(dir, reader: PairTestReader(sameShot), grid: true)
        await verify(m)
        m.selectAllInGrid()
        let raw = try item(m, "A.ARW")
        m.ratings[raw.url] = nil
        m.persistedRatings[raw.url] = nil
        m.rateSelection(0)
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 0 && diskRating(dir, "A.JPG") == 0)
        await m.undoLast()
        await idle(m)
        #expect(try diskRating(dir, "A.ARW") == 3 && diskRating(dir, "A.JPG") == 3)
    }
}
