import SwiftUI

/// 顶部栏各控件的实际宽度（由隐藏的测量视图报上来，中英文各不相同）
struct TopBarWidths: Equatable {
    /// 筛选按钮三种样子（v0.8.1 FB3、FB4）；没有筛选按钮时都是 0。
    /// full：写条件（只有一个条件时）；count：“筛选 + 个数”；icon：“漏斗 + 个数”
    var filterFull: CGFloat = 0
    var filterCount: CGFloat = 0
    var filterIcon: CGFloat = 0
    var zoom: CGFloat = 68
    var counter: CGFloat = 0
    /// 筛选右边的工具（旋转、信息、键盘、⋯）
    var tools: CGFloat = 102
    /// 窗口不到 900 宽时的工具（信息、⋯，UI-34）；0 = 和 tools 一样
    var toolsCompact: CGFloat = 0
    /// 红绿灯右边的视图切换；没有时是 0（spec TB-03）
    var viewSwitch: CGFloat = 0
    /// 计数只显示数量部分时的宽度（spec TB-04）；0 = 没有这一档
    var counterShort: CGFloat = 0
    /// v0.8 通栏：看图区左边（窗口坐标，SB-196）；边栏不停靠时 0
    var stageMinX: CGFloat = 0
    /// 顶部栏这一层的左边在窗口里的 x：边栏停靠时这一层从边栏宽开始（StageFrame.contentMinX），其余 0。
    /// TopBarTier 算出来的位置都是从这里量的
    var barMinX: CGFloat = 0
    /// 标题里的文件夹名按钮（和窄窗时跟在后面的文件名一行）至少占多宽（v0.8 UI-23、UI-26）；欢迎页 0
    var identity: CGFloat = 0
    /// 标题里文件名一行自己的宽（UI-26）；没有时 0
    var fileLine: CGFloat = 0
    /// 文件夹名按钮离视图切换右边：平时 12（UI-24）；窗口不到 700 宽时 6（设计稿 546 `.titlebar.micro` 的 gap）
    var titleGap: CGFloat = TopBarTier.switchGap
}

/// 筛选按钮的样子（v0.8.1 FB3、FB4）：full 只有一个条件时直接写出来（“视频”“≥3 星”）；count 写“筛选”加个数；icon 只有漏斗加个数
enum FilterButtonMode: Equatable { case full, count, icon }
/// 缩放控件：在标题栏上 / 收进 ⋯ 菜单
enum ZoomControlMode: Equatable { case full, menu }

/// 顶部栏收缩到哪一档（spec E1-10，v0.8.1 FB1 至 FB4）：左边是标题，右边一组是缩放、计数、筛选、旋转、信息、键盘、⋯。
/// 按顺序一步步收，找第一档放得下的。不到 900 宽时不管放不放得下，缩放、旋转、键盘都收进 ⋯，筛选只留图标（`forced(windowWidth:)`）
struct TopBarTier: Equatable {
    var filter: FilterButtonMode
    var zoom: ZoomControlMode
    /// 计数只显示数量部分（spec TB-04）：最后一档
    var counterShort = false
    /// 缩放、旋转、键盘收进 ⋯ 菜单（UI-34、KE2）
    var compactTools = false

    /// 收缩顺序：⓪ 都在 ① 筛选不写条件，写个数 ② 筛选只留图标 ③ 缩放、旋转、键盘收进 ⋯ ④ 计数只写数量
    static let steps: [TopBarTier] = [
        .init(filter: .full, zoom: .full),
        .init(filter: .count, zoom: .full),
        .init(filter: .icon, zoom: .full),
        .init(filter: .icon, zoom: .menu, compactTools: true),
        .init(filter: .icon, zoom: .menu, counterShort: true, compactTools: true),
    ]

    /// 筛选写字，缩放、旋转、键盘留在标题栏的最小窗口宽（FB4、UI-34）；视图切换合成一个按钮也是这个宽度（UI-22）
    static let fullToolsFrom: CGFloat = 900

    /// 这个窗口宽度下必须收的几样
    func forced(windowWidth: CGFloat) -> TopBarTier {
        var t = self
        if windowWidth < Self.fullToolsFrom { t.filter = .icon; t.compactTools = true; t.zoom = .menu }
        return t
    }

    /// 顶部栏左边距：红绿灯第一个按钮离窗口左边
    static let barLeading: CGFloat = 20
    /// v0.8 通栏：标题栏左上角一组的位置写死，开关边栏都不动（SB-195、UI-11）。
    /// 红绿灯 20–72，边栏按钮（34 宽，UI-21）左边 86，视图切换左边 132（前面 7 处一条竖线，UI-22）
    static let sidebarButtonWidth: CGFloat = 34
    static let sidebarButtonX: CGFloat = 86
    static let viewSwitchX: CGFloat = 132

    /// 左上角一组的右边（窗口坐标）：有视图切换时是视图切换的右边，没有（欢迎页）是边栏按钮的右边
    static func leadingGroupRight(viewSwitch: CGFloat) -> CGFloat {
        viewSwitch > 0 ? viewSwitchX + viewSwitch : sidebarButtonX + sidebarButtonWidth
    }

    /// 视图切换和后面东西的间距（文件夹名按钮离视图切换 12，UI-24）
    static let switchGap: CGFloat = 12
    /// 最窄那一档（640 宽，画板 546）：窗口不到这个宽时文件夹名按钮离视图切换只留 microTitleGap
    static let microBelow: CGFloat = 700
    /// 最窄那一档文件夹名按钮离视图切换右边（设计稿 546：视图切换 128–158，文件夹名按钮从 164 起）
    static let microTitleGap: CGFloat = 6
    /// 这个窗口宽度下文件夹名按钮离视图切换右边
    static func titleGap(windowWidth: CGFloat) -> CGFloat { windowWidth < microBelow ? microTitleGap : switchGap }
    /// 边栏停靠时文件夹名按钮离边栏右边（UI-24）
    static let dockedTitleInset: CGFloat = 8

    /// 标题（“‹”和文件夹名按钮）的右边，从顶部栏这一层的左边量；没有标题时是左上角一组的右边
    static func titleRight(_ w: TopBarWidths) -> CGFloat {
        if w.identity > 0 { return titleLeft(w) + w.identity }
        return max(leadingGroupRight(viewSwitch: w.viewSwitch), w.barMinX) - w.barMinX
    }

    /// 文件夹名按钮的左边（从顶部栏这一层的左边量，UI-24）：停靠时取“视图切换右边 + 12”和“边栏宽 + 8”中大的那个
    /// （默认宽度时 240）；不停靠时在视图切换右边 + 12（最窄那一档 + 6，见 titleGap）
    static func titleLeft(_ w: TopBarWidths) -> CGFloat {
        let afterGroup = leadingGroupRight(viewSwitch: w.viewSwitch) + w.titleGap
        let docked = w.barMinX > 0 ? w.barMinX + dockedTitleInset : 0
        return max(afterGroup, docked) - w.barMinX
    }
    /// 返回上一级的“‹”在标题里占的宽（FT33，画板 564）：按钮 30 + 和文件夹名按钮之间 2。
    /// 打开了文件夹时 identity 多算这么多，“‹”的左边就是 titleLeft，文件夹名按钮往右让这么多（GO-100、GO-101）
    static let enclosingSlot: CGFloat = 32

    /// 文件夹名按钮的左边（从顶部栏这一层的左边量）：有“‹”时在 titleLeft + 32，没有（欢迎页）时就是 titleLeft
    static func folderButtonLeft(_ w: TopBarWidths, hasEnclosing: Bool) -> CGFloat {
        titleLeft(w) + (hasEnclosing ? enclosingSlot : 0)
    }

    /// 文件夹名按钮最多能有多宽（还要再和 46 取大的，UI-24）：到右边一组前面 14；空文件夹时到右边 80。有“‹”时再少 32（GO-101）
    static func folderButtonMax(width: CGFloat, widths w: TopBarWidths, tier: TopBarTier, hasEnclosing: Bool,
                                hasZoom: Bool, emptyFolder: Bool) -> CGFloat {
        let left = titleLeft(w)
        let slot = hasEnclosing ? enclosingSlot : 0
        if emptyFolder { return width - left - 80 - slot }
        return max(0, width - tier.rightWidth(w, hasZoom: hasZoom) - gap - left - slot)
    }

    /// 控件之间至少留的距离
    static let gap: CGFloat = 14
    /// 右组离窗口右边
    static let trailing: CGFloat = 16

    /// 这一档筛选按钮的宽；没有筛选按钮时 0
    func filterButtonWidth(_ w: TopBarWidths) -> CGFloat {
        switch filter {
        case .full: w.filterFull
        case .count: w.filterCount
        case .icon: w.filterIcon
        }
    }

    /// 筛选面板离这一层左右边至少留这么多（画板 602、605）
    static let popoverMargin: CGFloat = 12

    /// 这一档右边工具的宽
    func toolsWidth(_ w: TopBarWidths) -> CGFloat { compactTools && w.toolsCompact > 0 ? w.toolsCompact : w.tools }

    /// 筛选按钮的右边（从顶部栏这一层的左边量）。右边的工具宽度不变，所以按钮上的字变长变短时它不动
    func filterButtonRight(width: CGFloat, widths w: TopBarWidths) -> CGFloat {
        let tools = toolsWidth(w)
        return width - Self.trailing - tools - (tools > 0 ? Self.rightSpacing : 0)
    }

    /// 筛选面板、条件列表的左边（FB8）：右边对齐筛选按钮的右边；碰到这一层左右边时往里挪
    static func popoverLeft(buttonRight: CGFloat, panelWidth: CGFloat, layerWidth: CGFloat) -> CGFloat {
        max(popoverMargin, min(buttonRight - panelWidth, layerWidth - panelWidth - popoverMargin))
    }

    /// 计数后面那条竖线占的宽：1 + 左右各 9，再加组里的间隔
    static let dividerSlot: CGFloat = 19 + rightSpacing

    /// 右边一组（缩放、计数、竖线、筛选、工具）加右边距
    func rightWidth(_ w: TopBarWidths, hasZoom: Bool) -> CGFloat {
        var total = toolsWidth(w) + Self.trailing
        let filter = filterButtonWidth(w)
        if filter > 0 { total += filter + Self.rightSpacing }
        if w.counter > 0 {
            total += (counterShort && w.counterShort > 0 ? w.counterShort : w.counter) + Self.rightSpacing + Self.dividerSlot
        }
        if hasZoom, zoom == .full { total += w.zoom + Self.rightSpacing }
        return total
    }
    /// 右边一组里各样之间（UI-32：按钮之间隔 4）
    static let rightSpacing: CGFloat = 4

    /// width 是顶部栏这一层的宽（停靠时 = 窗口宽 − 边栏宽）
    func fits(width: CGFloat, widths: TopBarWidths, hasZoom: Bool) -> Bool {
        Self.titleRight(widths) + Self.gap <= width - rightWidth(widths, hasZoom: hasZoom)
    }

    /// 这个宽度用哪一档；都放不下时用最后一档
    static func choose(width: CGFloat, widths: TopBarWidths, hasZoom: Bool) -> TopBarTier {
        let window = width + widths.barMinX
        let candidates = steps.map { $0.forced(windowWidth: window) }
        return candidates.first { $0.fits(width: width, widths: widths, hasZoom: hasZoom) } ?? candidates[candidates.count - 1]
    }

    /// 窄窗（不到 900）时文件名一行先只按 90 算标题宽（UI-26），用它选好档；标题后面到右边一组之间还空着的地方
    /// 让给文件名一行，最多让到它自己的宽（画板 546 文件名整个写得下）。
    /// 让出去的正好是这一档剩下的，所以再按新的宽选档还是同一档。返回加上让出部分以后的标题宽
    static func identityWithRoom(width: CGFloat, widths: TopBarWidths, hasZoom: Bool, fileLineShortfall: CGFloat) -> CGFloat {
        guard fileLineShortfall > 0 else { return widths.identity }
        let tier = choose(width: width, widths: widths, hasZoom: hasZoom)
        let room = width - tier.rightWidth(widths, hasZoom: hasZoom) - gap - titleRight(widths)
        guard room > 0 else { return widths.identity }
        // 取整往下，免得小数误差让这一档“差一点放不下”
        return widths.identity + min(room.rounded(.down), fileLineShortfall)
    }
}

/// 0.9：把可用宽度留给名称和命令。勾选数量、当前张序号、文件名均不参与工具组的选档。
/// 传入的 width 已扣除常驻侧栏，返回的位置和筛选浮层都在同一坐标系。
struct ViewingToolbarLayout: Equatable {
    struct Labels {
        var filter: CGFloat = 26
        var sort: CGFloat = 26
        var arrange: CGFloat = 65
        var effect: CGFloat = 26
        var frame: CGFloat = 52
        var play: CGFloat = 26
        var options: CGFloat = 52
        var select: CGFloat = 26
    }
    static let height: CGFloat = 36
    static let back: CGFloat = height
    static let utility: CGFloat = 80
    static let groupInset: CGFloat = 4
    static let button: CGFloat = 32
    static let innerGap: CGFloat = 6
    static let divider: CGFloat = 13     // 两边各 6
    static let clearSlot: CGFloat = 32
    let leading, trailing, gap: CGFloat
    let titleWidth, filterWidth, sortWidth: CGFloat
    let effectWidth, frameWidth, playWidth, selectionWidth: CGFloat
    let cover, browseLabels, fullSort, actionLabels: Bool
    let clearFilter: Bool
    var browseWidth: CGFloat {
        guard filterWidth > 0 else { return sortWidth > 0 ? 8 + sortWidth : 0 }
        return 8 + filterWidth + (clearFilter ? Self.clearSlot : 0) + Self.divider + sortWidth
    }
    var actionWidth: CGFloat {
        guard playWidth > 0 else { return 0 }
        if frameWidth == 0 { return 8 + playWidth + Self.divider + Self.button }
        let effect = effectWidth > 0 ? effectWidth + Self.innerGap : 0
        return 8 + effect + frameWidth + Self.innerGap + playWidth
    }
    var filterRight: CGFloat { leading + Self.back + gap + titleWidth + gap + Self.groupInset + filterWidth }
    var requiredWidth: CGFloat {
        leading + Self.back + gap + titleWidth + (browseWidth > 0 ? gap + browseWidth : 0)
        + gap + Self.utility + (actionWidth > 0 ? gap + actionWidth : 0)
        + (selectionWidth > 0 ? gap + selectionWidth : 0) + trailing
    }

    init(width: CGFloat, inset: CGFloat, grid: Bool, media: Bool, clear: Bool,
         name: CGFloat, labels: Labels = .init(), summaryWidth: CGFloat = 0, foldersOnly: Bool = false) {
        // 停靠时与网格首末列、底栏分隔线共用基线。未停靠时给红绿灯和侧栏开关留出位置。
        let left: CGFloat = inset > 0 ? StageFrame.gap : 132
        let compact = width - left < 695
        let right: CGFloat = inset > 0 ? StageFrame.gap : (compact ? 12 : 32)
        let space: CGFloat = compact ? 6 : 12
        let select: CGFloat = grid ? max(compact ? 58 : 74, labels.select + 20) : 0
        let available = width - left - right - Self.back - Self.utility - 2 * space - select - (grid ? space : 0)
        // 先保留目录名。筛选、排序同档收起，看图时特效、加框和放映再一起收。
        let play = grid ? max(labels.play + 42, labels.options + 42 - Self.divider - Self.button) : labels.play + 42
        let detail = labels.frame + 42 + Self.innerGap + labels.effect + 58 + Self.innerGap
        let fullActions = 8 + play + (grid ? Self.divider + Self.button : detail)
        let browseExtras = 8 + Self.divider + (clear ? Self.clearSlot : 0)
        let iconBrowse = 2 * 36 + browseExtras
        // 选中状态的英文放映选项比较长。先保证常见的四字目录名不省略，再给它展开文字。
        let titleReserve = min(116, max(65, name + 25))
        let canShowActions = media && (grid || !compact) && available >= fullActions + iconBrowse + 2 * space + titleReserve
        let action: CGFloat = canShowActions ? fullActions : (grid ? 85 : 116)
        let remaining = media ? available - 2 * space - action - browseExtras : available
        let canShowBrowse = media && !compact && remaining >= 2 * 58 + labels.filter + labels.sort + 92
        let useFullTitle = canShowBrowse && grid && remaining >= 2 * 58 + labels.filter + labels.arrange + 130
        let baseFilter: CGFloat = canShowBrowse ? labels.filter + 58 : 36
        let sort: CGFloat = canShowBrowse ? (useFullTitle ? labels.arrange : labels.sort) + 58 : 36
        // 短摘要按实际字宽展开，避免清除键和条件之间空出半个按钮。
        let summaryRoom = clear && canShowBrowse
            ? min(104, max(0, summaryWidth - labels.filter), max(0, remaining - baseFilter - sort - 165)) : 0
        let filter = baseFilter + summaryRoom
        // 仅有目录时仍能改分组。没有照片和视频可筛选或播放。
        let sortOnly = grid && foldersOnly && !media
        let folderLabel = sortOnly && available >= labels.arrange + 58 + 8 + space + titleReserve
        let folderWidth: CGFloat = folderLabel ? labels.arrange + 58 : 36
        let titleRoom = media ? remaining - filter - sort : available - (sortOnly ? folderWidth + 8 + space : 0)
        let showCover = titleRoom >= 132 && !compact
        leading = left
        trailing = right
        gap = space
        cover = showCover
        titleWidth = min(max(32, titleRoom), min(238, name + 25 + (showCover ? 58 : 0)))
        browseLabels = canShowBrowse || folderLabel
        fullSort = useFullTitle || folderLabel
        clearFilter = clear && media
        filterWidth = media ? filter : 0
        sortWidth = media ? sort : (sortOnly ? folderWidth : 0)
        actionLabels = canShowActions
        effectWidth = !grid && media ? (canShowActions ? labels.effect + 58 : 32) : 0
        frameWidth = !grid && media ? (canShowActions ? labels.frame + 42 : 32) : 0
        playWidth = media ? (canShowActions ? play : 32) : 0
        selectionWidth = select
    }
}
