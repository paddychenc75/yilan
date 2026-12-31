import SwiftUI

/// 同名文件合成一项：后台验明、拆开（v0.7 C4，技术方案第四部分 3.4）。
/// 「先合后验」：扫描完按文件名先合成一项（候选）；拍摄信息读回来后验不过的拆成两项，只会从一项变两项（PR-18）。
/// 拆开不动 current、选中、滚动位置（显示文件的地址没变）；后台拆开不出提示条、没有动画（PR-16、1.6）。
/// 这里只读拍摄信息、改分组，不碰任何用户文件（PR-34）
extension BrowserModel {
    // MARK: - 后台验明

    /// B 的拍摄信息索引每回主线程一批调一次（applyCapture）。urls：这一批读好的文件。
    /// 这一批里有验不过的 → 拆开，重排一次（一批最多一次）；只有验明的 → 只改 state、不重排（PR-15）
    func pairsDidLoad(urls: [URL]) {
        guard !grouping.isEmpty, !urls.isEmpty else { return }
        var groups: [PairKey: ItemGroup] = [:]
        for url in urls {
            guard let group = grouping.group(forFile: url), group.state == .candidate else { continue }
            groups[group.key] = group
        }
        applyVerdicts(judgeCandidates(groups.values))
    }

    /// 对还是候选、两边都已有拍摄信息记录的一对判一次，结论记进 pairVerified / pairRejected（不重排）。
    /// 返回这一次新验明、新验不过的钥匙
    func judgeCandidates(_ groups: some Sequence<ItemGroup>) -> (verified: Set<PairKey>, rejected: Set<PairKey>) {
        var verified: Set<PairKey> = [], rejected: Set<PairKey> = []
        for group in groups where group.state == .candidate {
            let key = group.key
            guard !pairVerified.contains(key), !pairRejected.contains(key),
                  let shown = captureRecords[group.shown.url], let other = captureRecords[group.other.url] else { continue }
            if PairVerifier.verdict(group, shown: shown, other: other) {
                verified.insert(key)
            } else {
                rejected.insert(key)
            }
        }
        pairVerified.formUnion(verified)
        pairRejected.formUnion(rejected)
        return (verified, rejected)
    }

    /// 补验（rebuildList、replaceFiles 里）：开关重新打开、第三个同名文件没了这类「记录早就读好了、
    /// 不会再有人来叫 pairsDidLoad」的一对（技术方案第四部分 3.4 最后一条）
    @discardableResult
    func verifyCandidatesFromRecords() -> (verified: Set<PairKey>, rejected: Set<PairKey>) {
        guard !grouping.isEmpty else { return ([], []) }
        return judgeCandidates(grouping.candidates)
    }

    /// 有验不过的：拆开（重排一次，图标视图保持眼前的格子不跳）；只有验明的：只改 state
    func applyVerdicts(_ result: (verified: Set<PairKey>, rejected: Set<PairKey>)) {
        if !result.rejected.isEmpty {
            rebuildList(keeping: current, keepGridAnchor: true)
        } else if !result.verified.isEmpty {
            grouping.markVerified(result.verified)
        }
        if !result.verified.isEmpty || !result.rejected.isEmpty { showPairHintIfDue() }
    }

    /// 当场验的结论：验明的、验不过的
    typealias PairVerdicts = (verified: Set<PairKey>, rejected: Set<PairKey>)

    // MARK: - 当场验明（C7，技术方案第四部分 3.6 第 2 步，spec PR-19 至 PR-25）

    /// 正在当场验（0.5 秒之前也算）：Esc 在按键分发里转调 cancelPairCheck；期间别的会动文件的操作不可用
    var pairCheckRunning: Bool { pairCheckTask != nil }

    /// Esc：取消当场验。planUnits 等这组任务停下后返回 cancelled，调用方什么都不做（不弹框、不动文件、选中不变）；
    /// 取消前已经出结果的结论保留（PR-24）
    func cancelPairCheck() {
        pairCheckCancels += 1
        pairCheckTask?.cancel()
    }

    /// 当场验超过这么久才在顶部显示「正在核对… n / N」（PR-24）
    static let pairCheckBannerDelay: Duration = .milliseconds(500)
    /// 并发几路（实验 1 结论 4）
    static let pairCheckLanes = 4

    /// 当场验这些还没验明的一对：最多 4 路并发，结论边出边记进 pairVerified / pairRejected。
    /// 有验不过的 → 重排一次（先拆开，再往下，PR-21、PR-25）；只有验明的 → 只改 state。
    /// 返回：是否被取消，和验不过、已拆开的那几项的显示文件
    func checkPairsNow(_ groups: [ItemGroup]) async -> (cancelled: Bool, split: [MediaItem]) {
        // 只由 planUnits 调：它已经等别人的核对结束了（中间没有挂起点），这里不会再撞上
        guard !groups.isEmpty, pairCheckTask == nil else { return (pairCheckTask != nil, []) }
        let reader: PairVerifier.Reader = pairCheckReader ?? { await CaptureReader.read($0) }
        let folder = folderURL
        let progress = PairCheckProgress(total: groups.count)
        let task = Task { @MainActor [weak self] () -> PairVerdicts in
            var verified = Set<PairKey>(), rejected = Set<PairKey>()
            await withTaskGroup(of: (PairKey, Bool?).self) { lanes in
                var queue = groups[...]
                func addNext() {
                    guard let group = queue.popFirst() else { return }
                    lanes.addTask { (group.key, await PairVerifier.verifyNow(group, reader: reader)) }
                }
                for _ in 0..<Self.pairCheckLanes { addNext() }
                for await (key, verdict) in lanes {
                    // 出了结论的马上记下（取消前出结果的保留）；被取消时正在读、还没出结果的什么都不记，仍是候选
                    if let verdict {
                        if verdict {
                            verified.insert(key)
                            self?.pairVerified.insert(key)
                        } else {
                            rejected.insert(key)
                            self?.pairRejected.insert(key)
                        }
                    }
                    progress.done += 1
                    if Task.isCancelled { lanes.cancelAll() } else { addNext() }
                }
            }
            return (verified, rejected)
        }
        pairCheckTask = task
        let banner = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.pairCheckBannerDelay)
            guard !Task.isCancelled, let self, self.pairCheckTask != nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { self.pairCheck = progress }
        }
        let (verified, rejected) = await task.value
        banner.cancel()
        pairCheckTask = nil
        if pairCheck != nil { withAnimation(.easeOut(duration: 0.2)) { pairCheck = nil } }
        // 期间换了文件夹：结论记在旧文件夹的钥匙上，不影响新文件夹；这次操作作废
        guard folderURL == folder else { return (true, []) }
        applyVerdicts((verified, rejected))
        let split = groups.filter { rejected.contains($0.key) }.map(\.shown)
        return (task.isCancelled, split)
    }

    // MARK: - 合上时换到显示文件

    /// 合上（开关打开、配上了另一个文件）时：原来停在或选中「另一个文件」的换成显示文件（PR-31、PR-45、RM-22）。
    /// 在 layoutList 里、重算分组之后、生成 items 之前调
    func carrySelectionToShownFiles() {
        guard !grouping.isEmpty else { return }
        let saved = slideshowRuntime.origin
        let stored = [previewSelection, saved?.grid, saved?.preview].compactMap { $0?.selection }.reduce(hiddenPicks) { $0.union($1) }
        carryPicks(Dictionary(uniqueKeysWithValues: stored.filter(grouping.isHidden).map { ($0, grouping.shownURL(forFile: $0)) }))
        if viewMode == .grid {
            // 复用文件夹同步的改名通道：GridSelection.reconcile 按这张表把选中、焦点、锚点换过去，两个都选中的自然并成一个
            var renames = gridPendingRenames.mapValues { grouping.shownURL(forFile: $0) }
            let marks = grid.selection.union([grid.focus, grid.anchor, grid.lastClicked].compactMap { $0 })
            for url in marks where renames[url] == nil && grouping.isHidden(url) {
                renames[url] = grouping.shownURL(forFile: url)
            }
            gridPendingRenames = renames
        }
        if let sticky = stickyURL, grouping.isHidden(sticky) { stickyURL = grouping.shownURL(forFile: sticky) }
        if stickyBatch.contains(where: grouping.isHidden) {
            stickyBatch = Set(stickyBatch.map { grouping.shownURL(forFile: $0) })
        }
        if let anchor = emptyResultAnchor { emptyResultAnchor = shownItem(for: anchor) }
    }
}

/// 「正在核对… n / N」的进度（PR-24）。单独一个对象，照 BatchCounter：数字变只让顶部那一行重画，不让整个窗口重算
@MainActor @Observable
final class PairCheckProgress {
    var done = 0
    let total: Int
    init(total: Int) { self.total = total }
}

// MARK: - 显示（C5）：角标、信息行的格式段、信息面板的一组、保护一行、星级不一致的小字

/// 合成的一项在信息面板「这一项的两个文件」里的样子（PR-74 至 PR-80、PR-208）。显示的文件在上
struct PairSummary: Equatable, Sendable {
    struct File: Equatable, Sendable {
        /// 类型小标：JPEG / HEIF / RAW；实况照片是 照片 / 视频
        var label: String
        var item: MediaItem
        var locked: Bool
        var isVideo: Bool { item.kind == .video }
    }
    var kind: GroupKind
    /// 显示的是 HEIF（RAW + HEIF）
    var heif: Bool
    var files: [File]
    var totalBytes: Int64
    /// 正在临时查看 RAW（PR-234）：下面那句话换成临时显示 RAW 的说明
    var peeking = false

    init(group: ItemGroup, protected: Set<URL>) {
        kind = group.kind
        heif = PairSummary.isHEIF(group.shown)
        let shownLabel: String, otherLabel: String
        switch group.kind {
        case .rawPlusJPEG:
            shownLabel = heif ? "HEIF" : "JPEG"
            otherLabel = "RAW"
        case .livePhoto:
            shownLabel = String(localized: "pair.file.photo", defaultValue: "照片", comment: "信息面板「这一项的两个文件」：实况照片的照片那一行的类型")
            otherLabel = String(localized: "pair.file.video", defaultValue: "视频", comment: "信息面板「这一项的两个文件」：实况照片的小视频那一行的类型")
        }
        files = [File(label: shownLabel, item: group.shown, locked: protected.contains(group.shown.url)),
                 File(label: otherLabel, item: group.other, locked: protected.contains(group.other.url))]
        totalBytes = group.shown.fileSize + group.other.fileSize
    }

    static func isHEIF(_ item: MediaItem) -> Bool { ["heic", "heif", "hif"].contains(item.url.pathExtension.lowercased()) }

    /// 信息行、图标视图信息条的格式段：「RAW + JPEG」「RAW + HEIF」「实况 · HEIF」（实况的图标由视图画在前面，PR-54）
    static func formatSegment(_ group: ItemGroup) -> String {
        switch group.kind {
        case .rawPlusJPEG: return isHEIF(group.shown) ? "RAW + HEIF" : "RAW + JPEG"
        case .livePhoto:
            // RAW 自己带实况标记时写「实况 · RAW」（PR-298）
            let photo = group.shown.format == .raw ? "RAW" : group.shown.formatName
            return String(localized: "实况 · \(photo)", comment: "信息行的格式段：实况照片；%@ 是照片的格式（HEIF、JPEG、RAW）")
        }
    }

    /// 信息面板标题下的小字（PR-74）
    var subtitle: String {
        switch kind {
        case .rawPlusJPEG:
            heif ? String(localized: "照片 · RAW + HEIF", comment: "信息面板标题下的小字：合成的一项")
                 : String(localized: "照片 · RAW + JPEG", comment: "信息面板标题下的小字：合成的一项")
        case .livePhoto: String(localized: "照片 · 实况照片", comment: "信息面板标题下的小字：合成的一项")
        }
    }

    /// 小标题右边的合计：「共 79.6 MB」
    var totalText: String { String(localized: "共 \(Formatting.fileSize(totalBytes))", comment: "信息条上的总大小；%@ 是大小") }

    /// 这一组下面的一句说明（PR-78）
    var note: String {
        if peeking, kind == .rawPlusJPEG {
            return heif ? String(localized: "现在临时显示的是 RAW，切到别的文件后回到 HEIF。", comment: "信息面板「这一项的两个文件」下面的说明：正在临时查看 RAW、配的是 HEIF（PR-234）")
                        : String(localized: "现在临时显示的是 RAW，切到别的文件后回到 JPEG。", comment: "信息面板「这一项的两个文件」下面的说明：正在临时查看 RAW（PR-234）")
        }
        return switch kind {
        case .rawPlusJPEG:
            heif ? String(localized: "显示的是 HEIF。删除、移动、复制到文件夹时两个文件一起走。", comment: "信息面板「这一项的两个文件」下面的说明")
                 : String(localized: "显示的是 JPEG。删除、移动、复制到文件夹时两个文件一起走。", comment: "信息面板「这一项的两个文件」下面的说明")
        case .livePhoto: String(localized: "显示的是照片。删除、移动、复制到文件夹时两个文件一起走。", comment: "信息面板「这一项的两个文件」下面的说明")
        }
    }

    /// 「保护」一行、信息行小锁的悬停提示（PR-208、PR-209）。都没锁定时 nil
    var protectionText: String? {
        let locked = files.filter(\.locked)
        if locked.count == files.count { return String(localized: "已保护（两个文件都已锁定）", comment: "信息面板「保护」一行：合成的一项两个文件都锁定") }
        guard let one = locked.first else { return nil }
        return String(localized: "已保护（\(one.item.name) 已锁定）", comment: "信息面板「保护」一行、小锁悬停提示：合成的一项里锁定的那个文件；%@ 是文件名")
    }

    /// 「拷贝信息」多出的一行（PR-80）
    var copyLine: String {
        let parts = files.map { String(localized: "\($0.item.name)（\(Formatting.fileSize($0.item.fileSize))）", comment: "拷贝信息里两个文件那一行的一段：文件名（大小）") }
        return String(localized: "文件：\(parts.joined(separator: String(localized: "、")))",
                      comment: "拷贝信息里多出的一行：合成的一项的两个文件")
    }
}

extension BrowserModel {
    /// 列表里每一项的配对角标（显示文件的地址 → 「RAW + J」「RAW + H」「实况」，PR-49、PR-50）
    var displayPairBadges: [URL: TypeBadge] {
        guard !grouping.isEmpty else { return [:] }
        var result: [URL: TypeBadge] = [:]
        grouping.forEachGroup { result[$0.shown.url] = TypeBadge.pair(of: $0) }
        return result
    }

    /// 当前项合成着时的信息面板一组；不是合成的项时 nil（验不过拆开后面板自然变回普通的，PR-82）
    var currentPair: PairSummary? { pairSummary(for: current) }

    func pairSummary(for item: MediaItem?) -> PairSummary? {
        guard let item, let group = grouping.group(for: item) else { return nil }
        var summary = PairSummary(group: group, protected: protectedURLs)
        summary.peeking = peekingOther
        return summary
    }

    /// 当前项的格式段（不是合成的项时 nil，用 0.6 的格式名）
    var currentPairFormat: (text: String, live: Bool)? {
        guard let current, let group = grouping.group(for: current) else { return nil }
        return (PairSummary.formatSegment(group), group.kind == .livePhoto)
    }

    /// 显示用：当前项受保护（合成的项任何一个文件锁定就算，PR-206、PR-207）
    var currentShowsProtected: Bool {
        guard let current else { return false }
        return grouping.files(of: current).contains { protectedURLs.contains($0.url) }
    }

    /// 「保护」一行和小锁悬停提示的文字：合成的项写明是哪个文件（PR-208、PR-209）；普通文件 nil（用 0.6 的文字）
    var currentProtectionText: String? { currentPair?.protectionText }

    /// 两个文件星级不一样时评星组下面的小字（PR-149）。实况照片只看照片（PR-305），没有这一行
    var currentRatingMismatch: String? { ratingMismatch(for: current) }

    func ratingMismatch(for item: MediaItem?) -> String? {
        guard let item, let group = grouping.group(for: item), group.kind == .rawPlusJPEG,
              let shown = ratings[group.shown.url], let raw = ratings[group.other.url], shown != raw else { return nil }
        let format = PairSummary.isHEIF(group.shown) ? "HEIF" : "JPEG"
        // 有一个是 0 星时写「未评星」，不写「0 星」（v0.7 设计稿对照，负责人 2026-12-07 定）
        if raw == 0 {
            return String(localized: "RAW 未评星，\(format) 是 \(shown) 星，显示较高的。下次改星级时两个文件写成一样。",
                          comment: "信息面板：合成的一项 RAW 没有星级、另一个有时评星下面的小字；%@ 是 JPEG 或 HEIF，数字是它的星级")
        }
        if shown == 0 {
            return String(localized: "RAW 是 \(raw) 星，\(format) 未评星，显示较高的。下次改星级时两个文件写成一样。",
                          comment: "信息面板：合成的一项 JPEG / HEIF 没有星级、RAW 有时评星下面的小字；数字是 RAW 的星级，%@ 是 JPEG 或 HEIF")
        }
        return String(localized: "RAW 是 \(raw) 星，\(format) 是 \(shown) 星，显示较高的。下次改星级时两个文件写成一样。",
                      comment: "信息面板：合成的一项两个文件星级不一样时评星组下面的小字；第一个数是 RAW 的星级，%@ 是 JPEG 或 HEIF")
    }
}

// MARK: - 开关、筛选、同步（C6）

extension BrowserModel {
    /// 设置里「同名文件」的开关改了（PR-38 立即生效）：关掉的那一种，格式分区里对应的胶囊条件一起取消，
    /// 不出「已清除筛选」提示条、别的条件不动（PR-43）；然后重新分组。当前项、图标视图的选中停在显示的那个文件上（PR-41、PR-45）
    func pairingSettingsChanged() {
        stopLivePhoto()   // 先停实况播放（技术方案第四部分 3.20）
        endPeekShowingJPEG()   // 正在临时看 RAW：先回到 JPEG（PR-42）
        let s = pairingSettings
        var f = chosenFilter
        if !s.rawPlusJPEG { f.format.pairKinds.remove(.rawPlusJPEG) }
        if !s.livePhoto { f.format.pairKinds.remove(.livePhoto) }
        if f != chosenFilter { chosenFilter = f }
        rebuildList(keeping: current)
    }

    /// B 的筛选表要的两个值（技术方案第四部分 3.16）：这一项按哪几种格式算、合成的种类。没有分组时和 0.6 一样
    func pairFacts(for item: MediaItem) -> (formats: [FormatGroup], pair: GroupKind?) {
        guard let group = grouping.group(for: item) else { return ([FormatGroup.of(item)].compactMap { $0 }, nil) }
        return Self.pairFacts(group)
    }

    /// RAW + JPEG：两个文件各自的格式，显示文件的在前、去重（PR-91）；实况照片只按照片的格式算（PR-92）
    nonisolated static func pairFacts(_ group: ItemGroup) -> (formats: [FormatGroup], pair: GroupKind?) {
        var formats = [FormatGroup.of(group.shown)].compactMap { $0 }
        if group.kind == .rawPlusJPEG, let other = FormatGroup.of(group.other), !formats.contains(other) { formats.append(other) }
        return (formats, group.kind)
    }

    /// 文件夹同步时当前显示的文件没了、同一项的另一个文件还在：停在剩下的那个上（PR-28）
    func pairSurvivor(of item: MediaItem, in scanned: [MediaItem]) -> MediaItem? {
        guard let group = grouping.group(forFile: item.url) else { return nil }
        let partner = group.shown.url == item.url ? group.other.url : group.shown.url
        return scanned.first { $0.url == partner }
    }

    /// 格式分区第三行出哪几个胶囊（PR-98、PR-99、PR-104 至 PR-106）：「实况」在前；开关关着的不出；
    /// 当前类型下有这种项，或者这个胶囊正在生效（保留到取消）才出
    var pairChipKinds: [GroupKind] {
        let s = pairingSettings
        guard s.rawPlusJPEG || s.livePhoto else { return [] }
        let here = factsTable().available[filter]?.pairKinds ?? []
        let active = browseFilter.format.pairKinds
        return [GroupKind.livePhoto, .rawPlusJPEG].filter { kind in
            (kind == .livePhoto ? s.livePhoto : s.rawPlusJPEG) && (here.contains(kind) || active.contains(kind))
        }
    }
}

// MARK: - 第一次遇到的提示（C14，PR10，spec PR-263 至 PR-272；技术方案第四部分 3.19）

extension BrowserModel {
    /// 提示条停留多久（PR-267：鼠标停着不消失，移开重新计满）
    static let pairHintDuration: Double = 8

    /// 这一种第一次遇到的提示（纯数据，测试用）
    enum PairHint: Equatable {
        case rawPlusJPEG, livePhoto

        var text: String {
            switch self {
            case .rawPlusJPEG: String(localized: "同名的 RAW 和 JPEG 已合成一项，删除、移动时两个文件一起走。",
                                      comment: "第一次遇到 RAW + JPEG 合成一项时的提示条（PR-263）")
            case .livePhoto: String(localized: "实况照片的照片和视频已合成一项，点“实况”标记可以播放。",
                                    comment: "第一次遇到实况照片合成一项时的提示条（PR-264）")
            }
        }

        var symbol: String { self == .rawPlusJPEG ? "doc" : "livephoto" }
    }

    /// 该不该出、出哪一条（PR-263 至 PR-266、PR-270、PR-271）。pairsDidLoad / 当场验出结论时、打开文件夹当场验明时调；
    /// B 的 stopSlideshow() 结束后也调一次（幻灯片中欠下的那一条，PR-271）
    func showPairHintIfDue() {
        guard let hint = duePairHint() else { return }
        // 显示的那一刻就记下，之后被别的提示条顶掉也不补（PR-269）
        pairHintShownInFolder = true
        switch hint {
        case .rawPlusJPEG: settings.didShowPairHintRaw = true
        case .livePhoto: settings.didShowPairHintLive = true
        }
        showToast(symbol: hint.symbol, text: hint.text,
                  detail: String(localized: "设置", comment: "第一次遇到合成一项的提示条右边的蓝色链接（PR-263；2026-12-20 按钮去省略号）"),
                  action: .openPairSettings, duration: Self.pairHintDuration, restartOnHoverEnd: true)
    }

    /// 现在该出的那一条；不该出时 nil
    func duePairHint() -> PairHint? {
        // 幻灯片进行中不出，留到退出后（PR-271）；这个文件夹已经出过一条：另一种留到下一次打开文件夹（PR-266）
        guard slideshow == nil, !pairHintShownInFolder, !grouping.isEmpty else { return nil }
        // 开关关着：不出也不记（PR-270）——关着时根本没有这一种分组
        let rawDue = settings.pairRawJPEG && !settings.didShowPairHintRaw
        let liveDue = settings.pairLivePhoto && !settings.didShowPairHintLive
        guard rawDue || liveDue else { return nil }
        var rawVerified = false, rawPending = false, liveVerified = false
        grouping.forEachGroup { group in
            switch (group.kind, group.state) {
            case (.rawPlusJPEG, .verified): rawVerified = true
            case (.rawPlusJPEG, .candidate): rawPending = true
            case (.livePhoto, .verified): liveVerified = true
            case (.livePhoto, .candidate): break
            }
        }
        if rawDue {
            // 后台至少验明了一对才出（PR-263）
            if rawVerified { return .rawPlusJPEG }
            // 还有没验完的 RAW + JPEG：先等它们，两种都有时先出 RAW + JPEG（PR-266）
            if rawPending { return nil }
        }
        return liveDue && liveVerified ? .livePhoto : nil
    }
}

// MARK: - 菜单里合成一项的项（C15，spec PR-177、PR-178、PR-188、PR-191、PR-225、PR-226、PR-277；技术方案第四部分 3.23）

extension BrowserModel {
    /// 「临时查看 RAW / 回到 JPEG」。右键里排在「显示信息」上面，「显示」菜单里排在缩放一组下面（PR-225）。
    /// 大图右键：当前是 RAW + JPEG 才有；图标视图的右键没有（PR-277）；「显示」菜单一直有，不能用时是灰的（PR-226）
    func peekMenuItem(_ context: FileMenuContext) -> FileMenuItem? {
        let pair = !isGrid ? current.flatMap { grouping.group(for: $0) }.flatMap { $0.kind == .rawPlusJPEG ? $0 : nil } : nil
        switch context {
        case .single:
            guard let pair else { return nil }
            return FileMenuItem(kind: .action(.peekOther), title: peekTitle(pair), enabled: !pairCheckRunning)
        case .menuBarView:
            return FileMenuItem(kind: .action(.peekOther),
                                title: pair.map(peekTitle) ?? String(localized: "临时查看 RAW", comment: "菜单项（PR-225）"),
                                enabled: pair != nil && !pairCheckRunning && slideshow == nil)
        case .gridItem, .menuBarFile, .more:
            return nil
        }
    }

    /// 「临时查看 RAW」，看着 RAW 时是「回到 JPEG / HEIF」（PR-230）
    private func peekTitle(_ pair: ItemGroup) -> String {
        guard peekingOther else { return String(localized: "临时查看 RAW", comment: "菜单项（PR-225）") }
        return Self.peekBackTitle(pair)
    }

    /// 「回到 JPEG」「回到 HEIF」：菜单项，也是信息行小标的悬停提示（PR-230、PR-231）
    var peekBackTitle: String {
        current.flatMap { grouping.group(for: $0) }.map(Self.peekBackTitle) ?? Self.peekBackTitle(nil)
    }

    private static func peekBackTitle(_ pair: ItemGroup?) -> String {
        pair.map { PairSummary.isHEIF($0.shown) } == true
            ? String(localized: "回到 HEIF", comment: "菜单项：临时查看 RAW 时回到显示的那个（PR-230）")
            : String(localized: "回到 JPEG", comment: "菜单项：临时查看 RAW 时回到显示的那个（PR-230）")
    }

    /// 「只删除 RAW」「只删除 JPEG / HEIF」「只删除视频部分」「只删除 RAW（N 个）」，排在「移到废纸篓」下面（PR-276）。
    /// 受保护时前三个是灰的、带悬停说明（PR-188）；正在当场验明时一律是灰的。
    /// 确认框、提示框开着，批量进行中，主窗口不在前时也是灰的，和「移到废纸篓」一致（MN-33）
    func trashOnlyMenuItems(_ context: FileMenuContext) -> [FileMenuItem] {
        let targets: [MediaItem]
        switch context {
        case .single: targets = current.map { [$0] } ?? []
        case .gridItem: targets = selectedItems
        case .menuBarFile: targets = isGrid ? selectedItems : (current.map { [$0] } ?? [])
        case .menuBarView, .more: return []
        }
        let busy = pairCheckRunning || pendingDelete != nil || pendingBatchDelete != nil || trashBusy || batchRunning
            || batchModalOpen || !mainWindowIsKey
        if targets.count > 1 {
            // 多选：选中里有 RAW + JPEG 的项才有，N 是这种项的个数，受保护的也算（PR-191、PR-192）
            let n = targets.count { grouping.group(for: $0)?.kind == .rawPlusJPEG }
            guard n > 0 else { return [] }
            return [FileMenuItem(kind: .action(.trashOnlyRAWBatch),
                                 title: String(localized: "只删除 RAW（\(n) 个）", comment: "多选菜单项（PR-191）；%lld 是 RAW + JPEG 的项数"),
                                 enabled: !busy)]
        }
        guard let item = targets.first, let group = grouping.group(for: item) else { return [] }
        let help = isProtected(item) ? trashOnlyProtectedHelp(item) : nil
        let enabled = help == nil && !busy
        func entry(_ part: PairPart, _ title: String) -> FileMenuItem {
            FileMenuItem(kind: .action(.trashOnly(part)), title: title, enabled: enabled, help: help)
        }
        switch group.kind {
        case .rawPlusJPEG:
            return [entry(.raw, String(localized: "只删除 RAW", comment: "菜单项（PR-177）")),
                    entry(.shownImage, PairSummary.isHEIF(group.shown)
                          ? String(localized: "只删除 HEIF", comment: "菜单项（PR-177）")
                          : String(localized: "只删除 JPEG", comment: "菜单项（PR-177）"))]
        case .livePhoto:
            return [entry(.video, String(localized: "只删除视频部分", comment: "菜单项（PR-178）"))]
        }
    }

    /// 受保护的项上「只删除 …」的悬停说明（PR-188）
    private func trashOnlyProtectedHelp(_ item: MediaItem) -> String {
        var locked = lockedFiles(of: item)
        // 内存里的锁定状态还没读到（动手前重新看出来的）：按磁盘上的实际情况写
        if locked.isEmpty { locked = grouping.files(of: item).filter { FileLock.isLocked($0.url) } }
        if locked.count == 1, let name = locked.first?.name {
            return String(localized: "这一项受保护（\(name) 已锁定），先在访达的“显示简介”里取消“已锁定”。",
                          comment: "「只删除 …」置灰时的悬停说明（PR-188）；%@ 是锁定的文件名")
        }
        return String(localized: "这一项受保护（两个文件都已锁定），先在访达的“显示简介”里取消“已锁定”。",
                      comment: "「只删除 …」置灰时的悬停说明（PR-188）：两个文件都锁定")
    }
}

// MARK: - 临时查看 RAW（C17，PR12；spec PR-224 至 PR-241；技术方案第四部分 3.17）
//
// 只是让大图去解另一个文件（stageItem），current 不变，所以打星、标签、删除、移动、复制仍作用于整项，
// 拷贝、共享、壁纸仍只对 JPEG（PR-235、PR-236）。不动用户文件、不进撤销（PR-241）

extension BrowserModel {
    /// 当前这一项能临时查看 RAW：大图视图里 RAW + JPEG（或 RAW + HEIF）的一项，不在幻灯片里（PR-224）
    var canPeekOther: Bool {
        guard !isGrid, slideshow == nil, let current, let group = grouping.group(for: current) else { return false }
        return group.kind == .rawPlusJPEG
    }

    /// 已经点了、RAW 的画面还没换上来（PR-228：信息行小标写「正在载入 RAW…」）
    var peekLoading: Bool { peekingOther && displayedItem != stageItem }

    /// 「临时查看 RAW / 回到 JPEG」：信息行的「RAW + JPEG」、「正在看 RAW ×」小标、右键菜单、「显示」菜单都走这里（PR-225、PR-231）
    func togglePeekOther() {
        if peekingOther {
            capturePeekCarry()
            peekingOther = false
            showPeekBase()
            return
        }
        guard canPeekOther, !pairCheckRunning else { return }
        stopLivePhoto()
        capturePeekCarry()
        peekingOther = true
        loadPeekedRAW()
    }

    /// 进图标视图、开始幻灯片、改开关之前调：当场换回 JPEG 的画面（PR-232、PR-42）
    func endPeekShowingJPEG() {
        guard peekingOther else { return }
        peekingOther = false
        peekToggled = false
        peekCarry = nil
        showPeekBase()
    }

    /// JPEG ↔ RAW 换画面时带过去的比例和位置（PR-233）：按正要换走的那个画面记。
    /// 不看“保持放大”开关：这是同一项里两个文件对比，换过去一律保持
    private func capturePeekCarry() {
        peekToggled = true
        if case .zoomed(let carry)? = stageView?.zoomSnapshot { peekCarry = carry } else { peekCarry = nil }
    }
}

// MARK: - 只删一半（C16，PR11、PR15；spec PR-179 至 PR-189、PR-191 至 PR-204、PR-307；技术方案第四部分 3.11）
//
// 不是新的磁盘代码：只是 planUnits 的 scope 不同，出来的 OpUnit 里只有一个文件，后面走的还是 BatchTrash.run
// 和 .trash / .trashBatch 撤销。没验明的一对先当场验，验不过什么都不删（PR-189、PR-197）

extension BrowserModel {
    /// 「只删除 RAW / JPEG / HEIF / 视频部分」要动的那一项：大图里是当前这一张，图标视图里是唯一选中的那一项
    private var trashOnlyTarget: MediaItem? {
        if isGrid { return selectedItems.count == 1 ? selectedItems.first : nil }
        return current
    }

    /// 「只删除 RAW / JPEG / HEIF / 视频部分」（PR-179 至 PR-189、PR-307）：受「删除前确认」管，
    /// 确认框标题里的名字是要删的那个文件（PR-180）；关着时直接删。另一个文件不动
    func trashOnly(_ part: PairPart) {
        guard let item = trashOnlyTarget, pendingDelete == nil, pendingBatchDelete == nil, !trashBusy, !batchRunning,
              !batchModalOpen, !pairCheckRunning,
              let group = grouping.group(for: item) else { return }
        switch (part, group.kind) {
        case (.raw, .rawPlusJPEG), (.shownImage, .rawPlusJPEG), (.video, .livePhoto): break
        default: return
        }
        // 受保护时菜单项是灰的（PR-188）；万一还是点到了，照灰掉时的说明讲原因，什么都不删
        if isProtected(item) {
            showToast(symbol: "lock", text: trashOnlyProtectedHelp(item), tone: .warning, solid: true, duration: 4)
            return
        }
        if video.isPlaying { video.pause() }
        stopLivePhoto()
        let scope: OpScope = part == .shownImage ? .shownOnly : .otherOnly
        // 种类记进计划：同步、重新计划后分组换了种类就不删（C16 审查修正）
        let kind = group.kind
        if let plan = planUnitsIfReady(for: [item], action: .trash, scope: scope, requiredKind: kind) {
            proceedTrashOnly(plan)
            return
        }
        trashBusy = true
        Task {
            let plan = await planUnits(for: [item], action: .trash, scope: scope, requiredKind: kind)
            trashBusy = false
            guard !plan.cancelled else { return }
            proceedTrashOnly(plan)
        }
    }

    /// 计划好了：什么都删不了就说明；按「删除前确认」弹单张确认框（标题是要删的那个文件的名字），或者直接删
    private func proceedTrashOnly(_ plan: OpPlan) {
        guard let file = plan.units.first?.files.first?.item else {
            reportTrashOnlyNothing(plan)
            return
        }
        if settings.confirmBeforeDelete {
            deleteDontAsk = false
            pendingDeletePlan = plan
            withAnimation(.easeOut(duration: 0.15)) { pendingDelete = file }
        } else {
            Task { await performDelete(file, plan: plan) }
        }
    }

    /// 「只删除 …」一个文件都没删：验不过拆开了（PR-189），或者受保护（PR-188），
    /// 或者已经不是原来那一对（另一半不在了、种类变了，C16 审查修正）
    func reportTrashOnlyNothing(_ plan: OpPlan) {
        if !plan.splitNow.isEmpty {
            showToast(symbol: "exclamationmark.triangle", text: OpSummary.splitNothingDeleted, tone: .warning, solid: true, duration: 4)
        } else if let item = plan.protected.first {
            showToast(symbol: "lock", text: trashOnlyProtectedHelp(item), tone: .warning, solid: true, duration: 4)
        } else if !plan.notApplicable.isEmpty {
            showToast(symbol: "exclamationmark.triangle", text: OpSummary.pairChangedNothingDeleted, tone: .warning, solid: true, duration: 4)
        }
    }

    /// 「只删除 …」成功（performDelete 里）：剩下的那个文件成了单独一项，当前仍停在这一张上（PR-182 至 PR-185）。
    /// 只删 JPEG 时当前换成 RAW，大图重新加载成 RAW；图标视图里选中跟过去。group：删之前这一项的分组
    func finishTrashOnly(_ moved: TrashedUnit, group: ItemGroup?) {
        let gone = Set(moved.files.map(\.item.url))
        let removed = moved.files.first?.item
        let survivor = group.flatMap { g in gone.contains(g.shown.url) ? g.other : g.shown }
        var target = current
        if let survivor, let cur = current, gone.contains(cur.url) { target = survivor }
        if isGrid, let survivor {
            for url in gone where grid.selection.contains(url) || grid.focus == url { gridPendingRenames[url] = survivor.url }
        }
        forgetMetadata(for: gone)
        // 幻灯片中只删 JPEG：当前换成留下的 RAW 算同一项，只更新正在放的地址、不重新计时（和撤销那一步一致，SL-77）
        if slideshow != nil, let cur = current, gone.contains(cur.url), let survivor {
            slideshowRuntime.keptHalf = (cur.url, survivor.url)
        }
        replaceFiles(allFiles.filter { !gone.contains($0.url) }, showing: isGrid ? nil : target)
        slideshowRuntime.keptHalf = nil
        if let removed, let survivor, let group {
            showToast(symbol: "trash", text: OpSummary.trashedOnly(removed: removed, kept: survivor, kind: group.kind),
                      detail: String(localized: "撤销"), action: .undoDelete, duration: 4)
        } else {
            showToast(symbol: "trash", text: OpSummary.trashedOne(OpPlan()),
                      detail: String(localized: "撤销"), action: .undoDelete, duration: 4)
        }
    }

    /// 多选的「只删除 RAW（N 个）」（PR-191 至 PR-204）：先把选中的 RAW + JPEG 项逐个验明（超过 0.5 秒显示「正在核对…」），
    /// 再弹确认框；确认框始终弹出，不受「删除前确认」影响（PR-193）。实况照片、单独的项不会动（PR-192、PR-196）
    func trashOnlyRAWBatch() {
        guard canBatchDelete, !batchModalOpen else { return }
        let all = selectedItems
        let pairs = all.filter { grouping.group(for: $0)?.kind == .rawPlusJPEG }
        guard all.count > 1, !pairs.isEmpty else { return }
        let others = all.filter { grouping.group(for: $0)?.kind != .rawPlusJPEG }
        let folderNote = skippedFolderNote
        if let plan = planUnitsIfReady(for: pairs, action: .trash, scope: .otherOnly, requiredKind: .rawPlusJPEG) {
            showRawOnlyConfirm(plan, others: others, folderNote: folderNote)
            return
        }
        trashBusy = true
        Task {
            let plan = await planUnits(for: pairs, action: .trash, scope: .otherOnly, requiredKind: .rawPlusJPEG)
            trashBusy = false
            // 核对中途按了 Esc：不弹确认框、不动文件、选中不变（PR-24）
            guard !plan.cancelled else { return }
            showRawOnlyConfirm(plan, others: others, folderNote: folderNote)
        }
    }

    /// 弹批量只删除 RAW 的确认框；一个可删的都没有时不弹，出警告条（PR-199、PR-200）
    private func showRawOnlyConfirm(_ plan: OpPlan, others: [MediaItem], folderNote: String?) {
        var plan = plan
        plan.notApplicable += others
        guard !plan.units.isEmpty else {
            reportRawOnlyNothing(plan)
            return
        }
        withAnimation(.easeOut(duration: 0.15)) {
            pendingBatchDelete = BatchDeleteRequest(plan: plan, scope: .some, skippedFolderNote: folderNote)
        }
    }

    /// 只删一半动手前再看一眼锁定（防线 D3 补的一条）：OpUnit 里只有要删的那个文件，磁盘那一层的开始前检查看不到另一个；
    /// 内存里的锁定状态可能还没读完或刚被改，所以这里对这一项的两个文件重新 lstat，任何一个锁定整项不动（PR-197、PR-216）。
    /// 留下的那个按计划里记的（unit.kept，C16 审查修正），不靠现在的分组去找。返回去掉这些项后的计划，去掉的并进 protected
    func excludingLockedPairs(_ plan: OpPlan) -> OpPlan {
        guard plan.scope != .whole else { return plan }
        var result = plan
        result.units = []
        for unit in plan.units {
            let group = grouping.group(forFile: unit.files[0].item.url)
            let files = !unit.kept.isEmpty ? unit.files.map(\.item) + unit.kept
                : group.map { [$0.shown, $0.other] } ?? unit.files.map(\.item)
            if files.contains(where: { FileLock.isLocked($0.url) }) {
                result.protected.append(unit.shown)
            } else {
                result.units.append(unit)
            }
        }
        return result
    }

    /// 批量只删除 RAW 一个都删不了：全都受保护（PR-199），否则（验不过、一部分受保护一部分验不过，PR-200）
    func reportRawOnlyNothing(_ plan: OpPlan) {
        let allProtected = !plan.protected.isEmpty && plan.splitNow.isEmpty && plan.droppedOnRefresh.isEmpty
        showToast(symbol: allProtected ? "lock" : "exclamationmark.triangle",
                  text: allProtected ? OpSummary.rawOnlyAllProtected : OpSummary.rawOnlyNone,
                  tone: .warning, solid: true, duration: 4)
    }
}
