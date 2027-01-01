import AppKit
import SwiftUI

/// performTransfer 动手前后要额外做的事（v0.8 技术方案第零部分 1.2）。
/// createdFolder：调用方这一步自己先建好的目标文件夹（用所选项新建文件夹）。不论谁建的，一项都没放进去就删掉它（NF-45、FV-62），
/// 移动的撤销记录里带上它，撤销后空了也删掉（NF-43、FV-68）。
/// 下面四样由第三部分（常用文件夹）处理（技术方案第三部分 2.4 至 2.7）
struct TransferPrepare: Sendable {
    var createdFolder: CreatedFolder? = nil
    /// 目标文件夹还没有就建这一层（FV-60）：在确认框之后、送第一项之前建；同名的文件夹已经在了（检查之后别人刚建的）就直接用，
    /// 提示条不写「（新建）」（FV-64）；建不成什么都不送（FV-61）。自己建的按 createdFolder 一样清理、记进撤销记录
    var createIfMissing = false
    /// 提示条里目标的名字；nil 时用目标文件夹自己的名字
    var displayName: String? = nil
    /// 复制时那边已经有了的不再复制（FV-72 至 FV-76）；只有复制到常用文件夹传 true（FV-78）
    var skipExisting = false
    /// 送成了就数「那里现在有 N 项」，最多等 0.5 秒（FV-100 至 FV-104）
    var countAfter = false

    static let none = TransferPrepare()
}

/// 复制到文件夹… / 移动到文件夹…（spec R9）。进度、停止、结束提示框沿用批量删除的一套（BrowserModel+Batch）
extension BrowserModel {
    /// 要复制 / 移动的文件：图标视图里是选中的（按列表顺序），画廊视图里是当前这一张
    var transferTargets: [MediaItem] {
        if isGrid { return selectedItems }
        return current.map { [$0] } ?? []
    }

    /// 菜单里两项能不能用：有文件，没有别的批量操作、确认框（spec X3-08）
    var canTransfer: Bool { canTransfer(transferTargets) }

    func canTransfer(_ targets: [MediaItem]) -> Bool {
        !targets.isEmpty && !batchRunning && !trashBusy && !pairCheckRunning && !batchModalOpen && pendingDelete == nil
            && pendingBatchDelete == nil && mainWindowIsKey && !updateSheetOpen
    }

    /// 「移动到文件夹…」能不能用：受保护的不移动（系统不让、一览也不为此解锁），只选了受保护的时是灰的（LK8-02）
    var canMove: Bool { canMove(transferTargets) }
    func canMove(_ targets: [MediaItem]) -> Bool { canTransfer(targets) && targets.contains { !isProtected($0) } }

    /// 「移动到文件夹…」置灰时的悬停提示：只有一项、是合成的一项时写明哪个文件锁定（PR-211），否则照 0.6
    var moveProtectedHint: String {
        let targets = transferTargets
        return targets.count == 1 ? protectedNotMovedText(targets[0]) : Self.protectedMoveHint
    }

    /// 「移动到文件夹…」置灰时的悬停提示（TX-L10）
    static var protectedMoveHint: String {
        String(localized: "这张照片受保护，先在访达的“显示简介”里取消“已锁定”才能移动。", comment: "移动到文件夹置灰时的悬停提示（TX-L10）")
    }

    /// 菜单「复制到文件夹…」「移动到文件夹…」：先弹系统的选择文件夹面板，取消时什么都不发生（spec R9-02）
    func requestTransfer(_ mode: BatchTransfer.Mode) {
        guard mode == .copy ? canTransfer : canMove else { return }
        // 全部交给 performTransfer：移动时受保护的由 planUnits 排除，完成后写明（LK8-01）；复制照常（副本保持锁定，LK8-03）。
        // 面板标题里的数量照 0.6 写不受保护的项数
        let all = transferTargets
        let count = mode == .move ? all.filter { !isProtected($0) }.count : all.count
        guard let folder = chooseTransferFolder(mode, count: count) else { return }
        settings.lastTransferFolder = folder
        Task { await performTransfer(mode, all, to: folder) }
    }

    /// 系统的选择文件夹面板：标题「复制 N 项到…」，按钮「复制到这里」，可以新建文件夹，默认停在上次选的目标。
    /// 测试里换成直接给出目标文件夹（transferFolderChooser），走的仍是菜单的同一条路径
    private func chooseTransferFolder(_ mode: BatchTransfer.Mode, count: Int) -> URL? {
        if let chooser = transferFolderChooser { return chooser(mode, count) }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let title = mode == .copy
            ? String(localized: "复制 \(count) 项到…", comment: "选择目标文件夹面板的标题；%lld 是数量")
            : String(localized: "移动 \(count) 项到…", comment: "选择目标文件夹面板的标题；%lld 是数量")
        panel.title = title
        panel.message = [title, skippedFolderNote].compactMap { $0 }.joined(separator: "\n")
        panel.prompt = mode == .copy ? String(localized: "复制到这里") : String(localized: "移动到这里")
        // 上次选的文件夹还在不在改在读盘队上查，点菜单不等它（v0.8 MN-30）：查到了面板换到那里；查不到（断开的 NAS 上）
        // 就不设，面板停在系统默认的位置。面板开着时主线程照样处理排进来的事，结果回来时面板已经关了就不管
        if let last = settings.lastTransferFolder {
            Task { @MainActor [weak panel] in
                let exists = await DiskQueues.shared.run(for: last) { FileManager.default.fileExists(atPath: last.path) }
                guard exists, let panel, panel.isVisible else { return }
                panel.directoryURL = last
            }
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 两个文件夹是同一个（/tmp 和 /private/tmp、末尾有没有「/」都算同一个）
    nonisolated static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// 复制 / 移动到 folder（技术方案第四部分 3.8）：「已经在这个文件夹里」→ planUnits → 有 confirm 就先问（拿到的就是随后执行的那一份计划，
    /// 返回 false 什么都不动）→ BatchTransfer.run → 结束提示。
    /// origin：.favorite 是常用文件夹（D 的 TF1），只影响提示条：重名的半句（TF-82）、补充说明前面不画圆点（设计稿 464）。disk：测试里换成会在某一步失败的版本。
    /// skippedProtected：调用方自己先筛掉的受保护的项（0.6 的写法），和 planUnits 排除的一起算。
    /// prepare：v0.8 这一步自己建的文件夹等（见 TransferPrepare）
    func performTransfer(_ mode: BatchTransfer.Mode, _ targets: [MediaItem], to folder: URL,
                         origin: TransferOrigin = .panel,
                         confirm: ((OpPlan) async -> Bool)? = nil,
                         prepare: TransferPrepare = .none,
                         disk: BatchTransfer.Disk = .live,
                         skippedProtected: [MediaItem] = []) async {
        let (placedAny, created) = await transfer(mode, targets, to: folder, origin: origin, confirm: confirm, prepare: prepare,
                                                  disk: disk, skippedProtected: skippedProtected)
        // 一项都没放进去（全部失败、停在第一项之前、计划为空、全是受保护的、取消了确认框、当时不能做、全都已经有了）：
        // 删掉这一步自己建的文件夹（调用方建的，或 createIfMissing 这里建的），磁盘上什么都不多（NF-45、FV-62）。
        // 复制和移动都算；部分成功的不删（NF-46、NF-47）
        if !placedAny, let created { await removeCreatedFolderIfEmpty(created) }
    }

    /// 删掉这一步自己建、现在已经空了的文件夹（第四部分第 1 条决定）。在那个卷的读盘队上做，主线程不碰盘
    func removeCreatedFolderIfEmpty(_ created: CreatedFolder) async {
        let remover = emptyFolderRemover
        let outcome = await DiskQueues.shared.run(for: created.url) { remover(created) }
        switch outcome {
        case .removed:
            // 删的是当前文件夹里的：它的文件夹格子当场消失（GF-103a 的反面）
            removeSubfolderEntry(created.url)
            // 边栏那一侧（NF-24、FV-65）；乙把边栏改成一层以后这个适配函数是空的
            sidebarFolderRemoved(created.url)
        case .keptNotEmpty, .keptReplaced:
            break
        case .failed(let reason):
            Log.app.error("删空文件夹失败 \(created.url.lastPathComponent, privacy: .public)：\(reason, privacy: .public)")
        }
    }

    /// performTransfer 的本体。placed = 至少放进去了一项；created = 这一步自己建的文件夹（调用方传进来的，或 createIfMissing 建的）
    private func transfer(_ mode: BatchTransfer.Mode, _ targets: [MediaItem], to folder: URL, origin: TransferOrigin,
                          confirm: ((OpPlan) async -> Bool)?, prepare: TransferPrepare, disk: BatchTransfer.Disk,
                          skippedProtected: [MediaItem]) async -> (placed: Bool, created: CreatedFolder?) {
        let none: (placed: Bool, created: CreatedFolder?) = (false, prepare.createdFolder)
        guard !batchRunning, !trashBusy, !targets.isEmpty else { return none }
        // 移动到它们本来就在的文件夹：提示一句，不做任何事（spec R9-03）。复制照常进行，得到带序号的副本。
        // v0.8：判断时要解析真实路径（碰盘），挪到目标所在卷的读盘队上（技术方案第三部分 2.3，PRD 第 8 节）；这一会儿照样占住
        if mode == .move {
            trashBusy = true
            let sources = targets.map(\.url)
            let allHere = await DiskQueues.shared.run(for: folder) {
                sources.allSatisfy { BrowserModel.sameFolder($0.deletingLastPathComponent(), folder) }
            }
            trashBusy = false
            if allHere {
                showToast(symbol: "folder", text: String(localized: "这些文件已经在这个文件夹里"), duration: 3)
                return none
            }
        }
        // 经 planUnits 展开成项（v0.7 C3）：小文件跟着走，共用小文件的规则同批量删除（spec R9-04、X3-06）；
        // 没验明的一对先当场验（C7）；移动时受保护的由它排除，和调用方传进来的一起算
        trashBusy = true
        var plan = await planUnits(for: targets, action: mode == .move ? .move : .copy)
        trashBusy = false
        guard !plan.cancelled else { return none }
        plan.protected = skippedProtected + plan.protected.filter { p in !skippedProtected.contains { $0.url == p.url } }
        guard !plan.units.isEmpty else {
            if !plan.protected.isEmpty {
                // 只有一项、是合成的一项时写明哪个文件锁定（PR-211、PR-212）
                let text = plan.protected.count == 1 ? protectedNotMovedText(plan.protected[0]) : Self.protectedMoveHint
                showToast(symbol: "lock", text: text, tone: .warning, solid: true, duration: 4)
            }
            return none
        }
        // 先问（常用文件夹一次超过 20 项，TF-59 至 TF-62）：确认框里的数字就是这份计划的；取消时已经拆开的保持拆开
        if let confirm, !(await confirm(plan)) { return none }
        guard !batchRunning, !trashBusy else { return none }
        if confirm != nil {
            // 确认框开着期间文件可能被换了：过时就重新计划（C7–C12 审查第 4 条）
            trashBusy = true
            plan = await refreshedPlan(plan, action: mode == .move ? .move : .copy)
            trashBusy = false
            guard !plan.cancelled, !plan.units.isEmpty else { return none }
        }
        // 常用文件夹的目标还没有：确认框之后、送第一项之前建这一层（FV-59、FV-60）。从这里起一直占着，到送完
        var created = prepare.createdFolder
        trashBusy = true
        if prepare.createIfMissing {
            switch await createTargetFolder(folder) {
            case .created(let made):
                created = made
            case .existing:
                break
            case .failed:
                trashBusy = false
                return none
            }
            // 建文件夹的时候又打了星：等它写完，带上新的小文件（0.9.1 B2 第三次审核）。取消时什么都不动，刚建的空文件夹由调用方删
            plan = await refreshedPlan(plan, action: mode == .move ? .move : .copy)
            guard !plan.cancelled, !plan.units.isEmpty else {
                trashBusy = false
                return (false, created)
            }
        }
        let newFolder = prepare.createIfMissing && created != nil
        let units = plan.units
        // 记下涉及的卷：拷贝、移动进行中这些盘推不出去（SB-156、DR-37）
        let busyVolumes = transferVolumes(targets.map(\.url) + [folder])
        beginTransferVolumes(busyVolumes)
        defer { endTransferVolumes(busyVolumes) }
        let stop = BatchTrash.StopFlag()
        batchStop = stop
        batchCounter.done = 0
        // 进度按项数（PR-290）
        batchProgress = BatchProgress(kind: mode == .copy ? .copy : .move, total: units.count)
        // 进行中暂停对文件夹变化的自动刷新（spec X3-09）
        localChangeSerial += 1
        // 超过 1 秒还没做完才显示进度条（spec R9-06、X3-07）
        let reveal = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, batchProgress != nil else { return }
            withAnimation(.easeOut(duration: 0.2)) { batchProgress?.visible = true }
        }
        let throttle = ProgressThrottle(total: units.count)
        let skipExisting = prepare.skipExisting && mode == .copy
        let outcome = await Task.detached(priority: .userInitiated) { () -> (BatchTransfer.Result, [MediaItem]) in
            let result = BatchTransfer.run(units, to: folder, mode: mode, stop: stop, disk: disk, skipExisting: skipExisting) { [weak self] done in
                guard throttle.shouldReport(done) else { return }
                Task { @MainActor in self?.batchCounter.done = done }
            }
            // 复制到眼前这个文件夹：新文件要出现在列表里
            let added = mode == .copy ? result.placed.flatMap(\.files).compactMap { FolderScanner.item(at: $0.destination) } : []
            return (result, added)
        }.value
        reveal.cancel()
        batchStop = nil
        withAnimation(.easeOut(duration: 0.2)) { batchProgress = nil }
        // 送成了：数「那里现在有 N 项」，最多等 0.5 秒（FV-102）。这一会儿仍占着，提示条、列表、撤销记录一起出现；
        // 只在全都顺利时数（停止、失败的提示不写这半句，FV-104）
        var count: Int?
        let result = outcome.0
        if prepare.countAfter, !result.placed.isEmpty, result.failed.isEmpty, result.stranded.isEmpty, result.untouched.isEmpty {
            let pairing = pairingSettings, counter = favoriteCounter
            count = await DiskQueues.shared.run(for: folder, deadline: .milliseconds(500)) { counter(folder, pairing) } ?? nil
        }
        trashBusy = false
        localChangeSerial += 1
        let finish = TransferFinish(name: prepare.displayName ?? FolderDisplayName.name(of: folder), newFolder: newFolder, count: count)
        switch mode {
        case .copy: finishCopy(result, added: outcome.1, to: folder, plan: plan, origin: origin, finish: finish)
        case .move: finishMove(result, to: folder, plan: plan, origin: origin, created: created, finish: finish)
        }
        batchDidEnd()
        return (!result.placed.isEmpty, created)
    }

    /// 结束提示条要用的：目标的名字、是不是这次新建的、「那里现在有 N 项」（v0.8 FV-67、FV-71、FV-100）
    private struct TransferFinish {
        var name: String
        var newFolder = false
        var count: Int?
    }

    private enum CreateTarget {
        case created(CreatedFolder)
        /// 同名的文件夹已经在了（检查之后别人刚建的）：直接用（FV-64）
        case existing
        /// 建不成：已经出了警告条
        case failed
    }

    /// 建常用文件夹的目标这一层（FV-60、FV-61、FV-64）：只建一层，在上一级所在卷的读盘队上做。
    /// 同名的是文件：出 FV-T30 的警告条；别的失败（磁盘满、检查之后权限变了、断线）：出 FV-T33，原因用系统给的
    private func createTargetFolder(_ folder: URL) async -> CreateTarget {
        let parent = folder.deletingLastPathComponent(), name = folder.lastPathComponent
        let made = await DiskQueues.shared.run(for: parent) { FolderIO.createFolder(named: name, in: parent) }
        let text: String
        switch made {
        case .success(let c):
            // 边栏里：上一级那一行读过就立即插进这一行；边栏开着时像新建文件夹（NF-24）一样展开上一级（一般就是当前文件夹那一行），
            // 新文件夹出现在它下面，不高亮（FV-65，2026-12-15 验收时补，画板 535）
            revealCreatedFolder(c)
            return .created(c)
        case .failure(.alreadyExists(isDirectory: true)):
            return .existing
        case .failure(.alreadyExists(isDirectory: false)):
            text = Self.favoriteOccupiedText(parent: FavoriteFolders.displayName(parent), name: name)
        case .failure(.failed(let problem)):
            text = String(localized: "没能建立“\(name)”：\(Self.createFailureReason(problem))。什么都没动。",
                          comment: "警告条：送到常用文件夹时建文件夹失败（FV-61、FV-T33）；文件夹名、系统给的原因")
        }
        showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
        return .failed
    }

    /// 建文件夹失败的原因（FV-T33 里的那半句）：系统给的原因；没有权限写「没有权限」
    nonisolated static func createFailureReason(_ problem: FolderIOProblem) -> String {
        switch problem {
        case .denied: String(localized: "没有权限")
        case .unreachable: FolderIO.posixError(ENOTCONN).localizedDescription
        case .missing: FolderIO.posixError(ENOENT).localizedDescription
        case .other(let reason): reason
        }
    }

    /// 「“张三”里已经有一个叫“精修”的文件，不是文件夹，什么都没动。」（FV-56 ②、FV-T30）
    static func favoriteOccupiedText(parent: String, name: String) -> String {
        String(localized: "“\(parent)”里已经有一个叫“\(name)”的文件，不是文件夹，什么都没动。",
               comment: "警告条：常用文件夹的名字被一个文件占着（FV-56 ②、FV-T30）；所在的文件夹名、名字")
    }

    /// 放到了眼前这个文件夹里的新文件：加进列表，选择不变
    private func addPlaced(_ result: BatchTransfer.Result, added: [MediaItem], to folder: URL) {
        guard let here = folderURL, Self.sameFolder(here, folder), !added.isEmpty else { return }
        for side in result.placed.flatMap(\.files).compactMap(\.sidecar) { sidecars.noteWritten(side.destination) }
        let urls = Set(added.map(\.url))
        replaceFiles(filesInserting(added, removing: urls), showing: isGrid ? nil : current)
    }

    /// 没做成的项要出的提示：
    /// - 只动一项、这一项有两个文件：一条警告条，写明哪个文件、为什么（PR-113、PR-117、PR-118）
    /// - 其余：0.6 的「有 N 个项目无法复制 / 移动」提示框，每项一行（PR-135）
    /// - 放不回去的：一项一个提示框，不止一项时只出一个（PR-119 至 PR-123）
    /// - 回退时没能删掉的副本：单独一个提示框，逐个写明在哪
    /// 返回 true：已经出了提示（成功的提示条就不出了）
    private func reportTransferProblems(_ mode: BatchTransfer.Mode, _ result: BatchTransfer.Result, to folder: URL, plan: OpPlan,
                                        origin: TransferOrigin = .panel) -> Bool {
        let op: OpSummary.Op = mode == .copy ? .copy : .move
        var reports: [QueuedReport] = []
        var toast: (text: String, locked: Bool)?
        if !result.failed.isEmpty {
            for f in result.failed { Log.app.error("\(mode == .copy ? "复制" : "移动")失败 \(f.file.name, privacy: .public)：\(f.reason, privacy: .public)") }
            if plan.units.count == 1, result.stranded.isEmpty, let failure = result.failed.first,
               let text = OpSummary.failure(op, failure, unit: plan.units.first) {
                toast = (text, failure.problem == .locked && mode == .move)
                if failure.kind == .missing { folderDidChange() }
            } else {
                let failures = result.failed.map(\.asFailure)
                var title = mode == .copy
                    ? String(localized: "有 \(failures.count) 项无法复制", comment: "复制到文件夹有文件失败的提示框标题；%lld 是数量")
                    : String(localized: "有 \(failures.count) 项无法移动", comment: "移动到文件夹有文件失败的提示框标题；%lld 是数量")
                var message: String?
                if origin == .drag {
                    // 拖到边栏（DR-34）：拷贝的标题说“拷贝”（DR-T06）；有过去了的，下面一句“其余 N 项已经移 / 拷过去。”（DR-T07）
                    if mode == .copy { title = OpSummary.dragCopyFailedTitle(failures.count) }
                    message = OpSummary.dragOthersDone(mode, count: result.placed.count)
                }
                reports.append(.batch(.make(title: title, message: message, failures: failures,
                                            actionTitle: String(localized: "在访达中显示"), action: .reveal(failures.map(\.item.url)))))
            }
        }
        reports += strandedReports(op, result.stranded, plan: plan, folder: folder)
        let leftovers = result.failed.flatMap(\.leftovers) + result.stranded.flatMap(\.leftovers)
        // 放不回去的提示框里已经列了它的副本；其余的副本单独报
        let unlisted = result.stranded.count == 1 ? result.failed.flatMap(\.leftovers) : leftovers
        if !unlisted.isEmpty {
            Log.app.error("回退时没能删掉 \(unlisted.count) 个副本")
            reports.append(.list(OpSummary.leftoverList(unlisted)))
        }
        // 相机附带文件没跟上（PR-253）：已经要出别的提示时另列一个提示框
        if toast != nil || !reports.isEmpty, !result.companionIssues.isEmpty {
            reports.append(.list(OpSummary.companionIssueList(result.companionIssues)))
        }
        if let toast {
            showToast(symbol: toast.locked ? "lock" : "exclamationmark.triangle", text: toast.text, tone: .warning, solid: true, duration: 4)
        }
        if !reports.isEmpty { presentReports(reports) }
        return toast != nil || !reports.isEmpty
    }

    private func finishCopy(_ result: BatchTransfer.Result, added: [MediaItem], to folder: URL, plan: OpPlan, origin: TransferOrigin,
                            finish: TransferFinish) {
        let placed = result.placed
        addPlaced(result, added: added, to: folder)
        let name = finish.name
        if reportTransferProblems(.copy, result, to: folder, plan: plan, origin: origin) { return }
        // 这一次要复制的全都已经有了（FV-75）：信息图标，什么都没复制，不写「那里现在有」
        if placed.isEmpty, result.untouched.isEmpty, !result.alreadyThere.isEmpty {
            showToast(symbol: "info.circle", text: OpSummary.favoriteAlready(name: name, count: result.alreadyThere.count), duration: 4)
            return
        }
        if !result.untouched.isEmpty {
            showToast(symbol: "stop.circle",
                      text: origin == .drag
                          ? OpSummary.dragCopyStopped(placed: placed.count, untouched: result.untouched.count)   // DR-39、DR-T08
                          : String(localized: "已停止：\(placed.count) 项已复制，\(result.untouched.count) 项没有复制", comment: "复制到文件夹被停止后的提示条"),
                      detail: placed.isEmpty ? nil : String(localized: "在访达中显示"),
                      action: placed.isEmpty ? nil : .reveal(placed.flatMap(\.files).map(\.destination)), duration: 4)
        } else if !placed.isEmpty {
            let destinations = placed.flatMap(\.files).map(\.destination)
            if plan.units.count == 1, let only = placed.first, plan.splitNow.contains(where: { $0.url == only.shown.url }) {
                // 单项当场验不过：只复制了显示的那个（PR-21；复制不带撤销）
                showToast(symbol: "exclamationmark.triangle", text: OpSummary.splitOne(.copy, name: only.shown.name),
                          detail: String(localized: "在访达中显示"), action: .reveal(destinations), tone: .warning, solid: true, duration: 4)
                return
            }
            if origin == .drag {
                // 拖到边栏拷贝（DR-20、DR-T02）：“已拷贝 N 项到…”，没有“撤销”和“在访达中显示”，2 秒；重名接 DR-T03
                let text = OpSummary.dragCopied(units: placed.count, files: placed.reduce(0) { $0 + $1.files.count }, folder: name,
                                                renamed: placed.filter(\.renamed).count, split: plan.units.count > 1 ? plan.splitNow.count : 0)
                showToast(symbol: "folder", text: text, duration: 2)
                return
            }
            // 有重名加了序号时多说一句（spec R9-07）；送到常用文件夹：「（新建）」「另有 K 项那里已经有了」（FV-71、FV-76）
            let copied = OpSummary.copied(units: placed.count, files: placed.reduce(0) { $0 + $1.files.count }, folder: name,
                                          renamed: placed.filter(\.renamed).count, split: plan.units.count > 1 ? plan.splitNow.count : 0,
                                          newFolder: finish.newFolder, alreadyThere: result.alreadyThere.count)
            // 最后接「· 那里现在有 N 项」（FV-100、FV-103）
            let (text, note) = OpSummary.withCount(copied, count: finish.count)
            // 送到常用文件夹的提示条补充说明前面不画圆点（设计稿 464）；0.6 的「复制到文件夹…」照旧
            showToast(symbol: "folder", text: text, detail: String(localized: "在访达中显示"), action: .reveal(destinations), duration: 4,
                      dotless: origin == .favorite, note: note)
        }
    }

    private func finishMove(_ result: BatchTransfer.Result, to folder: URL, plan: OpPlan, origin: TransferOrigin,
                            created: CreatedFolder?, finish: TransferFinish) {
        let moved = result.placed
        if !moved.isEmpty {
            // 这一步自己建的文件夹记进撤销记录：撤销后空了就删（NF-43、FV-68）
            let info = MoveUndoInfo(createdFolder: created, title: origin == .newFolder ? .newFolderWithSelection : .moveToFolder,
                                    unpicked: !wasPicked(moved.flatMap(\.files).map(\.item.url) + moved.map(\.shown.url)))
            undoHistory.push(.moveBatch(moved, info))
            for side in moved.flatMap(\.files).compactMap(\.sidecar) { sidecars.noteRemoved(side.source) }
            let gone = Set(moved.flatMap(\.files).map(\.item.url))
            // 选片时拖走的是没勾的：勾选留着（X8-01）
            let keepsPicks = isPicking && grid.selection.isDisjoint(with: gone)
            var target: MediaItem?
            if isGrid {
                // 焦点落在第一个被移走的文件原来的位置上现在的那一张（同 X3-10）
                if let first = items.first(where: { gone.contains($0.url) }) { grid.focus = first.url }
            } else if let cur = current, gone.contains(cur.url) {
                // 画廊视图：和单张删除一样显示下一张（已是最后一张时显示上一张）
                let oldIndex = items.firstIndex(of: cur) ?? 0
                let newList = items.filter { !gone.contains($0.url) }
                target = DeleteSelection.index(afterRemoving: oldIndex, newCount: newList.count).map { newList[$0] }
            } else {
                target = current
            }
            forgetMetadata(for: gone)
            // 列表一次性更新，选中集合里移走的自动去掉（spec R9-08）
            replaceFiles(allFiles.filter { !gone.contains($0.url) }, showing: target)
            // 图标视图里拖动移走（拖到文件夹格子、边栏）：什么都不选，文件夹格子也不选；焦点留在上面定的那一格（GF-115）
            if isGrid, origin == .drag, !keepsPicks, !grid.selection.isEmpty {
                grid = GridSelection.deselectAll(grid)
                syncCurrentToGrid()
            }
        }
        let name = finish.name
        if reportTransferProblems(.move, result, to: folder, plan: plan, origin: origin) { return }
        if !result.untouched.isEmpty {
            showToast(symbol: "stop.circle",
                      text: OpSummary.withCompanionIssues(String(localized: "已停止：\(moved.count) 项已移动，\(result.untouched.count) 项没有移动", comment: "移动到文件夹被停止后的提示条"), result.companionIssues),
                      detail: moved.isEmpty ? nil : String(localized: "撤销"),
                      action: moved.isEmpty ? nil : .undo, duration: 4)
        } else if !moved.isEmpty {
            if plan.units.count == 1, let only = moved.first, plan.splitNow.contains(where: { $0.url == only.shown.url }) {
                // 单项当场验不过：只移动了显示的那个，带撤销（PR-21、PR-22）
                showToast(symbol: "exclamationmark.triangle", text: OpSummary.splitOne(.move, name: only.shown.name),
                          detail: String(localized: "撤销"), action: .undo,
                          tone: .warning, solid: true, duration: 4)
                return
            }
            // 括号里的附带文件数按真的移过去的算；没跟上的接在后面说明（PR-253、PR-255、TF-46）
            let issues = result.companionIssues
            let text = OpSummary.moved(units: moved.count, files: moved.reduce(0) { $0 + $1.files.count },
                                       companions: moved.reduce(0) { $0 + $1.extras.count }, folder: name,
                                       renamed: moved.filter(\.renamed).count, origin: origin, skipped: plan.protected,
                                       split: plan.units.count > 1 ? plan.splitNow.count : 0, newFolder: finish.newFolder)
            // 最后接「· 那里现在有 N 项」（FV-67、FV-100、FV-103）
            let (body, note) = OpSummary.withCount(OpSummary.withCompanionIssues(text, issues), count: finish.count)
            // 送到常用文件夹（设计稿 464）、用所选项新建文件夹（画板 526）的提示条“撤销 ⌘Z”前面不画圆点；0.6 的「移动到文件夹…」照旧
            showToast(symbol: "folder", text: body,
                      detail: String(localized: "撤销"), action: .undo,
                      tone: issues.isEmpty ? .normal : .warning, solid: !issues.isEmpty, duration: 4,
                      dotless: origin == .favorite || origin == .newFolder, note: note)
        }
    }

    /// ⌘Z：把移走的文件全部移回原位并选中；移不回的列出来（spec R9-08，样子同 X3-16、X3-17）。这条记录用完。
    /// 幻灯片进行中：移回来的按排序回到列表里，当前放的这一张不变（SL-77）。
    /// info.createdFolder：这一步自己建的文件夹，移回之后空了就删掉（v0.8 NF-43、FV-68）；里面还有东西就留着
    func undoMoveBatch(_ placed: [PlacedUnit], info: MoveUndoInfo = .init(), disk: BatchTransfer.Disk = .live) async {
        guard !trashBusy, !batchRunning, pendingDelete == nil else { return }
        trashBusy = true
        localChangeSerial += 1
        // 开始前就拿掉这条记录：磁盘慢的时候期间可能又记了新的，做完再拿会拿错（v0.8.1 BF2）
        undoHistory.pop()
        // 移回也是在两个盘之间搬文件：期间这两个盘推不出去（SB-156）
        let busyVolumes = transferVolumes(placed.flatMap(\.files).flatMap { [$0.item.url, $0.destination] })
        beginTransferVolumes(busyVolumes)
        let result = await Task.detached(priority: .userInitiated) { () -> (BatchTransfer.RestoreResult, [MediaItem]) in
            let r = BatchTransfer.moveBack(placed, disk: disk)
            return (r, r.restored.flatMap(\.files).compactMap { FolderScanner.item(at: $0.item.url) })
        }.value
        // 自己建的空文件夹要等文件放回、列表更新、提示条出来之后才删，删完这次撤销才算结束（v0.8 RV-09）：
        // 期间一直占着（不能再撤销、推不出这两个盘），文件夹同步也照旧丢掉这段时间的扫描（不出“新增 N 个文件”）
        defer {
            endTransferVolumes(busyVolumes)
            trashBusy = false
            localChangeSerial += 1
        }
        hideToast()
        let (restore, found) = result
        for entry in restore.restored.flatMap(\.files) {
            if let side = entry.sidecar, FileManager.default.fileExists(atPath: side.source.path) { sidecars.noteWritten(side.source) }
        }
        // 期间换了文件夹：文件已经移回去了，只是不在眼前
        let here = found.filter { item in
            guard let folder = folderURL else { return false }
            return Self.sameFolder(item.url.deletingLastPathComponent(), folder)
        }
        if !here.isEmpty {
            let urls = Set(here.map(\.url))
            let newAll = filesInserting(here, removing: urls)
            if let keep = slideshowUndoTarget {
                replaceFiles(newAll, showing: keep)
            } else if isGrid {
                replaceFiles(newAll, showing: nil)
                // 移回来的文件全部选中，第一张滚到可见
                let visible = Set(itemURLs).intersection(urls)
                let first = items.first { visible.contains($0.url) }
                if isPicking, info.unpicked {
                    if let first { focusRestored(first.url) }
                } else {
                    selectRestored(visible)
                    if let first { requestGridScroll(to: first.url) }
                }
            } else {
                replaceFiles(newAll, showing: Self.firstByName(here))
                showFirstInList(of: here)
            }
        }
        if reportUndoProblems(restore.problems, trash: false) {
            // 有两个文件的项、或者小文件移不回去：按 PR-142 / PR-308（C9）
        } else if restore.failed.isEmpty {
            if !restore.restored.isEmpty {
                showToast(symbol: "arrow.uturn.backward", text: String(localized: "已放回 \(restore.restored.count) 项", comment: "撤销批量删除后的提示条；%lld 是数量"), duration: 2.5)
            }
        } else {
            for f in restore.failed { Log.app.error("移回失败 \(f.item.name, privacy: .public)：\(f.reason, privacy: .public)") }
            let failedURLs = Set(restore.failed.map(\.item.url))
            withAnimation(.easeOut(duration: 0.15)) {
                batchReport = .make(title: String(localized: "有 \(restore.failed.count) 项无法放回原位", comment: "撤销批量删除部分失败的提示框标题；%lld 是数量"),
                                    message: restore.restored.isEmpty ? nil
                                        : String(localized: "其余 \(restore.restored.count) 项已经放回，现在处于选中。", comment: "撤销批量删除部分失败的提示框正文；%lld 是数量"),
                                    failures: restore.failed, actionTitle: String(localized: "在访达中显示"),
                                    action: .reveal(placed.flatMap(\.files).filter { failedURLs.contains($0.item.url) }.map(\.destination)))
            }
        }
        if let created = info.createdFolder { await removeCreatedFolderIfEmpty(created) }
    }
}
