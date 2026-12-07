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

    @Test("形态的真值表：开关 × 全屏 × 视图 × 编辑 × 当前文件 × 幻灯片")
    func truthTable() throws {
        let m = try model()
        m.fillWindow = true
        #expect(m.stageMode == .fill)
        // 全屏优先
        m.isFullScreen = true
        #expect(m.stageMode == .fullScreen)
        m.isFullScreen = false
        // 编辑中不铺满
        let item = try #require(m.current)
        m.edit = EditSession(item: item, imageSize: PixelSize(width: 100, height: 80), turns: 0)
        #expect(m.stageMode == .normal)
        m.edit = nil
        #expect(m.stageMode == .fill)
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
        #expect(KeyBindings.command(for: KeyChord(.char("f"), [.shift]), in: .shared)?.command == .fillWindow)
        #expect(KeyBindings.command(for: KeyChord(.char("f"), []), in: .shared)?.command == .fullScreen)
    }

    @Test("VX-49：图标视图、编辑、全屏、确认框、幻灯片中不能开关；⇧F 没有反应")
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
        // 图标视图：⇧F 被认领但没有反应（VX-59）
        m.setViewMode(.grid)
        #expect(!m.canToggleFillWindow)
        #expect(m.handleKey(try key(3, "F", .shift)))
        #expect(!m.fillWindow)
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

    @Test("VX-58：进入编辑等于关掉开关；不能编辑的文件上按 E 开关不动")
    func editTurnsOff() async throws {
        let m = try model(["river.mp4", "aurora.jpg"])
        m.toggleFillWindow()
        m.select(try #require(m.items.firstIndex { $0.kind == .video }))
        #expect(m.current?.kind == .video)
        m.enterEdit()
        #expect(m.edit == nil)
        #expect(m.fillWindow)
        m.select(try #require(m.items.firstIndex { $0.kind == .image }))
        #expect(await T5.waitFor { m.displayed != nil && m.displayedItem == m.current })
        m.enterEdit()
        #expect(m.edit != nil)
        #expect(!m.fillWindow)
        m.cancelEdit()
        #expect(m.stageMode == .normal)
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
