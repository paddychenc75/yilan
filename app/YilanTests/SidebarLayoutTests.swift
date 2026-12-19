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

    @Test("1280 宽、默认宽度：停靠，看图区那一层 1048、看图区 1016（SB-05、SB-06、SB-196）")
    func docked1280() {
        let p = decide(1280)
        #expect(p.state == .docked)
        #expect(p.inset == 232)
        #expect(1280 - p.inset == 1048)
        #expect(p.shown && p.docked)
        let stage = StageFrame.make(windowWidth: 1280, presentation: p)
        #expect(stage.minX == 248 && stage.maxX == 1264 && stage.width == 1016)
    }

    @Test("看图区（窗口宽 − 边栏宽 − 32）不到 720 自动收起；信息面板开着时界限是 1000（SB-38 至 SB-41，通栏 984 / 1264）")
    func autoCollapse() {
        #expect(decide(984).state == .docked)          // 984 − 232 − 32 = 720
        #expect(decide(983).state == .hiddenAuto)
        #expect(decide(1264, info: true).state == .docked)
        #expect(decide(1263, info: true).state == .hiddenAuto)
        // 默认 1280 × 800 两个都开也不收（SB-40）
        #expect(decide(1280, info: true).state == .docked)
        // 拉宽回来自动回来（SB-41）
        #expect(decide(983).state == .hiddenAuto && decide(984).state == .docked)
        // 拖宽到 360：界限跟着变
        #expect(decide(1112, width: 360).state == .docked)
        #expect(decide(1111, width: 360).state == .hiddenAuto)
        // 640 宽（最窄窗口）
        #expect(decide(640).state == .hiddenAuto)
        #expect(decide(640).inset == 0)
    }

    @Test("用户收起的永远不自动打开；自动收起不改用户的选择（SB-42、SB-43）")
    func userChoice() {
        let hidden = decide(1600, user: false)
        #expect(hidden.state == .hiddenByUser)
        #expect(hidden.inset == 0)
        #expect(!hidden.shown && !hidden.docked)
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
        #expect(!p.docked)
        #expect(p.width == 232)
        // 拉宽到放得下：变回停靠，浮出自然没了（SB-47）
        let wide = decide(1280, overlay: true)
        #expect(wide.state == .docked && !wide.overlay)
        // v0.8 第二轮（UI-03）：窄窗里不管用户选的是什么，点边栏按钮就浮出
        #expect(decide(800, user: false, overlay: true).overlay)
        #expect(decide(800, user: false, overlay: true).state == .hiddenAuto)
        // 拉宽到放得下：回到用户原来的选择（UI-07）
        #expect(decide(1280, user: false, overlay: true).state == .hiddenByUser)
        #expect(!decide(1280, user: false, overlay: true).overlay)
    }

    @Test("铺满 / 全屏 / 幻灯片 / 编辑：不显示，退出后回到原样（SB-31、SB-32）")
    func suppressed() {
        let p = decide(1600, suppressed: true, overlay: true)
        #expect(p.state == .suppressed)
        #expect(!p.visible && p.inset == 0)
        #expect(decide(1600, suppressed: false).state == .docked)
        #expect(decide(1600, user: false, suppressed: false).state == .hiddenByUser)
    }

    @Test("左上角一组位置写死：红绿灯 20、边栏按钮 86（34 宽）、视图切换 132，开关边栏都一样（SB-195、UI-21）")
    func leadingGroup() {
        #expect(TopBarTier.barLeading == 20)
        #expect(TopBarTier.sidebarButtonX == 86 && TopBarTier.sidebarButtonWidth == 34)
        #expect(TopBarTier.viewSwitchX == 132)
        // 红绿灯 20–72，隔 14 是按钮，再隔 12 是视图切换
        #expect(TopBarTier.barLeading + 52 + TopBarTier.gap == TopBarTier.sidebarButtonX)
        #expect(TopBarTier.sidebarButtonX + TopBarTier.sidebarButtonWidth + TopBarTier.switchGap == TopBarTier.viewSwitchX)
        #expect(SidebarToggleButton.size == 34)
        // 没有视图切换时左缘 86 + 34 + 12 = 132；有视图切换时跟在它后面 12
        #expect(TopBarTier.leftEdge == 132)
        var w = TopBarWidths()
        #expect(TopBarTier.leftEdge(w) == 132)
        w.viewSwitch = 72
        #expect(TopBarTier.leftEdge(w) == 132 + 72 + TopBarTier.switchGap)
    }

    @Test("边栏：停靠时贴窗口左边、通顶通底；浮出时左 12、上 54、下 12，最宽 310，圆角 17，后面压暗约 27%（UI-40、UI-41、VP-24）")
    func glassGeometry() {
        let docked = SidebarGlassGeometry(width: 232, windowHeight: 800)
        #expect(docked.frame == CGRect(x: 0, y: 0, width: 232, height: 800))
        #expect(docked.contentInsets.top == SidebarGlassGeometry.dockedContentTop)
        let floating = SidebarGlassGeometry(width: 232, windowHeight: 660, floating: true)
        #expect(floating.frame == CGRect(x: 12, y: 54, width: 232, height: 594))
        #expect(SidebarGlassGeometry(width: 360, windowHeight: 660, floating: true).frame.width == 310)
        #expect(Theme.sidebarGlassRadius == 17)
        #expect(Theme.sidebarGlassTop == 54)
        #expect(abs(SidebarGlassGeometry.overlayDim - 0x44 / 255.0) < 0.001)
    }
}

@Suite("边栏缩进：宽 214 以上每层 14，更窄每层 10，最多 6 层（UI-42）")
struct SidebarIndentTests {
    @Test("每层的缩进跟边栏宽走；到第 6 层封顶，第 7 层起和第 6 层对齐")
    func cap() {
        #expect(SidebarIndent.perLevel(sidebarWidth: 232) == 14)
        #expect(SidebarIndent.perLevel(sidebarWidth: 214) == 14)
        #expect(SidebarIndent.perLevel(sidebarWidth: 213) == 10)
        #expect(SidebarIndent.perLevel(sidebarWidth: 180) == 10)
        #expect(SidebarIndent.maxLevels == 6)
        #expect(SidebarIndent.indent(level: 0) == 0)
        #expect(SidebarIndent.indent(level: 1) == 14)
        #expect(SidebarIndent.indent(level: 6) == 84)
        #expect(SidebarIndent.indent(level: 6, perLevel: 10) == 60)
        for level in 7...30 { #expect(SidebarIndent.indent(level: level) == 84, "第 \(level) 层") }
        #expect(SidebarIndent.indent(level: -1) == 0)
    }

    @Test("一行里的位置（UI-42，画板 542、550）：左边空 2 + 缩进，三角 18 宽，图标在格子里 +2，名字 +28，右边至少 8")
    @MainActor
    func rowGeometry() {
        #expect(SidebarOutlineView.rowPitch == 32)
        #expect(SidebarOutlineView.triangleX(level: 0) == 2)
        #expect(SidebarOutlineView.cellX(level: 0) == 20)
        #expect(SidebarOutlineView.iconX(level: 0) == 22)
        #expect(SidebarOutlineView.cellX(level: 0) + SidebarFolderCell.nameLeading == 48)
        #expect(SidebarOutlineView.triangleX(level: 3) == 44)   // 2 + 3 × 14
        #expect(SidebarOutlineView.triangleX(level: 3, perLevel: 10) == 32)
        // 第 7 层起和第 6 层对齐
        #expect(SidebarOutlineView.iconX(level: 14) == SidebarOutlineView.iconX(level: 6))
        #expect(SidebarFolderCell.iconSize == 18 && SidebarFolderCell.trailing == 8)
        #expect(SidebarHeaderCell.firstHeight == 25 && SidebarHeaderCell.laterHeight == 44)
    }
}
