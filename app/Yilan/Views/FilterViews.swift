import SwiftUI

/// 漏斗图标（设计稿 funnel：M4 5.5h16l-6.2 7.2v5.3l-3.6 1.8v-7.1z）
struct FunnelShape: Shape {
    func path(in rect: CGRect) -> Path {
        let pts: [(CGFloat, CGFloat)] = [(4, 5.5), (20, 5.5), (13.8, 12.7), (13.8, 18), (10.2, 19.8), (10.2, 12.7)]
        var p = Path()
        p.addLines(pts.map { CGPoint(x: rect.minX + $0.0 / 24 * rect.width, y: rect.minY + $0.1 / 24 * rect.height) })
        p.closeSubpath()
        return p
    }
}

struct FunnelIcon: View {
    var size: CGFloat = 15
    var body: some View {
        FunnelShape()
            .stroke(style: StrokeStyle(lineWidth: 1.8 / 24 * size, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

/// 顶部栏的筛选按钮（设计稿 .rb，spec R5-02 ~ R5-04）：
/// 没筛选时普通玻璃；有筛选时强调色并写出摘要；窄了缩成“筛选 · 2”，再缩成漏斗 + 数字徽标
struct FilterButton: View {
    let filter: BrowseFilter
    let mode: FilterButtonMode
    let open: Bool
    let action: () -> Void

    var body: some View {
        let active = filter.isActive
        Button(action: action) {
            HStack(spacing: 7) {
                FunnelIcon()
                if mode == .icon {
                    if active {
                        Text(verbatim: "\(filter.activeKinds)")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(.white))
                    }
                } else {
                    Text("筛选")
                    if active {
                        Text(verbatim: "·").opacity(0.6)
                        Text(verbatim: mode == .full ? filter.summaryParts.joined(separator: " · ") : "\(filter.activeKinds)")
                            .monospacedDigit()
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .opacity(0.7)
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(active || open ? Color.white : Color.white.opacity(0.86))
            .padding(.leading, 11)
            .padding(.trailing, mode == .icon ? 11 : 12)
            .frame(height: 36)
            .background(Capsule().fill(active ? Theme.accent : Color.white.opacity(open ? 0.24 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .regularGlass(Capsule())
        .fixedSize()
        .help(active ? Text(verbatim: filter.summaryParts.joined(separator: " · ")) : Text("筛选（⌘F）"))
        .accessibilityLabel(Text("筛选"))
        .accessibilityValue(Text(verbatim: filter.summaryParts.joined(separator: ", ")))
    }
}

/// 筛选面板（设计稿 .fpop）：宽 336，圆角 22，内边距 14 / 16 / 12，厚玻璃；分区可以继续往下加
struct FilterPanel: View {
    static let width: CGFloat = 336

    let filter: BrowseFilter
    let type: MediaFilter
    let facets: FilterFacets
    /// 星级还在后台读取（spec R4-08）
    let loadingRatings: Bool
    /// 评星功能开着；关掉后面板里没有「星级」分区（spec T2-04）
    var showsRating = true
    let onRating: (RatingCriterion.Mode) -> Void
    var onComparison: (RatingCriterion.Comparison) -> Void = { _ in }
    let onToggleFormat: (FormatGroup) -> Void
    /// 访达标签分区（spec TG4）：简洁模式里没有
    var showsTags = true
    var onToggleTag: (TagFacet) -> Void = { _ in }
    /// 保护分区（LK2）：简洁模式里也有
    var showsProtection = true
    var onToggleProtection: () -> Void = {}
    let onClear: () -> Void
    /// 中间各分区最多多高：窗口矮时头部和底部不动，中间在面板里滚动（spec TG4-16、设计稿 325）
    var maxSectionsHeight: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    // 分区顺序：星级 → 标签 → 格式（spec TG4-01；保护分区以后加在标签后面）
                    if showsRating { ratingSection }
                    if showsTags, !tagFacets.isEmpty { tagSection }
                    // 文件夹里有受保护的文件才出现；条件生效时保留到取消（LK2-01）
                    if showsProtection, facets.hasProtected || filter.protection.isActive { protectionSection }
                    if !facets.presentFormats.isEmpty { formatSection }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .frame(maxHeight: maxSectionsHeight)
            .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
        .frame(width: Self.width)
        .thickGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: 头部：筛选 / 符合 N 个 共 M 个

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("筛选").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            Spacer(minLength: 8)
            if loadingRatings {
                Text("正在读取星级…").font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
            Text("符合 \(Text(verbatim: Formatting.count(facets.resultCount)).font(Theme.mono(13, .semibold)).foregroundColor(.white)) 个",
                 comment: "筛选面板头部：结果数；%@ 是数字")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text2)
            Text("共 \(facets.total) 个", comment: "筛选面板头部：文件夹里一共几个文件")
                .font(.system(size: 11))
                .foregroundStyle(Theme.text3)
        }
    }

    // MARK: 星级

    private var ratingValue: Int {
        if case .stars(let n) = filter.rating.mode { return n }
        return 0
    }

    private var ratingSection: some View {
        let videoOnly = type == .videos
        return VStack(alignment: .leading, spacing: 8) {
            if videoOnly {
                sectionTitle(Text("星级"), value: Text("视频暂不支持评星"))
            } else {
                // 标题右边：「不低于」|「等于」，只对选中的 N 星起作用；不限 / 未评星时置灰
                HStack {
                    Text("星级").font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
                    Spacer()
                    ComparisonSegments(level: ratingValue, selected: filter.rating.effectiveComparison, onSelect: onComparison)
                }
            }
            HStack(spacing: 8) {
                FilterChip(title: Text("不限"), count: nil, selected: filter.rating.mode == .any, enabled: true) { onRating(.any) }
                StarRow(rating: ratingValue, size: 21, spacing: 4,
                        includesHigher: filter.rating.effectiveComparison == .atLeast,
                        help: { n in
                            String(localized: "\(n) 星及以上 \(facets.atLeastCount(n)) 个 · 仅 \(n) 星 \(facets.exactCounts[n]) 个",
                                   comment: "筛选面板：悬停第 N 颗星时的两种数量")
                        }) { value in
                    onRating(value == 0 ? .any : .stars(value))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                FilterChip(title: Text("未评星"), count: Formatting.count(facets.unratedCount), countMinWidth: 20,
                           selected: filter.rating.mode == .unrated, enabled: true) {
                    onRating(filter.rating.mode == .unrated ? .any : .unrated)
                }
            }
            // 类型是“视频”时整个星级分区不可用（视频不评星）
            .disabled(videoOnly)
            .opacity(videoOnly ? 0.35 : 1)
        }
    }

    // MARK: 标签

    /// 要列的标签：文件夹里出现过的；正在生效的条件里有、文件夹里已经没有的也留着，直到取消（spec TG4-02）
    private var tagFacets: [TagFacet] {
        var list = facets.presentTags
        let present = Set(list.map(\.key))
        for key in filter.tags.selected where !present.contains(key) {
            let color: TagColor? = if case .color(let c) = key { c } else { nil }
            list.append(TagFacet(key: key, name: filter.tags.names[key] ?? TagFacet.fallbackName(key), color: color))
        }
        return list
    }

    private var tagSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(Text("标签"), value: filter.tags.isActive
                ? Text("已选 \(filter.tags.selected.count) 个", comment: "筛选面板标签分区的当前值（TX-F01）") : Text("不限"))
            FlowLayout(spacing: 6) {
                ForEach(tagFacets) { facet in
                    let count = facets.tagCounts[facet.key] ?? 0
                    let selected = filter.tags.selected.contains(facet.key)
                    // 数量为 0 且没选中的变灰、不能点；已选中的数量变成 0 仍然可以点（spec TG4-06）
                    TagFilterChip(facet: facet, count: Formatting.count(count), selected: selected,
                                  enabled: count > 0 || selected) { onToggleTag(facet) }
                }
            }
        }
    }

    // MARK: 保护

    private var protectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(Text(verbatim: BrowserModel.protectionTitle),
                         value: filter.protection.isActive ? Text("只看已保护", comment: "保护分区右侧小字（TX-L04）") : Text("不限"))
            let selected = filter.protection.isActive
            // 为 0 且没选中时变灰不能点（LK2-02）
            FilterChip(title: Text(Image(systemName: "lock")) + Text(verbatim: " ") + Text("已保护", comment: "筛选胶囊、按钮摘要（TX-L03）"),
                       count: Formatting.count(facets.protectedCount), selected: selected,
                       enabled: facets.protectedCount > 0 || selected, action: onToggleProtection)
        }
    }

    // MARK: 格式

    private var formatSection: some View {
        let images = facets.presentFormats.filter { $0.kind == .image }
        let videos = facets.presentFormats.filter { $0.kind == .video }
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle(Text("格式"), value: filter.format.isActive
                ? Text("已选 \(filter.format.selected.count) 种", comment: "筛选面板格式分区的当前值") : Text("不限"))
            VStack(alignment: .leading, spacing: 6) {
                if !images.isEmpty { chips(images) }
                if !videos.isEmpty { chips(videos) }
            }
        }
    }

    private func chips(_ groups: [FormatGroup]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(groups) { group in
                // 类型切换排除了这一类：变灰、数量写“—”（spec R5b-06）
                let excluded = (type == .images && group.kind == .video) || (type == .videos && group.kind == .image)
                let count = facets.formatCounts[group] ?? 0
                let selected = filter.format.selected.contains(group)
                FilterChip(title: Text(verbatim: group.title), count: excluded ? "—" : Formatting.count(count),
                           selected: selected, enabled: !excluded && (count > 0 || selected)) { onToggleFormat(group) }
            }
        }
    }

    private func sectionTitle(_ title: Text, value: Text) -> some View {
        HStack {
            title.font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
            Spacer()
            value.font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text2)
        }
    }

    // MARK: 底部

    private var footer: some View {
        VStack(spacing: 10) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            HStack {
                Button(action: onClear) { Text("清除筛选").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(filter.isActive ? Theme.link : Theme.text3)
                    .disabled(!filter.isActive)
                Spacer()
                Text(!showsRating ? "即时生效 · ⌘F 开关 · Esc 关闭" : type == .videos ? "⌘F 开关 · Esc 关闭" : "数字键选星级 · ⌘F 开关 · Esc 关闭").font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
        }
    }
}

/// 面板里的小胶囊（设计稿 .fchip）：高 26，左右 10，白 9% 底；选中强调色；不可用 35%
struct FilterChip: View {
    let title: Text
    let count: String?
    /// 数量至少占这么宽（靠右）：数量位数变化时胶囊宽度不变，旁边的控件不跟着动
    var countMinWidth: CGFloat? = nil
    let selected: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                title.font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                if let count {
                    Text(verbatim: count).font(Theme.mono(10.5)).foregroundStyle(selected ? Color.white.opacity(0.8) : Theme.text3)
                        .frame(minWidth: countMinWidth, alignment: .trailing)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(selected ? Theme.accent : Color.white.opacity(0.09)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .fixedSize()
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 标签分区的胶囊（设计稿 324）：同格式胶囊，前面加色点（无色标签是空心圆圈）；选中时整个变强调色，色点外加一圈白边
struct TagFilterChip: View {
    let facet: TagFacet
    let count: String
    let selected: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                TagMark(color: facet.color, size: 10, ring: selected)
                Text(verbatim: facet.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                Text(verbatim: count).font(Theme.mono(10.5)).foregroundStyle(selected ? Color.white.opacity(0.8) : Theme.text3)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(selected ? Theme.accent : Color.white.opacity(0.09)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .fixedSize()
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 结果为空（设计稿“没有符合条件的文件”，spec F-05）
struct EmptyFilterResultCard: View {
    let condition: String
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            FunnelIcon(size: 26)
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.1)))
                .padding(.bottom, 2)
            Text("没有符合条件的文件")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.top, 6)
            (Text("当前筛选：\(condition)", comment: "空结果卡片；%@ 是类型和条件，例如“视频 · ≥5 星”") + Text(verbatim: "\n")
             + Text("放宽条件，或清除筛选后查看全部文件。"))
                .font(.system(size: 13))
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.text2)
            Button("清除筛选", action: onClear)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 12)
        }
        .padding(EdgeInsets(top: 30, leading: 32, bottom: 26, trailing: 32))
        .frame(width: 420)
        .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// 星级比较方式的两段小开关（高 20）：「3 星及以上」|「仅 3 星」；没选星级时是置灰的通用说法；5 星只有一个标签
struct ComparisonSegments: View {
    let level: Int
    let selected: RatingCriterion.Comparison
    let onSelect: (RatingCriterion.Comparison) -> Void

    var body: some View {
        if level >= 5 {
            Text("5 星", comment: "筛选面板：选了 5 星时只有一种意思")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, 10)
                .frame(height: 26)
        } else {
            HStack(spacing: 0) {
                ForEach(RatingCriterion.Comparison.allCases, id: \.self) { c in
                    Button { onSelect(c) } label: {
                        label(c)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(c == selected && level > 0 ? .white : Theme.text2)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(c == selected && level > 0 ? Color.white.opacity(0.2) : .clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(c == selected ? .isSelected : [])
                }
            }
            .padding(1)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .disabled(level == 0)
            .opacity(level == 0 ? 0.4 : 1)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("星级比较方式"))
        }
    }

    private func label(_ c: RatingCriterion.Comparison) -> Text {
        switch (c, level > 0) {
        case (.atLeast, true): Text("\(level) 星及以上", comment: "筛选面板：N 星及以上")
        case (.exactly, true): Text("仅 \(level) 星", comment: "筛选面板：只要 N 星")
        case (.atLeast, false): Text("及以上", comment: "筛选面板：没选星级时的比较方式")
        case (.exactly, false): Text("仅此星级", comment: "筛选面板：没选星级时的比较方式")
        }
    }
}
