import AppKit
import SwiftUI

/// 设计稿 01 设计规范里的取值
enum Theme {
    static let stage = Color(red: 5 / 255, green: 5 / 255, blue: 6 / 255)        // #050506
    static let yellow = Color(red: 1, green: 214 / 255, blue: 10 / 255)            // #FFD60A
    /// 「相机预览图」标签的文字颜色 #FFE27A（设计稿第 07 章）；底色是 yellow 16%
    static let previewTag = Color(red: 1, green: 226 / 255, blue: 122 / 255)
    static let selectedFill = YilanColor.selection
    static let link = YilanColor.link
    static let danger = Color(red: 1, green: 69 / 255, blue: 58 / 255)              // #FF453A
    /// 兼容旧视图的强调色入口。
    static let accent = YilanColor.control

    /// 界面沿用三联画时期的品牌色，「叠片」图标的外观由 AppIcon.icon 单独定义。
    /// v0.7 LG1 新品牌色，负责人 2026-12-08 确认（规格第七部分色值表、设计稿画板 471）；变量名、用途、透明度不变。
    /// 必须和设计稿 yilan-design.html 里 :root 的 --brand-* 保持一致，改一边就要改另一边。
    /// 只用在没有图片时的环境光、拖入遮罩这类非看图界面；不要用在开关、滑块、按钮和看图界面上。
    enum Brand {
        static let teal = Color(hex: 0x1C7C7D)      // --brand-teal，中间调，图标底板渐变中段（旧 #128A80）
        static let jade = Color(hex: 0x63B6AC)      // --brand-jade，亮色，图标底板顶端（旧 #3FC4B0）
        static let tealDeep = Color(hex: 0x093D42)  // --brand-teal-deep，很深，图标中间卡片的天空（旧 #0E3B3B）
        static let sun = Color(hex: 0xF9E1B3)       // --brand-sun，暖奶黄，图标里的太阳；星级也用它（旧 #FFE2A0）
        /// 拖入遮罩的底色：brand-teal-deep 每个通道 ×0.4 压暗（#04181A，旧 #061717），亮度约 20，和旧值相当
        static let tealNight = Color(hex: 0x04181A) // --brand-teal-night
    }

    // 标注页（07 开发标注）里的尺寸
    static let titleBarHeight: CGFloat = 56
    static let imageInsetTop: CGFloat = 64
    static let imageInsetSide: CGFloat = 32
    static let imageInsetBottom: CGFloat = 132          // 缩略图栏上方
    static let imageInsetBottomNoStrip: CGFloat = 24
    // 视频控制条（v0.7 设计稿 402、403）：高 46，最宽 640，浮在画面上、不占位置（画面区和照片相同，VX-01）。
    // 底边距窗口底：缩略图栏显示着 144（缩略图栏上沿再往上 16），平时用 T 收起时 36，铺满和全屏 16（VX-03）
    static let videoBarHeight: CGFloat = 46
    static let videoBarWidth: CGFloat = 640
    static let videoBarBottom: CGFloat = 144
    static let videoBarBottomNoStrip: CGFloat = 36
    static let videoBarBottomFill: CGFloat = 16
    static let compactWidth: CGFloat = 900              // 小于这个宽度：隐藏文件名，分段控件只显示图标
    // 缩略图栏的宽度（最宽 900、全屏 960）在 DockGeometry 里算（v0.8 通栏）

    /// v0.8 第二轮界面的边栏（UI-40、UI-41）：停靠时从窗口顶到底满高，内容从 54 + 12 开始；
    /// 浮出时离窗口左 12、上 54、下 12，圆角 17。macOS 26 和 macOS 15 位置、大小、圆角都一样，只换材质
    static let sidebarGlassInset: CGFloat = 12
    static let sidebarGlassTop: CGFloat = 54
    static let sidebarGlassRadius: CGFloat = 17

    /// macOS 15 替代玻璃上加的黑色底（不透明度）
    static let legacyGlassTint: Double = 0.32

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension EnvironmentValues {
    /// 系统已经负责整颗按钮的交互时，内部标签不再叠加一层悬停和按压反馈。
    @Entry var usesInteractiveGlass = false
}

extension View {
    /// 顶栏各组共用一次玻璃渲染。组间最小间距为 6pt，合并距离设为 0，避免窄窗时相邻胶囊粘连。
    @ViewBuilder
    func toolbarGlassContainer() -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { self }
        } else {
            self
        }
    }

    /// 常规玻璃：标题栏控件、缩略图栏、箭头（设计稿 .g）
    func regularGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        systemGlass(shape, interactive: interactive)
    }

    /// 系统玻璃。macOS 26 起用 Liquid Glass；macOS 15 没有，用半透明的毛玻璃材质加一圈细描边代替。
    /// 全应用只在这里判断系统版本，别处不要直接调用 glassEffect。
    @ViewBuilder
    func systemGlass<S: Shape>(_ shape: S, interactive: Bool = false, enabled: Bool = true) -> some View {
        if #available(macOS 26.0, *) {
            // 关闭透明度时保持控件和弹层锚点的视图身份，背景由调用方提供。
            environment(\.usesInteractiveGlass, enabled && interactive)
                .glassEffect(enabled ? .regular.interactive(interactive) : .identity, in: shape)
        } else {
            // 毛玻璃很透，压在很亮的照片上时白字和蓝字看不清（v0.3.1 F1-04）：材质上再铺一层黑 32%
            background {
                if enabled {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color.black.opacity(Theme.legacyGlassTint))
                }
            }
            .overlay {
                if enabled { shape.stroke(Color.white.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
            }
        }
    }

    /// 直接压在照片上的小字（标题栏的文件夹名）：macOS 15 上加一层阴影，亮照片上也看得清；macOS 26 不变
    @ViewBuilder
    func legacyLegibilityShadow() -> some View {
        if #available(macOS 26.0, *) {
            self
        } else {
            shadow(color: .black.opacity(0.6), radius: 3, y: 1)
        }
    }

    /// 标题栏第二行（文件夹名、计数）：macOS 26 是设计稿的白 68%；
    /// macOS 15 上压在白色照片上太淡（F2-04），改成白 90%，阴影加深（黑 75% 半径 2.5 + 黑 50% 半径 8 的一圈晕）
    @ViewBuilder
    func titleSubtitleStyle() -> some View {
        if #available(macOS 26.0, *) {
            foregroundStyle(YilanColor.textSecondary)
        } else {
            foregroundStyle(Color.white.opacity(0.9))
                .shadow(color: .black.opacity(0.75), radius: 2.5, y: 1)
                .shadow(color: .black.opacity(0.5), radius: 8)
        }
    }

    /// 厚玻璃：卡片、菜单（设计稿 .gt，深灰 78–82%）
    /// 系统玻璃本身很透，上面再铺设计稿的灰色渐变（58,58,64 @78% → 34,34,38 @82%），描边白 11%
    func thickGlass<S: Shape>(_ shape: S) -> some View {
        background(shape.fill(LinearGradient(
            colors: [Color(red: 58 / 255, green: 58 / 255, blue: 64 / 255).opacity(0.78),
                     Color(red: 34 / 255, green: 34 / 255, blue: 38 / 255).opacity(0.82)],
            startPoint: .top, endPoint: .bottom)))
        .systemGlass(shape)
        .overlay(shape.stroke(Color.white.opacity(0.11), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 24)
    }
}
