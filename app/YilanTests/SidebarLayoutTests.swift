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

    @Test("左上角一组位置写死：红绿灯 20、边栏按钮 86（32 宽）、视图切换 132，开关边栏都一样（SB-195、SB-24）")
    func leadingGroup() {
        #expect(TopBarTier.barLeading == 20)
        #expect(TopBarTier.sidebarButtonX == 86 && TopBarTier.sidebarButtonWidth == 32)
        #expect(TopBarTier.viewSwitchX == 132)
        // 红绿灯 20–72，隔 14 是按钮，再隔 14 是视图切换
        #expect(TopBarTier.barLeading + 52 + TopBarTier.gap == TopBarTier.sidebarButtonX)
        #expect(TopBarTier.sidebarButtonX + TopBarTier.sidebarButtonWidth + TopBarTier.gap == TopBarTier.viewSwitchX)
        #expect(SidebarToggleButton.size == 32)
        // 收起时中间一组靠左的左缘：84 + 32 + 14 = 130；有视图切换时跟在它后面 12
        #expect(TopBarTier.leftEdge == 130)
        var w = TopBarWidths()
        #expect(TopBarTier.leftEdge(w) == 130)
        w.viewSwitch = 72
        #expect(TopBarTier.leftEdge(w) == 132 + 72 + TopBarTier.switchGap)
    }

    @Test("边栏玻璃：左 16、上 64、下 16，宽 = 边栏宽 − 16，圆角 20；浮出时压暗 30%（SB-03、SB-07、SB-45）")
    func glassGeometry() {
        let g = SidebarGlassGeometry(width: 232, windowHeight: 800)
        #expect(g.frame == CGRect(x: 16, y: 64, width: 216, height: 720))
        #expect(g.frame.maxY == 784)
        #expect(SidebarGlassGeometry(width: 180, windowHeight: 800).frame.width == 164)
        #expect(SidebarGlassGeometry(width: 360, windowHeight: 800).frame.maxX == 360)
        #expect(Theme.sidebarGlassRadius == 20)
        #expect(Theme.sidebarGlassTop == Theme.imageInsetTop)
        #expect(SidebarGlassGeometry.overlayDim == 0.30)
    }
}

@Suite("边栏缩进每层 10、最多 6 层（SB-12、SB-184，2026-12-15 通栏）")
struct SidebarIndentTests {
    @Test("每层 10，到第 6 层（60）封顶；第 7 层起不再往右缩，和第 6 层对齐")
    func cap() {
        #expect(SidebarIndent.perLevel == 10)
        #expect(SidebarIndent.maxLevels == 6)
        #expect(SidebarIndent.indent(level: 0) == 0)
        #expect(SidebarIndent.indent(level: 1) == 10)
        #expect(SidebarIndent.indent(level: 6) == 60)
        for level in 7...30 { #expect(SidebarIndent.indent(level: level) == 60, "第 \(level) 层") }
        #expect(SidebarIndent.indent(level: 20) == SidebarIndent.indent(level: 6))
        #expect(SidebarIndent.indent(level: -1) == 0)
    }

    @Test("系统按层级多缩的部分挪回来：6 层以内不挪；更深的每层挪 10；文件夹行和它下面的说明行挪得一样多（不错位）")
    func overflow() {
        for level in 0...6 { #expect(SidebarIndent.overflow(level: level, isNote: false) == 0) }
        #expect(SidebarIndent.overflow(level: 7, isNote: false) == 10)
        #expect(SidebarIndent.overflow(level: 20, isNote: false) == CGFloat(14 * 10))
        for level in 0...30 {
            let system = CGFloat(level) * SidebarIndent.perLevel
            #expect(system - SidebarIndent.overflow(level: level, isNote: false) == SidebarIndent.indent(level: level))
            let note = CGFloat(level + 1) * SidebarIndent.perLevel - SidebarIndent.overflow(level: level + 1, isNote: true)
            #expect(note == SidebarIndent.indent(level: level) + SidebarIndent.perLevel, "第 \(level) 层的说明行")
        }
    }

    @Test("一行里的位置（SB-02、SB-209，画板 517、539）：三角在行背景左边 6 + 缩进、宽 12；图标再往右 6、名字在图标后 6；说明行的字和上一行图标对齐")
    @MainActor
    func rowGeometry() {
        #expect(SidebarOutlineView.rowPitch == 29)
        #expect(SidebarOutlineView.triangleX(level: 0) == 6)
        #expect(SidebarOutlineView.cellX(level: 0) == 18)
        #expect(SidebarOutlineView.iconX(level: 0) == 24)
        #expect(SidebarOutlineView.cellX(level: 0) + SidebarFolderCell.nameLeading == 46)
        #expect(SidebarOutlineView.triangleX(level: 3) == 36)
        #expect(SidebarOutlineView.iconX(level: 6) == 84)
        // 第 7 层起和第 6 层对齐
        #expect(SidebarOutlineView.iconX(level: 14) == SidebarOutlineView.iconX(level: 6))
        // 默认宽度 232：玻璃 216、左右内边距 8，行背景 200；第 0 层名字能用 200 − 46 − 6 ≈ 148（设计稿“约 146”）
        #expect(200 - (SidebarOutlineView.cellX(level: 0) + SidebarFolderCell.nameLeading) - SidebarFolderCell.trailing == 148)
        #expect(SidebarHeaderCell.firstHeight == 20 && SidebarHeaderCell.laterHeight == 32)
    }
}
