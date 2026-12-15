import SwiftUI

/// 顶部栏各控件的实际宽度（由隐藏的测量视图报上来，中英文各不相同）
struct TopBarWidths: Equatable {
    var segFull: CGFloat = 263
    var segSlim: CGFloat = 152
    /// 筛选按钮三种样子；没有筛选按钮时都是 0
    var filterFull: CGFloat = 0
    var filterCount: CGFloat = 0
    var filterIcon: CGFloat = 0
    var zoomFull: CGFloat = 132
    var zoomPercent: CGFloat = 68
    var counter: CGFloat = 0
    var tools: CGFloat = 102
    /// 红绿灯右边的视图切换；没有时是 0（spec TB-03）
    var viewSwitch: CGFloat = 0
    /// 计数只显示数量部分时的宽度（spec TB-04）；0 = 没有这一档
    var counterShort: CGFloat = 0
    /// v0.8 通栏：看图区左边（窗口坐标，SB-196）；边栏不停靠时 0
    var stageMinX: CGFloat = 0
    /// 顶部栏这一层的左边在窗口里的 x：边栏停靠时这一层从边栏宽开始（StageFrame.contentMinX），其余 0。
    /// TopBarTier 算出来的位置都是从这里量的
    var barMinX: CGFloat = 0
}

/// 筛选按钮的样子：完整摘要 / “筛选 · 2” / 漏斗 + 徽标
enum FilterButtonMode: Equatable { case full, count, icon }
/// 缩放控件：完整 / 只留百分比 / 收进 ⋯ 菜单
enum ZoomControlMode: Equatable { case full, percent, menu }

/// 顶部栏收缩到哪一档（spec E1-10）：按设计稿的顺序一步步收，找第一档放得下的
struct TopBarTier: Equatable {
    var filter: FilterButtonMode
    var zoom: ZoomControlMode
    var segSlim: Bool
    var leftAligned: Bool
    /// 计数只显示数量部分（spec TB-04）：最后一档
    var counterShort = false

    /// 放得下时筛选按钮写全文（「筛选 · 长焦」，v0.7 设计稿 420 恢复这一档，FL-65、FL-70）；放不下再只写条件个数（“筛选 · 2”）。
    /// 收缩顺序：⓪ 筛选只写个数 ① 缩放只留百分比 ② 类型只留图标 ③ 筛选缩成漏斗 ④ 缩放进 ⋯ 菜单 ⑤ 筛选组靠左
    static let steps: [TopBarTier] = [
        .init(filter: .full, zoom: .full, segSlim: false, leftAligned: false),
        .init(filter: .count, zoom: .full, segSlim: false, leftAligned: false),
        .init(filter: .count, zoom: .percent, segSlim: false, leftAligned: false),
        .init(filter: .count, zoom: .percent, segSlim: true, leftAligned: false),
        .init(filter: .icon, zoom: .percent, segSlim: true, leftAligned: false),
        .init(filter: .icon, zoom: .menu, segSlim: true, leftAligned: false),
        .init(filter: .icon, zoom: .menu, segSlim: true, leftAligned: true),
        .init(filter: .icon, zoom: .menu, segSlim: true, leftAligned: true, counterShort: true),
    ]

    /// 0.7 红绿灯区域的右边（设计稿：靠左时筛选组距左 84 = 左 20 + 红绿灯 52 + 12）
    static let trafficLightsEdge: CGFloat = 84
    /// 顶部栏左边距：红绿灯第一个按钮离窗口左边
    static let barLeading: CGFloat = 20
    /// v0.8 通栏：标题栏左上角一组的位置写死，开关边栏都不动（SB-195、SB-24）。
    /// 红绿灯 20–72，边栏按钮（32 宽）左边 86，视图切换左边 132
    static let sidebarButtonWidth: CGFloat = 32
    static let sidebarButtonX: CGFloat = 86
    static let viewSwitchX: CGFloat = 132

    /// 左上角一组的右边（窗口坐标）：有视图切换时是视图切换的右边，没有（欢迎页）是边栏按钮的右边
    static func leadingGroupRight(viewSwitch: CGFloat) -> CGFloat {
        viewSwitch > 0 ? viewSwitchX + viewSwitch : sidebarButtonX + sidebarButtonWidth
    }

    /// 边栏收起时的左缘：84 + 32 + 14 = 130（中间一组靠左时从这里开始，没有视图切换时）
    static let leftEdge: CGFloat = sidebarButtonX + sidebarButtonWidth + switchGap
    /// 视图切换和中间一组靠左时的间距
    static let switchGap: CGFloat = 12

    /// 中间一组靠左时的左缘（从顶部栏这一层的左边量）：跟在左上角一组后面 12（spec TB-03）；
    /// 边栏停靠时再不早于看图区左边（SB-198 靠左时靠在标题的位置）
    static func leftEdge(_ w: TopBarWidths) -> CGFloat {
        max(leadingGroupRight(viewSwitch: w.viewSwitch) + switchGap, w.stageMinX) - w.barMinX
    }

    /// 标题（文件名 / 文件夹名）的左边（从顶部栏这一层的左边量，SB-197）：边栏停靠时对齐看图区左边；
    /// 边栏拖得很窄、左上角一组右边再留 14 已经超过看图区左边时，跟在左上角一组后面 14。不停靠时照 0.7 跟在后面 14
    static func titleLeft(_ w: TopBarWidths) -> CGFloat {
        max(leadingGroupRight(viewSwitch: w.viewSwitch) + gap, w.stageMinX) - w.barMinX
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
        let filterWidth: CGFloat = switch filter {
        case .full: w.filterFull
        case .count: w.filterCount
        case .icon: w.filterIcon
        }
        return filterWidth > 0 ? seg + Self.groupSpacing + filterWidth : seg
    }

    /// 右边一组（缩放、序号、工具组）加右边距
    func rightWidth(_ w: TopBarWidths, hasZoom: Bool) -> CGFloat {
        var total = w.tools + Self.trailing
        if w.counter > 0 { total += (counterShort && w.counterShort > 0 ? w.counterShort : w.counter) + Self.gap }
        if hasZoom {
            switch zoom {
            case .full: total += w.zoomFull + Self.gap
            case .percent: total += w.zoomPercent + Self.gap
            case .menu: break
            }
        }
        return total
    }

    func fits(width: CGFloat, widths: TopBarWidths, hasZoom: Bool) -> Bool {
        let c = centerWidth(widths)
        let rightStart = width - rightWidth(widths, hasZoom: hasZoom)
        let left = Self.leftEdge(widths)
        if leftAligned { return left + c + Self.gap <= rightStart }
        return width / 2 + c / 2 + Self.gap <= rightStart && width / 2 - c / 2 >= left
    }

    /// 这个窗口宽度用哪一档；都放不下时用最后一档
    static func choose(width: CGFloat, widths: TopBarWidths, hasZoom: Bool) -> TopBarTier {
        steps.first { $0.fits(width: width, widths: widths, hasZoom: hasZoom) } ?? steps[steps.count - 1]
    }
}
