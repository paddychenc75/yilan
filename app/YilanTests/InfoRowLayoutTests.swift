import AppKit
import CoreGraphics
import SwiftUI
import Testing
@testable import Yilan

/// 信息行让位规则（spec R2-05，2026-11-18 改定；v0.8 SP-29：中间不再给星留位置；
/// v0.8 第二轮界面 UI-54：居中排，中间一条竖线，两边各隔 12）
@Suite("信息行让位")
struct InfoRowLayoutTests {
    // 宽 1000：每边 1000 / 2 − 12.5 = 487.5
    @Test("尺寸永远在右边：放得下时「尺寸　·　大小　·　格式」都显示")
    func allRight() {
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 150) == .init(showDims: true, showTrailing: true, side: 487.5))
    }

    @Test("右边放不下：先隐藏「大小 · 格式」，再隐藏尺寸")
    func giveWay() {
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 450) == .init(showDims: true, showTrailing: false, side: 487.5))
        #expect(InfoRowLayout.decide(width: 160, dims: 80, trailing: 150).showDims == false)
        #expect(InfoRowLayout.decide(width: 120, dims: 80, trailing: 150) == .init(showDims: false, showTrailing: false, side: 47.5))
    }

    @Test("名称长短不影响右边（左右两半互不影响）；最窄 640 时每边 307.5（SP-44）")
    func nameIndependent() {
        #expect(InfoRowLayout.decide(width: 640, dims: 80, trailing: 120) == .init(showDims: true, showTrailing: true, side: 307.5))
        #expect(InfoRowLayout.decide(width: 640, dims: 80, trailing: 120, name: 900).side == 307.5)
    }

    @Test("合成的一项：尺寸先让位，「大小 · RAW + JPEG」留着（0.7 PR-56 不变）")
    func keepsTrailing() {
        let l = InfoRowLayout.decide(width: 400, dims: 80, trailing: 150, keepsTrailing: true)
        #expect(l.side == 187.5 && !l.showDims && l.showTrailing)
    }

    @Test("没有尺寸（视频读不到时）只看「大小 · 格式」")
    func noDims() {
        #expect(InfoRowLayout.decide(width: 1000, dims: nil, trailing: 150).showTrailing)
    }

    @Test("左右两半之间是竖线那一段：12 + 1 + 12（UI-54）")
    func gapBetweenHalves() {
        for width in stride(from: CGFloat(200), through: 1600, by: 37) {
            let l = InfoRowLayout.decide(width: width, dims: nil, trailing: 0)
            #expect(width - 2 * l.side == InfoRowLayout.gap)
        }
        #expect(InfoRowLayout.gap == 25)
    }

    @Test("段和段之间是全角空格加中点；打不开的图片只写「无法读取」，没有「大小 · 格式」那一段（UI-54、画板 553）")
    func separatorAndFailed() {
        #expect(Look.metaSeparator == "\u{3000}·\u{3000}")
        let failed = DockMeta(name: "a.jpg", dimensions: nil, trailing: "", failed: true)
        #expect(!failed.hasTrailing)
        #expect(DockMeta(name: "a.jpg", dimensions: "10 × 10", trailing: "2 MB", failed: false).hasTrailing)
    }

    @Test("缩略图条：平时 78 × 52、当前 90 × 60、间隔 11、条高 72、栏高 116；矮窗 66 × 44、78 × 52、9、66、102（UI-55）")
    func stripMetrics() {
        let r = StripMetrics.make(short: false), s = StripMetrics.make(short: true)
        #expect(r.thumb == CGSize(width: 78, height: 52) && r.selected == CGSize(width: 90, height: 60))
        #expect(r.spacing == 11 && r.railHeight == 72 && r.metaHeight == 40 && r.dockHeight == 116)
        #expect(r.metaHeight + r.railHeight + 4 == r.dockHeight)
        #expect(s.thumb == CGSize(width: 66, height: 44) && s.selected == CGSize(width: 78, height: 52))
        #expect(s.spacing == 9 && s.railHeight == 66 && s.metaHeight == 34 && s.dockHeight == 102)
        #expect(s.metaHeight + s.railHeight + 2 == s.dockHeight)
        // 当前那格左右各多 3：第 2 格（当前）中心 = 6 + 78 + 11 + 96 / 2；后面的格子跟着往后挪
        let second: CGFloat = 143, thirdAfterSelected: CGFloat = 241, thirdPlain: CGFloat = 223
        #expect(r.centerX(of: 1, selected: 1) == second)               // 6 + 78 + 11 + 48
        #expect(r.centerX(of: 2, selected: 1) == thirdAfterSelected)   // 6 + 78 + 11 + 96 + 11 + 39
        #expect(r.centerX(of: 2, selected: nil) == thirdPlain)         // 6 + 2 × 89 + 39
        // 两端渐隐：还能滚多少，最多 40
        #expect(StripMetrics.fade(-3) == 0 && StripMetrics.fade(17) == 17 && StripMetrics.fade(300) == 40)
    }

    @Test("信息行、图标视图底栏不再有能点的星，提示「再点一次 = 清除星级」一起去掉（SP-28、SP-31、SP-33）")
    func noStarsInRows() throws {
        // 源码和字符串目录都读 scripts/run-tests.sh 镜像到 /tmp 的那一份（读「桌面」要等系统授权）
        for file in try T5.sources() where file.path.hasPrefix("Views/") {
            let text = file.lines.joined(separator: "\n")
            #expect(!text.contains("InfoRowStars"), "\(file.path)")
            #expect(!text.contains("再点一次 = 清除星级"), "\(file.path)")
        }
        let resources = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
            ?? T5.sourceRoot.appendingPathComponent("Resources")
        let strings = try String(contentsOf: resources.appendingPathComponent("Localizable.xcstrings"), encoding: .utf8)
        #expect(!strings.contains("再点一次 = 清除星级"))
        #expect(!strings.contains("关掉后只在缩略图栏的信息行里显示"))
        #expect(strings.contains("按 0–5 评星后，画面上闪现约 1 秒星级。关掉后只在缩略图角上的星级小标里显示；铺满窗口时照样闪现。"))
    }
}

/// F1-07「信息面板 5 星只画 4 颗」：五颗星是固定 5 个、固定尺寸，宽度够用，不会被挤掉
@Suite("信息面板的五颗星")
@MainActor
struct InfoPanelStarsTests {
    @Test("五颗星一共 92 宽（16 × 5 + 3 × 4），任何星级、能不能评都一样")
    func fiveStarsFit() {
        for rating in 0...5 {
            for enabled in [true, false] {
                let view = NSHostingView(rootView: StarRow(rating: rating, size: 16, spacing: 3, enabled: enabled) { _ in })
                #expect(view.fittingSize.width == 92)
            }
        }
    }

    @Test("信息面板中间分组区的高度：放得下取内容高度（不滚动），放不下取到面板上限为止（F1-07）")
    func scrollDecision() {
        #expect(!InfoPanel.scrolls(naturalHeight: 500, maxHeight: 600))
        #expect(InfoPanel.scrolls(naturalHeight: 640, maxHeight: 600))
        // 顶部 44、底部 28（内边距都算在里面，v0.8 第二轮界面没有另加的间距）：上限 600 时分组区最多 528
        #expect(InfoPanel.chromeSpacing == 0)
        #expect(InfoPanel.sectionsHeight(content: 300, header: 44, footer: 28, maxHeight: 600) == 300)
        #expect(InfoPanel.sectionsHeight(content: 800, header: 44, footer: 28, maxHeight: 600) == 528)
        #expect(InfoPanel.sectionsHeight(content: 800, header: 44, footer: 28, maxHeight: 60) == 0)
    }
}
