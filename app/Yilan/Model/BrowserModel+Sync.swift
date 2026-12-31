import SwiftUI

/// 文件夹变化同步（设计稿 08 · 文件夹变化同步）
extension BrowserModel {
    func startWatching(_ folder: URL) {
        stopWatching()
        // 跑单元测试时一览是宿主程序：测试自己会直接调用 applySync
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        // 真实路径（realpath）要碰盘：在这个卷的读盘队上算好再建监视，主线程不碰（v0.8 技术方案 A5）
        watchTask = Task {
            let real = await DiskQueues.shared.run(for: folder) { FolderWatcher.realPath(of: folder) }
            guard !Task.isCancelled, let real else { return }
            watcher = FolderWatcher(realPath: real) { [weak self] events in
                guard let self else { return }
                if events.contentChanged { self.folderDidChange() }
                if !events.attributePaths.isEmpty {
                    self.folderAttributesDidChange(realPaths: events.attributePaths, checkDates: !events.contentChanged)
                }
            }
        }
    }

    func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
        watcher?.stop()
        watcher = nil
        syncTask?.cancel()
        syncTask = nil
        syncPending = false
    }

    /// 文件夹有变化：等 0.3 秒（期间又有变化就再等），合并成一次重新扫描
    func folderDidChange() {
        syncTask?.cancel()
        syncPending = true
        syncTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            guard let folder = folderURL else { syncPending = false; return }
            let serial = localChangeSerial
            let scanned = await Self.scanForSync(folder)
            guard !Task.isCancelled else { return }
            guard folder == folderURL, let scanned else { syncPending = false; return }
            // 扫描期间一览自己删除、恢复了文件或写了星级：结果可能已经过时，重新扫一次。
            // 正在导出 JPEG 时也等它做完（spec C6-09：新文件由导出自己放进列表）
            if serial != localChangeSerial || trashBusy || pendingRatingWrites > 0 || exportingURL != nil {
                folderDidChange()
                return
            }
            syncPending = false
            applySync(scanned.items, sidecars: scanned.sidecars, companions: scanned.companions,
                      subfolders: scanned.subfolders, hasOtherFiles: scanned.hasOtherFiles)
        }
    }

    typealias SyncScan = (items: [MediaItem], sidecars: SidecarIndex, companions: [String],
                          subfolders: [Subfolder], hasOtherFiles: Bool)

    /// 同步用的一次扫描（后台）：文件、小文件索引、相机附带文件名、子文件夹（v0.8 FT32：同一趟列目录，不另外读）
    /// 在这个卷自己的读盘队上做（v0.8.1 BF14）：网络盘断线时只卡它自己
    nonisolated static func scanForSync(_ folder: URL, priority: DiskQueues.Priority = .utility) async -> SyncScan? {
        await DiskQueues.shared.run(for: folder, priority: priority) { () -> SyncScan? in
            guard let found = try? FolderScanner.scanFolder(folder) else { return nil }
            return (found.items, SidecarIndex.scan(folder: folder, media: found.items), found.companions, found.subfolders, found.hasOtherFiles)
        }
    }

    /// 有还没做完的文件夹变化（0.3 秒的合并还没到，或者正在扫）：不等了，现在就扫一遍并同步（C7，planUnits 的第 0 步）。
    /// 堵的是「别的程序刚换掉了一对里的一个文件，用户就按了删除」的窗口：变了内容的文件 PairKey 跟着变，回到候选，会被重新验
    func syncPendingChanges() async {
        guard syncPending, let folder = folderURL else { return }
        syncTask?.cancel()
        syncTask = nil
        // 和常规同步一样的保护（C7–C12 审查附带一条）：扫描期间一览自己动了文件、星级还在写、正在导出，扫到的可能是
        // 自己写到一半的样子，会被误当成别的程序改的。等这些做完重扫，最多试几次；还是不稳就不套用，交给常规同步再扫。
        // 不看 trashBusy：调 planUnits 的删除、移动自己在计划时就占着它（那时还没动任何文件，真动文件时 localChangeSerial 会变）
        for attempt in 0..<3 {
            if attempt > 0 {
                for _ in 0..<50 where ownWorkInFlight { try? await Task.sleep(for: .milliseconds(20)) }
            }
            let serial = localChangeSerial
            let scanned = await Self.scanForSync(folder, priority: .user)
            guard folder == folderURL, let scanned else {
                syncPending = false
                return
            }
            if serial == localChangeSerial, !ownWorkInFlight {
                syncPending = false
                applySync(scanned.items, sidecars: scanned.sidecars, companions: scanned.companions,
                          subfolders: scanned.subfolders, hasOtherFiles: scanned.hasOtherFiles)
                return
            }
        }
        folderDidChange()
    }

    /// 一览自己正在写文件（星级排着队、正在导出 JPEG）：这时扫到的文件夹不能当成别的程序改的
    private var ownWorkInFlight: Bool {
        inFlightRatingWrites.values.contains { $0 > 0 } || exportingURL != nil
    }

    /// FolderEvents 已按真实父目录过滤。按这一层的文件名匹配，避免 /private/tmp 与 /tmp
    /// 等别名导致漏读，也避免在主线程为每个文件解析一次真实路径。
    func folderAttributesDidChange(realPaths: Set<String>, checkDates: Bool = true) {
        let wanted = Set(realPaths.map { ($0 as NSString).lastPathComponent.lowercased() })
        let files = allFiles.filter { wanted.contains($0.name.lowercased()) }
        let urls = files.map(\.url)
        rereadTags(urls)
        // 锁定变化报的是 InodeMetaMod（实验 T3）：也重读锁定状态
        rereadProtection(urls)
        // 仅属性事件也可能改变日期。先核对命中的这一层条目，标签和锁定不引发全量重扫。
        guard checkDates, let folder = folderURL else { return }
        let folders = subfolders.filter { wanted.contains($0.name.lowercased()) }
        guard !files.isEmpty || !folders.isEmpty else { return }
        Task { [weak self] in
            let changed = await DiskQueues.shared.run(for: folder, priority: .utility) {
                FolderScanner.datesChanged(files: files, folders: folders)
            }
            // 复用同步的合并、换目录及本机写入保护，不将异步读取的旧快照直接覆盖到列表。
            if changed, let self, self.folderURL == folder { self.folderDidChange() }
        }
    }

    /// 用新的扫描结果更新列表（测试里直接调用）。
    /// 当前文件还在就不动；被改名时继续显示它；被删除或移走时显示相邻的一个
    /// companions：同一趟扫到的相机附带文件名（nil：不变）；subfolders：同一趟扫到的子文件夹（nil：不变，v0.8 FT32）
    func applySync(_ scannedItems: [MediaItem], sidecars newSidecars: SidecarIndex? = nil, companions: [String]? = nil,
                   subfolders newSubfolders: [Subfolder]? = nil, hasOtherFiles: Bool? = nil) {
        if let hasOtherFiles { self.hasOtherFiles = hasOtherFiles }
        if let companions { companionNames = companions }
        // 子文件夹先跟上（GF-100 至 GF-102）：照片没变时下面会提前返回
        if let newSubfolders { syncSubfolders(newSubfolders) }
        // 一览自己写星级改了的文件（大小变了，或只是换了文件编号）：当作没变，沿用原来的条目（技术方案 3.4、4.5）
        let oldByPath = Dictionary(allFiles.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        let scanned = scannedItems.map { item -> MediaItem in
            guard let old = oldByPath[item.url.path],
                  old.fileSize != item.fileSize || old.modificationDate != item.modificationDate || old.fileID != item.fileID,
                  ownWrites.owns(item)
            else { return item }
            return old
        }
        // 小文件的变化：一览自己写的跳过，其他软件改的要重读主人的星级（spec R4-06）
        var reread: [MediaItem] = []
        if let newSidecars {
            for name in newSidecars.changedNames(comparedTo: sidecars) {
                let entry = newSidecars.entries[name]
                let own = entry.map { ownWrites.consume(path: $0.url.path, size: $0.size, modificationDate: $0.modificationDate) }
                    ?? ownWrites.consumeRemoval(path: sidecars.entries[name]?.url.path ?? "")
                if !own { reread += newSidecars.owners(ofSidecarNamed: name, in: scanned) }
            }
            sidecars = newSidecars
        }
        let diff = FolderDiff(old: allFiles, new: scanned, written: ownWrites.fileID(of:))
        // 内容被其他程序改了的文件、新出现的文件：重读星级
        reread += diff.modified + diff.added + diff.renamed.values
        rereadRatings(Array(Set(reread)))
        // 标签：新出现、改名、内容变了的文件重读；不见了的忘掉
        rereadTags(Array(Set((diff.modified + diff.added + diff.renamed.values).map(\.url))))
        rereadProtection(Array(Set((diff.modified + diff.added + diff.renamed.values).map(\.url))))
        for gone in diff.removed + diff.renamed.keys { tags[gone.url] = nil }
        let goneURLs = Set((diff.removed + diff.renamed.keys).map(\.url))
        if !goneURLs.isDisjoint(with: protectedURLs) { protectedURLs.subtract(goneURLs) }
        guard !diff.isEmpty else { return }
        if !diff.dateChanges.isEmpty { forgetMetadata(for: diff.dateChanges) }
        forgetCaches(for: diff.changedURLs)

        var target = current
        var replacement: (item: MediaItem, isNext: Bool)?
        var currentGone = false
        if let cur = current {
            if let same = scanned.first(where: { $0.url == cur.url }) {
                target = same                      // 还在（内容变了时会原地重新加载）
            } else if let renamed = diff.renamed[cur] {
                target = renamed                   // 改名：视为同一个文件，不提示
            } else if let survivor = pairSurvivor(of: cur, in: scanned) {
                target = survivor                  // 合成的一项只少了显示的那个文件：停在剩下的那个上，不提示（PR-28）
            } else {
                currentGone = true
                replacement = SyncSelection.replacement(for: cur, oldList: items, newList: scanned.filter { filter.includes($0) && matchesBrowseFilter($0) })
                target = replacement?.item
            }
        }
        // 改名的文件如果在选中里，改名后仍然选中（spec V8-04）
        if viewMode == .grid { gridPendingRenames = Dictionary(uniqueKeysWithValues: diff.renamed.map { ($0.key.url, $0.value.url) }) }
        let renames = Dictionary(diff.renamed.map { ($0.key.url, $0.value.url) }, uniquingKeysWith: { a, _ in a })
        carryPicks(renames)
        // 放映中整批改名：队列、这一轮放过的跟着换，接着放，不当成全没了
        if !renames.isEmpty { slideshow?.rename(renames) }
        // 改名的文件拍摄信息不重读：记录先搬到新地址，replaceFiles 末尾的对账就认得它（B4，FL-23）
        moveCaptureRecords(Dictionary(diff.renamed.map { ($0.key.url, $0.value.url) }, uniquingKeysWith: { a, _ in a }))
        replaceFiles(scanned, showing: target)

        if currentGone {
            let detail: String? = switch replacement?.isNext {
            case true?: String(localized: "已显示下一个")
            case false?: String(localized: "已显示上一个")
            case nil: nil
            }
            showToast(symbol: "info.circle", text: String(localized: "当前文件已被删除或移走"), detail: detail, duration: 4)
        } else if !diff.added.isEmpty {
            showToast(symbol: "folder", text: String(localized: "新增 \(diff.added.count) 个文件"), duration: 3)
        }
        markFresh(diff.added.map(\.url))
    }

    /// 新文件的缩略图高亮 2 秒，然后淡回普通样式
    func markFresh(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        freshURLs.formUnion(urls)
        freshTask?.cancel()
        freshTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { freshURLs = [] }
        }
    }
}
