import AppKit
import Foundation
import Testing
@testable import Yilan

// 保护标记（v0.6 LK，缩小后的范围：能读出来、能筛选，对锁定文件的写操作干净地拒绝）。
// 锁定的文件只在测试自己的临时目录里建，结束前解锁以便清理

/// 测试夹具：锁上（设 uchg）。用完调用 unlockAll
@discardableResult
func lockFile(_ url: URL) throws -> URL {
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
    return url
}

/// 把目录里的文件全部解锁（测试结束前调用，免得临时目录删不掉）
func unlockAll(_ dir: URL) {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: dir.appendingPathComponent(name).path)
    }
}

/// 一个锁定文件的「指纹」：内容摘要、修改时间（纳秒）、是否锁定
func lockedFingerprint(_ url: URL) throws -> String {
    let t = MetaFixtures.mtime(url)
    return try MetaFixtures.sha(url) + "@\(t.tv_sec).\(t.tv_nsec)#\(FileLock.isLocked(url))"
}

@MainActor
func protectedModel(_ names: [String] = ["aurora.jpg", "IMG_2034.jpg", "harbor_night.png", "river.mp4"],
                    locked: [String] = ["IMG_2034.jpg", "river.mp4"], settings: AppSettings? = nil) async throws -> (BrowserModel, URL) {
    let dir = try MetaFixtures.copy(names)
    for name in locked { try lockFile(dir.appendingPathComponent(name)) }
    let m = try T5.model(dir, settings: settings)
    _ = await T5.waitFor { m.protectedURLs.count == locked.count && m.tagsLoaded }
    return (m, dir)
}

@Suite("保护标记：读取、显示、筛选（LK1、LK2、LK6）", .serialized)
struct ProtectionReadTests {
    @Test("只认文件自己的「已锁定」：只读权限、只读文件夹都不算（LK1-01）")
    func lockFlag() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { unlockAll(dir); try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        let a = dir.appendingPathComponent("aurora.jpg"), b = dir.appendingPathComponent("IMG_2034.jpg")
        try lockFile(a)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: b.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        #expect(FileLock.isLocked(a))
        #expect(!FileLock.isLocked(b))
        #expect(FileLock.lockedAmong([a, b, dir.appendingPathComponent("missing.jpg")]) == [a])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: b.path)
    }

    @Test("打开文件夹后在后台读出来；视频也算；信息面板、「拷贝信息」有保护一行；外部去掉锁定后跟着变（LK1-04 至 LK1-07）")
    @MainActor
    func readAndRefresh() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        let locked = dir.appendingPathComponent("IMG_2034.jpg")
        #expect(m.protectedURLs.map(\.lastPathComponent).sorted() == ["IMG_2034.jpg", "river.mp4"])
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        #expect(m.currentIsProtected)
        m.setInfoVisible(true)
        _ = await T5.waitFor { m.info != nil }
        #expect(m.copyInfoText()?.components(separatedBy: "\n").last == String(localized: "保护：已保护（文件已锁定）", comment: "拷贝信息里的保护行（TX-L13）"))
        // 在访达里去掉「已锁定」：属性变化事件 → 重读
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path)
        m.folderAttributesDidChange(realPaths: [locked.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { !m.currentIsProtected })
        #expect(m.copyInfoText()?.contains(String(localized: "保护：已保护（文件已锁定）", comment: "拷贝信息里的保护行（TX-L13）")) == false)
        try lockFile(locked)
        m.folderAttributesDidChange(realPaths: [locked.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { m.currentIsProtected })
    }

    @Test("筛选「已保护」：只在有受保护的文件时出现；数量按其他条件算；和格式、标签同时满足；摘要写「已保护」（LK2-01 至 LK2-03）")
    @MainActor
    func filter() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        #expect(m.filterFacets.hasProtected && m.filterFacets.protectedCount == 2)
        m.toggleProtectionFilter()
        #expect(Set(m.items.map(\.name)) == ["IMG_2034.jpg", "river.mp4"])
        #expect(m.browseFilter.summaryParts == [String(localized: "已保护", comment: "筛选胶囊、按钮摘要（TX-L03）")])
        m.toggleFormat(.jpeg)
        #expect(m.items.map(\.name) == ["IMG_2034.jpg"])
        #expect(m.browseFilter.activeKinds == 2)
        // 「已保护」的数量算上格式条件
        #expect(m.filterFacets.protectedCount == 1)
        // v0.7 改变了 0.6 的表现（FL-121 / FL-129）：「视频」按视频自己的生效条件计数，
        // 「JPEG」在视频下暂时不起作用，只剩「已保护」→ river.mp4
        #expect(m.filteredCounts[.videos] == 1)
        m.clearBrowseFilter()
        #expect(!m.browseFilter.protection.isActive && m.items.count == 4)
        // 没有受保护文件的文件夹：分区不出现
        let plain = try MetaFixtures.copy(["aurora.jpg"])
        m.apply(FolderScanner.Result(folder: plain, items: try FolderScanner.scan(folder: plain), initialIndex: 0,
                                     sidecars: SidecarIndex.scan(folder: plain, media: [])))
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!m.filterFacets.hasProtected && m.protectedURLs.isEmpty)
    }

}

// MARK: - 对锁定文件的写操作：干净地拒绝

@MainActor
private func waitIdle(_ m: BrowserModel) async {
    _ = await T5.waitFor { !m.batchRunning && !m.trashBusy && !m.tagWriteBusy }
    await m.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { m.pendingRatingWrites == 0 }
}

@Suite("保护标记：对锁定文件的写操作（删除、评星、保存旋转、替换原图、标签、移动、复制）", .serialized)
struct ProtectionWriteTests {
    @Test("删除：单张受保护的不删，提示原因；文件内容、修改时间、锁定都不变")
    @MainActor
    func deleteSingle() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        m.requestDelete()
        #expect(m.pendingDelete == nil)
        #expect(m.toast?.text == BrowserModel.protectedPhotoNotDeleted)
        m.settings.confirmBeforeDelete = false
        m.requestDelete()
        await waitIdle(m)
        #expect(try lockedFingerprint(url) == before)
        #expect(m.allItems.contains { $0.name == "IMG_2034.jpg" })
        m.select(m.items.firstIndex { $0.name == "river.mp4" })
        m.requestDelete()
        #expect(m.toast?.text == BrowserModel.protectedVideoNotDeleted)
    }

    @Test("删除：多选跳过受保护的，确认框写明，删完提示条写明；受保护的原样留着、仍然选中；全是受保护的不弹框、提示")
    @MainActor
    func deleteBatch() async throws {
        let (m, dir) = try await protectedModel(locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.requestBatchDelete()
        let request = try #require(m.pendingBatchDelete)
        #expect(request.count == 3 && request.protectedItems.map(\.name) == ["IMG_2034.jpg"])
        #expect(request.protectedNote == String(localized: "选中了 \(4) 项，其中 \(1) 张是受保护的照片，不会删除。", comment: "批量删除确认框说明（TX-N05）"))
        #expect(request.scope == .some)
        m.confirmBatchDelete()
        await waitIdle(m)
        _ = await T5.waitFor { m.toast != nil }
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已将 \(3) 项移到废纸篓", comment: "批量删除后的提示条；%lld 是数量")
                + String(localized: "，\(1) 张受保护的照片没有删除", comment: "批量删除提示条后半句（TX-N15）；%lld 是数量") + "。")
        #expect(m.allItems.map(\.name) == ["IMG_2034.jpg"])
        #expect(m.grid.selection.count == 1)
        #expect(try lockedFingerprint(url) == before)
        // 全是受保护的
        let (m2, dir2) = try await protectedModel(locked: ["IMG_2034.jpg", "river.mp4"])
        defer { unlockAll(dir2) }
        m2.setViewMode(.grid)
        m2.gridClick(try #require(m2.items.first { $0.name == "IMG_2034.jpg" }).url, command: false, shift: false)
        m2.gridClick(try #require(m2.items.first { $0.name == "river.mp4" }).url, command: true, shift: false)
        m2.requestBatchDelete()
        #expect(m2.pendingBatchDelete == nil && m2.toast?.tone == .warning)
    }

    @Test("评星：设成「写进文件内部」也改存旁边的 .xmp，照片一个字节都不动、仍然锁定（LK4-01）")
    @MainActor
    func rating() async throws {
        let settings = T5.settings()
        settings.ratingStorage = .embedded
        let (m, dir) = try await protectedModel(settings: settings)
        defer { unlockAll(dir) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        _ = await T5.waitFor { m.ratingsLoaded }
        m.rateCurrent(4, fromKeyboard: false)
        await waitIdle(m)
        #expect(try lockedFingerprint(url) == before)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("IMG_2034") && $0.lowercased().hasSuffix(".xmp") })
        #expect(m.ratings[url] == 4 || m.ratings.first { $0.key.lastPathComponent == "IMG_2034.jpg" }?.value == 4)
        #expect(m.toast?.tone != .warning)
    }

    @Test("保存旋转：主按钮和「改原图方向」没有反应，「另存为副本」照常、副本不锁定；编辑里「替换原图…」灰、⌥↩ 没反应，另存副本照常（LK4-03 至 LK4-05、LK4-09）")
    @MainActor
    func rotationAndReplace() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        _ = await T5.waitFor { m.displayed != nil && m.displayedItem == m.current }
        m.rotate(1)
        #expect(m.showsSaveRotation && m.currentIsProtectedForWrite)
        m.saveRotation()
        m.saveRotation(toOriginal: true)
        await waitIdle(m)
        #expect(try lockedFingerprint(url) == before)
        #expect(m.undoHistory.entries.isEmpty)
        m.saveRotation(toOriginal: false)
        _ = await T5.waitFor { m.undoHistory.canUndo }
        await waitIdle(m)
        let copies = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0 != "IMG_2034.jpg" && $0.hasPrefix("IMG_2034") }
        let copy = try #require(copies.first)
        #expect(!FileLock.isLocked(dir.appendingPathComponent(copy)))
        #expect(try lockedFingerprint(url) == before)
        // 编辑
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        _ = await T5.waitFor { m.displayed != nil && m.displayedItem == m.current }
        m.enterEdit()
        let session = try #require(m.edit)
        #expect(session.originalProtected)
        m.requestReplace()
        #expect(!session.confirmReplace)
        m.cancelEdit()
        #expect(try lockedFingerprint(url) == before)
    }

    @Test("标签：单张受保护的色点一排和「标签…」灰、⌃ 键出提示、不改；多选混合只改没保护的，提示条写明（LK7-01、LK7-03、LK7-04）")
    @MainActor
    func tags() async throws {
        let (m, dir) = try await protectedModel(locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        #expect(!m.canEditTags && m.tagTargetsAllProtected)
        #expect(m.tagDotStates.allSatisfy { !$0.enabled })
        let row = try #require(m.fileMenu(.single).first { if case .tagRow = $0.kind { true } else { false } })
        #expect(row.help == BrowserModel.protectedTagHint)
        #expect(m.fileMenu(.single).first { $0.action == .tagsPanel }?.enabled == false)
        #expect(m.handleKey(try T5.key(18, "1", .control)))
        #expect(m.toast?.text == BrowserModel.protectedTagHint)
        // 「受保护所以没做」和删除被拒绝一样是黄色小锁，三角留给真正的失败
        #expect(m.toast?.symbol == "lock" && m.toast?.tone == .warning)
        m.openTagsPanel()
        #expect(!m.tagsPanelOpen)
        #expect(FinderTags.attribute(url) == nil)
        #expect(try lockedFingerprint(url) == before)
        // 多选混合
        m.hideToast()
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "IMG_2034.jpg" }).url, command: false, shift: false)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: true, shift: false)
        #expect(m.canEditTags && m.tagTargets.map(\.name) == ["aurora.jpg"])
        m.toggleTag(.color(.red), source: .menu)
        _ = await T5.waitFor { !m.tagWriteBusy && m.toast != nil }
        #expect(FinderTags.attribute(url) == nil)
        #expect(try lockedFingerprint(url) == before)
        #expect(FinderTags.read(dir.appendingPathComponent("aurora.jpg"))?.map(\.color) == [.red])
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已给 \(1) 项添加标签“\(TagNaming.current.name(.red))”", comment: "多选打标签（TX-G10）；%1$lld 是数量，%2$@ 是标签名")
                + String(localized: "，\(1) 张受保护的没有改", comment: "标签提示条后半句（TX-G15 至 TX-G17）；%lld 是数量") + "。")
    }

    @Test("移动：只选了受保护的时灰并写原因；混合时跳过受保护的，提示条写明，原件不动（LK8-01、LK8-02）")
    @MainActor
    func move() async throws {
        let (m, dir) = try await protectedModel(locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let dest = try MetaFixtures.copy([])
        defer { unlockAll(dest) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        #expect(!m.canMove && m.canTransfer)
        let move = try #require(m.fileMenu(.single).first { $0.action == .moveTo })
        #expect(!move.enabled && move.help == BrowserModel.protectedMoveHint)
        #expect(m.fileMenu(.single).first { $0.action == .copyTo }?.enabled == true)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        #expect(m.canMove)
        let locked = m.allItems.filter { m.isProtected($0) }
        await m.performTransfer(.move, m.allItems.filter { !m.isProtected($0) }, to: dest, skippedProtected: locked)
        await waitIdle(m)
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已移动 \(3) 项到“\(dest.lastPathComponent)”", comment: "移动到文件夹完成；%lld 是数量，%@ 是文件夹名")
                + String(localized: "，\(1) 张受保护的没有移动", comment: "移动提示条后半句（TX-L11）；%lld 是数量") + "。")
        #expect(try lockedFingerprint(url) == before)
        #expect(m.allItems.map(\.name) == ["IMG_2034.jpg"])
    }

    @Test("复制：照常，副本保持锁定、内容相同，目标里没有临时文件；原件不动（LK8-03、实验 L3）")
    @MainActor
    func copy() async throws {
        let (m, dir) = try await protectedModel(locked: ["IMG_2034.jpg", "river.mp4"])
        defer { unlockAll(dir) }
        let dest = try MetaFixtures.copy([])
        defer { unlockAll(dest) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["红色\n6"])
        let before = try lockedFingerprint(url)
        await m.performTransfer(.copy, m.allItems, to: dest)
        await waitIdle(m)
        let names = try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()
        #expect(names == ["IMG_2034.jpg", "aurora.jpg", "harbor_night.png", "river.mp4"])
        #expect(!names.contains { $0.hasPrefix(".yilan-") })
        let copied = dest.appendingPathComponent("IMG_2034.jpg")
        #expect(FileLock.isLocked(copied) && FileLock.isLocked(dest.appendingPathComponent("river.mp4")))
        #expect(try MetaFixtures.sha(copied) == (try MetaFixtures.sha(url)))
        #expect(!FileLock.isLocked(dest.appendingPathComponent("aurora.jpg")))
        #expect(FinderTags.read(dest.appendingPathComponent("aurora.jpg"))?.map(\.color) == [.red])
        #expect(try lockedFingerprint(url) == before)
        // 同一个文件夹里复制（得到带序号的副本）
        await m.performTransfer(.copy, m.allItems.filter { $0.name == "IMG_2034.jpg" }, to: dir)
        await waitIdle(m)
        let here = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(!here.contains { $0.hasPrefix(".yilan-") })
        #expect(here.filter { $0.hasPrefix("IMG_2034") }.count == 2)
    }

    @Test("导出为 JPEG：导出的新文件不锁定，原件不动（LK4-09）")
    @MainActor
    func export() async throws {
        let dir = try MetaFixtures.copy([])
        defer { unlockAll(dir) }
        let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
        let junk = Data((0..<4096).map { UInt8($0 % 251) })
        let raw = dir.appendingPathComponent("DSC_0001.x3f")
        try (junk + jpeg + junk).write(to: raw)
        try lockFile(raw)
        let before = try lockedFingerprint(raw)
        let m = try T5.model(dir)
        _ = await T5.waitFor { m.showingCameraPreview && !m.protectedURLs.isEmpty }
        m.exportCurrentAsJPEG()
        _ = await T5.waitFor { m.exportingURL == nil && m.allItems.count == 2 }
        let out = try #require(m.allItems.first { $0.url.pathExtension == "jpg" })
        #expect(!FileLock.isLocked(out.url))
        #expect(try lockedFingerprint(raw) == before)
    }
}

@Suite("保护标记：从菜单入口走真实路径", .serialized)
struct ProtectionMenuPathTests {
    @Test("图标视图选 1 张没锁的 HEIC + 1 张锁定的 JPEG，菜单「移动到文件夹…」：只移走没锁的，提示条写明跳过了 1 张（虚拟机回归问题 1）")
    @MainActor
    func moveFromMenu() async throws {
        let (m, dir) = try await protectedModel(["IMG_2035.heic", "IMG_2034.jpg", "aurora.jpg"], locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let dest = try MetaFixtures.copy([])
        var panelCount: Int?
        m.transferFolderChooser = { mode, count in
            #expect(mode == .move)
            panelCount = count
            return dest
        }
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "IMG_2035.heic" }).url, command: false, shift: false)
        m.gridClick(try #require(m.items.first { $0.name == "IMG_2034.jpg" }).url, command: true, shift: false)
        #expect(m.isMultiSelection)
        // 菜单栏「文件」的那一项和右键菜单是同一份清单、同一个动作
        let item = try #require(m.fileMenu(.menuBarFile).first { $0.action == .moveTo })
        #expect(item.enabled)
        m.perform(.moveTo)
        _ = await T5.waitFor { m.toast != nil && !m.batchRunning }
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已移动 \(1) 项到“\(dest.lastPathComponent)”", comment: "移动到文件夹完成；%lld 是数量，%@ 是文件夹名")
                + String(localized: "，\(1) 张受保护的没有移动", comment: "移动提示条后半句（TX-L11）；%lld 是数量") + "。")
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text.hasSuffix("，1 张受保护的没有移动。") == true)
        // 面板标题「移动 1 项到…」：数的是要移动的，不含跳过的
        #expect(panelCount == 1)
        #expect(m.batchReport == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path) == ["IMG_2035.heic"])
        #expect(FileLock.isLocked(dir.appendingPathComponent("IMG_2034.jpg")))
    }

    @Test("移动后 ⌘Z：移回来的那张单独选中，受保护的那张不再选中；这时再移动只有 1 项、没有后半句（虚拟机看到的提示就是这一种）")
    @MainActor
    func moveAgainAfterUndo() async throws {
        let (m, dir) = try await protectedModel(["IMG_2035.heic", "IMG_2034.jpg", "aurora.jpg"], locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let dest = try MetaFixtures.copy([]), dest2 = try MetaFixtures.copy([])
        var panelCounts: [Int] = []
        var next = dest
        m.transferFolderChooser = { _, count in panelCounts.append(count); return next }
        m.setViewMode(.grid)
        let heic = try #require(m.items.first { $0.name == "IMG_2035.heic" }).url
        let jpeg = try #require(m.items.first { $0.name == "IMG_2034.jpg" }).url
        m.gridClick(heic, command: false, shift: false)
        m.gridClick(jpeg, command: true, shift: false)
        m.perform(.moveTo)
        _ = await T5.waitFor { m.toast != nil && !m.batchRunning }
        #expect(m.toast?.text.contains("受保护") == true)
        // 跳过的仍然选中（LK8-01）
        #expect(m.grid.selection == [jpeg])
        // ⌘Z：移回来的全部选中（spec R9-08），选中集合换成只有移回来的那一张
        await m.undoLast()
        _ = await T5.waitFor { m.items.contains { $0.url == heic } }
        #expect(m.grid.selection == [heic])
        next = dest2
        m.perform(.moveTo)
        _ = await T5.waitFor { m.toast?.text.contains(dest2.lastPathComponent) == true && !m.batchRunning }
        #expect(panelCounts == [1, 1])
        #expect(m.toast?.text == String(localized: "已移动 \(1) 项到“\(dest2.lastPathComponent)”", comment: "移动到文件夹完成；%lld 是数量，%@ 是文件夹名"))
    }

    @Test("单项成功时其他提示条的后半句也在：删除（1 项 + 1 张受保护）、标签（1 项 + 1 张受保护）")
    @MainActor
    func singularTails() async throws {
        let (m, dir) = try await protectedModel(["IMG_2035.heic", "IMG_2034.jpg"], locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.perform(.tag(.color(.red)))
        _ = await T5.waitFor { !m.tagWriteBusy && m.toast != nil }
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text.hasSuffix(String(localized: "，\(1) 张受保护的没有改", comment: "标签提示条后半句（TX-G15 至 TX-G17）；%lld 是数量") + "。") == true)
        m.hideToast()
        m.selectAllInGrid()
        m.perform(.trash)
        #expect(m.pendingBatchDelete?.count == 1)
        m.confirmBatchDelete()
        _ = await T5.waitFor { m.toast != nil && !m.batchRunning }
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text.hasSuffix(String(localized: "，\(1) 张受保护的照片没有删除", comment: "批量删除提示条后半句（TX-N15）；%lld 是数量") + "。") == true)
    }
}

@Suite("保护标记：一小批修改（设计师把关后）", .serialized)
struct ProtectionPolishTests {
    @Test("⌫ 对单张受保护的照片：画廊、图标视图都只出黄色小锁警告条，不弹确认框、不删；不再询问时也一样；⌘⌫ 默认不删、没有反应（8.37 KO-03）")
    @MainActor
    func commandDeleteSingle() async throws {
        let (m, dir) = try await protectedModel(locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        let before = try lockedFingerprint(url)
        for confirm in [true, false] {
            m.settings.confirmBeforeDelete = confirm
            for grid in [false, true] {
                m.setViewMode(grid ? .grid : .gallery)
                if grid {
                    m.gridClick(try #require(m.items.first { $0.name == "IMG_2034.jpg" }).url, command: false, shift: false)
                } else {
                    m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
                }
                m.hideToast()
                #expect(!m.handleKey(try T5.key(51, "\u{7F}", .command)))
                #expect(m.toast == nil && m.pendingDelete == nil && m.pendingBatchDelete == nil)
                #expect(m.handleKey(try T5.key(51, "\u{7F}")))
                #expect(m.toast?.text == BrowserModel.protectedPhotoNotDeleted)
                #expect(m.toast?.symbol == "lock" && m.toast?.tone == .warning)
                #expect(m.pendingDelete == nil && m.pendingBatchDelete == nil)
            }
        }
        m.settings.confirmBeforeDelete = true
        try? await Task.sleep(for: .milliseconds(200))
        #expect(m.items.contains { $0.name == "IMG_2034.jpg" })
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try lockedFingerprint(url) == before)
    }

    @Test("多选打标签同时有受保护跳过的和写不进的：TX-G19 后面也接「，N 张受保护的没有改」；含视频时说「项」")
    @MainActor
    func partialFailureWithProtected() async throws {
        for (names, locked, tail) in [
            (["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"], ["IMG_2034.jpg"], "，1 张受保护的没有改"),
            (["aurora.jpg", "river.mp4", "harbor_night.png"], ["river.mp4"], "，1 项受保护的没有改"),
        ] {
            let (m, dir) = try await protectedModel(names, locked: locked)
            defer { unlockAll(dir) }
            // 打开后才锁上的：一览还当它没保护，写的时候失败（模拟「所在位置写不进」）
            let failing = dir.appendingPathComponent("harbor_night.png")
            try lockFile(failing)
            m.setViewMode(.grid)
            m.selectAllInGrid()
            m.toggleTag(.color(.red), source: .menu)
            _ = await T5.waitFor { !m.tagWriteBusy && m.toast != nil }
            let head = String(localized: "\(2) 项里有 \(1) 项所在的位置不能保存标签", comment: "多选打标签有一部分写不进（TX-G19）")
            // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
            #expect(m.toast?.text == head + tail + "。")
            // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
            #expect(m.toast?.text == "2 项里有 1 项所在的位置不能保存标签" + tail + "。")
            #expect(m.toast?.symbol == "exclamationmark.triangle")
            #expect(m.toast?.action == .undo)
            #expect(FinderTags.attribute(dir.appendingPathComponent(locked[0])) == nil)
        }
    }

    @Test("多选删除确认框正文在「恢复，」后固定换行（中英文）；英文含视频时数量单独一行")
    func batchDeleteMessageBreak() throws {
        let zh = "可以在废纸篓里恢复，\n删除后按 ⌘Z 可以一次全部撤销。"
        #expect(String(localized: "可以在废纸篓里恢复，\n删除后按 ⌘Z 可以一次全部撤销。").contains("恢复，\n删除后"))
        // 打包进应用的英文翻译
        let en = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(en.localizedString(forKey: zh, value: nil, table: nil) == "You can restore them from the Trash,\nor press ⌘Z right after to undo all of them.")
    }
}

@Suite("没锁的普通照片：旋转后另存为副本（0.6 改动后回归）", .serialized)
struct RotationCopyRegressionTests {
    @Test("没锁的 JPEG：R 旋转 → 保存菜单「另存为副本」，存出「名字 编辑.jpg」、方向已转好、原图逐字节不变，列表里多一张")
    @MainActor
    func saveCopyOnUnlockedJPEG() async throws {
        let (m, dir) = try await protectedModel(["IMG_2052.jpg", "aurora.jpg"], locked: [])
        let url = dir.appendingPathComponent("IMG_2052.jpg")
        let before = try Data(contentsOf: url)
        m.select(m.items.firstIndex { $0.name == "IMG_2052.jpg" })
        _ = await T5.waitFor { m.displayed != nil && m.displayedItem == m.current }
        let original = try #require(EditWriter.orientedSize(url))
        m.rotate(1)
        #expect(m.showsSaveRotation && !m.currentIsProtectedForWrite)
        #expect(m.currentSupportsLosslessRotation)
        // 菜单里那一项：副本的名字和界面上写的一样
        let copyName = EditNaming.baseName("IMG_2052", attempt: 1) + ".jpg"
        m.rotationMenuOpen = true
        m.saveRotation(toOriginal: false)
        #expect(!m.rotationMenuOpen)
        let copyURL = dir.appendingPathComponent(copyName)
        _ = await T5.waitFor { FileManager.default.fileExists(atPath: copyURL.path) && m.items.contains { $0.name == copyName } }
        #expect(FileManager.default.fileExists(atPath: copyURL.path))
        #expect(m.items.contains { $0.name == copyName })
        let rotated = try #require(EditWriter.orientedSize(copyURL))
        #expect(rotated.width == original.height && rotated.height == original.width)
        #expect(try Data(contentsOf: url) == before)
        #expect(!FileLock.isLocked(copyURL))
    }
}
