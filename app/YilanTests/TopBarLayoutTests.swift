import CoreGraphics
import SwiftUI
import Testing
@testable import Yilan

@Suite("顶部栏收缩（v0.8.1 FB1 至 FB4、KE1、KE2）")
struct TopBarLayoutTests {
    @MainActor @Test("玻璃工具组保留两个 34 × 32 点击区，信息选中底直径 28，禁用时不亮")
    func utilityButtons() throws {
        for enabled in [true, false] {
            let tools = ToolGroup(rotateEnabled: false, infoEnabled: enabled, infoSelected: true,
                                  onRotate: {}, onInfo: {}, compact: true)
            let expected = CGSize(width: 34 * 2 + TopBarTier.rightSpacing, height: 32)
            #expect(NSHostingView(rootView: tools).fittingSize == expected)
            let renderer = ImageRenderer(content: tools.infoButton.environment(\.controlActiveState, .key))
            renderer.scale = 2
            let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            #expect(image.pixelsWide == 68 && image.pixelsHigh == 64)
            let xs = (0..<68).filter { (image.colorAt(x: $0, y: 32)?.alphaComponent ?? 0) > 0.03 }
            let ys = (0..<64).filter { (image.colorAt(x: 34, y: $0)?.alphaComponent ?? 0) > 0.03 }
            if enabled {
                #expect(xs.first == 6 && ys.first == 4)
                #expect(xs.count == 56 && ys.count == 56)
            } else {
                #expect(xs.count < 56 && ys.count < 56)
            }
        }
    }

    /// 中文控件宽度：筛选 full 是写着条件的（“≥3 星”），count 是“筛选 2”，icon 只有漏斗和个数
    let zh = TopBarWidths(filterFull: 110, filterCount: 106, filterIcon: 74, zoom: 68, counter: 60, tools: 140, toolsCompact: 68,
                          viewSwitch: 68, identity: 152)

    private func tier(_ window: CGFloat, _ w: TopBarWidths? = nil, hasZoom: Bool = true) -> TopBarTier {
        TopBarTier.choose(width: window, widths: w ?? zh, hasZoom: hasZoom)
    }

    @Test("不到 900 宽：筛选只留图标，缩放、旋转、键盘收进 ⋯；900 起都在、写字")
    func thresholds() {
        #expect(tier(1280) == TopBarTier.steps[0] && tier(900) == TopBarTier.steps[0])
        let narrow = tier(899)
        #expect(narrow.filter == .icon && narrow.compactTools && narrow.zoom == .menu)
    }

    @Test("从 1400 到 640 每个宽度选出来的那一档都放得下，标题不压到右边一组")
    func noOverlap() {
        for w in stride(from: CGFloat(1400), through: 640, by: -1) {
            var widths = zh
            if w < 900 { widths.viewSwitch = 34 }
            #expect(tier(w, widths).fits(width: w, widths: widths, hasZoom: true), "宽 \(w)")
        }
    }

    @Test("放不下时先不写条件、再只留图标，最后才收缩放（FB4）")
    func order() {
        // 停靠边栏后这一层窄了：900 宽的窗口，边栏 232 起
        var w = zh
        func at(_ identity: CGFloat) -> TopBarTier { w.identity = identity; return tier(1000, w) }
        let t0 = TopBarTier.steps[0], t1 = TopBarTier.steps[1], t2 = TopBarTier.steps[2]
        let room = { (t: TopBarTier) in 1000 - t.rightWidth(w, hasZoom: true) - TopBarTier.gap - 212 }
        #expect(at(room(t0)) == t0 && at(room(t0) + 1) == t1)
        #expect(at(room(t1)) == t1 && at(room(t1) + 1) == t2)
        #expect(at(room(t2)) == t2 && at(room(t2) + 1).compactTools)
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

    @Test("右边一组的宽：各样之间 4，计数后面多一条竖线；没有图片时不算缩放，没有筛选按钮时不算筛选")
    func rightWidth() {
        let base = zh.tools + TopBarTier.trailing + 110 + 4 + 60 + 4 + TopBarTier.dividerSlot
        #expect(TopBarTier.steps[0].rightWidth(zh, hasZoom: true) == base + 68 + 4)
        #expect(TopBarTier.steps[0].rightWidth(zh, hasZoom: false) == base)
        var none = zh
        none.filterFull = 0
        #expect(TopBarTier.steps[0].rightWidth(none, hasZoom: false) == base - 114)
        #expect(tier(880).rightWidth(zh, hasZoom: true) == 68 + TopBarTier.trailing + 74 + 4 + 60 + 4 + TopBarTier.dividerSlot)
    }

    @Test("筛选按钮的右边不随按钮上的字变，面板右边和它对齐；离这一层两边至少 12（FB8）")
    func popover() {
        var wide = zh
        wide.filterFull = 180
        let right = TopBarTier.steps[0].filterButtonRight(width: 1280, widths: zh)
        #expect(right == CGFloat(1280 - 16 - 140 - 4))
        #expect(TopBarTier.steps[0].filterButtonRight(width: 1280, widths: wide) == right)
        #expect(TopBarTier.popoverLeft(buttonRight: right, panelWidth: 318, layerWidth: 1280) == right - 318)
        #expect(TopBarTier.popoverLeft(buttonRight: 200, panelWidth: 318, layerWidth: 640) == 12)
        #expect(TopBarTier.popoverLeft(buttonRight: 635, panelWidth: 318, layerWidth: 640) == CGFloat(640 - 318 - 12))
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

/// v0.8 第二轮合并后验收：640 宽文件名被挤成“IM…G”（画板 546）
@Suite("顶部栏：最窄那一档的标题")
struct TopBarMicroTests {
    /// 640 宽英文实测（2026-12-19 Debug 版 YILAN_LOG_TOPBAR）：文件夹名按钮只有图标和箭头 54，文件名一行 118.5
    private func widths640(titleGap: CGFloat) -> TopBarWidths {
        var w = TopBarWidths(filterFull: 69.5, filterCount: 69.5, filterIcon: 34, zoom: 83.5, counter: 59, tools: 140, toolsCompact: 68,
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

    @Test("640 宽：标题后面空着的地方让给文件名一行，选出来的档不变；最多让到文件名自己的宽")
    func fileLineRoom() {
        var w = widths640(titleGap: 6)
        #expect(TopBarTier.identityWithRoom(width: 640, widths: w, hasZoom: false, fileLineShortfall: 28.5) == CGFloat(147 + 28.5))
        #expect(TopBarTier.identityWithRoom(width: 640, widths: w, hasZoom: false, fileLineShortfall: 0) == 147)
        // 文件名很长：只让到右边一组前面 14，还是同一档
        let before = TopBarTier.choose(width: 640, widths: w, hasZoom: false)
        let grown = TopBarTier.identityWithRoom(width: 640, widths: w, hasZoom: false, fileLineShortfall: 1000)
        #expect(grown > 147 && grown < 1147)
        w.identity = grown
        #expect(TopBarTier.choose(width: 640, widths: w, hasZoom: false) == before && before.fits(width: 640, widths: w, hasZoom: false))
    }
}

@Suite("VA1、VA5：统一工具组")
struct ViewingToolbarLayoutTests {
    @Test("短条件贴合字宽，长条件留出目录与清除键的位置")
    func measuredSummary() {
        func plan(_ width: CGFloat) -> ViewingToolbarLayout {
            ViewingToolbarLayout(width: 1280, inset: 232, grid: true, media: true,
                                 clear: true, name: 68, summaryWidth: width)
        }
        #expect(plan(60).filterWidth == 118)
        #expect(plan(300).filterWidth == 188)
        #expect(plan(300).titleWidth == plan(60).titleWidth)
        #expect(plan(60).filterRight + ViewingToolbarLayout.clearSlot < plan(60).requiredWidth)
    }

    @MainActor
    @Test("排序按钮的提示：分组后先写分组、日期和组的先后，再写组内排序")
    func arrangementSummary() {
        let brief = ViewingBrowseTools.summary(order: .nameAscending, rule: .init())
        #expect(brief == String(localized: "文件名") + " · " + BrowserModel.directionTitle(.nameAscending))
        let recent = ViewingBrowseTools.summary(order: .nameAscending, rule: .init(unit: .recent)).components(separatedBy: "\n")
        #expect(recent.count == 2)
        #expect(recent[0] == [String(localized: "按远近分组"), GroupDate.automatic.title, String(localized: "最新在前")].joined(separator: " · "))
        #expect(recent[1].contains(String(localized: "文件名")) && recent[1].hasSuffix(BrowserModel.directionTitle(.nameAscending)))
        let taken = ViewingBrowseTools.summary(order: .init(key: .captureTime, ascending: false),
                                               rule: .init(unit: .day, date: .added, newestFirst: false))
        #expect(taken.contains(GroupDate.added.title + " · " + String(localized: "最早在前")))
        #expect(ViewingButton.hint("A", value: "A") == "A")
        #expect(ViewingButton.hint("A", value: "") == "A")
        #expect(ViewingButton.hint("A", value: brief) == "A\n" + brief)
    }

    @Test("英文窄窗优先保留四字目录名，放映选项可以只留滑杆")
    func compactGrid() {
        let labels = ViewingToolbarLayout.Labels(play: 32, options: 114, select: 52)
        let plan = ViewingToolbarLayout(width: 700, inset: 0, grid: true, media: true,
                                        clear: false, name: 64, labels: labels)
        #expect(plan.titleWidth == 89)
        #expect(plan.requiredWidth <= 700)
        #expect(!plan.actionLabels)
    }

    @Test("有无边栏、图标和画廊、筛选和中英长标题组合，控件不挤入系统按键")
    func widths() {
        let english = ViewingToolbarLayout.Labels(filter: 38, sort: 32, arrange: 92, effect: 71,
                                                    frame: 82, play: 40, options: 120, select: 58)
        for labels in [ViewingToolbarLayout.Labels(), english] {
            for width in stride(from: 640, through: 1960, by: 5) {
                for grid in [true, false] {
                    for clear in [true, false] {
                        for inset: CGFloat in [0, 232] where inset == 0 || width >= 984 {
                            let room = CGFloat(width) - inset
                            let plan = ViewingToolbarLayout(width: room, inset: inset, grid: grid, media: true,
                                                           clear: clear, name: 1_000, labels: labels)
                            #expect(plan.requiredWidth <= room + 0.1)
                            #expect(plan.filterWidth >= 36 && plan.sortWidth >= 36)
                            #expect(plan.actionWidth >= 85)
                            #expect(grid == (plan.selectionWidth > 0))
                            #expect(grid == (plan.frameWidth == 0))
                            #expect(plan.frameWidth > 0 || plan.effectWidth == 0)
                        }
                    }
                }
            }
        }
    }

    @Test("窄档筛选、排序同为 36 点，空文件夹不出现媒体操作")
    func compactAndEmpty() {
        let compact = ViewingToolbarLayout(width: 640, inset: 0, grid: false, media: true, clear: false, name: 180)
        #expect(compact.filterWidth == 36 && compact.sortWidth == 36 && !compact.browseLabels)
        #expect(compact.effectWidth == compact.frameWidth && compact.effectWidth == compact.playWidth)
        let vacant = ViewingToolbarLayout(width: 640, inset: 0, grid: true, media: false, clear: false, name: 180)
        #expect(vacant.browseWidth == 0 && vacant.actionWidth == 0)
    }
}

@Suite("VA5-69：筛选与排序面板的外壳")
struct YilanPopoverTests {
    @Test("箭头指着按钮，面板被窗口边挤开时跟着按钮走，不压到圆角")
    func tip() {
        #expect(YilanPopover.tip(button: 400, panelLeft: 200) == 200)
        #expect(YilanPopover.tip(button: 210, panelLeft: 200) == 31)
        #expect(YilanPopover.tip(button: 519, panelLeft: 200) == 289)
    }

    @Test("箭头画在面板上边外面，面板本身的范围不变")
    func shape() {
        let rect = CGRect(x: 0, y: 0, width: 320, height: 200)
        let box = YilanPopoverShape(tip: 100).path(in: rect).boundingRect
        #expect(abs(box.minY + YilanPopover.arrow.height) < 0.5)
        #expect(abs(box.maxY - 200) < 0.5 && abs(box.width - 320) < 0.5)
    }
}
