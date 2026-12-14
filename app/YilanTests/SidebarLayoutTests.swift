import CoreGraphics
import Testing
@testable import Yilan

// v0.8 边栏的停靠、自动收起、临时浮出（SidebarLayout.decide，技术方案第二部分做法 A3）和顶部栏左边（SB-07、SB-20、SB-22 至 SB-49）

private func decide(_ window: CGFloat, width: CGFloat = 232, user: Bool = true, info: Bool = false,
                    suppressed: Bool = false, overlay: Bool = false) -> SidebarPresentation {
    SidebarLayout.decide(.init(windowWidth: window, width: width, userWantsVisible: user, infoPanelOpen: info,
                               suppressed: suppressed, overlayRequested: overlay))
}

@Suite("边栏：停靠、自动收起、临时浮出")
struct SidebarLayoutTests {
    @Test("宽度夹在 180–360，存着的越界或没有按 232（SB-07、SB-09）")
    func widthClamp() {
        #expect(SidebarLayout.clampWidth(100) == 180)
        #expect(SidebarLayout.clampWidth(500) == 360)
        #expect(SidebarLayout.clampWidth(250) == 250)
        #expect(SidebarLayout.clampWidth(.nan) == 232)
        #expect(SidebarLayout.storedWidth(nil) == 232)
        #expect(SidebarLayout.storedWidth(100) == 232)
        #expect(SidebarLayout.storedWidth(400) == 232)
        #expect(SidebarLayout.storedWidth(300) == 300)
    }

    @Test("1280 宽、默认宽度：停靠，右边 1048（SB-05、SB-06）")
    func docked1280() {
        let p = decide(1280)
        #expect(p.state == .docked)
        #expect(p.inset == 232)
        #expect(1280 - p.inset == 1048)
        #expect(p.shown && p.topBarDocked)
    }

    @Test("右边不到 720 自动收起；信息面板开着时界限是 1000（SB-38、SB-39）")
    func autoCollapse() {
        #expect(decide(952).state == .docked)          // 952 − 232 = 720
        #expect(decide(951).state == .hiddenAuto)
        #expect(decide(1232, info: true).state == .docked)
        #expect(decide(1231, info: true).state == .hiddenAuto)
        // 拖宽到 360：界限跟着变
        #expect(decide(1080, width: 360).state == .docked)
        #expect(decide(1079, width: 360).state == .hiddenAuto)
        // 640 宽（最窄窗口）
        #expect(decide(640).state == .hiddenAuto)
        #expect(decide(640).inset == 0)
    }

    @Test("用户收起的永远不自动打开；自动收起不改用户的选择（SB-42、SB-43）")
    func userChoice() {
        let hidden = decide(1600, user: false)
        #expect(hidden.state == .hiddenByUser)
        #expect(hidden.inset == 0)
        #expect(!hidden.shown && !hidden.topBarDocked)
        // 窄了自动收起，拉宽回来又停靠（用户的选择一直是“显示”）
        #expect(decide(800).state == .hiddenAuto)
        #expect(decide(1280).state == .docked)
    }

    @Test("自动收起时临时浮出：盖在照片上，看图区不让（SB-45、SB-46、SB-49）")
    func overlay() {
        let p = decide(800, overlay: true)
        #expect(p.state == .hiddenAuto)
        #expect(p.overlay && p.visible && p.shown)
        #expect(p.inset == 0)
        #expect(!p.topBarDocked)
        #expect(p.width == 232)
        // 拉宽到放得下：变回停靠，浮出自然没了（SB-47）
        let wide = decide(1280, overlay: true)
        #expect(wide.state == .docked && !wide.overlay)
        // 用户收起时不浮出
        #expect(!decide(800, user: false, overlay: true).overlay)
    }

    @Test("铺满 / 全屏 / 幻灯片 / 编辑：不显示，退出后回到原样（SB-31、SB-32）")
    func suppressed() {
        let p = decide(1600, suppressed: true, overlay: true)
        #expect(p.state == .suppressed)
        #expect(!p.visible && p.inset == 0)
        #expect(decide(1600, suppressed: false).state == .docked)
        #expect(decide(1600, user: false, suppressed: false).state == .hiddenByUser)
    }

    @Test("顶部栏左边：停靠 58 = 8 + 36 + 14（边栏按钮离边栏玻璃 16，负责人 2026-12-14 定），收起 134 = 84 + 36 + 14（SB-24）")
    func leftEdge() {
        #expect(TopBarTier.leftEdge(sidebarDocked: true) == 58)
        #expect(Theme.sidebarMargin + TopBarTier.dockedLeading == 16)
        #expect(TopBarTier.leftEdge(sidebarDocked: false) == 134)
        #expect(TopBarTier.leftEdge == 134)
        var w = TopBarWidths()
        w.sidebarDocked = true
        #expect(TopBarTier.leftEdge(w) == 58)
        w.viewSwitch = 72
        #expect(TopBarTier.leftEdge(w) == 58 + 2 + 72 + TopBarTier.switchGap)
    }
}
