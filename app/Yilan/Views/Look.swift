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
    /// 在 sRGB 里按比例混，跟着系统强调色变；参数表里的数是默认蓝时的参考。accentRing 的比例按参数表对齐成混白约 17%
    /// （0.174：正好 0.17 时红通道差 3，0.174 两个通道都差 2；技术方案原写 10%，差 21；负责人 2026-12-19 定以设计稿为准）。
    /// 默认蓝算出来和参数表 #0A6CDB / #5AAEFF / #3797FF 每个通道最多差 4 / 6 / 2。
    /// 试过线性 RGB、OKLab：整体都不如 sRGB，所以留在 sRGB
    enum AccentMix {
        static let fillBlack: CGFloat = 0.15
        static let tintWhite: CGFloat = 0.35
        static let ringWhite: CGFloat = 0.174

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
    /// 浮出边栏底（VP-23，2026-12-20 改 UI-133）：不透明，153° #2F3134 → #202124（原来 #333538 90% → #212225 94% 叠在 #0E0F10 上的结果），
    /// 不加背景模糊和系统材质，盖在氛围上不透色；描边 glassStroke，阴影 shadowPanel，圆角 17
    static let sidebarFloating = LinearGradient(colors: [Color(red: 0x2F / 255, green: 0x31 / 255, blue: 0x34 / 255),
                                                         Color(red: 0x20 / 255, green: 0x21 / 255, blue: 0x24 / 255)],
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
    // MARK: 边距、照片区（参数表 edgeInset，UI-52、UI-63）

    /// 浮在窗口里的东西离窗口边 / 边栏边 / 信息面板边：翻页键、信息面板、选中缩略图外圈
    static let edgeInset: CGFloat = 16
    /// 窗口矮于这个高度时用矮窗那一套（缩略图栏、照片区下边、信息面板上边，UI-52、UI-53、UI-63）
    static let shortWindowHeight: CGFloat = 550
    /// 照片区下边（缩略图栏显示时）：平时 132，矮窗 116
    static let photoBottomWithStrip: CGFloat = 132
    static let photoBottomWithStripShort: CGFloat = 116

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

    /// 氛围铺满看图那一层（UI-128）：框是这一层的 1.36 倍（四边各多 18%），居中
    static let ambientOverscan: CGFloat = 1.36
    /// 暗角（UI-128）：中心在横向 50%、纵向 45%，横半径 = 宽 × 1.2、纵半径 = 高 × 0.9；0–40% 透明，到 100% 黑 50%
    static let ambientVignetteCenterY: CGFloat = 0.45
    static let ambientVignetteRadius = CGSize(width: 1.2, height: 0.9)
    static let ambientVignetteClearUntil: CGFloat = 0.4
    static let ambientVignetteEdge: Double = 0.5
    /// 换文件时氛围淡入淡出 0.5 秒，减弱动态效果时 0.15 秒（UI-129）
    static let ambientFade: Double = 0.5
    static let ambientFadeReduced: Double = 0.15

    /// 标题栏、缩略图栏后面压暗的两层（UI-130，画板 565 `ambient.css`）：#0E0F10，按离窗口边的点数给不透明度
    struct ScrimStop: Equatable, Sendable {
        /// 离窗口顶（上面那层）或窗口底（下面那层）的点数
        let offset: CGFloat
        let opacity: Double
    }
    static let scrimColor = Color(red: 0x0E / 255, green: 0x0F / 255, blue: 0x10 / 255)
    /// 标题栏后面：从窗口顶往下 136
    static let topScrim: [ScrimStop] = [.init(offset: 0, opacity: 0.78), .init(offset: 44, opacity: 0.76), .init(offset: 64, opacity: 0.56),
                                        .init(offset: 96, opacity: 0.24), .init(offset: 136, opacity: 0)]
    /// 缩略图栏后面：从窗口底往上 196，只在显示缩略图栏时有
    static let bottomScrim: [ScrimStop] = [.init(offset: 0, opacity: 0.74), .init(offset: 112, opacity: 0.70), .init(offset: 132, opacity: 0.60),
                                           .init(offset: 164, opacity: 0.30), .init(offset: 196, opacity: 0)]

    /// 某一层在离边 offset 点处的不透明度（按相邻两档线性插值；超出最后一档是 0）
    nonisolated static func scrimOpacity(_ stops: [ScrimStop], at offset: CGFloat) -> Double {
        guard let first = stops.first, let last = stops.last else { return 0 }
        if offset <= first.offset { return first.opacity }
        if offset >= last.offset { return last.opacity }
        for (a, b) in zip(stops, stops.dropFirst()) where offset <= b.offset {
            let t = Double((offset - a.offset) / (b.offset - a.offset))
            return a.opacity + (b.opacity - a.opacity) * t
        }
        return last.opacity
    }

    /// 窗口底色（material.css `#app`）：画廊 #0E0F10；“环境光背景”关时纯黑（style.css `#app.black`）
    static let stageBackground = Color(red: 0x0E / 255, green: 0x0F / 255, blue: 0x10 / 255)
    static let stageBackgroundAmbientOff = Color.black
    /// 编辑模式：氛围上再盖黑 32%（UI-135，0.7 设计稿 edit 02）
    static let ambientEditShade: Double = 0.32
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
    /// 次按钮（拷贝信息、在访达中显示）的阴影 `0 0.5 1.5 黑 25%`；字、悬停、按下用丙那一段的 secondaryText / Hover / Press
    static let secondaryShadow: [Shadow] = [buttonDrop]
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

/// 丙包（图标视图、欢迎页、状态卡片、提示条、视频控制条）用到、参数表没列的“补充”值（规格 7.1 写明出处的那些）。
/// 出处都是设计稿 `src/preview/` 的 css；同一个选择器 `polish.css` 里改过的，以 `polish.css` 为准
extension Look {
    // MARK: 图标视图（VP-34、VP-35，material.css `.tile`、`.gridfoot`）

    /// 格子文件名平时 #CCCDD0，选中 #F2F2F3（中等）
    static let tileName = NSColor(srgbRed: 0xCC / 255, green: 0xCD / 255, blue: 0xD0 / 255, alpha: 1)
    static let tileNameSelected = NSColor(srgbRed: 0xF2 / 255, green: 0xF2 / 255, blue: 0xF3 / 255, alpha: 1)
    /// 缩略图还没出来时的底（沿用 0.7：#1C1D21，读不出来时 #232428）
    static let tilePlaceholder = NSColor(srgbRed: 28 / 255, green: 29 / 255, blue: 33 / 255, alpha: 1)
    static let tilePlaceholderFailed = NSColor(srgbRed: 35 / 255, green: 36 / 255, blue: 40 / 255, alpha: 1)
    /// 悬停时格子的底（沿用 0.7 的白 6%；选中时不再有底，UI-70）
    static let tileHover = NSColor.white.withAlphaComponent(0.06)
    /// 缩略图上色点的阴影 `0 0.5 2 黑 30%`（细节稿第 37 条）
    static let tagDotShadowOpacity: CGFloat = 0.30
    /// 黄色“预览”角标（v0.6 设计稿 339）：黑 62% 上叠 #FFD60A 24% 的结果（不透明度 1 − 0.38 × 0.76），内描边 #FFE27A 38%
    static var previewBadgeFill: NSColor {
        let alpha = 1 - 0.38 * 0.76
        let yellow = 0.24 / alpha
        return NSColor(srgbRed: yellow, green: yellow * 214 / 255, blue: yellow * 10 / 255, alpha: alpha)
    }
    static let previewBadgeRingOpacity: CGFloat = 0.38
    /// 图标视图的底（VP-25，material.css `#app.in-grid`）#161719；上下两段渐暗也用它
    static let gridStage = Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x19 / 255)
    /// 网格上下两段渐暗（spec V1-09，0.7 的数值）：顶部 74 高，底部 86 高
    static let gridFadeTop = LinearGradient(stops: [.init(color: gridStage.opacity(0.96), location: 0.45),
                                                    .init(color: gridStage.opacity(0), location: 1)],
                                            startPoint: .top, endPoint: .bottom)
    static let gridFadeBottom = LinearGradient(stops: [.init(color: gridStage.opacity(0.94), location: 0.2),
                                                       .init(color: gridStage.opacity(0), location: 1)],
                                               startPoint: .bottom, endPoint: .top)
    /// 打不开的格子里的警告图形 #FFD60A
    static let tileWarning = NSColor(srgbRed: 1, green: 214 / 255, blue: 10 / 255, alpha: 1)
    /// 框选的框里：强调色 18%（框是强调色）
    static var marqueeFill: NSColor { NSColor.controlAccentColor.withAlphaComponent(0.18) }
    /// 底栏实底上面的一小段渐暗：从实底的颜色渐到透明
    static let gridFadeBottomShort = LinearGradient(colors: [gridStage, gridStage.opacity(0)], startPoint: .bottom, endPoint: .top)
    /// 图标视图底栏：离窗口底 12，高 40，上沿一条 separator，线下空 6（UI-73）
    static let gridBarBottom: CGFloat = 12
    static let gridBarTopPadding: CGFloat = 6
    /// 底栏的字：12 号，主文字 #E9EAEC，次要（尺寸、合计）#B7B8BB（style.css `.details`、`.dimension`）
    static let gridBarText = Color(red: 0xE9 / 255, green: 0xEA / 255, blue: 0xEC / 255)
    static let gridBarSecondary = Color(red: 0xB7 / 255, green: 0xB8 / 255, blue: 0xBB / 255)
    /// 格子大小滑杆（material.css `.gridfoot input`）：槽 3 高，已走过 #DEDFE0，其余白 22%；圆点 12、#F0F1F2、`0 1 3 黑 44%`
    static let gridSliderFill = Color(red: 0xDE / 255, green: 0xDF / 255, blue: 0xE0 / 255)
    static let gridSliderTrack = Color.white.opacity(0.22)
    static let gridSliderKnob = Color(red: 0xF0 / 255, green: 0xF1 / 255, blue: 0xF2 / 255)
    static let gridSliderKnobShadow = Shadow.drop(y: 1, blur: 3, .black.opacity(0.44))
    /// 滑杆两头的图标、竖线（沿用 0.7 的次要文字色）
    static let gridBarIcon = Color.white.opacity(0.68)

    // MARK: 欢迎页、状态卡片（VP-36 至 VP-40、VP-42）

    /// 欢迎页底（material.css `#app.vacant` 里有欢迎页时）：#121516 上一团 450 × 360 的 #17413E 42% 光，中心在看图区 50%、27%
    static let welcomeBase = Color(red: 0x12 / 255, green: 0x15 / 255, blue: 0x16 / 255)
    static let welcomeGlow = Color(red: 0x17 / 255, green: 0x41 / 255, blue: 0x3E / 255).opacity(0x6B / 255)
    static let welcomeGlowSize = CGSize(width: 450, height: 360)
    static let welcomeGlowCenterY: CGFloat = 0.27
    /// 空文件夹的底（material.css `#app.vacant`）：#141517 上一团 #1C2525 63% 的光，宽 48%、高 65%，中心 50%、42%
    static let vacantBase = Color(red: 0x14 / 255, green: 0x15 / 255, blue: 0x17 / 255)
    static let vacantGlow = Color(red: 0x1C / 255, green: 0x25 / 255, blue: 0x25 / 255).opacity(0xA0 / 255)
    /// 欢迎页标题 24 号半粗；副标题 13.5 号 #C3C9C9（material.css `.welcome p`）
    static let welcomeSubtitle = Color(red: 0xC3 / 255, green: 0xC9 / 255, blue: 0xC9 / 255)
    /// 图标的投影：`0 8 18 #0E302E 40%`（material.css `.welcome img`）
    static let welcomeIconShadow = Shadow.drop(y: 8, blur: 18, Color(red: 0x0E / 255, green: 0x30 / 255, blue: 0x2E / 255).opacity(0.4))
    /// 卡片说明文字 #C0C2C6（style.css `.statecard p`）
    static let cardText = Color(red: 0xC0 / 255, green: 0xC2 / 255, blue: 0xC6 / 255)
    /// 卡片和欢迎页底部的链接 #A9B6B8，悬停变白（material.css `.statecard .link`）
    static let cardLink = Color(red: 0xA9 / 255, green: 0xB6 / 255, blue: 0xB8 / 255)
    /// 打不开的警告图标 #9A9CA0（VP-40，细节稿第 45 条）
    static let cardIcon = Color(red: 0x9A / 255, green: 0x9C / 255, blue: 0xA0 / 255)
    /// 最近打开（VP-38，material.css `.recent`）：文件夹图标 #73B9EC，名字 #D8DADD，右边上一级的名字 #AFB3B6，悬停白 7%
    static let recentIcon = Color(red: 0x73 / 255, green: 0xB9 / 255, blue: 0xEC / 255)
    static let recentName = Color(red: 0xD8 / 255, green: 0xDA / 255, blue: 0xDD / 255)
    static let recentDetail = Color(red: 0xAF / 255, green: 0xB3 / 255, blue: 0xB6 / 255)
    static let recentHover = Color.white.opacity(0x11 / 255)
    static let recentChevron = Color(red: 0xA6 / 255, green: 0xA6 / 255, blue: 0xA7 / 255)
    /// 次按钮的字 #F2F3F4；悬停底白 14%，按下白 18%（polish.css 按钮一段）
    static let secondaryText = Color(red: 0xF2 / 255, green: 0xF3 / 255, blue: 0xF4 / 255)
    static let secondaryHover = Color.white.opacity(0.14)
    static let secondaryPress = Color.white.opacity(0.18)
    static let buttonDrop = Shadow.drop(y: 0.5, blur: 1.5, .black.opacity(0.25))
    /// 空文件夹的青色插画（VP-39，material.css `.empty-folder`；品牌色，不跟强调色）
    enum EmptyFolderArt {
        static let back = LinearGradient(colors: [Color(red: 0x33 / 255, green: 0x7B / 255, blue: 0x74 / 255),
                                                  Color(red: 0x4E / 255, green: 0xA3 / 255, blue: 0x97 / 255)],
                                         startPoint: .leading, endPoint: .trailing)
        static let tab = Color(red: 0x38 / 255, green: 0x7F / 255, blue: 0x78 / 255)
        static let paper = LinearGradient(colors: [Color(red: 0xCC / 255, green: 0xE2 / 255, blue: 0xDF / 255),
                                                   Color(red: 0x9F / 255, green: 0xBF / 255, blue: 0xBD / 255)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
        static let front = LinearGradient(colors: [Color(red: 0x77 / 255, green: 0xBF / 255, blue: 0xB3 / 255),
                                                   Color(red: 0x28 / 255, green: 0x7A / 255, blue: 0x71 / 255)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
        static let frontRim = Color.white.opacity(0.2)
        static let shadow = Shadow.drop(y: 8, blur: 14, .black.opacity(0.07))
    }

    /// 图标视图多选的信息面板外框（VP-32，polish.css `.info.glass`）：rgba(50,51,54,.9) → rgba(34,35,38,.94)，圆角 18
    static let summaryPanelTint = LinearGradient(colors: [Color(red: 50 / 255, green: 51 / 255, blue: 54 / 255).opacity(0.9),
                                                          Color(red: 34 / 255, green: 35 / 255, blue: 38 / 255).opacity(0.94)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
    static let summaryPanelRadius: CGFloat = 18

    // MARK: 提示条（VP-11）、视频控制条（VP-41）、倍速菜单

    /// 浮层玻璃的底（material.css 第 121 行）：rgba(49,50,53,.85) → rgba(35,36,39,.9)
    static let popupTint = LinearGradient(colors: [Color(red: 49 / 255, green: 50 / 255, blue: 53 / 255).opacity(0.85),
                                                   Color(red: 35 / 255, green: 36 / 255, blue: 39 / 255).opacity(0.9)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
    /// 提示条：圆角 20，字 12 号（UI-88）
    static let toastRadius: CGFloat = 20
    /// 警告条的深色实底（沿用 0.7：黑 72%，描边白 12%）
    static let toastSolid = Color.black.opacity(0.72)
    /// 视频控制条的底（video.css `.video-bar`）：rgba(61,62,64,.74) → rgba(24,25,27,.81)，圆角 25
    static let videoBarTint = LinearGradient(colors: [Color(red: 61 / 255, green: 62 / 255, blue: 64 / 255).opacity(0.74),
                                                      Color(red: 24 / 255, green: 25 / 255, blue: 27 / 255).opacity(0.81)],
                                             startPoint: .top, endPoint: .bottom)
    static let videoBarRadius: CGFloat = 25
    /// 折成两行时（UI-89）：高 70，圆角 19
    static let videoBarTwoRowHeight: CGFloat = 70
    static let videoBarTwoRowRadius: CGFloat = 19
    /// 控制条不到 524 宽时收起音量滑杆，不到 378 宽时折成两行（UI-89；旧的 Theme.videoBar* 断点不再用）
    static let videoBarHidesVolumeBelow: CGFloat = 524
    static let videoBarTwoRowsBelow: CGFloat = 378
    /// 控制条上的按钮：图标白 83%；播放键 32、底白 19%（悬停 31%）；其余 27，亮着白 22%，悬停白 14%（video.css）
    static let videoIcon = Color.white.opacity(0.83)
    static let videoPlayFill = Color.white.opacity(0x30 / 255)
    static let videoPlayHover = Color.white.opacity(0x4F / 255)
    static let videoButtonOn = Color.white.opacity(0x39 / 255)
    static let videoButtonHover = Color.white.opacity(0x24 / 255)
    /// 进度条、音量条：槽 4 高，白 31%，已走过白；进度圆点 12、音量圆点 10，阴影 `0 0 0 0.5 黑 18%`、`0 1 3 黑 45%`（细节稿第 42 条）
    static let videoTrack = Color.white.opacity(0x4F / 255)
    static let videoBuffered = Color.white.opacity(0.45)
    static let videoKnobShadow: [Shadow] = [.edge(0.5, .black.opacity(0.18)), .drop(y: 1, blur: 3, .black.opacity(0.45))]
    /// 进度条上方的时间气泡底 rgba(23,24,25,.86)（video.css `.video-tip`）
    static let videoTipFill = Color(red: 23 / 255, green: 24 / 255, blue: 25 / 255).opacity(0.86)
    /// 滚轮调进度时控制条描边变亮（TW-17，沿用 0.7：白 55%）
    static let videoWheelGlow = Color.white.opacity(0.55)
    /// 倍速菜单（video.css `.video-menu`）：#393A3C 93% → #222325 98%；标题白 70%
    static let rateMenuTint = LinearGradient(colors: [Color(red: 0x39 / 255, green: 0x3A / 255, blue: 0x3C / 255).opacity(0xEE / 255),
                                                      Color(red: 0x22 / 255, green: 0x23 / 255, blue: 0x25 / 255).opacity(0xFA / 255)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
    static let rateMenuCaption = Color.white.opacity(0.7)
}
