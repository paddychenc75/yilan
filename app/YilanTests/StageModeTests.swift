import AppKit
import Foundation
import Testing
@testable import Yilan

/// 铺满窗口的开关和形态（v0.7 VX-21 至 VX-35、VX-48 至 VX-62、VX-94、VX-96；技术方案第二部分 3.1）
@Suite("铺满窗口：形态、开关、入口、自动退出")
@MainActor
struct StageModeTests {
    private let files = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "river.mp4", "IMG_2052.jpg"]

    private func model(_ names: [String]? = nil, settings: AppSettings? = nil) throws -> BrowserModel {
        try T5.model(try MetaFixtures.copy(names ?? files), settings: settings)
    }

    private func key(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = [], repeat isRepeat: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                      isARepeat: isRepeat, keyCode: code))
    }

    @Test("VX-21：默认关，平时的布局")
    func defaultOff() throws {
        let m = try model()
        #expect(m.fillWindow == false)
        #expect(m.stageMode == .normal)
        #expect(m.fillMenuTitle == String(localized: "铺满窗口"))
    }

    @Test("形态的真值表：开关 × 全屏 × 视图 × 当前文件 × 幻灯片")
    func truthTable() throws {
        let m = try model()
        m.fillWindow = true
        #expect(m.stageMode == .fill)
        // 全屏优先
        m.isFullScreen = true
        #expect(m.stageMode == .fullScreen)
        m.isFullScreen = false
        // 图标视图不铺满
        m.viewMode = .grid
        #expect(m.stageMode == .normal)
        m.viewMode = .gallery
        // 幻灯片：开关关着也是铺满，开关不动（VX-28）
        m.fillWindow = false
        m.slideshow = SlideshowSession()
        #expect(m.stageMode == .fill)
        #expect(m.fillWindow == false)
        #expect(m.settings.fillWindow == false)
        m.slideshow = nil
        #expect(m.stageMode == .normal)
    }

    @Test("VX-35：空文件夹不按铺满显示，开关不变")
    func emptyFolder() throws {
        let m = try model([])
        m.fillWindow = true
        #expect(m.current == nil)
        #expect(m.stageMode == .normal)
        #expect(m.fillWindow)
        #expect(!m.canToggleFillWindow)
    }

    @Test("VX-34：出错卡片仍然铺满（形态不看 failure）")
    func failureStillFills() throws {
        let m = try model(["broken.jpg", "aurora.jpg"])
        m.fillWindow = true
        m.select(try #require(m.items.firstIndex { $0.name == "broken.jpg" }))
        #expect(m.current?.name == "broken.jpg")
        #expect(m.stageMode == .fill)
    }

    @Test("VX-26：按 10 次右方向键、视频暂停、播完后都仍然铺满")
    func keepsFilling() async throws {
        let m = try model()
        m.toggleFillWindow()
        for _ in 0..<10 {
            m.step(1)
            #expect(m.stageMode == .fill)
        }
        // 切到视频，暂停，再模拟播完（跳到结尾）
        if let i = m.items.firstIndex(where: { $0.kind == .video }) { m.select(i) }
        #expect(m.current?.kind == .video)
        m.video.pause()
        #expect(m.stageMode == .fill)
        m.video.seek(to: 1_000, precise: false)
        #expect(m.stageMode == .fill)
        #expect(m.fillWindow)
    }

    @Test("VX-31、VX-32：铺满期间按 T 记下状态，退出后按最后一次；进入前收起的退出后仍收起")
    func stripDuringFill() throws {
        let m = try model()
        m.stripVisible = false
        m.toggleFillWindow()
        #expect(m.stripVisible == false)
        m.toggleFillWindow()
        #expect(m.stageMode == .normal)
        #expect(m.stripVisible == false)
        // 铺满期间按 T
        m.toggleFillWindow()
        #expect(m.handleKey(try key(17, "t")))
        #expect(m.stripVisible == true)
        #expect(m.stageMode == .fill)
        m.toggleFillWindow()
        #expect(m.stripVisible == true)
    }

    @Test("VX-48：⇧F 进入、再按一次退出；按住不放的重复不算；F 仍是全屏（不碰开关）")
    func shiftF() throws {
        let m = try model()
        #expect(m.handleKey(try key(3, "F", .shift)))
        #expect(m.fillWindow && m.stageMode == .fill)
        #expect(m.fillMenuTitle == String(localized: "退出铺满窗口"))
        #expect(m.handleKey(try key(3, "F", .shift, repeat: true)))
        #expect(m.fillWindow)
        #expect(m.handleKey(try key(3, "F", .shift)))
        #expect(!m.fillWindow && m.stageMode == .normal)
        #expect(m.keymapStore.match(3, [.shift])?.action == .fillWindow)
        #expect(m.keymapStore.match(3, [])?.action == .fullScreen)
    }

    @Test("VX-49、VA5-35：弹窗、全屏和放映中不能开关；网格 ⇧F 临览焦点项")
    func availability() async throws {
        let m = try model()
        #expect(m.canToggleFillWindow)
        m.requestDelete()
        #expect(m.pendingDelete != nil)
        #expect(!m.canToggleFillWindow)
        m.toggleFillWindow()
        #expect(!m.fillWindow)
        m.cancelDelete()
        m.slideshow = SlideshowSession()
        #expect(!m.canToggleFillWindow)
        m.slideshow = nil
        m.isFullScreen = true
        #expect(!m.canToggleFillWindow)
        #expect(m.handleKey(try key(3, "F", .shift)))
        #expect(!m.fillWindow)
        m.isFullScreen = false
        // VA4-14：网格本身没有铺满开关，⇧F 先临时打开焦点项。
        m.setViewMode(.grid)
        m.beginPicking()
        let first = m.itemURLs[0]
        let focus = m.itemURLs[2]
        m.changeVisiblePicks(Set(m.itemURLs.prefix(2)))
        m.moveGridFocus(.single(focus))
        let saved = m.grid
        #expect(!m.canToggleFillWindow && saved.selection.contains(first))
        #expect(m.handleKey(try key(3, "F", .shift)))
        #expect(m.fillWindow && !m.isGrid && m.current?.url == focus)
        #expect(m.presentationSelection == saved.selection)
        #expect(m.handleEscapeInGallery() && !m.fillWindow)
        #expect(m.handleEscapeInGallery() && m.isGrid)
        #expect(m.grid == saved && m.isPicking)
        #expect(m.handleKey(try key(3, "f")))
        #expect(!m.isGrid && m.current?.url == focus && m.previewSelection == saved)
        m.returnToGrid()
        #expect(m.grid == saved)
    }

    @Test("VX-50、VX-62、VX-96：全屏时按开关写菜单文字，进出全屏不改开关")
    func fullScreenKeepsSwitch() throws {
        let m = try model()
        m.toggleFillWindow()
        m.isFullScreen = true
        #expect(m.stageMode == .fullScreen)
        #expect(!m.canToggleFillWindow)
        #expect(m.fillMenuTitle == String(localized: "退出铺满窗口"))
        m.isFullScreen = false
        #expect(m.stageMode == .fill)
        #expect(m.fillWindow)
    }

    @Test("VX-57：铺满时切到图标视图等于关掉开关，再进大图是平时的布局")
    func gridTurnsOff() throws {
        let m = try model()
        m.toggleFillWindow()
        m.setViewMode(.grid)
        #expect(!m.fillWindow)
        m.setViewMode(.gallery)
        #expect(m.stageMode == .normal)
        // 按 G
        m.toggleFillWindow()
        #expect(m.handleKey(try key(5, "g")))
        #expect(m.isGrid && !m.fillWindow)
    }

    @Test("VX-53：Esc 先关信息面板，再退出铺满；全屏时没有退出铺满这一步（VX-55）")
    func escapeOrder() throws {
        let m = try model()
        m.toggleFillWindow()
        m.setInfoVisible(true)
        #expect(m.handleEscapeInGallery())
        #expect(!m.infoVisible && m.fillWindow)
        #expect(m.handleEscapeInGallery())
        #expect(!m.fillWindow)
        #expect(!m.handleEscapeInGallery())
        // 全屏：Esc 不动开关
        m.toggleFillWindow()
        m.isFullScreen = true
        _ = m.handleEscapeInGallery()
        #expect(m.fillWindow)
    }

    @Test("VX-27：开关记在设置里，新建设置读回仍是开的；幻灯片带来的铺满不写（VX-28）")
    func persists() throws {
        let suite = T5.suite()
        let settings = AppSettings(defaults: suite.defaults)
        let m = try model(settings: settings)
        m.toggleFillWindow()
        #expect(AppSettings(defaults: suite.defaults).fillWindow == true)
        m.toggleFillWindow()
        m.slideshow = SlideshowSession()
        #expect(m.stageMode == .fill)
        #expect(AppSettings(defaults: suite.defaults).fillWindow == false)
    }

    // 阶段 5 设计稿对照（画板 470）：「显示」菜单只有一个「进入全屏幕」
    @Test("设计稿 470：关掉系统往「显示」菜单自动加的「进入全屏幕」（只留自己带 F 的那一项）")
    func noSystemFullScreenItem() {
        #expect(UserDefaults.standard.object(forKey: "NSFullScreenMenuItemEverywhere") as? Bool == false)
    }
}
