import Foundation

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
    }

    // MARK: - 合上时换到显示文件

    /// 合上（开关打开、配上了另一个文件）时：原来停在或选中「另一个文件」的换成显示文件（PR-31、PR-45、RM-22）。
    /// 在 layoutList 里、重算分组之后、生成 items 之前调
    func carrySelectionToShownFiles() {
        guard !grouping.isEmpty else { return }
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
            heif ? String(localized: "图片 · RAW + HEIF", comment: "信息面板标题下的小字：合成的一项")
                 : String(localized: "图片 · RAW + JPEG", comment: "信息面板标题下的小字：合成的一项")
        case .livePhoto: String(localized: "图片 · 实况照片", comment: "信息面板标题下的小字：合成的一项")
        }
    }

    /// 小标题右边的合计：「共 79.6 MB」
    var totalText: String { String(localized: "共 \(Formatting.fileSize(totalBytes))", comment: "信息条上的总大小；%@ 是大小") }

    /// 这一组下面的一句说明（PR-78）
    var note: String {
        switch kind {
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
    var currentPair: PairSummary? {
        guard let current, let group = grouping.group(for: current) else { return nil }
        return PairSummary(group: group, protected: protectedURLs)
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
    var currentRatingMismatch: String? {
        guard let current, let group = grouping.group(for: current), group.kind == .rawPlusJPEG,
              let shown = ratings[group.shown.url], let raw = ratings[group.other.url], shown != raw else { return nil }
        let format = PairSummary.isHEIF(group.shown) ? "HEIF" : "JPEG"
        return String(localized: "RAW 是 \(raw) 星，\(format) 是 \(shown) 星，显示较高的。下次改星级时两个文件写成一样。",
                      comment: "信息面板：合成的一项两个文件星级不一样时评星组下面的小字；第一个数是 RAW 的星级，%@ 是 JPEG 或 HEIF")
    }
}
