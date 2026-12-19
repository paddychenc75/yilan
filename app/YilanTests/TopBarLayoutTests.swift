import CoreGraphics
import Testing
@testable import Yilan

@Suite("顶部栏收缩（spec E1-10）")
struct TopBarLayoutTests {
    /// 设计稿「给开发的说明」里量好的中文控件宽度（序号按带“· ★4”的最宽情况）
    let zh = TopBarWidths(segFull: 263, segSlim: 152, filterFull: 199, filterCount: 116, filterIcon: 63,
                          zoomFull: 132, zoomPercent: 68, counter: 102, tools: 102)

    private func step(_ width: CGFloat) -> Int {
        let tier = TopBarTier.choose(width: width, widths: zh, hasZoom: true)
        return TopBarTier.steps.firstIndex(of: tier)!
    }

    @Test("按设计稿的宽度算出的阈值和设计稿一致（±10）")
    func thresholds() {
        // 筛选按钮只写条件个数后，原来第一档（完整条件，1260）取消，其余阈值不变：1180 / 1050 / 940 / 890 / 730
        // v0.7 设计稿 420 恢复全文一档，负责人 2026-12-07 同意：第一档（完整条件，1260）回来，后面各档编号加 1
        let design: [(CGFloat, Int)] = [(1260, 0), (1180, 1), (1050, 2), (940, 3), (890, 4), (730, 5)]
        for (threshold, index) in design {
            #expect(step(threshold) <= index, "宽 \(threshold) 应该不超过第 \(index) 档")
            #expect(step(threshold - 10) >= index + 1, "宽 \(threshold - 10) 应该进入第 \(index + 1) 档")
        }
        #expect(step(1400) == 0)
        #expect(step(640) == 6)  // v0.7 设计稿 420 恢复全文一档，负责人 2026-12-07 同意
    }

    @Test("从 1400 到 640 每一档都不重叠")
    func noOverlap() {
        for w in stride(from: CGFloat(1400), through: 640, by: -1) {
            let tier = TopBarTier.choose(width: w, widths: zh, hasZoom: true)
            if tier != TopBarTier.steps.last { #expect(tier.fits(width: w, widths: zh, hasZoom: true), "宽 \(w)") }
        }
    }

    @Test("英文更宽时提前收缩（PD-03）")
    func english() {
        var en = zh
        en.segFull = 300
        en.filterFull = 260
        en.filterCount = 130
        let zhTier = TopBarTier.choose(width: 1215, widths: zh, hasZoom: true)
        let enTier = TopBarTier.choose(width: 1215, widths: en, hasZoom: true)
        #expect(TopBarTier.steps.firstIndex(of: enTier)! > TopBarTier.steps.firstIndex(of: zhTier)!)
        #expect(enTier.fits(width: 1215, widths: en, hasZoom: true))
    }

    @Test("v0.8 通栏：标题对齐看图区左边，边栏很窄时跟在左上角一组后面 14；收起时照 0.7 跟在后面（SB-197）")
    func titleLeft() {
        var w = zh
        w.viewSwitch = 72
        // 收起：视图切换 132–204，标题在 218
        #expect(TopBarTier.titleLeft(w) == 218)
        // 停靠：顶部栏这一层从边栏宽开始，标题在看图区左边（窗口 x = 边栏宽 + 16）
        let cases: [(CGFloat, CGFloat)] = [(232, 248), (360, 376), (180, 218)]
        for (sidebar, expected) in cases {
            var d = w
            d.barMinX = sidebar
            d.stageMinX = sidebar + 16
            #expect(TopBarTier.titleLeft(d) + d.barMinX == expected, "边栏 \(sidebar)")
        }
        // 欢迎页没有视图切换：停靠时也在看图区左边，收起时跟在边栏按钮后面 14（画板 516）
        var welcome = TopBarWidths()
        #expect(TopBarTier.titleLeft(welcome) == 132)
        welcome.barMinX = 232
        welcome.stageMinX = 248
        #expect(TopBarTier.titleLeft(welcome) == 16)
    }

    @Test("v0.8 通栏：1280 宽、边栏 232 停靠时，中间一组的中线是看图区中线 756；靠左时从看图区左边开始（SB-198）")
    func centerOnStage() {
        // 显式设成显示：不依赖默认值（v0.8 第二轮界面改成默认收起，UI-01）
        let p = SidebarLayout.decide(.init(windowWidth: 1280, userWantsVisible: true))
        let stage = StageFrame.make(windowWidth: 1280, presentation: p)
        // 顶部栏这一层 232–1280，看图区在里面左右各缩 16，两个的中线一样
        let barWidth = 1280 - p.inset
        #expect(p.inset + barWidth / 2 == 756)
        #expect(stage.midX == 756)
        var d = zh
        d.viewSwitch = 72
        d.barMinX = p.inset
        d.stageMinX = stage.minX
        #expect(TopBarTier.leftEdge(d) + d.barMinX == 248)
        // 靠左那一档放不放得下：照这一层的坐标算
        let left = TopBarTier.steps[6]
        let rightStart = barWidth - left.rightWidth(d, hasZoom: true)
        #expect(left.fits(width: barWidth, widths: d, hasZoom: true) == (16 + left.centerWidth(d) + TopBarTier.gap <= rightStart))
    }

    @Test("没有图片时不算缩放控件")
    func noZoom() {
        let tier = TopBarTier.choose(width: 1100, widths: zh, hasZoom: false)
        #expect(tier.filter == .full)  // v0.7 设计稿 420 恢复全文一档，负责人 2026-12-07 同意
        #expect(tier.rightWidth(zh, hasZoom: false) == CGFloat(102 + 16 + 102 + 14))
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
