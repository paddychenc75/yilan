import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 D4-2 快捷键速查（技术方案第五部分 3.7、第 7 节 CheatSheetTests；spec KH-01 至 KH-22、KH-29、KH-32、KH-40）：
// 内容从按键数据算（v0.8 ShortcutCatalog.current）；分栏；? 开关（键位或字符）；开着时第 2 层只认 Esc 和 ?、⌘Q 等放行；
// Esc 的顺序；幻灯片暂停（.cheatSheet）；菜单栏选一项先关表；「帮助 › 快捷键」

private let samples = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

/// ?：美式键盘 ⇧ 加 / 那个键
private func question(_ chars: String = "?", repeat isRepeat: Bool = false, mods: NSEvent.ModifierFlags = .shift) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                  context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                  isARepeat: isRepeat, keyCode: 44))
}

@Suite("快捷键速查：内容和分栏（D4-2）")
struct CheatSheetLayoutTests {
    @Test("表从按键数据算出来（KC-148）：分栏把八组各放一次（KC-149）；「查看」最后一行是「快捷键速查 ?」（KH-29）")
    @MainActor
    func sameCatalog() throws {
        let sections = ShortcutCatalog.current
        let ids = sections.map(\.id)
        #expect(ids == ["评星", "标签", "选择", "浏览", "文件夹", "视频", "查看", "文件"])
        for width: CGFloat in [640, 1199, 1200, 1440] {
            #expect(Set(CheatSheetLayout.columns(width: width).flatMap { $0 }) == Set(ids), "\(width)")
            #expect(CheatSheetLayout.columns(width: width).flatMap { $0 }.count == ids.count, "\(width)")
        }
        let view = try #require(sections.first { $0.id == "查看" })
        #expect(view.rows.last?.id == "快捷键速查")
        #expect(view.rows.last?.items == [.cap("?", .normal)])
        // 只在一处：速查表读 ShortcutCatalog（设置表读 ShortcutTableModel），源码里没有第二份
        let hits = try T5.sources().filter { file in
            file.lines.contains { line in
                !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && line.contains("ShortcutCatalog.current")
            }
        }.map(\.path)
        #expect(Set(hits) == ["Views/CheatSheet.swift"], "\(hits)")
    }

    @Test("宽 ≥ 1200 三栏 318（KC-149，2026-12-21 晚拉平高度，见 ST-03）：评星 标签 选择 视频 / 浏览 文件夹 / 查看 文件；否则两栏 268：评星 标签 选择 浏览 文件夹 / 查看 文件 视频；最窄 640 时四周仍至少留 16（KH-09、KH-36）")
    func columns() {
        #expect(CheatSheetLayout.columns(width: 1200) == [["评星", "标签", "选择", "视频"], ["浏览", "文件夹"], ["查看", "文件"]])
        #expect(CheatSheetLayout.columnWidth(width: 1200) == 318)
        #expect(CheatSheetLayout.columns(width: 1199) == [["评星", "标签", "选择", "浏览", "文件夹"], ["查看", "文件", "视频"]])
        #expect(CheatSheetLayout.columnWidth(width: 1199) == 268)
        #expect(!CheatSheetLayout.compact(width: 1200) && !CheatSheetLayout.compact(width: 1199))
        // 最窄的窗口：改用紧凑的左右内边距 20，卡片 606 宽，离窗口边 17
        #expect(CheatSheetLayout.compact(width: 640))
        #expect(CheatSheetLayout.contentWidth(width: 640) + 40 + 32 <= 640)
    }

    @Test("最窄 / 很矮的窗口：卡片左边伸到红绿灯下面时整体往下挪，顶边不高于标题栏下沿 56，底边仍离窗口 16；宽窗口位置不变（画板 508，负责人 2026-12-15 定）")
    func avoidsTrafficLights() {
        // 640 × 440：卡片 606 宽，左边离窗口 17，在红绿灯（右边 72，再留 12）下面
        let small = CGSize(width: 640, height: 440)
        #expect(CheatSheetLayout.cardWidth(width: 640) == 606)
        #expect(CheatSheetLayout.underTrafficLights(width: 640))
        // 卡片最高 440 − 56 − 16 = 368；撑满时顶边 56、底边离窗口 16
        let maxHeight = CheatSheetLayout.maxCardHeight(size: small)
        #expect(maxHeight == 368)
        #expect(CheatSheetLayout.cardTop(size: small, cardHeight: maxHeight) == 56)
        #expect(CheatSheetLayout.cardTop(size: small, cardHeight: maxHeight) + maxHeight == CGFloat(440 - 16))
        // 卡片矮一些：居中时顶边 50 压在红绿灯上，挪到 56；再矮到居中已经在 56 下面就照常居中
        #expect(CheatSheetLayout.cardTop(size: small, cardHeight: 340) == 56)
        #expect(CheatSheetLayout.cardTop(size: small, cardHeight: 300) == 70)
        // 窗口窄但够高：居中的顶边本来就在 56 下面，照常居中
        let tall = CGSize(width: 640, height: 1000)
        #expect(CheatSheetLayout.cardTop(size: tall, cardHeight: 600) == 200)
        #expect(CheatSheetLayout.maxCardHeight(size: tall) == CGFloat(1000 - 72))
        // 1280 × 800（画板 508）：卡片 1066 宽，左边 107 在红绿灯右边，照常居中、最高 800 − 32
        let wide = CGSize(width: 1280, height: 800)
        #expect(!CheatSheetLayout.underTrafficLights(width: 1280))
        #expect(CheatSheetLayout.maxCardHeight(size: wide) == 768)
        #expect(CheatSheetLayout.cardTop(size: wide, cardHeight: 700) == 50)
        // 1199 宽两栏：卡片 618 宽，左边 290，也不让
        #expect(!CheatSheetLayout.underTrafficLights(width: 1199))
        // 让开的范围：每一个宽度上，要么卡片左边在红绿灯右边，要么顶边不高于 56
        for w in stride(from: CGFloat(640), through: 1600, by: 10) {
            let size = CGSize(width: w, height: 440)
            let h = CheatSheetLayout.maxCardHeight(size: size)
            let left = (w - CheatSheetLayout.cardWidth(width: w)) / 2
            #expect(left >= CheatSheetLayout.trafficLightsEdge || CheatSheetLayout.cardTop(size: size, cardHeight: h) >= 56, "宽 \(w)")
        }
    }
}

@Suite("快捷键速查：开关和按键（D4-2）", .serialized)
struct CheatSheetKeyTests {
    @Test("? 开、再按 ? 关（KH-01、KH-12）；全角「？」、德文 ⇧ß 打出的 ? 也认（KH-02）；不带 ⇧ 的 /、⇧⌘/ 不认；按住不放只切换一次（KH-22）")
    @MainActor
    func toggle() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        #expect(m.handleKey(try question()))
        #expect(m.cheatSheetOpen)
        #expect(m.handleKey(try question(repeat: true)))   // 按住的重复：不来回开关
        #expect(m.cheatSheetOpen)
        #expect(m.handleKey(try question()))
        #expect(!m.cheatSheetOpen)
        #expect(m.handleKey(try question("？")))           // 拼音输入法
        #expect(m.cheatSheetOpen)
        m.closeCheatSheet()
        // v0.8：按当前布局认。德文布局下 ? 在 ß 那个键（27）上按 ⇧
        let system = m.keymapStore
        m.keymapStore = KeymapStore(keymap: .standard, layout: try #require(KeyLayout.load(id: "com.apple.keylayout.German")))
        defer { m.keymapStore = system }
        let german = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0,
                                                   context: nil, characters: "?", charactersIgnoringModifiers: "?", isARepeat: false, keyCode: 27))
        #expect(m.handleKey(german))
        #expect(m.cheatSheetOpen)
        m.closeCheatSheet()
        m.keymapStore = system
        _ = m.handleKey(try question("/", mods: []))
        #expect(!m.cheatSheetOpen)
        #expect(!m.handleKey(try question(mods: [.command, .shift])))   // 留给系统的帮助搜索
        #expect(!m.cheatSheetOpen)
        // 图标视图里一样（KH-19）
        m.setViewMode(.grid)
        #expect(m.handleKey(try question()))
        #expect(m.cheatSheetOpen)
    }

    @Test("欢迎页（还没打开文件夹）也能叫出来（KH-19）")
    @MainActor
    func welcome() throws {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(m.handleKey(try question()))
        #expect(m.cheatSheetOpen)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.cheatSheetOpen)
    }

    @Test("欢迎页的“快捷键”按钮打开的是速查表（2026-12-20 负责人定）：按钮接到 perform(.cheatSheet)，和「帮助 › 快捷键」同一条路；写死按键的弹出列表去掉了")
    @MainActor
    func welcomeButtonOpensCheatSheet() throws {
        // SwiftUI 按钮在测试里点不到（辅助功能树不建），看源码里的接法：RootView 把按钮接到 perform(.cheatSheet)
        let sources = try T5.sources()
        let cards = try #require(sources.first { $0.path == "Views/RootView+Cards.swift" })
        #expect(cards.lines.contains { $0.contains("onShowShortcuts: { model.perform(.cheatSheet) }") })
        let welcome = try #require(sources.first { $0.path == "Views/WelcomeAndDrop.swift" })
        #expect(!welcome.lines.contains { $0.contains(".popover(") || $0.contains("ShortcutList") })
        // 「帮助 › 快捷键」也是 perform(.cheatSheet)：欢迎页（还没打开文件夹）时开得了，再点一次关掉
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(!m.hasOpenedFolder)
        m.perform(.cheatSheet)
        #expect(m.cheatSheetOpen)
        m.perform(.cheatSheet)
        #expect(!m.cheatSheetOpen)
    }

    @Test("叫不出来的时候（KH-20、KB-06）：确认框开着、主窗口不在前；? 吃掉、没有反应，「帮助 › 快捷键」不可用")
    @MainActor
    func blocked() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        #expect(m.canToggleCheatSheet)
        m.mainWindowIsKey = false
        #expect(!m.canToggleCheatSheet)
        m.toggleCheatSheet()
        #expect(!m.cheatSheetOpen)
        m.mainWindowIsKey = true
        m.pendingDelete = m.current
        #expect(!m.canToggleCheatSheet && m.cheatSheetBlocked)
        _ = m.handleKey(try question())
        #expect(!m.cheatSheetOpen)
        m.pendingDelete = nil
        #expect(m.canToggleCheatSheet && !m.cheatSheetBlocked)
    }

    @Test("开着时其他按键都吃掉、状态不变（KH-14）：方向键、数字键、⌫、⌥1、空格、⌘Z、⇧F、⌘F、I；⌘Q ⌘W ⌘H ⌘M ⌘, 交回系统（KH-15）")
    @MainActor
    func swallowsOthers() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.toggleCheatSheet()
        let before = (m.current?.url, m.ratings, m.infoVisible, m.filterPanelOpen, m.fillWindow, m.stripVisible)
        let swallowed: [NSEvent] = [
            try T5.key(124), try T5.key(123), try T5.key(125),
            try T5.key(21, "4"), try T5.key(29, "0"),
            try T5.key(51, "\u{7F}"),
            try T5.key(18, "¡", .option),
            try T5.key(49, " "),
            try T5.key(6, "z", .command),
            try T5.key(3, "F", .shift),
            try T5.key(3, "f", .command),
            try T5.key(34, "i"),
            try T5.key(3, "f", [.command, .shift]),
        ]
        for event in swallowed {
            #expect(m.handleKey(event), "\(event.keyCode)")
        }
        #expect(m.cheatSheetOpen)
        #expect(m.pendingDelete == nil)
        let after = (m.current?.url, m.ratings, m.infoVisible, m.filterPanelOpen, m.fillWindow, m.stripVisible)
        #expect(before.0 == after.0 && before.1 == after.1 && before.2 == after.2 && before.3 == after.3 && before.4 == after.4 && before.5 == after.5)
        for (code, ch) in [(UInt16(12), "q"), (13, "w"), (4, "h"), (46, "m"), (43, ",")] {
            #expect(!m.handleKey(try T5.key(code, ch, .command)), "⌘\(ch)")
        }
        #expect(m.cheatSheetOpen)
    }

    @Test("Esc 的顺序（KH-13、VX-53）：标签面板、相机预览气泡先关，然后是速查表，再是幻灯片；一次只做一件")
    @MainActor
    func escapeGallery() async throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.toggleSlideshow()
        #expect(m.slideshow != nil)
        let url = try #require(m.current?.url)
        m.toggleCheatSheet()
        m.tagsPanelTargets = [url]
        m.cameraPreviewPopoverURL = url
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.tagsPanelOpen && m.cameraPreviewPopoverOpen && m.cheatSheetOpen)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.cameraPreviewPopoverOpen && m.cheatSheetOpen)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.cheatSheetOpen && m.slideshow != nil)    // 第一次只关表，幻灯片接着放（KH-12）
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(m.slideshow == nil)
    }

    @Test("图标视图的 Esc：速查表在筛选面板之前关（KB-11）")
    @MainActor
    func escapeGrid() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.setViewMode(.grid)
        m.toggleFilterPanel()
        m.toggleCheatSheet()
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.cheatSheetOpen && m.filterPanelOpen)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.filterPanelOpen)
    }

    @Test("幻灯片：开着时暂停计时（.cheatSheet），关掉后接着剩下的时间，不从头计时（KH-18、SL-47）")
    @MainActor
    func slideshowHold() async throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.toggleSlideshow()
        #expect(await T5.waitFor { m.slideshow?.phase == .timing })
        func advance(_ s: Double) {
            m.slideshowRuntime.clock.manual = (m.slideshowRuntime.clock.manual ?? 0) + s
            m.slideshowTick()
        }
        advance(1)
        #expect(m.handleKey(try question()))
        #expect(m.slideshow?.holds.contains(.cheatSheet) == true && m.slideshow?.isRunning == false)
        advance(30)
        #expect(m.currentIndex == 0)
        #expect(m.handleKey(try question()))
        #expect(m.slideshow?.holds.contains(.cheatSheet) == false && m.slideshow?.isRunning == true)
        advance(1.9)                       // 间隔 3 秒，开表前已走 1 秒
        #expect(m.currentIndex == 0)
        advance(0.1)
        #expect(m.currentIndex == 1)
        m.stopSlideshow()
    }
}

@Suite("快捷键速查：菜单栏和鼠标（D4-2）", .serialized)
struct CheatSheetMenuTests {
    @Test("表开着时选菜单栏的一项：先关表再执行（KH-40）；「帮助 › 快捷键」只开关表（KH-12）；右键菜单不弹（KH-16）")
    @MainActor
    func perform() async throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        _ = await T5.waitFor { m.displayedItem == m.current }
        #expect(m.canShowContextMenu)
        m.perform(.cheatSheet)
        #expect(m.cheatSheetOpen)
        #expect(!m.canShowContextMenu)
        m.perform(.toggleFill)
        #expect(!m.cheatSheetOpen && m.fillWindow)
        m.perform(.toggleFill)
        m.perform(.cheatSheet)
        m.perform(.cheatSheet)
        #expect(!m.cheatSheetOpen)
        // 图标视图的右键菜单也不弹
        m.setViewMode(.grid)
        #expect(m.canShowGridMenu)
        m.toggleCheatSheet()
        #expect(!m.canShowGridMenu)
        // 菜单栏里手写的项（不经过 perform）：选中前的通知先关表；「帮助」菜单里的那一项不关
        let other = NSMenuItem(title: "x", action: nil, keyEquivalent: "")
        let holder = NSMenu()
        holder.addItem(other)
        if let help = NSApp.helpMenu {
            let helpItem = NSMenuItem(title: "y", action: nil, keyEquivalent: "")
            help.addItem(helpItem)
            m.menuItemWillSend(helpItem)
            #expect(m.cheatSheetOpen)
            help.removeItem(helpItem)
        }
        m.menuItemWillSend(other)
        #expect(!m.cheatSheetOpen)
    }

    @Test("「帮助」菜单：系统的搜索之外只有「快捷键 ?」（MN-19、KH-T04）；表开着时菜单栏各项可用状态和表关着时逐项相同（KH-40）")
    @MainActor
    func menuBar() async throws {
        try? await Task.sleep(for: .milliseconds(300))
        let help = try #require(NSApp.helpMenu)
        help.delegate?.menuNeedsUpdate?(help)
        help.update()
        let visible = help.items.filter { !$0.isHidden && !$0.isSeparatorItem && $0.view == nil }
        #expect(visible.map(\.title) == [String(localized: "快捷键")])
        let item = try #require(visible.first)
        #expect(item.keyEquivalent == "?" && item.keyEquivalentModifierMask.intersection([.command, .option, .control]).isEmpty)

        func states() -> [String] {
            var out: [String] = []
            func walk(_ menu: NSMenu, _ path: String) {
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                for i in menu.items where !i.isSeparatorItem && !i.isHidden {
                    out.append("\(path)/\(i.title)=\(i.isEnabled)")
                    if let sub = i.submenu, i.title != String(localized: "打开最近使用") { walk(sub, path + "/" + i.title) }
                }
            }
            for top in (NSApp.mainMenu?.items ?? []).dropFirst() { if let sub = top.submenu { walk(sub, top.title) } }
            return out
        }
        let model = BrowserModel.shared
        // 读的是测试宿主真实的菜单栏：宿主窗口在屏幕上，这 0.6 秒里焦点可能被切走（主窗口不在最前时
        // 边栏、刷新、信息面板等会变灰），和表开没开无关。先钉住“主窗口在最前”，比完再放回去
        let wasKey = model.mainWindowIsKey
        model.mainWindowIsKey = true
        defer { model.mainWindowIsKey = wasKey }
        try? await Task.sleep(for: .milliseconds(300))
        let closed = states()
        #expect(!closed.isEmpty)
        model.cheatSheetOpen = true
        try? await Task.sleep(for: .milliseconds(300))
        let open = states()
        model.cheatSheetOpen = false
        try? await Task.sleep(for: .milliseconds(300))
        #expect(open == closed, "不一样的：\(Set(open).symmetricDifference(closed).sorted())")
    }
}
