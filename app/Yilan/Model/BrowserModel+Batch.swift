import AppKit
import SwiftUI

/// 批量确认框里要显示的内容（spec X3-02）。v0.7 起带着这次要执行的那一份计划（OpPlan）：
/// 确认框里的项数、文件数、受保护数、拆开数和确认后实际动的一定一致（技术方案第四部分 3.10）
struct BatchDeleteRequest: Equatable {
    enum Scope: Equatable { case some, wholeFolder, wholeFilter }

    /// 确认后执行的就是它
    let plan: OpPlan
    let scope: Scope

    init(plan: OpPlan, scope: Scope) {
        self.plan = plan
        self.scope = scope
    }

    /// 真正会删的项（显示文件）
    var items: [MediaItem] { plan.units.map(\.shown) }
    /// 选中的里面受保护、这次不删的（LK3）
    var protectedItems: [MediaItem] { plan.protected }

    /// 红色数字：项数（PR-133）
    var count: Int { plan.units.count }
    var videos: Int { items.filter { $0.kind == .video }.count }
    /// 叠放的前三张（按列表顺序）
    var preview: [MediaItem] { Array(items.prefix(3)) }

    /// 批量只删除 RAW（C16，PR-193 至 PR-198）：计划按「只动另一个文件」展开，每一项只有 RAW 一个文件
    var rawOnly: Bool { plan.scope != .whole }

    /// 「将 3 项（5 个文件）移到废纸篓？」；没有合成的项时没有括号（PR-129、PR-131、PR-132）。
    /// 批量只删除 RAW：「将 5 个 RAW 文件移到废纸篓？」（PR-194）
    var title: String {
        if rawOnly { return OpSummary.rawOnlyTitle(count) }
        return OpSummary.batchTitle(scope: scope, units: count, files: plan.mediaFileCount, companions: plan.companionCount)
    }

    /// 红色的确认按钮：「移到废纸篓」，批量只删除 RAW 时「只删除 RAW」（PR-198）
    var confirmTitle: String {
        rawOnly ? String(localized: "只删除 RAW", comment: "菜单项（PR-177）") : String(localized: "移到废纸篓")
    }

    /// 确认框宽度：批量只删除 RAW 宽 320（PR-194），其余同 0.6
    var width: CGFloat { rawOnly ? 320 : 300 }

    /// 有受保护的被留下时，正文下面的说明（TX-N05；受保护的里面有视频时 TX-N10）
    var protectedNote: String? {
        guard !protectedItems.isEmpty else { return nil }
        let selected = items.count + protectedItems.count
        return protectedItems.contains { $0.kind == .video }
            ? String(localized: "选中了 \(selected) 项，其中 \(protectedItems.count) 项受保护，不会删除。", comment: "批量删除确认框说明（TX-N10）")
            : String(localized: "选中了 \(selected) 项，其中 \(protectedItems.count) 张是受保护的照片，不会删除。", comment: "批量删除确认框说明（TX-N05）")
    }

    /// 说明块（PR-134）：受保护的 → 不是同一张照片所以拆开的 → 两个文件的 → 附带文件的（C18，PR-257）。图标、文字
    var notes: [(symbol: String, text: String)] {
        if rawOnly {
            return OpSummary.rawOnlyNotes(protected: plan.protected.count, split: plan.splitNow.count, others: plan.notApplicable.count)
        }
        var notes: [(String, String)] = []
        if let note = protectedNote { notes.append(("lock", note)) }
        if let note = OpSummary.splitNote(plan.splitNow.count) { notes.append(("rectangle.split.2x1", note)) }
        let pairs = plan.units.filter { $0.files.count > 1 }
        if let note = OpSummary.pairsNote(rawPlusJPEG: pairs.filter { $0.kind == .rawPlusJPEG }.count,
                                          live: pairs.filter { $0.kind == .livePhoto }.count) {
            notes.append(("doc", note))
        }
        if let note = OpSummary.companionNote(count: plan.companionCount, extensions: OpSummary.companionExtensions(plan.units), batch: true) {
            notes.append(("video", note))
        }
        return notes
    }

    var message: String {
        if rawOnly { return OpSummary.rawOnlyMessage(kept: count, heif: items.contains(where: PairSummary.isHEIF)) }
        let body = String(localized: "可以在废纸篓里恢复，\n删除后按 ⌘Z 可以一次全部撤销。", comment: "批量删除确认框正文；「恢复，」后固定换行，同单张确认框")
        guard videos > 0 else { return body }
        return String(localized: "其中有 \(videos) 个视频。", comment: "批量删除确认框正文的前缀；%lld 是数量") + body
    }

    static func == (a: BatchDeleteRequest, b: BatchDeleteRequest) -> Bool { a.plan == b.plan && a.scope == b.scope }
}

/// 已经处理了几个。单独放在一个对象里，只有进度条自己看它：
/// 如果把这个数放进浏览模型，每变一次整个窗口和菜单栏都要重算一遍（几万个文件时一次要上百毫秒），
/// 主线程被占满，「停止」的点击排不上（界面验证时点了停止还会多移走几千个）
@MainActor @Observable
final class BatchCounter {
    var done = 0
}

/// 批量操作的进度（spec X3-07）
struct BatchProgress: Equatable {
    enum Kind: Equatable { case trash, copy, move }
    var kind: Kind
    var total: Int
    /// 超过 1 秒还没做完才显示进度条
    var visible = false
    var stopping = false

    var title: String {
        switch kind {
        case .trash: String(localized: "正在移到废纸篓")
        case .copy: String(localized: "正在复制")
        case .move: String(localized: "正在移动")
        }
    }
}

/// 批量操作结束后的提示框（spec X3-12、X3-14、X3-17）
struct BatchReport: Equatable {
    enum Action: Equatable {
        /// 在访达里选中这些文件
        case reveal([URL])
        case openTrash
    }

    var title: String
    var message: String?
    /// 文件名、原因；最多 5 行
    var rows: [BatchTrash.Failure]
    /// 没列出来的还有几个
    var more: Int
    var actionTitle: String
    var action: Action

    static func make(title: String, message: String?, failures: [BatchTrash.Failure], actionTitle: String, action: Action) -> BatchReport {
        // 最多 5 行；更多时前 4 行加一行「还有 N 个」
        let shown = failures.count > 5 ? Array(failures.prefix(4)) : failures
        return BatchReport(title: title, message: message, rows: shown, more: failures.count - shown.count,
                           actionTitle: actionTitle, action: action)
    }
}

/// 这一版新增的多项提示框（技术方案第四部分 3.10）：批量里不止一项放不回去（PR-123）、撤销时不止一项放不回去（PR-308）、
/// 回退时没能删掉的副本。前 5 行 + 「还有 N 个」（N ≥ 1 时才有这一行），即最多 6 行；0.6 的 BatchReport「前 4 行 + 1 行」不动，两种截断并存是有意的
struct ItemListReport: Equatable {
    struct Row: Equatable {
        /// 文件名
        let name: String
        /// 现在在哪，或者为什么放不回去
        let detail: String
    }

    var title: String
    var message: String
    /// 正文后面加粗的一句（「文件都还在，没有丢失。」）；没有时 nil
    var emphasis: String?
    /// 最多 5 行
    var rows: [Row]
    /// 没列出来的个数
    var more: Int
    var actionTitle: String
    var action: BatchReport.Action

    static func make(title: String, message: String, emphasis: String? = nil, rows: [Row],
                     actionTitle: String, action: BatchReport.Action) -> ItemListReport {
        let shown = Array(rows.prefix(5))
        return ItemListReport(title: title, message: message, emphasis: emphasis, rows: shown, more: rows.count - shown.count,
                              actionTitle: actionTitle, action: action)
    }
}

/// 排着队的提示框：一次只显示一个，关掉一个再出下一个（例如一批里既有失败的、又有放不回去的）
enum QueuedReport: Equatable {
    case batch(BatchReport)
    case list(ItemListReport)
    case stranded(OpSummary.Stranded)
}

/// 批量操作（spec 第 6、7 节）
extension BrowserModel {
    /// 正在批量移到废纸篓、复制或移动（spec X3-08）：这期间别的操作都不响应
    var batchRunning: Bool { batchProgress != nil }

    var canBatchDelete: Bool {
        isMultiSelection && !batchRunning && !trashBusy && !pairCheckRunning && pendingDelete == nil && pendingBatchDelete == nil && mainWindowIsKey
    }

    /// 确认框、结束提示框开着：只有回车和 Esc 起作用（spec X3-03、X3-04）；v0.7 加上多项提示框、放不回去的提示框（MN-33），
    /// 以及常用文件夹超过 20 项的确认框（D4-1，TF-63、TF-64）；v0.8 加上新建文件夹的对话框和它的失败提示框（NF-05、MN-16）
    var batchModalOpen: Bool {
        pendingBatchDelete != nil || batchReport != nil || itemListReport != nil || strandedAlert != nil || pendingFavoriteTransfer != nil
            || folderDialogOpen
    }

    // MARK: - 移到废纸篓（spec X3）

    /// 多选时按 ⌫、选「将 N 项移到废纸篓」：一定先确认，不管「删除前确认」设置（spec X3-01）。
    /// 弹框之前先经 planUnits 整批核对（PR-23）：都验明过的当场就弹；有没验明的先当场验（可能显示「正在核对…」，Esc 取消）
    func requestBatchDelete() {
        guard canBatchDelete else { return }
        let all = selectedItems
        guard all.count > 1 else { return }
        if let plan = planUnitsIfReady(for: all, action: .trash) {
            showBatchDeleteConfirm(plan)
            return
        }
        trashBusy = true
        Task {
            let plan = await planUnits(for: all, action: .trash)
            trashBusy = false
            // 核对中途按了 Esc：不弹确认框、不动文件、选中不变（PR-24）
            guard !plan.cancelled else { return }
            showBatchDeleteConfirm(plan)
        }
    }

    /// 按计划弹确认框。受保护的不删：确认框写明留下几项；全是受保护的时不弹框，直接说明（LK3，缩小后的范围）
    private func showBatchDeleteConfirm(_ plan: OpPlan) {
        let kept = plan.protected
        guard !plan.units.isEmpty else {
            if !kept.isEmpty {
                showToast(symbol: "lock", text: String(localized: "这 \(kept.count) 项都受保护，没有删除。先在访达的“显示简介”里取消“已锁定”。",
                                                       comment: "批量删除时选中的全是受保护的"),
                          tone: .warning, solid: true, duration: 4)
            }
            return
        }
        var scope = BatchDeleteRequest.Scope.some
        // 「全部」的写法只在这次要删的正好是眼前列表的全部时用（LK3-06）
        if kept.isEmpty, plan.units.count == items.count {
            scope = browseFilter.isActive || filter != .all ? .wholeFilter : .wholeFolder
        }
        withAnimation(.easeOut(duration: 0.15)) {
            pendingBatchDelete = BatchDeleteRequest(plan: plan, scope: scope)
        }
    }

    /// 确认框：取消（Esc）。没有任何文件被移动，选择不变（spec X3-05）；已经拆开的保持拆开（PR-198）
    func cancelBatchDelete() {
        withAnimation(.easeOut(duration: 0.12)) { pendingBatchDelete = nil }
    }

    /// 确认框：移到废纸篓（回车）。执行的就是确认框里的那一份计划
    func confirmBatchDelete() {
        guard let request = pendingBatchDelete else { return }
        withAnimation(.easeOut(duration: 0.12)) { pendingBatchDelete = nil }
        Task { await performBatchDelete(plan: request.plan) }
    }

    /// 进度条上的「停止」：正在处理的那一个做完后停下（spec X3-11）
    func stopBatch() {
        batchStop?.stop()
        batchProgress?.stopping = true
    }

    /// trash：测试里换成会失败的版本。先经 planUnits 展开成项（v0.7 C3），整批交给 BatchTrash.run
    func performBatchDelete(_ targets: [MediaItem], kept: [MediaItem] = [],
                            trash: @escaping @Sendable (URL) throws -> URL = TrashService.trash,
                            restore: @escaping @Sendable (TrashEntry) throws -> Void = TrashService.restore) async {
        guard !batchRunning, !trashBusy, !targets.isEmpty else { return }
        // 先占住：planUnits 之后才进后台，期间不让第二个删除叠进来
        trashBusy = true
        var plan = await planUnits(for: targets, action: .trash)
        trashBusy = false
        guard !plan.cancelled else { return }
        // 受保护的由 planUnits 排除（requestBatchDelete 已经先筛过，这里是兜底），和调用方传进来的一起算
        plan.protected = kept + plan.protected.filter { p in !kept.contains { $0.url == p.url } }
        await performBatchDelete(plan: plan, trash: trash, restore: restore)
    }

    /// 按计划整批移到废纸篓（确认框确认后走这里：执行的就是确认框里的那一份）
    func performBatchDelete(plan given: OpPlan, trash: @escaping @Sendable (URL) throws -> URL = TrashService.trash,
                            restore: @escaping @Sendable (TrashEntry) throws -> Void = TrashService.restore) async {
        guard !batchRunning, !trashBusy else { return }
        // 确认框开着期间文件可能被换了：过时就重新计划（C7–C12 审查第 4 条）
        trashBusy = true
        var plan = await refreshedPlan(given, action: .trash)
        trashBusy = false
        guard !plan.cancelled else { return }
        // 批量只删除 RAW：JPEG 锁定也算受保护，动手前重新看一眼（C16，PR-197）
        plan = excludingLockedPairs(plan)
        let kept = plan.protected
        let units = plan.units
        guard !units.isEmpty else {
            // 批量只删除 RAW 重新计划后一个可删的都没有（PR-199、PR-200）
            if plan.scope != .whole {
                reportRawOnlyNothing(plan)
            } else if !kept.isEmpty {
                showToast(symbol: "lock", text: String(localized: "这 \(kept.count) 项都受保护，没有删除。先在访达的“显示简介”里取消“已锁定”。",
                                                       comment: "批量删除时选中的全是受保护的"),
                          tone: .warning, solid: true, duration: 4)
            }
            return
        }
        let stop = BatchTrash.StopFlag()
        batchStop = stop
        batchCounter.done = 0
        // 进度按项数（PR-290）
        batchProgress = BatchProgress(kind: .trash, total: units.count)
        // 进行中暂停对文件夹变化的自动刷新（spec X3-09）
        trashBusy = true
        localChangeSerial += 1
        let reveal = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, batchProgress != nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { batchProgress?.visible = true }
        }
        let throttle = ProgressThrottle(total: units.count)
        let result = await Task.detached(priority: .userInitiated) {
            BatchTrash.run(units, stop: stop, trash: trash, restore: restore, progress: { [weak self] done in
                guard throttle.shouldReport(done) else { return }
                Task { @MainActor in self?.batchCounter.done = done }
            })
        }.value
        reveal.cancel()
        batchStop = nil
        withAnimation(.easeOut(duration: 0.2)) { batchProgress = nil }
        trashBusy = false
        localChangeSerial += 1
        finishBatchDelete(result, plan: plan)
        batchDidEnd()
    }

    private func finishBatchDelete(_ result: BatchTrash.Result, plan: OpPlan) {
        let moved = result.moved
        let kept = plan.protected
        // 批量只删除 RAW：JPEG 都留着，这些项变成单独的 JPEG、仍然选中，焦点不动（PR-201）
        let rawOnly = plan.scope != .whole
        if !moved.isEmpty {
            undoHistory.push(.trashBatch(moved))
            for side in moved.flatMap(\.files).compactMap(\.sidecar) { sidecars.noteRemoved(side.original) }
            let gone = Set(moved.flatMap(\.files).map(\.item.url))
            // 焦点落在第一张被删文件原来的位置上现在的那一张（spec X3-10）
            if isGrid, !rawOnly, let first = items.first(where: { gone.contains($0.url) || $0.url == moved.first?.shown.url }) { grid.focus = first.url }
            forgetMetadata(for: gone)
            // 列表一次性更新：被移走的格子同时消失（spec X3-09）；选中集合里移走的自动去掉，移不走和没动的保持选中
            replaceFiles(allFiles.filter { !gone.contains($0.url) }, showing: isGrid ? nil : current)
        }
        // 没移成的项，每项一行（PR-135：一项算一行，出问题的那个文件和原因）
        let failures = result.failed.map(\.asFailure)
        var reports: [QueuedReport] = []
        if !failures.isEmpty {
            for f in failures { Log.app.error("移到废纸篓失败 \(f.item.name, privacy: .public)：\(f.reason, privacy: .public)") }
            let title = moved.isEmpty && result.stranded.isEmpty
                ? String(localized: "这 \(failures.count) 项无法移到废纸篓", comment: "批量删除全部失败的提示框标题；%lld 是数量")
                : String(localized: "有 \(failures.count) 项无法移到废纸篓", comment: "批量删除部分失败的提示框标题；%lld 是数量")
            let message = moved.isEmpty ? nil
                : String(localized: "其余 \(moved.count) 项已经移到废纸篓，按 ⌘Z 可以撤销。", comment: "批量删除部分失败的提示框正文；%lld 是数量")
            reports.append(.batch(.make(title: title, message: message, failures: failures,
                                        actionTitle: String(localized: "在访达中显示"), action: .reveal(failures.map(\.item.url)))))
        }
        // 动到一半又放不回去的：一项一个提示框，不止一项时整批只出一个（PR-119、PR-123）
        reports += strandedReports(.trash, result.stranded, plan: plan)
        // 相机附带文件没跟上（PR-253）：有别的提示框时另列一个，否则接在提示条后面
        let issues = result.companionIssues
        if !reports.isEmpty, !issues.isEmpty { reports.append(.list(OpSummary.companionIssueList(issues))) }
        let extras = moved.reduce(0) { $0 + $1.extras.count }
        if !reports.isEmpty {
            presentReports(reports)
        } else if !result.untouched.isEmpty {
            showToast(symbol: "stop.circle",
                      text: OpSummary.withCompanionIssues(String(localized: "已停止：\(moved.count) 项已移到废纸篓，\(result.untouched.count) 项没有移动", comment: "批量删除被停止后的提示条"), issues),
                      detail: moved.isEmpty ? nil : String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接"),
                      action: moved.isEmpty ? nil : .undoDelete, duration: 4)
        } else if !moved.isEmpty, rawOnly {
            // 「已将 6 个 RAW 移到废纸篓，留下 6 个 JPEG」，有跳过接「，跳过 1 项」（PR-202）
            let text = OpSummary.rawOnlyDone(raws: moved.count, kept: moved.count, heif: moved.contains { PairSummary.isHEIF($0.shown) },
                                             skipped: plan.protected.count + plan.splitNow.count + plan.droppedOnRefresh.count)
            showToast(symbol: "trash", text: text,
                      detail: String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接"), action: .undoDelete, duration: 4)
        } else if !moved.isEmpty {
            let files = moved.reduce(0) { $0 + $1.files.count }
            showToast(symbol: "trash", text: OpSummary.withCompanionIssues(OpSummary.trashed(units: moved.count, files: files, companions: extras, kept: kept), issues),
                      detail: String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接"), action: .undoDelete,
                      tone: issues.isEmpty ? .normal : .warning, solid: !issues.isEmpty, duration: 4)
        }
    }

    // MARK: - 放不回去、多项提示框（C8，PR-119 至 PR-123）

    /// 放不回去的项要出的提示框：一项 → StrandedAlert；不止一项 → 一个多项提示框
    func strandedReports(_ op: OpSummary.Op, _ stranded: [StrandedUnit], plan: OpPlan, folder: URL? = nil) -> [QueuedReport] {
        guard !stranded.isEmpty else { return [] }
        for s in stranded {
            let places = s.locations.map { "\($0.file.lastPathComponent)=\($0.place)" }.joined(separator: ", ")
            Log.app.error("一项没能全部放回 \(s.shown.name, privacy: .public)：\(s.reason, privacy: .public)；\(places, privacy: .public)")
        }
        var reports: [QueuedReport]
        if stranded.count == 1, let one = stranded.first {
            let kind = plan.units.first { $0.shown.url == one.shown.url }?.kind
            reports = [.stranded(OpSummary.stranded(op, one, kind: kind, folder: folder))]
        } else {
            reports = [.list(OpSummary.strandedList(op, stranded))]
        }
        // 回退时没能删掉的副本也要报出来（放不回去的提示框里已经逐行列了它们）
        return reports
    }

    /// 出提示框：现在没有提示框开着就出第一个，其余排队，关掉一个再出下一个
    func presentReports(_ reports: [QueuedReport]) {
        queuedReports += reports
        // 放不回去的：提示框关掉后按文件夹里实际剩下的文件显示（PR-122）
        if reports.contains(where: { if case .stranded = $0 { true } else if case .list = $0 { true } else { false } }) {
            refreshAfterReports = true
        }
        showNextReport()
    }

    private func showNextReport() {
        guard batchReport == nil, itemListReport == nil, strandedAlert == nil, !queuedReports.isEmpty else { return }
        let next = queuedReports.removeFirst()
        withAnimation(.easeOut(duration: 0.15)) {
            switch next {
            case .batch(let report): batchReport = report
            case .list(let report): itemListReport = report
            case .stranded(let alert): strandedAlert = alert
            }
        }
    }

    /// 一个提示框关掉了：出下一个；都关完了、有放不回去的，重扫一遍文件夹（PR-122）
    private func reportDismissed() {
        showNextReport()
        guard batchReport == nil, itemListReport == nil, strandedAlert == nil, refreshAfterReports else { return }
        refreshAfterReports = false
        folderDidChange()
    }

    /// 多项提示框的按钮：「好」关掉；「打开废纸篓」「在访达中显示」做了也关掉（同 0.6 的 BatchReportAlert）
    func dismissItemListReport(performAction: Bool) {
        guard let report = itemListReport else { return }
        withAnimation(.easeOut(duration: 0.12)) { itemListReport = nil }
        if performAction { performReportAction(report.action) }
        reportDismissed()
    }

    /// 放不回去的提示框：「好」关掉（回车、Esc 都是它）；次要按钮做了不关框（PR-120、PR-121）
    func strandedAlertAction() {
        guard let alert = strandedAlert else { return }
        performReportAction(alert.action)
    }

    func dismissStrandedAlert() {
        guard strandedAlert != nil else { return }
        withAnimation(.easeOut(duration: 0.12)) { strandedAlert = nil }
        reportDismissed()
    }

    /// 提示框的次要按钮：在访达里选中这些文件（还在的），或者打开废纸篓
    func performReportAction(_ action: BatchReport.Action) {
        switch action {
        case .reveal(let urls):
            let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            if !existing.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(existing) }
        case .openTrash:
            if let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first { NSWorkspace.shared.open(trash) }
        }
    }

    /// 提示框的按钮
    func dismissBatchReport(performAction: Bool) {
        guard let report = batchReport else { return }
        withAnimation(.easeOut(duration: 0.12)) { batchReport = nil }
        defer { reportDismissed() }
        guard performAction else { return }
        switch report.action {
        case .reveal(let urls):
            let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            if !existing.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(existing) }
        case .openTrash:
            if let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first { NSWorkspace.shared.open(trash) }
        }
    }

    /// ⌘Z：把这一批实际移走的文件和小文件全部放回原位（spec X3-16、X3-17）
    func undoBatchTrash(_ entries: [TrashedUnit]) async {
        guard !trashBusy, !batchRunning, pendingDelete == nil else { return }
        trashBusy = true
        localChangeSerial += 1
        let result = await Task.detached(priority: .userInitiated) { () -> (BatchTrash.RestoreResult, [MediaItem]) in
            let r = BatchTrash.restore(entries)
            return (r, r.restored.flatMap(\.files).compactMap { FolderScanner.item(at: $0.item.url) })
        }.value
        trashBusy = false
        localChangeSerial += 1
        // 这条记录用完：放不回的也不能再撤销一次
        undoHistory.pop()
        hideToast()
        let (restore, found) = result
        for entry in restore.restored.flatMap(\.files) {
            if let side = entry.sidecar, FileManager.default.fileExists(atPath: side.original.path) { sidecars.noteWritten(side.original) }
        }
        // 期间换了文件夹：文件已经放回去了，只是不在眼前
        let here = found.filter { item in
            guard let folder = folderURL else { return false }
            return item.url.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path
        }
        if !here.isEmpty {
            let urls = Set(here.map(\.url))
            let newAll = filesInserting(here, removing: urls)
            if let keep = slideshowUndoTarget {
                // 幻灯片进行中：当前放的这一张不变（SL-77）
                replaceFiles(newAll, showing: keep)
            } else if isGrid {
                replaceFiles(newAll, showing: nil)
                // 放回的文件全部选中，第一张滚到可见。放回来的 RAW 又合进了一项（批量只删 RAW 的撤销，PR-204）：选中显示的那个
                let visible = Set(itemURLs).intersection(Set(urls.map { grouping.shownURL(forFile: $0) }))
                setGridSelection(GridSelection.replace(with: visible, state: grid, items: itemURLs))
                if let first = items.first(where: { visible.contains($0.url) }) { requestGridScroll(to: first.url) }
            } else {
                replaceFiles(newAll, showing: Self.firstByName(here))
                showFirstInList(of: here)
            }
        }
        if reportUndoProblems(restore.problems, trash: true) {
            // 有两个文件的项、或者小文件放不回去：按 PR-142 / PR-308（C9）
        } else if restore.failed.isEmpty {
            if !restore.restored.isEmpty {
                showToast(symbol: "arrow.uturn.backward", text: String(localized: "已放回 \(restore.restored.count) 项", comment: "撤销批量删除后的提示条；%lld 是数量"), duration: 2.5)
            }
        } else {
            for f in restore.failed { Log.app.error("放回失败 \(f.item.name, privacy: .public)：\(f.reason, privacy: .public)") }
            withAnimation(.easeOut(duration: 0.15)) {
                batchReport = .make(title: String(localized: "有 \(restore.failed.count) 项无法放回原位", comment: "撤销批量删除部分失败的提示框标题；%lld 是数量"),
                                    message: restore.restored.isEmpty ? nil
                                        : String(localized: "其余 \(restore.restored.count) 项已经放回，现在处于选中。", comment: "撤销批量删除部分失败的提示框正文；%lld 是数量"),
                                    failures: restore.failed, actionTitle: String(localized: "打开废纸篓"), action: .openTrash)
            }
        }
    }

    /// 撤销时有文件放不回去（C9）。放不回去的全是一个文件的项、又没有小文件放不回去：返回 false，照 0.6 的提示框（PR-39、PR-40）。
    /// 否则：只有一项 → 警告条「无法撤销：原因」（PR-142、PR-259）；不止一项 → 一个多项提示框，每个放不回去的文件一行（PR-308、TF-94）
    func reportUndoProblems(_ problems: [UndoProblem], trash: Bool) -> Bool {
        guard problems.contains(where: \.beyond06) else { return false }
        for p in problems {
            for row in p.rows { Log.app.error("撤销时放不回去 \(row.name, privacy: .public)：\(row.reason, privacy: .public)") }
        }
        if problems.count == 1, let reason = problems.first?.rows.first?.reason {
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法撤销：\(reason)", comment: "%@ 是原因"),
                      tone: .warning, solid: true, duration: 4)
            return true
        }
        let rows = problems.flatMap(\.rows)
        let first = problems.first?.rows.first?.now
        presentReports([.list(ItemListReport.make(
            title: String(localized: "有 \(problems.count) 项无法放回原位", comment: "撤销批量删除部分失败的提示框标题；%lld 是数量"),
            message: String(localized: "其余的已经放回原位。下面这些留在现在的位置，没有丢失。", comment: "撤销时不止一项放不回去的提示框正文（PR-308）"),
            rows: rows.map { ItemListReport.Row(name: $0.name, detail: $0.reason) },
            actionTitle: trash ? String(localized: "打开废纸篓") : String(localized: "在访达中显示"),
            action: trash ? .openTrash : .reveal(first.map { [$0] } ?? [])))])
        return true
    }

    /// 一批做完：如果用户在这期间要求退出，现在放行（spec X3-08）
    func batchDidEnd() {
        if terminateAfterBatch {
            terminateAfterBatch = false
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    // MARK: - 后面几步补上

    /// 在空白处点右键（spec M5-01）：选择不变。v0.7 MN-30：「全选」那一组下面加「排序方式 ▸」「幻灯片播放 ⇧⌘F」（ST-15、SL-08），
    /// 其余 0.6 的各项一项不少、顺序不变
    func showGridBlankMenu() {
        ContextMenuPresenter.show(entries: gridBlankMenuEntries())
    }

    /// 空白处右键菜单的各项（测试也读它）；不能弹的时候是空的
    func gridBlankMenuEntries() -> [ContextMenuPresenter.Entry] {
        guard canShowGridMenu, hasOpenedFolder else { return [] }
        let slideshow = slideshowMenuItem()
        var entries: [ContextMenuPresenter.Entry] = [
            .init(title: String(localized: "全选"), shortcut: MenuShortcut(key: "a", command: true), enabled: !items.isEmpty) { [weak self] in self?.selectAllInGrid() },
            .separator,
            // 子菜单和筛选面板底部「排序」、菜单栏「显示 › 排序方式」是同一份（ST-17）
            .init(title: Self.sortMenuTitle, enabled: canChangeSort, submenu: sortMenuItems()) { [weak self] in self?.perform($0) },
            // 空白处没有点在哪一项上：起点按 SL-12（选中的、有焦点的、第一项）
            .init(title: slideshow.title, shortcut: slideshow.shortcut, enabled: slideshow.enabled) { [weak self] in self?.perform(.toggleSlideshow) },
            .separator,
            // 当前视图打勾，键只标在另一项上（G 是默认，跟着按键数据变，KC-139、KC-144）
            .init(title: String(localized: "画廊视图"), shortcut: menuShortcut(.viewToggleMode), enabled: canSwitchView) { [weak self] in self?.setViewMode(.gallery) },
            .init(title: String(localized: "图标视图"), checked: true) {},
            .separator,
            .init(title: String(localized: "放大缩略图"), shortcut: menuShortcut(.zoomIn), enabled: gridSize != GridSize.allCases.last) { [weak self] in self?.stepGridSize(larger: true) },
            .init(title: String(localized: "缩小缩略图"), shortcut: menuShortcut(.zoomOut), enabled: gridSize != GridSize.allCases.first) { [weak self] in self?.stepGridSize(larger: false) },
        ]
        if let folder = folderURL {
            entries += [.separator, .init(title: String(localized: "在访达中显示“\(folder.lastPathComponent)”", comment: "空白处右键菜单；%@ 是文件夹名")) {
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }]
        }
        return entries
    }

    /// 把选中的文件拖出窗口（spec X8）：被拖的没选中时先改为只选中它；拖出去是拷贝，原文件不动，不带 .xmp
    func beginGridDrag(_ item: MediaItem, event: NSEvent, from view: NSView) {
        guard isGrid, !batchRunning, !batchModalOpen, pendingDelete == nil else { return }
        if !grid.selection.contains(item.url) { gridClick(item.url, command: false, shift: false) }
        let files = selectedItems.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !files.isEmpty else { return }
        // 被拖的那一张排最前，鼠标带着它和另外两张叠在一起（spec X8-02）
        let ordered = [item] + files.filter { $0 != item }
        let origin = view.convert(event.locationInWindow, from: nil)
        let dragItems = ordered.enumerated().map { index, file -> NSDraggingItem in
            let dragItem = NSDraggingItem(pasteboardWriter: file.url as NSURL)
            let size = CGSize(width: 96, height: 64)
            let offset = CGFloat(min(index, 2)) * 6
            let frame = CGRect(x: origin.x - size.width / 2 + offset, y: origin.y - size.height / 2 + offset, width: size.width, height: size.height)
            if index < 3, let image = ThumbnailStore.shared.cached(file)?.image {
                dragItem.setDraggingFrame(frame, contents: NSImage(cgImage: image, size: size))
            } else {
                dragItem.setDraggingFrame(frame, contents: nil)
            }
            return dragItem
        }
        gridDragging = Set(files.map(\.url))
        let source = GridDragSource { [weak self] in self?.gridDragging = [] }
        gridDragSource = source
        let session = view.beginDraggingSession(with: dragItems, event: event, source: source)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .stack
    }

    // MARK: - 批量评星（spec X7）

    /// 多选时按 1–5 / 0：选中的项全部设成这个星级（v0.7 起视频一起打，VR-21），已经是这个星级的不动（spec X7-01）。
    /// v0.7 C10：经 planUnits 展开成文件，RAW + JPEG 两个文件都写、实况照片只写照片（PR-161）；
    /// 有还没验明的一对时先核对再改界面、排写入（PR-23，超过 0.5 秒显示「正在核对…」，Esc 取消）
    func rateSelection(_ value: Int) {
        guard isMultiSelection, !batchRunning, !batchModalOpen, !pairCheckRunning, pendingDelete == nil, edit == nil else { return }
        let photos = selectedItems.filter(RatingFileIO.isRatable)
        guard !photos.isEmpty else { return }
        dismissHint(.shortcutsChanged)
        // 整个位置不可写：一张都不改（spec X7-04、v0.3 S-14）
        guard folderWritable else {
            let changing = photos.filter { item in ratedFiles(of: item).contains { (ratings[$0.url] ?? 0) != value } }
            showBatchRatingFailure(changing.isEmpty ? photos.count : changing.count)
            return
        }
        let ready = planRatingIfReady(for: photos)
        // 星级都读到了才当场写；有没读到的先在后台读，免得旧值按 0 记（C7–C12 审查第 3 条）
        if let plan = ready, !plan.units.contains(where: { $0.files.contains { ratings[$0.item.url] == nil } }) {
            applyBatchRating(value, plan: plan)
            return
        }
        // 等写完的测试、退出前的等待都算上这一次（排上写入后才减）；排上之前不接 ⌘Z（审查第 1 条）
        pendingRatingWrites += 1
        ratingPlansPending += 1
        let folder = folderURL
        let cancels = pairCheckCancels
        let previous = ratingPlanChain
        ratingPlanChain = Task {
            // 前面还有没排上写入的打星：等它，按按键的顺序写（审查第 2 条）
            await previous?.value
            var plan = ready
            if pairCheckCancels != cancels {
                plan = OpPlan(cancelled: true)
            } else if plan == nil || previous != nil {
                plan = await planUnits(for: photos, action: .rate)
            }
            if pairCheckCancels != cancels { plan?.cancelled = true }
            if let plan, !plan.cancelled, folderURL == folder {
                await loadRatingsInBackground(plan.units.flatMap { $0.files.map(\.item) })
            }
            pendingRatingWrites = max(0, pendingRatingWrites - 1)
            ratingPlansPending = max(0, ratingPlansPending - 1)
            guard let plan, !plan.cancelled, folderURL == folder else { return }
            applyBatchRating(value, plan: plan)
        }
    }

    /// 计划好了：每个文件一条撤销记录（整批一条），提示条里的数量是项数（PR-161）
    private func applyBatchRating(_ value: Int, plan: OpPlan) {
        var changes: [RatingChange] = []
        var changedUnits = 0
        for unit in plan.units {
            let mine = unit.files.compactMap { file -> RatingChange? in
                let old = ratings[file.item.url] ?? 0
                return old == value ? nil : RatingChange(item: file.item, old: old, new: value)
            }
            if !mine.isEmpty { changedUnits += 1 }
            changes += mine
        }
        // 闪现和提示写实际改动的项数；一项都不用改时写选中的项数
        let shown = changedUnits == 0 ? plan.units.count : changedUnits
        flash(value, count: shown)
        if !changes.isEmpty {
            serial += 1
            let id = serial
            // 整批一条撤销记录（spec X7-03）
            undoHistory.push(.ratingBatch(RatingBatchUndo(id: id, changes: changes)))
            ratingBatches[id] = RatingBatchProgress(pending: changes.count)
            for change in changes { writeRating(value, file: change.item, batch: id) }
            // 一起刷新一次结果列表：不再符合筛选条件的全部暂留（spec X7-05）
            ratingsDidChange()
        }
        // 选中的可能有图片也有视频，写「项」（VR-21）；当场验不过拆开的接半句（PR-26）
        let rated = String(localized: "已给 \(shown) 项评 \(value) 星", comment: "批量评星后的提示条：项数、星级")
        let text = plan.splitNow.isEmpty ? rated : OpSummary.endSentence(rated + OpSummary.splitClause(plan.splitNow.count))   // 多句收尾（CW-33）
        showToast(symbol: "star", text: text,
                  detail: changes.isEmpty ? nil : String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接"),
                  action: changes.isEmpty ? nil : .undo, duration: 4)
    }

    /// 批量评星里一个文件写完了（成功、失败或被后来的评星取代）。整批写完后：没写成的从撤销记录里拿掉，
    /// 给一句汇总提示（spec X7-04）。失败的文件界面上的星级由 writeFinished 恢复原状
    func batchRatingWriteFinished(_ id: Int, item: MediaItem, outcome: RatingWriter.Outcome, owned: Bool) {
        guard var progress = ratingBatches[id] else { return }
        progress.pending -= 1
        if case .failed(let error) = outcome {
            progress.failed.insert(item.url)
            // 文件已经不在了：不算「无法保存」，只是撤销时不用管它
            if error != .vanished { progress.reported.insert(item.url) }
        }
        guard progress.pending <= 0 else {
            ratingBatches[id] = progress
            return
        }
        ratingBatches[id] = nil
        guard !progress.failed.isEmpty else { return }
        undoHistory.dropFromRatingBatch(id, urls: progress.failed)
        // 按项数说（一项的两个文件都没写上算一项，PR-161）
        let items = Set(progress.reported.map { grouping.shownURL(forFile: $0) })
        if owned, !items.isEmpty { showBatchRatingFailure(items.count) }
    }

    /// 「有 N 项的星级无法保存：此位置不可写」（spec X7-04；v0.7 起视频一起打，「张」改成「项」）
    private func showBatchRatingFailure(_ count: Int) {
        showToast(symbol: "exclamationmark.triangle",
                  text: String(localized: "有 \(count) 项的星级无法保存：此位置不可写", comment: "批量评星有文件写不进去的提示条；%lld 是项数"),
                  tone: .warning, solid: true, duration: 4)
    }

    /// ⌘Z 撤销批量评星：每个文件恢复成原来的星级（spec X7-03、PR-151）。已经不在这个文件夹的跳过。
    /// 藏在合成一项里的文件也在 allFiles 里
    func undoRatingBatch(_ batch: RatingBatchUndo) {
        let byURL = Dictionary(allFiles.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        var touched = false
        for change in batch.changes {
            guard let file = byURL[change.item.url] else { continue }
            writeRating(change.old, file: file)
            touched = true
        }
        if touched { ratingsDidChange() }
    }
}

/// 一次批量评星的写盘进度（spec X7-04）
struct RatingBatchProgress: Equatable {
    /// 还没写完的文件数
    var pending: Int
    /// 没写成的文件（界面已恢复原星级，要从撤销记录里拿掉）
    var failed: Set<URL> = []
    /// 其中要告诉用户「无法保存」的文件（文件已经不在的不算）；提示里按项数说
    var reported: Set<URL> = []
}

/// 拖出文件的来源（spec X8-03、X8-04）：拖到别的程序是拷贝；一览自己的窗口不接受
final class GridDragSource: NSObject, NSDraggingSource {
    private let onEnd: @MainActor () -> Void
    init(onEnd: @escaping @MainActor () -> Void) { self.onEnd = onEnd }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { onEnd() }
    }
}
