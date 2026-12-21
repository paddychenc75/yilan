import Foundation
import Testing
@testable import Yilan

// v0.8 换文件夹（需求 4.4，技术方案 A9）：所有新入口都走 open(_:asFolder:via:)，规则和 ⌘O 一样。
// 同一组断言对每一种入口（⌘O 等、边栏、上一级、上一个 / 下一个、后退 / 前进）各跑一遍；
// 再测不能换、读不了时按入口分开的情况、主线程不碰盘挪走的几处、回到欢迎页（GO-05、GO-45 至 GO-67、SB-87、SB-88、SB-89、SB-155）

private let routes: [OpenRoute] = [.other, .sidebar, .enclosing, .sibling, .history]

private func folders() throws -> (a: URL, b: URL) {
    (try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"]),
     try MetaFixtures.copy(["harbor_night.png", "aurora.jpg", "IMG_2052.jpg"]))
}

/// 打开并等扫描做完
@MainActor
private func open(_ m: BrowserModel, _ url: URL, via: OpenRoute) async {
    m.open(url, asFolder: true, via: via)
    await m.scanTask?.value
}

private func same(_ a: URL?, _ b: URL) -> Bool { a?.standardizedFileURL.path == b.standardizedFileURL.path }

@Suite("换文件夹的规则")
struct FolderSwitchRulesTests {
    @Test("换了文件夹：筛选清空且面板关、“恢复”和“⌘Z 撤销”提示条消失、撤销清空、类型保持、离开时记位置、记进最近打开（GO-45 至 GO-61、SB-87）",
          arguments: routes)
    @MainActor
    func rules(_ via: OpenRoute) async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        m.infoVisible = true
        m.setFilter(.images)
        m.select(1)
        let leaving = try #require(m.current)
        m.filterPanelOpen = true
        m.undoHistory.push(.rating(RatingChange(item: leaving, old: 0, new: 3)))
        m.showToast(symbol: "folder", text: "已移动", detail: "⌘Z 撤销", action: .undo, duration: 60)
        await open(m, b, via: via)
        #expect(same(m.folderURL, b))
        #expect(m.openError == nil)
        // GO-45：筛选面板关
        #expect(!m.filterPanelOpen)
        // GO-59：带“⌘Z 撤销”的提示条立即消失；GO-58：撤销清空
        #expect(m.toast?.action != .undo)
        #expect(!m.canUndo)
        // GO-46：类型保持（新文件夹里有图片）
        #expect(m.filter == .images)
        // GO-49：离开的那个文件夹记下停在哪一张
        #expect(m.folderMemory.record(for: a)?.lastFile == leaving.name)
        // GO-48：没看过的从第一张开始
        #expect(m.currentIndex == 0)
        // GO-57：信息面板不变
        #expect(m.infoVisible)
        // GO-61、SB-87：记进最近打开
        #expect(same(m.recents.folders.first.map { URL(fileURLWithPath: $0.path) }, b))
    }

    @Test("筛选清空（GO-45）；“已清除筛选 · 恢复”提示条消失、不能再恢复（GO-45）；类型没有这一类时回到全部（GO-46）", arguments: routes)
    @MainActor
    func restoreToastAndType(_ via: OpenRoute) async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        m.setFilter(.videos)
        m.setRatingCriterion(.stars(5))
        #expect(m.chosenFilter.isActive)
        m.showToast(symbol: "line.3.horizontal.decrease", text: "已清除筛选", detail: "恢复", action: .restoreFilter, duration: 60)
        await open(m, b, via: via)
        #expect(m.toast?.action != .restoreFilter)
        #expect(!m.chosenFilter.isActive)
        #expect(m.filter == .all)   // b 里没有视频
        #expect(m.items.count == 3)
    }

    @Test("停在那个文件夹上次看的那一张（GO-48）；多选清空、图标视图选中停的那一张（GO-50）", arguments: routes)
    @MainActor
    func rememberedAndGrid(_ via: OpenRoute) async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        await open(m, b, via: .other)
        m.select(2)
        let remembered = try #require(m.current)
        await open(m, a, via: .other)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        #expect(m.grid.selection.count > 1)
        await open(m, b, via: via)
        #expect(m.grid.selection.count == 1)
        #expect(m.selectedItems.first?.url == remembered.url)
    }

    @Test("幻灯片先自动退出再换（GO-52）", arguments: routes)
    @MainActor
    func slideshowStops(_ via: OpenRoute) async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        m.toggleSlideshow()
        #expect(m.slideshow != nil)
        await open(m, b, via: via)
        #expect(m.slideshow == nil)
        #expect(same(m.folderURL, b))
    }

    @Test("能不能写在后台扫描时算好（不在主线程碰盘）：只读的文件夹打开后不能评星", arguments: [OpenRoute.other, .sidebar])
    @MainActor
    func writableFromScan(_ via: OpenRoute) async throws {
        let (a, b) = try folders()
        chmod(b.path, 0o555)
        defer { chmod(b.path, 0o755) }
        let m = try T5.model(a)
        #expect(m.folderWritable)
        await open(m, b, via: via)
        #expect(same(m.folderURL, b))
        #expect(!m.folderWritable)
        let result = try FolderScanner.open(b)
        #expect(result.writable == false)
        #expect(try FolderScanner.open(a).writable == true)
    }

    @Test("批量操作进行中：0.7 的打开方式和所有新入口都不换，没有提示（GO-62 的前提、GO-67）", arguments: routes)
    @MainActor
    func batchRunningBlocks(_ via: OpenRoute) async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        m.batchProgress = BatchProgress(kind: .move, total: 3)
        m.open(b, asFolder: true, via: via)
        await m.scanTask?.value
        #expect(same(m.folderURL, a))
        #expect(m.openError == nil)
        m.batchProgress = nil
    }

    @Test("从边栏点没有权限的文件夹：不换右边、不出“无法打开”（SB-88）；别的入口照 0.7 出“无法打开”（GO-35）")
    @MainActor
    func deniedBySidebar() async throws {
        let (a, _) = try folders()
        let locked = try MetaFixtures.copy(["aurora.jpg"])
        chmod(locked.path, 0o000)
        defer { chmod(locked.path, 0o755) }
        let m = try T5.model(a)
        await open(m, locked, via: .sidebar)
        #expect(same(m.folderURL, a))
        #expect(m.openError == nil)
        #expect(m.items.count == 4)
        for via in [OpenRoute.other, .enclosing, .sibling, .history] {
            await open(m, locked, via: via)
            #expect(m.openError != nil, "\(via)")
        }
        // 从边栏点一个能打开的：清掉之前的“无法打开”
        let (_, b) = try folders()
        await open(m, b, via: .sidebar)
        #expect(m.openError == nil && same(m.folderURL, b))
    }

    @Test("从边栏点不存在的文件夹：不是没有权限、连不上，照 0.7 出“无法打开”")
    @MainActor
    func missingBySidebar() async throws {
        let (a, _) = try folders()
        let m = try T5.model(a)
        await open(m, a.appendingPathComponent("没有"), via: .sidebar)
        #expect(m.openError != nil)
    }

    @Test("回到欢迎页（SB-155）：列表清空、没有当前文件夹、撤销清空、提示条收起；离开前记位置")
    @MainActor
    func closeFolder() async throws {
        let (a, _) = try folders()
        let m = try T5.model(a)
        m.select(2)
        let leaving = try #require(m.current)
        m.undoHistory.push(.rating(RatingChange(item: leaving, old: 0, new: 3)))
        m.showToast(symbol: "folder", text: "已移动", detail: "⌘Z 撤销", action: .undo, duration: 60)
        m.closeFolder()
        #expect(!m.hasOpenedFolder)
        #expect(m.folderURL == nil)
        #expect(m.items.isEmpty && m.allItems.isEmpty && m.current == nil)
        #expect(!m.canUndo)
        #expect(m.toast == nil)
        #expect(m.folderMemory.record(for: a)?.lastFile == leaving.name)
        // 再打开照常
        await open(m, a, via: .other)
        #expect(m.hasOpenedFolder && m.items.count == 4)
    }

    /// RV-01 挡住打开别的文件夹的几种情况（编辑另测）
    enum Blocker: String, CaseIterable, CustomTestStringConvertible {
        case deleteConfirm, newFolderDialog, favoriteConfirm, deleting, pairCheck
        var testDescription: String { rawValue }
    }

    @Test("RV-01：确认框、新建文件夹对话框、常用文件夹确认框开着，或删除 / 撤销 / 保存进行中：⌘O 那一路（访达、程序坞、拖进窗口、最近使用）不打开，框和撤销记录留在原来的文件夹；“打开…”“打开最近使用”灰",
          arguments: Blocker.allCases)
    @MainActor
    func outsideOpenBlocked(_ blocker: Blocker) async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        let item = try #require(m.current)
        m.undoHistory.push(.rating(RatingChange(item: item, old: 0, new: 3)))
        #expect(m.canOpenFromOutside && !m.menuViewChangeBlocked)
        var reply: FavoriteConfirmReply?
        switch blocker {
        case .deleteConfirm: m.pendingDelete = item
        case .newFolderDialog: m.openFolderDialog(.plain, parent: a)
        case .favoriteConfirm:
            let r = FavoriteConfirmReply()
            reply = r
            m.pendingFavoriteTransfer = FavoriteTransferRequest(mode: .copy, folder: FavoriteFolder(url: b), destination: b, isNew: false,
                                                                plan: OpPlan(), selectedCount: 1, reply: r)
        case .deleting: m.trashBusy = true
        case .pairCheck: m.pairCheckTask = Task { @Sendable in (Set<PairKey>(), Set<PairKey>()) }
        }
        #expect(!m.canOpenFromOutside)
        // 只有确认框、对话框挡“显示”“前往”里换当前项的菜单项（RV-02）；删除进行中那一会儿由按键自己挡
        if blocker == .deleteConfirm || blocker == .newFolderDialog || blocker == .favoriteConfirm { #expect(m.menuViewChangeBlocked) }
        m.hideToast()
        m.open(b)
        await m.scanTask?.value
        #expect(same(m.folderURL, a))
        #expect(m.undoHistory.last != nil, "撤销记录留在原来的文件夹上，没被清掉")
        #expect(m.toast == nil && m.openError == nil)
        switch blocker {
        case .deleteConfirm: #expect(m.pendingDelete == item)
        case .newFolderDialog: #expect(m.folderDialog != nil && same(m.folderDialog?.parent, a))
        case .favoriteConfirm: #expect(m.pendingFavoriteTransfer != nil)
        case .deleting, .pairCheck: break
        }
        // 收起之后照常能打开
        m.pendingDelete = nil
        m.folderDialog = nil
        if m.pendingFavoriteTransfer != nil { m.answerFavoriteConfirm(false) }
        _ = reply
        m.trashBusy = false
        m.pairCheckTask = nil
        #expect(m.canOpenFromOutside && !m.menuViewChangeBlocked)
        await open(m, b, via: .other)
        #expect(same(m.folderURL, b))
    }

    @Test("RV-01：编辑中从访达、程序坞交来的文件夹不打开，出“未保存的编辑”警告条（GO-T12）；编辑留在原来那一张")
    @MainActor
    func outsideOpenWhileEditing() async throws {
        let (a, b) = try folders()
        let m = try T5.model(a)
        for _ in 0..<500 where !(m.canEditCurrent && m.displayed != nil) { try await Task.sleep(for: .milliseconds(10)) }
        m.enterEdit()
        try #require(m.edit != nil)
        defer { m.cancelEdit() }
        let editing = m.edit?.item
        #expect(!m.canOpenFromOutside)
        m.open(b)
        await m.scanTask?.value
        #expect(same(m.folderURL, a))
        #expect(m.edit != nil && m.edit?.item == editing)
        #expect(m.toast?.text == String(localized: "还有没保存的编辑，先完成或取消编辑", comment: "GO-T12：编辑中换文件夹"))
    }

    @Test("RV-02：批量操作进行中，“显示”“前往”里换当前项、改视图的项也灰（同排序方式，MN-33）")
    @MainActor
    func viewMenuBlockedWhileBatch() throws {
        let (a, _) = try folders()
        let m = try T5.model(a)
        #expect(!m.menuViewChangeBlocked)
        m.batchProgress = BatchProgress(kind: .move, total: 3)
        #expect(m.menuViewChangeBlocked && !m.canOpenFromOutside)
        m.batchProgress = nil
        #expect(!m.menuViewChangeBlocked)
    }
}
