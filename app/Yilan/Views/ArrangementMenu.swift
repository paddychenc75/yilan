import SwiftUI

/// 先选怎么分组，再选组里怎么排（VA5-101）。两边互不影响。
struct ArrangementMenu: View {
    let model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var jumping = false

    private var sortLabel: String {
        model.dateGrouping != .none ? String(localized: "组内排序") : String(localized: "arrangement.sortBy", defaultValue: "排序方式")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            YilanPopoverHeader(title: "排序与分组", close: { dismiss() }) { EmptyView() }
            options.fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: YilanMetrics.labelSize))
        .foregroundStyle(YilanColor.textPrimary)
        .padding(YilanPopover.padding)
        .frame(width: YilanPopover.width)
        .modifier(YilanPopoverBackdrop())
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            grouping
            separator
            sortField
            direction(label: String(localized: "排序方向"), key: model.sortOrder.key,
                      ascending: model.sortOrder.ascending) { ascending in
                model.applySort(.init(key: model.sortOrder.key, ascending: ascending))
            }
            .fillingRow()
            .padding(.top, 9)
            separator
            HStack {
                Button { model.resetSortToDefault() } label: {
                    Text("恢复默认排序")
                        .foregroundStyle(model.sortIsCustom ? YilanColor.link : YilanColor.textSecondary)
                        .frame(height: 24).contentShape(Rectangle())
                }
                .disabled(!model.sortIsCustom)
                Spacer(minLength: 8)
                if let entries = dateJumpEntries { jumpMenu(entries) }
            }
            .font(.system(size: YilanMetrics.smallLabelSize))
            .foregroundStyle(YilanColor.link)
            .buttonStyle(YilanItemStyle(inset: 0, radius: YilanMetrics.compactMenuRadius))
            // 系统弹窗打开后不会跟着内容改高度。不分组时把那几行的高度空在最下面，切换分组时面板不变
            if model.dateGrouping == .none {
                groupedRows.hidden().disabled(true).accessibilityHidden(true)
            }
        }
    }

    private var separator: some View {
        YilanDivider().padding(.top, 14).padding(.bottom, 13)
    }

    nonisolated static func title(_ key: SortKey) -> String {
        key == .name ? String(localized: "文件名") : key.title
    }

    private var sortField: some View {
        let label = sortLabel
        let selection = Binding(get: { model.sortOrder.key }, set: { key in
            if key != model.sortOrder.key { model.applySort(model.sortOrder.switching(to: key)) }
        })
        return HStack(spacing: 6) {
            Text(verbatim: label).fontWeight(.semibold).accessibilityHidden(true)
            Spacer(minLength: 0)
            YilanDropdown(label, options: SortKey.allCases, selection: selection, size: .large(), title: Self.title)
        }
    }

    /// 不分组时只有这一排选项。分组后多出日期和组的先后（VA5-101）
    private var grouping: some View {
        let label = String(localized: "arrangement.groupBy", defaultValue: "分组", comment: "排序与分组面板：怎么分组")
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: label).fontWeight(.semibold).frame(minHeight: 19).accessibilityHidden(true)
            YilanSegments(label, options: DateGrouping.allCases,
                          selection: Binding(get: { model.dateGrouping }, set: { model.applyDateGrouping($0) }),
                          minimumHeight: 0) { $0.title }
                .fillingRow()
                .padding(.top, 8)
            if model.dateGrouping != .none { groupedRows }
        }
    }

    private var groupedRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            groupDate.padding(.top, 12)
            groupOrder.padding(.top, 9)
        }
    }

    private var groupDate: some View {
        let label = String(localized: "arrangement.groupDate", defaultValue: "分组日期", comment: "排序与分组面板：分组用哪种日期")
        let selection = Binding(get: { model.groupDate }, set: { model.applyDateGrouping(model.dateGrouping, date: $0) })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(verbatim: label).fontWeight(.semibold).accessibilityHidden(true)
                Spacer(minLength: 0)
                YilanDropdown(label, options: GroupDate.allCases, selection: selection, size: .large(), title: \.title)
                    .accessibilityHint(Text(verbatim: model.groupDate.note))
            }
            // 各种日期的说明长短不一，按最长的留高
            ZStack(alignment: .topLeading) {
                ForEach(GroupDate.allCases, id: \.self) { date in
                    Text(verbatim: date.note)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(date == model.groupDate ? 1 : 0)
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(YilanColor.textSecondary)
            .allowsTightening(true)
            .accessibilityHidden(true)
        }
    }

    private var groupOrder: some View {
        let label = String(localized: "arrangement.groupOrder", defaultValue: "分组顺序")
        let textWidth = [true, false].map { ViewingToolbarLayout.Labels.width(Self.directionTitle(.captureTime, ascending: $0)) }.max() ?? 0
        return HStack(spacing: 6) {
            Text(verbatim: label).fontWeight(.semibold).fixedSize().accessibilityHidden(true)
            Spacer(minLength: 0)
            direction(label: label, key: .captureTime, ascending: !model.groupsNewestFirst) { ascending in
                model.applyDateGrouping(model.dateGrouping, newestFirst: !ascending)
            }
            .fillingRow()
            .frame(width: max(168, 2 * (textWidth + 22)))
        }
    }

    private func direction(label: String, key: SortKey, ascending: Bool,
                           changed: @escaping @MainActor @Sendable (Bool) -> Void) -> YilanSegments<Bool> {
        YilanSegments(label, options: [true, false], selection: Binding(get: { ascending }, set: changed),
                      minimumHeight: 0) { Self.directionTitle(key, ascending: $0) }
    }

    nonisolated static func directionTitle(_ key: SortKey, ascending up: Bool) -> String {
        if key.isTime { return up ? String(localized: "最早在前") : String(localized: "最新在前") }
        if key == .rating { return up ? String(localized: "从低到高") : String(localized: "从高到低") }
        return BrowserModel.directionTitle(.init(key: key, ascending: up))
    }

    /// 跳转直接使用当前网格的同一份分组和列表索引。
    var dateJumpEntries: GridEntries? {
        guard model.isGrid, model.dateGrouping != .none else { return nil }
        let entries = model.gridEntries
        return entries.groups.count >= 6 ? entries : nil
    }

    private func jumpMenu(_ entries: GridEntries) -> some View {
        Button { jumping.toggle() } label: {
            HStack(spacing: 4) {
                Text("前往日期")
                Image(systemName: "chevron.down").font(.system(size: 9)).accessibilityHidden(true)
            }
            .frame(height: 24).contentShape(Rectangle())
        }
        .modifier(YilanDropdownAnchor(presented: $jumping, options: { entries.groups.map { YilanOption(title: $0.title) } },
                                      selection: { nil }) { index in
            if entries.groups.indices.contains(index), let target = entries.entry(at: entries.groups[index].range.lowerBound) {
                model.jumpToDate(target.url)
            }
            dismiss()
        })
    }
}
