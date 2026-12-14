import AppKit
import Foundation
import Testing
@testable import Yilan

// 批量评星（spec X7）：图标视图多选时按 1–5 / 0

@MainActor
private func makeGrid(_ files: [String], settings: AppSettings? = nil, prepare: (URL) throws -> Void = { _ in }) async throws -> (BrowserModel, URL) {
    let folder = try MetaFixtures.copy(files)
    try prepare(folder)
    let model = try T5.model(folder, settings: settings)
    model.setViewMode(.grid)
    _ = await T5.waitFor { model.ratingsLoaded }
    return (model, folder)
}

@MainActor
private func pick(_ model: BrowserModel, _ names: [String]) {
    model.deselectAllInGrid()
    for (n, name) in names.enumerated() {
        if let item = model.items.first(where: { $0.name == name }) { model.gridClick(item.url, command: n > 0, shift: false) }
    }
}

@MainActor
private func press(_ model: BrowserModel, _ digit: Int) throws {
    #expect(model.handleKey(try T5.key(T5.digitKeyCodes[digit]!, "\(digit)")))
}

@MainActor
private func idle(_ model: BrowserModel) async {
    await model.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { model.pendingRatingWrites == 0 && model.ratingBatches.isEmpty }
}

@MainActor
private func rating(_ model: BrowserModel, _ name: String) -> Int? {
    model.allItems.first { $0.name == name }.flatMap { model.ratings[$0.url] }
}

/// 一张一张地打星（单选时的老路径），用来准备初始星级
@MainActor
private func rateOne(_ model: BrowserModel, _ name: String, _ value: Int) async {
    pick(model, [name])
    model.rateCurrent(value, fromKeyboard: false)
    await idle(model)
}

/// 从磁盘重新读一个文件的星级（确认真的写进去了）
private func diskRating(_ folder: URL, _ name: String) throws -> Int {
    let items = try FolderScanner.scan(folder: folder)
    let item = try #require(items.first { $0.name == name })
    return RatingFileIO.read(item, sidecars: SidecarIndex.scan(folder: folder, media: items)).value
}

@Suite("批量评星")
struct BatchRatingTests {
    // // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：视频一起打，提示条写「项」（VR-21）
    @Test("多选按数字键：选中的图片和视频全部设成这个星级；闪现写项数（spec X7-01、X7-02，v0.7 VR-21）")
    @MainActor
    func ratesSelection() async throws {
        let (model, folder) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"])
        model.selectAllInGrid()
        try press(model, 4)
        for name in ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"] { #expect(rating(model, name) == 4) }
        #expect(rating(model, "river.mp4") == 4)
        #expect(model.ratingFlash?.value == 4 && model.ratingFlash?.count == 4)
        #expect(model.toast?.text == String(localized: "已给 \(4) 项评 \(4) 星"))
        #expect(model.toast?.action == .undo)
        #expect(model.grid.selection.count == 4)            // 选择不变
        await idle(model)
        for name in ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"] { #expect(try diskRating(folder, name) == 4) }
    }

    @Test("已经是这个星级的不动；整批一条撤销记录，⌘Z 每张恢复成各自原来的星级（spec X7-01、X7-03）")
    @MainActor
    func undoRestoresEach() async throws {
        let (model, folder) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        await rateOne(model, "aurora.jpg", 2)
        await rateOne(model, "IMG_2034.jpg", 5)
        let before = model.undoHistory.entries.count
        pick(model, ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        try press(model, 5)
        // IMG_2034 已经是 5 星：不算在改动里
        #expect(model.ratingFlash?.count == 2)
        #expect(model.toast?.text == String(localized: "已给 \(2) 项评 \(5) 星"))   // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意（VR-21）
        #expect(model.undoHistory.entries.count == before + 1)
        #expect(model.undoMenuTitle == String(localized: "撤销“评星”"))
        await idle(model)
        await model.undoLast()
        #expect(rating(model, "aurora.jpg") == 2 && rating(model, "IMG_2034.jpg") == 5 && rating(model, "IMG_2052.jpg") == 0)
        await idle(model)
        #expect(try diskRating(folder, "aurora.jpg") == 2)
        #expect(try diskRating(folder, "IMG_2034.jpg") == 5)
        #expect(try diskRating(folder, "IMG_2052.jpg") == 0)
        #expect(model.undoHistory.entries.count == before)
    }

    @Test("按 0：选中的图片全部清除星级（spec X7-01）")
    @MainActor
    func clears() async throws {
        let (model, _) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg"])
        await rateOne(model, "aurora.jpg", 3)
        await rateOne(model, "IMG_2034.jpg", 1)
        model.selectAllInGrid()
        try press(model, 0)
        #expect(rating(model, "aurora.jpg") == 0 && rating(model, "IMG_2034.jpg") == 0)
        await idle(model)
        await model.undoLast()
        #expect(rating(model, "aurora.jpg") == 3 && rating(model, "IMG_2034.jpg") == 1)
    }

    @Test("有的文件写不进去：它的星恢复原状，提示失败数，其余保持新星级；撤销只管写成的（spec X7-04）")
    @MainActor
    func partialFailure() async throws {
        // IMG_2034.jpg 的小文件位置被一个同名文件夹占着：这一张写不进去
        let (model, folder) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"]) { folder in
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("IMG_2034.xmp"), withIntermediateDirectories: false)
        }
        model.selectAllInGrid()
        try press(model, 5)
        await idle(model)
        #expect(rating(model, "IMG_2034.jpg") == 0)
        #expect(rating(model, "aurora.jpg") == 5 && rating(model, "IMG_2052.jpg") == 5)
        #expect(model.toast?.text == String(localized: "有 \(1) 项的星级无法保存：此位置不可写"))   // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意（失败提示改成「项」）
        #expect(model.toast?.tone == .warning)
        guard case .ratingBatch(let batch)? = model.undoHistory.last else {
            Issue.record("撤销记录里应该有这次批量评星")
            return
        }
        #expect(Set(batch.changes.map(\.item.name)) == ["aurora.jpg", "IMG_2052.jpg"])
        await model.undoLast()
        await idle(model)
        #expect(try diskRating(folder, "aurora.jpg") == 0)
        #expect(try diskRating(folder, "IMG_2052.jpg") == 0)
    }

    @Test("整个位置不可写：一张都不改，提示失败数，不进撤销记录（spec X7-04）")
    @MainActor
    func readOnlyFolder() async throws {
        let (model, folder) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg"]) { folder in
            chmod(folder.path, 0o555)
        }
        defer { chmod(folder.path, 0o755) }
        #expect(!model.folderWritable)
        model.selectAllInGrid()
        try press(model, 3)
        #expect(rating(model, "aurora.jpg") ?? 0 == 0 && rating(model, "IMG_2034.jpg") ?? 0 == 0)
        #expect(model.toast?.text == String(localized: "有 \(2) 项的星级无法保存：此位置不可写"))   // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意（失败提示改成「项」）
        #expect(!model.canUndo)
    }

    @Test("星级筛选生效时：改完不符合条件的全部暂留，选中集合变化时一起消失（spec X7-05）")
    @MainActor
    func stickyWhileFiltered() async throws {
        let (model, _) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "harbor_night.png"])
        for name in ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"] { await rateOne(model, name, 3) }
        var f = BrowseFilter()
        f.rating.mode = .stars(3)
        model.setBrowseFilter(f)
        try #require(model.items.count == 3)
        pick(model, ["aurora.jpg", "IMG_2034.jpg"])
        try press(model, 1)
        await idle(model)
        // 两张都不符合了，但都还在原位
        #expect(model.items.map(\.name) == ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        #expect(model.grid.selection.count == 2)
        // 选中别的：两张一起消失
        pick(model, ["IMG_2052.jpg"])
        #expect(model.items.map(\.name) == ["IMG_2052.jpg"])
    }

    // // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：只选了视频也照常打星，视频文件本身不动
    @Test("选中的全是视频：照常打星，只写旁边的「完整文件名.xmp」（spec X7-01，v0.7 VR-21）")
    @MainActor
    func onlyVideos() async throws {
        let (model, folder) = try await makeGrid(["river.mp4", "IMG_2036.mov", "aurora.jpg"])
        let before = try T5.snapshot(folder)
        pick(model, ["river.mp4", "IMG_2036.mov"])
        try press(model, 2)
        #expect(model.toast?.text == String(localized: "已给 \(2) 项评 \(2) 星"))
        #expect(model.canUndo)
        await idle(model)
        let after = try T5.snapshot(folder)
        #expect(after.filter { before.keys.contains($0.key) } == before)
        #expect(Set(after.keys).subtracting(before.keys) == ["IMG_2036.mov.xmp", "river.mp4.xmp"])
    }

    // v0.8 第四部分第 3 条：「文件 › 评星」和右键「评星 ›」多选时作用于选中的全部（0.7 只作用于当前这一张），负责人 2026-12-14 定
    @Test("图标视图选 4 项，右键或「文件 › 评星」选 2 星：4 项都是 2 星，一条撤销记录（SP-36、PRD 第 5 节 SP11）")
    @MainActor
    func menuRatesSelection() async throws {
        let (model, folder) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4", "IMG_2035.heic"])
        await rateOne(model, "IMG_2035.heic", 4)
        let before = model.undoHistory.entries.count
        pick(model, ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"])
        let menu = try #require(model.fileMenu(.gridItem).first { $0.title == String(localized: "评星") })
        #expect(menu.enabled)
        model.perform(.rate(2))
        await idle(model)
        for name in ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"] { #expect(rating(model, name) == 2) }
        #expect(rating(model, "IMG_2035.heic") == 4)        // 没选中的不动
        #expect(model.undoHistory.entries.count == before + 1)
        #expect(model.grid.selection.count == 4)
        for name in ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"] { #expect(try diskRating(folder, name) == 2) }
        // ⌘Z 一次全部回去
        await model.undoLast()
        await idle(model)
        for name in ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"] { #expect(rating(model, name) == 0) }
    }

    @Test("「评星 ›」什么时候是灰的：和按数字键没有反应的情况一样（SP-36）")
    @MainActor
    func ratingMenuEnabled() async throws {
        let (model, _) = try await makeGrid(["aurora.jpg", "IMG_2034.jpg"])
        func enabled(_ context: FileMenuContext) -> Bool? {
            model.fileMenu(context).first { $0.title == String(localized: "评星") }?.enabled
        }
        pick(model, ["aurora.jpg"])
        #expect(enabled(.gridItem) == true)
        pick(model, ["aurora.jpg", "IMG_2034.jpg"])
        #expect(enabled(.gridItem) == true)
        // 批量进行中、确认框开着：灰；菜单栏「文件 › 评星」也一样
        model.batchProgress = BatchProgress(kind: .copy, total: 2)
        #expect(enabled(.gridItem) == false)
        #expect(enabled(.menuBarFile) == false)
        model.batchProgress = nil
        #expect(enabled(.gridItem) == true)
        pick(model, ["aurora.jpg"])
        model.pendingDelete = model.current
        #expect(enabled(.gridItem) == false)
        model.pendingDelete = nil
        #expect(enabled(.gridItem) == true)
    }
}
