import AppKit
import Foundation
import Testing
@testable import Yilan

/// 视觉数值（v0.8 第二轮界面，技术方案第五部分第 4 节、7.1）
@Suite("视觉数值（Look）")
struct LookTests {
    static func channels(_ color: NSColor) -> [Int] {
        let c = color.usingColorSpace(.sRGB)!
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    static func hex(_ value: Int) -> [Int] { [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF] }

    static func maxDiff(_ color: NSColor, _ reference: Int) -> Int {
        zip(channels(color), hex(reference)).map { abs($0 - $1) }.max()!
    }

    @Test("网格、文件夹和拖放共用选中框，焦点有独立的透明度")
    func jadeRings() {
        #expect(Look.tileSelected.ring == YilanColor.selectionRing)
        #expect(Look.thumbSelected.ring == Look.tileSelected.ring)
        #expect(Look.gridSliderFill == YilanColor.control)
        #expect(Look.accentRing == YilanColor.actionPrimary)
        #expect(Look.focusRing == YilanColor.focus.opacity(Look.focusRingOpacity))
        #expect(Look.focusRing != Look.accentRing)
    }

    @Test("设置、链接和旧视图都从语义色取值")
    func interactionColors() {
        #expect(Theme.accent == YilanColor.control)
        #expect(Look.accent == YilanColor.control)
        #expect(Theme.link == YilanColor.link)
        #expect(Look.accentTint == YilanColor.link)
        #expect(Look.accentFill == YilanColor.highlightFill)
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
