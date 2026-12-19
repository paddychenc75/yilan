import CoreGraphics

// 边栏这一刻是停靠、用户收起、自动收起、临时浮出，还是因为铺满等不显示（技术方案第二部分做法 A3，SB-22 至 SB-49）。
// 纯函数：RootView 每次布局把窗口宽度、用户的选择、信息面板开没开、是不是铺满等交进来，右边看图区从哪开始由它算。

/// 边栏的样子
enum SidebarState: Equatable, Sendable {
    /// 停靠：占窗口左边一列，看图区往右让（SB-05）
    case docked
    /// 宽窗里用户自己收起的（SB-23、SB-42），或者从没选过（v0.8 第二轮 UI-01 默认收起）
    case hiddenByUser
    /// 窗口窄了放不下停靠（SB-38、SB-39）：不管用户选的是显示、收起还是没选过，点一次按钮就临时浮出（v0.8 第二轮 UI-03）
    case hiddenAuto
    /// 铺满窗口、全屏、幻灯片、编辑时不显示，不管用户的选择（SB-31）
    case suppressed
}

struct SidebarPresentation: Equatable, Sendable {
    var state: SidebarState
    /// 自动收起时临时盖在照片上面（SB-45 至 SB-48）
    var overlay = false
    /// 边栏这一列的宽度（180–360）
    var width: CGFloat = SidebarLayout.defaultWidth

    /// 看图区那一层（标题栏右边部分、照片、缩略图栏、格子）往右让多少：只有停靠时等于边栏宽，其余都是 0
    /// （收起时看图区拿到的尺寸和 0.7 一样，SB-29）。看图区本身再往里各缩 16（StageFrame，SB-196）
    var inset: CGFloat { state == .docked ? width : 0 }
    /// 边栏画不画出来（停靠或临时浮出）
    var visible: Bool { state == .docked || overlay }
    /// “显示 › 边栏”打勾、边栏按钮是按下的样子（SB-22、SB-24、SB-44）：停靠和临时浮出时
    var shown: Bool { visible }
    /// 看图区按边栏让开（SB-196）：只有停靠时。左上角一组（红绿灯、边栏按钮、视图切换）不管停不停靠都在原地（SB-195）
    var docked: Bool { state == .docked }
}

enum SidebarLayout {
    /// 默认宽度、最窄、最宽（SB-07）
    static let defaultWidth: CGFloat = 232
    static let minWidth: CGFloat = 180
    static let maxWidth: CGFloat = 360
    /// 看图区至少要这么宽，不够就自动收起（SB-38）；信息面板开着时 1000（SB-39，第四部分第 4 条决定）
    static let minMainWidth: CGFloat = 720
    static let minMainWidthWithInfo: CGFloat = 1000
    /// 通栏：看图区离边栏玻璃 16、离窗口右边 16（SB-196），看图区宽 = 窗口宽 − 边栏宽 − 32
    static let stageMargins: CGFloat = 32
    /// 右边缘里外各 5、一共 10 宽的范围可以拖宽度（UI-48，改 SB-08 的各 4）
    static let resizeHandle: CGFloat = 5

    struct Input: Equatable, Sendable {
        var windowWidth: CGFloat
        var width: CGFloat = SidebarLayout.defaultWidth
        /// 用户的选择（存设置，不含自动收起，SB-43）；没存过时是 false（v0.8 第二轮 UI-01）
        var userWantsVisible = false
        var infoPanelOpen = false
        /// 铺满窗口、全屏、幻灯片、编辑（SB-31）
        var suppressed = false
        /// 窄窗里用户点了按钮 / 按了 ⌃⌘S（SB-45、UI-03）
        var overlayRequested = false
    }

    /// 宽度夹在 180–360；读不出来（不是有限的数）按默认
    static func clampWidth(_ w: CGFloat) -> CGFloat {
        guard w.isFinite else { return defaultWidth }
        return min(max(w, minWidth), maxWidth)
    }

    /// 存着的宽度：没有或越界 → 232（技术方案第二部分第 3 节）
    static func storedWidth(_ value: Double?) -> CGFloat {
        guard let value, value.isFinite, value >= Double(minWidth), value <= Double(maxWidth) else { return defaultWidth }
        return CGFloat(value)
    }

    /// 窗口放不放得下边栏（SB-38 至 SB-41）：按看图区算，默认 232 宽时界限是窗口 984（信息面板开着 1264）
    static func fits(windowWidth: CGFloat, width: CGFloat, infoPanelOpen: Bool) -> Bool {
        windowWidth - clampWidth(width) - stageMargins >= (infoPanelOpen ? minMainWidthWithInfo : minMainWidth)
    }

    /// 这个窗口放不放得下停靠（宽窗 / 窄窗，规格 7.0；给“窄窗点一次就浮出”用，UI-03）
    static func fitsDocked(_ input: Input) -> Bool {
        fits(windowWidth: input.windowWidth, width: clampWidth(input.width), infoPanelOpen: input.infoPanelOpen)
    }

    /// v0.8 第二轮（技术方案第五部分 3.1）：先看放不放得下。
    /// 放不下（窄窗）：不管用户选的是什么，浮不浮出只看 overlayRequested（UI-03）；
    /// 放得下（宽窗）：按用户的选择停靠或收起，浮出自然没了，所以拉宽以后回到原来的选择（UI-07）
    static func decide(_ input: Input) -> SidebarPresentation {
        let width = clampWidth(input.width)
        // 铺满等：一律不显示，不改用户的选择，退出后自然回到原样（SB-31、SB-32）
        if input.suppressed { return SidebarPresentation(state: .suppressed, width: width) }
        guard fitsDocked(input) else {
            return SidebarPresentation(state: .hiddenAuto, overlay: input.overlayRequested, width: width)
        }
        return SidebarPresentation(state: input.userWantsVisible ? .docked : .hiddenByUser, width: width)
    }
}

/// 边栏每层的缩进（SB-12、SB-184，v0.8 第二轮 UI-42）：边栏宽 214 以上每层 14，更窄时每层 10；最多缩 6 层，
/// 第 7 层起不再往右缩，和第 6 层对齐。纯函数，方便测试
enum SidebarIndent {
    /// 宽边栏、窄边栏的每层缩进，和分界的宽度
    static let wide: CGFloat = 14
    static let narrow: CGFloat = 10
    static let wideFrom: CGFloat = 214
    /// 最多缩进几层
    static let maxLevels = 6

    /// 每层缩进（NSOutlineView.indentationPerLevel）：边栏宽 ≥ 214 时 14，否则 10
    static func perLevel(sidebarWidth: CGFloat) -> CGFloat {
        sidebarWidth >= wideFrom ? wide : narrow
    }

    /// 封顶后的层数：0 是最上层（收藏、盘本身），负数按 0
    static func cappedLevel(_ level: Int) -> Int {
        min(max(0, level), maxLevels)
    }

    /// 实际缩进（不含最上层自带的那一份）
    static func indent(level: Int, perLevel: CGFloat = wide) -> CGFloat {
        CGFloat(cappedLevel(level)) * perLevel
    }
}
