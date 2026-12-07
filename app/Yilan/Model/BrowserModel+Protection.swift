import Foundation

/// 保护标记（v0.6 LK1、LK2、LK6；PRD 第 6 节「保护标记缩小范围」：能读出来、能筛选）。
/// 「受保护」= 文件已锁定。一览只读这个状态，不解除、不设置；对受保护文件的写操作干净地拒绝并说明原因
extension BrowserModel {
    /// 这个文件受保护
    func isProtected(_ item: MediaItem) -> Bool { protectedURLs.contains(item.url) }

    func resetProtection() {
        protectionLoadTask?.cancel()
        protectedURLs = []
    }

    /// 打开文件夹后在后台读锁定状态（每 256 个一批，一次 lstat；不挡缩略图，LK1-01）
    func loadProtection() {
        protectionLoadTask?.cancel()
        let urls = allFiles.map(\.url)
        guard !urls.isEmpty else { return }
        protectionLoadTask = Task {
            var start = 0
            while start < urls.count {
                guard !Task.isCancelled else { return }
                let chunk = Array(urls[start..<min(start + 256, urls.count)])
                start += chunk.count
                let locked = await Task.detached(priority: .utility) { FileLock.lockedAmong(chunk) }.value
                guard !Task.isCancelled else { return }
                applyProtection(checked: chunk, locked: locked)
            }
        }
    }

    /// 重读这些文件的锁定状态（访达里勾了或去了「已锁定」，LK1-06）
    func rereadProtection(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            let locked = await Task.detached(priority: .utility) { FileLock.lockedAmong(urls) }.value
            applyProtection(checked: urls, locked: locked)
        }
    }

    /// 读到的结果写进界面；和内存里一样时不动
    func applyProtection(checked: [URL], locked: Set<URL>) {
        var updated = protectedURLs
        for url in checked { if locked.contains(url) { updated.insert(url) } else { updated.remove(url) } }
        guard updated != protectedURLs else { return }
        protectedURLs = updated
        // 编辑期间锁定状态变了：「替换原图…」灰掉与否跟着变（LK4-07）
        if let s = edit { s.originalProtected = updated.contains(s.item.url) }
        protectionDidChange()
    }

    /// 锁定状态变了后更新筛选结果：同星级、标签的暂留规则
    func protectionDidChange() {
        guard browseFilter.protection.isActive else { return }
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

    /// 筛选「已保护」点一下：只看受保护的 / 取消（LK2-01）
    func toggleProtectionFilter() {
        var f = browseFilter
        f.protection.onlyProtected.toggle()
        setBrowseFilter(f)
    }

    /// 当前文件受保护（信息行、信息面板、「拷贝信息」）
    var currentIsProtected: Bool { current.map(isProtected) == true }

    /// 「拷贝信息」里的保护一行（LK1-05）
    var copyInfoProtectionLine: String? {
        // 合成的一项写明哪个文件锁定（PR-208）
        if let text = currentProtectionText {
            return String(localized: "\(Self.protectionTitle)：\(text)", comment: "拷贝信息里的保护行：合成的一项；第一个 %@ 是「保护」，第二个是「已保护（DSC_0815.ARW 已锁定）」")
        }
        return currentIsProtected ? String(localized: "保护：已保护（文件已锁定）", comment: "拷贝信息里的保护行（TX-L13）") : nil
    }

    // MARK: - 提示文字（一览里没有取消保护的入口，都指向访达）

    /// 「保护」（信息面板行名、筛选分区标题，TX-L01）。和菜单项「保护」（Protect）中文同形、英文不同，所以单独一个键
    nonisolated static var protectionTitle: String {
        String(localized: "protection.title", defaultValue: "保护", comment: "信息面板行名、筛选分区标题（TX-L01）")
    }

    /// 单张删除受保护的照片 / 视频：不删，说明原因
    static var protectedPhotoNotDeleted: String {
        String(localized: "这张照片受保护，没有删除。先在访达的“显示简介”里取消“已锁定”", comment: "删除受保护的照片时的提示")
    }
    static var protectedVideoNotDeleted: String {
        String(localized: "这个视频受保护，没有删除。先在访达的“显示简介”里取消“已锁定”", comment: "删除受保护的视频时的提示")
    }

    /// 保存旋转、替换原图的悬停提示和小字（TX-L05）
    static var protectedEditHint: String {
        String(localized: "这张照片受保护，先在访达的“显示简介”里取消“已锁定”", comment: "保存旋转、替换原图置灰时的说明（TX-L05）")
    }
}
