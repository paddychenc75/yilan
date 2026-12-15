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
        #expect(TopBarTier.leftEdge(sidebarDocked: true, sidebarMargin: 8) == 58)
        #expect(Theme.sidebarMargin + TopBarTier.dockedLeading == 16)
        #expect(TopBarTier.leftEdge(sidebarDocked: false) == 134)
        #expect(TopBarTier.leftEdge == 134)
        var w = TopBarWidths()
        w.sidebarDocked = true
        #expect(TopBarTier.leftEdge(w) == 58)
        w.viewSwitch = 72
        #expect(TopBarTier.leftEdge(w) == 58 + 2 + 72 + TopBarTier.switchGap)
    }

    @Test("macOS 15 边栏贴边、不留空：停靠时边栏按钮离边栏也是 16，左边 66 = 16 + 36 + 14，左箭头左移 4 和按钮对齐（SB-24，负责人 2026-12-15 定）")
    func leftEdgeMacOS15() {
        // macOS 26：边栏玻璃右边自己留 8（Theme.sidebarMargin），顶部栏再空 8
        #expect(TopBarTier.dockedLeading(sidebarMargin: 8) == 8)
        #expect(TopBarTier.dockedArrowShift(sidebarMargin: 8) == 12)
        // macOS 15：边栏贴窗口边、满高，右边不留空，顶部栏自己空 16
        #expect(TopBarTier.dockedLeading(sidebarMargin: 0) == 16)
        #expect(TopBarTier.leftEdge(sidebarDocked: true, sidebarMargin: 0) == 66)
        #expect(TopBarTier.dockedArrowShift(sidebarMargin: 0) == 4)
        // 两个系统上按钮离边栏一样远；箭头左边（看图区左边 20 − 左移）和按钮左边对齐
        for margin: CGFloat in [0, 8] {
            #expect(margin + TopBarTier.dockedLeading(sidebarMargin: margin) == 16)
            #expect(TopBarTier.barLeading - TopBarTier.dockedArrowShift(sidebarMargin: margin) == TopBarTier.dockedLeading(sidebarMargin: margin))
        }
        // 收起时和系统无关
        #expect(TopBarTier.leftEdge(sidebarDocked: false, sidebarMargin: 0) == 134)
        // 本机系统用的就是 Theme.sidebarMargin 对应的那一套
        #expect(TopBarTier.dockedLeading == TopBarTier.dockedLeading(sidebarMargin: Theme.sidebarMargin))
        #expect(Theme.sidebarMargin == (Theme.sidebarFloats ? 8 : 0))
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
