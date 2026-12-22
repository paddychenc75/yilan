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

    @State private var hoverX = false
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
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(Look.accent))
                    }
                }
                .padding(.leading, 8)
                // 面板开着时小叉不显示，位置算在按钮里：再点一次就是关面板（FB8）
                .padding(.trailing, clears ? 4 + (open ? Self.clearWidth : 0) : 8)
                .frame(height: Self.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { h in hoverBody = h; onHoverBody(h) }
            .help(Text(verbatim: active ? "" : Shortcuts.help(String(localized: "筛选"), .filterPanel)))
            .accessibilityLabel(Text("筛选"))
            .accessibilityValue(Text(verbatim: summary.parts.joined(separator: ", ")))
            if clears, !open {
                Button(action: onClear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .heavy))
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Look.accentTint.opacity(hoverX ? 0.42 : 0.2)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .frame(height: Self.height)
                .onHover { hoverX = $0 }
                .help(Text(verbatim: clearHelp))
                .accessibilityLabel(Text("清除筛选"))
            }
        }
        .font(.system(size: 13, weight: .regular))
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
                        Text(verbatim: line.title).foregroundStyle(Theme.text2).fixedSize()
                        Text(verbatim: line.text).fontWeight(.medium).foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: valueWidth, alignment: .leading)
                    }
                }
            }
            .font(.system(size: 12))
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                .padding(.top, 8)
            Text("符合 \(Formatting.count(matching)) 个，共 \(Formatting.count(total)) 个", comment: "条件列表的最后一行（FL-78）")
                .font(.system(size: 11)).foregroundStyle(Theme.text3)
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

/// 筛选面板（设计稿 .fpop）：宽 336，圆角 22，内边距 14 / 16 / 12，厚玻璃；分区可以继续往下加
struct FilterPanel: View {
    /// v0.8 UI-90：宽 318，圆角 18，材质同 VP-11
    static let width: CGFloat = 318
    static let radius: CGFloat = 18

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
    /// 「清除筛选」能不能点：看用户选的原样（含暂时不起作用的，FL-126）；nil = 看 filter
    var canClear: Bool? = nil
    /// 中间各分区最多多高：窗口矮时头部、排序一行和底部不动，中间在面板里滚动（FL-31、设计稿 419）
    var maxSectionsHeight: CGFloat = 420
    /// 整个面板最多多高（v0.8 UI-115：面板最低到窗口底上面 12）；中间一块再按头部、排序一行、底部实际量到的高让出来。nil = 不限
    var maxHeight: CGFloat? = nil
    // 拍摄信息一组（v0.7 FL）
    var table: FactsTable = .empty
    var captureProgress: BrowserModel.CaptureProgress? = nil
    var onCapture: (CaptureValue) -> Void = { _ in }
    var onCaptureMonth: ([Int32]) -> Void = { _ in }
    /// 底部「排序」一行显示的排序（ST-12）
    var sort: ItemSortOrder? = nil
    /// 底部「排序」一行的按钮：弹出排序菜单（ST-13）。菜单关掉才返回
    var onSort: () -> Void = {}
    /// 格式分区第三行的插槽：C 的「实况」「RAW + JPEG」两个胶囊（技术方案第三部分 3.2.8）
    var pairChips: AnyView? = nil

    /// 中间各分区的滚动位置（FL-32 展开分区后按算好的位置滚，见 FilterScroll）
    @State private var scroll = ScrollPosition(edge: .top)
    /// 此刻滚到哪（内容的 y）、内容多高
    @State private var scrollOffset: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    /// 头部、排序一行、底部量到的高（中文、英文、底部说明折不折行都不一样）。量到之前按 FixedParts.estimate
    @State private var fixed = FixedParts()

    /// 面板里不滚动的几块的高
    struct FixedParts: Equatable {
        var header: CGFloat = 20
        var sort: CGFloat = 31
        var footer: CGFloat = 41

        /// 上下内边距 14 + 12，分块之间 14（有排序一行时 3 处，没有时 2 处）
        func total(hasSort: Bool) -> CGFloat {
            14 + 12 + header + (hasSort ? sort : 0) + footer + 14 * (hasSort ? 3 : 2)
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
        let limit = Self.sectionsLimit(maxHeight: maxHeight, fixed: fixed.total(hasSort: sort != nil), cap: maxSectionsHeight)
        let fades = Self.showsBottomFade(offset: scrollOffset, contentHeight: contentHeight, viewport: min(contentHeight, limit))
        VStack(alignment: .leading, spacing: 14) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fixed.header = $0 }
            ScrollView(.vertical) {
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
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGPoint.self) { CGPoint(x: $0.contentOffset.y, y: $0.contentSize.height) } action: { _, g in
                scrollOffset = g.x
                contentHeight = g.y
            }
            .scrollBounceBehavior(.basedOnSize)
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
            if let sort {
                sortRow(sort)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fixed.sort = $0 }
            }
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fixed.footer = $0 }
        }
        .padding(EdgeInsets(top: 14, leading: 15, bottom: 12, trailing: 15))
        .frame(width: Self.width)
        .lookPopupGlass(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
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

    // MARK: 类型（v0.8.1 FB2，画板 602）

    private var typeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("类型", comment: "筛选面板：类型分区的标题").textCase(.uppercase)
                .font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
            TypeSegments(selection: type, counts: typeCounts, onSelect: onType)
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
                // 英文全大写显示，和「拍摄信息」「排序」同一种写法（负责人 2026-12-07 定照设计稿统一英文）
                Text("星级").textCase(.uppercase)
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
                Spacer()
                ComparisonSegments(level: ratingValue, selected: filter.rating.effectiveComparison, onSelect: onComparison)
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
            NoColorTagChip(count: Formatting.count(noTagCount), selected: filter.tags.noColorTag,
                           enabled: noTagCount > 0 || filter.tags.noColorTag, action: onToggleNoColorTag)
                .padding(.bottom, tagFacets.isEmpty ? 0 : 4)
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
        HStack {
            // 分区小标题英文全大写显示（同上）
            title.textCase(.uppercase)
                .font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
            Spacer()
            value.font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text2)
        }
    }

    // MARK: 底部

    private var footerHint: Text {
        let store = KeymapStore.shared
        return Text(verbatim: Self.footerText(store.keymap, layout: store.layout))
    }

    /// 面板底部的说明（KC-170）：⌘F 跟着“打开 / 关闭筛选面板”的键变；它没有键时不写这一段
    static func footerText(_ keymap: Keymap, layout: KeyLayout) -> String {
        guard let key = keymap.primaryKey(for: .filterPanel) else {
            return String(localized: "数字键选星级 · Esc 关闭", comment: "筛选面板底部（KC-T53）")
        }
        return String(localized: "数字键选星级 · \(key.label(in: layout)) 开关 · Esc 关闭", comment: "筛选面板底部；%@ 是“打开 / 关闭筛选面板”现在的键")
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            HStack {
                let clearable = canClear ?? filter.isActive
                Button(action: onClear) { Text("清除筛选").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(clearable ? Theme.link : Theme.text3)
                    .disabled(!clearable)
                Spacer()
                footerHint.font(.system(size: 11)).foregroundStyle(Theme.text3)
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
    /// 数量是 0：变淡但仍可以点（拍摄信息的胶囊，FL-35）；选中的不变淡
    var dimmed = false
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
        .opacity(enabled && !(dimmed && !selected) ? 1 : 0.35)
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

/// 标签分区第一行的「没有颜色标签」（v0.8 SP-01、SP-06、SP-07，设计稿 528）：样子同标签胶囊，前面一个空心圆圈
struct NoColorTagChip: View {
    let count: String
    let selected: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                TagMark(color: nil, size: 10, ring: selected, style: .noColorTag(selected: selected))
                Text(verbatim: TagCriterion.noColorTagTitle).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                Text(verbatim: count).font(Theme.mono(10.5)).foregroundStyle(selected ? Color.white.opacity(0.8) : Theme.text3)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(selected ? Theme.accent : Color.white.opacity(0.09)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // 数量为 0 且没选中时变灰、不能点；已选中的变成 0 仍能点，用来取消（SP-06）
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .fixedSize()
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 星级比较方式的两段小开关（v0.8 第三轮细节稿：槽 #101113 39% 带内阴影，外圆角 9、内圆角 6，选中块滑过去）：
/// 「3 星及以上」|「仅 3 星」；没选星级时是置灰的通用说法；5 星只有一个标签
struct ComparisonSegments: View {
    let level: Int
    let selected: RatingCriterion.Comparison
    let onSelect: (RatingCriterion.Comparison) -> Void

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let outerRadius: CGFloat = Look.radiusSegment
    static let inset: CGFloat = Look.segmentInset

    var body: some View {
        if level >= 5 {
            Text("5 星", comment: "筛选面板：选了 5 星时只有一种意思")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, 10)
                .frame(height: 26)
        } else {
            HStack(spacing: 1) {
                ForEach(RatingCriterion.Comparison.allCases, id: \.self) { c in
                    ComparisonSegment(title: label(c), selected: c == selected && level > 0, highlight: highlight) { onSelect(c) }
                        .accessibilityAddTraits(c == selected ? .isSelected : [])
                }
            }
            .padding(Self.inset)
            .background {
                let shape = RoundedRectangle(cornerRadius: Self.outerRadius, style: .continuous)
                shape.fill(Look.segmentTrack)
                    .overlay(shape.stroke(Color.black.opacity(0.25), lineWidth: 1).blur(radius: 0.5).offset(y: 0.5).clipShape(shape))
            }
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

/// 筛选面板分段里的一段（polish.css `.quick`）：圆角 6，文字照分段的四种颜色，选中块是 segmentThumbFilter
private struct ComparisonSegment: View {
    let title: Text
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            title
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 20)
                .contentShape(RoundedRectangle(cornerRadius: Look.radiusSegmentItem, style: .continuous))
                .segmentThumb(selected: selected, id: "comparison", in: highlight) {
                    let shape = RoundedRectangle(cornerRadius: Look.radiusSegmentItem, style: .continuous)
                    shape.fill(Look.segmentThumbFilter)
                        .overlay(alignment: .top) {
                            shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                                .mask(alignment: .top) { Rectangle().frame(height: 1.5) }
                        }
                        .lookShadow([.drop(y: 1, blur: 2, .black.opacity(0.25))], in: shape)
                }
        }
        .buttonStyle(SegmentLabelStyle(selected: selected, hovering: hovering))
        .onHover { hovering = $0 }
    }
}

// MARK: - 底部「排序」一行（ST-12，设计稿 .fsort / .spop2）

extension FilterPanel {
    /// 左边小标题「排序」，右边写当前的方式和方向（箭头向上 = 升序 / 最早的在前）；点按钮弹出排序菜单，选一项面板不关（ST-13）
    func sortRow(_ sort: ItemSortOrder) -> some View {
        VStack(spacing: 10) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            HStack {
                Text("排序", comment: "筛选面板底部一行的名字（英文全大写显示）")
                    .textCase(.uppercase)
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
                Spacer()
                SortRowButton(sort: sort, onOpen: onSort)
            }
            .padding(.bottom, -4)
        }
    }
}

/// 「排序」一行右边的按钮（设计稿 .spop2）：菜单开着时底色加亮（.spop2.on）
private struct SortRowButton: View {
    let sort: ItemSortOrder
    let onOpen: () -> Void
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button {
            // 先画出加亮的样子再弹菜单；系统菜单弹出期间 onOpen 不返回
            open = true
            DispatchQueue.main.async {
                onOpen()
                open = false
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: sort.key.title).font(.system(size: 12, weight: .medium))
                Image(systemName: sort.ascending ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .semibold))
                    .padding(.leading, -2)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold)).opacity(0.7)
            }
            .foregroundStyle(.white)
            .padding(.leading, 10)
            .padding(.trailing, 7)
            .frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(open ? 0.24 : hovering ? 0.14 : 0.09)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(Text("排序", comment: "筛选面板底部一行的名字（英文全大写显示）"))
        .accessibilityValue(Text(verbatim: "\(sort.key.title), \(BrowserModel.directionTitle(sort))"))
    }
}

extension SortKey {
    /// 排序方式的名字（菜单、面板底部一行）
    var title: String {
        switch self {
        case .name: String(localized: "sort.key.name", defaultValue: "名称", comment: "排序方式")
        case .captureTime: String(localized: "sort.key.captureTime", defaultValue: "拍摄时间", comment: "排序方式（和信息面板的「拍摄时间 / Taken」分开）")
        case .modified: String(localized: "sort.key.modified", defaultValue: "修改时间", comment: "排序方式（和信息面板的「修改时间 / Modified」分开）")
        }
    }
}

/// 筛选面板最上面的类型三段（v0.8.1 FB2，画板 602）：全部、图片、视频，各带个数，一次选一个。
/// 个数为 0 的灰掉；“全部”一直能选（FB5）
struct TypeSegments: View {
    let selection: MediaFilter
    let counts: [MediaFilter: Int]
    let onSelect: (MediaFilter) -> Void

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(MediaFilter.allCases) { filter in
                Segment(filter: filter, count: counts[filter] ?? 0, selected: filter == selection, highlight: highlight) { onSelect(filter) }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.24)))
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
                    Text(filter.title).font(.system(size: 12, weight: .medium))
                    Text(verbatim: Formatting.count(count))
                        .font(Look.numbers(.system(size: 10.5, weight: .regular)))
                        .opacity(0.65)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 27)
                .contentShape(Rectangle())
                .segmentThumb(selected: selected, id: "type", in: highlight) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.2))
                        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                }
            }
            .buttonStyle(SegmentLabelStyle(selected: selected, hovering: hovering && enabled))
            .onHover { hovering = $0 }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .help(Text(verbatim: filter.help))
            .accessibilityLabel(filter.accessibilityLabel(count: count))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
