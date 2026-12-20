import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 FT33 返回上一级的“‹”、两指右滑、鼠标后退侧键（spec GO-93 至 GO-110，画板 564）

private func name(_ url: URL?) -> String? { url?.standardizedFileURL.lastPathComponent }

@Suite("返回上一级：两指右滑、后退侧键的判定（GO-102 至 GO-108）")
struct EnclosingGestureTests {
    private let ok = EnclosingGesture.State(isGrid: true, canGoEnclosing: true)

    @Test("只在图标视图、能回上一级、没有筛选面板 / 速查表 / 更新说明时算数（GO-106、GO-108、GO-109）")
    func accepts() {
        #expect(EnclosingGesture.accepts(ok))
        var s = ok
        s.isGrid = false
        #expect(!EnclosingGesture.accepts(s), "画廊视图")
        s = ok
        s.canGoEnclosing = false
        #expect(!EnclosingGesture.accepts(s), "盘的根、批量操作、确认框")
        s = ok
        s.filterPanelOpen = true
        #expect(!EnclosingGesture.accepts(s))
        s = ok
        s.cheatSheetOpen = true
        #expect(!EnclosingGesture.accepts(s))
        s = ok
        s.updateSheetOpen = true
        #expect(!EnclosingGesture.accepts(s))
    }

    @Test("后退侧键是按键编号 3；左键、右键、中键、前进侧键都不是（GO-105）")
    func backButton() {
        #expect(EnclosingGesture.isBackButton(3))
        for n in [0, 1, 2, 4, 5] { #expect(!EnclosingGesture.isBackButton(n), "\(n)") }
    }

    @Test("明显往右才算：开头合计 6 点里往右至少是上下的 2 倍（GO-103）")
    func swipeStart() {
        var s = EnclosingGesture.SwipeStart()
        // 手势开头量太小：再等
        #expect(s.feed(began: true, changed: false, momentum: false, deltaX: 2, deltaY: 0) == .undecided)
        #expect(s.feed(began: false, changed: true, momentum: false, deltaX: 2, deltaY: 1) == .undecided)
        // 合计 (8, 1)：往右
        #expect(s.feed(began: false, changed: true, momentum: false, deltaX: 4, deltaY: 0) == .swipeBack)
        // 已经有结论：这次手势剩下的事件不再判
        #expect(s.feed(began: false, changed: true, momentum: false, deltaX: 20, deltaY: 0) == .scroll)

        // 一开头是上下滑：这一整次都只当滚动，中途拐成横向也不算
        #expect(s.feed(began: true, changed: false, momentum: false, deltaX: 0, deltaY: 8) == .scroll)
        #expect(s.feed(began: false, changed: true, momentum: false, deltaX: 30, deltaY: 0) == .scroll)

        // 往左滑不算
        #expect(s.feed(began: true, changed: false, momentum: false, deltaX: -8, deltaY: 0) == .scroll)
        // 斜着（往右 10、往下 6，不到 2 倍）不算；刚好 2 倍算
        #expect(s.feed(began: true, changed: false, momentum: false, deltaX: 10, deltaY: 6) == .scroll)
        #expect(s.feed(began: true, changed: false, momentum: false, deltaX: 10, deltaY: -5) == .swipeBack)
        // 惯性阶段、鼠标滚轮（没有手势阶段）一律不算
        #expect(s.feed(began: true, changed: false, momentum: true, deltaX: 20, deltaY: 0) == .scroll)
        var wheel = EnclosingGesture.SwipeStart()
        #expect(wheel.feed(began: false, changed: false, momentum: false, deltaX: 20, deltaY: 0) == .scroll)
        #expect(wheel.feed(began: false, changed: true, momentum: false, deltaX: 20, deltaY: 0) == .scroll)
    }

    @Test("轻扫跟踪：系统判成滑完了（ended）才回，判成没滑完（cancelled）不回；一次跟踪只回一次（GO-102、GO-103）")
    func commits() {
        #expect(EnclosingGesture.commits(phase: .ended, alreadyDone: false))
        #expect(!EnclosingGesture.commits(phase: .ended, alreadyDone: true))
        #expect(!EnclosingGesture.commits(phase: .cancelled, alreadyDone: false))
        #expect(!EnclosingGesture.commits(phase: .changed, alreadyDone: false))
        #expect(!EnclosingGesture.commits(phase: [], alreadyDone: false))
    }

    @Test("三指轻扫：deltaX 为正是后退（GO-104）")
    func threeFinger() {
        #expect(EnclosingGesture.isBackSwipe(deltaX: 1, deltaY: 0))
        #expect(!EnclosingGesture.isBackSwipe(deltaX: -1, deltaY: 0))
        #expect(!EnclosingGesture.isBackSwipe(deltaX: 0, deltaY: 1))
    }
}

@Suite("返回上一级：标题栏里的位置和窄窗排法（GO-100、GO-101）")
struct EnclosingButtonLayoutTests {
    private func widths(viewSwitch: CGFloat, titleGap: CGFloat, sidebar: CGFloat = 0) -> TopBarWidths {
        var w = TopBarWidths(segFull: 263, segSlim: 152, filterFull: 84, filterCount: 84, filterIcon: 36,
                             zoomFull: 90, zoomPercent: 68, counter: 60, tools: 160, toolsCompact: 80,
                             viewSwitch: viewSwitch, identity: 120 + TopBarTier.enclosingSlot)
        w.titleGap = titleGap
        w.barMinX = sidebar
        return w
    }

    @Test("按钮 30 宽、和文件夹名按钮空 2，占 32（画板 564）")
    func sizes() {
        #expect(EnclosingFolderButton.width == 30 && EnclosingFolderButton.spacing == 2)
        #expect(TopBarTier.enclosingSlot == EnclosingFolderButton.slot)
        #expect(ToolButtonLabel.height == 32 && ToolButtonLabel.radius == 9 && ToolButtonLabel.symbolSize == 16)
        #expect(ToolButton.disabledOpacity == 0.32)
    }

    @Test("位置表（从窗口左边量）：“‹”在原来文件夹名按钮的地方，文件夹名按钮往右让 32（GO-100）")
    func positions() {
        // (视图切换宽, 间距, 边栏, “‹”左边, 文件夹名按钮左边)
        let cases: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (68, 12, 232, 240, 272),   // 1280 × 800、边栏停靠
            (68, 12, 0, 212, 244),     // 900 宽以上、不停靠
            (34, 12, 0, 178, 210),     // 700–900 宽，视图切换合成一个按钮
            (34, 6, 0, 172, 204),      // 不到 700 宽
        ]
        for (vs, gap, sidebar, back, folder) in cases {
            let w = widths(viewSwitch: vs, titleGap: gap, sidebar: sidebar)
            #expect(TopBarTier.titleLeft(w) + w.barMinX == back, "\(vs) \(gap) \(sidebar)")
            #expect(TopBarTier.folderButtonLeft(w, hasEnclosing: true) + w.barMinX == folder)
            #expect(back + EnclosingFolderButton.width + EnclosingFolderButton.spacing == folder)
        }
        // 欢迎页没有“‹”：文件夹名按钮的位置照旧（实际欢迎页也没有文件夹名按钮）
        let w = widths(viewSwitch: 68, titleGap: 12)
        #expect(TopBarTier.folderButtonLeft(w, hasEnclosing: false) == TopBarTier.titleLeft(w))
    }

    @Test("文件夹名按钮能用的最大宽：每种情况都比没有“‹”时少 32（GO-101）")
    func folderButtonMax() {
        for (window, sidebar) in [(CGFloat(1280), CGFloat(232)), (1280, 0), (880, 0), (640, 0)] {
            let w = widths(viewSwitch: window < 900 ? 34 : 68, titleGap: TopBarTier.titleGap(windowWidth: window), sidebar: sidebar)
            let layer = window - sidebar
            let tier = TopBarTier.choose(width: layer, widths: w, hasZoom: false)
            for (empty, onlySub) in [(false, false), (true, false), (false, true)] {
                let with = TopBarTier.folderButtonMax(width: layer, widths: w, tier: tier, hasEnclosing: true,
                                                      emptyFolder: empty, onlySubfolders: onlySub)
                let without = TopBarTier.folderButtonMax(width: layer, widths: w, tier: tier, hasEnclosing: false,
                                                         emptyFolder: empty, onlySubfolders: onlySub)
                if without >= 32 { #expect(without - with == 32, "\(window) \(empty) \(onlySub)") }
            }
            // 中间一组靠左那几档：文件夹名按钮就是标题宽减去“‹”
            if tier.leftAligned {
                #expect(TopBarTier.folderButtonMax(width: layer, widths: w, tier: tier, hasEnclosing: true,
                                                   emptyFolder: false, onlySubfolders: false) == w.identity - 32)
            }
        }
    }

    @Test("把“‹”算进标题以后，从 1400 到 640 每个宽度选出来的那一档都放得下，中间一组不压到“‹”和文件夹名按钮（GO-101）")
    func noOverlap() {
        for window in stride(from: CGFloat(1400), through: 640, by: -1) {
            let w = widths(viewSwitch: window < 900 ? 34 : 68, titleGap: TopBarTier.titleGap(windowWidth: window))
            let t = TopBarTier.choose(width: window, widths: w, hasZoom: true)
            let last = TopBarTier.steps[TopBarTier.steps.count - 1].forced(windowWidth: window)
            if t != last { #expect(t.fits(width: window, widths: w, hasZoom: true), "宽 \(window)") }
            // 中间一组的左边不在“‹”+ 文件夹名按钮的右边之前
            let center = t.centerWidth(w)
            let centerLeft = t.leftAligned ? TopBarTier.leftEdge(w) : TopBarTier.centerX(width: window, widths: w) - center / 2
            let titleRight = TopBarTier.titleLeft(w) + TopBarTier.enclosingSlot
                + min(TopBarTier.folderButtonMax(width: window, widths: w, tier: t, hasEnclosing: true, emptyFolder: false, onlySubfolders: false),
                      w.identity - TopBarTier.enclosingSlot)
            if t != last { #expect(titleRight + TopBarTier.gap <= centerLeft + 0.5, "宽 \(window)") }
        }
    }

    @Test("640 宽英文图标视图（实测宽度）：多了“‹”仍有一档放得下")
    func narrowEnglish() {
        var w = TopBarWidths(segFull: 243.5, segSlim: 45, filterFull: 69.5, filterCount: 69.5, filterIcon: 34,
                             zoomFull: 83.5, zoomPercent: 83.5, counter: 59, tools: 171, toolsCompact: 95,
                             viewSwitch: 34, counterShort: 32, identity: 54 + TopBarTier.enclosingSlot)
        w.titleGap = TopBarTier.titleGap(windowWidth: 640)
        let t = TopBarTier.choose(width: 640, widths: w, hasZoom: false)
        #expect(t.compactTools)
        #expect(t.fits(width: 640, widths: w, hasZoom: false))
        // 文件夹名按钮 204 起；类型菜单最早在它后面 14（272），居中放得下时在窗口中线上
        #expect(TopBarTier.folderButtonLeft(w, hasEnclosing: true) == CGFloat(204))
        #expect(TopBarTier.leftEdge(w) == CGFloat(272))
        let centerLeft = t.leftAligned ? TopBarTier.leftEdge(w) : TopBarTier.centerX(width: 640, widths: w) - t.centerWidth(w) / 2
        #expect(centerLeft >= CGFloat(272))
    }
}

@Suite("返回上一级的“‹”：显示、变灰、提示、点了等于 ⌘↑（GO-93 至 GO-97、GO-102、GO-105、GO-109）", .serialized)
@MainActor
struct EnclosingButtonModelTests {
    private let photos = ["aurora.jpg", "IMG_2034.jpg"]

    @Test("欢迎页没有“‹”；打开了文件夹就有（图标视图、画廊视图）；盘的根上有但灰（GO-93、GO-96）")
    func shown() throws {
        let welcome = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(!welcome.showsEnclosingButton && !welcome.canGoEnclosing)
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        #expect(m.isGrid && m.showsEnclosingButton && m.canGoEnclosing)
        m.setViewMode(.gallery, remember: false)
        #expect(!m.isGrid && m.showsEnclosingButton && m.canGoEnclosing)
        // 批量操作进行中、主窗口不在最前：灰（和“前往 › 上一级文件夹”一样）
        m.batchProgress = BatchProgress(kind: .move, total: 3)
        #expect(m.showsEnclosingButton && !m.canGoEnclosing)
        m.batchProgress = nil
        m.mainWindowIsKey = false
        #expect(!m.canGoEnclosing)
        m.mainWindowIsKey = true
        // 盘的根：有“‹”，灰
        let root = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        root.apply(FolderScanner.Result(folder: URL(fileURLWithPath: "/Volumes/T7 Shield", isDirectory: true), items: [],
                                        initialIndex: nil, sidecars: .empty, writable: false))
        #expect(root.showsEnclosingButton && !root.canGoEnclosing)
        #expect(!root.goEnclosingByGesture())
    }

    @Test("编辑时没有“‹”（GO-93）")
    func hiddenWhileEditing() async throws {
        let folder = try GridFolderFixture.make(subfolders: [], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder, grid: false)
        for _ in 0..<500 where !(m.canEditCurrent && m.displayed != nil) { try await Task.sleep(for: .milliseconds(10)) }
        m.enterEdit()
        try #require(m.edit != nil)
        defer { m.cancelEdit() }
        #expect(!m.showsEnclosingButton)
    }

    @Test("悬停提示：上一级文件夹（⌘↑）；改了键跟着变，删掉键只写名字（GO-97、KC-165）")
    func help() throws {
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let standard = EnclosingFolderButton.help(keymap: .standard, layout: layout)
        #expect(standard == Shortcuts.help(String(localized: "上一级文件夹", comment: "“前往”菜单（GO-T01）"), .folderEnclosing,
                                           keymap: .standard, layout: layout))
        #expect(standard.hasPrefix(EnclosingFolderButton.title) && standard.contains("⌘↑"))
        var changed = Keymap()
        changed.overrides[.folderEnclosing] = [.code(32, [.option, .command])]   // ⌥⌘U
        let custom = EnclosingFolderButton.help(keymap: changed, layout: layout)
        #expect(custom.contains("⌥⌘U") && !custom.contains("⌘↑"))
        var none = Keymap()
        none.overrides[.folderEnclosing] = []
        #expect(EnclosingFolderButton.help(keymap: none, layout: layout) == EnclosingFolderButton.title)
    }

    @Test("点“‹”（goEnclosingFolder）和按 ⌘↑ 结果一样：回到上一级、留在图标视图、选中刚才的格子（GO-95、GF-45）")
    func clickEqualsCommandUp() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备", "02 仪式"], photos: photos, name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        var results: [[String?]] = []
        for useKey in [false, true] {
            let m = try GridFolderFixture.model(folder)
            m.enterFolder(m.subfolders[1])
            await m.scanTask?.value
            #expect(name(m.folderURL) == "02 仪式")
            if useKey {
                #expect(m.handleKey(try GridFolderFixture.key(KeyCode.up, .command)))
            } else {
                // 标题栏“‹”的动作
                m.goEnclosingFolder()
            }
            await m.scanTask?.value
            #expect(m.isGrid)
            #expect(m.grid.selection == [m.subfolders[1].url] && m.grid.focus == m.subfolders[1].url)
            results.append([name(m.folderURL), "\(m.viewMode)", m.grid.selection.first.flatMap { name($0) }])
        }
        #expect(results[0] == results[1])
        #expect(results[0][0] == "婚礼")
    }

    @Test("两指右滑、后退侧键（goEnclosingByGesture）：图标视图里回到上一级并选中格子；画廊视图、筛选面板开着、速查表开着时不做事（GO-102、GO-105、GO-106、GO-108）")
    func gesture() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备", "02 仪式"], photos: photos, name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.enterFolder(m.subfolders[1])
        await m.scanTask?.value
        // 画廊视图：不管
        m.setViewMode(.gallery, remember: false)
        #expect(!m.goEnclosingByGesture())
        #expect(name(m.folderURL) == "02 仪式")
        m.setViewMode(.grid, remember: false)
        // 筛选面板开着、速查表开着：不做事
        m.filterPanelOpen = true
        #expect(!m.goEnclosingByGesture())
        m.filterPanelOpen = false
        m.cheatSheetOpen = true
        #expect(!m.goEnclosingByGesture())
        m.cheatSheetOpen = false
        // 批量操作进行中：没有反应，不出提示条（GO-109）
        m.batchProgress = BatchProgress(kind: .move, total: 2)
        #expect(!m.goEnclosingByGesture())
        #expect(m.toast == nil)
        m.batchProgress = nil
        #expect(name(m.folderURL) == "02 仪式")
        // 图标视图：回到上一级、选中刚才的格子
        #expect(m.goEnclosingByGesture())
        await m.scanTask?.value
        #expect(name(m.folderURL) == "婚礼" && m.isGrid)
        #expect(m.grid.selection == [m.subfolders[1].url])
    }
}
