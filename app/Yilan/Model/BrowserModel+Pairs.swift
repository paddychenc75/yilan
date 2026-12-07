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
