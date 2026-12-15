import AppKit
import SwiftUI

/// 设计稿 01 设计规范里的取值
enum Theme {
    static let stage = Color(red: 5 / 255, green: 5 / 255, blue: 6 / 255)        // #050506
    static let text2 = Color.white.opacity(0.68)
    static let text3 = Color.white.opacity(0.44)
    static let yellow = Color(red: 1, green: 214 / 255, blue: 10 / 255)            // #FFD60A
    /// 「相机预览图」标签的文字颜色 #FFE27A（设计稿第 07 章）；底色是 yellow 16%
    static let previewTag = Color(red: 1, green: 226 / 255, blue: 122 / 255)
    static let selectedFill = Color.white.opacity(0.24)
    static let link = Color(red: 100 / 255, green: 181 / 255, blue: 1)             // #64B5FF
    static let danger = Color(red: 1, green: 69 / 255, blue: 58 / 255)              // #FF453A
    /// 控件强调色跟随系统强调色（默认蓝色），不使用品牌色——看图界面保持中性
    static let accent = Color(nsColor: .controlAccentColor)

    /// 品牌色（松石绿）：取自新 App 图标「方案 A1 · 极简三联」（docs/yilan-icon.png，设计稿 design/yilan-icon.png）。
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

    /// v0.8 边栏（通栏，SB-03、SB-04）：标题栏下面的一块玻璃，左 16、上 64（和照片区、信息面板上边同一条线）、
    /// 下 16（和缩略图栏下边同一条线），圆角 20。macOS 26 和 macOS 15 位置、大小、圆角都一样，只换材质
    static let sidebarGlassInset: CGFloat = 16
    static let sidebarGlassTop: CGFloat = imageInsetTop
    static let sidebarGlassRadius: CGFloat = 20

    /// macOS 15 替代玻璃上加的黑色底（不透明度）
    static let legacyGlassTint: Double = 0.32

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension View {
    /// 常规玻璃：标题栏控件、缩略图栏、箭头（设计稿 .g）
    func regularGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        systemGlass(shape, interactive: interactive)
    }

    /// 系统玻璃。macOS 26 起用 Liquid Glass；macOS 15 没有，用半透明的毛玻璃材质加一圈细描边代替。
    /// 全应用只在这里判断系统版本，别处不要直接调用 glassEffect。
    @ViewBuilder
    func systemGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            // 毛玻璃很透，压在很亮的照片上时白字和蓝字看不清（v0.3.1 F1-04）：材质上再铺一层黑 32%
            background(ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.black.opacity(Theme.legacyGlassTint))
            })
            .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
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
            foregroundStyle(Theme.text2)
        } else {
            foregroundStyle(Color.white.opacity(0.9))
                .shadow(color: .black.opacity(0.75), radius: 2.5, y: 1)
                .shadow(color: .black.opacity(0.5), radius: 8)
        }
    }

    /// v0.8 边栏的面板（设计稿 .sbp8，SB-03、SB-04、SB-45）。
    /// macOS 26：和顶部栏胶囊同一种玻璃（glassEffect .regular），不铺灰，只叠一层很淡的白色渐变（上 11%、160 处 5.5%、下 4%），
    /// 描边 1pt 白 15%，阴影 0 8 28 黑 22%。macOS 15：系统边栏材质（SidebarMaterialView），描边白 10%。
    /// raised（自动收起后临时浮出）：玻璃上铺深灰渐变 52,54,60 @86% → 34,35,40 @90%，大阴影 0 24 64 黑 60% 加一圈 0.5pt 黑 40%
    @ViewBuilder
    func sidebarPanel(raised: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.sidebarGlassRadius, style: .continuous)
        let tint = raised
            ? LinearGradient(colors: [Color(red: 52 / 255, green: 54 / 255, blue: 60 / 255).opacity(0.86),
                                      Color(red: 34 / 255, green: 35 / 255, blue: 40 / 255).opacity(0.90)],
                             startPoint: .top, endPoint: .bottom)
            : LinearGradient(stops: [.init(color: .white.opacity(0.11), location: 0),
                                     .init(color: .white.opacity(0.055), location: 0.25),
                                     .init(color: .white.opacity(0.04), location: 1)],
                             startPoint: .top, endPoint: .bottom)
        if #available(macOS 26.0, *) {
            background(shape.fill(tint))
            .glassEffect(.regular, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
            .clipShape(shape)
            .sidebarPanelShadow(raised: raised, shape: shape)
        } else {
            // macOS 15 没有 Liquid Glass：系统边栏材质（窗口内混合）；平时不另铺颜色，浮出时铺同样的深灰
            background(ZStack {
                SidebarMaterialView()
                if raised { shape.fill(tint) }
            })
            .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .clipShape(shape)
            .sidebarPanelShadow(raised: raised, shape: shape)
        }
    }

    /// 边栏玻璃的阴影（CSS 的模糊半径换成 SwiftUI 的 radius 约一半）
    @ViewBuilder
    fileprivate func sidebarPanelShadow<S: Shape>(raised: Bool, shape: S) -> some View {
        if raised {
            overlay(shape.stroke(Color.black.opacity(0.4), lineWidth: 0.5).padding(-0.25))
                .shadow(color: .black.opacity(0.6), radius: 32, y: 24)
        } else {
            shadow(color: .black.opacity(0.22), radius: 14, y: 8)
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

/// 白底主要按钮（设计稿 .btn.pri）
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color(white: 0.07))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(Capsule().fill(.white))
            .shadow(color: .black.opacity(0.3), radius: 7, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
    }
}

/// 玻璃按钮（设计稿 .btn.g）
struct GlassCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .regularGlass(Capsule(), interactive: true)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
    }
}

/// macOS 15 边栏的材质（技术方案第四部分第 9 节）：系统边栏材质、在窗口里混合（透出后面的照片），圆角 20。
/// 只在 macOS 15 上用；macOS 26 用 glassEffect
struct SidebarMaterialView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = Theme.sidebarGlassRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
