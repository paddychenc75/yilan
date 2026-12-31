import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 键盘进出边栏（技术方案第二部分做法 A11，和第一部分的分发一起）：
// 边栏自己的状态用替身磁盘的 SidebarModel 测；分发那一层用打开了样张的 BrowserModel 测。
// 对应 spec SB-130 至 SB-143（SB-144 对话框关掉后焦点回来：对话框在第 8 步做）；一层边栏改的见 SB-233。

private let pictures = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")

/// 当前文件夹在“图片 / 2026 秋”的边栏；打开记在 opened 里
@MainActor
private func sidebarAtAutumn(_ disk: FakeSidebarDisk) -> (SidebarModel, () -> [String]) {
    let (m, _) = makeSidebar(disk)
    var opened: [String] = []
    m.openFolder = { opened.append($0.path) }
    m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026 秋"))
    return (m, { opened })
}

@MainActor
private func selectedPath(_ m: SidebarModel) -> String? { m.keyboardSelection?.path }

@MainActor
private func key(_ code: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = []) throws -> NSEvent {
    var flags = mods
    if KeyCode.isPositional(code), code != KeyCode.tab, code != KeyCode.escape, code != KeyCode.returnKey,
       code != KeyCode.delete, !KeyCode.digitRow.contains(code) { flags.insert(.function) }
    return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                         context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                         isARepeat: false, keyCode: code))
}

/// 打开样张的模型，分发用测试替身，不访问用户目录
@MainActor
private func browser() throws -> BrowserModel {
    let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"]))
    // 边栏显示着（不依赖“没存过时显示”的默认值，v0.8 第二轮界面改成默认收起，UI-01）
    m.sidebar.userWantsVisible = true
    m.sidebar.openFolder = { _ in }
    return m
}

@Suite("键盘进出边栏", .serialized)
@MainActor
struct SidebarKeysTests {
    // MARK: 边栏自己的状态

    @Test("VA3-09、SB-233：进入时落在当前子目录，折起后无高亮和欢迎页才落在第一行")
    func enterLandsOnCurrent() {
        let (m, _) = sidebarAtAutumn(FakeSidebarDisk())
        m.enterKeyboardFocus()
        #expect(m.keyboardFocus)
        #expect(selectedPath(m) == "/Users/t/Pictures/2026 秋")
        m.moveKeyboardSelection(down: false)
        #expect(m.keyboardSelection == pictures)
        m.moveKeyboardSelection(down: true)
        #expect(selectedPath(m) == "/Users/t/Pictures/2026 秋")
        m.leaveKeyboardFocus(openPending: false)
        m.explorer.folded = m.list.currentFavoriteChild
        m.enterKeyboardFocus()
        #expect(selectedPath(m) == "/Users/t")
        m.leaveKeyboardFocus(openPending: false)
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures"))
        m.enterKeyboardFocus()
        #expect(m.keyboardSelection == pictures)

        let (welcome, _) = makeSidebar(FakeSidebarDisk())
        welcome.enterKeyboardFocus()
        #expect(selectedPath(welcome) == "/Users/t")
    }

    @Test("VA3-10：收藏以外的探查子项可用键盘进入，收起分支后不会误开旧目标")
    func temporaryBranch() async throws {
        let (m, opened) = sidebarAtAutumn(FakeSidebarDisk())
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t", isDirectory: true))
        let other = URL(fileURLWithPath: "/Other", isDirectory: true)
        let child = other.appendingPathComponent("子目录", isDirectory: true)
        m.explorer.expand(other, using: FolderNavIO(listSubfolders: { _ in
            .listed([Subfolder(url: child, fileID: nil)])
        }))
        try #require(await T5.waitFor { m.explorer.levels.last?.content != nil })
        for collapse in [false, true] {
            m.enterKeyboardFocus()
            m.moveKeyboardSelection(down: false)
            #expect(selectedPath(m) == child.path)
            if collapse { m.explorer.collapse() }
            m.confirmKeyboardSelection()
            #expect(opened() == [child.path])
        }
    }

    @Test("SB-134：↑ ↓ 跳过组标题和说明行，到最上、最下不动")
    func moveSkipsHeadersAndStops() {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/EOS_DIGITAL", name: "EOS_DIGITAL", kind: .removable,
                                                            readOnly: false, ejectable: true)])
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        m.enterKeyboardFocus()
        #expect(selectedPath(m) == "/Users/t")
        m.moveKeyboardSelection(down: false)
        #expect(selectedPath(m) == "/Users/t")   // 最上面不动
        var walked: [String] = []
        for _ in 0..<7 {
            m.moveKeyboardSelection(down: true)
            walked.append(selectedPath(m) ?? "")
        }
        // “位置”组标题跳过；最下面不动
        #expect(walked == ["/Users/t/Desktop", "/Users/t/Downloads", "/Users/t/Pictures", "/", "/Volumes/EOS_DIGITAL",
                           "/Volumes/EOS_DIGITAL", "/Volumes/EOS_DIGITAL"])
    }

    @Test("VA3-20：↑ ↓ 停留超过旧版半秒阈值也不读取，明确回车才打开")
    func onlyLastOpens() async throws {
        let disk = FakeSidebarDisk()
        let (m, opened) = sidebarAtAutumn(disk)
        m.leaveKeyboardFocus(openPending: false)
        m.currentFolderDidChange(nil)
        m.enterKeyboardFocus()   // 欢迎页：第一行
        for _ in 0..<3 {
            m.moveKeyboardSelection(down: true)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(opened().isEmpty)
        try await Task.sleep(for: .milliseconds(550))
        await settle(m)
        #expect(opened().isEmpty && m.keyboardFocus)
        m.confirmKeyboardSelection()
        #expect(opened() == ["/Users/t/Pictures"])
        // 边栏自己不碰盘（SB-225）：读的只有打开的那一个，由 BrowserModel.open 去读
        #expect(disk.touched.isEmpty)
        #expect(!m.keyboardFocus)
    }

    @Test("VA3-20：⇥ 或 Esc 离开不打开，回车才记浮出边栏待收起的目录")
    func returnOpensEscDoesNot() async throws {
        let (m, opened) = sidebarAtAutumn(FakeSidebarDisk())
        m.enterKeyboardFocus()
        m.moveKeyboardSelection(down: false)   // 从当前子目录到“图片”
        m.leaveKeyboardFocus(openPending: false)
        #expect(opened().isEmpty)
        m.overlayOpen = true
        m.enterKeyboardFocus()
        m.moveKeyboardSelection(down: false)
        #expect(m.closeOverlayOnOpen == nil)
        m.confirmKeyboardSelection()
        #expect(opened() == ["/Users/t/Pictures"])
        #expect(m.closeOverlayOnOpen == "/Users/t/Pictures")
        #expect(!m.keyboardFocus && m.keyboardSelection == nil)

        let (n, openedN) = sidebarAtAutumn(FakeSidebarDisk())
        n.enterKeyboardFocus()
        n.moveKeyboardSelection(down: true)
        n.leaveKeyboardFocus(openPending: false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(openedN().isEmpty)
        #expect(n.list.current == "/Users/t/Pictures/2026 秋")
    }

    // MARK: 分发

    @Test("SB-130、SB-131、SB-132：⇥ 进入边栏；再按 ⇥、⇧⇥、回车、Esc 都回到图片")
    func tabInAndOut() throws {
        let m = try browser()
        let folder = try #require(m.folderURL)
        for leave in [try key(KeyCode.tab), try key(KeyCode.tab, "", .shift), try key(KeyCode.returnKey), try key(KeyCode.escape)] {
            #expect(m.handleKey(try key(KeyCode.tab)))
            #expect(m.sidebarHasKeyboardFocus)
            // 测试文件夹不是边栏里的某一项：没有高亮的行，落在第一行（SB-233）
            #expect(m.sidebar.list.currentRow == nil && !folder.path.isEmpty)
            #expect(m.sidebar.keyboardSelection == m.sidebar.list.keyboardRows().first?.nodeID)
            #expect(m.handleKey(leave))
            #expect(!m.sidebarHasKeyboardFocus && m.sidebar.keyboardSelection == nil)
        }
        #expect(m.handleKey(try key(KeyCode.tab, "", .shift)))   // ⇧⇥ 也能进
        #expect(m.sidebarHasKeyboardFocus)
    }

    @Test("VA3-20：→ 展开、再按移到首个子项，← 返回再收起，⌘↓ 不翻照片")
    func rightLeftTree() async throws {
        let m = try browser()
        let disk = FakeSidebarDisk()
        m.folderNavIO = FolderNavIO(listSubfolders: { url in
            disk.record(url.path)
            return .listed([Subfolder(url: url.appendingPathComponent("样例", isDirectory: true), fileID: nil)])
        })
        let index = m.currentIndex
        let rows = m.sidebar.list.rows()
        #expect(m.handleKey(try key(KeyCode.tab)))
        let selection = try #require(m.sidebar.keyboardSelection)
        #expect(m.handleKey(try key(KeyCode.right)))
        try #require(await T5.waitFor { m.sidebar.explorer.levels.last?.content != nil })
        #expect(m.sidebar.keyboardSelection == selection)
        #expect(m.handleKey(try key(KeyCode.right)))
        #expect(selectedPath(m.sidebar) == SidebarModel.childPath(selection.path, "样例"))
        #expect(m.handleKey(try key(KeyCode.left)))
        #expect(m.sidebar.keyboardSelection == selection)
        #expect(m.handleKey(try key(KeyCode.left)))
        #expect(m.sidebar.explorer.levels.isEmpty)
        #expect(m.handleKey(try key(KeyCode.down, "", .command)))
        #expect(disk.touched == [selection.path])
        #expect(m.sidebar.list.rows() == rows)
        #expect(m.currentIndex == index && m.sidebarHasKeyboardFocus)
    }

    @Test("SB-133：边栏收起时按 ⇥ 什么都不发生；焦点在边栏时收起边栏，焦点回到图片")
    func hiddenSidebar() throws {
        let m = try browser()
        m.sidebar.userWantsVisible = false
        #expect(!m.handleKey(try key(KeyCode.tab)))
        #expect(!m.sidebarHasKeyboardFocus)
        m.sidebar.userWantsVisible = true
        #expect(m.handleKey(try key(KeyCode.tab)))
        m.toggleSidebar()
        #expect(!m.sidebarHasKeyboardFocus && !m.sidebar.keyboardFocus)
    }

    @Test("SB-140、SB-141：焦点在边栏时 ⌫、⌥1、评星、标签、字母和其他单键都不处理；SB-134：↓ 换的是边栏的行，不翻照片")
    func swallowed() throws {
        let m = try browser()
        let url = try #require(m.current?.url)
        let index = m.currentIndex
        #expect(m.handleKey(try key(KeyCode.tab)))
        #expect(m.handleKey(try key(21, "4")))                     // 评 4 星
        #expect(m.handleKey(try key(21, "4", .control)))           // ⌃4 标签
        #expect(m.handleKey(try key(KeyCode.delete, "\u{7F}")))    // ⌫
        #expect(m.handleKey(try key(18, "¡", .option)))            // ⌥1
        #expect(m.handleKey(try key(5, "g")))                      // G：画廊 ↔ 图标
        #expect(m.handleKey(try key(1, "s")))                      // 字母
        #expect(m.ratings[url] == nil)
        #expect(m.pendingDelete == nil && m.toast == nil)
        #expect(m.viewMode == .gallery)
        #expect(m.handleKey(try key(KeyCode.down)))
        #expect(m.currentIndex == index)
        #expect(m.sidebarHasKeyboardFocus)
    }

    @Test("VA5-48、VA5-49：边栏 ⌘F 后导航和确认不进树，数字筛选有效，Esc 返回原目录行")
    func filterKeepsSidebarFocus() throws {
        let m = try browser()
        #expect(m.handleKey(try key(KeyCode.tab)))
        let row = try #require(m.sidebar.keyboardSelection)
        #expect(m.handleKey(try key(3, "f", .command)))
        for code in [KeyCode.tab, KeyCode.down, KeyCode.returnKey, KeyCode.keypadEnter, KeyCode.space] {
            var deliveries = 0
            let handled = m.handleKey(try key(code)) { deliveries += 1 }
            #expect(handled && deliveries == 1)
            #expect(m.sidebarHasKeyboardFocus && m.sidebar.keyboardSelection == row)
            #expect(m.filterPanelOpen)
        }
        #expect(m.handleKey(try key(20, "3")))
        #expect(m.browseFilter.rating.mode == .stars(3))
        #expect(m.handleKey(try key(KeyCode.escape, "", .shift)))
        #expect(!m.filterPanelOpen && m.sidebarHasKeyboardFocus && m.sidebar.keyboardSelection == row)
        #expect(m.handleKey(try key(KeyCode.tab)))
        #expect(!m.sidebarHasKeyboardFocus)
    }

    @Test("SB-139、SB-142：焦点在边栏时带 ⌘ 的菜单快捷键照常，作用对象是右边的照片")
    func commandKeysPass() throws {
        let m = try browser()
        #expect(m.handleKey(try key(KeyCode.tab)))
        #expect(m.handleKey(try key(3, "f", .command)))   // ⌘F 筛选面板
        #expect(m.filterPanelOpen)
        #expect(m.sidebarHasKeyboardFocus)
        // 移到废纸篓的 ⌫：边栏焦点时不处理（SB-140）；⌘⌫ 默认不是谁的键（8.37 KO-03），交回系统，也不删
        #expect(m.handleKey(try key(KeyCode.delete, "\u{7F}")))
        #expect(m.pendingDelete == nil)
        #expect(!m.handleKey(try key(KeyCode.delete, "\u{7F}", .command)))
        #expect(m.pendingDelete == nil)
    }

    @Test("SB-143：用鼠标点了，焦点回到图片，强调色的选中行消失")
    func mouseLeaves() throws {
        let m = try browser()
        #expect(m.handleKey(try key(KeyCode.tab)))
        m.sidebar.leaveKeyboardFocus(openPending: false)   // RootView 的鼠标监听：左键按下时调这一句
        #expect(!m.sidebarHasKeyboardFocus && m.sidebar.keyboardSelection == nil)
    }
}

@Suite("窄窗浮出、默认打开（v0.8 第二轮 UI-01 至 UI-07、UI-85）", .serialized)
@MainActor
struct SidebarOverlayTests {
    @Test("VA3-18：欢迎收放与窗口切换不改浏览偏好，回到欢迎清除临时浮层", arguments: [false, true])
    func welcomePreferences(_ visible: Bool) throws {
        let suite = T5.suite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let store = SidebarStore(defaults: suite.defaults)
        store.visible = visible
        store.width = 318
        let m = BrowserModel(settings: AppSettings(defaults: suite.defaults), recents: RecentFolders(defaults: suite.defaults))
        m.sidebarLayoutChanged(windowWidth: 640)
        #expect(!m.hasOpenedFolder && m.sidebarPresentation.docked && m.sidebarInset == 208)
        m.sidebar.enterKeyboardFocus()
        m.toggleSidebar()
        #expect(!m.sidebarShown && !m.sidebar.keyboardFocus && !m.sidebar.overlayOpen)
        m.sidebarLayoutChanged(windowWidth: 1440)
        #expect(m.sidebarPresentation.state == .hiddenByUser)
        m.toggleSidebar()
        #expect(m.sidebarPresentation.docked && m.sidebarInset == 232)
        m.toggleSidebar()
        #expect(m.sidebar.userWantsVisible == visible && store.visible == visible && store.width == 318)

        // 空目录也算进入浏览，立即恢复之前的开关、宽度；窄窗继续走浏览的临时浮层。
        let folder = try MetaFixtures.copy([])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.apply(.init(folder: folder, items: [], initialIndex: nil, openedFolder: true, writable: true))
        #expect(m.hasOpenedFolder && m.sidebarShown == visible && m.sidebarPresentation.width == 318)
        m.sidebarLayoutChanged(windowWidth: 640)
        #expect(m.sidebarPresentation.state == .hiddenAuto)
        m.toggleSidebar()
        #expect(m.sidebarPresentation.overlay)
        m.sidebar.enterKeyboardFocus()
        m.closeFolder()
        #expect(!m.hasOpenedFolder && m.sidebarPresentation.docked && m.sidebarInset == 208)
        #expect(!m.sidebar.overlayOpen && !m.sidebar.keyboardFocus && store.visible == visible && store.width == 318)
    }

    @Test("VA3-18：欢迎页进入全屏隐藏侧栏，退出后还原本次选择")
    func welcomeFullScreen() {
        let suite = T5.suite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let m = BrowserModel(settings: AppSettings(defaults: suite.defaults), recents: RecentFolders(defaults: suite.defaults))
        for visible in [true, false] {
            #expect(m.sidebarShown == visible)
            m.isFullScreen = true
            #expect(m.sidebarPresentation.state == .suppressed && !m.canToggleSidebar)
            m.toggleSidebar()
            m.isFullScreen = false
            #expect(m.sidebarShown == visible)
            m.toggleSidebar()
        }
        #expect(suite.defaults.object(forKey: AppSettings.Key.sidebarVisible) == nil)
    }

    @Test("v0.8.1 SD1：没存过选择时边栏默认打开；自己收起过的照旧收起")
    func defaultCollapsed() {
        let suite = T5.suite()
        let store = SidebarStore(defaults: suite.defaults)
        #expect(store.visible)
        store.visible = false
        #expect(!SidebarStore(defaults: suite.defaults).visible)
    }

    @Test("UI-02、UI-03：宽窗里点边栏按钮在停靠和收起之间切换并记下；窄窗里点一下浮出，不改用户的选择，再点收回")
    func toggle() throws {
        let m = try browser()
        m.sidebar.userWantsVisible = false
        m.sidebarLayoutChanged(windowWidth: 1280)
        m.toggleSidebar()
        #expect(m.sidebarPresentation.state == .docked && m.sidebar.userWantsVisible)
        m.toggleSidebar()
        #expect(m.sidebarPresentation.state == .hiddenByUser && !m.sidebar.userWantsVisible)
        m.sidebarLayoutChanged(windowWidth: 800)
        m.toggleSidebar()
        #expect(m.sidebarPresentation.overlay)
        #expect(!m.sidebar.userWantsVisible)
        m.toggleSidebar()
        #expect(!m.sidebarPresentation.visible)
        // UI-07：浮着时拉宽到放得下，回到用户原来的选择（收起）
        m.toggleSidebar()
        m.sidebarLayoutChanged(windowWidth: 1280)
        #expect(m.sidebarPresentation.state == .hiddenByUser && !m.sidebar.overlayOpen)
    }

    @Test("UI-04：浮出的边栏里点的文件夹打开成功才收回；打开别的不算；打开失败留着")
    func closeOnSuccess() throws {
        let m = try browser()
        m.sidebarLayoutChanged(windowWidth: 800)
        m.sidebar.overlayOpen = true
        m.sidebar.closeOverlayOnOpen = "/Users/t/Pictures"
        m.sidebarOpenSucceeded(URL(fileURLWithPath: "/Users/t/Desktop"))
        #expect(m.sidebar.overlayOpen)
        #expect(m.sidebar.closeOverlayOnOpen == nil)
        m.sidebar.closeOverlayOnOpen = "/Users/t/Pictures"
        m.sidebarOpenSucceeded(URL(fileURLWithPath: "/Users/t/Pictures", isDirectory: true))
        #expect(!m.sidebar.overlayOpen)
    }

    @Test("UI-84、UI-85：“显示文件夹边栏”宽窗里停靠并记成显示，窄窗里浮出；显示着时卡片不出按钮")
    func showFromCard() throws {
        let m = try browser()
        m.sidebar.userWantsVisible = false
        m.sidebarLayoutChanged(windowWidth: 800)
        #expect(!m.sidebarShownForCards)
        m.showSidebarFromMenu()
        #expect(m.sidebarPresentation.overlay && !m.sidebar.userWantsVisible)
        #expect(m.sidebarShownForCards)
        // 再调一次不会收回
        m.showSidebarFromMenu()
        #expect(m.sidebarPresentation.overlay)
        m.closeSidebarOverlay()
        m.sidebarLayoutChanged(windowWidth: 1280)
        m.showSidebarFromMenu()
        #expect(m.sidebarPresentation.state == .docked && m.sidebar.userWantsVisible)
    }
}
