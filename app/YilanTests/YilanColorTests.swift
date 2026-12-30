import AppKit
import SwiftUI
import Testing
@testable import Yilan

/// 验证绘制前的语义色。透明色先在不透明底上按 sRGB 合成，再计算相对亮度。
@MainActor @Suite("一览语义色与文字对比度")
struct YilanColorTests {
    private func sRGB(_ color: Color) throws -> NSColor {
        try #require(NSColor(color).usingColorSpace(.sRGB))
    }

    private func composite(_ color: Color, over base: NSColor) throws -> NSColor {
        let ink = try sRGB(color)
        let alpha = ink.alphaComponent
        return NSColor(srgbRed: ink.redComponent * alpha + base.redComponent * (1 - alpha),
                       green: ink.greenComponent * alpha + base.greenComponent * (1 - alpha),
                       blue: ink.blueComponent * alpha + base.blueComponent * (1 - alpha),
                       alpha: 1)
    }

    private func luminance(_ color: NSColor) -> Double {
        func linear(_ channel: CGFloat) -> Double {
            let c = Double(channel)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent)
             + 0.7152 * linear(color.greenComponent)
             + 0.0722 * linear(color.blueComponent)
    }

    private func contrast(_ text: Color, on background: NSColor) throws -> Double {
        let a = luminance(try composite(text, over: background))
        let b = luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("系统控件资源与一览玉青一致，深色高亮保持文字对比度")
    func controlPalette() throws {
        let asset = try #require(NSColor(named: "AccentColor")?.usingColorSpace(.sRGB))
        let jade = try sRGB(YilanColor.control)
        let fill = try sRGB(YilanColor.highlightFill)
        #expect(abs(asset.redComponent - jade.redComponent) < 0.001)
        #expect(abs(asset.greenComponent - jade.greenComponent) < 0.001)
        #expect(abs(asset.blueComponent - jade.blueComponent) < 0.001)
        #expect(try contrast(YilanColor.textPrimary, on: fill) >= 4.5)
        #expect(try contrast(YilanColor.onPrimary, on: jade) >= 4.5)
        #expect(try contrast(YilanColor.link, on: sRGB(YilanColor.surfaceSidebar)) >= 4.5)
    }

    @Test("主操作与破坏操作在 sRGB 下保持各自的底色和不透明度")
    func actionSurfaces() throws {
        for (color, hex) in [(YilanColor.actionPrimary, 0x90D9C4), (YilanColor.actionDestructive, 0xB43736)] {
            let base = try sRGB(color)
            #expect(base.alphaComponent == 1)
            #expect(LookTests.maxDiff(base, hex) <= 1)
        }
    }

    @Test("打开文件夹及 ⌘O 在普通和增强对比度下清晰，破坏操作可用白字")
    func buttonText() throws {
        let regular = try sRGB(YilanColor.actionPrimary)
        let increased = try sRGB(YilanColor.actionPrimaryHighContrast)
        let hint = try sRGB(YilanColor.onPrimaryHint)
        #expect(abs(hint.alphaComponent - 0.76) < 0.005)
        for surface in [regular, increased] {
            let labelRatio = try contrast(YilanColor.onPrimary, on: surface)
            let hintRatio = try contrast(YilanColor.onPrimaryHint, on: surface)
            #expect(labelRatio >= 4.5)
            #expect(hintRatio >= 4.5 && hintRatio < labelRatio)
        }
        let normalRatio = try contrast(YilanColor.onPrimary, on: regular)
        #expect(try contrast(YilanColor.onPrimary, on: increased) > normalRatio)
        let destructive = try sRGB(YilanColor.actionDestructive)
        #expect(try contrast(.white, on: destructive) >= 4.5)
    }

    @Test("画布和侧栏分别叠加悬停、按下或选中后，正文、次要文字及选中标签仍清晰")
    func rowStates() throws {
        for color in [YilanColor.surfaceCanvas, YilanColor.surfaceSidebar] {
            let base = try sRGB(color)
            #expect(base.alphaComponent == 1)
            let hover = try composite(YilanColor.hover, over: base)
            let pressed = try composite(YilanColor.pressed, over: base)
            let selected = try composite(YilanColor.selection, over: base)
            #expect(luminance(hover) > luminance(base))
            #expect(luminance(pressed) > luminance(hover))
            #expect(luminance(selected) > luminance(hover))
            #expect(try contrast(YilanColor.selectionLabel, on: selected) >= 4.5)
            for surface in [base, hover, pressed, selected] {
                let primary = try contrast(YilanColor.textPrimary, on: surface)
                let secondary = try contrast(YilanColor.textSecondary, on: surface)
                #expect(primary > secondary && secondary >= 4.5)
            }
        }
    }

    @Test("三级文字在弹出面板、提示条、确认框和侧栏的底上由亮到暗，都不低于 4.5∶1")
    func textLevels() throws {
        let black = try sRGB(.black)
        let bases = [try sRGB(YilanColor.surfaceSidebar), try composite(YilanPopover.surface, over: black),
                     try composite(YilanPopover.surface, over: sRGB(.white)), try composite(Look.toastSolid, over: sRGB(YilanColor.surfaceCanvas))]
        for base in bases {
            let levels = try [YilanColor.textPrimary, YilanColor.textSecondary, YilanColor.textTertiary].map { try contrast($0, on: base) }
            #expect(levels[0] > levels[1] && levels[1] > levels[2] && levels[2] >= 4.5)
        }
    }
}
