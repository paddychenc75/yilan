import AppKit
import SwiftUI

/// 移到废纸篓和撤销（设计稿 08 · 删除到废纸篓）
extension BrowserModel {
    /// 菜单项和 ⌫ 是否可用：主窗口在前、有当前文件、没有在等确认
    var canDelete: Bool { current != nil && canDeleteOne }
    private var canDeleteOne: Bool { pendingDelete == nil && mainWindowIsKey && !pairCheckRunning && !updateSheetOpen }
    var canUndoDelete: Bool { canUndo }

    /// ⌫ / ⌘⌫ / 菜单：按设置先弹确认框，或者直接删。
    /// 先经 planUnits 定这一次要动的文件（v0.7）：已验明的当场就有；还没验明的一对先当场验（单项通常几毫秒）
    func requestDelete() {
        guard let item = current, pendingDelete == nil, !trashBusy, !pairCheckRunning else { return }
        // 受保护的不删（系统不让，一览这一版也不解锁），说明原因（PRD 第 6 节「保护标记缩小范围」）
        if isProtected(item) {
            showToast(symbol: "lock", text: protectedNotDeletedText(item),
                      tone: .warning, solid: true, duration: 4)
            return
        }
        // 视频正在播放时也可以删：先暂停再弹出确认
        if video.isPlaying { video.pause() }
        if let plan = planUnitsIfReady(for: [item], action: .trash) {
            proceedDelete(item, plan: plan)
            return
        }
        trashBusy = true
        Task {
            let plan = await planUnits(for: [item], action: .trash)
            trashBusy = false
            guard !plan.cancelled else { return }
            proceedDelete(item, plan: plan)
        }
    }

    /// 计划好了：受保护的说明原因；按设置弹确认框（多一行说明另一个文件，PR-127），或者直接删
    private func proceedDelete(_ item: MediaItem, plan: OpPlan) {
        guard !plan.units.isEmpty else {
            if !plan.protected.isEmpty {
                showToast(symbol: "lock", text: protectedNotDeletedText(item),
                          tone: .warning, solid: true, duration: 4)
            }
            return
        }
        if settings.confirmBeforeDelete {
            deleteDontAsk = false
            pendingDeletePlan = plan
            withAnimation(.easeOut(duration: 0.15)) { pendingDelete = item }
        } else {
            Task { await performDelete(item, plan: plan) }
        }
    }

    /// 单项删除确认框多出的一行（PR-127）：「这一项是 RAW + JPEG，DSC_0812.ARW 会一起移走（共 2 个文件）。」；没有时 nil
    /// 带相机附带文件的视频：「另有 1 个相机附带文件（.LRF）会跟着视频一起移走。」（PR-256）
    var pendingDeleteNote: String? {
        let unit = pendingDeletePlan?.units.first
        let note = OpSummary.singleConfirmNote(unit)
            ?? OpSummary.companionNote(count: unit?.companions.count ?? 0, extensions: OpSummary.companionExtensions(unit.map { [$0] } ?? []), batch: false)
        // 只删卡片或右键命中的那一张时，勾着的文件夹和这次删除无关，不写「跳过」
        guard let item = pendingDelete, isGrid, grid.selection.contains(item.url), let skippedFolderNote else { return note }
        return [note, skippedFolderNote].compactMap { $0 }.joined(separator: "\n")
    }

    /// 确认框：移到废纸篓（Return）
    func confirmDelete() {
        guard let item = pendingDelete else { return }
        if deleteDontAsk { settings.confirmBeforeDelete = false }
        let plan = pendingDeletePlan
        pendingDeletePlan = nil
        withAnimation(.easeOut(duration: 0.12)) { pendingDelete = nil }
        Task { await performDelete(item, plan: plan) }
    }

    /// 确认框：取消（Esc）。已经拆开的保持拆开（PR-198）
    func cancelDelete() {
        pendingDeletePlan = nil
        withAnimation(.easeOut(duration: 0.12)) { pendingDelete = nil }
    }

    /// 移到废纸篓；成功后显示下一个（已是最后一个时显示上一个），提示可以撤销。
    /// v0.7 起和批量删除是同一段磁盘代码：planUnits 展开成一项 → BatchTrash.run。plan：确认框里的那一份（nil 时现做）
    func performDelete(_ item: MediaItem, plan: OpPlan? = nil,
                       trash: @escaping @Sendable (URL) throws -> URL = TrashService.trash,
                       restore: @escaping @Sendable (TrashEntry) throws -> Void = TrashService.restore) async {
        guard !trashBusy else { return }
        trashBusy = true
        localChangeSerial += 1
        defer {
            trashBusy = false
            localChangeSerial += 1
        }
        var planned = plan
        if let given = plan {
            // 确认框开着期间文件可能被换了：过时就重新计划（C7–C12 审查第 4 条）
            planned = await refreshedPlan(given, action: .trash)
        } else {
            planned = await planUnits(for: [item], action: .trash)
        }
        guard var plan = planned, !plan.cancelled else { return }
        // 只删一半：另一个文件锁定也算受保护，动手前重新看一眼（C16，PR-197）
        plan = excludingLockedPairs(plan)
        guard let unit = plan.units.first else {
            if plan.scope != .whole {
                // 「只删除 …」重新计划后什么都删不了：验不过、受保护（C16，PR-189）
                reportTrashOnlyNothing(plan)
            } else if !plan.protected.isEmpty {
                // 受保护的不删（requestDelete 已经先挡住了；这里是兜底）
                showToast(symbol: "lock", text: protectedNotDeletedText(item),
                          tone: .warning, solid: true, duration: 4)
            }
            return
        }
        // 「只删除 …」（C16）：删之前记下这一项的另一个文件，删完停在它上面
        let partOnly = plan.scope != .whole ? grouping.group(forFile: unit.files[0].item.url) : nil
        let result = await Task.detached(priority: .userInitiated) {
            BatchTrash.run([unit], stop: .init(), trash: trash, restore: restore)
        }.value
        if var moved = result.moved.first {
            moved.unpicked = !wasPicked(moved.files.map(\.item.url) + [moved.shown.url])
            undoHistory.push(.trash(moved))
            // 照片进了废纸篓，它的 .xmp 小文件也一起进（spec S-23）
            for side in moved.files.compactMap(\.sidecar) { sidecars.noteRemoved(side.original) }
            if plan.scope != .whole {
                finishTrashOnly(moved, group: partOnly)
                return
            }
            removeAfterDelete(moved)
            if plan.splitNow.contains(where: { $0.url == unit.shown.url }) {
                // 当场验不过：只删了显示的那个，带撤销（PR-21、PR-22）
                showToast(symbol: "exclamationmark.triangle", text: OpSummary.splitOne(.trash, name: unit.shown.name),
                          detail: String(localized: "撤销"),
                          action: .undoDelete, tone: .warning, solid: true, duration: 4)
            } else {
                // 括号里的附带文件数按真的进了废纸篓的算；没跟上的接在后面说明（PR-253、PR-255）
                let issues = result.companionIssues
                showToast(symbol: "trash", text: OpSummary.withCompanionIssues(OpSummary.trashedOne(plan, companions: moved.extras.count), issues),
                          detail: String(localized: "撤销"),
                          action: .undoDelete, tone: issues.isEmpty ? .normal : .warning, solid: !issues.isEmpty, duration: 4)
            }
            return
        }
        // 动到一半又放不回去：提示框逐个写明每个文件在哪（PR-119）；不进撤销记录
        if !result.stranded.isEmpty {
            presentReports(strandedReports(.trash, result.stranded, plan: plan))
            return
        }
        guard let failure = result.failed.first else { return }
        Log.app.error("移到废纸篓失败 \(item.name, privacy: .public)：\(failure.reason, privacy: .public)")
        // 文件已经不在原处：先按文件夹里的实际情况更新列表（PR-293）
        if failure.kind == .missing { folderDidChange() }
        if let text = OpSummary.failure(.trash, failure, unit: unit) {
            // 一项两个文件：写明是哪个文件、为什么，两个都留在原处 / 已放回（PR-113、PR-117）
            showToast(symbol: failure.problem == .locked ? "lock" : "exclamationmark.triangle", text: text,
                      tone: .warning, solid: true, duration: 4)
        } else {
            // 一个文件：和 0.6 一样
            showToast(symbol: "exclamationmark.triangle",
                      text: String(localized: "无法移到废纸篓：\(failure.reason)", comment: "%@ 是原因：没有权限、这个位置没有废纸篓等（和批量删除用同一套说法），认不出时是系统给出的原因"),
                      duration: 4)
        }
    }

    /// 选片时这些里有没有勾着的。删除、移走之前问，记进撤销记录
    /// 从选片进了大图时看进来之前存下的那份
    func wasPicked(_ urls: [URL]) -> Bool {
        guard let picks = isPicking ? grid.selection : previewSelection?.selection else { return false }
        return urls.contains(where: picks.contains)
    }

    /// 撤销放回的这些都选中。选片时是勾回来，别的勾选不动
    func selectRestored(_ urls: Set<URL>) {
        var state = GridSelection.replace(with: urls, state: grid, items: itemURLs)
        if pickingMode { state.selection.formUnion(grid.selection) }
        setGridSelection(state)
    }

    /// 撤销放回了选片时没勾的：现有的勾选不动，只把焦点移过去（PR-311）
    func focusRestored(_ url: URL) {
        var state = grid
        state.focus = url
        setGridSelection(state, scrollToFocus: true)
    }

    /// 从列表里拿掉删除的这一项（它的全部文件），显示相邻的一个
    private func removeAfterDelete(_ unit: TrashedUnit) {
        let gone = Set(unit.files.map(\.item.url))
        let newAll = allFiles.filter { !gone.contains($0.url) }
        var target = current
        if let cur = current, gone.contains(cur.url) || cur.url == unit.shown.url {
            // 位置和下一张都从眼前的列表 items（排好序、合成过、筛选过）里取，和移动（finishMove）一致。
            // 以前从 allFiles（按名称、没合成）里按 items 的位置取：排序不是名称、合成开着时跳到别的照片
            let oldIndex = items.firstIndex { $0.url == cur.url } ?? currentIndex ?? 0
            let newList = items.filter { !gone.contains($0.url) && $0.url != unit.shown.url }
            target = DeleteSelection.index(afterRemoving: oldIndex, newCount: newList.count).map { newList[$0] }
        }
        forgetMetadata(for: gone)
        replaceFiles(newAll, showing: target)
    }

    /// ⌘Z / 提示条里的“撤销”：把最近删除的那一项从废纸篓放回原处并显示它。
    /// 幻灯片进行中：放回来的按排序回到列表里，当前放的这一张不变（SL-77）
    func undoDelete() async {
        guard case .trash(let unit)? = undoHistory.last, !trashBusy, pendingDelete == nil else { return }
        trashBusy = true
        undoHistory.pop()   // 开始前就拿掉这条记录（v0.8.1 BF2）
        localChangeSerial += 1
        defer {
            trashBusy = false
            localChangeSerial += 1
        }
        let (restore, found) = await Task.detached(priority: .userInitiated) { () -> (BatchTrash.RestoreResult, [MediaItem]) in
            let r = BatchTrash.restore([unit])
            return (r, r.restored.flatMap(\.files).compactMap { FolderScanner.item(at: $0.item.url) })
        }.value
        for entry in unit.files {
            if let side = entry.sidecar, FileManager.default.fileExists(atPath: side.original.path) { sidecars.noteWritten(side.original) }
        }
        if !restore.restored.isEmpty {
            hideToast()
            // 期间换了文件夹：文件已经放回去了，只是不在眼前，不用显示
            // 比较路径而不是 URL：目录 URL 末尾有没有“/”、/tmp 和 /private/tmp 都算同一个
            let here = found.filter { item in
                guard let folder = folderURL else { return false }
                return item.url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path
            }
            if !here.isEmpty {
                let shown = here.first { $0.url == unit.shown.url } ?? here[0]
                replaceFiles(filesInserting(here, removing: Set(here.map(\.url))), showing: slideshowUndoTarget ?? shown)
                // 图标视图：只选中放回的这一项并滚到看得见，和画廊视图切回这一张一致（PR-311，2026-12-08）
                let url = grouping.shownURL(forFile: shown.url)
                if isGrid, items.contains(where: { $0.url == url }) {
                    if isPicking, unit.unpicked { focusRestored(url) } else {
                        selectRestored([url])
                        requestGridScroll(to: url)
                    }
                }
            }
        }
        // 有文件放不回去（PR-142）；只是小文件放不回去也说明（C9，PR-259：不再悄悄跳过）
        if let message = restore.underlying.first ?? restore.problems.first?.rows.first?.reason {
            Log.app.error("撤销删除失败 \(unit.shown.name, privacy: .public)：\(message, privacy: .public)")
            showToast(symbol: "exclamationmark.triangle",
                      text: String(localized: "无法撤销：\(message)", comment: "%@ 是原因"),
                      duration: 4)
        }
    }

    /// 幻灯片进行中撤销（删除、移动、评星、标签）时留在眼前的那一张：当前放的这一张（SL-77）。不跳到放回来的那张，
    /// 随机顺序时放回来的也就不算放过，由 slideshowItemsDidChange 排进还没放的部分（SL-116）。平时是 nil，照 0.6 显示放回来的
    var slideshowUndoTarget: MediaItem? {
        slideshow != nil ? current : nil
    }

    /// 撤销后要显示的那一张（SL-77）：平时是 normal（照 0.6）；幻灯片进行中是当前这一张，它本身被撤销改写了就换成新读到的样子
    func undoShowing(_ normal: MediaItem?, rewritten fresh: MediaItem? = nil) -> MediaItem? {
        guard let keep = slideshowUndoTarget else { return normal }
        if let fresh, fresh.url == keep.url { return fresh }
        return keep
    }

    /// 菜单“编辑 › 撤销”：主窗口在前时撤销删除；设置窗口在前时交给输入框自己的撤销
    func undoFromMenu() {
        if mainWindowIsKey {
            Task { await undoLast() }
        } else {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        }
    }

    func redoFromMenu() {
        if !mainWindowIsKey { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
    }
}
