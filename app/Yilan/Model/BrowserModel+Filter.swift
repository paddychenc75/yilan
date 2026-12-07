import SwiftUI

/// 筛选：结果列表、面板、改条件后的选中、暂留（spec 第 6 节）
extension BrowserModel {
    // MARK: - 事实表和缓存（技术方案第三部分 3.2.2）

    /// 当前版本的事实表：factsRevision 没变就用缓存。先读 factsRevision，界面据此知道要跟着它重画
    func factsTable() -> FactsTable {
        let revision = factsRevision
        if let cache = factsCache, cache.revision == revision { return cache.table }
        let table = makeFactsTable()
        factsCache = (revision, table)
        return table
    }

    /// 只在这里建表：按项显示的星级、标签、锁定（C 的 display*）
    func makeFactsTable() -> FactsTable {
        // 合成的一项（C6）：种类、RAW + JPEG 另一个文件的格式（PR-91、PR-92）。没有分组时两张表都是空的，和 0.6 一样
        var pairs: [URL: GroupKind] = [:], otherFormats: [URL: FormatGroup] = [:]
        grouping.forEachGroup { group in
            let facts = Self.pairFacts(group)
            pairs[group.shown.url] = facts.pair
            if facts.formats.count > 1 { otherFormats[group.shown.url] = facts.formats[1] }
        }
        return FactsTable.make(items: allItems, ratings: displayRatings, tags: displayTags, protected: displayProtected,
                               capture: captureRecords, pairs: pairs, otherFormats: otherFormats)
    }

    /// 当前类型、当前条件下的数量（面板 + 类型切换上的数字，一趟算出），按版本号、类型、条件缓存。
    /// 每个类型用它自己的 effective（暂时不起作用的值不算，FL-121）
    private func currentFacets() -> FilterFacets {
        let table = factsTable()
        let revision = factsRevision
        if let cache = facetsCache, cache.revision == revision, cache.type == filter, cache.filter == chosenFilter { return cache.value }
        let value = FilterFacets.compute(table: table, type: filter, chosen: chosenFilter)
        facetsCache = (revision, filter, chosenFilter, value)
        return value
    }

    /// 生效的筛选条件：用户选的（chosenFilter）去掉在当前类型下暂时不起作用的值（技术方案第三部分 3.2.3，FL-121）。
    /// 结果、数量、按钮摘要、面板里的选中都看它；清除、恢复、「清除筛选」能不能点看原样的 chosenFilter
    var browseFilter: BrowseFilter {
        guard chosenFilter.isActive, filter != .all else { return chosenFilter }
        return chosenFilter.effective(for: filter, in: factsTable())
    }

    /// 有条件可清（含暂时不起作用的，FL-126）
    var hasChosenFilter: Bool { chosenFilter.isActive }

    /// 顶部按钮的摘要和条件列表（按生效的那一份，FL-124）
    var filterSummary: FilterSummary { FilterSummary.make(browseFilter, table: factsTable(), pairPart: Self.pairSummaryPart) }

    /// 摘要、条件列表里「实况」「RAW + JPEG」两个胶囊的写法（PR-107）：「实况」在前；两个都选时用「、」连起来
    nonisolated static func pairSummaryPart(_ f: BrowseFilter) -> String? {
        let titles = [GroupKind.livePhoto, .rawPlusJPEG].filter(f.format.pairKinds.contains).map(PairFilterChips.title)
        return titles.isEmpty ? nil : titles.joined(separator: String(localized: "、"))
    }

    /// 这个文件符合筛选条件（不看类型；暂时不起作用的值按当前类型去掉）。在表里就用表里的那一行，不在（刚扫到、还没进列表）就现查这一项
    func matchesBrowseFilter(_ item: MediaItem) -> Bool {
        let table = factsTable()
        let f = browseFilter
        if let row = table.row(of: item) { return f.compiled(in: table).failMask(table.facts[row], tagKeys: table.tagKeys[row]) == 0 }
        let protected = grouping.files(of: item).contains { protectedURLs.contains($0.url) }
        return f.matches(FactsTable.makeFacts(item, rating: displayRating(for: item), tags: displayTags(for: item),
                                              protected: protected, capture: captureRecords[item.url]))
    }

    /// 结果列表 = 类型 ∧ 筛选，再把暂留的文件按原来的位置放回去
    func resultList() -> [MediaItem] {
        let effective = browseFilter
        guard effective.isActive else { return filter.apply(allItems) }
        let table = factsTable()
        let f = effective.compiled(in: table)
        var result: [MediaItem] = []
        for (row, facts) in table.facts.enumerated() where filter.includes(facts.item) {
            let item = facts.item
            if item.url == stickyURL || stickyBatch.contains(item.url) || f.failMask(facts, tagKeys: table.tagKeys[row]) == 0 {
                result.append(item)
            }
        }
        return result
    }

    /// 类型切换上的数字：没有筛选时就是文件夹里的数量，有筛选时是结果里的数量（spec R6-03）
    var filteredCounts: [MediaFilter: Int] {
        chosenFilter.isActive ? currentFacets().typeCounts : counts
    }

    /// 面板里的各项数量
    var filterFacets: FilterFacets { currentFacets() }

    /// 结果为空：显示“没有符合条件的文件”卡片（spec F-05）
    var showsEmptyFilterResult: Bool {
        hasOpenedFolder && !allItems.isEmpty && items.isEmpty && chosenFilter.isActive
    }

    // MARK: - 改条件

    /// 改筛选条件：立即生效（spec R5-08）。当前文件还在就不动，不在就按 F-03 选
    /// newFilter 是在生效的那一份（browseFilter）上改出来的：暂时不起作用的值自动并回去，切回原类型后两边选的都在（FL-125）
    func setBrowseFilter(_ newFilter: BrowseFilter) {
        setChosenFilter(newFilter.addingDormant(of: chosenFilter, effective: browseFilter))
    }

    /// 直接换掉用户选的条件（清除、恢复用：不并回暂时不起作用的值，FL-126）
    func setChosenFilter(_ newFilter: BrowseFilter) {
        guard newFilter != chosenFilter else { return }
        // 结果为 0 时没有当前文件：按变空之前在看的那张来选（spec F1-03）
        let previous = current ?? emptyResultAnchor.flatMap { anchor in allItems.first { $0.url == anchor.url } }
        chosenFilter = newFilter
        stickyURL = nil
        items = resultList()
        if items.isEmpty, let previous { emptyResultAnchor = previous }
        let index = FilterSelection.indexAfterFilterChange(keeping: previous, in: allItems, newList: items)
        // 当前文件还在、大图也还是它：原地不动。结果为 0 后恢复到记下的那张时大图已经清空，要重新加载
        if let index, items[index] == previous, displayedItem == previous, currentIndex != nil {
            currentIndex = index
        } else {
            select(index)
        }
    }

    func setRatingCriterion(_ mode: RatingCriterion.Mode) {
        // 类型是「视频」时不能有星级条件（视频暂不支持评星）：面板置灰，数字键也不起作用
        guard filter != .videos || mode == .any else { return }
        var f = browseFilter
        f.rating.mode = mode
        setBrowseFilter(f)
    }

    /// 筛选面板开着时的数字键：1–5 选星级，再按同一个数字在「及以上」和「仅」之间切换，0 = 不限
    func filterDigit(_ value: Int) {
        guard value > 0 else { setRatingCriterion(.any); return }
        if browseFilter.rating.mode == .stars(value) {
            guard value < 5 else { return }
            setRatingComparison(browseFilter.rating.comparison == .atLeast ? .exactly : .atLeast)
        } else {
            setRatingCriterion(.stars(value))
        }
    }

    /// 「及以上」/「仅」：保留选中的 N，立即生效
    func setRatingComparison(_ comparison: RatingCriterion.Comparison) {
        var f = browseFilter
        f.rating.comparison = comparison
        setBrowseFilter(f)
    }

    func toggleFormat(_ group: FormatGroup) {
        var f = browseFilter
        if f.format.selected.contains(group) { f.format.selected.remove(group) } else { f.format.selected.insert(group) }
        setBrowseFilter(f)
    }

    /// 格式分区第三行的「实况」「RAW + JPEG」胶囊（v0.7 PR-101、PR-102）
    func togglePairKind(_ kind: GroupKind) {
        var f = browseFilter
        if f.format.pairKinds.contains(kind) { f.format.pairKinds.remove(kind) } else { f.format.pairKinds.insert(kind) }
        setBrowseFilter(f)
    }

    /// 拍摄信息分区里点一个值（FL-36：立即生效、面板不关）
    func toggleCaptureValue(_ value: CaptureValue) {
        var f = browseFilter
        switch value {
        case .day(let d): f.captureDay.days.formSymmetricDifference([d])
        case .dayNone: f.captureDay.none.toggle()
        case .camera(let name): Self.toggle(name, in: &f.camera)
        case .cameraNone: f.camera.none.toggle()
        case .lens(let name): Self.toggle(name, in: &f.lens)
        case .lensNone: f.lens.none.toggle()
        case .band(let b): f.focal.bands.formSymmetricDifference([b])
        case .bandNone: f.focal.none.toggle()
        case .orientation(let o): f.orientation.selected.formSymmetricDifference([o])
        }
        setBrowseFilter(f)
    }

    /// 月份前的勾（FL-60）：没全选 → 选中这个月的每一天；全选 → 全部取消
    func toggleCaptureMonth(_ days: [Int32]) {
        guard !days.isEmpty else { return }
        var f = browseFilter
        if days.allSatisfy(f.captureDay.days.contains) {
            f.captureDay.days.subtract(days)
        } else {
            f.captureDay.days.formUnion(days)
        }
        setBrowseFilter(f)
    }

    private static func toggle(_ name: String, in criterion: inout NameCriterion) {
        let key = CaptureName.key(name)
        if criterion.names.contains(key) {
            criterion.names.remove(key)
            criterion.display[key] = nil
        } else {
            criterion.names.insert(key)
            criterion.display[key] = name
        }
    }

    /// 拍摄信息读回来一批（技术方案第三部分 3.2.5，FL-19、FL-20）：有拍摄信息条件在生效时重算结果；
    /// 当前文件还在就原地不动，不在了按 0.6「当前文件不在结果里」的规则跳；暂留的（stickyURL，FL-117）照样留着
    func captureResultsDidChange() {
        guard chosenFilter.hasCaptureCriteria else { return }
        let newItems = resultList()
        guard newItems != items else { return }
        let previous = current
        items = newItems
        if items.isEmpty, let previous { emptyResultAnchor = previous }
        let index = FilterSelection.indexAfterFilterChange(keeping: previous, in: allItems, newList: items)
        if let index, items[index] == previous, displayedItem == previous, currentIndex != nil {
            currentIndex = index
        } else {
            select(index)
        }
    }

    /// 一览自己保存旋转、替换原图成功的那一刻（技术方案第三部分 3.2.5，FL-117）：筛选生效时先把它设成暂留。
    /// 新的拍摄信息要等重读回来才知道符不符合，不符合也和打星后一样留在原位，切走才从结果里消失
    func holdAfterOwnRewrite(_ url: URL) {
        guard chosenFilter.isActive, current?.url == url else { return }
        stickyURL = url
    }

    /// 清除筛选：星级、标签、格式一起清掉，类型切换不动（spec R5-11、TG4-13）
    func clearBrowseFilter() {
        setChosenFilter(BrowseFilter())
    }

    /// 小叉、菜单（以后加 ⌥⌘F）、面板底部、空结果卡片上的「清除筛选」都走这里（FL-85）：连暂时不起作用的一起清掉（FL-126、FL-80），
    /// 类型切换和排序不动；记下清除前的那一组，出「已清除筛选 · 恢复」4 秒。不进撤销记录（FL-87）
    func clearFilterWithToast() {
        guard canClearFilter else { return }
        clearedFilter = chosenFilter
        setChosenFilter(BrowseFilter())
        showToast(symbol: "", text: String(localized: "已清除筛选", comment: "清除筛选后的提示条"),
                  detail: String(localized: "恢复", comment: "清除筛选后提示条里可以点的链接"), action: .restoreFilter, duration: 4)
    }

    /// 提示条上的「恢复」（FL-86、FL-88）：不管这期间又选了什么，换回清除前的那一组
    func restoreClearedFilter() {
        hideToast()
        guard let saved = clearedFilter else { return }
        clearedFilter = nil
        setChosenFilter(saved)
    }

    /// 「清除筛选」能不能用：看原样的，含暂时不起作用的（FL-126）；编辑中不能（FL-82）
    var canClearFilter: Bool { chosenFilter.isActive && !isEditing }

    /// 换文件夹：筛选清空、面板关闭；「恢复」作废，提示条收起（FL-89、FL-90）
    func resetBrowseFilter() {
        if clearedFilter != nil {
            clearedFilter = nil
            if toast?.action == .restoreFilter { hideToast() }
        }
        chosenFilter = BrowseFilter()
        stickyURL = nil
        filterPanelOpen = false
        emptyResultAnchor = nil
    }

    // MARK: - 面板

    func toggleFilterPanel() {
        guard hasOpenedFolder, !allItems.isEmpty || filterPanelOpen else { return }
        withAnimation(.easeOut(duration: 0.15)) { filterPanelOpen.toggle() }
    }

    func closeFilterPanel() {
        guard filterPanelOpen else { return }
        withAnimation(.easeOut(duration: 0.12)) { filterPanelOpen = false }
    }

    // MARK: - 星级变了

    /// 星级变化后更新结果：当前文件不再符合就暂留（spec F-01），其他文件按新星级进出结果
    func ratingsDidChange() {
        guard browseFilter.rating.isActive else { return }
        let cur = current
        if let cur, !matchesBrowseFilter(cur) { stickyURL = cur.url }
        // 图标视图多选时：选中的文件不再符合条件也暂留在原位（spec X7-05）
        if isMultiSelection {
            for item in items where grid.selection.contains(item.url) && !matchesBrowseFilter(item) { stickyBatch.insert(item.url) }
        }
        let newItems = resultList()
        guard newItems != items else { return }
        items = newItems
        if let cur, let i = items.firstIndex(of: cur) {
            currentIndex = i
        } else if cur == nil {
            select(items.isEmpty ? nil : 0)
        }
    }
}
