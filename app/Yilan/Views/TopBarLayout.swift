import SwiftUI

/// 顶部栏各控件的实际宽度（由隐藏的测量视图报上来，中英文各不相同）
struct TopBarWidths: Equatable {
    /// 类型分段（v0.8 UI-29）
    var segFull: CGFloat = 263
    /// 类型合成的菜单按钮（v0.8 UI-30；名字沿用 0.7 的“只留图标”那一档）
    var segSlim: CGFloat = 152
    /// 筛选按钮三种样子；没有筛选按钮时都是 0。v0.8 UI-31：full、count 都是“漏斗 + 筛选（+ 个数）”，icon 是“漏斗（+ 个数）”
    var filterFull: CGFloat = 0
    var filterCount: CGFloat = 0
    var filterIcon: CGFloat = 0
    var zoomFull: CGFloat = 132
    var zoomPercent: CGFloat = 68
    var counter: CGFloat = 0
    /// 右边一组的工具（分隔线、旋转、编辑、信息、⋯）
    var tools: CGFloat = 102
    /// 窗口不到 900 宽时的工具（分隔线、信息、⋯，UI-34）；0 = 和 tools 一样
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

/// 筛选按钮的样子（v0.8 UI-31）：full、count 都是“漏斗 + 筛选”，有条件时后面带个数的小圆标；icon 是“漏斗 + 小圆标”
enum FilterButtonMode: Equatable { case full, count, icon }
/// 缩放控件：完整 / 只留百分比 / 收进 ⋯ 菜单
enum ZoomControlMode: Equatable { case full, percent, menu }

/// 顶部栏收缩到哪一档（spec E1-10，v0.8 UI-28 至 UI-34）：按顺序一步步收，找第一档放得下的。
/// 窗口宽度还有几条硬规定，不管放不放得下都照办（`forced(windowWidth:)`）：
/// 不到 1110 筛选按钮不写字（UI-31），不到 1100 类型合成菜单（UI-30），不到 900 缩放、旋转、编辑收进 ⋯（UI-34）
struct TopBarTier: Equatable {
    var filter: FilterButtonMode
    var zoom: ZoomControlMode
    /// 类型合成一个菜单按钮（UI-30）
    var segSlim: Bool
    var leftAligned: Bool
    /// 计数只显示数量部分（spec TB-04）：最后一档
    var counterShort = false
    /// 缩放、旋转、编辑收进 ⋯ 菜单最上面一组（UI-34）
    var compactTools = false

    /// 收缩顺序：⓪ 都在 ① 筛选不写字 ② 类型合成菜单 ③ 中间一组靠左 ④ 缩放、旋转、编辑收进 ⋯ ⑤ 计数只写数量
    static let steps: [TopBarTier] = [
        .init(filter: .count, zoom: .full, segSlim: false, leftAligned: false),
        .init(filter: .icon, zoom: .full, segSlim: false, leftAligned: false),
        .init(filter: .icon, zoom: .full, segSlim: true, leftAligned: false),
        .init(filter: .icon, zoom: .full, segSlim: true, leftAligned: true),
        .init(filter: .icon, zoom: .menu, segSlim: true, leftAligned: true, compactTools: true),
        .init(filter: .icon, zoom: .menu, segSlim: true, leftAligned: true, counterShort: true, compactTools: true),
    ]

    /// 筛选按钮写“筛选”两个字的最小窗口宽（UI-31）
    static let filterTextFrom: CGFloat = 1110
    /// 类型分段的最小窗口宽，再窄合成菜单（UI-30）
    static let typeSegmentsFrom: CGFloat = 1100
    /// 缩放、旋转、编辑留在标题栏的最小窗口宽（UI-34）；视图切换合成一个按钮也是这个宽度（UI-22）
    static let fullToolsFrom: CGFloat = 900

    /// 这个窗口宽度下必须收的几样（UI-30、UI-31、UI-34）
    func forced(windowWidth: CGFloat) -> TopBarTier {
        var t = self
        if windowWidth < Self.filterTextFrom { t.filter = .icon }
        if windowWidth < Self.typeSegmentsFrom { t.segSlim = true }
        if windowWidth < Self.fullToolsFrom { t.compactTools = true; t.zoom = .menu }
        return t
    }

    /// 0.7 红绿灯区域的右边（设计稿：靠左时筛选组距左 84 = 左 20 + 红绿灯 52 + 12）
    static let trafficLightsEdge: CGFloat = 84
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

    /// 没有视图切换、没有标题时的左缘：86 + 34 + 12 = 132
    static let leftEdge: CGFloat = sidebarButtonX + sidebarButtonWidth + switchGap
    /// 视图切换和后面东西的间距（文件夹名按钮离视图切换 12，UI-24）
    static let switchGap: CGFloat = 12
    /// 最窄那一档（640 宽，画板 546）：窗口不到这个宽时类型菜单按钮矮一点，文件夹名按钮离视图切换只留 microTitleGap
    static let microBelow: CGFloat = 700
    /// 最窄那一档文件夹名按钮离视图切换右边（设计稿 546：视图切换 128–158，文件夹名按钮从 164 起）
    static let microTitleGap: CGFloat = 6
    /// 这个窗口宽度下文件夹名按钮离视图切换右边
    static func titleGap(windowWidth: CGFloat) -> CGFloat { windowWidth < microBelow ? microTitleGap : switchGap }
    /// 边栏停靠时文件夹名按钮离边栏右边（UI-24）
    static let dockedTitleInset: CGFloat = 8

    /// 中间一组靠左时的左缘（从顶部栏这一层的左边量）：跟在文件夹名按钮后面 14（UI-28）；
    /// 没有文件夹名按钮时跟在左上角一组后面 12（spec TB-03）
    static func leftEdge(_ w: TopBarWidths) -> CGFloat {
        if w.identity > 0 { return titleLeft(w) + w.identity + gap }
        return max(leadingGroupRight(viewSwitch: w.viewSwitch) + switchGap, w.barMinX) - w.barMinX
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

    /// 文件夹名按钮最多能有多宽（还要再和 46 取大的，UI-24）：标题最多到中间一组左边再留 14；中间一组靠左时它就跟在标题后面，
    /// 标题照自己的宽；只有子文件夹时到计数前面；空文件夹时到右边 80。有“‹”时都再少 32（GO-101），
    /// 这时 identity 里已经算上了“‹”，靠左那几档减掉它就是文件夹名按钮自己的宽
    static func folderButtonMax(width: CGFloat, widths w: TopBarWidths, tier: TopBarTier, hasEnclosing: Bool,
                                emptyFolder: Bool, onlySubfolders: Bool) -> CGFloat {
        let left = titleLeft(w)
        let slot = hasEnclosing ? enclosingSlot : 0
        if emptyFolder { return width - left - 80 - slot }
        if onlySubfolders { return max(0, width - left - w.counter - w.tools - trailing - gap - slot) }
        if tier.leftAligned { return max(w.identity - slot, 0) }
        let center = tier.centerWidth(w)
        let centerLeft = centerX(width: width, widths: w) - center / 2
        return max(0, centerLeft - gap - left - slot)
    }

    /// 控件之间至少留的距离
    static let gap: CGFloat = 14
    /// 筛选组里类型切换和筛选按钮的间距
    static let groupSpacing: CGFloat = 10
    /// 右组离窗口右边
    static let trailing: CGFloat = 16

    /// 中间一组（类型切换 + 筛选按钮）的宽度
    func centerWidth(_ w: TopBarWidths) -> CGFloat {
        let seg = segSlim ? w.segSlim : w.segFull
        let filterWidth = filterButtonWidth(w)
        return filterWidth > 0 ? seg + Self.groupSpacing + filterWidth : seg
    }

    /// 这一档筛选按钮的宽；没有筛选按钮时 0
    func filterButtonWidth(_ w: TopBarWidths) -> CGFloat {
        switch filter {
        case .full: w.filterFull
        case .count: w.filterCount
        case .icon: w.filterIcon
        }
    }

    /// 筛选面板离窗口左右边至少留这么多（画板 548）
    static let popoverMargin: CGFloat = 16

    /// 筛选面板的左边（从顶部栏这一层的左边量，画板 548、UI-90）：在筛选按钮下面居中；
    /// 碰到这一层左右边时往里挪，离边至少 16（这一层右边就是窗口右边；停靠时左边是边栏右边，不停靠时是窗口左边）。
    /// 这一层比面板加两边留白还窄时靠左边 16
    static func popoverLeft(buttonLeft: CGFloat, buttonWidth: CGFloat, panelWidth: CGFloat, layerWidth: CGFloat) -> CGFloat {
        let centered = buttonLeft + buttonWidth / 2 - panelWidth / 2
        return max(popoverMargin, min(centered, layerWidth - panelWidth - popoverMargin))
    }

    /// 右边一组（缩放、计数、工具）加右边距
    func rightWidth(_ w: TopBarWidths, hasZoom: Bool) -> CGFloat {
        var total = (compactTools && w.toolsCompact > 0 ? w.toolsCompact : w.tools) + Self.trailing
        if w.counter > 0 { total += (counterShort && w.counterShort > 0 ? w.counterShort : w.counter) + Self.rightSpacing }
        if hasZoom {
            switch zoom {
            case .full: total += w.zoomFull + Self.rightSpacing
            case .percent: total += w.zoomPercent + Self.rightSpacing
            case .menu: break
            }
        }
        return total
    }
    /// 右边一组里各样之间（UI-32：按钮之间隔 4）
    static let rightSpacing: CGFloat = 4

    /// 中间一组的中线（从顶部栏这一层的左边量）：窗口的中线（UI-28），停靠时也一样
    static func centerX(width: CGFloat, widths: TopBarWidths) -> CGFloat {
        (width + widths.barMinX) / 2 - widths.barMinX
    }

    /// width 是顶部栏这一层的宽（停靠时 = 窗口宽 − 边栏宽）
    func fits(width: CGFloat, widths: TopBarWidths, hasZoom: Bool) -> Bool {
        let c = centerWidth(widths)
        let rightStart = width - rightWidth(widths, hasZoom: hasZoom)
        let left = Self.leftEdge(widths)
        if leftAligned { return left + c + Self.gap <= rightStart }
        let mid = Self.centerX(width: width, widths: widths)
        return mid + c / 2 + Self.gap <= rightStart && mid - c / 2 >= left
    }

    /// 这个宽度用哪一档；都放不下时用最后一档
    static func choose(width: CGFloat, widths: TopBarWidths, hasZoom: Bool) -> TopBarTier {
        let window = width + widths.barMinX
        let candidates = steps.map { $0.forced(windowWidth: window) }
        return candidates.first { $0.fits(width: width, widths: widths, hasZoom: hasZoom) } ?? candidates[candidates.count - 1]
    }

    /// 窄窗（不到 900）时文件名一行先只按 90 算标题宽（UI-26），用它选好档。中间一组靠左的那几档里，
    /// 中间一组后面到右边一组之间还空着的地方让给文件名一行，最多让到它自己的宽（画板 546 文件名整个写得下）。
    /// 让出去的正好是这一档剩下的，所以再按新的宽选档还是同一档。返回加上让出部分以后的标题宽
    static func identityWithRoom(width: CGFloat, widths: TopBarWidths, hasZoom: Bool, fileLineShortfall: CGFloat) -> CGFloat {
        guard fileLineShortfall > 0 else { return widths.identity }
        let tier = choose(width: width, widths: widths, hasZoom: hasZoom)
        guard tier.leftAligned else { return widths.identity }
        let rightStart = width - tier.rightWidth(widths, hasZoom: hasZoom)
        let room = rightStart - (leftEdge(widths) + tier.centerWidth(widths) + gap)
        guard room > 0 else { return widths.identity }
        // 取整往下，免得小数误差让这一档“差一点放不下”
        return widths.identity + min(room.rounded(.down), fileLineShortfall)
    }
}
