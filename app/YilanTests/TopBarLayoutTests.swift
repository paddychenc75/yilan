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
