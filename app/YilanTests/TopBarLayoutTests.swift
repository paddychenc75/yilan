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

    @Test("v0.8 边栏按钮占的宽度：停靠时左边 58（负责人 2026-12-14 定）、收起时 134，筛选组靠左时从这里开始（SB-24）")
    func sidebarButton() {
        var docked = zh
        docked.sidebarDocked = true
        #expect(TopBarTier.leftEdge(docked) == 58)
        #expect(TopBarTier.leftEdge(zh) == 134)
        // 同样宽的看图区，停靠时左边省出 76，靠左那一档更放得下
        let left = TopBarTier.steps[6]
        let w: CGFloat = 640
        let rightStart = w - left.rightWidth(zh, hasZoom: true)
        #expect(left.fits(width: w, widths: docked, hasZoom: true) == (58 + left.centerWidth(zh) + TopBarTier.gap <= rightStart))
        #expect(left.fits(width: w, widths: zh, hasZoom: true) == (134 + left.centerWidth(zh) + TopBarTier.gap <= rightStart))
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
