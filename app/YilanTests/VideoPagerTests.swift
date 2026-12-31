import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1）：视频时翻页键跟控制条：留白 ≥ 68 常驻，不够时跟 floatingBarVisible、悬停保持（StageLayout.pagerMode，决定 ①）。丙
// 同一个包里评审后的小改也测在这里：打不开的图片标题栏变灰（画板 553）、路径菜单开着时的键（GO-92）、筛选面板的高度（画板 548）

@Suite("视频翻页键跟着控制条（UI-100 至 UI-109）")
@MainActor
struct VideoPagerTests {
    private let window = CGSize(width: 1280, height: 800)

    @Test("留白 ≥ 68 常驻，不够时靠近才出现，照片视频一样；正好 68 算够（UI-140）")
    func modeByMargin() {
        let l = StageLayout(size: window, mode: .normal, panelOpen: false)
        #expect(Look.pagerRestGutter == 68)
        #expect(l.pagerMode(margin: 68) == .always)
        #expect(l.pagerMode(margin: 104) == .always)
        #expect(l.pagerMode(margin: 67) == .peek)
        #expect(l.pagerMode(margin: 0) == .peek)
    }

    @Test("铺满、全屏：不够 68 时靠近才出现（那里的键另有显隐规则，照旧）")
    func onlyNormalMode() {
        for mode in [StageMode.fill, .fullScreen] {
            let l = StageLayout(size: window, mode: mode, panelOpen: false)
            #expect(l.pagerMode(margin: 10) == .peek)
            #expect(l.pagerMode(margin: 100) == .always)
            // 信息面板开着也不跟控制条（UI-141 只管平时的布局）
            let open = StageLayout(size: window, mode: mode, panelOpen: true)
            #expect(open.pagerModes(photo: CGRect(x: 0, y: 0, width: 1280, height: 720), zoomed: false, video: true) == (.peek, .peek))
        }
    }

    @Test("两侧各算各的；不够 68 时视频也靠近才出现；放大的照片在 ≥ 900 的窗口里两边常驻；没画面时常驻（UI-140、UI-143）")
    func modesPerSide() {
        let l = StageLayout(size: window, mode: .normal, panelOpen: false)
        let video = CGRect(x: 103, y: 64, width: 1073, height: 604)
        #expect(l.pagerModes(photo: video, zoomed: false, video: true) == (.always, .always))
        // 贴着两边（离边 32，窄窗才会有）：照片、视频都靠近才出现，视频不再跟控制条
        let wide = CGRect(x: 32, y: 64, width: 1216, height: 604)
        #expect(l.pagerModes(photo: wide, zoomed: false, video: true) == (.peek, .peek))
        #expect(l.pagerModes(photo: wide, zoomed: false, video: false) == (.peek, .peek))
        // 一边够一边不够
        let lopsided = CGRect(x: 100, y: 64, width: 1150, height: 604)
        #expect(l.pagerModes(photo: lopsided, zoomed: false, video: true) == (.always, .peek))
        // 1280 宽放大着：两边常驻（UI-143，窄窗见 PagerGutterTests.zoomed）
        #expect(l.pagerModes(photo: video, zoomed: true, video: false) == (.always, .always))
        // 视频不放大，zoomed 不影响
        #expect(l.pagerModes(photo: wide, zoomed: true, video: true) == (.peek, .peek))
        #expect(l.pagerModes(photo: nil, zoomed: false, video: true) == (.always, .always))
        #expect(l.pagerModes(photo: .zero, zoomed: false, video: true) == (.always, .always))
    }

    @Test("信息面板开着：右键靠面板左边 16；压在照片上时一直显示，压在视频上时跟控制条；不压时常驻（UI-141）")
    func panelOpenRightPager() {
        let open = StageLayout(size: window, mode: .normal, panelOpen: true)
        // 1280 × 800 不停靠，3∶2 横图 187–1093：右键 904–948，压在照片上
        let photo = StageLayout.fittedRect(pixelSize: CGSize(width: 6000, height: 4000), in: open.mediaRect(stripVisible: true),
                                           allowsUpscale: false)
        #expect(photo.minX == 187 && photo.maxX == 1093)
        #expect(open.rightArrowX - StageLayout.arrowSize / 2 == 904 && open.rightArrowX + StageLayout.arrowSize / 2 == 948)
        #expect(open.pagerModes(photo: photo, zoomed: false, video: false) == (.always, .always))
        #expect(open.pagerModes(photo: photo, zoomed: false, video: true) == (.always, .followsBar))
        // 竖图 439–841：离面板左边 123，常驻（照片、视频一样）
        let tall = StageLayout.fittedRect(pixelSize: CGSize(width: 4000, height: 6000), in: open.mediaRect(stripVisible: true),
                                          allowsUpscale: false)
        #expect(open.pagerModes(photo: tall, zoomed: false, video: true) == (.always, .always))
        // 放大着：不画右键（UI-109）
        #expect(!open.showsRightPager(zoomed: true))
        // 1280 停靠开面板看视频：这一层 1048，视频 68–980，面板左边 732，右键跟控制条，左键常驻
        let docked = StageLayout(size: CGSize(width: 1048, height: 800), mode: .normal, panelOpen: true, stageInset: 16, windowWidth: 1280)
        let video = StageLayout.fittedRect(pixelSize: CGSize(width: 1920, height: 1080), in: docked.mediaRect(stripVisible: true),
                                           allowsUpscale: true)
        #expect(video.minX == 68 && video.width == 912)
        #expect(docked.pagerModes(photo: video, zoomed: false, video: true) == (.always, .followsBar))
        #expect(docked.rightArrowX + StageLayout.arrowSize / 2 == docked.panelLeft - 16)
        // 窄窗开面板看照片：左边不够 68 的照样靠近才出现，右键一直显示
        let narrow = StageLayout(size: CGSize(width: 720, height: 800), mode: .normal, panelOpen: true)
        let wide = StageLayout.fittedRect(pixelSize: CGSize(width: 6000, height: 4000), in: narrow.mediaRect(stripVisible: true),
                                          allowsUpscale: false)
        #expect(narrow.pagerModes(photo: wide, zoomed: false, video: false) == (.peek, .always))
    }

    @Test("显不显示：常驻看平时的控件；靠近才出现要靠近或有焦点；跟控制条看控制条、有键盘焦点时也显示（UI-106、UI-108）")
    func shownTable() {
        typealias A = NavArrow
        #expect(A.isShown(mode: .always, near: false, barVisible: false, focused: false, chromeVisible: true))
        #expect(!A.isShown(mode: .always, near: true, barVisible: true, focused: true, chromeVisible: false))
        #expect(!A.isShown(mode: .peek, near: false, barVisible: true, focused: false, chromeVisible: true))
        #expect(A.isShown(mode: .peek, near: true, barVisible: false, focused: false, chromeVisible: true))
        #expect(A.isShown(mode: .peek, near: false, barVisible: false, focused: true, chromeVisible: true))
        #expect(A.isShown(mode: .followsBar, near: false, barVisible: true, focused: false, chromeVisible: false))
        #expect(!A.isShown(mode: .followsBar, near: true, barVisible: false, focused: false, chromeVisible: true))
        #expect(A.isShown(mode: .followsBar, near: false, barVisible: false, focused: true, chromeVisible: false))
    }

    @Test("鼠标在不在键上按键的圆算（半径 22），不用 onHover（实验 E5）；标题栏、缩略图栏上不算")
    func hoveredByCircle() {
        let zone = StagePagers.Zone(top: 52, bottom: 676, right: 1280)
        let left = StagePagers.Pager(x: 38, mode: .followsBar, enabled: true)
        let right = StagePagers.Pager(x: 1242, mode: .followsBar, enabled: true)
        let y: CGFloat = 364
        #expect(Look.pagerSize == 44)
        #expect(StagePagers.hoveredSide(CGPoint(x: 38, y: 364), y: y, left: left, right: right, zone: zone) == .left)
        #expect(StagePagers.hoveredSide(CGPoint(x: 38 + 22, y: 364), y: y, left: left, right: right, zone: zone) == .left)
        #expect(StagePagers.hoveredSide(CGPoint(x: 38 + 23, y: 364), y: y, left: left, right: right, zone: zone) == nil)
        #expect(StagePagers.hoveredSide(CGPoint(x: 38 + 15, y: 364 + 15), y: y, left: left, right: right, zone: zone) == .left)
        #expect(StagePagers.hoveredSide(CGPoint(x: 38 + 16, y: 364 + 16), y: y, left: left, right: right, zone: zone) == nil)
        #expect(StagePagers.hoveredSide(CGPoint(x: 1242, y: 350), y: y, left: left, right: right, zone: zone) == .right)
        #expect(StagePagers.hoveredSide(CGPoint(x: 1242, y: 350), y: y, left: left, right: nil, zone: zone) == nil)
        // 键压在标题栏下沿以上的部分不算
        #expect(StagePagers.hoveredSide(CGPoint(x: 38, y: 40), y: 50, left: left, right: right, zone: zone) == nil)
    }

    @Test("只有跟控制条的键替控制条按住（.pager）；常驻、靠近才出现的键不管控制条")
    func holdsOnlyFollowing() {
        let follow = StagePagers.Pager(x: 38, mode: .followsBar, enabled: true)
        let rest = StagePagers.Pager(x: 1242, mode: .always, enabled: true)
        let peek = StagePagers.Pager(x: 1242, mode: .peek, enabled: true)
        #expect(StagePagers.holdsBar(hovered: .left, left: follow, right: rest))
        #expect(!StagePagers.holdsBar(hovered: .right, left: follow, right: rest))
        #expect(!StagePagers.holdsBar(hovered: .right, left: follow, right: peek))
        #expect(!StagePagers.holdsBar(hovered: nil, left: follow, right: follow))
        #expect(!StagePagers.holdsBar(hovered: .right, left: follow, right: nil))
        // 到头的键（不能点）照样按住：鼠标在它上面时控制条不淡出
        #expect(StagePagers.holdsBar(hovered: .left, left: .init(x: 38, mode: .followsBar, enabled: false), right: nil))
    }

    private func videoModel() throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "river.mp4"]))
        m.select(try #require(m.items.firstIndex { $0.name == "river.mp4" }))
        return m
    }

    @Test("停在键上（.pager）过了 2.5 秒控制条也不淡出；放开后重新计 2.5 秒（UI-106）")
    func pagerHold() async throws {
        let m = try videoModel()
        m.setFloatingBarHold(.pager, true)
        try await Task.sleep(for: .milliseconds(3000))
        #expect(m.floatingBarVisible)
        let released = ContinuousClock.now
        m.setFloatingBarHold(.pager, false)
        #expect(m.floatingBarVisible)
        #expect(await T5.waitFor { !m.floatingBarVisible })
        #expect(ContinuousClock.now - released >= .seconds(2))
    }

    @Test("键和控制条各按各的：鼠标从控制条移到键上，控制条放开 .hover 不会把键的 .pager 也放掉")
    func separateHolds() async throws {
        let m = try videoModel()
        m.setFloatingBarHold(.hover, true)
        m.setFloatingBarHold(.pager, true)
        m.setFloatingBarHold(.hover, false)
        try await Task.sleep(for: .milliseconds(3000))
        #expect(m.floatingBarVisible)
        m.setFloatingBarHold(.pager, false)
        #expect(await T5.waitFor { !m.floatingBarVisible })
    }
}

@Suite("打不开的图片：标题栏变灰（UI-110、UI-112、UI-114，画板 553）")
@MainActor
struct UnreadableTitleBarTests {
    private let state = ZoomState(percent: 84, isFit: true, canZoomIn: true, canZoomOut: false)

    @Test("缩放：图标视图、没有当前项时没有；打不开时灰、不写比例；视频灰、写比例；照片能用")
    func titleZoom() {
        #expect(TitleZoom.make(grid: true, hasCurrent: true, failed: false, video: false, showsActive: true, state: state) == nil)
        #expect(TitleZoom.make(grid: false, hasCurrent: false, failed: false, video: false, showsActive: true, state: state) == nil)
        #expect(TitleZoom.make(grid: false, hasCurrent: true, failed: true, video: false, showsActive: true, state: nil) == .disabled(percent: nil))
        #expect(TitleZoom.make(grid: false, hasCurrent: true, failed: true, video: false, showsActive: true, state: state) == .disabled(percent: nil))
        #expect(TitleZoom.make(grid: false, hasCurrent: true, failed: false, video: true, showsActive: true, state: state) == .disabled(percent: 84))
        #expect(TitleZoom.make(grid: false, hasCurrent: true, failed: false, video: false, showsActive: true, state: state) == .active(state))
        // 临时查看 RAW 换画面那一下不显示（v0.7 PR12）
        #expect(TitleZoom.make(grid: false, hasCurrent: true, failed: false, video: false, showsActive: false, state: state) == nil)
        #expect(TitleZoom.disabled(percent: 84).state == nil && !TitleZoom.disabled(percent: 84).isEnabled)
        #expect(TitleZoom.active(state).isEnabled)
    }

    @Test("灰的按钮 32% 不透明（UI-114）")
    func dimmedOpacity() {
        #expect(ToolButton.disabledOpacity == 0.32)
    }

    @Test("打不开的图片按 I 不开信息面板；已经开着的照样能关；换到能打开的图片后能开")
    func infoBlocked() async throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "broken.jpg"]))
        m.select(try #require(m.items.firstIndex { $0.name == "broken.jpg" }))
        #expect(await T5.waitFor { m.failure != nil })
        #expect(m.infoOpenBlocked)
        m.setInfoVisible(true)
        #expect(!m.infoVisible)
        m.select(try #require(m.items.firstIndex { $0.name == "aurora.jpg" }))
        #expect(await T5.waitFor { m.failure == nil })
        #expect(!m.infoOpenBlocked)
        m.setInfoVisible(true)
        #expect(m.infoVisible)
        // 面板开着时换到打不开的图片：面板留着，能关
        m.select(try #require(m.items.firstIndex { $0.name == "broken.jpg" }))
        #expect(await T5.waitFor { m.failure != nil })
        #expect(m.infoVisible)
        m.setInfoVisible(false)
        #expect(!m.infoVisible)
    }
}

@Suite("路径菜单开着时的键（GO-92，规格 7.15 第 15 项）", .serialized)
@MainActor
struct PathMenuOpenKeyTests {
    @MainActor private final class Box { var menus: [NSMenu] = [] }

    @Test("执行了一个键（⌃⌘S 等）后关掉开着的路径菜单；没开时什么也不做")
    func closesAfterKey() {
        let saved = PathMenu.closeMenu
        defer { PathMenu.closeMenu = saved }
        let box = Box()
        PathMenu.closeMenu = { box.menus.append($0) }
        PathMenu.closeIfOpen()
        #expect(box.menus.isEmpty)
        let menu = NSMenu()
        let closer = PathMenu.began(menu)
        PathMenu.closeIfOpen()
        #expect(box.menus.count == 1 && box.menus.first === menu)
        // 只关一次
        PathMenu.closeIfOpen()
        #expect(box.menus.count == 1)
        PathMenu.ended(menu, closer)
        #expect(PathMenu.openMenu == nil)
    }

    @Test("菜单栏的项发了动作就关；路径菜单自己的项（和子菜单）发的不管；菜单关掉后不再听")
    func closesOnOtherMenuAction() {
        let saved = PathMenu.closeMenu
        defer { PathMenu.closeMenu = saved }
        let box = Box()
        PathMenu.closeMenu = { box.menus.append($0) }
        let menu = NSMenu()
        let sub = NSMenu()
        let holder = NSMenuItem(title: "a", action: nil, keyEquivalent: "")
        menu.addItem(holder)
        menu.setSubmenu(sub, for: holder)
        let closer = PathMenu.began(menu)
        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: menu)
        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: sub)
        #expect(box.menus.isEmpty)
        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: NSMenu())
        #expect(box.menus.count == 1 && box.menus.first === menu)
        PathMenu.ended(menu, closer)
        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: NSMenu())
        #expect(box.menus.count == 1)
    }

    @Test("菜单里照样写着四个键（GO-80）：⌘↑、⌥⌘↑、⌥⌘↓ 带方向键，菜单开着时由菜单自己吃掉；⌃⌘S 不带方向键")
    func shortcutsShown() throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg"]))
        let folder = try #require(ToolbarFolder(m))
        m.toggleFilterPanel()
        #expect(m.filterPanelOpen)
        #expect(m.pathMenuWillOpen())
        #expect(!m.filterPanelOpen)
        let content = try #require(m.pathMenuContent)
        #expect(folder.path == content.current.url.path && folder.name == content.current.name)
        #expect(folder.parentName == content.ancestors.first?.name)
        let items = PathMenu.make(content) { _ in }.items
        func item(_ title: String) -> NSMenuItem? { items.first { $0.title == title } }
        let arrows = Set([NSUpArrowFunctionKey, NSDownArrowFunctionKey].compactMap(UnicodeScalar.init).map(String.init))
        let first = try #require(content.ancestors.first)
        let parent = try #require(item(PathMenu.shortened(first.name)))
        let previous = try #require(item(String(localized: "上一个文件夹")))
        let next = try #require(item(String(localized: "下一个文件夹")))
        for (menuItem, key) in [(parent, content.keys.parent), (previous, content.keys.previous), (next, content.keys.next)] {
            let key = try #require(key)
            #expect(menuItem.keyEquivalent == key.key && menuItem.keyEquivalentModifierMask == key.modifierMask)
            #expect(arrows.contains(key.key))
        }
        if content.showsSidebarItem, let sidebar = content.keys.sidebar {
            let menuItem = try #require(item(String(localized: "显示文件夹边栏")))
            #expect(menuItem.keyEquivalent == sidebar.key && menuItem.keyEquivalentModifierMask == sidebar.modifierMask)
            #expect(!arrows.contains(sidebar.key))
        }
    }
}

@Suite("筛选面板的高度（UI-115，画板 548）")
@MainActor
struct FilterPanelHeightTests {
    @Test("面板最低离窗口底 12；中间分组最多 420，至少留 60")
    func limit() {
        #expect(RootView.filterPanelBottomGap == 12)
        #expect(FilterPanel.sectionsLimit(maxHeight: nil, fixed: 160, cap: 420) == 420)
        #expect(FilterPanel.sectionsLimit(maxHeight: 1000, fixed: 160, cap: 420) == 420)
        // 640 × 472：472 − 52 − 12 = 408，固定的部分 160，中间 248
        #expect(FilterPanel.sectionsLimit(maxHeight: 408, fixed: 160, cap: 420) == 248)
        #expect(FilterPanel.sectionsLimit(maxHeight: 150, fixed: 160, cap: 420) == 60)
    }

    @Test("底部 22 的渐隐只在没滚到底时有")
    func fade() {
        #expect(FilterPanel.bottomFade == 22)
        #expect(FilterPanel.showsBottomFade(offset: 0, contentHeight: 500, viewport: 248))
        #expect(FilterPanel.showsBottomFade(offset: 250, contentHeight: 500, viewport: 248))
        #expect(!FilterPanel.showsBottomFade(offset: 252, contentHeight: 500, viewport: 248))
        #expect(!FilterPanel.showsBottomFade(offset: 0, contentHeight: 200, viewport: 248))
    }
}
