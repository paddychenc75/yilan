import AppKit
import SwiftUI

/// 五星胶囊的一次闪现（按 0–5 或点星时）
struct RatingFlash: Equatable {
    /// 刚评的星级（0 = 清除），第 value 颗放大发光
    let value: Int
    let serial: Int
    /// 批量评星时胶囊右边写的张数（spec X7-02）
    var count: Int? = nil
}

/// 顶部提示卡片（设计稿 1.4）：一次只显示一个，后来的排队
enum HintCard: Equatable {
    /// 从 v0.2 升级后第一次启动：快捷键变化（spec K-10）
    case shortcutsChanged
    /// 第一次为图片创建 .xmp（spec S-17），带小文件名、是不是 RAW
    case sidecarCreated(String, isRaw: Bool)
    /// 第一次为视频创建「完整文件名.xmp」（v0.7 VR-10），带小文件名；和照片的分开记、各出一次
    case videoSidecarCreated(String)
    /// 第一次显示相机预览图（spec C1-13）
    case cameraPreview
    /// 从低于 0.5 的版本升级后第一次启动：新变化（spec T5-01）
    case whatsNew
}

/// 评星：打星、写盘、读取、撤销、提示（spec 第 1–5、7 节）
extension BrowserModel {
    // MARK: - 状态

    /// 当前文件的星级（还没读出来时 nil）。v0.7 起视频也有（VR-01）
    var currentRating: Int? { current.flatMap { displayRating(for: $0) } }

    /// 当前文件能评星：图片和视频都能（v0.7 VR1）
    var currentIsRatable: Bool { current.map(RatingFileIO.isRatable) ?? false }

    /// 当前文件能不能评星：显示错误卡片时不能（spec R1-09），位置不可写时不能（spec R1-10）
    var canRateCurrent: Bool { currentIsRatable && failure == nil && folderWritable }

    /// 信息面板“保存位置”：内嵌写“文件内部”，小文件写文件名（spec R3-07）
    func ratingLocationDescription(for item: MediaItem) -> String {
        if let url = ratingInfo[item.url]?.sidecarURL, ratingInfo[item.url]?.sidecar != nil { return url.lastPathComponent }
        let usesSidecar = RatingFileIO.kind(for: item) == .sidecarOnly || settings.ratingStorage == .sidecar
        if usesSidecar { return sidecars.writeURL(for: item).lastPathComponent }
        return String(localized: "文件内部", comment: "信息面板：星级写在文件自己的信息区里")
    }

    // MARK: - 打星

    /// 给当前文件打星（键盘 1–5 / 0、点五星、菜单）
    /// invertAdvance：按住 ⇧ 加评星键（v0.8 KC10）：这一次和“评星后自动跳到下一张”的设置反过来（KC-172、KC-173）
    func rateCurrent(_ value: Int, fromKeyboard: Bool, invertAdvance: Bool = false) {
        guard let current else { return }
        rateItem(current, value: value, fromKeyboard: fromKeyboard, invertAdvance: invertAdvance)
    }

    /// 临时信息卡不移动网格焦点，也不触发「评星后自动下一张」。
    func rateInfoItem(_ item: MediaItem, value: Int, fromKeyboard: Bool = false) {
        guard infoVisible, infoItem == item, !batchRunning, !batchModalOpen else { return }
        rateItem(item, value: value, fromKeyboard: fromKeyboard, invertAdvance: false, allowAdvance: false)
    }

    private func rateItem(_ item: MediaItem, value: Int, fromKeyboard: Bool, invertAdvance: Bool, allowAdvance: Bool = true) {
        // 视频和照片走同一条路（v0.7 VR-02）：星级写进视频旁边的「完整文件名.xmp」，不碰视频文件
        guard RatingFileIO.isRatable(item), pendingDelete == nil else { return }
        dismissHint(.shortcutsChanged)
        guard failure == nil else {
            showRatingProblem(String(localized: "无法评星：文件无法读取"))
            return
        }
        guard folderWritable else {
            reportWriteFailure(.notWritable)
            return
        }
        // 另一个文件的星级还没读到：当场读，免得旧值按 0 算（C7–C12 审查第 3 条）
        loadRatingsNow(ratedFiles(of: item))
        // 旧值按这一项显示的星级（RAW + JPEG 取较高的，PR-148）
        let old = displayRating(for: item) ?? 0
        // 只有按键才闪现；鼠标点信息行里的星不闪（spec R3a）
        if fromKeyboard { flash(value) }
        // 两个文件星级不一样时，新值等于显示值也要写（把较低的那个写成一样，PR-150）。
        // 前面还有没排上的打星：眼前的星级不是最后的，照样排上（0.9.1 B2）
        if value != old || pairFilesDiffer(from: value, item) || ratingPlansHere > 0 {
            setRating(value, for: item, old: old, recordUndo: true)
            if value == 0 {
                showToast(symbol: "star", text: String(localized: "已清除星级"), solid: true, duration: 1.5)
            }
        }
        // 打星后自动下一张（spec R8-02）：只限键盘，相同数字也跳。先写再跳，写入针对跳之前那一项。
        // 按住 ⇧ 时反过来（KC-172、KC-173）；幻灯片进行中按 ⇧ 只评星，下一张由幻灯片自己换（KC-183）
        let advance = settings.autoAdvanceAfterRating != invertAdvance && !(invertAdvance && slideshow != nil)
        if fromKeyboard, allowAdvance, advance, canGoNext {
            next()
            // 自动跳（0.3 R8-02）闪的是新那一张自己的星级；按住 ⇧ 跳的闪刚评的星级（KC-176，画板 511）
            flash(invertAdvance ? value : nil)
        }
    }

    /// RAW + JPEG 的一项里有文件的星级不是 value（实况照片只看照片，PR-305）
    private func pairFilesDiffer(from value: Int, _ item: MediaItem) -> Bool {
        ratedFiles(of: item).count > 1 && ratedFiles(of: item).contains { (ratings[$0.url] ?? 0) != value }
    }

    /// 给这一项打星会写哪些文件（不管验没验明，只用来判断「要不要写」）：RAW + JPEG 两个，实况照片只有照片（PR-147）
    func ratedFiles(of item: MediaItem) -> [MediaItem] {
        guard let group = grouping.group(for: item), group.kind == .rawPlusJPEG else { return [item] }
        return [group.shown, group.other]
    }

    /// 改一项的星级：界面立即变化，写盘在后台（spec R1-02、S-05）。item 是列表里的项（显示文件）。
    /// 经 planUnits 展开成文件（v0.7 C10，技术方案第四部分 3.12）：RAW + JPEG 两个文件各排一个写入，实况照片只写照片；
    /// 还没验明的一对界面先变，验明放在写盘之前（PR-309）。refresh 为 false 时由调用方最后统一刷新结果列表。
    /// 前面还有没排上写入的打星：也去排队，后按的后写（0.9.1 B2）
    func setRating(_ value: Int, for item: MediaItem, old: Int, recordUndo: Bool, refresh: Bool = true) {
        if recordUndo { loadRatingsNow(ratedFiles(of: item)) }
        if ratingPlansHere == 0, let plan = planRatingIfReady(for: [item]) {
            let files = plan.units.first?.files.map(\.item) ?? [item]
            writeItemRating(value, shown: item, files: files, recordUndo: recordUndo, refresh: refresh)
            return
        }
        queueRating(value, item: item, recordUndo: recordUndo, refresh: refresh)
    }

    /// 已经知道这一项要写哪几个文件：一个文件照 0.6；两个文件一个编号，结果回来后汇总（PR-152、PR-153）
    /// op：已经进了撤销记录的那一条的编号（还没验明时先进的记录）；nil 时按 recordUndo 新记一条。
    /// olds：各文件原来的星级（nil = 界面上现在的）
    private func writeItemRating(_ value: Int, shown item: MediaItem, files: [MediaItem], recordUndo: Bool, refresh: Bool,
                                 op existing: Int? = nil, olds: [URL: Int]? = nil) {
        func old(_ file: MediaItem) -> Int { (olds ?? ratings)[file.url] ?? 0 }
        guard files.count > 1 else {
            let file = files.first ?? item
            if recordUndo {
                if let existing {
                    // 先记下的那一条只留显示的这个文件
                    undoHistory.updateRating(op: existing) { $0.others = []; return true }
                } else {
                    undoHistory.push(.rating(RatingChange(item: file, old: old(file), new: value)))
                }
                unconfirmedRatingEntries[file.url, default: 0] += 1
            }
            writeRating(value, file: file)
            if refresh { ratingsDidChange() }
            return
        }
        let op: Int
        if let existing {
            op = existing
        } else {
            serial += 1
            op = serial
            if recordUndo {
                // 撤销时各回各的（PR-151）：显示文件和另一个文件各自原来的星级
                let olds = files.map { FileRating(item: $0, old: old($0)) }
                undoHistory.push(.rating(RatingChange(item: olds[0].item, old: olds[0].old, new: value,
                                                      others: Array(olds.dropFirst()), op: op)))
            }
        }
        pairRatingOps[op] = PairRatingOp(shown: item, value: value, files: files, recorded: recordUndo)
        for file in files { writeRating(value, file: file, pairOp: op) }
        if refresh { ratingsDidChange() }
    }

    /// 排队打星：界面先显示新的星级，轮到它、验完再排写入（PR-309；前面有别的打星没排上时也走这里，0.9.1 B2）。
    /// 验不过：拆成两项，只写显示的那个，另一个的显示撤回成它磁盘上的星级，出警告条（带撤销）。
    /// 验明之前另一个文件一个字节都不写（防线 D1）
    private func queueRating(_ value: Int, item: MediaItem, recordUndo: Bool, refresh: Bool) {
        let group = grouping.group(forFile: item.url)
        // 实况照片只写照片，界面上也只改照片（PR-147）
        let other = group?.kind == .rawPlusJPEG ? group.map { $0.shown.url == item.url ? $0.other : $0.shown } : nil
        let before = (shown: ratings[item.url], other: other.flatMap { ratings[$0.url] })
        // 前面还有别的打星：原来是几星要等轮到时才知道，那时再记撤销，先后也才对
        let behind = ratingPlansHere > 0
        serial += 1
        let op = serial
        if recordUndo, !behind {
            let others = other.map { [FileRating(item: $0, old: before.other ?? 0)] } ?? []
            undoHistory.push(.rating(RatingChange(item: item, old: before.shown ?? 0, new: value, others: others, op: op)))
        }
        for file in [item, other].compactMap({ $0 }) {
            ratings[file.url] = value
            ratingsShownAhead[file.url, default: 0] += 1
        }
        if refresh { ratingsDidChange() }
        enqueueRatingPlan(value, items: [(item, group)]) { [self] in
            // 核对和补读期间不看界面上的值（已经先变了），看真正会写在文件里的
            let plan = await planUnits(for: [item], action: .rate)
            return plan.cancelled ? nil : plan
        } apply: { [self] plan in
            // 界面不再抢先；revert 的改回真实的星级（后面还排着同一个文件的，留着后面那次的）
            @MainActor func settle(_ file: MediaItem, revertTo fallback: Int?, revert: Bool) {
                // 先取真实的星级再放开：放开以后界面上抢先显示的值也会被当真
                let known = knownRating(file.url) ?? (behind ? nil : fallback)
                ratingsShownAhead[file.url] = max(0, (ratingsShownAhead[file.url] ?? 1) - 1)
                guard revert, ratingsShownAhead[file.url] == 0 else { return }
                ratings[file.url] = known
                if known == nil { rereadRatings([file]) }
            }
            guard let plan else {
                // 按了 Esc：什么都不写，界面回到原样，不进撤销记录
                settle(item, revertTo: before.shown, revert: true)
                if let other { settle(other, revertTo: before.other, revert: true) }
                if recordUndo, !behind { undoHistory.updateRating(op: op) { _ in false } }
                ratingsDidChange()
                return
            }
            let split = plan.splitNow.contains { $0.url == item.url }
            let files = split ? [item] : plan.units.first { $0.shown.url == item.url }?.files.map(\.item) ?? [item]
            var olds: [URL: Int]?
            if behind { olds = Dictionary(uniqueKeysWithValues: files.compactMap { f in knownRating(f.url).map { (f.url, $0) } }) }
            settle(item, revertTo: nil, revert: false)
            if let other { settle(other, revertTo: before.other, revert: !files.contains { $0.url == other.url }) }
            // 轮到时已经是这个星级了：不用写，也不记撤销
            if let olds, files.allSatisfy({ olds[$0.url] == value }) {
                for file in files where ratingsShownAhead[file.url] == 0 { ratings[file.url] = value }
                ratingsDidChange()
                return
            }
            let record = recordUndo && (olds.map { o in files.allSatisfy { o[$0.url] != nil } } ?? true)
            writeItemRating(value, shown: item, files: files, recordUndo: record, refresh: true,
                            op: record && !behind ? op : nil, olds: olds)
            guard split else { return }
            // 核对期间又做了别的：最近一步已经不是这次评星，不给撤销按钮
            var canUndoThis = false
            if record, case .rating(let last)? = undoHistory.last {
                canUndoThis = behind ? last.item.url == item.url : last.op == op
            }
            showToast(symbol: "exclamationmark.triangle", text: OpSummary.splitRated(name: item.name),
                      detail: canUndoThis ? String(localized: "撤销") : nil,
                      action: canUndoThis ? .undo : nil, tone: .warning, solid: true, duration: 4)
        }
    }

    /// 眼前这个文件夹还有几次打星没排上写入
    var ratingPlansHere: Int { ratingPlansByFolder[ratingFolderHere] ?? 0 }

    /// 眼前这个文件夹里有没有正在写的星级。别的文件夹卡住时，这里照常自动刷新
    var ratingsWritingHere: Bool {
        // 看文件在不在眼前的列表里，不比路径：上级文件夹是符号链接时，打开的地址和文件的地址对不上（0.9.1 B2 第三次审核）
        guard inFlightRatingWrites.contains(where: { $0.value > 0 }) else { return false }
        return allFiles.contains { (inFlightRatingWrites[$0.url] ?? 0) > 0 }
    }

    /// 眼前这个文件夹用哪条打星的队：看列表里文件的地址，列出来的都是真实路径，从符号链接、末尾带不带“/”打开都是同一条。
    /// 只看文字、不读盘，盘卡死也不耽误（0.9.1 B2）
    private var ratingFolderHere: String {
        if let file = allFiles.first { return (file.url.path as NSString).deletingLastPathComponent }
        return folderURL?.standardizedFileURL.path ?? "/"
    }

    /// 打星的队（0.9.1 B2）：没法当场排写入的都在这里，一次做一个，按按键的先后。每个文件夹一条，一个盘卡住不连累别的。
    /// 前一次排上写入（或者离开后补写完排队）才轮到后一次；计数到那时才减，移动、删除、推出、退出都看它。
    /// plan：出计划，nil = 按了 Esc；apply：排上写入，中间不能有等待。
    /// 期间离开过这个文件夹（哪怕又回来）：界面和旧星级都是新读的，不能照原计划做，按离开时的文件写完
    func enqueueRatingPlan(_ value: Int, items: [(MediaItem, ItemGroup?)], plan: @escaping @MainActor () async -> OpPlan?,
                           apply: @escaping @MainActor (OpPlan?) -> Void) {
        pendingRatingWrites += 1
        ratingPlansPending += 1
        let visit = ratingVisit
        let index = sidecars
        let cancels = ratingPlanCancels[visit]
        let folder = ratingFolderHere
        let files = items.flatMap { item, group in group.map { [$0.shown.url, $0.other.url] } ?? [item.url] }
        ratingPlansByFolder[folder, default: 0] += 1
        for url in files { queuedRatingFiles[url, default: 0] += 1 }
        let previous = ratingPlanChains[folder]
        ratingPlanChains[folder] = Task {
            await previous?.value
            var made: OpPlan?
            if visit == ratingVisit, ratingPlanCancels[visit] == cancels {
                made = await plan()
                // 旧星级没读到的先读：不知道原来是几星，撤销会改错
                if let made, visit == ratingVisit { await loadRatingsInBackground(made.units.flatMap { $0.files.map(\.item) }) }
            }
            let cancelled = ratingPlanCancels[visit] != cancels
            if visit == ratingVisit {
                apply(cancelled ? nil : made)
            } else if !cancelled {
                await finishRatingInLeftFolder(value, items: items, sidecars: index)
            }
            pendingRatingWrites = max(0, pendingRatingWrites - 1)
            func less(_ n: Int?) -> Int? { (n ?? 0) > 1 ? n! - 1 : nil }
            for url in files { queuedRatingFiles[url] = less(queuedRatingFiles[url]) }
            ratingPlansByFolder[folder] = less(ratingPlansByFolder[folder])
            if ratingPlansByFolder[folder] == nil { ratingPlanChains[folder] = nil }
            ratingPlansPending = max(0, ratingPlansPending - 1)
        }
    }

    /// 打星还没排上写入就离开了那个文件夹（C7–C12 审查第 2 条）：按那个文件夹写完——0.6 里这一次会照常写完。
    /// 当场再验一次：是一对两个都写，否则只写显示的那个（防线 D1）。已经是这个星级的不写。
    /// 不记撤销；写不上的最后说一句有几项
    private func finishRatingInLeftFolder(_ value: Int, items: [(MediaItem, ItemGroup?)], sidecars left: SidecarIndex) async {
        let reader: PairVerifier.Reader = pairCheckReader ?? { await CaptureReader.read($0) }
        let pairs = items.compactMap(\.1).filter { $0.kind == .rawPlusJPEG }
        let verified = await withTaskGroup(of: PairKey?.self, returning: Set<PairKey>.self) { lanes in
            var queue = pairs[...], good = Set<PairKey>()
            func addNext() {
                guard let group = queue.popFirst() else { return }
                lanes.addTask { await PairVerifier.verifyNow(group, reader: reader) == true ? group.key : nil }
            }
            for _ in 0..<Self.pairCheckLanes { addNext() }
            for await key in lanes {
                if let key { good.insert(key) }
                addNext()
            }
            return good
        }
        var files: [MediaItem] = [], shown: [URL: URL] = [:]
        for (item, group) in items {
            var mine = [item]
            if let group, verified.contains(group.key) { mine.append(group.shown.url == item.url ? group.other : group.shown) }
            for file in mine { shown[file.url] = item.url }
            files += mine
        }
        // 又回到了这个文件夹：用现在的小文件清单
        func index(_ file: MediaItem) -> SidecarIndex { ratingWriterOwns(file) ? sidecars : left }
        let now = files.first.map(index) ?? left, reading = files
        let onDisk = Dictionary(await Task.detached(priority: .userInitiated) { Self.readChunk(reading, sidecars: now) }.value,
                                uniquingKeysWith: { a, _ in a })
        // 前一次打星还在写的，磁盘上的值不算数，照写
        files.removeAll { (inFlightRatingWrites[$0.url] ?? 0) == 0 && onDisk[$0.url]?.value == value }
        guard !files.isEmpty else { return }
        serial += 1
        let id = serial
        ratingBatches[id] = RatingBatchProgress(pending: files.count, shown: shown)
        for file in files { writeRating(value, file: file, batch: id, display: false, sidecars: index(file)) }
    }

    /// 这个文件真正是几星：正在写的算写好以后的；界面抢先显示的不算。还没读到时 nil
    func knownRating(_ url: URL) -> Int? {
        if (inFlightRatingWrites[url] ?? 0) > 0, let value = writingRatings[url] { return value }
        if (ratingsShownAhead[url] ?? 0) == 0, let value = ratings[url] { return value }
        return persistedRatings[url]
    }

    /// 写一个文件的星级（排进后台队列）。撤销、批量评星直接按文件调它。
    /// display 为 false：不改界面上的星级（文件已经不在眼前这个文件夹）；index：那个文件夹的小文件索引（nil = 眼前这个）
    func writeRating(_ value: Int, file: MediaItem, batch: Int? = nil, pairOp: Int? = nil, display: Bool = true,
                     sidecars index: SidecarIndex? = nil) {
        if display, (ratingsShownAhead[file.url] ?? 0) == 0 { ratings[file.url] = value }
        pendingRatingWrites += 1
        inFlightRatingWrites[file.url, default: 0] += 1
        writingRatings[file.url] = value
        let job = RatingWriter.Job(item: file, value: value, mode: settings.ratingStorage, sidecars: index ?? sidecars)
        let writer = ratingWriter
        Task {
            await writer.enqueue(job) { [weak self] outcome in
                await MainActor.run { self?.writeFinished(outcome, for: file, value: value, batch: batch, pairOp: pairOp) }
            }
        }
    }

    func writeFinished(_ outcome: RatingWriter.Outcome, for item: MediaItem, value: Int, batch: Int? = nil, pairOp: Int? = nil) {
        pendingRatingWrites = max(0, pendingRatingWrites - 1)
        inFlightRatingWrites[item.url] = max(0, (inFlightRatingWrites[item.url] ?? 1) - 1)
        let last = inFlightRatingWrites[item.url] == 0
        if last { writingRatings[item.url] = nil }
        // 界面上有更新的、还没排上写入的打星：不动界面
        let shows = last && (ratingsShownAhead[item.url] ?? 0) == 0
        if case .written(_, let stamps) = outcome {
            ownWrites.record(stamps)
            ratingOrder.wrote(item.url)
        }
        let owned = ratingWriterOwns(item)
        if let batch { batchRatingWriteFinished(batch, item: item, outcome: outcome) }
        guard owned else {
            // 离开以后才写失败：同样要说（0.9.1 B2）
            if let pairOp { pairRatingWriteFinished(pairOp, file: item, outcome: outcome) }
            if case .failed(let error) = outcome, batch == nil, pairOp == nil { reportWriteFailure(error) }
            return
        }
        localChangeSerial += 1
        switch outcome {
        case .written(let result, _):
            for url in result.touched where url.pathExtension.lowercased() == "xmp" {
                if FileManager.default.fileExists(atPath: url.path) { sidecars.noteWritten(url) } else { sidecars.noteRemoved(url) }
            }
            persistedRatings[item.url] = value
            // 离开又回到这个文件夹：读取让给了这次写入，界面上没有值或者是更早的值
            if shows, ratings[item.url] != value {
                ratings[item.url] = value
                ratingsDidChange()
            }
            if pairOp == nil { unconfirmedRatingEntries[item.url] = 0 }
            var info = ratingInfo[item.url] ?? .unrated
            info.value = value
            if case .sidecar(let url) = result.location {
                info.sidecarURL = url
                info.sidecar = result.removedSidecar == nil ? value : nil
            } else {
                info.embedded = value
            }
            ratingInfo[item.url] = info
            if let created = result.createdSidecar {
                // 视频和照片各出一次（VR-10）：看过照片那张说明的人，第一次给视频打星仍然出一次
                if item.kind == .video {
                    if !settings.didShowVideoSidecarHint {
                        settings.didShowVideoSidecarHint = true
                        enqueueHint(.videoSidecarCreated(created.lastPathComponent))
                    }
                } else if !settings.didShowSidecarHint {
                    settings.didShowSidecarHint = true
                    enqueueHint(.sidecarCreated(created.lastPathComponent, isRaw: item.format == .raw))
                }
            }
        case .superseded:
            break
        case .failed(let error):
            // 界面恢复成磁盘上的值；这些没写成的操作不进撤销记录（spec S-14）
            if shows { ratings[item.url] = persistedRatings[item.url] }
            ratingsDidChange()
            // 写的期间读到的都没有用，别的软件可能刚改过；也可能还没读过：重新读，不当成 0
            if last, error != .vanished { rereadRatings([item]) }
            if pairOp == nil {
                for _ in 0..<(unconfirmedRatingEntries[item.url] ?? 0) { undoHistory.removeLastRating(for: item.url) }
                unconfirmedRatingEntries[item.url] = 0
            }
            // 批量评星的失败最后汇总成一句（spec X7-04）；合成一项的两个结果回来后汇总（PR-152、PR-153）
            if batch == nil, pairOp == nil { reportWriteFailure(error) }
        }
        if let pairOp { pairRatingWriteFinished(pairOp, file: item, outcome: outcome) }
    }

    /// 合成一项的一个文件写完了。两个都回来后（技术方案第四部分 3.12）：
    /// 都成功无事；一个没写上 → 警告条写明哪个、另一个记成几星，撤销记录里拿掉没写上的那个（PR-152）；
    /// 都没写上 → 0.6 的「无法保存星级」，撤销记录拿掉（PR-153）。被紧接着的又一次打星取代的那一半不算，交给后一次
    private func pairRatingWriteFinished(_ op: Int, file: MediaItem, outcome: RatingWriter.Outcome) {
        guard var pending = pairRatingOps[op] else { return }
        pending.pending.remove(file.url)
        switch outcome {
        case .written: pending.written.append(file)
        case .superseded: break
        case .failed(let error): pending.failed.append((file, error))
        }
        guard pending.pending.isEmpty else {
            pairRatingOps[op] = pending
            return
        }
        pairRatingOps[op] = nil
        guard !pending.failed.isEmpty else { return }
        let failedURLs = Set(pending.failed.map(\.0.url))
        if pending.recorded {
            undoHistory.updateRating(op: op) { change in
                // 撤销只恢复写上的那个（PR-152）
                change.others.removeAll { failedURLs.contains($0.item.url) }
                if failedURLs.contains(change.item.url) {
                    guard let next = change.others.first else { return false }
                    change = RatingChange(item: next.item, old: next.old, new: change.new,
                                          others: Array(change.others.dropFirst()), op: change.op)
                }
                return true
            }
        }
        let (failedFile, error) = pending.failed[0]
        if let ok = pending.written.first {
            if error == .vanished { return }
            showRatingProblem(Self.pairRatingPartialText(failed: failedFile.name, reason: Self.ratingReason(error),
                                                         written: ok.name, value: pending.value))
        } else {
            reportWriteFailure(error)
        }
    }

    /// 「DSC_0812.ARW 的星级没写上：没有写入权限。DSC_0812.JPG 已记为 4 星」；清除时后半句「DSC_0812.JPG 的星级已清除」（PR-152）
    nonisolated static func pairRatingPartialText(failed: String, reason: String, written: String, value: Int) -> String {
        let head = String(localized: "\(failed) 的星级没写上：\(reason)。", comment: "合成一项打星一个没写上的警告条前半句（PR-152）；文件名、原因")
        let tail = value == 0
            ? String(localized: "\(written) 的星级已清除", comment: "合成一项打星一个没写上的警告条后半句：清除星级时（PR-152）；%@ 是写上的文件名")
            : String(localized: "\(written) 已记为 \(value) 星", comment: "合成一项打星一个没写上的警告条后半句（PR-152）；文件名、星级")
        return OpSummary.endSentence(head + tail)   // 两句拼成一条，中文整句末尾加「。」（CW-33）
    }

    /// 警告条里星级没写上的原因（句中，英文小写开头）
    nonisolated static func ratingReason(_ error: RatingWriteError) -> String {
        switch error {
        case .notWritable: String(localized: "rating.reason.notWritable", defaultValue: "没有写入权限", comment: "警告条里星级没写上的原因（PR-152）")
        case .diskFull: String(localized: "op.problem.diskFull", defaultValue: "磁盘已满", comment: "警告条、提示框句子里的原因")
        case .vanished: WallpaperError.vanished.reason
        case .other(let reason), .unsupported(let reason): reason
        }
    }

    /// 这个文件属于当前文件夹（换了文件夹后，旧文件夹的写入结果只更新账本）
    private func ratingWriterOwns(_ item: MediaItem) -> Bool {
        guard let folder = folderURL else { return false }
        return item.url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    /// 写失败的提示（spec S-14、S-15）：文件不见了不提示；同一原因 10 秒内只提示一次
    func reportWriteFailure(_ error: RatingWriteError) {
        if error == .vanished { return }
        if let last = lastWriteFailure, last.error == error, Date().timeIntervalSince(last.at) < 10 { return }
        lastWriteFailure = (error, Date())
        let text: String = switch error {
        case .notWritable: String(localized: "无法保存星级：此位置不可写")
        case .diskFull: String(localized: "无法保存星级：磁盘已满")
        case .other(let reason), .unsupported(let reason): String(localized: "无法保存星级：\(reason)", comment: "%@ 是系统给出的原因")
        case .vanished: ""
        }
        showRatingProblem(text)
    }

    private func showRatingProblem(_ text: String) {
        showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
    }

    // MARK: - 按键评星的闪现

    /// 按 0–5 后画面上的胶囊闪现（spec R3a）：平时约 1 秒，铺满、全屏在上方 0.8 秒（VX-72、VX-79）；
    /// 设置里关掉时不闪，但铺满时不看这个设置、始终闪（VX-76）。
    /// 新位置在控制条上方，不再压住进度条的时间气泡，鼠标在控制条上也照常闪。
    /// value 为 nil 时显示当前文件自己的星级（自动下一张时）
    func flash(_ value: Int?, count: Int? = nil) {
        guard settings.flashRatingOnStage || (viewMode == .gallery && stageMode == .fill) else { return }
        serial += 1
        tagFlash = nil   // 标签闪现和评星闪现不同时出现，后按的替换先按的（TG8-07）
        dismissFillHint()   // 星级提示顶掉铺满的提示，被顶掉的不再回来（VX-75）
        ratingFlash = RatingFlash(value: value ?? currentRating ?? 0, serial: serial, count: count)
        flashTask?.cancel()
        if ShotHooks.holdFlash { return }
        let duration = StarBar.flashDuration(atTop: flashesAtTop)
        flashTask = Task {
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { ratingFlash = nil }
        }
    }

    /// 鼠标在视频控制条上（标签闪现仍照 0.6 不闪；星级闪现已经挪到控制条上方，不受影响）
    func setHoveringVideoBar(_ hovering: Bool) {
        hoveringVideoBar = hovering
    }

    // MARK: - 读取

    /// 换文件夹：清空星级状态
    func resetRatings() {
        ratingLoadTask?.cancel()
        ratingVisit += 1
        ratingOrder.reset()
        ratingsShownAhead = [:]
        ratings = [:]
        ratingInfo = [:]
        persistedRatings = [:]
        unconfirmedRatingEntries = [:]
        ratingsLoaded = false
        ownWrites.removeAll()
        lastWriteFailure = nil
    }

    /// 打开文件夹后读星级（spec R4-04）：先当前文件，等首张图显示（最多 300 毫秒）后，
    /// 按离当前位置的远近在后台读，4 路并行，每读完一批交回主线程
    func loadRatings() {
        ratingLoadTask?.cancel()
        let all = allFiles
        let reader = ratingReader
        let center = current.flatMap { all.firstIndex(of: $0) } ?? 0
        // 视频也读（v0.7 VR-18）：没有小文件的视频只查内存里的索引，不碰磁盘
        let missing = all.filter { RatingFileIO.isRatable($0) && ratings[$0.url] == nil }
        guard !missing.isEmpty else { ratingsLoaded = true; return }
        ratingsLoaded = false
        ratingLoadTask = Task {
            if let item = current, ratings[item.url] == nil {
                let order = ratingOrder.begin(), index = sidecars
                let info = await Task.detached(priority: .userInitiated) { RatingFileIO.read(item, sidecars: index) }.value
                guard !Task.isCancelled else { return }
                applyLoaded([(item.url, info)], from: order)
            }
            // 等首张图出现，免得和首张图的解码抢磁盘
            for _ in 0..<15 where displayed == nil && current != nil {
                try? await Task.sleep(for: .milliseconds(20))
            }
            // 先算好每个文件的位置再排序（以前在比较里逐个查位置，几千个文件时主线程会卡上好几秒）
            let ordered = Self.nearestFirst(missing, in: all, center: center)
            var start = 0
            while start < ordered.count {
                guard !Task.isCancelled else { return }
                let chunk = Array(ordered[start..<min(start + 64, ordered.count)])
                start += chunk.count
                // 每一批用当时的小文件清单：读的期间一览可能新建了 .xmp
                let order = ratingOrder.begin(), index = sidecars
                let results = await Task.detached(priority: .utility) { await reader(chunk, index) }.value
                guard !Task.isCancelled else { return }
                applyLoaded(results, from: order)
            }
            ratingsLoaded = true
            if sortOrder.key == .rating { rebuildList(keeping: current) }
        }
    }

    /// 按离 center（在 all 里的位置）的远近排好；不在 all 里的算在 center 上
    nonisolated static func nearestFirst(_ items: [MediaItem], in all: [MediaItem], center: Int) -> [MediaItem] {
        let position = Dictionary(all.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first })
        return items.map { ($0, abs((position[$0.url] ?? center) - center)) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// 读一批：4 路并行
    nonisolated static func readChunk(_ chunk: [MediaItem], sidecars: SidecarIndex) -> [(URL, RatingInfo)] {
        let lock = NSLock()
        var out: [(URL, RatingInfo)] = []
        out.reserveCapacity(chunk.count)
        DispatchQueue.concurrentPerform(iterations: 4) { lane in
            var mine: [(URL, RatingInfo)] = []
            for i in stride(from: lane, to: chunk.count, by: 4) {
                mine.append((chunk[i].url, RatingFileIO.read(chunk[i], sidecars: sidecars)))
            }
            lock.lock()
            out += mine
            lock.unlock()
        }
        return out
    }

    /// 读到的结果写进界面；用户刚改过、还没写完的文件不覆盖，读的期间改过又写完的也不覆盖。
    /// order：开始读时领的号
    func applyLoaded(_ results: [(URL, RatingInfo)], from order: Int) {
        var changed = ratings
        for (url, info) in results where (unconfirmedRatingEntries[url] ?? 0) == 0 && (inFlightRatingWrites[url] ?? 0) == 0
            && ratingOrder.accepts(url, from: order) {
            if (ratingsShownAhead[url] ?? 0) == 0 { changed[url] = info.value }
            persistedRatings[url] = info.value
            ratingInfo[url] = info
        }
        ratings = changed
        ratingsDidChange()
    }

    /// 这些文件里星级还没读到的，当场读（C7–C12 审查第 3 条）：打星前要记旧值，没读到时按 0 记的话，
    /// 撤销会把另一个文件原有的星级清掉。只读，合成一项的两个文件通常是一两个小读
    func loadRatingsNow(_ files: [MediaItem]) {
        let missing = unreadRatings(files)
        guard !missing.isEmpty else { return }
        applyLoaded(Self.readChunk(missing, sidecars: sidecars), from: ratingOrder.begin())
    }

    /// 还不知道是几星的。正在写、界面上还没有值的（写的时候离开又回来），直接按正在写的显示
    private func unreadRatings(_ files: [MediaItem]) -> [MediaItem] {
        files.filter { file in
            guard RatingFileIO.isRatable(file) else { return false }
            guard let known = knownRating(file.url) else { return true }
            if ratings[file.url] == nil { ratings[file.url] = known }
            return false
        }
    }

    /// 同上，在后台读（批量时可能很多）
    func loadRatingsInBackground(_ files: [MediaItem]) async {
        let missing = unreadRatings(files)
        guard !missing.isEmpty else { return }
        let index = sidecars, reader = ratingReader
        let order = ratingOrder.begin()
        let results = await Task.detached(priority: .userInitiated) { await reader(missing, index) }.value
        applyLoaded(results.filter { knownRating($0.0) == nil }, from: order)
    }

    /// 文件夹同步发现这些文件的星级可能被其他软件改了：重新读（spec R4-06）
    func rereadRatings(_ items: [MediaItem]) {
        guard !items.isEmpty else { return }
        let index = sidecars, reader = ratingReader
        let order = ratingOrder.begin()
        Task {
            let results = await Task.detached(priority: .utility) { await reader(items, index) }.value
            applyLoaded(results, from: order)
        }
    }

    // MARK: - 撤销

    var canUndo: Bool { undoHistory.canUndo && pendingDelete == nil && !undoBlockedByPendingWork && !folderDialogOpen }

    /// 有还没排上写入的打星、正在当场验、标签正在核对或写：这时撤销会和随后的写入打架（C7–C12 审查第 1、6 条），先不接
    var undoBlockedByPendingWork: Bool { (ratingPlansPending > 0 && ratingPlansHere > 0) || pairCheckRunning || tagWriteBusy }

    /// 编辑菜单里撤销项的文字（spec R7-02）
    var undoMenuTitle: String {
        switch undoHistory.last {
        case .rating?, .ratingBatch?: String(localized: "撤销“评星”")
        case .moveBatch(_, let info)?:
            switch info.title {
            case .moveToFolder: String(localized: "撤销“移动到文件夹”")
            case .newFolderWithSelection: String(localized: "撤销“用所选项新建文件夹”", comment: "编辑菜单撤销项（NF-T28）")
            }
        case .trash?: String(localized: "撤销“移到废纸篓”")
        case .trashBatch(let entries)?: String(localized: "撤销“将 \(entries.count) 项移到废纸篓”", comment: "编辑菜单第一项；%lld 是数量")
        case .export?: String(localized: "撤销“导出为 JPEG”")
        case .tags(let u)?:
            switch u.kind {
            case .add: String(localized: "撤销“添加标签”", comment: "编辑菜单（TX-U01）")
            case .remove: String(localized: "撤销“移除标签”", comment: "编辑菜单（TX-U02）")
            case .clear: String(localized: "撤销“清除标签”", comment: "编辑菜单（TX-U03）")
            }
        case .favoriteSlot?: String(localized: "撤销“设为常用文件夹”", comment: "编辑菜单第一项（FV-T44、MN-12）")
        case nil: String(localized: "撤销")
        }
    }

    /// ⌘Z：撤销最近一次评星或删除
    func undoLast() async {
        guard pendingDelete == nil, !trashBusy, !batchRunning, !batchModalOpen, !undoBlockedByPendingWork else { return }
        switch undoHistory.last {
        case .trash?: await undoDelete()
        case .trashBatch(let entries)?: await undoBatchTrash(entries)
        case .moveBatch(let placed, let info)?: await undoMoveBatch(placed, info: info)
        case .ratingBatch(let batch)?:
            undoHistory.pop()
            undoRatingBatch(batch)
        case .export(let entry)?: await undoExport(entry)
        case .rating(let change)?:
            undoHistory.pop()
            undoRating(change)
        case .tags(let u)?:
            undoHistory.pop()
            await undoTags(u)
        case .favoriteSlot(let change)?:
            undoHistory.pop()
            undoFavoriteSlot(change)
        case nil: break
        }
    }

    /// 撤销评星（spec R7-03、R7-04）：恢复旧值，文件还在就切过去。
    /// 合成一项的两个文件各自恢复成改动前的值（PR-151）；藏在一项里的文件也在 allFiles 里，切到它所在的那一项。
    /// 幻灯片进行中不切，当前放的这一张不变（SL-77）
    func undoRating(_ change: RatingChange) {
        let byURL = Dictionary(allFiles.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        guard let item = byURL[change.item.url] else {
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法撤销：文件已不在这个文件夹"),
                      tone: .warning, duration: 4)
            return
        }
        if slideshow == nil, let i = items.firstIndex(of: shownItem(for: item)), currentIndex != i { select(i) }
        writeRating(change.old, file: item)
        for other in change.others {
            // 另一个文件现在和它是「还没验明」的一对（比如被别的程序换了内容）：不写，防线 D1（审查第 1 条）
            guard let file = byURL[other.item.url], grouping.group(forFile: file.url)?.state != .candidate else { continue }
            writeRating(other.old, file: file)
        }
        ratingsDidChange()
    }

    // MARK: - 提示卡片

    func enqueueHint(_ card: HintCard) {
        if hint == nil, !topToastShowing {
            withAnimation(.easeOut(duration: 0.2)) { hint = card }
        } else if hint != card, !hintQueue.contains(card) {
            // 卡片之间一次一张、后来的排队（0.3 U2-03）；顶部提示条显示着时卡片也排队，等提示条消失后再出，
            // 不和提示条叠在一起，也不顶掉提示条（警告条、撤销链接不会被盖掉，DR-50，2026-12-15 验收时补）
            hintQueue.append(card)
        }
    }

    /// 关闭卡片；传了 only 时只在当前卡片是它时关闭。排着的下一张等顶部提示条消失后再出（DR-50）
    func dismissHint(_ only: HintCard? = nil, fade: Double = 0.2) {
        guard let shown = hint, only == nil || only == shown else { return }
        withAnimation(.easeOut(duration: fade)) { hint = hintQueue.isEmpty || topToastShowing ? nil : hintQueue.removeFirst() }
    }

    /// 顶部正显示着提示条（缩略图栏上方的那种不算，不在一个位置）
    var topToastShowing: Bool { toast.map { !$0.bottom } ?? false }

    /// 顶部要出新的提示条：正显示的卡片让开（DR-50，照 VX-75“星级提示顶掉铺满的提示”的做法，提示条优先）。
    /// 被顶掉的卡片不再回来（.xmp 说明、快捷键变化算已经出现过；相机预览图那张照 PV3-03 没点过不算看过，下次还会出）；
    /// 排着的卡片等提示条消失后再出
    func yieldHintToToast() {
        guard hint != nil else { return }
        withAnimation(.easeOut(duration: 0.15)) { hint = nil }
    }

    /// 提示条消失了：排着的卡片接着出
    func showQueuedHint() {
        guard hint == nil, !topToastShowing, !hintQueue.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.2)) { hint = hintQueue.removeFirst() }
    }

    /// 启动时：从 v0.2 升级来的用户显示快捷键变化（spec K-10）。跑测试时不显示
    func showUpgradeNoticeIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let previous = settings.lastLaunchedVersion
        let fromV02 = settings.consumeUpgradeFromV02(currentVersion: AppInfo.version)
        if fromV02 {
            upgradeNoticeShown = true
            enqueueHint(.shortcutsChanged)
        }
        if AppSettings.showsWhatsNew05(previous: previous, current: AppInfo.version, upgradedFromV02: fromV02) {
            enqueueHint(.whatsNew)
        }
    }

    // MARK: - 退出

    /// 退出前等没写完的星级，最多 3 秒（spec S-20）。批量评星可能还在补读星级、还没排进写入队列，也要等
    func flushRatingWrites() async {
        let deadline = ContinuousClock.now + .seconds(3)
        while pendingRatingWrites > 0, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        let writer = ratingWriter
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let once = OnceFlag()
            Task { await writer.waitUntilIdle(); if once.claim() { done.resume() } }
            Task { try? await Task.sleep(until: deadline, clock: .continuous); if once.claim() { done.resume() } }
        }
    }
}

/// 合成一项的一次打星（C10）：等两个文件的写入结果
struct PairRatingOp {
    let shown: MediaItem
    let value: Int
    /// 还没回来的文件
    var pending: Set<URL>
    var written: [MediaItem] = []
    var failed: [(MediaItem, RatingWriteError)] = []
    /// 进了撤销记录（撤销本身的写入不进）
    let recorded: Bool

    init(shown: MediaItem, value: Int, files: [MediaItem], recorded: Bool) {
        self.shown = shown
        self.value = value
        pending = Set(files.map(\.url))
        self.recorded = recorded
    }
}

/// 只放行第一次（两个任务比谁先完成）
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
