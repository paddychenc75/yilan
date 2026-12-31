import AppKit
import SwiftUI

/// 一览的界面色，按用途取值。影像本身、特效和导出内容不参与换色。
enum YilanColor {
    private enum Palette {
        static let jade = Color(hex: 0x90D9C4)
        static let ink = Color(hex: 0x12201D)
        static let porcelain = Color(hex: 0xECF2EF)
    }

    static let surfaceCanvas = Color(hex: 0x151718)
    static let surfaceSidebar = Color(hex: 0x202425)
    static let textPrimary = Color(hex: 0xF1F4F2)
    static let textSecondary = Color(hex: 0xC3C9C9)
    /// 第三级：补充说明、快捷键、灰掉的数值。面板底上仍不低于 4.5∶1
    static let textTertiary = Color(hex: 0x9AA1A1)

    static let actionPrimary = Palette.jade
    static let actionPrimaryHighContrast = Palette.porcelain
    static let onPrimary = Palette.ink
    static let hintOpacity = 0.76
    static let onPrimaryHint = onPrimary.opacity(hintOpacity)

    static func primaryLabel(active: Bool, enabled: Bool) -> Color {
        active && enabled ? onPrimary : .primary
    }

    static let actionDestructive = Color(hex: 0xB43736)

    static let hover = Color.white.opacity(0.08)
    static let hoverOnFill = Color.white.opacity(0.16)
    /// 分段和胶囊没选中时的底
    static let choiceTrack = Color.white.opacity(0.11)
    static let pressed = Color.white.opacity(0.20)
    /// 确认框里资料框的底和描边，进度线的底
    static let boxFill = Color.white.opacity(0.06)
    static let boxStroke = Color.white.opacity(0.09)
    static let progressTrack = Color.white.opacity(0.17)
    /// 分隔线
    static let divider = Color.white.opacity(0.12)
    static let dividerOverPhoto = Color.white.opacity(0.24)
    static let dividerHighContrast = Color.white.opacity(0.38)
    /// 行内提示的出错和提醒
    static let error = Color(hex: 0xFF8A80)
    static let warning = Theme.yellow
    /// 旁边已有玉青主按钮时，播放键的底
    static let playFill = Color.white.opacity(0.19)
    static let playHover = Color.white.opacity(0.31)
    static let playPressed = Color.white.opacity(0.40)

    /// 玉青实底的悬停和按下
    static func primaryFill(pressed: Bool, hovering: Bool, contrast: Bool = false) -> Color {
        if contrast { return actionPrimaryHighContrast }
        return pressed ? Color(hex: 0x74BCA8) : hovering ? Color(hex: 0xA9E6D4) : actionPrimary
    }

    static let selection = Palette.jade.opacity(0.17)
    static let selectionHover = Palette.jade.opacity(0.23)
    static let selectionPressed = Palette.jade.opacity(0.34)
    static let selectionLabel = Palette.jade

    /// 同一色相由形态区分语义。选中框常驻，键盘焦点只跟随当前响应者。
    static let selectionRing = Palette.jade
    static let focus = Palette.jade
    static let control = Palette.jade
    static let link = Palette.jade
    /// 键盘定位行与菜单使用深色底，保证浅色标签可读。
    static let highlightFill = Color(hex: 0x205C50)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
