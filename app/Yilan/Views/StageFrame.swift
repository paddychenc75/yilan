import CoreGraphics

// v0.8 通栏（技术方案第四部分第 5 节，SB-196 至 SB-204）：看图区是一个矩形，标题、箭头、照片、缩略图栏、
// 图标视图的格子和底栏、信息面板都从它取位置。纯计算，方便测试。

/// 看图区的左右两条线（窗口坐标）。边栏停靠时从“边栏宽 + 16”到“窗口宽 − 16”；
/// 不停靠（用户收起、自动收起、临时浮出、铺满、全屏、幻灯片、编辑）时就是整个窗口，界面照 0.7 排（SB-29）
struct StageFrame: Equatable, Sendable {
    var minX: CGFloat
    var maxX: CGFloat
    var docked: Bool

    /// 看图区离边栏玻璃右边、离窗口右边
    static let gap: CGFloat = 16

    static func make(windowWidth: CGFloat, presentation: SidebarPresentation) -> StageFrame {
        guard presentation.docked else { return StageFrame(minX: 0, maxX: windowWidth, docked: false) }
        return StageFrame(minX: presentation.width + gap, maxX: max(presentation.width + gap, windowWidth - gap), docked: true)
    }

    var width: CGFloat { maxX - minX }
    var midX: CGFloat { (minX + maxX) / 2 }

    /// RootView 里看图区那一层（照片、格子、顶部栏右边部分、卡片、提示）的左边：停靠时是边栏宽（玻璃右边），其余 0。
    /// 这一层右边到窗口右边，比看图区左右各宽 16：大图背景、图标视图的滚动区铺到这里（SB-203）
    var contentMinX: CGFloat { docked ? minX - Self.gap : 0 }
    /// 看图区在那一层里离左右两边：停靠时 16，其余 0
    var contentInset: CGFloat { docked ? Self.gap : 0 }
}

/// 缩略图栏、图标视图底栏的宽度只在这里算（SB-202、SB-204）。dockLayer、gridInfoBar、StageZones.isStage、
/// StageZones.wheelTarget 都调它
enum DockGeometry {
    /// 0.7：窗口里最宽 900，全屏 960
    static let maxWidth: CGFloat = 900
    static let fullScreenWidth: CGFloat = 960

    /// 停靠时和看图区一样宽，不设最宽；不停靠时照 0.7（最宽 900，窗口宽 − 64 不到 900 时取窗口宽 − 64；全屏 min(960, 窗口宽 − 48)）
    static func width(window: CGFloat, stage: StageFrame, fullScreen: Bool) -> CGFloat {
        if stage.docked { return max(0, stage.width) }
        return fullScreen ? min(fullScreenWidth, window - 48) : min(window - 64, maxWidth)
    }

    /// 同上，用看图区那一层的坐标：contentWidth 是那一层的宽，stageInset 是看图区离它左右两边（StageFrame.contentInset）
    static func width(contentWidth: CGFloat, stageInset: CGFloat, fullScreen: Bool) -> CGFloat {
        let stage = StageFrame(minX: stageInset, maxX: contentWidth - stageInset, docked: stageInset > 0)
        return width(window: contentWidth, stage: stage, fullScreen: fullScreen)
    }

    /// 图标视图的格子（GridMetrics.sideMargin，SB-203）：格子外框比缩略图区每边宽 8，
    /// 停靠时滚动区比看图区左右各宽 16，所以再留 8，第一列缩略图区左边正好在看图区左边；不停靠时照 0.7 的 24（缩略图区离窗口边 32）
    static func gridSideMargin(docked: Bool) -> CGFloat { docked ? 8 : 24 }
}
