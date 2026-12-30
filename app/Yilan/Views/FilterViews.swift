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

/// 顶部栏的筛选按钮（v0.8.1 FB1、FB3、FB4、FB8，画板 601 至 605）：31 高、圆角 14、不带胶囊底，图标 18。
/// 没有条件写“筛选”；只有一个条件直接写出来（“视频”“≥3 星”），太长或放不下写“筛选”加个数；窄窗口只留图标加个数。
/// 有条件时后面有小叉（FL-71、FL-73），面板开着时不显示、位置留着。面板开着或有条件时强调色字、强调色 18% 底（VP-09）
struct FilterButton: View {
    let summary: FilterSummary
    let mode: FilterButtonMode
    let open: Bool
    /// 有条件可清（含在当前类型下暂时不起作用的，FL-126）
    var canClear = false
    let action: () -> Void
    /// 点小叉：清除全部筛选，不开面板（FL-73）
    var onClear: () -> Void = {}
    /// 鼠标在按钮上、不在小叉上（条件列表跟着它出现和消失，FL-75）
    var onHoverBody: (Bool) -> Void = { _ in }

    @State private var hoverBody = false

    static let height: CGFloat = 32
    static let radius: CGFloat = 9
    /// 小叉和它右边的空
    static let clearWidth: CGFloat = 22
    /// 直接写出来的条件最多多宽，再长写个数（FB3）
    static let conditionMaxWidth: CGFloat = 150

    /// 按钮上直接写的条件：正好一个条件、而且不太长；其余 nil（FB3）
    static func condition(_ summary: FilterSummary) -> String? {
        guard summary.kinds == 1, let text = summary.parts.first else { return nil }
        let width = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
        return width <= conditionMaxWidth ? text : nil
    }

    /// 小叉的提示（FL-72）：“清除筛选 ⌥⌘F”，键跟着按键数据变；没有键只写“清除筛选”（KC-166）
    private var clearHelp: String {
        let store = KeymapStore.shared
        guard let key = store.keymap.primaryKey(for: .filterClear) else { return String(localized: "清除筛选") }
        return String(localized: "清除筛选 \(key.label(in: store.layout))", comment: "筛选按钮小叉的提示（FL-72）；%@ 是“清除筛选”现在的键")
    }

    var body: some View {
        let active = summary.isActive
        let lit = active || open
        let condition = mode == .full ? Self.condition(summary) : nil
        let clears = active || canClear
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 15.5, weight: .regular))
                        .frame(width: 18, height: 18)
                    if let condition {
                        Text(verbatim: condition)
                    } else if mode != .icon {
                        Text("筛选")
                    }
                    if active, condition == nil {
                        Text(verbatim: "\(summary.kinds)")
                            .font(Look.numbers(.system(size: 10.5, weight: .bold)))
                            .foregroundStyle(YilanColor.onPrimary)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(YilanColor.actionPrimary))
                    }
                }
                .padding(.leading, 8)
                // 面板开着时小叉不显示，位置算在按钮里：再点一次就是关面板（FB8）
                .padding(.trailing, clears ? (open ? 4 + Self.clearWidth : 0) : 8)
                .frame(height: Self.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { h in hoverBody = h; onHoverBody(h) }
            .help(Text(verbatim: active ? "" : Shortcuts.help(String(localized: "筛选"), .filterPanel)))
            .accessibilityLabel(Text("筛选"))
            .accessibilityValue(Text(verbatim: summary.parts.joined(separator: ", ")))
            if clears, !open {
                YilanClearButton(label: String(localized: "清除筛选"), hint: clearHelp, tint: Look.accentTint, action: onClear)
                    // 能点的范围 24，画出来仍离右边 6
                    .padding(.trailing, 2)
                    .frame(height: Self.height)
            }
        }
        .font(.system(size: YilanMetrics.labelSize, weight: .regular))
        .lineLimit(1)
        .foregroundStyle(lit ? Look.accentTint : Color.white)
        .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
            .fill(lit ? Look.filterOnFill : hoverBody ? Look.fillHover : .clear))
        .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .fixedSize()
        .onChange(of: active) { _, on in if !on, hoverBody { onHoverBody(false) } }
    }
}

/// 悬停在筛选按钮上、摘要没写全时，按钮下方的条件列表（设计稿 .f4tip，FL-75 至 FL-78）：
/// 一行一种条件，左边条件名、右边选中的值；最后一行「符合 N 个，共 M 个」
struct FilterConditionList: View {
    let lines: [FilterSummary.Line]
    let matching: Int
    let total: Int

    private static func width(_ text: String, _ weight: NSFont.Weight) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: weight)]).width) + 1
    }

    var body: some View {
        // 宽度按内容（max-content），整个列表最宽 330；右边一列放不下时换行
        let titleWidth = lines.map { Self.width($0.title, .regular) }.max() ?? 0
        let valueWidth = min(lines.map { Self.width($0.text, .medium) }.max() ?? 0, 330 - 26 - 14 - titleWidth)
        VStack(alignment: .leading, spacing: 0) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 3) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    GridRow {
                        Text(verbatim: line.title).foregroundStyle(YilanColor.textSecondary).fixedSize()
                        Text(verbatim: line.text).fontWeight(.medium).foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: valueWidth, alignment: .leading)
                    }
                }
            }
            .font(.system(size: YilanMetrics.smallLabelSize))
            YilanDivider()
                .padding(.top, 8)
            Text("符合 \(Formatting.count(matching)) 个，共 \(Formatting.count(total)) 个", comment: "条件列表的最后一行（FL-78）")
                .font(.system(size: 11)).foregroundStyle(YilanColor.textTertiary)
                .padding(.top, 7)
        }
        .padding(EdgeInsets(top: 10, leading: 13, bottom: 10, trailing: 13))
        .fixedSize()
        .thickGlass(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .allowsHitTesting(false)
    }
}

/// 筛选面板中间分区展开后滚到哪（FL-32）：纯函数，测试见 CaptureFilterTests
enum FilterScroll {
    /// 分区在滚动内容里量位置用的坐标系
    static let space = "yilan.filter.sections"

    /// frame：展开的分区（连同它那一行）在内容里的位置；offset：现在滚到的 y；viewport：可见的高度。
    /// 露得全：滚最少的量让它整个露出来；露不全（比可见区高）：让分区那一行贴着可见区顶端。已经整个看得见时不滚（nil）
    static func target(frame: CGRect, offset: CGFloat, viewport: CGFloat, contentHeight: CGFloat) -> CGFloat? {
        guard viewport > 0 else { return nil }
        let maxOffset = max(0, contentHeight - viewport)
        let y: CGFloat
        if frame.height > viewport {
            y = frame.minY
        } else if frame.maxY > offset + viewport {
            y = frame.maxY - viewport
        } else if frame.minY < offset {
            y = frame.minY
        } else {
            return nil
        }
        let clamped = min(max(0, y), maxOffset)
        return abs(clamped - offset) < 0.5 ? nil : clamped
    }
}

/// 筛选面板（画板 1114）：外壳、标题行、分段同排序面板；分区可以继续往下加
struct FilterPanel: View {
    static let width = YilanPopover.width

    let filter: BrowseFilter
    let type: MediaFilter
    let facets: FilterFacets
    /// 星级还在后台读取（spec R4-08）
    let loadingRatings: Bool
    /// 类型三段上的个数（FB2）
    var typeCounts: [MediaFilter: Int] = [:]
    var onType: (MediaFilter) -> Void = { _ in }
    let onRating: (RatingCriterion.Mode) -> Void
    var onComparison: (RatingCriterion.Comparison) -> Void = { _ in }
    let onToggleFormat: (FormatGroup) -> Void
    /// 访达标签分区（spec TG4）
    var onToggleTag: (TagFacet) -> Void = { _ in }
    /// 「没有颜色标签」（v0.8 SP7）
    var onToggleNoColorTag: () -> Void = {}
    /// 保护分区（LK2）
    var onToggleProtection: () -> Void = {}
    let onClear: () -> Void
    var onClose: () -> Void = {}
    /// 箭头中心离面板左边多远
    var tip: CGFloat = YilanPopover.width / 2
    /// 「清除筛选」能不能点：看用户选的原样（含暂时不起作用的，FL-126）；nil = 看 filter
    var canClear: Bool? = nil
    /// 中间各分区最多多高：窗口矮时头部、排序一行和底部不动，中间在面板里滚动（FL-31、设计稿 419）
    var maxSectionsHeight: CGFloat = 420
    /// 整个面板最多多高（v0.8 UI-115：面板最低到窗口底上面 12）；中间一块再按头部、底部实际量到的高让出来。nil = 不限
    var maxHeight: CGFloat? = nil
    // 拍摄信息一组（v0.7 FL）
    var table: FactsTable = .empty
    var captureProgress: BrowserModel.CaptureProgress? = nil
    var onCapture: (CaptureValue) -> Void = { _ in }
    var onCaptureMonth: ([Int32]) -> Void = { _ in }
    /// 格式分区第三行的插槽：C 的「实况」「RAW + JPEG」两个胶囊（技术方案第三部分 3.2.8）
    var pairChips: AnyView? = nil

    /// 中间各分区的滚动位置（FL-32 展开分区后按算好的位置滚，见 FilterScroll）
    @State private var scroll = ScrollPosition(edge: .top)
    /// 此刻滚到哪（内容的 y）、内容多高
    @State private var scrollOffset: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    /// 头部、底部量到的高（中文、英文、底部说明折不折行都不一样）。量到之前按 FixedParts.estimate
    @State private var fixed = FixedParts()
    @State private var keyTarget = KeyRouter.FilterFocus()
    @Namespace private var focusScope
    @FocusState private var containsFocus: Bool
    @FocusState private var focusedType: MediaFilter?

    /// 面板里不滚动的几块的高
    struct FixedParts: Equatable {
        var header: CGFloat = 24
        var footer: CGFloat = 41

        /// 上下内边距 14 + 12，头部与底部分别留 14 点，排序在顶栏独立呈现（VA5-01）
        var total: CGFloat {
            14 + 12 + header + footer + 14 * 2
        }
    }

    /// 中间一块最多多高（UI-115）：maxHeight 减去不滚动的几块，不超过 FL-31 的 420，最少 60（再矮就只能看见一行）
    nonisolated static func sectionsLimit(maxHeight: CGFloat?, fixed: CGFloat, cap: CGFloat) -> CGFloat {
        guard let maxHeight else { return cap }
        return max(60, min(cap, maxHeight - fixed))
    }

    /// 中间一块没滚到底：底部 22 渐隐（UI-115）
    nonisolated static func showsBottomFade(offset: CGFloat, contentHeight: CGFloat, viewport: CGFloat) -> Bool {
        contentHeight - viewport - offset > 1
    }

    /// 底部渐隐的高（UI-115）
    static let bottomFade: CGFloat = 22

    var body: some View {
        let limit = Self.sectionsLimit(maxHeight: maxHeight, fixed: fixed.total, cap: maxSectionsHeight)
        let fades = Self.showsBottomFade(offset: scrollOffset, contentHeight: contentHeight, viewport: min(contentHeight, limit))
        VStack(alignment: .leading, spacing: 14) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fixed.header = $0 }
            YilanScrollView(position: $scroll) {
                VStack(alignment: .leading, spacing: 14) {
                    // 类型在最上面（v0.8.1 FB2）
                    typeSection
                    // 分区顺序：星级 → 标签 → 保护 → 格式 →「拍摄信息」一组（FL-24）
                    ratingSection
                    // 「没有颜色标签」生效时分区也留着，直到取消（SP-02）
                    if !tagFacets.isEmpty || filter.tags.noColorTag { tagSection }
                    // 文件夹里有受保护的文件才出现；条件生效时保留到取消（LK2-01）
                    if facets.hasProtected || filter.protection.isActive { protectionSection }
                    if !formatGroups.isEmpty || pairChips != nil { formatSection }
                    CaptureFilterGroup(table: table, type: type, filter: filter, facets: facets, progress: captureProgress,
                                       onToggle: onCapture, onMonth: onCaptureMonth) { frame in
                        // 展开的分区排好了（frame 是它在滚动内容里的位置）：露得全就整个露出来，露不全就让这一行贴着顶（FL-32）。
                        // 原来用 ScrollViewReader.scrollTo(id, anchor: nil)：在这个固定高度的滚动区里不滚，所以自己算位置。
                        // 等面板跟着展开长高的动画（0.15 秒）走完再算、再滚：中途改滚动位置会被长高的过程吃掉
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            let viewport = min(contentHeight, limit)
                            guard let y = FilterScroll.target(frame: frame, offset: scrollOffset, viewport: viewport,
                                                              contentHeight: contentHeight) else { return }
                            withAnimation(.easeOut(duration: 0.2)) { scroll.scrollTo(y: y) }
                        }
                    }
                }
                // 量分区位置的坐标系跟着内容走，量到的就是内容里的 y（和滚到哪无关）
                .coordinateSpace(.named(FilterScroll.space))
            }
            .onScrollGeometryChange(for: CGPoint.self) { CGPoint(x: $0.contentOffset.y, y: $0.contentSize.height) } action: { _, g in
                scrollOffset = g.x
                contentHeight = g.y
            }
            .scrollIndicators(.never)
            .frame(maxHeight: limit)
            .fixedSize(horizontal: false, vertical: true)
            // 没滚到底时底部渐隐，提示下面还有（UI-115）
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, fades ? .clear : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.bottomFade)
                }
            }
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fixed.footer = $0 }
        }
        .padding(YilanPopover.padding)
        .frame(width: Self.width)
        .modifier(YilanPopoverSurface(tip: tip))
        .focusScope(focusScope)
        .focusSection()
        .focused($containsFocus)
        .onAppear {
            KeyRouter.shared.filterFocus = keyTarget
            // “全部”一直可用。失焦后第一个导航键重新进入面板，不把原键送给底图。
            keyTarget.enter = { [first = $focusedType] in first.wrappedValue = .all }
            if !(KeyRouter.shared.mainWindow?.firstResponder is NSText) { focusedType = type }
        }
        .onChange(of: containsFocus, initial: true) { _, inside in keyTarget.containsFocus = inside }
        .onDisappear {
            if KeyRouter.shared.filterFocus === keyTarget { KeyRouter.shared.filterFocus = nil }
            keyTarget.enter = {}
        }
    }

    // MARK: 头部：筛选 / 符合 N 个 共 M 个

    private var header: some View {
        YilanPopoverHeader(title: "筛选", close: onClose) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if loadingRatings {
                    Text("正在读取星级…").foregroundStyle(YilanColor.textSecondary)
                }
                let count = Text(verbatim: Formatting.count(facets.resultCount)).font(Theme.mono(13, .semibold)).foregroundColor(.white)
                Text("符合 \(count) 个 · 共 \(facets.total) 个", comment: "筛选面板头部：符合条件的个数，和文件夹里一共几个")
            }
            .font(.system(size: YilanMetrics.smallLabelSize))
            .foregroundStyle(YilanColor.textSecondary)
        }
    }

    // MARK: 类型（v0.8.1 FB2，画板 602）

    private var typeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            YilanPopoverSection(title: Text("类型", comment: "筛选面板：类型分区的标题"))
            TypeSegments(selection: type, counts: typeCounts, onSelect: onType, focus: $focusedType)
        }
    }

    // MARK: 星级

    private var ratingValue: Int {
        if case .stars(let n) = filter.rating.mode { return n }
        return 0
    }

    /// 「只看视频」时也照常可用（v0.7 VR-19：视频能评星了）
    private var ratingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 标题右边：「不低于」|「等于」，只对选中的 N 星起作用；不限 / 未评星时置灰
            HStack {
                YilanPopoverSection(title: Text("星级"))
                ComparisonSegments(level: ratingValue, selected: filter.rating.effectiveComparison, onSelect: onComparison)
            }
            HStack(spacing: 8) {
                FilterChip(title: Text("不限"), count: nil, selected: filter.rating.mode == .any, enabled: true, exclusive: true) { onRating(.any) }
                StarRow(rating: ratingValue, size: 21, spacing: 4,
                        includesHigher: filter.rating.effectiveComparison == .atLeast,
                        help: { n in
                            String(localized: "\(n) 星及以上 \(facets.atLeastCount(n)) 个 · 仅 \(n) 星 \(facets.exactCounts[n]) 个",
                                   comment: "筛选面板：悬停第 N 颗星时的两种数量")
                        }) { value in
                    onRating(value == 0 ? .any : .stars(value))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(Capsule().fill(YilanColor.choiceTrack))
                FilterChip(title: Text("未评星"), count: Formatting.count(facets.unratedCount), countMinWidth: 20,
                           selected: filter.rating.mode == .unrated, enabled: true, exclusive: true) {
                    onRating(filter.rating.mode == .unrated ? .any : .unrated)
                }
            }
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
            // 「没有颜色标签」选中算 1 个（SP-10）
            sectionTitle(Text("标签"), value: filter.tags.isActive
                ? Text("已选 \(filter.tags.selectedCount) 个", comment: "筛选面板标签分区的当前值（TX-F01）") : Text("不限"))
            // 「没有颜色标签」单独占第一行（SP-01、设计稿 528）：和下面的标签胶囊之间 12（6 + 换行 + 6）
            let noTagCount = facets.noColorTagCount
            FilterChip(title: Text(verbatim: TagCriterion.noColorTagTitle), mark: .ring,
                       count: Formatting.count(noTagCount), selected: filter.tags.noColorTag,
                       enabled: noTagCount > 0 || filter.tags.noColorTag, action: onToggleNoColorTag)
                .padding(.bottom, tagFacets.isEmpty ? 0 : 4)
            FlowLayout(spacing: 6) {
                ForEach(tagFacets) { facet in
                    let count = facets.tagCounts[facet.key] ?? 0
                    let selected = filter.tags.selected.contains(facet.key)
                    // 数量为 0 且没选中的变灰、不能点；已选中的数量变成 0 仍然可以点（spec TG4-06）
                    FilterChip(title: Text(verbatim: facet.name), mark: facet.color.map { .dot($0.color) } ?? .ring,
                               count: Formatting.count(count), selected: selected,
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

    /// 列哪些格式：当前类型下有的（FL-119），加上选中、但哪个类型下都没有文件了的（数量 0）；
    /// 暂时不起作用的（别的类型才有）不列（FL-123、FL-129）
    private var formatGroups: [FormatGroup] {
        let here = table.available[type]?.formats ?? Set(facets.presentFormats)
        let all = table.available[.all]?.formats ?? Set(facets.presentFormats)
        return FormatGroup.allCases.filter { here.contains($0) || (filter.format.selected.contains($0) && !all.contains($0)) }
    }

    private var formatSection: some View {
        let images = formatGroups.filter { $0.kind == .image }
        let videos = formatGroups.filter { $0.kind == .video }
        return VStack(alignment: .leading, spacing: 8) {
            // 「实况」「RAW + JPEG」也算在「已选 N 种」里（设计稿 f4Fmt）
            sectionTitle(Text("格式"), value: filter.format.isActive
                ? Text("已选 \(filter.format.selected.count + filter.format.pairKinds.count) 种", comment: "筛选面板格式分区的当前值") : Text("不限"))
            VStack(alignment: .leading, spacing: 6) {
                if !images.isEmpty { chips(images) }
                if !videos.isEmpty { chips(videos) }
                if let pairChips { pairChips }
            }
        }
    }

    private func chips(_ groups: [FormatGroup]) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(groups) { group in
                // 只列当前类型下的格式（FL-119），不再有 0.6 那种「类型排除了、写 —」的胶囊
                let count = facets.formatCounts[group] ?? 0
                let selected = filter.format.selected.contains(group)
                FilterChip(title: Text(verbatim: group.title), count: Formatting.count(count),
                           selected: selected, enabled: count > 0 || selected) { onToggleFormat(group) }
            }
        }
    }

    private func sectionTitle(_ title: Text, value: Text) -> some View {
        YilanPopoverSection(title: title, value: value)
    }

    // MARK: 底部

    private var footerHint: Text {
        let store = KeymapStore.shared
        return Text(verbatim: Self.footerText(store.keymap, layout: store.layout))
    }

    /// 面板底部的说明（KC-170）：⌘F 跟着“打开 / 关闭筛选面板”的键变；它没有键时不写这一段
    static func footerText(_ keymap: Keymap, layout: KeyLayout) -> String {
        guard let key = keymap.primaryKey(for: .filterPanel) else {
            return String(localized: "数字键选星级", comment: "筛选面板底部（KC-T53）")
        }
        return String(localized: "数字键选星级 · \(key.label(in: layout)) 开关", comment: "筛选面板底部；%@ 是“打开 / 关闭筛选面板”现在的键")
    }

    private var footer: some View {
        VStack(spacing: 10) {
            YilanDivider()
            HStack {
                let clearable = canClear ?? filter.isActive
                YilanLinkButton(String(localized: "清除筛选"), action: onClear).disabled(!clearable)
                Spacer()
                footerHint.font(.system(size: 11)).foregroundStyle(YilanColor.textTertiary)
            }
        }
    }
}

/// 筛选面板里的胶囊（VA5-93）：高 26，左右 10。能选多个的选中是玉青描边加淡底，只能选一个的是玉青实底。
struct FilterChip: View {
    /// 名字前面的图形，直径 10
    enum Mark: Equatable { case none, dot(Color), ring }

    let title: Text
    var mark = Mark.none
    let count: String?
    /// 数量至少占这么宽（靠右）：数量位数变化时胶囊宽度不变，旁边的控件不跟着动
    var countMinWidth: CGFloat? = nil
    let selected: Bool
    let enabled: Bool
    /// 数量是 0：只把字变淡，仍然可以点（拍摄信息的胶囊，FL-35）；选中的不变淡
    var dimmed = false
    /// 一组里只能选一个
    var exclusive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                switch mark {
                case .none: EmptyView()
                case .dot(let color): Circle().fill(color).frame(width: 10, height: 10)
                case .ring: Circle().strokeBorder(lineWidth: 1.5).opacity(0.7).frame(width: 10, height: 10)
                }
                title.font(.system(size: YilanMetrics.smallLabelSize, weight: .medium)).lineLimit(1)
                if let count {
                    Text(verbatim: count).font(Theme.mono(10.5)).opacity(selected ? 0.8 : 0.65)
                        .frame(minWidth: countMinWidth, alignment: .trailing)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
        }
        .buttonStyle(FilterChipStyle(selected: selected, exclusive: exclusive, dimmed: dimmed && !selected))
        .disabled(!enabled)
        .fixedSize()
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 增强可辨性时用明暗和实线圈标出勾选，字数、分行和按压范围不变。
private struct FilterChipStyle: ButtonStyle {
    let selected: Bool
    let exclusive: Bool
    let dimmed: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    private var display = ViewerContrast()

    init(selected: Bool, exclusive: Bool, dimmed: Bool) {
        self.selected = selected
        self.exclusive = exclusive
        self.dimmed = dimmed
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed, hovered = hovering && enabled
        let marked = selected && display.markSelection
        let solid = selected && exclusive
        let fill: Color = if solid { YilanColor.primaryFill(pressed: pressed, hovering: hovered) }
            else if marked { Color(white: pressed ? 0.4 : hovered ? 0.34 : 0.28) }
            else if selected { pressed ? YilanColor.selectionPressed : hovered ? YilanColor.selectionHover : YilanColor.selection }
            else { YilanControlState(enabled: enabled, pressed: pressed, selected: false, hovering: hovered).fill(resting: YilanColor.choiceTrack) }
        let border = marked ? Color.white : display.increased ? display.outline : selected && !exclusive ? YilanColor.selectionLabel : .clear
        configuration.label
            .foregroundStyle(solid ? YilanColor.onPrimary : selected && !marked ? YilanColor.selectionLabel : dimmed ? YilanColor.textTertiary : .white)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(border, lineWidth: marked ? 2 : 1).allowsHitTesting(false))
            .contentShape(Capsule())
            .contentShape(.focusEffect, Capsule())
            .opacity(enabled ? 1 : Look.disabledOpacity)
            .onHover { hovering = $0 }
    }
}

/// 星级比较方式的两段小开关（样子同类型三段，选中块滑过去）：
/// 「3 星及以上」|「仅 3 星」；没选星级时是置灰的通用说法；5 星只有一个标签
struct ComparisonSegments: View {
    let level: Int
    let selected: RatingCriterion.Comparison
    let onSelect: (RatingCriterion.Comparison) -> Void

    @Namespace private var highlight
    @ViewerReduceMotion private var reduceMotion

    var body: some View {
        if level >= 5 {
            Text("5 星", comment: "筛选面板：选了 5 星时只有一种意思")
                .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                .foregroundStyle(YilanColor.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
        } else {
            HStack(spacing: 0) {
                ForEach(RatingCriterion.Comparison.allCases, id: \.self) { c in
                    ComparisonSegment(title: label(c), selected: c == selected && level > 0, highlight: highlight) { onSelect(c) }
                        .accessibilityAddTraits(c == selected ? .isSelected : [])
                }
            }
            .modifier(YilanSegmentTrack())
            .segmentAnimation(selected, reduceMotion: reduceMotion)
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

/// 筛选面板分段里的一段，样子同类型三段
private struct ComparisonSegment: View {
    let title: Text
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            title
                .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 22)
                .contentShape(Rectangle())
                .segmentThumb(selected: selected, id: "comparison", in: highlight) { YilanSegmentThumb() }
        }
        .buttonStyle(SegmentLabelStyle(selected: selected, hovering: hovering, filled: true))
        .onHover { hovering = $0 }
    }
}

extension SortKey {
    /// 排序方式的名字（菜单、顶栏提示）
    var title: String { String(localized: resource) }
}

/// 筛选面板最上面的类型三段（v0.8.1 FB2，画板 602）：全部、图片、视频，各带个数，一次选一个。
/// 个数为 0 的灰掉；“全部”一直能选（FB5）
struct TypeSegments: View {
    let selection: MediaFilter
    let counts: [MediaFilter: Int]
    let onSelect: (MediaFilter) -> Void
    let focus: FocusState<MediaFilter?>.Binding

    @Namespace private var highlight
    @ViewerReduceMotion private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MediaFilter.allCases) { filter in
                Segment(filter: filter, count: counts[filter] ?? 0, selected: filter == selection, highlight: highlight) { onSelect(filter) }
                    .focused(focus, equals: filter)
            }
        }
        .modifier(YilanSegmentTrack())
        .segmentAnimation(selection, reduceMotion: reduceMotion)
    }

    /// 能不能点：有文件、已经选中，或者是“全部”
    static func enabled(_ filter: MediaFilter, count: Int, selected: Bool) -> Bool { count > 0 || selected || filter == .all }

    private struct Segment: View {
        let filter: MediaFilter
        let count: Int
        let selected: Bool
        let highlight: Namespace.ID
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            let enabled = TypeSegments.enabled(filter, count: count, selected: selected)
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(filter.title).font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                    Text(verbatim: Formatting.count(count))
                        .font(Look.numbers(.system(size: 10.5, weight: .regular)))
                        .opacity(0.65)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .contentShape(Rectangle())
                .segmentThumb(selected: selected, id: "type", in: highlight) {
                    YilanSegmentThumb()
                }
            }
            .buttonStyle(SegmentLabelStyle(selected: selected, hovering: hovering && enabled, filled: true))
            .onHover { hovering = $0 }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .help(Text(verbatim: filter.help))
            .accessibilityLabel(filter.accessibilityLabel(count: count))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
