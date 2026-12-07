import AppKit
import Foundation
import Testing
@testable import Yilan

// 第 2 阶段：评星接进浏览模型（spec 第 1–5、7 节）。全部在临时目录的样例副本上做

private func defaults() -> UserDefaults { suite().defaults }

private func suite() -> (defaults: UserDefaults, name: String) {
    let name = "yilan-rating-test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    T5.pairingOff(d)   // 0.6 的行为：三个合成开关显式关（PR-36 默认开；技术方案第四部分 3.20）
    return (d, name)
}

/// 模型里某个文件名对应的星级（目录列出的路径可能是 /private/var…，不能直接拿 URL 比）
@MainActor
private func rating(_ model: BrowserModel, _ name: String) -> Int? {
    model.allItems.first { $0.name == name }.flatMap { model.ratings[$0.url] }
}

@MainActor
private func makeModel(_ folder: URL, initial: Int = 0, settings: AppSettings? = nil) throws -> BrowserModel {
    let model = BrowserModel(settings: settings ?? AppSettings(defaults: defaults()), recents: RecentFolders(defaults: defaults()))
    let items = try FolderScanner.scan(folder: folder)
    model.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: initial,
                                     sidecars: SidecarIndex.scan(folder: folder, media: items)))
    return model
}

/// 等到条件成立（最多 5 秒）
@MainActor
@discardableResult
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<250 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
private func idle(_ model: BrowserModel) async {
    await model.ratingWriter.waitUntilIdle()
    await waitFor { model.pendingRatingWrites == 0 }
}

@Suite("评星：按键")
struct RatingKeyTests {
    @Test("主键盘和小键盘的 0–5")
    func keys() {
        #expect(BrowserModel.ratingKey(29) == 0)
        #expect(BrowserModel.ratingKey(18) == 1)
        #expect(BrowserModel.ratingKey(23) == 5)
        #expect(BrowserModel.ratingKey(82) == 0)
        #expect(BrowserModel.ratingKey(87) == 5)
        #expect(BrowserModel.ratingKey(22) == nil)   // 6
        #expect(BrowserModel.ratingKey(25) == nil)   // 9
    }

    @Test("从 v0.2 升级才显示快捷键变化，新装不显示，只显示一次")
    @MainActor
    func upgradeNotice() {
        let old = suite()
        old.defaults.set("all", forKey: MediaFilter.defaultsKey)
        let upgraded = AppSettings(defaults: old.defaults, domainName: old.name)
        #expect(upgraded.consumeUpgradeFromV02(currentVersion: "0.3.0"))
        #expect(!upgraded.consumeUpgradeFromV02(currentVersion: "0.3.0"))
        let new = suite()
        let fresh = AppSettings(defaults: new.defaults, domainName: new.name)
        #expect(!fresh.consumeUpgradeFromV02(currentVersion: "0.3.0"))
    }
}

@Suite("评星：浏览模型", .serialized)
@MainActor
struct RatingModelTests {
    @Test("打星（默认写小文件，原图不动）：界面立即变化；⌘Z 恢复，小文件删掉；第一次建小文件有提示")
    func rateAndUndo() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir)
        #expect(model.settings.ratingStorage == .sidecar)
        let item = try #require(model.current)
        let sha = try MetaFixtures.sha(item.url)
        let side = dir.appendingPathComponent("IMG_2034.xmp")
        await waitFor { model.ratingsLoaded }
        #expect(model.currentRating == 0)

        model.rateCurrent(4, fromKeyboard: true)
        #expect(model.currentRating == 4)                 // 不等写盘
        #expect(model.ratingFlash?.value == 4)
        #expect(model.undoMenuTitle == String(localized: "撤销“评星”"))
        await idle(model)
        #expect(try MetaFixtures.sha(item.url) == sha)    // 原图一个字节都不变
        #expect(try XMPPacket(data: Data(contentsOf: side)).rating == 4)
        if case .sidecarCreated(let name, let isRaw)? = model.hint { #expect(name == "IMG_2034.xmp" && !isRaw) } else {
            Issue.record("第一次为图片建小文件应该有提示")
        }

        model.rateCurrent(4, fromKeyboard: true)          // 相同数字：不进记录
        #expect(model.undoHistory.entries.count == 1)

        await model.undoLast()
        #expect(model.currentRating == 0)
        await idle(model)
        #expect(!FileManager.default.fileExists(atPath: side.path))
        #expect(try MetaFixtures.sha(item.url) == sha)
        #expect(!model.canUndo)
    }

    @Test("选「写入图片文件内部」时写进 JPEG；撤销后文件里也恢复")
    func embeddedMode() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: defaults())
        settings.ratingStorage = .embedded
        let model = try makeModel(dir, settings: settings)
        let item = try #require(model.current)
        await waitFor { model.ratingsLoaded }
        model.rateCurrent(4, fromKeyboard: true)
        await idle(model)
        #expect(ImageIOMetadata.rating(at: item.url) == 4)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["IMG_2034.jpg"])
        await model.undoLast()
        await idle(model)
        #expect(RatingValue.display(ImageIOMetadata.rating(at: item.url)) == 0)
    }

    @Test("清除星级有提示；未评星时按 0 什么都不做")
    func clear() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir)
        await waitFor { model.ratingsLoaded }
        model.rateCurrent(0, fromKeyboard: true)
        #expect(!model.canUndo)
        #expect(model.toast == nil)
        model.rateCurrent(2, fromKeyboard: true)
        model.rateCurrent(0, fromKeyboard: true)
        #expect(model.toast?.text == String(localized: "已清除星级"))
        #expect(model.undoHistory.entries.count == 2)
        await idle(model)
    }

    @Test("评星和删除共用撤销记录，按时间倒序撤销")
    func sharedHistory() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir)
        await waitFor { model.ratingsLoaded }
        let first = try #require(model.current)
        model.rateCurrent(3, fromKeyboard: true)
        await idle(model)
        await model.performDelete(first)
        #expect(model.undoMenuTitle == String(localized: "撤销“移到废纸篓”"))
        await model.undoLast()                             // 先放回文件
        #expect(FileManager.default.fileExists(atPath: first.url.path))
        #expect(model.undoMenuTitle == String(localized: "撤销“评星”"))
        await model.undoLast()                             // 再撤销评星，并回到那张
        #expect(model.current?.url == first.url)
        await idle(model)
        #expect(RatingFileIO.read(first, sidecars: try MetaFixtures.index(dir)).value == 0)
    }

    @Test("删除带 .xmp 的文件：小文件一起进废纸篓，撤销后一起回来")
    func trashSidecar() async throws {
        let dir = try MetaFixtures.copy(["gears.gif", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir)
        let gif = try #require(model.current)
        #expect(gif.name == "gears.gif")
        await waitFor { model.ratingsLoaded }
        model.rateCurrent(5, fromKeyboard: true)
        await idle(model)
        let side = dir.appendingPathComponent("gears.xmp")
        #expect(FileManager.default.fileExists(atPath: side.path))
        await model.performDelete(gif)
        #expect(!FileManager.default.fileExists(atPath: side.path))
        await model.undoLast()
        #expect(FileManager.default.fileExists(atPath: gif.url.path))
        #expect(FileManager.default.fileExists(atPath: side.path))
    }

    @Test("位置不可写：提示，星级不变，不进撤销记录")
    func readOnly() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        chmod(dir.path, 0o555)
        defer {
            chmod(dir.path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        let model = try makeModel(dir)
        #expect(!model.folderWritable)
        #expect(!model.canRateCurrent)
        model.rateCurrent(3, fromKeyboard: true)
        #expect(model.currentRating ?? 0 == 0)
        #expect(!model.canUndo)
        #expect(model.toast?.text == String(localized: "无法保存星级：此位置不可写"))
        #expect(model.toast?.tone == .warning)
    }

    @Test("写盘失败：界面恢复、这次操作从撤销记录里拿掉")
    func writeFailureReverts() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir)
        await waitFor { model.ratingsLoaded }
        let item = try #require(model.current)
        await model.ratingWriter.setDelayForTesting(.milliseconds(300))
        model.rateCurrent(2, fromKeyboard: true)
        // 写之前把文件夹改成只读：写入失败
        chmod(dir.path, 0o555)
        defer { chmod(dir.path, 0o755) }
        await idle(model)
        #expect(model.ratings[item.url] == 0)
        #expect(!model.canUndo)
        #expect(model.toast?.tone == .warning)
        await model.ratingWriter.setDelayForTesting(nil)
    }

    @Test("打开文件夹后读出已有星级（内嵌和小文件）")
    func loadsExisting() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "gears.gif", "IMG_2031.heic"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try MetaFixtures.index(dir)
        _ = try RatingFileIO.write(3, for: MetaFixtures.item(dir.appendingPathComponent("IMG_2034.jpg")), mode: .embedded, sidecars: index)
        _ = try RatingFileIO.write(5, for: MetaFixtures.item(dir.appendingPathComponent("gears.gif")), mode: .embedded, sidecars: index)
        let model = try makeModel(dir)
        await waitFor { model.ratingsLoaded }
        #expect(rating(model, "IMG_2034.jpg") == 3)
        #expect(rating(model, "gears.gif") == 5)
        #expect(rating(model, "IMG_2031.heic") == 0)
    }

    @Test("一览自己写星级不算文件被改：当前图片不重载；其他软件改了小文件会重读")
    func syncIgnoresOwnWrites() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "gears.gif"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir, initial: 1)
        await waitFor { model.ratingsLoaded }
        let jpeg = try #require(model.current)
        #expect(jpeg.name == "IMG_2034.jpg")
        model.rateCurrent(4, fromKeyboard: true)
        await idle(model)
        let scanned = try FolderScanner.scan(folder: dir)
        model.applySync(scanned, sidecars: SidecarIndex.scan(folder: dir, media: scanned))
        #expect(model.current == jpeg)                      // 还是同一个条目，没有重新加载
        #expect(model.toast?.text != String(localized: "当前文件已被删除或移走"))

        // 其他软件新建了 gears.gif 的小文件
        let side = dir.appendingPathComponent("gears.xmp")
        try Data(lightroomStyleXMP.utf8).write(to: side)
        let again = try FolderScanner.scan(folder: dir)
        model.applySync(again, sidecars: SidecarIndex.scan(folder: dir, media: again))
        #expect(await waitFor { rating(model, "gears.gif") == 2 })
    }

    @Test("闪现只在按键时出现；设置关掉后不闪；鼠标点星不闪（R3a）")
    func flashRules() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: defaults())
        #expect(settings.flashRatingOnStage)
        let model = try makeModel(dir, settings: settings)
        await waitFor { model.ratingsLoaded }
        model.rateCurrent(2, fromKeyboard: false)
        #expect(model.ratingFlash == nil)
        model.rateCurrent(3, fromKeyboard: true)
        #expect(model.ratingFlash?.value == 3)
        model.ratingFlash = nil
        settings.flashRatingOnStage = false
        model.rateCurrent(4, fromKeyboard: true)
        #expect(model.ratingFlash == nil)
        #expect(model.currentRating == 4)
        await idle(model)
    }

    // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：视频照常评星，星级写进 river.mp4.xmp
    @Test("视频：按 0 不动、按 4 照常打星；写进 river.mp4.xmp，进撤销记录（v0.7 VR-02）")
    func videoNotRatable() async throws {
        let dir = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try makeModel(dir)
        await waitFor { model.ratingsLoaded }
        #expect(model.currentIsRatable && model.canRateCurrent)
        model.rateCurrent(0, fromKeyboard: true)
        #expect(model.toast == nil)
        model.rateCurrent(4, fromKeyboard: true)
        #expect(model.toast == nil)
        #expect(model.canUndo && model.ratingFlash?.value == 4 && model.currentRating == 4)
        await idle(model)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["river.mp4", "river.mp4.xmp"])
    }

    @Test("星级 -1 的文件：按 0 不动它，按 3 改写")
    func rejectedFile() async throws {
        let dir = try MetaFixtures.copy(["gears.gif"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let side = dir.appendingPathComponent("gears.xmp")
        let rejectedText = lightroomStyleXMP.replacingOccurrences(of: "xmp:Rating=\"2\"", with: "xmp:Rating=\"-1\"")
        try Data(rejectedText.utf8).write(to: side)
        let model = try makeModel(dir)
        await waitFor { model.ratingsLoaded }
        #expect(model.currentRating == 0)
        model.rateCurrent(0, fromKeyboard: true)
        await idle(model)
        #expect(try String(contentsOf: side, encoding: .utf8) == rejectedText)
        #expect(!model.canUndo)
        model.rateCurrent(3, fromKeyboard: true)
        await idle(model)
        #expect(try XMPPacket(data: Data(contentsOf: side)).rating == 3)
    }

    @Test("打星后自动下一张：键盘评星后跳到下一张，鼠标不跳")
    func autoAdvance() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: defaults())
        settings.autoAdvanceAfterRating = true
        let model = try makeModel(dir, settings: settings)
        await waitFor { model.ratingsLoaded }
        #expect(model.currentIndex == 0)
        model.rateCurrent(3, fromKeyboard: true)
        #expect(model.currentIndex == 1)
        model.rateCurrent(2, fromKeyboard: false)
        #expect(model.currentIndex == 1)
        await idle(model)
    }
}

@Suite("读星级的先后")
struct RatingLoadOrderTests {
    private func item(_ n: Int) -> MediaItem {
        MediaItem(url: URL(fileURLWithPath: "/tmp/yilan-order/\(n).jpg"), format: .standard,
                  fileSize: 1, modificationDate: Date(timeIntervalSince1970: 0))
    }

    @Test("离当前位置近的先读；几千个文件也很快")
    func nearestFirst() {
        let all = (0..<10).map(item)
        let order = BrowserModel.nearestFirst([all[0], all[9], all[4], all[6], all[5]], in: all, center: 5)
        #expect(order.first == all[5])
        #expect(Set(order.prefix(3)) == [all[5], all[4], all[6]])
        #expect(order.last == all[0])
        let many = (0..<5000).map(item)
        let start = ContinuousClock.now
        let sorted = BrowserModel.nearestFirst(many, in: many, center: 2500)
        #expect(sorted.count == 5000 && sorted.first == many[2500])
        #expect(ContinuousClock.now - start < .milliseconds(200))
    }
}
