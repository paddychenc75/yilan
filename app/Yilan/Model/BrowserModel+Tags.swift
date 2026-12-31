import Foundation

/// 访达标签：读、缓存、外部变化时重读、显示用的数据（v0.6 TG1、TG4、TG11；只读，写标签还没做）
extension BrowserModel {
    // MARK: - 读

    func resetTags() {
        tagLoadTask?.cancel()
        tagOrder.reset()
        tags = [:]
        unreadableTags = []
        tagsLoaded = false
    }

    /// 打开文件夹后读标签（spec TG1-01、技术方案 3.2.5）：先当前文件，等首张图显示（最多 300 毫秒）后，
    /// 按离当前位置的远近在后台每 64 个一批读，读完一批交回主线程
    func loadTags() {
        tagLoadTask?.cancel()
        let all = allFiles
        let center = current.flatMap { all.firstIndex(of: $0) } ?? 0
        let reader = tagReader
        let missing = all.filter { tags[$0.url] == nil }
        guard !missing.isEmpty else { tagsLoaded = true; return }
        tagsLoaded = false
        tagLoadTask = Task {
            if let item = current, tags[item.url] == nil {
                let url = item.url, order = tagOrder.begin()
                let one = await Task.detached(priority: .userInitiated) { FinderTags.read(url) }.value
                guard !Task.isCancelled else { return }
                applyLoadedTags([(url, one)], from: order)
            }
            for _ in 0..<15 where displayed == nil && current != nil {
                try? await Task.sleep(for: .milliseconds(20))
            }
            // 颜色标签的名字表第一次用时要读访达的字符串表（约 4 MB）：在后台先准备好
            _ = await Task.detached(priority: .utility) { TagNaming.current.writeNames.count }.value
            let ordered = Self.nearestFirst(missing, in: all, center: center).map(\.url)
            var start = 0
            while start < ordered.count {
                guard !Task.isCancelled else { return }
                let chunk = Array(ordered[start..<min(start + 64, ordered.count)])
                start += chunk.count
                let order = tagOrder.begin()
                let results = await Task.detached(priority: .utility) { await reader(chunk) }.value
                guard !Task.isCancelled else { return }
                applyLoadedTags(results, from: order)
            }
            tagsLoaded = true
        }
    }

    /// 读到的结果写进界面。和内存里一样的不动（无关的扩展属性变化也会报事件，实验 T3）；读的期间改过的不覆盖。
    /// order：开始读时领的号
    func applyLoadedTags(_ results: [(URL, [FinderTag]?)], from order: Int) {
        var changed = tags
        var any = false
        for (url, read) in results where tagOrder.accepts(url, from: order) {
            let value = read ?? []
            if read == nil { unreadableTags.insert(url) } else { unreadableTags.remove(url) }
            if changed[url] != value {
                changed[url] = value
                any = true
            }
        }
        guard any else { return }
        tags = changed
        tagsDidChange()
    }

    /// 文件夹同步：这些文件的标签可能被别的程序改了，重读（spec TG1-13）
    func rereadTags(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let reader = tagReader
        let order = tagOrder.begin()
        Task {
            let results = await Task.detached(priority: .utility) { await reader(urls) }.value
            applyLoadedTags(results, from: order)
        }
    }

    /// 标签变了后更新筛选结果：和星级一样，当前文件、多选里选中的文件不再符合也先暂留（spec TG4-14）
    func tagsDidChange() {
        guard browseFilter.tags.isActive else { return }
        let cur = current
        if let cur, !matchesBrowseFilter(cur) { stickyURL = cur.url }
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

    // MARK: - 显示

    /// 这个文件的标签（还没读到时为空）
    func displayedTags(for item: MediaItem) -> [FinderTag] {
        displayTags(for: item) ?? []
    }

    /// 当前文件的标签（信息行、信息面板、「拷贝信息」）
    var currentTags: [FinderTag] { current.map(displayedTags(for:)) ?? [] }

    /// 缩略图上要画色点的标签表
    var thumbnailTags: [URL: [FinderTag]] { tags }

    /// 「拷贝信息」里的标签一行（spec TG1-11）；没有标签时 nil
    var copyInfoTagLine: String? {
        let list = infoItem.map(displayedTags(for:)) ?? []
        guard !list.isEmpty else { return nil }
        return String(localized: "标签：\(FinderTags.joinedNames(list))", comment: "拷贝信息里的标签行（TX-G30）；%@ 是标签名")
    }

    // MARK: - 筛选

    /// 标签条件的一项点了：选中 / 取消（spec TG4-07）
    func toggleTagFilter(_ facet: TagFacet) {
        var f = browseFilter
        if f.tags.selected.contains(facet.key) {
            f.tags.selected.remove(facet.key)
            f.tags.names[facet.key] = nil
        } else {
            f.tags.selected.insert(facet.key)
            f.tags.names[facet.key] = facet.name
        }
        setBrowseFilter(f)
    }

    /// 「没有颜色标签」点了：选中 / 取消（v0.8 SP-07）。没有快捷键（SP-17）
    func toggleNoColorTagFilter() {
        var f = browseFilter
        f.tags.noColorTag.toggle()
        setBrowseFilter(f)
    }
}
