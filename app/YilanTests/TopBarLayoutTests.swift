import CoreGraphics
import Testing
@testable import Yilan

@Suite("顶部栏收缩（spec E1-10，v0.8 UI-28 至 UI-34）")
struct TopBarLayoutTests {
    /// 中文控件宽度（筛选按钮 v0.8 UI-31：count 是“漏斗 + 筛选”，icon 只有漏斗）
    let zh = TopBarWidths(segFull: 263, segSlim: 152, filterFull: 84, filterCount: 84, filterIcon: 36,
                          zoomFull: 90, zoomPercent: 68, counter: 60, tools: 160, toolsCompact: 80,
                          viewSwitch: 68, identity: 120)

    private func tier(_ window: CGFloat, _ w: TopBarWidths? = nil, hasZoom: Bool = true) -> TopBarTier {
        TopBarTier.choose(width: window, widths: w ?? zh, hasZoom: hasZoom)
    }

    @Test("窗口宽度的硬规定：不到 1110 筛选不写字，不到 1100 类型合成菜单，不到 900 缩放旋转编辑收进 ⋯（UI-30、UI-31、UI-34）")
    func thresholds() {
        #expect(tier(1110).filter == .count)
        #expect(tier(1109).filter == .icon)
        #expect(!tier(1100).segSlim)
        #expect(tier(1099).segSlim)
        #expect(!tier(900).compactTools && tier(900).zoom == .full)
        #expect(tier(899).compactTools && tier(899).zoom == .menu)
        // 1280：都在，中间一组居中
        let wide = tier(1280)
        #expect(wide == TopBarTier.steps[0])
        #expect(!wide.leftAligned)
    }

    @Test("从 1400 到 640 每个宽度选出来的那一档都放得下（最后一档除外）")
    func noOverlap() {
        for w in stride(from: CGFloat(1400), through: 640, by: -1) {
            let t = tier(w)
            let last = TopBarTier.steps[TopBarTier.steps.count - 1].forced(windowWidth: w)
            if t != last { #expect(t.fits(width: w, widths: zh, hasZoom: true), "宽 \(w)") }
        }
    }

    @Test("英文更宽时提前收缩（PD-03）")
    func english() {
        var en = zh
        en.segFull = 420
        en.filterCount = 120
        en.identity = 200
        let zhTier = tier(1200)
        let enTier = tier(1200, en)
        #expect(zhTier == TopBarTier.steps[0])
        #expect(enTier != zhTier)
        #expect(enTier.fits(width: 1200, widths: en, hasZoom: true))
    }

    @Test("文件夹名按钮：收起时跟在视图切换后面 12；停靠时取它和“边栏宽 + 8”中大的那个（UI-24）")
    func titleLeft() {
        var w = TopBarWidths()
        w.viewSwitch = 68
        // 收起：视图切换 132–200，标题在 212
        #expect(TopBarTier.titleLeft(w) == 212)
        let cases: [(CGFloat, CGFloat)] = [(232, 240), (360, 368), (180, 212)]
        for (sidebar, expected) in cases {
            var d = w
            d.barMinX = sidebar
            #expect(TopBarTier.titleLeft(d) + d.barMinX == expected, "边栏 \(sidebar)")
        }
        // 欢迎页没有视图切换：收起时跟在边栏按钮后面 12，停靠时在边栏右边 8
        var welcome = TopBarWidths()
        #expect(TopBarTier.titleLeft(welcome) == 132)
        welcome.barMinX = 232
        #expect(TopBarTier.titleLeft(welcome) == 8)
    }

    @Test("中间一组的中线是窗口的中线，边栏停靠时也一样（UI-28）；靠左时跟在文件夹名按钮后面 14")
    func centerOnWindow() {
        #expect(TopBarTier.centerX(width: 1280, widths: TopBarWidths()) == 640)
        let p = SidebarLayout.decide(.init(windowWidth: 1280, userWantsVisible: true))
        var d = zh
        d.barMinX = p.inset
        #expect(TopBarTier.centerX(width: 1280 - p.inset, widths: d) + d.barMinX == 640)
        #expect(TopBarTier.leftEdge(d) == TopBarTier.titleLeft(d) + d.identity + TopBarTier.gap)
        var none = d
        none.identity = 0
        #expect(TopBarTier.leftEdge(none) + none.barMinX == max(TopBarTier.viewSwitchX + d.viewSwitch + TopBarTier.switchGap, p.inset))
    }

    @Test("窗口不到 900：右边一组按收起后的工具宽算，缩放不占位（UI-34）")
    func compactRight() {
        let t = tier(880)
        #expect(t.rightWidth(zh, hasZoom: true) == zh.toolsCompact + TopBarTier.trailing + zh.counter + TopBarTier.rightSpacing)
        #expect(tier(1280).rightWidth(zh, hasZoom: true)
                == zh.tools + TopBarTier.trailing + zh.counter + TopBarTier.rightSpacing + zh.zoomFull + TopBarTier.rightSpacing)
    }

    @Test("没有图片时不算缩放控件")
    func noZoom() {
        let t = tier(1200, hasZoom: false)
        #expect(t.filter == .count)
        #expect(t.rightWidth(zh, hasZoom: false) == zh.tools + TopBarTier.trailing + zh.counter + TopBarTier.rightSpacing)
    }
}

@Suite("缩放状态（spec E1）")
struct ZoomStateTests {
    @Test("菜单里打勾的规则由 ZoomState 决定")
    func states() {
        let fit = ZoomState(percent: 38, isFit: true, canZoomIn: true, canZoomOut: false)
        #expect(!fit.canZoomOut)
        let actual = ZoomState(percent: 100, isFit: false, canZoomIn: true, canZoomOut: true)
        #expect(actual.percent == 100 && !actual.isFit)
        #expect(ZoomPercentLabel.text(200).contains("200"))
    }
}

@Suite("设置：显示的页")
@MainActor
struct SettingsPanesTests {
    @Test("「缓存与性能」还没有选项：不在侧边栏里（F1-05），其余各页都在")
    func cacheHidden() {
        #expect(!SettingsView.shownPanes.contains(.cache))
        #expect(SettingsView.shownPanes == [.general, .browsing, .video, .formats, .shortcuts])
    }

    @Test("矮屏幕：屏幕可用高度放不下 760 时窗口缩到可用高度 − 40；够高时仍是 760（负责人 2026-12-15 定）")
    func fitsShortScreen() {
        let h = SettingsView.size.height
        #expect(h == 760)
        // 够高：照原高
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: 1415) == 760)
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: 800) == 760)
        // 刚好：可用 800 − 40 = 760
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: 799) == 759)
        // 13 寸笔记本放大显示（例如 1024 × 640，可用约 607）：缩到 567，上下各留 20
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: 607) == 567)
        // 文件格式页按内容加高的也一样缩
        #expect(SettingsWindow.fittedHeight(900, visibleHeight: 700) == 660)
        // 再矮也不低于最矮 420（侧边栏、快捷键页标题和底部一行放得下）
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: 300) == SettingsWindow.minHeight)
        // 读不到屏幕：照原高
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: nil) == 760)
        #expect(SettingsWindow.fittedHeight(h, visibleHeight: .nan) == 760)
        // 每一种屏幕高度：窗口要么是 760，要么放得下（不超过可用高度）
        for visible in stride(from: CGFloat(460), through: 1600, by: 7) {
            let fitted = SettingsWindow.fittedHeight(h, visibleHeight: visible)
            #expect(fitted == 760 || fitted <= visible, "可用高度 \(visible)")
            #expect(fitted <= 760)
        }
    }
}

/// v0.8 第二轮合并后验收：640 宽文件名被挤成“IM…G”（画板 546）、筛选面板没在按钮下居中（画板 548）
@Suite("顶部栏：最窄那一档的标题、筛选面板的位置")
struct TopBarMicroTests {
    /// 640 宽英文实测（2026-12-19 Debug 版 YILAN_LOG_TOPBAR）：文件夹名按钮只有图标和箭头 54，文件名一行 118.5
    private func widths640(titleGap: CGFloat) -> TopBarWidths {
        var w = TopBarWidths(segFull: 243.5, segSlim: 45, filterFull: 69.5, filterCount: 69.5, filterIcon: 34,
                             zoomFull: 83.5, zoomPercent: 83.5, counter: 59, tools: 171, toolsCompact: 95,
                             viewSwitch: 34, counterShort: 32, identity: 54 + 3 + 90, fileLine: 118.5)
        w.titleGap = titleGap
        return w
    }

    @Test("文件夹名按钮离视图切换：不到 700 宽 6（画板 546），700 起照旧 12（UI-24）；视图切换的位置不动")
    func microTitleGap() {
        #expect(TopBarTier.titleGap(windowWidth: 640) == 6 && TopBarTier.titleGap(windowWidth: 699) == 6)
        #expect(TopBarTier.titleGap(windowWidth: 700) == 12 && TopBarTier.titleGap(windowWidth: 1280) == 12)
        #expect(TopBarTier.viewSwitchX == 132 && TopBarTier.sidebarButtonX == 86)
        // 一个按钮的视图切换 132–166，后面 6：172；宽窗照旧 + 12
        #expect(TopBarTier.titleLeft(widths640(titleGap: 6)) == 172)
        var wide = widths640(titleGap: 12)
        wide.viewSwitch = 68
        #expect(TopBarTier.titleLeft(wide) == CGFloat(132 + 68 + 12))
        // 停靠时仍取“边栏宽 + 8”和它中大的那个
        wide.barMinX = 232
        #expect(TopBarTier.titleLeft(wide) == 8)
    }

    @Test("640 宽：中间一组靠左时后面空着的地方让给文件名一行，118.5 宽的文件名整个放得下，选出来的档不变")
    func fileLineRoom() {
        let w = widths640(titleGap: 6)
        let before = TopBarTier.choose(width: 640, widths: w, hasZoom: false)
        #expect(before.leftAligned && before.compactTools)
        // 右边一组 95 + 16 + 59 + 4 = 174，从 466 起；中间一组 45 + 10 + 34 = 89 跟在标题后面 14：空 30，补上差的 28.5
        let grown = TopBarTier.identityWithRoom(width: 640, widths: w, hasZoom: false, fileLineShortfall: 118.5 - 90)
        #expect(grown == CGFloat(147 + 28.5))
        var after = w
        after.identity = grown
        let tier = TopBarTier.choose(width: 640, widths: after, hasZoom: false)
        #expect(tier == before && tier.fits(width: 640, widths: after, hasZoom: false))
        // 间距还是 12 时只空 24，文件名放不全（这就是改前“IM…G”的原因之一）
        #expect(TopBarTier.identityWithRoom(width: 640, widths: widths640(titleGap: 12), hasZoom: false, fileLineShortfall: 28.5) == CGFloat(147 + 24))
        // 文件名本来就放得下、或者没有文件名一行：不动
        #expect(TopBarTier.identityWithRoom(width: 640, widths: w, hasZoom: false, fileLineShortfall: 0) == 147)
    }

    @Test("中间一组居中的档（宽窗）不让：标题本来就能长到中间一组前面")
    func centeredTierUnchanged() {
        var w = widths640(titleGap: 12)
        w.viewSwitch = 68
        let t = TopBarTier.choose(width: 1280, widths: w, hasZoom: true)
        #expect(!t.leftAligned)
        #expect(TopBarTier.identityWithRoom(width: 1280, widths: w, hasZoom: true, fileLineShortfall: 40) == w.identity)
    }

    @Test("筛选面板在筛选按钮下面居中（画板 548：按钮 724.2 宽 65，面板 597.7–915.7），碰边往里挪，离边至少 16")
    func popoverPlacement() {
        let left = TopBarTier.popoverLeft(buttonLeft: 724.2, buttonWidth: 65, panelWidth: 318, layerWidth: 1280)
        #expect(abs(left - 597.7) < 0.01)
        #expect(abs(left + 159 - (724.2 + 32.5)) < 0.01)
        // 984 宽停靠边栏：这一层 752 宽，按钮靠右时面板右边离窗口右边 16
        #expect(TopBarTier.popoverLeft(buttonLeft: 600, buttonWidth: 34, panelWidth: 318, layerWidth: 752) == CGFloat(752 - 318 - 16))
        // 按钮靠左：面板左边离这一层左边 16
        #expect(TopBarTier.popoverLeft(buttonLeft: 20, buttonWidth: 34, panelWidth: 318, layerWidth: 640) == 16)
        // 这一层放不下面板加两边 16：靠左 16
        #expect(TopBarTier.popoverLeft(buttonLeft: 100, buttonWidth: 34, panelWidth: 318, layerWidth: 300) == 16)
        // 按钮宽按这一档的样子取
        let w = TopBarWidths(filterFull: 84, filterCount: 70, filterIcon: 36)
        #expect(TopBarTier.steps[0].filterButtonWidth(w) == 70 && TopBarTier.steps[1].filterButtonWidth(w) == 36)
    }
}
