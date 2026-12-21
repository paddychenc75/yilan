import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 FT33 返回上一级的“‹”、两指右滑、鼠标后退侧键（spec GO-93 至 GO-110，画板 564）
// 2026-12-21 改（spec 8.34 GO-107 至 GO-113）：画廊视图里“‹”和后退侧键先回图标视图，图标视图里才回上一级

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

    @Test("后退侧键做的事：图标视图里回上一级，画廊视图里切到图标视图；筛选面板、速查表、更新说明开着，幻灯片、不能切时不做事（GO-105、GO-108、8.34 GO-112、GO-113）")
    func backButtonAction() {
        #expect(EnclosingGesture.backButtonAction(ok) == .enclosingFolder)
        var s = ok
        s.canGoEnclosing = false
        #expect(EnclosingGesture.backButtonAction(s) == nil, "图标视图里盘的根、批量操作")
        s.canSwitchToGrid = true
        #expect(EnclosingGesture.backButtonAction(s) == nil, "图标视图里不看能不能切视图")
        // 画廊视图：看能不能切到图标视图，不看能不能回上一级（盘的根上也能切）
        let gallery = EnclosingGesture.State(isGrid: false, canGoEnclosing: false, canSwitchToGrid: true)
        #expect(EnclosingGesture.backButtonAction(gallery) == .iconView)
        s = gallery
        s.canSwitchToGrid = false
        s.canGoEnclosing = true
        #expect(EnclosingGesture.backButtonAction(s) == nil, "批量操作、确认框、编辑中")
        s = gallery
        s.slideshow = true
        #expect(EnclosingGesture.backButtonAction(s) == nil, "幻灯片")
        for open in [\EnclosingGesture.State.filterPanelOpen, \.cheatSheetOpen, \.updateSheetOpen] {
            for base in [ok, gallery] {
                var t = base
                t[keyPath: open] = true
                #expect(EnclosingGesture.backButtonAction(t) == nil)
            }
        }
        // 两指右滑不变：画廊视图里照旧不回上一级（翻照片）
        #expect(!EnclosingGesture.accepts(gallery))
        var both = gallery
        both.canGoEnclosing = true
        #expect(!EnclosingGesture.accepts(both))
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
        #expect(m.isGrid && m.showsEnclosingButton && m.canGoEnclosing && m.enclosingButtonEnabled)
        m.setViewMode(.gallery, remember: false)
        #expect(!m.isGrid && m.showsEnclosingButton && m.canGoEnclosing && m.enclosingButtonEnabled)
        // 批量操作进行中、主窗口不在最前：灰（和“前往 › 上一级文件夹”、“切换视图”一样，GO-96、8.34 GO-109）
        for grid in [true, false] {
            m.setViewMode(grid ? .grid : .gallery, remember: false)
            m.batchProgress = BatchProgress(kind: .move, total: 3)
            #expect(m.showsEnclosingButton && !m.canGoEnclosing && !m.enclosingButtonEnabled)
            m.batchProgress = nil
            m.mainWindowIsKey = false
            #expect(!m.canGoEnclosing && !m.enclosingButtonEnabled)
            m.mainWindowIsKey = true
            #expect(m.enclosingButtonEnabled)
        }
        // 盘的根：有“‹”，灰
        let root = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        root.apply(FolderScanner.Result(folder: URL(fileURLWithPath: "/Volumes/T7 Shield", isDirectory: true), items: [],
                                        initialIndex: nil, sidecars: .empty, writable: false))
        #expect(root.showsEnclosingButton && !root.canGoEnclosing)
        #expect(!root.goEnclosingByGesture())
        root.setViewMode(.grid, remember: false)
        #expect(root.isGrid && !root.enclosingButtonEnabled, "图标视图里盘的根上灰（GO-96）")
        #expect(!root.pressBackMouseButton())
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

    @Test("画廊视图里悬停提示、读屏是“图标视图”，和视图切换那一段同一个写法；改了键跟着变，删掉键只写名字（8.34 GO-110、KC-165）")
    func helpInGallery() throws {
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let standard = EnclosingFolderButton.help(iconView: true, keymap: .standard, layout: layout)
        #expect(standard == Shortcuts.help(String(localized: "图标视图"), .viewToggleMode, keymap: .standard, layout: layout))
        #expect(standard.hasPrefix(EnclosingFolderButton.iconViewTitle) && standard.contains("G") && !standard.contains("⌘↑"))
        #expect(EnclosingFolderButton.title(iconView: true) == String(localized: "图标视图"))
        #expect(EnclosingFolderButton.title(iconView: false) == EnclosingFolderButton.title)
        // 图标视图里照旧“上一级文件夹（⌘↑）”（GO-97）
        #expect(EnclosingFolderButton.help(iconView: false, keymap: .standard, layout: layout)
            == EnclosingFolderButton.help(keymap: .standard, layout: layout))
        var changed = Keymap()
        changed.overrides[.viewToggleMode] = [.char("i", 34)]   // I
        let custom = EnclosingFolderButton.help(iconView: true, keymap: changed, layout: layout)
        #expect(custom == Shortcuts.help(EnclosingFolderButton.iconViewTitle, .viewToggleMode, keymap: changed, layout: layout))
        #expect(custom.contains("I") && custom != standard)
        var none = Keymap()
        none.overrides[.viewToggleMode] = []
        #expect(EnclosingFolderButton.help(iconView: true, keymap: none, layout: layout) == EnclosingFolderButton.iconViewTitle)
        // 模型给按钮的：画廊视图里是“图标视图”那一套，图标视图里是“上一级文件夹”那一套
        let folder = try GridFolderFixture.make(subfolders: [], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        #expect(!m.enclosingButtonShowsIconView)
        m.setViewMode(.gallery, remember: false)
        #expect(m.enclosingButtonShowsIconView)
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
                // 标题栏“‹”的动作（图标视图里）
                m.pressEnclosingButton()
            }
            await m.scanTask?.value
            #expect(m.isGrid)
            #expect(m.grid.selection == [m.subfolders[1].url] && m.grid.focus == m.subfolders[1].url)
            results.append([name(m.folderURL), "\(m.viewMode)", m.grid.selection.first.flatMap { name($0) }])
        }
        #expect(results[0] == results[1])
        #expect(results[0][0] == "婚礼")
    }

    @Test("两指右滑（goEnclosingByGesture）：图标视图里回到上一级并选中格子；画廊视图、筛选面板开着、速查表开着时不做事（GO-102、GO-106、GO-108、8.34 GO-112）")
    func gesture() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备", "02 仪式"], photos: photos, name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.enterFolder(m.subfolders[1])
        await m.scanTask?.value
        // 画廊视图：两指右滑不管（照旧翻照片，8.34 GO-112）
        m.setViewMode(.gallery, remember: false)
        #expect(!m.goEnclosingByGesture())
        #expect(name(m.folderURL) == "02 仪式" && !m.isGrid)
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

@Suite("画廊视图里“‹”、后退侧键先回图标视图（spec 8.34 GO-107 至 GO-113）", .serialized)
@MainActor
struct EnclosingButtonGalleryTests {
    private let photos = ["aurora.jpg", "IMG_2034.jpg"]

    @Test("画廊视图里点“‹”：同一个文件夹的图标视图，刚才那一张被选中、是焦点、滚到看得见；不进后退记录（GO-107）")
    func galleryToIconView() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备"], photos: photos, name: "桌面")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let second = m.items[1].url
        m.openFromGrid(second)
        #expect(!m.isGrid && m.current?.url == second)
        let history = m.folderHistory
        let before = m.folderURL
        #expect(m.enclosingButtonEnabled)
        m.pressEnclosingButton()
        await m.scanTask?.value
        #expect(m.isGrid)
        #expect(m.folderURL == before && name(m.folderURL) == "桌面")
        #expect(m.grid.selection == [second] && m.grid.focus == second)
        #expect(m.gridScrollRequest?.url == second)
        #expect(m.folderHistory == history)
    }

    @Test("“‹”和按“切换视图”的键结果一样（GO-107）")
    func sameAsViewToggle() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备"], photos: photos, name: "桌面")
        defer { GridFolderFixture.cleanup(folder) }
        var results: [[String?]] = []
        for useKey in [false, true] {
            let settings = T5.settings()
            let m = try GridFolderFixture.model(folder, settings: settings, grid: false)
            if m.isGrid { m.setViewMode(.gallery, remember: false) }
            try #require(!m.isGrid)
            m.next()
            let shown = m.current?.url
            if useKey { m.toggleViewMode() } else { m.pressEnclosingButton() }
            await m.scanTask?.value
            #expect(m.isGrid && m.grid.selection == Set([shown].compactMap { $0 }))
            results.append([name(m.folderURL), "\(m.viewMode)", name(m.grid.focus), "\(settings.lastViewMode)"])
        }
        #expect(results[0] == results[1])
    }

    @Test("空文件夹的画廊视图里点“‹”也是切到图标视图，不换文件夹（GO-107）")
    func emptyFolder() async throws {
        let folder = try GridFolderFixture.make(subfolders: [], photos: [], name: "空")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder, grid: false)
        if m.isGrid { m.setViewMode(.gallery, remember: false) }
        try #require(!m.isGrid)
        #expect(m.showsEnclosingButton && m.enclosingButtonEnabled)
        m.pressEnclosingButton()
        await m.scanTask?.value
        #expect(m.isGrid && name(m.folderURL) == "空")
    }

    @Test("婚礼 › 02 仪式 › 点一张进画廊：“‹”一次回 02 仪式的图标视图，再一次回婚礼，02 仪式格子被选中（GO-108）")
    func twoSteps() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备", "02 仪式"], photos: photos, name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let ceremony = m.subfolders[1].url
        m.enterFolder(m.subfolders[1])
        await m.scanTask?.value
        let photo = try #require(m.items.first?.url)
        m.openFromGrid(photo)
        #expect(!m.isGrid && name(m.folderURL) == "02 仪式")
        m.pressEnclosingButton()
        await m.scanTask?.value
        #expect(m.isGrid && name(m.folderURL) == "02 仪式" && m.grid.selection == [photo])
        m.pressEnclosingButton()
        await m.scanTask?.value
        #expect(m.isGrid && name(m.folderURL) == "婚礼")
        #expect(m.grid.selection == [ceremony] && m.grid.focus == ceremony)
    }

    @Test("盘的根上看照片：“‹”能点，点了回图标视图；图标视图里照旧灰（GO-109）")
    func volumeRoot() throws {
        let folder = try GridFolderFixture.make(subfolders: [], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let scanned = try FolderScanner.open(folder)
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.apply(FolderScanner.Result(folder: URL(fileURLWithPath: "/Volumes/T7 Shield", isDirectory: true), items: scanned.items,
                                     initialIndex: 0, sidecars: .empty, writable: false))
        if m.isGrid { m.setViewMode(.gallery, remember: false) }
        try #require(!m.isGrid)
        #expect(!m.canGoEnclosing && m.enclosingButtonEnabled)
        m.pressEnclosingButton()
        #expect(m.isGrid && name(m.folderURL) == "T7 Shield")
        #expect(!m.enclosingButtonEnabled)
        // 图标视图里点了没反应
        m.pressEnclosingButton()
        #expect(m.isGrid && name(m.folderURL) == "T7 Shield" && m.toast == nil)
    }

    @Test("画廊视图里不能切视图的时候“‹”灰、点了没反应：批量操作、确认框、主窗口不在最前、编辑中（GO-109、GO-113）")
    func disabledInGallery() async throws {
        let folder = try GridFolderFixture.make(subfolders: [], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder, grid: false)
        if m.isGrid { m.setViewMode(.gallery, remember: false) }
        try #require(!m.isGrid)
        m.batchProgress = BatchProgress(kind: .move, total: 2)
        #expect(!m.enclosingButtonEnabled)
        m.pressEnclosingButton()
        #expect(!m.pressBackMouseButton())
        #expect(!m.isGrid && m.toast == nil)
        m.batchProgress = nil
        m.mainWindowIsKey = false
        #expect(!m.enclosingButtonEnabled)
        m.pressEnclosingButton()
        #expect(!m.isGrid)
        m.mainWindowIsKey = true
        // 编辑中：没有“‹”，后退侧键不做事
        for _ in 0..<500 where !(m.canEditCurrent && m.displayed != nil) { try await Task.sleep(for: .milliseconds(10)) }
        m.enterEdit()
        try #require(m.edit != nil)
        #expect(!m.showsEnclosingButton && !m.pressBackMouseButton() && !m.isGrid)
        m.cancelEdit()
        #expect(m.enclosingButtonEnabled)
    }

    @Test("后退侧键跟“‹”一样：画廊视图里切到图标视图，图标视图里回上一级；筛选面板、速查表开着不做事（GO-112、GO-105、GO-108）")
    func backMouseButton() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备", "02 仪式"], photos: photos, name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let ceremony = m.subfolders[1].url
        m.enterFolder(m.subfolders[1])
        await m.scanTask?.value
        let photo = try #require(m.items.first?.url)
        m.openFromGrid(photo)
        // 筛选面板、速查表开着：不做事
        m.filterPanelOpen = true
        #expect(!m.pressBackMouseButton())
        m.filterPanelOpen = false
        m.cheatSheetOpen = true
        #expect(!m.pressBackMouseButton())
        m.cheatSheetOpen = false
        #expect(!m.isGrid)
        let history = m.folderHistory
        // 画廊视图：切到同一个文件夹的图标视图
        #expect(m.pressBackMouseButton())
        await m.scanTask?.value
        #expect(m.isGrid && name(m.folderURL) == "02 仪式" && m.grid.selection == [photo])
        #expect(m.folderHistory == history)
        // 图标视图：回上一级
        #expect(m.pressBackMouseButton())
        await m.scanTask?.value
        #expect(m.isGrid && name(m.folderURL) == "婚礼" && m.grid.selection == [ceremony])
    }

    @Test("⌘↑ 不变：画廊视图里按 ⌘↑ 仍是回上一级（GO-111）")
    func commandUpUnchanged() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["01 准备", "02 仪式"], photos: photos, name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.enterFolder(m.subfolders[1])
        await m.scanTask?.value
        let photo = try #require(m.items.first?.url)
        m.openFromGrid(photo)
        #expect(!m.isGrid && name(m.folderURL) == "02 仪式")
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.up, .command)))
        await m.scanTask?.value
        #expect(name(m.folderURL) == "婚礼")
    }
}
