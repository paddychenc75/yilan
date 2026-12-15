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
    /// v0.8：边栏停靠着（红绿灯在边栏里，顶部栏最左是边栏按钮，SB-24）
    var sidebarDocked = false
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
    /// 顶部栏左边距（边栏停靠时边栏按钮就从这里开始）
    static let barLeading: CGFloat = 20
    /// 边栏停靠时，边栏按钮离边栏右边 16，和右边顶部栏离窗口边一样
    /// （负责人 2026-12-14 看真机后定，原设计稿 513 是离玻璃边 28；2026-12-15 定 macOS 15 也是 16）
    static let dockedGapToSidebar: CGFloat = 16
    /// 边栏停靠时顶部栏左边距（从看图区左边，即边栏这一列的右边算起）：减去边栏面板自己右边留的空。
    /// macOS 26 边栏是浮着的玻璃，右边留 8（Theme.sidebarMargin），这里是 8；macOS 15 边栏贴边满高、不留空，这里是 16。
    /// 左箭头跟着左移 barLeading − dockedLeading（26 上 12、15 上 4），和边栏按钮对齐
    static func dockedLeading(sidebarMargin: CGFloat) -> CGFloat {
        dockedGapToSidebar - sidebarMargin
    }
    /// 本机系统上的停靠左边距
    static var dockedLeading: CGFloat { dockedLeading(sidebarMargin: Theme.sidebarMargin) }
    /// 边栏停靠时左箭头左移多少，和边栏按钮左边对齐（箭头平时离看图区左边 20 = barLeading）
    static func dockedArrowShift(sidebarMargin: CGFloat = Theme.sidebarMargin) -> CGFloat {
        barLeading - dockedLeading(sidebarMargin: sidebarMargin)
    }
    /// v0.8 边栏按钮（36 宽）和它后面的间距（SB-24）
    static let sidebarButtonWidth: CGFloat = 36

    /// 左边固定部分（红绿灯占位、边栏按钮）的右边：停靠时 macOS 26 是 8 + 36 + 14 = 58、macOS 15 是 16 + 36 + 14 = 66；
    /// 收起时 84 + 36 + 14 = 134（技术方案第二部分第 8 节）
    static func leftEdge(sidebarDocked: Bool, sidebarMargin: CGFloat = Theme.sidebarMargin) -> CGFloat {
        (sidebarDocked ? dockedLeading(sidebarMargin: sidebarMargin) : trafficLightsEdge) + sidebarButtonWidth + gap
    }
    /// 边栏收起时的左缘
    static let leftEdge: CGFloat = leftEdge(sidebarDocked: false)
    /// 视图切换和中间一组靠左时的间距
    static let switchGap: CGFloat = 12

    /// 中间一组靠左时的左缘：有视图切换时紧跟在它右边（spec TB-03）
    static func leftEdge(_ w: TopBarWidths) -> CGFloat {
        let base = leftEdge(sidebarDocked: w.sidebarDocked)
        return w.viewSwitch > 0 ? base + 2 + w.viewSwitch + switchGap : base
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
