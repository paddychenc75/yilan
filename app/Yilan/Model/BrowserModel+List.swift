import Foundation

/// 列表只在这里生成（v0.7 C2，技术方案第一部分 1.2、第四部分 3.5）：
/// allFiles（磁盘上全部文件）──FileGrouping──▶ 全部项 ──排序──▶ allItems ──类型 + 筛选──▶ items。
/// 文件夹内容变了（删除、撤销、移动、复制、导出、编辑、外部增删）一律调 `replaceFiles`；
/// 只是分组或排序变了（开关、验明、改排序）调 `rebuildList`。
///
/// 阶段 1：三个合成开关写死全关，`grouping` 恒为空表，`allItems == allFiles`，列表和 0.6 完全一样。
extension BrowserModel {
    // MARK: - 合成开关

    /// 设置里「同名文件」一组的三个开关。阶段 1（C2、C3）写死全关；C6 接到 AppSettings 上
    var pairingSettings: PairingSettings { .off }

    // MARK: - 生成列表

    /// 文件夹内容变了：换上新的全部文件，重新生成列表，并显示 target
    /// （target 不在当前类型里时回到「全部」）。当前项没变时只改位置，不重新加载大图
    func replaceFiles(_ newFiles: [MediaItem], showing target: MediaItem?) {
        allFiles = newFiles
        layoutList(keeping: target)
        // 拍摄信息增量更新的唯一挂点（B 的约定：同步、返回前删掉不在了、内容变了的文件的旧记录）
        captureFilesDidChange()
        // C4：在这里补验（verifyCandidatesFromRecords）：对还是候选、两边都有拍摄信息记录的一对判一次
    }

    /// 文件没变、只是分组或排序变了（开关、后台验明拆开、排序方式）：重新生成列表。
    /// target 为 nil 时保持当前项
    func rebuildList(keeping target: MediaItem? = nil) {
        // C4：先补验，再排版
        layoutList(keeping: target ?? current)
    }

    /// 一览自己新建的文件进列表（另存副本、导出为 JPEG；以后还有存当前画面）。
    /// reveal：显示它；否则当前项不变。fresh 由调用方在后台扫好（主线程不读磁盘）
    func noteCreatedFile(_ fresh: MediaItem, reveal: Bool) {
        replaceFiles(filesInserting([fresh], removing: [fresh.url]), showing: reveal ? fresh : current)
    }

    /// 打开文件夹（apply）：换上扫描结果，只生成 allItems；当前项由 apply 照 0.6 的规则自己定
    func adoptScannedFiles(_ files: [MediaItem]) {
        allFiles = files
        layoutAllItems()
        captureFilesDidChange()
    }

    /// 换文件夹：清掉上一个文件夹的验明结论和附带文件名
    func resetPairs() {
        pairVerified = []
        pairRejected = []
        companionNames = []
        grouping = .empty
    }

    /// 这个文件所在的那一项（显示文件）；不在任何分组里的就是它自己
    func shownItem(for item: MediaItem) -> MediaItem {
        grouping.group(forFile: item.url)?.shown ?? item
    }

    /// allFiles 去掉 removing 里的地址，再把 added 按名称插进去：保持自然顺序，不整体重排
    func filesInserting(_ added: [MediaItem], removing: Set<URL> = []) -> [MediaItem] {
        let kept = removing.isEmpty ? allFiles : allFiles.filter { !removing.contains($0.url) }
        return Self.insertingByName(added, into: kept)
    }

    /// 按名称排在最前面的一个（放回、移回的几个文件里显示哪一个）
    static func firstByName(_ items: [MediaItem]) -> MediaItem? {
        items.min { FolderScanner.naturalLess($0.name, $1.name) }
    }

    /// 把 added 逐个二分插进按名称排好的 sorted：同名的排在已有的后面，结果和把两者拼起来再稳定排序一样
    nonisolated static func insertingByName(_ added: [MediaItem], into sorted: [MediaItem]) -> [MediaItem] {
        var result = sorted
        for item in added {
            var low = 0, high = result.count
            while low < high {
                let mid = (low + high) / 2
                if FolderScanner.naturalLess(item.name, result[mid].name) { high = mid } else { low = mid + 1 }
            }
            result.insert(item, at: low)
        }
        return result
    }

    /// 重算分组和 allItems，然后按 0.6 的规则生成 items、定当前项
    private func layoutList(keeping target: MediaItem?) {
        let previous = current
        layoutAllItems()
        // 停在合成一项里藏起来的那个文件上：换成显示文件（PR-31、PR-45）。图标视图选中的换法在 C4 做
        let target = target.map(shownItem(for:))
        recount()
        if let target, !filter.includes(target) { filter = .all }
        if counts[filter] == 0 { filter = .all }
        // 筛选中放回来的文件不符合条件：暂留显示（spec F-09）
        if let target, browseFilter.isActive, !matchesBrowseFilter(target) { stickyURL = target.url }
        items = resultList()
        let index = target.flatMap { t in items.firstIndex(of: t) }
        if let index, items[index] == previous {
            currentIndex = index   // 同一个文件，只是位置变了：不重新加载
        } else {
            select(index)
        }
    }

    /// 重算分组，allItems = 去掉藏起来的文件后排好序
    private func layoutAllItems() {
        let next = FileGrouping.make(files: allFiles, companionNames: companionNames, settings: pairingSettings,
                                     verified: pairVerified, rejected: pairRejected)
        if next != grouping { grouping = next }
        allItems = sortedForList(grouping.visible(allFiles))
        factsRevision &+= 1   // 筛选事实表跟着作废（B1）
    }

    // MARK: - 排序（B2 合并前的占位）

    /// 按列表现在实际的顺序排。B2 / B8（`Model/SortOrder.swift`、`BrowserModel+Sort.swift`）合并时换成
    /// `ItemSorter.sorted(visible, by: listSortOrder, capture: captureRecords)`；在那之前只有「名称升序」一种，
    /// 而 allFiles 本来就按名称排好、visible 保持原顺序，所以原样返回（主线程不做字符串排序）
    private func sortedForList(_ visible: [MediaItem]) -> [MediaItem] { visible }

    // MARK: - 拍摄信息（B4 合并前的占位）

    /// B4 提供（`BrowserModel+Capture.swift`）：把 allFiles 和拍摄信息索引对账。同步，返回前不排版、不改 allFiles。
    /// B4 合并时把这个空实现搬走换成真的
    func captureFilesDidChange() {}

    // MARK: - 按项显示的星级、标签、锁定

    /// 列表里每一项显示的星级：RAW + JPEG 取两个文件里较高的（PR-148），实况照片只看照片（PR-305）
    var displayRatings: [URL: Int] {
        grouping.isEmpty ? ratings : ListDisplay.ratings(ratings, grouping: grouping)
    }

    /// 列表里每一项显示的标签：两个文件的合集，显示文件的在前（PR-154、PR-155）
    var displayTags: [URL: [FinderTag]] {
        grouping.isEmpty ? tags : ListDisplay.tags(tags, grouping: grouping)
    }

    /// 受保护的项：任何一个文件锁定就算（PR-206）
    var displayProtected: Set<URL> {
        grouping.isEmpty ? protectedURLs : ListDisplay.protected(protectedURLs, grouping: grouping)
    }

    /// 一项显示的星级（只查这一项，不合并整张表）
    func displayRating(for item: MediaItem) -> Int? {
        grouping.group(for: item).map { ListDisplay.rating(of: $0, in: ratings) } ?? ratings[item.url]
    }

    /// 一项显示的标签（只查这一项）
    func displayTags(for item: MediaItem) -> [FinderTag]? {
        grouping.group(for: item).map { ListDisplay.tags(of: $0, in: tags) } ?? tags[item.url]
    }

    /// 这一项的文件合计大小（PR-55）
    func entryBytes(_ item: MediaItem) -> Int64 {
        grouping.files(of: item).reduce(0) { $0 + $1.fileSize }
    }
}

/// 按文件记的星级、标签、锁定合并成按项显示的值（纯函数）。三张按文件的表本身不变，隐藏的文件也在里面，
/// 所以关掉开关的那一刻不用读任何东西，各自显示各自的（PR-44）
enum ListDisplay {
    /// 一项的星级：RAW + JPEG 取较高的；实况照片只看照片。没有键 = 还没读到，两个都没读到时仍是 nil
    static func rating(of group: ItemGroup, in ratings: [URL: Int]) -> Int? {
        guard group.kind == .rawPlusJPEG else { return ratings[group.shown.url] }
        return [ratings[group.shown.url], ratings[group.other.url]].compactMap { $0 }.max()
    }

    /// 一项的标签：显示文件的在前，另一个独有的接在后面，按 TagKey 去重
    static func tags(of group: ItemGroup, in tags: [URL: [FinderTag]]) -> [FinderTag]? {
        guard let extra = tags[group.other.url], !extra.isEmpty else { return tags[group.shown.url] }
        var merged = tags[group.shown.url] ?? []
        var seen = Set(merged.map(\.key))
        for tag in extra where seen.insert(tag.key).inserted { merged.append(tag) }
        return merged
    }

    static func ratings(_ ratings: [URL: Int], grouping: FileGrouping) -> [URL: Int] {
        var result = ratings
        grouping.forEachGroup { result[$0.shown.url] = rating(of: $0, in: ratings) }
        return result
    }

    static func tags(_ tags: [URL: [FinderTag]], grouping: FileGrouping) -> [URL: [FinderTag]] {
        var result = tags
        grouping.forEachGroup { result[$0.shown.url] = Self.tags(of: $0, in: tags) }
        return result
    }

    static func protected(_ protected: Set<URL>, grouping: FileGrouping) -> Set<URL> {
        var result = protected
        grouping.forEachGroup { if protected.contains($0.other.url) { result.insert($0.shown.url) } }
        return result
    }
}
