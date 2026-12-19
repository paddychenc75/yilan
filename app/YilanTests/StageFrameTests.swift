import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 通栏：看图区（StageFrame）、缩略图栏和底栏的宽度（DockGeometry）、箭头和照片、图标视图格子
// （技术方案第四部分第 5、11 节；SB-196 至 SB-204、SB-21、SB-29）

private let window1280 = CGSize(width: 1280, height: 800)

private func presentation(_ windowWidth: CGFloat, width: CGFloat = 232, user: Bool = true, info: Bool = false,
                          overlay: Bool = false, suppressed: Bool = false) -> SidebarPresentation {
    SidebarLayout.decide(.init(windowWidth: windowWidth, width: width, userWantsVisible: user, infoPanelOpen: info,
                               suppressed: suppressed, overlayRequested: overlay))
}

/// RootView 的算法：看图区那一层的大小和看图区离它两边
private func layout(_ windowWidth: CGFloat, height: CGFloat = 800, width: CGFloat = 232, user: Bool = true,
                    mode: StageMode = .normal, panelOpen: Bool = false) -> (StageLayout, StageFrame) {
    let p = presentation(windowWidth, width: width, user: user, suppressed: mode != .normal)
    let stage = StageFrame.make(windowWidth: windowWidth, presentation: p)
    let size = CGSize(width: windowWidth - stage.contentMinX, height: height)
    return (StageLayout(size: size, mode: mode, panelOpen: panelOpen, stageInset: stage.contentInset), stage)
}

@Suite("通栏：看图区和缩略图栏的宽度")
struct DockGeometryTests {
    @Test("欢迎卡片、空文件夹卡片：在离顶 64 到离底 14 的中间（第二轮画板 547、551 的 .card-base）；放不下时照 0.7 在整块里居中")
    func cardCenter() {
        // 1280 × 800：中线 425（64 到 786 的中间）
        #expect(DockedCardLayout.centerY(height: 800, card: 280, top: RootView.dockedCardTop, bottom: RootView.dockedCardBottom) == 425)
        // 窗口矮于 550：54 到离底 12 的中间（.short .card-base）
        #expect(DockedCardLayout.centerY(height: 500, card: 280, top: RootView.shortCardTop, bottom: RootView.shortCardBottom) == 271)
        // 不停靠：0.7 的 400
        #expect(DockedCardLayout.centerY(height: 800, card: 280, top: 0) == 400)
        // 窗口矮到放不下（440 高、卡片 475）：退回在整块里居中，不往下挤出窗口
        #expect(DockedCardLayout.centerY(height: 440, card: 475, top: RootView.dockedCardTop) == 220)
        // 正好放得下
        #expect(DockedCardLayout.centerY(height: 440, card: 384, top: 56) == 248)
    }

    @Test("看图区：停靠时从边栏宽 + 16 到窗口宽 − 16；不停靠时整个窗口（SB-196）")
    func stageFrame() {
        let docked = StageFrame.make(windowWidth: 1280, presentation: presentation(1280))
        #expect(docked == StageFrame(minX: 248, maxX: 1264, docked: true))
        #expect(docked.contentMinX == 232 && docked.contentInset == 16)
        let wide = StageFrame.make(windowWidth: 1440, presentation: presentation(1440, width: 360))
        #expect(wide.minX == 376 && wide.maxX == 1424)
        // 用户收起、自动收起、临时浮出、铺满：没有这两条线，照 0.7
        for p in [presentation(1280, user: false), presentation(900), presentation(900, overlay: true),
                  presentation(1280, suppressed: true)] {
            let s = StageFrame.make(windowWidth: 1280, presentation: p)
            #expect(s == StageFrame(minX: 0, maxX: 1280, docked: false))
            #expect(s.contentMinX == 0 && s.contentInset == 0)
        }
    }

    @Test("缩略图栏：停靠 1280 / 232 → 1016；收起 1280 → 900；窄窗口窗口宽 − 64；全屏照 0.7（SB-202）")
    func widths() {
        let docked = StageFrame.make(windowWidth: 1280, presentation: presentation(1280))
        #expect(DockGeometry.width(window: 1280, stage: docked, fullScreen: false) == 1016)
        let undocked = StageFrame(minX: 0, maxX: 1280, docked: false)
        #expect(DockGeometry.width(window: 1280, stage: undocked, fullScreen: false) == 900)
        #expect(DockGeometry.width(window: 800, stage: StageFrame(minX: 0, maxX: 800, docked: false), fullScreen: false) == 736)
        #expect(DockGeometry.width(window: 1600, stage: StageFrame(minX: 0, maxX: 1600, docked: false), fullScreen: true) == 960)
        #expect(DockGeometry.width(window: 900, stage: StageFrame(minX: 0, maxX: 900, docked: false), fullScreen: true) == 852)
        // 停靠时不设最宽：1600 宽、边栏 232 → 1336
        let big = StageFrame.make(windowWidth: 1600, presentation: presentation(1600))
        #expect(DockGeometry.width(window: 1600, stage: big, fullScreen: false) == 1336)
        // 用看图区那一层的坐标算，结果一样
        #expect(DockGeometry.width(contentWidth: 1048, stageInset: 16, fullScreen: false) == 1016)
        #expect(DockGeometry.width(contentWidth: 1280, stageInset: 0, fullScreen: false) == 900)
    }

    @Test("缩略图栏、图标视图底栏、右键判断、滚轮判断用同一个宽度（技术方案第四部分第 10 节）")
    @MainActor
    func sameWidthEverywhere() {
        let cases: [(CGFloat, CGFloat, Bool)] = [(1280, 232, true), (1600, 300, true), (1280, 232, false), (800, 232, true)]
        for (w, sidebar, user) in cases {
            let (l, stage) = layout(w, width: sidebar, user: user)
            let dock = l.dockWidth
            #expect(dock == DockGeometry.width(window: w, stage: stage, fullScreen: false))
            #expect(l.gridBarWidth == dock)
            // 缩略图栏在这一层里居中：左右边正好是右键 / 滚轮判断的边界
            let left = (l.size.width - dock) / 2, right = (l.size.width + dock) / 2
            let y = l.size.height - 50
            for (x, inside) in [(left + 1, true), (right - 1, true), (left - 1, false), (right + 1, false)] {
                let stageHit = StageZones.isStage(x: x, yFromTop: y, size: l.size, mode: .normal, stripShown: true, topShown: true,
                                                  infoVisible: false, stageInset: l.stageInset)
                #expect(stageHit == !inside, "宽 \(w) x \(x)")
                let wheel = StageZones.wheelTarget(x: x, yFromTop: y, layout: l, dockShown: true, stripVisible: true, barShown: false)
                #expect((wheel == .strip) == inside, "宽 \(w) x \(x)")
            }
            // 窗口坐标：停靠时缩略图栏从看图区左边到右边
            if stage.docked {
                #expect(stage.contentMinX + left == stage.minX && stage.contentMinX + right == stage.maxX)
            }
        }
    }
}

@Suite("通栏：箭头、照片、信息面板按看图区")
struct StageFrameLayoutTests {
    @Test("停靠 1280 / 232：左箭头 248–292、右箭头 1220–1264；照片最宽 280–1232（SB-200、SB-201）")
    func dockedArrowsAndPhoto() {
        let (l, stage) = layout(1280)
        let x0 = stage.contentMinX
        #expect(x0 + l.leftArrowX - StageLayout.arrowSize / 2 == 248)
        #expect(x0 + l.rightArrowX + StageLayout.arrowSize / 2 == 1264)
        let i = l.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(x0 + i.left == 280 && x0 + l.size.width - i.right == 1232)
        #expect(i.top == 64 && i.bottom == 132)
        #expect(l.stageInsets(stripVisible: false, hasCurrent: true).bottom == 24)
        // 照片在看图区里居中：画面区中线就是看图区中线 756
        #expect(x0 + l.stageCenter(stripVisible: true, hasCurrent: true).x == stage.midX)
    }

    @Test("收起时：翻页键离窗口边 16，照片左右 32、缩略图栏最宽 900（第三轮细节第 49 条；SB-29“和 0.7 一样”作废）")
    func hiddenEdges() {
        let (l, stage) = layout(1280, user: false)
        #expect(!stage.docked && l.size == window1280 && l.stageInset == 0)
        #expect(l.edge == 16)
        #expect(l.leftArrowX - StageLayout.arrowSize / 2 == 16 && l.rightArrowX + StageLayout.arrowSize / 2 == 1264)
        let a = l.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(a.left == 32 && a.right == 32)
        #expect(l.dockWidth == 900 && l.gridBarWidth == 900)
        // 全屏：箭头 24、缩略图栏 960
        let (fs, _) = layout(1600, mode: .fullScreen)
        #expect(fs.edge == 24 && fs.dockWidth == 960)
    }

    @Test("信息面板：右边离窗口右边 16；适应窗口的照片右边让到 348，不让位时照片不动（UI-60、SB-21）")
    func infoPanel() {
        let (closed, stage) = layout(1280)
        let (open, _) = layout(1280, panelOpen: true)
        #expect(stage.contentMinX + open.panelLeft + InfoPanel.width + InfoPanel.trailing == 1280)
        #expect(1280 - InfoPanel.trailing == stage.maxX)
        let a = closed.stageInsets(stripVisible: true, hasCurrent: true), b = open.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(a.left == b.left && a.right == b.right && a.top == b.top && a.bottom == b.bottom)
        let c = open.stageInsets(stripVisible: true, hasCurrent: true, avoidPanel: true)
        #expect(c.right == 348 && c.left == a.left && c.top == a.top && c.bottom == a.bottom)
        // 让位后照片区右边 = 面板左边 − 32（面板宽 300 + 右边 16 + 再留 32）
        #expect(open.size.width - c.right == open.panelLeft - 32)
        // 右键贴着面板左边 16
        #expect(open.rightArrowX + StageLayout.arrowSize / 2 == open.panelLeft - 16)
    }
}

@Suite("通栏：图标视图格子对齐看图区（SB-203）")
struct DockedGridMetricsTests {
    @Test("1048 宽、sideMargin 8、中号：5 列，第一列缩略图区左边 16（窗口 248），最后一列右边差 1–3 点内到 1032（窗口 1264）")
    func dockedColumns() {
        let m = GridMetrics(size: .m, width: 1048, sideMargin: DockGeometry.gridSideMargin(docked: true))
        #expect(m.columns == 5)
        let first = m.cellFrame(at: 0), last = m.cellFrame(at: 4)
        #expect(first.minX + GridMetrics.boxInset == 16)
        #expect(232 + first.minX + GridMetrics.boxInset == 248)
        let lastRight = last.maxX - GridMetrics.boxInset
        #expect(lastRight <= 1032 && lastRight >= 1029, "\(lastRight)")
        // 不停靠照 0.7：sideMargin 24，缩略图区离窗口边 32
        let old = GridMetrics(size: .m, width: 1280)
        #expect(old.sideMargin == 24 && DockGeometry.gridSideMargin(docked: false) == 24)
        #expect(old.cellFrame(at: 0).minX + GridMetrics.boxInset == 32)
    }
}
