import AppKit
import SwiftUI

/// 一个键帽（设计稿 .kc：最小宽 22，高 22，左右 6，圆角 6，白 10% 底，白 8% 边，500 12pt）。
/// v0.8 多了几种样子（KC-06、KC-21、KC-68，画板 502–505）：改过的（强调色）、固定键（虚线框灰字，只用在“不能改的”一组）、
/// 未设置（虚线框灰字、常规字重）、正在录（强调色描边加光晕）、系统提示（黄色）。
/// 2026-12-20 画板 567 的空位 2026-12-21 晚去掉了（一个动作一个键，8.37 KO-12）
struct KeyCap: View {
    enum Style: Hashable, Sendable {
        case normal, changed, fixed, unset, recording, warning
    }

    /// 0.7 的写法（`KeyCap(key: .text("⌥1"))`），常用文件夹设置页还在用
    enum Key: Hashable, Sendable {
        case text(String)
    }

    let text: String
    var style: Style = .normal
    /// 鼠标停在上面（能点的键帽底色变白 18%，KC-11）
    var hovering = false
    /// 设置表里最窄 24（KC-05）；速查表、提示里照 0.7 是 22
    var minWidth: CGFloat = 22

    init(text: String, style: Style = .normal, hovering: Bool = false, minWidth: CGFloat = 22) {
        self.text = text
        self.style = style
        self.hovering = hovering
        self.minWidth = minWidth
    }

    init(key: Key) {
        switch key {
        case .text(let t): self.init(text: t)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Text(verbatim: text)
            .font(.system(size: 12, weight: style == .unset || style == .recording ? .regular : .medium))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, style == .recording ? 9 : 6)
            .frame(minWidth: minWidth, minHeight: 22, maxHeight: 22)
            .background(shape.fill(fill))
            .overlay { border(shape) }
            .overlay {
                if style == .recording {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Theme.accent.opacity(0.28), lineWidth: 3).padding(-1.5)
                }
            }
    }

    private var foreground: Color {
        switch style {
        case .normal, .recording: .white
        case .changed: KeyCap.changedText
        case .fixed, .unset: Theme.text3
        case .warning: Color(red: 1, green: 229 / 255, blue: 138 / 255)          // #ffe58a
        }
    }

    private var fill: Color {
        switch style {
        case .normal: Color.white.opacity(hovering ? 0.18 : 0.1)
        case .changed: hovering ? Color.white.opacity(0.18) : Theme.accent.opacity(0.2)
        case .fixed, .unset: hovering ? Color.white.opacity(0.08) : .clear
        case .recording: Theme.accent.opacity(0.14)
        case .warning: Color(red: 1, green: 214 / 255, blue: 10 / 255).opacity(0.14)
        }
    }

    @ViewBuilder private func border(_ shape: RoundedRectangle) -> some View {
        switch style {
        case .normal: shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        case .changed: shape.strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1)
        case .fixed: shape.strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
        case .unset: shape.strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
        case .recording: shape.strokeBorder(Theme.accent, lineWidth: 1.5)
        case .warning: shape.strokeBorder(Color(red: 1, green: 214 / 255, blue: 10 / 255).opacity(0.75), lineWidth: 1)
        }
    }

    /// 改过的键的字色：强调色掺白（设计稿默认蓝色时是 #cfe6ff）
    static var changedText: Color {
        Color(nsColor: NSColor.controlAccentColor.blended(withFraction: 0.78, of: .white) ?? .white)
    }
}
