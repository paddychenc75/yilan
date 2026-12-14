import AppKit
import CoreGraphics
import SwiftUI
import Testing
@testable import Yilan

/// 信息行让位规则（spec R2-05，2026-11-18 改定；v0.8 SP-29：中间不再给星留位置）
@Suite("信息行让位")
struct InfoRowLayoutTests {
    // 宽 1000：每边 1000 / 2 − 8 = 492
    @Test("尺寸永远在右边：放得下时「尺寸 · 大小 · 格式」都显示")
    func allRight() {
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 150) == .init(showDims: true, showTrailing: true, side: 492))
    }

    @Test("右边放不下：先隐藏「大小 · 格式」，再隐藏尺寸")
    func giveWay() {
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 450) == .init(showDims: true, showTrailing: false, side: 492))
        #expect(InfoRowLayout.decide(width: 160, dims: 80, trailing: 150).showDims == false)
        #expect(InfoRowLayout.decide(width: 120, dims: 80, trailing: 150) == .init(showDims: false, showTrailing: false, side: 52))
    }

    @Test("名称长短不影响右边（左右两半互不影响）；最窄 640 时每边 312（SP-44）")
    func nameIndependent() {
        #expect(InfoRowLayout.decide(width: 640, dims: 80, trailing: 120) == .init(showDims: true, showTrailing: true, side: 312))
        #expect(InfoRowLayout.decide(width: 640, dims: 80, trailing: 120, name: 900).side == 312)
    }

    @Test("合成的一项：尺寸先让位，「大小 · RAW + JPEG」留着（0.7 PR-56 不变）")
    func keepsTrailing() {
        let l = InfoRowLayout.decide(width: 400, dims: 80, trailing: 150, keepsTrailing: true)
        #expect(l.side == 192 && !l.showDims && l.showTrailing)
    }

    @Test("没有尺寸（视频读不到时）只看「大小 · 格式」")
    func noDims() {
        #expect(InfoRowLayout.decide(width: 1000, dims: nil, trailing: 150).showTrailing)
    }

    @Test("左右两半之间至少 16（SP-29）")
    func gapBetweenHalves() {
        for width in stride(from: CGFloat(200), through: 1600, by: 37) {
            let l = InfoRowLayout.decide(width: width, dims: nil, trailing: 0)
            #expect(width - 2 * l.side == InfoRowLayout.gap)
        }
        #expect(InfoRowLayout.gap == 16)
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
        // 顶部 44、底部 28、间距 58：上限 600 时分组区最多 470
        #expect(InfoPanel.sectionsHeight(content: 300, header: 44, footer: 28, maxHeight: 600) == 300)
        #expect(InfoPanel.sectionsHeight(content: 800, header: 44, footer: 28, maxHeight: 600) == 470)
        #expect(InfoPanel.sectionsHeight(content: 800, header: 44, footer: 28, maxHeight: 100) == 0)
    }
}
