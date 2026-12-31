import AppKit
import Foundation
import Testing
@testable import Yilan

/// 铺满、全屏时鼠标到边缘叫出顶部栏和缩略图栏（v0.7 VX-63 至 VX-71、VX-22、VX-25；技术方案第二部分 3.4）
@Suite("边缘唤出：感应范围、收回、钉住、移出窗口")
@MainActor
struct EdgeRevealTests {
    private let h: CGFloat = 800
    private let files = ["aurora.jpg", "broken.jpg", "gears.gif", "mountains.svg", "river.mp4"]

    private func model(fill: Bool = true) throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(files))
        if fill { m.toggleFillWindow() }
        return m
    }

    private func show(_ m: BrowserModel, _ name: String) throws {
        m.select(try #require(m.items.firstIndex { $0.name == name }))
        #expect(m.current?.name == name)
    }

    /// 鼠标离窗口底边 d
    private func bottom(_ m: BrowserModel, _ d: CGFloat) { m.edgeMouseMoved(yFromTop: h - d, height: h) }

    @Test("感应范围的数：顶部铺满 56 / 全屏 2、离开 86；底部能播放的视频 12、其余 120、离开 120 后 1 秒")
    func zones() {
        #expect(EdgeZones.topEnter(.fill) == 56)
        #expect(EdgeZones.topEnter(.fullScreen) == 2)
        #expect(EdgeZones.topExit == 86)
        #expect(EdgeZones.bottomEnter(hasVideoBar: true) == 12)
        #expect(EdgeZones.bottomEnter(hasVideoBar: false) == 120)
        #expect(EdgeZones.bottomExit == 120)
        #expect(EdgeZones.bottomDelay == .seconds(1))
    }

    @Test("VX-63、VX-64：铺满时进入顶部 56 出现，在 86 以内不收，离开 86 收回")
    func fillTop() throws {
        let m = try model()
        #expect(m.stageMode == .fill)
        m.edgeMouseMoved(yFromTop: 400, height: h)
        #expect(!m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 57, height: h)
        #expect(!m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 56, height: h)
        #expect(m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 86, height: h)
        #expect(m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 87, height: h)
        #expect(!m.edgeTopRevealed)
    }

    @Test("VX-71：全屏时顶部要碰到 2 以内才出现，离开 86 收回")
    func fullScreenTop() throws {
        let m = try model(fill: false)
        m.isFullScreen = true
        m.edgeMouseMoved(yFromTop: 30, height: h)
        #expect(!m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 2, height: h)
        #expect(m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 90, height: h)
        #expect(!m.edgeTopRevealed)
    }

    @Test("平时的布局里边缘唤出不起作用")
    func normalIgnored() throws {
        let m = try model(fill: false)
        m.edgeMouseMoved(yFromTop: 10, height: h)
        bottom(m, 10)
        #expect(!m.edgeTopRevealed && !m.edgeBottomRevealed && !m.edgeArrowsVisible)
    }

    @Test("VX-65：照片底部 120 以内叫出；离开 120 后 1 秒收回，期间回来不收")
    func photoBottom() async throws {
        let m = try model()
        try show(m, "aurora.jpg")
        bottom(m, 121)
        #expect(!m.edgeBottomRevealed)
        bottom(m, 120)
        #expect(m.edgeBottomRevealed)
        bottom(m, 300)
        try await Task.sleep(for: .milliseconds(400))
        bottom(m, 60)    // 1 秒内回来：不收
        try await Task.sleep(for: .milliseconds(900))
        #expect(m.edgeBottomRevealed)
        bottom(m, 300)
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.edgeBottomRevealed)
        #expect(await T5.waitFor { !m.edgeBottomRevealed })
    }

    @Test("VX-65、VX-67：能播放的视频只在底部 12 以内叫出；13–120 之间不叫出，已浮出时在 120 以内不收回")
    func videoBottom() async throws {
        let m = try model()
        try show(m, "river.mp4")
        #expect(m.currentHasVideoBar)
        for d: CGFloat in [120, 60, 39, 13] {
            bottom(m, d)
            #expect(!m.edgeBottomRevealed)
        }
        bottom(m, 12)
        #expect(m.edgeBottomRevealed)
        bottom(m, 100)   // 去点浮出来的缩略图、控制条：不收回
        try await Task.sleep(for: .milliseconds(1300))
        #expect(m.edgeBottomRevealed)
        bottom(m, 200)
        #expect(await T5.waitFor { !m.edgeBottomRevealed })
    }

    @Test("VX-65：动图、SVG、出错卡片按照片的 120 算")
    func nonVideoBottom() throws {
        let m = try model()
        for name in ["gears.gif", "mountains.svg", "broken.jpg"] {
            try show(m, name)
            m.resetEdgeReveal()
            #expect(!m.currentHasVideoBar)
            bottom(m, 100)
            #expect(m.edgeBottomRevealed, "\(name)")
        }
    }

    @Test("VX-71：全屏看能播放的视频也是 12；照片 120")
    func fullScreenBottom() throws {
        let m = try model(fill: false)
        m.isFullScreen = true
        try show(m, "river.mp4")
        bottom(m, 100)
        #expect(!m.edgeBottomRevealed)
        bottom(m, 8)
        #expect(m.edgeBottomRevealed)
        m.resetEdgeReveal()
        try show(m, "aurora.jpg")
        bottom(m, 100)
        #expect(m.edgeBottomRevealed)
    }

    @Test("1077：放映时照片和视频均不触底唤出，下沿移动不影响手动展开的底片")
    func slideshowBottom() throws {
        let m = try model(fill: false)
        defer { m.stopSlideshow(); m.video.stop() }
        m.slideshow = SlideshowSession()
        #expect(m.stageMode == .fill)
        for full in [false, true] {
            m.isFullScreen = full
            for name in ["river.mp4", "aurora.jpg"] {
                try show(m, name)
                for visible in [false, true] {
                    m.effectiveStripVisible = visible
                    for distance: CGFloat in [120, 100, 67, 16, 12, 0, 250] {
                        bottom(m, distance)
                        #expect(!m.edgeBottomRevealed)
                        #expect(m.slideshow?.stripVisible == visible)
                    }
                }
            }
        }
    }

    @Test("VX-69：铺满时用 T 收起了缩略图栏，底部什么都不浮出，控制条留在 16")
    func stripCollapsed() throws {
        let m = try model()
        m.stripVisible = false
        try show(m, "aurora.jpg")
        bottom(m, 5)
        #expect(!m.edgeBottomRevealed)
        let stripShown = m.stripVisible && m.edgeBottomRevealed
        #expect(StageLayout.floatingBarBottom(mode: m.stageMode, stripShown: stripShown) == 16)
        // 全屏照 0.6：标志照常设，但缩略图栏不画，控制条仍按 stripShown 算在 16
        m.isFullScreen = true
        bottom(m, 5)
        #expect(m.edgeBottomRevealed)
        #expect(StageLayout.floatingBarBottom(mode: m.stageMode, stripShown: m.stripVisible && m.edgeBottomRevealed) == 16)
        m.stripVisible = true
        #expect(StageLayout.floatingBarBottom(mode: m.stageMode, stripShown: m.stripVisible && m.edgeBottomRevealed) == 148)
    }

    @Test("VX-65：鼠标停在缩略图栏、控制条上不收回")
    func hoverKeeps() async throws {
        let m = try model()
        try show(m, "aurora.jpg")
        bottom(m, 50)
        m.setEdgeDockHover(true)
        bottom(m, 300)    // 例如缩略图栏上方的信息行很高的地方
        try await Task.sleep(for: .milliseconds(1300))
        #expect(m.edgeBottomRevealed)
        m.setEdgeDockHover(false)
        bottom(m, 300)
        #expect(await T5.waitFor { !m.edgeBottomRevealed })
    }

    @Test("VX-60、VX-66：筛选面板开着时顶部栏钉住；关掉后鼠标不在顶部 86 以内的立刻收回")
    func pinnedByFilterPanel() throws {
        let m = try model()
        m.toggleFilterPanel()
        #expect(m.filterPanelOpen)
        #expect(m.edgeTopPinned)
        m.edgeMouseMoved(yFromTop: 20, height: h)
        #expect(m.edgeTopRevealed)
        m.edgeMouseMoved(yFromTop: 400, height: h)
        #expect(m.edgeTopRevealed)     // 钉住，不收
        m.closeFilterPanel()
        m.edgePinsChanged()
        #expect(!m.edgeTopRevealed)
        // 面板关掉时鼠标还在顶部：不收
        m.toggleFilterPanel()
        m.edgeMouseMoved(yFromTop: 20, height: h)
        m.edgeMouseMoved(yFromTop: 70, height: h)
        m.closeFilterPanel()
        m.edgePinsChanged()
        #expect(m.edgeTopRevealed)
    }

    @Test("鼠标移出窗口：顶部没被钉住就收回，底部 1 秒后收回")
    func mouseExited() async throws {
        let m = try model()
        try show(m, "aurora.jpg")
        bottom(m, 10)
        m.edgeMouseMoved(yFromTop: 10, height: h)   // 底部已浮出，1 秒内鼠标到了顶部
        #expect(m.edgeTopRevealed && m.edgeBottomRevealed)
        m.edgeMouseExited()
        #expect(!m.edgeTopRevealed)
        #expect(m.edgeBottomRevealed)
        #expect(await T5.waitFor { !m.edgeBottomRevealed })
    }

    @Test("VX-22：铺满时箭头始终不出来；全屏时鼠标一动就出来（同 0.6）")
    func arrows() throws {
        let m = try model()
        m.edgeMouseMoved(yFromTop: 400, height: h)
        #expect(!m.edgeArrowsVisible)
        m.isFullScreen = true
        m.edgeMouseMoved(yFromTop: 400, height: h)
        #expect(m.edgeArrowsVisible)
    }

    @Test("进出铺满时边缘状态从头算")
    func resetOnToggle() throws {
        let m = try model()
        m.edgeMouseMoved(yFromTop: 10, height: h)
        #expect(m.edgeTopRevealed)
        m.toggleFillWindow()
        #expect(!m.edgeTopRevealed)
        m.toggleFillWindow()
        #expect(!m.edgeTopRevealed && !m.edgeBottomRevealed)
    }

    @Test("右键的「大图区」：铺满时没浮出来的顶部栏、缩略图栏的位置算大图区，浮出来后不算")
    func stageZones() {
        let size = CGSize(width: 1280, height: 800)
        func stage(_ y: CGFloat, top: Bool, strip: Bool) -> Bool {
            StageZones.isStage(x: 640, yFromTop: y, size: size, mode: .fill, stripShown: strip, topShown: top, infoVisible: false)
        }
        #expect(stage(20, top: false, strip: false))
        #expect(!stage(20, top: true, strip: false))
        #expect(stage(760, top: false, strip: false))
        #expect(!stage(760, top: false, strip: true))
        // 平时同 0.6
        #expect(!StageZones.isStage(x: 640, yFromTop: 20, size: size, mode: .normal, stripShown: true, topShown: true, infoVisible: false))
    }
}
