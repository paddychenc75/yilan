import Foundation

/// 列表只在这里生成（v0.7 C2，技术方案第一部分 1.2、第四部分 3.5）：
/// allFiles（磁盘上全部文件）──FileGrouping──▶ 全部项 ──排序──▶ allItems ──类型 + 筛选──▶ items。
/// 文件夹内容变了（删除、撤销、移动、复制、导出、外部增删）一律调 `replaceFiles`；
/// 只是分组或排序变了（开关、验明、改排序）调 `rebuildList`。
///
/// 三个合成开关全关时 `grouping` 恒为空表，`allItems == allFiles`，列表和 0.6 完全一样。
extension BrowserModel {
    // MARK: - 合成开关

    /// 设置里「同名文件」一组的三个开关（默认都开，PR-36；见 AppSettings.pairingDefaultOn）
    var pairingSettings: PairingSettings { settings.pairing }

    // MARK: - 生成列表

    /// 文件夹内容变了：换上新的全部文件，重新生成列表，并显示 target
    /// （target 不在当前类型里时回到「全部」）。当前项没变时只改位置，不重新加载大图
    func replaceFiles(_ newFiles: [MediaItem], showing target: MediaItem?) {
        allFiles = newFiles
        // 拍摄信息增量更新的唯一挂点（B 的约定：同步、返回前删掉不在了、内容变了的文件的旧记录）。
        // 放在排版之前：排版里的补验拿到的要么是新内容的记录、要么没有记录，不会拿旧记录判（技术方案第四部分 3.5 第 4 步）
        captureFilesDidChange()
        layoutList(keeping: target)
    }

    /// 文件没变、只是分组或排序变了（开关、后台验明拆开、排序方式）：重新生成列表。
    /// target 为 nil 时保持当前项。keepGridAnchor：拆合引起的重排，图标视图保持眼前的格子不跳（PR-17）
    func rebuildList(keeping target: MediaItem? = nil, keepGridAnchor: Bool = false) {
        // 先补验，再排版（layoutList 里：重新合上的一对记录早就有了，当场判，验不过的不合）
        layoutList(keeping: target ?? current)
        gridKeepAnchor = keepGridAnchor ? itemsVersion : nil
    }

    /// 一览自己新建的文件进列表（另存副本、导出为 JPEG；以后还有存当前画面）。
    /// reveal：显示它；否则当前项不变。fresh 由调用方在后台扫好（主线程不读磁盘）
    func noteCreatedFile(_ fresh: MediaItem, reveal: Bool) {
        replaceFiles(filesInserting([fresh], removing: [fresh.url]), showing: reveal ? fresh : current)
    }

    /// 打开文件夹（apply）：换上扫描结果，只生成 allItems；当前项由 apply 照 0.6 的规则自己定。
    /// companions：同一趟扫到的相机附带文件名（.LRF / .LRV / .THM）
    func adoptScannedFiles(_ files: [MediaItem], companions: [String] = [], folderChanged: Bool = false) {
        companionNames = companions
        allFiles = files
        captureFilesDidChange()
        // 换目录时恢复共用排序及分组（VA5）。放在对账之后：记录全在 CaptureMemo 里时不用等读完
        if folderChanged { adoptFolderSort() }
        // 回到看过的文件夹：记录从 CaptureMemo 来，当场就能验（apply 随后生成 items）
        layoutVerifiedItems()
        showPairHintIfDue()   // 当场就验明了的：第一次遇到的提示（PR-263、PR-264）
    }

    /// 换文件夹：清掉上一个文件夹的验明结论和附带文件名
    func resetPairs() {
        stopLivePhoto()   // 换文件夹：实况停下（PR-65）
        endPeek()         // 换文件夹：临时看 RAW 结束（PR-232）
        pairHintShownInFolder = false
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

    /// 画廊视图里撤销批量删除、批量移动后（文件已经放回、列表已经更新）：显示放回的几项里在眼前列表中排在最前面的那一项。
    /// 排序不是名称、合成开着时它不一定是名称最前的那个（v0.7 删除后跳错一并修正）；先按名称定的那一个只用来让
    /// replaceFiles 照常处理类型和筛选（不在当前类型就回到「全部」、不符合筛选就暂留）
    func showFirstInList(of restored: [MediaItem]) {
        let shown = Set(restored.map { grouping.shownURL(forFile: $0.url) })
        if let index = items.firstIndex(where: { shown.contains($0.url) }), index != currentIndex { select(index) }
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
        layoutVerifiedItems()
        // 停在合成一项里藏起来的那个文件上：换成显示文件（PR-31、PR-45）；图标视图的选中、暂留同样换过去
        let target = target.map(shownItem(for:))
        carrySelectionToShownFiles()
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
        // 正在临时看 RAW，这一项却已经不是 RAW + JPEG 了（只删除了 RAW、RAW 在外面被删掉）：当场换回 JPEG 的画面。
        // 不换的话大图还是 RAW 的画面，信息行缺像素尺寸、缩放控件不见（macOS 15 复查第 3 条）
        if peekingOther, !canPeekOther { endPeekShowingJPEG() }
        // 画廊视图里移走、删掉了最后一张，文件夹里还有子文件夹：换成图标视图（GF-68）
        enforceGridIfOnlySubfolders()
    }

    /// 补验后再排：先按现有结论分组，对两边已有拍摄信息记录的候选当场判；判出结论就按它重新分组。
    /// 这样开关重新打开、第三个同名文件没了时，早就验不过的那一对不会先合上再拆开（技术方案第四部分 3.4）
    private func layoutVerifiedItems() {
        layoutAllItems()
        let verdicts = verifyCandidatesFromRecords()
        if !verdicts.rejected.isEmpty {
            layoutAllItems()
        } else if !verdicts.verified.isEmpty {
            grouping.markVerified(verdicts.verified)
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

    // MARK: - 排序

    /// 按列表现在实际的顺序（listSortOrder）排。visible 保持 allFiles 的名称顺序，按名称时不做字符串比较
    private func sortedForList(_ visible: [MediaItem]) -> [MediaItem] {
        let order = listSortOrder
        arrangedCapture = captureRecords
        let ranked = ItemSorter.sorted(visible, by: order, capture: captureRecords,
                                       ratings: order.key == .rating ? displayRatings : [:])
        groupToday = GroupRule.day(of: groupNow())
        return groupRule.arrange(ranked, capture: captureRecords)
    }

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
