import AppKit
import SwiftUI

/// v0.8 第二轮界面的视觉数值（技术方案第五部分第 4 节，规格 7.1 VP-01 至 VP-45）。
///
/// 来源是第三轮细节稿 `design/第三轮细节.md` 末尾的“视觉参数表”（设计稿 `src/preview/polish.css` 开头那组变量）：
/// 表里每一行在这里都有一个同名常量，注释写它用在哪。透明度是白色或黑色叠在下面内容上的比例。
/// 视图里不写死颜色、阴影、线宽，都引用这里；没改到的界面（设置窗口、编辑模式等）照旧用 `Theme`。
///
/// 准备提交里一次建好，三包只读。缺常量时只加在文件末尾自己那一段（`甲补充` / `乙补充` / `丙补充`），合并时不冲突。
/// 规格 7.1 里写着“补充”的底色（出处是设计稿的 css 选择器，参数表没列），也由用到它的那一包加在自己那一段。
enum Look {
    // MARK: - 强调色（跟着“系统设置 › 外观”的强调色走；青色是品牌色，不在这里，见 Theme.Brand）

    /// 所有控件的强调色来源（默认蓝 #0A84FF）
    static var accent: Color { Color(nsColor: .controlAccentColor) }
    /// 强调色混 15% 黑（深色外观下默认蓝约 #0A6CDB）：菜单高亮、边栏键盘选中行、倍速菜单高亮、主按钮底、筛选“完成”
    static var accentFill: Color { Color(nsColor: AccentMix.fill(.controlAccentColor)) }
    /// 强调色混 35% 白（约 #5AAEFF）：深色底上的强调色图标、对勾、链接、当前文件夹图标、已排序的序号、筛选已开
    static var accentTint: Color { Color(nsColor: AccentMix.tint(.controlAccentColor)) }
    /// 强调色混 10% 白（约 #3797FF）：图标视图选中框、拖放落点内圈
    static var accentRing: Color { Color(nsColor: AccentMix.ring(.controlAccentColor)) }

    /// 从强调色算出 accentFill / accentTint / accentRing（纯函数，LookTests 用默认蓝核对）。
    /// TODO(丙，LookTests)：照技术方案的比例在 sRGB 里直接混，默认蓝算出来是 #0870D9 / #60AFFF / #2290FF，
    /// 和参数表 #0A6CDB / #5AAEFF / #3797FF 最多差 21（accentRing 的红）。线性 RGB、OKLab 里混也对不齐 ±3；
    /// 写 LookTests 时要先定是改比例还是放宽误差（找负责人或设计师）
    enum AccentMix {
        static let fillBlack: CGFloat = 0.15
        static let tintWhite: CGFloat = 0.35
        static let ringWhite: CGFloat = 0.10

        static func fill(_ base: NSColor) -> NSColor { mix(base, with: .black, fillBlack) }
        static func tint(_ base: NSColor) -> NSColor { mix(base, with: .white, tintWhite) }
        static func ring(_ base: NSColor) -> NSColor { mix(base, with: .white, ringWhite) }

        /// 在 sRGB 里按比例混：fraction 是 other 占的比例
        static func mix(_ base: NSColor, with other: NSColor, _ fraction: CGFloat) -> NSColor {
            let a = base.usingColorSpace(.sRGB) ?? base
            let b = other.usingColorSpace(.sRGB) ?? other
            let f = min(max(fraction, 0), 1)
            return NSColor(srgbRed: a.redComponent * (1 - f) + b.redComponent * f,
                           green: a.greenComponent * (1 - f) + b.greenComponent * f,
                           blue: a.blueComponent * (1 - f) + b.blueComponent * f,
                           alpha: a.alphaComponent)
        }
    }

    /// 键盘焦点：强调色 62%，3 点宽，离控件 1 点（原生控件用系统焦点环即可，VP-44）
    static var focusRing: Color { accent.opacity(focusRingOpacity) }
    static let focusRingOpacity: Double = 0.62
    static let focusRingWidth: CGFloat = 3
    static let focusRingGap: CGFloat = 1

    // MARK: - 线

    /// 1 个物理像素（2 倍屏 0.5 点，1 倍屏 1 点）：下面所有“分隔线”“内圈”的线宽。不写死 0.5，传环境里的 displayScale
    static func hairline(_ displayScale: CGFloat) -> CGFloat { 1 / max(displayScale, 1) }
    /// 分隔线，白 12%，线宽 hairline：信息面板、菜单、筛选面板、图标视图底栏、欢迎页最近打开
    static let separator = Color.white.opacity(0.12)
    /// 工具栏竖线，白 14%，1 点 × 16 点：视图切换前、工具组里
    static let toolbarDivider = Color.white.opacity(0.14)
    static let toolbarDividerSize = CGSize(width: 1, height: 16)
    /// 停靠边栏和看图区的交界，白 10%，线宽 hairline，从窗口顶贯通到窗口底（VP-13）
    static let sidebarEdge = Color.white.opacity(0.10)
    /// 停靠边栏顶部的高光：白 2.8% → 0，从窗口顶往下 180 点，叠在边栏底色上（VP-13）
    static let sidebarSheen = LinearGradient(colors: [Color.white.opacity(0.028), Color.white.opacity(0)],
                                             startPoint: .top, endPoint: .bottom)
    static let sidebarSheenHeight: CGFloat = 180
    /// 窗口外沿：外 1 像素黑 85%；内 1 像素白 14%；顶边再加 1 点白 8%。原生窗口自带，自绘时才用（VP-45）
    static let windowRim = Rim(outer: Color.black.opacity(0.85), inner: Color.white.opacity(0.14), topExtra: Color.white.opacity(0.08))

    struct Rim {
        let outer: Color
        let inner: Color
        let topExtra: Color
    }

    // MARK: - 玻璃浮层（VP-11、VP-23、VP-32、VP-41；macOS 15 换系统半透明材质，描边和阴影照这里，VP-43）

    /// 所有玻璃浮层的描边，1 点白 13%：路径菜单、筛选面板、信息面板、浮出边栏、视频条、倍速菜单、提示条
    static let glassStroke = Color.white.opacity(0.13)
    static let glassStrokeWidth: CGFloat = 1
    /// 内侧上沿 1 点白 7%，和 glassStroke 一起用
    static let glassSheen = Color.white.opacity(0.07)
    static let glassSheenWidth: CGFloat = 1

    // MARK: - 阴影（一层层叠，`.lookShadow(_:in:)`）

    /// 一层阴影，数值照 css 的 box-shadow 写：`0 y blur 颜色`；`spread` 大于 0、`blur` 为 0 的是“外沿”那一圈实线
    struct Shadow: Equatable {
        let color: Color
        var blur: CGFloat = 0
        var y: CGFloat = 0
        var spread: CGFloat = 0

        /// 外沿 n 点的一圈（css `0 0 0 n`）
        static func edge(_ width: CGFloat, _ color: Color) -> Shadow { Shadow(color: color, spread: width) }
        /// css `0 y blur 颜色`
        static func drop(y: CGFloat, blur: CGFloat, _ color: Color) -> Shadow { Shadow(color: color, blur: blur, y: y) }

        /// SwiftUI 的 shadow 半径约等于 css 模糊值的一半
        var radius: CGFloat { blur / 2 }
    }

    /// 外沿 0.5 点黑 50%；`0 2 6 黑 22%`；`0 14 36 黑 42%`：路径菜单、更多菜单、筛选面板、倍速菜单、提示条
    static let shadowMenu: [Shadow] = [.edge(0.5, .black.opacity(0.5)),
                                       .drop(y: 2, blur: 6, .black.opacity(0.22)),
                                       .drop(y: 14, blur: 36, .black.opacity(0.42))]
    /// 外沿 0.5 点黑 45%；`0 4 12 黑 18%`；`0 20 50 黑 34%`：信息面板、浮出边栏
    static let shadowPanel: [Shadow] = [.edge(0.5, .black.opacity(0.45)),
                                        .drop(y: 4, blur: 12, .black.opacity(0.18)),
                                        .drop(y: 20, blur: 50, .black.opacity(0.34))]
    /// 外沿 0.5 点黑 40%；`0 2 6 黑 18%`；`0 10 28 黑 28%`：视频控制条、拖动时间提示、照片两侧箭头悬停、铺满窗口的退出按钮
    static let shadowBar: [Shadow] = [.edge(0.5, .black.opacity(0.40)),
                                      .drop(y: 2, blur: 6, .black.opacity(0.18)),
                                      .drop(y: 10, blur: 28, .black.opacity(0.28))]

    // MARK: - 填充（VP-02）

    /// 悬停，白 8%
    static let fillHover = Color.white.opacity(0.08)
    /// 按下，白 15%（不再整体变暗）
    static let fillPress = Color.white.opacity(0.15)
    /// 工具栏按钮打开 / 选中（信息、当前视图），白 14%
    static let fillOn = Color.white.opacity(0.14)
    /// 次按钮底、“无标签”胶囊，白 10%
    static let fillButton = Color.white.opacity(0.10)

    // MARK: - 按钮（VP-37）

    /// 次按钮、主按钮的上沿高光：内侧上沿 0.5 点白 12%（主按钮白 28%）
    static let buttonSheen = Color.white.opacity(0.12)
    static let buttonSheenPrimary = Color.white.opacity(0.28)
    static let buttonSheenWidth: CGFloat = 0.5
    /// 主按钮：欢迎页“打开…”、空文件夹“显示文件夹边栏”、筛选“清除筛选”“完成”
    static let primaryButton = PrimaryButtonSpec()

    /// accentFill 底，上叠白 10% → 0 渐变，白字中等；外沿 0.5 点黑 25%；`0 1 3 黑 30%`；悬停亮 8%，按下暗 10%
    struct PrimaryButtonSpec {
        var fill: Color { Look.accentFill }
        let gloss = LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom)
        let text = Color.white
        let weight: Font.Weight = .medium
        let shadow: [Shadow] = [.edge(0.5, .black.opacity(0.25)), .drop(y: 1, blur: 3, .black.opacity(0.30))]
        /// 悬停时提亮、按下时压暗的比例
        let hoverBrighten: Double = 0.08
        let pressDarken: Double = 0.10
    }

    // MARK: - 圆角和内边距（同心：内项 = 外框 − 内边距）

    /// 菜单外框（路径菜单、筛选面板等浮层，VP-11）
    static let radiusMenu: CGFloat = 16
    static let menuInset: CGFloat = 6
    /// 菜单项高亮（VP-12）
    static let radiusMenuItem: CGFloat = radiusMenu - menuInset
    /// 筛选面板分段控件
    static let radiusSegment: CGFloat = 9
    static let segmentInset: CGFloat = 3
    static let radiusSegmentItem: CGFloat = radiusSegment - segmentInset
    /// 视频倍速菜单
    static let radiusRateMenu: CGFloat = 14
    static let rateMenuInset: CGFloat = 5
    static let radiusRateItem: CGFloat = radiusRateMenu - rateMenuInset
    /// 缩略图栏的缩略图（VP-29）
    static let radiusThumb: CGFloat = 6
    /// 图标视图的缩略图（VP-34）
    static let radiusTile: CGFloat = 7

    // MARK: - 角标和缩略图（VP-29、VP-30、VP-34）

    /// 星级、时长、保护角标；收起缩略图栏后标题里的星级（VP-07、VP-30）
    static let badge = BadgeSpec()

    /// 胶囊；底 #121315 58%，背后模糊 10、饱和 1.6；内圈 1 像素白 12%；`0 0.5 1.5 黑 25%`；字 10 号（图标视图 11 号）半粗、等宽数字
    struct BadgeSpec {
        let fill = Color(red: 0x12 / 255, green: 0x13 / 255, blue: 0x15 / 255).opacity(0.58)
        let backdropBlur: CGFloat = 10
        let backdropSaturation: Double = 1.6
        /// 内圈，线宽 hairline
        let ring = Color.white.opacity(0.12)
        let shadow: [Shadow] = [.drop(y: 0.5, blur: 1.5, .black.opacity(0.25))]
        let fontSize: CGFloat = 10
        let gridFontSize: CGFloat = 11
        let weight: Font.Weight = .semibold
        /// 字体：半粗、等宽数字；grid 为 true 时 11 号
        func font(grid: Bool = false) -> Font {
            .system(size: grid ? gridFontSize : fontSize, weight: weight).monospacedDigit()
        }
    }

    /// 所有缩略图的内圈，1 像素白 14%（线宽 hairline）
    static let thumbEdge = Color.white.opacity(0.14)
    /// 缩略图栏当前一张：白 2 点、离图 2 点，外面 2 点 #101112 隔开，`0 4 12 黑 45%`
    static let thumbSelected = ThumbSelectedSpec()

    struct ThumbSelectedSpec {
        let ring = Color.white
        let ringWidth: CGFloat = 2
        let ringGap: CGFloat = 2
        let separation = Color(red: 0x10 / 255, green: 0x11 / 255, blue: 0x12 / 255)
        let separationWidth: CGFloat = 2
        let shadow: [Shadow] = [.drop(y: 4, blur: 12, .black.opacity(0.45))]
    }

    /// 图标视图选中项：2.5 点 accentRing，离图 2.5 点
    static let tileSelected = TileSelectedSpec()

    struct TileSelectedSpec {
        var ring: Color { Look.accentRing }
        let ringWidth: CGFloat = 2.5
        let ringGap: CGFloat = 2.5
    }

    // MARK: - 图标

    /// 工具栏图标、视频条图标的实际线宽 1.45 点
    static let iconStrokeToolbar: CGFloat = 1.45
    /// 边栏、菜单、信息面板、欢迎页的图标的实际线宽 1.3 点
    static let iconStrokeList: CGFloat = 1.3

    // MARK: - 字

    /// 全部文字只用三档字重：常规 400 / 中等 500 / 半粗 600，不用其他值
    static let fontWeights: [Font.Weight] = [.regular, .medium, .semibold]

    /// 等宽数字：序号、类型数量、缩放比例、信息面板数值、角标、筛选数量、视频时间
    static func numbers(_ font: Font) -> Font { font.monospacedDigit() }

    /// 视频条两侧时间、拖动提示：系统字体 12 号中等、等宽数字；总时长白 62%（VP-41）
    static let videoTime = Font.system(size: 12, weight: .medium).monospacedDigit()
    static let videoTimeTotal = Color.white.opacity(0.62)

    /// 信息面板左侧标签、参数格子小字（11 号），#A9ABAF（VP-33）
    static let labelSecondary = Color(red: 0xA9 / 255, green: 0xAB / 255, blue: 0xAF / 255)
    static let labelSecondarySize: CGFloat = 11

    /// 边栏“个人收藏”“位置”组标题：#97999D，11.5 号半粗，字距 0.1（VP-14）
    static let sectionHeader = Color(red: 0x97 / 255, green: 0x99 / 255, blue: 0x9D / 255)
    static let sectionHeaderFont = Font.system(size: 11.5, weight: .semibold)
    static let sectionHeaderTracking: CGFloat = 0.1
}

extension View {
    /// 按 Look.shadowMenu / shadowPanel / shadowBar 一层层叠阴影；“外沿”那一圈画在 shape 外面
    func lookShadow<S: InsettableShape>(_ layers: [Look.Shadow], in shape: S) -> some View {
        var view = AnyView(self)
        for layer in layers {
            if layer.blur == 0 && layer.spread > 0 {
                view = AnyView(view.background(shape.inset(by: -layer.spread).strokeBorder(layer.color, lineWidth: layer.spread)))
            } else {
                view = AnyView(view.shadow(color: layer.color, radius: layer.radius, y: layer.y))
            }
        }
        return view
    }
}

// MARK: - 甲补充

// MARK: - 乙补充

// MARK: - 丙补充
