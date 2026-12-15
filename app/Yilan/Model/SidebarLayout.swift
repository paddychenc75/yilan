import CoreGraphics

// 边栏这一刻是停靠、用户收起、自动收起、临时浮出，还是因为铺满等不显示（技术方案第二部分做法 A3，SB-22 至 SB-49）。
// 纯函数：RootView 每次布局把窗口宽度、用户的选择、信息面板开没开、是不是铺满等交进来，右边看图区从哪开始由它算。

/// 边栏的样子
enum SidebarState: Equatable, Sendable {
    /// 停靠：占窗口左边一列，看图区往右让（SB-05）
    case docked
    /// 用户自己收起的（SB-23、SB-42）
    case hiddenByUser
    /// 窗口窄了自动收起（SB-38、SB-39）：点按钮可以临时浮出（SB-45）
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
    /// 右边缘左右各 4 的范围可以拖宽度（SB-08）
    static let resizeHandle: CGFloat = 4

    struct Input: Equatable, Sendable {
        var windowWidth: CGFloat
        var width: CGFloat = SidebarLayout.defaultWidth
        /// 用户的选择（存设置，不含自动收起，SB-43）
        var userWantsVisible = true
        var infoPanelOpen = false
        /// 铺满窗口、全屏、幻灯片、编辑（SB-31）
        var suppressed = false
        /// 自动收起状态下用户点了按钮 / 按了 ⌃⌘S（SB-45）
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

    static func decide(_ input: Input) -> SidebarPresentation {
        let width = clampWidth(input.width)
        // 铺满等：一律不显示，不改用户的选择，退出后自然回到原样（SB-31、SB-32）
        if input.suppressed { return SidebarPresentation(state: .suppressed, width: width) }
        // 用户自己收起的永远不自动打开（SB-42）
        if !input.userWantsVisible { return SidebarPresentation(state: .hiddenByUser, width: width) }
        // 放不下：自动收起，可以临时浮出（宽度同平时，SB-45、SB-49）；放得下：停靠，浮出自然没了（SB-41、SB-47）
        guard fits(windowWidth: input.windowWidth, width: width, infoPanelOpen: input.infoPanelOpen) else {
            return SidebarPresentation(state: .hiddenAuto, overlay: input.overlayRequested, width: width)
        }
        return SidebarPresentation(state: .docked, width: width)
    }
}

/// 边栏每层的缩进（SB-12、SB-184）：每深一层往右 10，最多缩 6 层（60）；第 7 层起不再往右缩，和第 6 层对齐
/// （2026-12-15 通栏，负责人定；原来是每层 14、最多 8 层）。纯函数，方便测试
enum SidebarIndent {
    /// 每层缩进（NSOutlineView.indentationPerLevel）
    static let perLevel: CGFloat = 10
    /// 最多缩进几层
    static let maxLevels = 6

    /// 封顶后的层数：0 是最上层（收藏、盘本身），负数按 0
    static func cappedLevel(_ level: Int) -> Int {
        min(max(0, level), maxLevels)
    }

    /// 实际缩进（不含最上层自带的那一份）
    static func indent(level: Int) -> CGFloat {
        CGFloat(cappedLevel(level)) * perLevel
    }

    /// 系统按大纲层级已经往右缩了 level × 10，超过封顶的部分要挪回来：文件夹行按自己的层算；
    /// 说明行比它说明的那一行深一层（字和那一行的图标对齐），按那一行的层算，保证两行一起挪、不错位
    static func overflow(level: Int, isNote: Bool) -> CGFloat {
        let anchor = isNote ? level - 1 : level
        return CGFloat(max(0, anchor) - cappedLevel(anchor)) * perLevel
    }
}
