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

extension Look {
    // MARK: 分段控件的滑动胶囊（第三轮细节稿第十三节，参数表 segmentSpring / segmentText / segmentThumb / segmentReduced）

    /// 选中胶囊从旧位置滑到新位置、宽度一起变：响应 0.32 秒、阻尼比 0.78（过冲约 2%，约 0.42 秒停稳）
    static let segmentSpring = Animation.spring(response: 0.32, dampingFraction: 0.78)
    /// 文字颜色过渡：0.2 秒，cubic-bezier(.2,.8,.2,1)
    static let segmentText = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2)
    /// 减少动态效果时：胶囊不位移，旧的淡出、新的淡入，文字也一样，0.15 秒 ease-out
    static let segmentReduced = Animation.easeOut(duration: 0.15)
    /// 分段文字：未选中白 74%，悬停白 95%，按下白 60%，选中白 100%；悬停和按下都不加底
    static let segmentTextIdle = Color.white.opacity(0.74)
    static let segmentTextHover = Color.white.opacity(0.95)
    static let segmentTextPress = Color.white.opacity(0.60)
    static let segmentTextOn = Color.white

    /// 类型分段的选中胶囊：白 20% → 14.5%，`0 1 4 黑 14%`，内圈 0.5 点白 10%，上沿 0.5 点白 14%
    static let segmentThumbType = LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.145)], startPoint: .top, endPoint: .bottom)
    static let segmentThumbTypeRing = Color.white.opacity(0.10)
    static let segmentThumbTypeSheen = Color.white.opacity(0.14)
    static let segmentThumbTypeShadow = Shadow.drop(y: 1, blur: 4, .black.opacity(0.14))
    /// 视图切换的选中块：圆角 8，白 14%（fillOn）
    static let segmentThumbViewRadius: CGFloat = 8
    /// 筛选面板分段的选中块：圆角 6（radiusSegmentItem），白 19% → 13%，`0 1 2 黑 25%`，上沿 0.5 点白 10%
    static let segmentThumbFilter = LinearGradient(colors: [Color.white.opacity(0.19), Color.white.opacity(0.13)], startPoint: .top, endPoint: .bottom)
    /// 筛选面板分段的槽：底 #101113 39%，内阴影 `inset 0 .5 1 黑 25%`（第三轮第 43 条）
    static let segmentTrack = Color(red: 0x10 / 255, green: 0x11 / 255, blue: 0x13 / 255).opacity(0.39)

    // MARK: 标题栏（规格 7.3，补充项出处 material.css）

    /// 标题栏底带（VP-01，`.titlebar`）：#18191A 10% → #161719 94% 62% → #151617 31% 91% → 透明，高 58
    static let titleBarBand = LinearGradient(stops: [
        .init(color: Color(red: 0x18 / 255, green: 0x19 / 255, blue: 0x1A / 255), location: 0.10),
        .init(color: Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x19 / 255).opacity(0xEF / 255), location: 0.62),
        .init(color: Color(red: 0x15 / 255, green: 0x16 / 255, blue: 0x17 / 255).opacity(0x50 / 255), location: 0.91),
        .init(color: .clear, location: 1),
    ], startPoint: .top, endPoint: .bottom)
    static let titleBarBandHeight: CGFloat = 58
    /// 类型分段的底板（VP-08，`.modes`）：白 7% → 4.7%，1 点白 7% 描边，内上沿 1 点白 2%
    static let typeTrack = LinearGradient(colors: [Color.white.opacity(0x12 / 255), Color.white.opacity(0x0C / 255)], startPoint: .top, endPoint: .bottom)
    static let typeTrackStroke = Color.white.opacity(0x12 / 255)
    /// 工具栏按钮未选中的图标颜色（`.titlebar .viewgroup .ib` #BBBDC1）
    static let toolbarIconIdle = Color(red: 0xBB / 255, green: 0xBD / 255, blue: 0xC1 / 255)
    /// 计数的字（`.counter` #BBBDC0，12.5 号常规）
    static let counterText = Color(red: 0xBB / 255, green: 0xBD / 255, blue: 0xC0 / 255)
    /// 筛选按钮开着或有条件时的底（`polish.css .filterbtn.on`：强调色 18%）
    static var filterOnFill: Color { accent.opacity(0.18) }

    // MARK: 边栏（规格 7.5，补充项出处 material.css / polish.css）

    /// 停靠边栏底（VP-13，`.side:not(.floating):before`）：165° 渐变 #262729 → #1D1E20 88%
    static let sidebarDocked = LinearGradient(colors: [Color(red: 0x26 / 255, green: 0x27 / 255, blue: 0x29 / 255),
                                                       Color(red: 0x1D / 255, green: 0x1E / 255, blue: 0x20 / 255)],
                                              startPoint: UnitPoint(x: 0.37, y: 0), endPoint: UnitPoint(x: 0.63, y: 0.88))
    /// 浮出边栏底（VP-23，`.side.floating`）：153° #333538 90% → #212225 94%；描边 glassStroke，阴影 shadowPanel，圆角 17
    static let sidebarFloating = LinearGradient(colors: [Color(red: 0x33 / 255, green: 0x35 / 255, blue: 0x38 / 255).opacity(0xE6 / 255),
                                                         Color(red: 0x21 / 255, green: 0x22 / 255, blue: 0x25 / 255).opacity(0xEF / 255)],
                                                startPoint: UnitPoint(x: 0.27, y: 0), endPoint: UnitPoint(x: 0.73, y: 1))
    static let sidebarFloatingRadius: CGFloat = 17
    /// 浮出时压暗（VP-24，`.shade` #0004：黑约 27%）
    static let sidebarOverlayDim: Double = 0x44 / 255
    /// 边栏普通行：名字（`.side` 字色 #E6E7E9 一类，13.5 号常规），图标 #C2C5C9（VP-15 `.tree-label .ic`）
    static let sidebarRowText = NSColor(srgbRed: 0xE8 / 255, green: 0xE9 / 255, blue: 0xEB / 255, alpha: 1)
    static let sidebarRowIcon = NSColor(srgbRed: 0xC2 / 255, green: 0xC5 / 255, blue: 0xC9 / 255, alpha: 1)
    /// 边栏当前行（VP-16）：白 13%（照 SB-15）；当前行悬停白 14%（`.tree-row.current:hover` #ffffff23）
    static let sidebarCurrentFill = NSColor.white.withAlphaComponent(0.13)
    /// 边栏悬停（VP-17，`.tree-row:hover` 白 6%）；按下 fillPress
    static let sidebarHoverFill = NSColor.white.withAlphaComponent(0x0F / 255)
    static let sidebarPressFill = NSColor.white.withAlphaComponent(0.15)
    /// 变淡的行（VP-20，`.tree-row.offline`：字 #989A9E、图标 #8D9094）
    static let sidebarOfflineText = NSColor(srgbRed: 0x98 / 255, green: 0x9A / 255, blue: 0x9E / 255, alpha: 1)
    static let sidebarOfflineIcon = NSColor(srgbRed: 0x8D / 255, green: 0x90 / 255, blue: 0x94 / 255, alpha: 1)
    /// 展开三角（VP-21，`.triangle`）：#8F9195，这一行悬停时 #F6F7F8
    static let sidebarTriangle = NSColor(srgbRed: 0x8F / 255, green: 0x91 / 255, blue: 0x95 / 255, alpha: 1)
    static let sidebarTriangleHover = NSColor(srgbRed: 0xF6 / 255, green: 0xF7 / 255, blue: 0xF8 / 255, alpha: 1)
    /// 拖宽把手悬停时边缘的线（`.resize:hover:after` 1 点白 34%）
    static let sidebarResizeHover = Color.white.opacity(0x57 / 255)

    // MARK: 浮层玻璃（VP-11：筛选面板；路径菜单用系统菜单，见规格 7.15 第 1 项）

    /// 浮层底（material.css 第 121 行）：151° rgba(49,50,53,.85) → rgba(35,36,39,.9) 83%，下面垫一层模糊
    static let popupGlass = LinearGradient(stops: [
        .init(color: Color(red: 49 / 255, green: 50 / 255, blue: 53 / 255).opacity(0.85), location: 0),
        .init(color: Color(red: 35 / 255, green: 36 / 255, blue: 39 / 255).opacity(0.90), location: 0.83),
    ], startPoint: UnitPoint(x: 0.26, y: 0), endPoint: UnitPoint(x: 0.74, y: 1))
}

extension View {
    /// 浮层玻璃（VP-11）：模糊 + popupGlass 渐变，glassStroke 1 点描边，上沿 glassSheen，shadowMenu
    func lookPopupGlass<S: InsettableShape>(_ shape: S) -> some View {
        background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Look.popupGlass)
            }
            .compositingGroup()
            .lookShadow(Look.shadowMenu, in: shape)
        }
            .overlay(shape.strokeBorder(Look.glassStroke, lineWidth: Look.glassStrokeWidth))
            .overlay(alignment: .top) {
                shape.strokeBorder(Look.glassSheen, lineWidth: Look.glassSheenWidth).padding(Look.glassStrokeWidth)
                    .mask(alignment: .top) { Rectangle().frame(height: 3) }
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - 乙补充

/// 乙包（大图区）用到、参数表里有但上面没建的常量，以及规格 7.1 里写着“补充”的底色（出处见各行注释）
extension Look {
    // MARK: 边距、照片区（参数表 edgeInset，UI-52、UI-60、UI-63）

    /// 浮在窗口里的东西离窗口边 / 边栏边 / 信息面板边：翻页键、信息面板、选中缩略图外圈
    static let edgeInset: CGFloat = 16
    /// 窗口矮于这个高度时用矮窗那一套（缩略图栏、照片区下边、信息面板上边，UI-52、UI-53、UI-63）
    static let shortWindowHeight: CGFloat = 550
    /// 照片区下边（缩略图栏显示时）：平时 132，矮窗 116
    static let photoBottomWithStrip: CGFloat = 132
    static let photoBottomWithStripShort: CGFloat = 116
    /// 信息面板给照片让位时照片区的右边距：面板宽 300 + 离窗口右边 16 + 32（UI-60）
    static let panelAvoidRight: CGFloat = 348

    // MARK: 翻页键（参数表 pagerSize、pagerGlass、pagerHover / pagerPress、pagerDisabled、pagerRestRule、pagerPeek）

    /// 直径 44（也是点击范围）
    static let pagerSize: CGFloat = 44
    /// 和照片至少隔 8
    static let pagerPhotoGap: CGFloat = 8
    /// 照片外留白 ≥ edgeInset + pagerSize + 8 = 68 时常驻，否则靠近才出现
    static var pagerRestGutter: CGFloat { edgeInset + pagerSize + pagerPhotoGap }
    /// 鼠标进入这一侧 80 点内算靠近
    static let pagerPeekZone: CGFloat = 80
    /// 靠近时 0.15 秒淡入；离开后等 0.4 秒，0.25 秒淡出
    static let pagerFadeIn: Double = 0.15
    static let pagerFadeOutDelay: Double = 0.4
    static let pagerFadeOut: Double = 0.25
    /// 箭头 20 点、实际线宽约 1.8 点（SF Symbols 的 chevron 用中等字重最接近）
    static let pagerArrowSize: CGFloat = 20
    static let pagerArrow = Color.white.opacity(0.9)
    static let pagerArrowHover = Color.white
    static let pagerArrowDisabled = Color.white.opacity(0.55)
    /// 箭头左右各往外挪 1 点做视觉居中
    static let pagerArrowNudge: CGFloat = 1
    /// 平时：白 17% → 7% 竖向渐变叠在 #262729 46% 上
    static let pagerGlass = PagerFill(top: 0.17, bottom: 0.07, base: Color(red: 0x26 / 255, green: 0x27 / 255, blue: 0x29 / 255).opacity(0.46))
    /// 悬停：白 24% → 12%（底 #2C2D2F 50%）
    static let pagerHover = PagerFill(top: 0.24, bottom: 0.12, base: Color(red: 0x2C / 255, green: 0x2D / 255, blue: 0x2F / 255).opacity(0.5))
    /// 按下：白 30% → 17%（底 #303133 52%），缩到 0.92，0.2 秒 cubic-bezier(.2,.8,.2,1) 回弹
    static let pagerPress = PagerFill(top: 0.30, bottom: 0.17, base: Color(red: 0x30 / 255, green: 0x31 / 255, blue: 0x33 / 255).opacity(0.52))
    static let pagerPressScale: CGFloat = 0.92
    static let pagerPressCurve = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2)
    /// 到头：整键透明 40%，箭头白 55%，无阴影，不能点
    static let pagerDisabledOpacity: Double = 0.4

    struct PagerFill {
        let top: Double
        let bottom: Double
        let base: Color
        var gradient: LinearGradient {
            LinearGradient(colors: [Color.white.opacity(top), Color.white.opacity(bottom)], startPoint: .top, endPoint: .bottom)
        }
    }

    // MARK: 环境光、窗口底色、缩略图栏衬底（VP-25、VP-26、VP-27）

    /// 环境光（material.css `.aura`）：模糊 65、透明 32%、饱和 1.04
    static let ambientBlur: CGFloat = 65
    static let ambientOpacity: Double = 0.32
    static let ambientSaturation: Double = 1.04
    /// 窗口底色（material.css `#app`）：画廊 #0E0F10；“环境光背景”关时纯黑（style.css `#app.black`）
    static let stageBackground = Color(red: 0x0E / 255, green: 0x0F / 255, blue: 0x10 / 255)
    static let stageBackgroundAmbientOff = Color.black
    /// 编辑模式的背景照 0.7：色光压暗到 50%（这一轮不改编辑模式）
    static let ambientEditDim = Color(white: 0.5)
    /// 缩略图栏衬底（material.css 里 workspace 的 before 衬底）：从窗口底往上 132（矮窗 116），
    /// 透明 → #121314 66%（40% 处）→ #121314（91% 处）
    static let stripBackdrop = LinearGradient(stops: [
        .init(color: Color(red: 0x12 / 255, green: 0x13 / 255, blue: 0x14 / 255).opacity(0), location: 0),
        .init(color: Color(red: 0x12 / 255, green: 0x13 / 255, blue: 0x14 / 255).opacity(0.66), location: 0.4),
        .init(color: Color(red: 0x12 / 255, green: 0x13 / 255, blue: 0x14 / 255), location: 0.91),
    ], startPoint: .top, endPoint: .bottom)

    // MARK: 缩略图栏、信息行（VP-28、VP-29，UI-53 至 UI-55）

    /// 文件名白 #F3F4F5，尺寸那一段 #BCBEC1，中间的竖线白 20%、1 像素、高 12，两边各隔 12
    static let metaName = Color(red: 0xF3 / 255, green: 0xF4 / 255, blue: 0xF5 / 255)
    static let metaDetail = Color(red: 0xBC / 255, green: 0xBE / 255, blue: 0xC1 / 255)
    static let metaDivider = Color.white.opacity(0.2)
    static let metaDividerHeight: CGFloat = 12
    static let metaGap: CGFloat = 12
    /// 段和段之间：全角空格加中点
    static let metaSeparator = "\u{3000}·\u{3000}"
    /// 没选中的缩略图 83%，悬停和当前那张 100%
    static let thumbDimmed: Double = 0.83
    /// 悬停上移 2，按下缩到 97%
    static let thumbHoverLift: CGFloat = 2
    static let thumbPressScale: CGFloat = 0.97

    // MARK: 信息面板（VP-32、VP-33，UI-63、UI-64）

    /// 圆角 18；底色（polish.css `.info.glass`）：145° 渐变 rgba(50,51,54,.9) → rgba(34,35,38,.94)
    static let panelRadius: CGFloat = 18
    static let panelFill = LinearGradient(colors: [Color(red: 50 / 255, green: 51 / 255, blue: 54 / 255).opacity(0.9),
                                                   Color(red: 34 / 255, green: 35 / 255, blue: 38 / 255).opacity(0.94)],
                                          startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1))
    /// 标题 #F6F6F7、分组标题 #EBEBEC、数值 #ECECEE
    static let panelTitle = Color(red: 0xF6 / 255, green: 0xF6 / 255, blue: 0xF7 / 255)
    static let panelHeading = Color(red: 0xEB / 255, green: 0xEB / 255, blue: 0xEC / 255)
    static let panelValue = Color(red: 0xEC / 255, green: 0xEC / 255, blue: 0xEE / 255)
    /// 镜头一行 #BDBEC1、相机图标 #D6D7DA
    static let panelLens = Color(red: 0xBD / 255, green: 0xBE / 255, blue: 0xC1 / 255)
    static let panelCameraIcon = Color(red: 0xD6 / 255, green: 0xD7 / 255, blue: 0xDA / 255)
    /// 关闭按钮：白 5% 底，悬停白 15%；× 颜色 #DCDDE0
    static let panelCloseFill = Color.white.opacity(0.05)
    static let panelCloseHover = Color.white.opacity(0.15)
    static let panelCloseGlyph = Color(red: 0xDC / 255, green: 0xDD / 255, blue: 0xE0 / 255)
    /// 参数格的底（polish.css `.exif`）：白 5.5%，内圈 1 像素白 6%
    static let exifFill = Color.white.opacity(0.055)
    static let exifRing = Color.white.opacity(0.06)
    /// 次按钮（拷贝信息、在访达中显示）：悬停白 14%，按下白 18%；字 #F2F3F4；下方 `0 0.5 1.5 黑 25%`
    static let secondaryHover = Color.white.opacity(0.14)
    static let secondaryPress = Color.white.opacity(0.18)
    static let secondaryText = Color(red: 0xF2 / 255, green: 0xF3 / 255, blue: 0xF4 / 255)
    static let secondaryShadow: [Shadow] = [.drop(y: 0.5, blur: 1.5, .black.opacity(0.25))]
}

extension View {
    /// 玻璃浮层的描边和上沿高光（glassStroke + glassSheen）：1 点白 13% 一圈，内侧上沿 1 点白 7%
    func lookGlassRim<S: InsettableShape>(_ shape: S) -> some View {
        overlay {
            shape.strokeBorder(Look.glassStroke, lineWidth: Look.glassStrokeWidth)
            shape.inset(by: Look.glassStrokeWidth)
                .strokeBorder(LinearGradient(stops: [.init(color: Look.glassSheen, location: 0), .init(color: .clear, location: 0.08)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: Look.glassSheenWidth)
        }
    }

    /// 缩略图角标的玻璃胶囊（参数表 badge）：底 #121315 58%，背后模糊，内圈 1 像素白 12%，下方一层小阴影
    func lookBadgeCapsule() -> some View { modifier(LookBadgeCapsule()) }
}

private struct LookBadgeCapsule: ViewModifier {
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content
            .background {
                Capsule().fill(Look.badge.fill).background(.ultraThinMaterial, in: Capsule())
            }
            .overlay(Capsule().strokeBorder(Look.badge.ring, lineWidth: Look.hairline(displayScale)))
            .lookShadow(Look.badge.shadow, in: Capsule())
    }
}

/// 乙：大图区几个旧控件里原来写死的颜色，集中到这里（数值照旧）
extension Look {
    /// 新出现的文件：缩略图外 1.5 点白 75% 圈，加 18 点白 28% 光晕
    static let thumbFreshRing = Color.white.opacity(0.75)
    static let thumbFreshGlow = Color.white.opacity(0.28)
    /// 缩略图读不出来时的底（设计稿 .th.err）、生成中的渐变（.th.load）
    static let thumbErrorFill = Color(red: 42 / 255, green: 43 / 255, blue: 48 / 255)
    static let thumbLoadingDark = Color(red: 37 / 255, green: 38 / 255, blue: 43 / 255)
    static let thumbLoadingLight = Color(red: 52 / 255, green: 53 / 255, blue: 59 / 255)
    /// 黄色「预览」角标：黑 62% 底上叠黄 24%，描边 previewTag 38%
    static let previewBadgeBase = Color.black.opacity(0.62)
    static let previewBadgeTint = Theme.yellow.opacity(0.24)
    static let previewBadgeStroke = Theme.previewTag.opacity(0.38)
    /// 信息行里黄色「预览」标签的描边
    static let previewTagStroke = Theme.previewTag.opacity(0.6)
    /// 信息行里的小锁、「正在看 RAW」小标上的 ×
    static let metaLockGlyph = Color.white.opacity(0.72)
    static let peekChipGlyphOpacity: Double = 0.8
    /// 信息面板里相机预览图的说明块：黄 10% 底
    static let cameraNoteFill = Theme.yellow.opacity(0.10)
    /// 小玻璃按钮（PanelButtonStyle，图标视图底栏也用）：白 12% 底、按下 8%，描边白 16%，阴影黑 20%，不能点时 35%
    static let panelButtonFill = Color.white.opacity(0.12)
    static let panelButtonPress = Color.white.opacity(0.08)
    static let panelButtonStroke = Color.white.opacity(0.16)
    static let panelButtonShadow = Color.black.opacity(0.2)
    static let panelButtonDisabledOpacity: Double = 0.35
}

// MARK: - 丙补充
