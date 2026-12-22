import Foundation

/// 拍摄信息索引的驱动（v0.7 B4，技术方案第一部分 2.2、第三部分 3.1.3 至 3.1.6）：
/// 打开文件夹后在后台把 allFiles 里每个文件（合成后藏起来的也读）的拍摄信息读进 captureRecords，只放内存；
/// 文件变了只在 replaceFiles 末尾的 captureFilesDidChange() 一处对账。这一步界面上不显示任何新东西
extension BrowserModel {
    /// 第一遍读取的进度
    struct CaptureProgress: Equatable, Sendable {
        var done: Int
        var total: Int
    }

    // MARK: - 入口

    /// 换文件夹（apply 里和 resetRatings 并排）：取消正在进行的读取，清表（FL-08）
    func resetCapture() {
        captureLoadTask?.cancel()
        captureLoadTask = nil
        captureGeneration &+= 1
        captureStarted = false
        captureComplete = false
        captureProgress = nil
        captureDiskGone = false
        captureUnread = []
        captureRecords = [:]
        captureStamps = [:]
        capturePending = [:]
        factsRevision &+= 1
    }

    /// 打开文件夹后开始读（apply 里 loadProtection 之后）。已经在读就不另起：新加进来的由正在跑的那一轮接着读
    func loadCapture() {
        guard !Perf.captureDisabled else { return }
        captureStarted = true
        guard captureLoadTask == nil else { return }
        // 全部在 CaptureMemo 里（回到看过的文件夹）：不用读，马上算读完
        guard !capturePending.isEmpty else {
            if !captureComplete { finishFirstCapturePass() }
            return
        }
        startCaptureReading()
    }

    // MARK: - 增量（C 的 replaceFiles 末尾、adoptScannedFiles 里调）

    /// 把 allFiles 和索引对账（技术方案第三部分 3.1.4）。同步：返回前不在了的、内容变了（大小或修改时间不同）的文件的旧记录
    /// 已经删掉；变了的、新来的先查 CaptureMemo，没有就排进读取（读取在这之后才开始）。不排版、不改 allFiles
    func captureFilesDidChange() {
        var present: [URL: CaptureStamp] = [:]
        present.reserveCapacity(allFiles.count)
        var changed = false
        for item in allFiles {
            let stamp = CaptureStamp(item)
            present[item.url] = stamp
            guard captureStamps[item.url] != stamp else { continue }
            if captureStamps.removeValue(forKey: item.url) != nil {
                captureRecords[item.url] = nil   // 先删旧记录，不留旧值（FL-21）
                changed = true
            }
            guard capturePending[item.url] != stamp else { continue }
            if let known = captureMemo.lookup(item) {
                captureRecords[item.url] = known
                captureStamps[item.url] = stamp
                capturePending[item.url] = nil
                changed = true
            } else {
                capturePending[item.url] = stamp
            }
        }
        // 文件夹里没有了的：删记录（FL-22）、不再读
        if captureStamps.count > present.count || !captureStamps.keys.allSatisfy({ present[$0] != nil }) {
            for url in captureStamps.keys where present[url] == nil {
                captureStamps[url] = nil
                captureRecords[url] = nil
                changed = true
            }
        }
        for url in capturePending.keys where present[url] == nil { capturePending[url] = nil }
        if changed { factsRevision &+= 1 }
        // 第一遍读完以后新来、改写的：马上排一轮（在这之后异步开始）
        if captureStarted, captureLoadTask == nil, !capturePending.isEmpty, !Perf.captureDisabled { startCaptureReading() }
    }

    /// 改名不重读（FL-23）：applySync 在 replaceFiles 之前把记录和版本搬到新地址，随后的对账发现已经有了
    func moveCaptureRecords(_ renames: [URL: URL]) {
        guard !renames.isEmpty else { return }
        var moved = false
        for (old, new) in renames {
            if let record = captureRecords.removeValue(forKey: old) {
                captureRecords[new] = record
                moved = true
            }
            if let stamp = captureStamps.removeValue(forKey: old) { captureStamps[new] = stamp }
            if let stamp = capturePending.removeValue(forKey: old) { capturePending[new] = stamp }
        }
        if moved { factsRevision &+= 1 }
    }

    private func noteUnreadCapture(_ items: [MediaItem]) {
        guard !items.isEmpty else { return }
        captureMemo.forget(items)
        captureUnread.formUnion(items.map(\.url))
    }

    /// 上次超时、盘断开没读到的再读一次（v0.8.1 BF13）：重新打开这个文件夹、刷新时
    func retryUnreadCapture() {
        captureDiskGone = false
        guard !captureUnread.isEmpty else { return }
        for url in captureUnread { captureStamps[url] = nil }
        captureUnread = []
        captureFilesDidChange()
    }

    // MARK: - 读取

    /// 内置盘 4 路（核数一半、最多 4），内嵌预览那一批 2 路；外接盘、存储卡、网络盘 2 路、内嵌预览 1 路，
    /// 并且等星级、标签读完再开始（技术方案第三部分 3.1.5）
    nonisolated static func captureLanes(internalVolume: Bool) -> (lanes: Int, fallback: Int) {
        internalVolume ? (CaptureScheduler.internalLanes, min(2, CaptureScheduler.internalLanes)) : (2, 1)
    }

    /// 文件夹在内置盘上（不是本机的盘、读不出来的都按外接算）。会碰磁盘，不在主线程调
    nonisolated static func volumeIsInternal(_ folder: URL) -> Bool {
        guard let values = try? folder.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsLocalKey]) else { return false }
        return values.volumeIsInternal == true && values.volumeIsLocal != false
    }

    private func startCaptureReading() {
        guard let folder = folderURL else { return }
        let generation = captureGeneration
        let scheduler = captureScheduler
        captureLoadTask = Task(priority: .utility) {
            let firstPass = !captureComplete
            if firstPass {
                // 和读星级一样，先等首张图出来（最多 300 毫秒），免得和首张图的解码抢磁盘
                for _ in 0..<15 where displayed == nil && current != nil {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            let internalVolume = await Task.detached(priority: .utility) { Self.volumeIsInternal(folder) }.value
            if !internalVolume {
                // 慢盘：不和读星级、标签同时抢同一块盘
                while !(ratingsLoaded && tagsLoaded), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            }
            let (lanes, fallbackLanes) = Self.captureLanes(internalVolume: internalVolume)
            var round = 0
            while !Task.isCancelled, generation == captureGeneration, !capturePending.isEmpty {
                let isFirst = !captureComplete
                let wanted = capturePending
                let center = current.flatMap { cur in allFiles.firstIndex { $0.url == cur.url } } ?? 0
                let items = Self.nearestFirst(allFiles.filter { wanted[$0.url] == CaptureStamp($0) }, in: allFiles, center: center)
                guard !items.isEmpty else { break }
                if captureDiskGone {
                    // 这次打开期间盘断开过：新来的也不再读，按无记录（重新打开文件夹才重读）
                    applyCapture(items.map { ($0, CaptureRecord()) }, generation: generation)
                    noteUnreadCapture(items)
                    continue
                }
                let started = ContinuousClock.now
                var progressTask: Task<Void, Never>?
                if isFirst, round == 0 {
                    captureCounter = CaptureProgress(done: 0, total: items.count)
                    // 0.3 秒内读完的不显示进度（FL-07、ST-24），不看文件数
                    progressTask = Task {
                        try? await Task.sleep(for: CaptureScheduler.progressDelay)
                        guard !Task.isCancelled, generation == captureGeneration, !captureComplete else { return }
                        captureProgress = captureCounter
                        sortCaptureProgressDidAppear()
                    }
                }
                // 第一遍攒够 200 个或 0.25 秒回一次；读完以后的增量文件少，读一个回一个
                let outcome = await scheduler.run(items, lanes: lanes, fallbackLanes: fallbackLanes,
                                                  flushEvery: isFirst ? CaptureScheduler.batchSize : 1,
                                                  flushInterval: isFirst ? CaptureScheduler.batchInterval : .zero) { batch in
                    await self.applyCapture(batch, generation: generation)
                }
                progressTask?.cancel()
                captureMemo.forget(outcome.unread)   // 被取消、换了文件夹也不留着空记录
                guard !outcome.cancelled, !Task.isCancelled, generation == captureGeneration else { return }
                if outcome.diskGone { captureDiskGone = true }
                noteUnreadCapture(outcome.unread)
                if isFirst {
                    Perf.captureDone(files: items.count, elapsed: ContinuousClock.now - started)
                    finishFirstCapturePass()
                }
                round += 1
            }
            guard generation == captureGeneration, !Task.isCancelled else { return }
            if !captureComplete { finishFirstCapturePass() }
            captureLoadTask = nil
        }
    }

    /// 读出来的一批回到主线程（技术方案第三部分 3.1.3）：写表和版本、写 CaptureMemo → factsRevision 加 1 → 进度。
    /// 读的期间文件又变了（版本对不上）的丢掉，等新版本那一轮
    func applyCapture(_ batch: [(MediaItem, CaptureRecord)], generation: Int) {
        guard generation == captureGeneration else { return }
        var accepted = 0
        var acceptedURLs: [URL] = []
        for (item, record) in batch {
            captureMemo.store(record, for: item)
            let stamp = CaptureStamp(item)
            guard capturePending[item.url] == stamp else { continue }
            capturePending[item.url] = nil
            captureRecords[item.url] = record
            captureStamps[item.url] = stamp
            accepted += 1
            acceptedURLs.append(item.url)
        }
        guard accepted > 0 else { return }
        factsRevision &+= 1
        if !captureComplete {
            captureCounter.done += accepted
            if captureProgress != nil { captureProgress = captureCounter }
        }
        // 同名文件的后台验明（C4）：这一批里有验不过的就拆开，一批最多重排一次
        pairsDidLoad(urls: acceptedURLs)
        // 读完之后的增量：按拍摄时间排着时挪到正确位置（ST-26）。第一遍读取期间每一批都不重排
        sortCaptureBatchDidArrive()
        captureResultsDidChange()
    }

    /// 第一遍读完：进度收起；等着按拍摄时间排的一次排好（ST-21、ST-24）
    private func finishFirstCapturePass() {
        captureComplete = true
        captureProgress = nil
        sortCaptureDidComplete()
    }
}
