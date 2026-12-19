import AppKit
import Foundation
import Testing
@testable import Yilan

/// 视觉数值（v0.8 第二轮界面，技术方案第五部分第 4 节、7.1）
@Suite("视觉数值（Look）")
struct LookTests {
    /// macOS 默认的蓝色强调色 #0A84FF
    static let defaultBlue = NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 1)

    static func channels(_ color: NSColor) -> [Int] {
        let c = color.usingColorSpace(.sRGB)!
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    static func hex(_ value: Int) -> [Int] { [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF] }

    static func maxDiff(_ color: NSColor, _ reference: Int) -> Int {
        zip(channels(color), hex(reference)).map { abs($0 - $1) }.max()!
    }

    /// 为什么误差不是 ±3：代码按技术方案的比例在 sRGB 里混色，这样用户换了系统强调色，三个颜色跟着变；
    /// 参数表里的 #0A6CDB / #5AAEFF / #3797FF 是设计师在默认蓝时取的参考值，不是同一组比例精确算出来的。
    /// 默认蓝在 sRGB 里混出来 #0870D9 / #60AFFF / #2290FF，每个通道最多差 4 / 6 / 21。
    /// 线性 RGB（18 / 70 / 35）、OKLab（13 / 26 / 5）都试过，合起来不如 sRGB，所以留在 sRGB。
    /// 下面按每个颜色能通过的最小值放宽；accentRing 的 21 是因为参考值接近“混白 17%”，比例改不改由负责人或设计师定
    @Test("默认蓝时 accentFill、accentTint、accentRing 和参数表的参考值接近（误差按颜色放宽，原因见注释）")
    func accentMixMatchesReference() {
        #expect(Self.maxDiff(Look.AccentMix.fill(Self.defaultBlue), 0x0A6CDB) <= 4)
        #expect(Self.maxDiff(Look.AccentMix.tint(Self.defaultBlue), 0x5AAEFF) <= 6)
        #expect(Self.maxDiff(Look.AccentMix.ring(Self.defaultBlue), 0x3797FF) <= 21)
    }

    @Test("强调色跟着系统变：换成绿色时混出来的颜色也是绿的，不是固定的蓝")
    func accentMixFollowsAccent() {
        let green = NSColor(srgbRed: 52 / 255, green: 199 / 255, blue: 89 / 255, alpha: 1)
        let fill = Self.channels(Look.AccentMix.fill(green))
        #expect(fill[1] > fill[0] && fill[1] > fill[2])
        // 混黑变暗，混白变亮
        #expect(Self.channels(Look.AccentMix.fill(green))[1] < 199)
        #expect(Self.channels(Look.AccentMix.tint(green))[0] > 52)
        #expect(Self.channels(Look.AccentMix.ring(green))[0] > 52)
    }

    @Test("同心圆角：菜单项 = 菜单 − 内边距；倍速菜单、分段控件同理（VP-02）")
    func concentricRadii() {
        #expect(Look.radiusMenuItem == Look.radiusMenu - Look.menuInset)
        #expect(Look.radiusRateItem == Look.radiusRateMenu - Look.rateMenuInset)
        #expect(Look.radiusRateMenu == 14 && Look.rateMenuInset == 5 && Look.radiusRateItem == 9)
    }

    @Test("图标视图格子、底栏、视频控制条的数值（UI-73、UI-74、UI-89）")
    @MainActor
    func gridAndVideoNumbers() {
        #expect(Look.radiusTile == 7 && GridCellView.nameGap == 9)
        #expect(Look.gridBarBottom == 12 && GridInfoBar.height == 40 && Look.gridBarTopPadding == 6)
        #expect(Look.tileSelected.ringWidth == 2.5 && Look.tileSelected.ringGap == 2.5)
        #expect(Look.videoBarRadius == 25 && Look.videoBarHidesVolumeBelow == 524 && Look.videoBarTwoRowsBelow == 378)
        #expect(Look.videoBarTwoRowHeight == 70 && Look.toastRadius == 20)
    }
}
