import AppKit
import SwiftUI

// 送到常用文件夹（v0.7 D4-1，TF1；技术方案第五部分 3.6；v0.8 技术方案第三部分 2.3 至 2.7）。
// 菜单项和 ⌥1–⌥3 只是「跳过选文件夹面板的移动 / 复制」：磁盘那一层全部走现有的 performTransfer → planUnits → BatchTransfer.run，
// 重名、受保护、进度、停止、失败提示、撤销都不另写。这里只有：入口、动手之前的几道检查、超过 20 项的确认框、菜单项、几条提示条。
// 这个文件不碰磁盘：目标按路径文字算（FavoriteTarget），在不在、能不能写由 FavoriteFolders.check 在读盘队上查；
// 相对位置的目标要新建时交给 performTransfer 的 createIfMissing（只在按键、点菜单时，FV-63），这里不建任何文件夹

/// 从哪里送的：菜单项，还是 ⌥1–⌥3
enum FavoriteSource: Sendable { case menu, key }

/// 确认框的回答：performTransfer 的 confirm 回调在这里等用户点按钮
@MainActor
final class FavoriteConfirmReply {
    private var continuation: CheckedContinuation<Bool, Never>?

    func wait() async -> Bool {
        await withCheckedContinuation { continuation = $0 }
    }

    /// 只认第一次回答
    func answer(_ ok: Bool) {
        continuation?.resume(returning: ok)
        continuation = nil
    }
}

/// 一次送到常用文件夹超过 20 项时的确认框（TF-58 至 TF-62）。数字全部来自 performTransfer 算好的那一份计划，
/// 确认后执行的也是它（不各算各的）
struct FavoriteTransferRequest: Equatable {
    let mode: BatchTransfer.Mode
    let folder: FavoriteFolder
    /// 送去的文件夹（相对位置按当前文件夹算好的，v0.8）
    let destination: URL
    /// 目标还没有、确认后才建（路径后面接「（新建）」，FV-59）
    let isNew: Bool
    let plan: OpPlan
    /// 选中的总项数（受保护的那一行里的 X，TF-62）
    let selectedCount: Int
    let reply: FavoriteConfirmReply

    static func == (a: FavoriteTransferRequest, b: FavoriteTransferRequest) -> Bool { a.reply === b.reply }

    /// 真正会处理的项数（移动时已去掉受保护的，TF-59）
    var count: Int { plan.units.count }
    /// 叠放的前三张（按列表顺序，TF-58）
    var preview: [MediaItem] { plan.units.prefix(3).map(\.shown) }
    /// 第二行的路径：主目录写成「~」（TF-61）
    var destinationPath: String { (destination.standardizedFileURL.path as NSString).abbreviatingWithTildeInPath }

    /// 「将 24 项移动到“精选”？」（TF-T11、TF-T12）
    var title: String {
        mode == .move
            ? String(localized: "将 \(count) 项移动到“\(folder.name)”？", comment: "常用文件夹确认框标题（TF-T11）；数量、文件夹名")
            : String(localized: "将 \(count) 项复制到“\(folder.name)”？", comment: "常用文件夹确认框标题（TF-T12）；数量、文件夹名")
    }

    /// 正文第一行（TF-60）：「24 项」「24 项（27 个文件）」「22 项（22 个文件，另含 5 个附带文件）」
    var countLine: String {
        let units = String(localized: "\(count) 项")
        let files = String(localized: "\(plan.mediaFileCount) 个文件", comment: "提示条、确认框括号里的文件数（只算照片和视频）")
        let inner: String
        if mode == .move, plan.companionCount > 0 {
            let companions = String(localized: "\(plan.companionCount) 个附带文件", comment: "提示条、确认框括号里的相机附带文件数")
            inner = String(localized: "\(files)，另含 \(companions)", comment: "括号里既有文件数又有附带文件数；两个 %@ 分别是「N 个文件」「M 个附带文件」")
        } else if plan.mediaFileCount > count {
            inner = files
        } else {
            return units
        }
        return units + String(localized: "（\(inner)）", comment: "提示条、确认框里的括号；英文是前面带空格的半角括号")
    }

    /// 第三行（TF-61）
    var footLine: String {
        mode == .move
            ? String(localized: "移动后按 ⌘Z 可以一次全部撤销。", comment: "常用文件夹确认框第三行（TF-T17）")
            : String(localized: "原文件不动。", comment: "常用文件夹确认框第三行（TF-T18）")
    }

    /// 移动、选中的里面有受保护的：「选中了 24 项，其中 3 项受保护，不会移动。」（TF-62）
    var protectedNote: String? {
        guard mode == .move, !plan.protected.isEmpty else { return nil }
        return String(localized: "选中了 \(selectedCount) 项，其中 \(plan.protected.count) 项受保护，不会移动。",
                      comment: "常用文件夹确认框里受保护的说明（TF-T19）；选中的项数、受保护的项数")
    }

    /// 蓝色的默认按钮（TF-63）
    var confirmTitle: String {
        mode == .move ? String(localized: "移动", comment: "常用文件夹确认框的按钮（TF-T20）") : String(localized: "复制", comment: "常用文件夹确认框的按钮（TF-T20）")
    }
}

extension BrowserModel {
    /// 超过多少项要先确认（TF-53、TF-54）
    static let favoriteConfirmThreshold = 20

    /// 菜单项、⌥1–⌥3 都走这里（技术方案第三部分 2.3 的九步）。index 从 0 起。
    /// 按键不传 mode，按这一块选的方式送（FV-49）；菜单项传它自己写的方式。每一步不过就停，文件不动、不建文件夹
    func sendToFavorite(_ index: Int, source: FavoriteSource, mode override: BatchTransfer.Mode? = nil) {
        let list = settings.favoriteFolders
        // ① 没设第 N 个：提示条 +「打开设置」（TF-30、FV-86）。只有按键会走到这里，菜单里没有那一项
        guard list.indices.contains(index) else {
            showFavoriteUnsetToast(index)
            return
        }
        // ② 和「复制到 / 移动到文件夹…」相同的条件（TF-24、TF-26）；按键来的再加：筛选面板开着时没有反应（TF-35）；
        // 上一次的检查还没回来时没有反应，不叠出第二次（FV-57、FV-124）
        guard canTransfer, !favoriteSending, !(source == .key && filterPanelOpen) else { return }
        let slot = list[index]
        // ③ 方式（FV-49）。移动：全是受保护的，按键出警告条（TF-28），菜单里那一项本来就是灰的（TF-27）
        let mode = override ?? slot.mode.transfer
        if mode == .move, !canMove {
            if source == .key {
                showToast(symbol: "lock", text: moveProtectedHint, tone: .warning, solid: true, duration: 4)
            }
            return
        }
        // ④ 记下按键那一刻（FV-50）：之后在检查期间翻到别的照片，送的仍是这一刻的
        guard let here = folderURL else { return }
        let targets = transferTargets
        // ⑤ 按路径文字算目标，不碰磁盘（FV-51、FV-53）
        guard let target = FavoriteTarget.resolve(slot, current: here) else { return }
        guard let destination = target.destination else {
            // 正在看的就是目标：移动、复制都一样，不送（FV-53）
            if case .alreadyHere(let name) = target { showFavoriteAlreadyHereToast(name) }
            return
        }
        // ⑥ 后台检查（FV-55 至 FV-58）：只挡常用文件夹自己，不占 trashBusy，期间能删别的、能 ⌘Z（FV-57）
        favoriteSending = true
        let look = favoriteLook
        let queueFor = target.isRelative ? here : destination
        Task {
            let check = await DiskQueues.shared.run(for: queueFor) { FavoriteFolders.check(slot, target: target, current: here, look: look) }
            favoriteSending = false
            // ⑦ 检查期间换了文件夹：这一次什么都不做、不建、不提示（FV-127）
            guard folderURL.map({ $0.standardizedFileURL.path == here.standardizedFileURL.path }) == true else { return }
            guard check.passes else {
                showFavoriteCheckToast(check, slot: slot, mode: mode, destination: destination)
                return
            }
            // ⑧ 交给 performTransfer：超过 20 项的确认框在检查之后、建文件夹之前（FV-59）；确认之后再查一次。
            // 相对位置一律带 createIfMissing：检查时已有的、确认框开着期间被删了也能照样建回来；已有的 mkdir 只得到「已经在了」，
            // 什么都不改（FV-64）。固定的文件夹从不新建（TF-98）
            await performTransfer(mode, targets, to: destination, origin: .favorite, confirm: { plan in
                // 按项数算，移动时已去掉受保护的，复制不去（TF-53 至 TF-57）；不先扣掉“已经有了”的（FV-77）
                guard plan.units.count > Self.favoriteConfirmThreshold else { return true }
                guard await self.askFavoriteConfirm(mode, folder: slot, plan: plan, selectedCount: targets.count,
                                                    destination: destination, isNew: check == .willCreate) else { return false }
                // 确认框开着期间可能拔了盘、换上了同名的另一块盘、目标被占了：确认之后、执行之前再查一次（含卷标识，
                // D4-1 审查修正第 2 条；FV-64：原来要建、现在已经有了也算通过）。查的这一会儿占住
                self.trashBusy = true
                let again = await DiskQueues.shared.run(for: queueFor) {
                    FavoriteFolders.check(slot, target: target, current: here, look: look)
                }
                self.trashBusy = false
                guard again.passes else {
                    self.showFavoriteCheckToast(again, slot: slot, mode: mode, destination: destination)
                    return false
                }
                return true
            }, prepare: TransferPrepare(createIfMissing: target.isRelative, displayName: slot.displayName,
                                        skipExisting: mode == .copy, countAfter: true))
        }
    }

    /// 检查不过时的提示（FV-55 至 FV-58、FV-118）：都是顶部深色警告条，4 秒
    func showFavoriteCheckToast(_ check: FavoriteCheck, slot: FavoriteFolder, mode: BatchTransfer.Mode, destination: URL) {
        let name = slot.displayName
        let text: String
        switch check {
        case .ready, .willCreate:
            return
        case .fixedMissing:
            // 固定的不在：0.7 TF-77、TF-78 的警告条 +「打开设置」，不新建
            showFavoriteMissingToast(slot, mode: mode)
            return
        case .currentMissing:
            text = String(localized: "找不到当前文件夹，照片没动。", comment: "警告条：送到常用文件夹时当前文件夹不见了（FV-118、FV-T34）")
        case .unreachable(let volume):
            text = String(localized: "“\(volume)”现在连不上，照片没动。", comment: "警告条：当前文件夹所在的网络盘连不上（FV-58、FV-T32）；%@ 是盘名")
        case .topLevel(let volume):
            text = String(localized: "“\(volume)”已经是盘的最上层，旁边没有地方放“\(name)”，照片没动。",
                          comment: "警告条：当前文件夹旁边的、当前文件夹是盘的最上层（FV-52、FV-T31）；盘名、常用文件夹的名字")
        case .occupied(let parent):
            text = Self.favoriteOccupiedText(parent: parent, name: name)
        case .readOnlyVolume(let volume):
            text = String(localized: "“\(volume)”是只读的，没有建“\(name)”，照片没动。",
                          comment: "警告条：要建常用文件夹的地方所在的盘是只读的（FV-56 ③、FV-T27）；盘名、常用文件夹的名字")
        case .noPermission(let parent):
            text = String(localized: "没有权限在“\(parent)”里建“\(name)”，照片没动。",
                          comment: "警告条：要建常用文件夹的地方没有写入权限（FV-56 ④、FV-T28）；要建在的文件夹名、常用文件夹的名字")
        case .notWritable:
            text = String(localized: "没有权限写入“\(name)”，照片没动。", comment: "警告条：常用文件夹已有但不能写（FV-56 ⑤、FV-T29）；%@ 是名字")
        }
        showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
    }

    /// 正在看的就是目标：「已经在“精修”里了」，信息图标，4 秒（FV-53、FV-T26）
    func showFavoriteAlreadyHereToast(_ name: String) {
        showToast(symbol: "info.circle",
                  text: String(localized: "已经在“\(name)”里了", comment: "提示条：正在看的就是常用文件夹的目标（FV-53、FV-T26）；%@ 是名字"),
                  duration: 4)
    }

    /// 弹确认框并等用户点按钮。不读「删除前确认」，始终弹（TF-65）。
    /// destination：送去的文件夹（不给就是固定的那个）；isNew：还没有、确认后才建，路径后面接「（新建）」（FV-59）
    func askFavoriteConfirm(_ mode: BatchTransfer.Mode, folder: FavoriteFolder, plan: OpPlan, selectedCount: Int,
                            destination: URL? = nil, isNew: Bool = false) async -> Bool {
        pendingFavoriteTransfer?.reply.answer(false)
        let reply = FavoriteConfirmReply()
        let target = destination ?? folder.fixedURL ?? URL(fileURLWithPath: "/")
        withAnimation(.easeOut(duration: 0.15)) {
            pendingFavoriteTransfer = FavoriteTransferRequest(mode: mode, folder: folder, destination: target, isNew: isNew, plan: plan,
                                                              selectedCount: selectedCount, reply: reply)
        }
        return await reply.wait()
    }

    /// 确认框的两个按钮：回车 = 移动 / 复制，Esc = 取消（TF-63）。取消时没有任何文件被动、选中不变（TF-64）
    func answerFavoriteConfirm(_ ok: Bool) {
        guard let request = pendingFavoriteTransfer else { return }
        withAnimation(.easeOut(duration: 0.12)) { pendingFavoriteTransfer = nil }
        request.reply.answer(ok)
    }

    /// 「还没有设第 2 个常用文件夹 · 打开设置」，4 秒（TF-30、TF-T24）
    func showFavoriteUnsetToast(_ index: Int) {
        showToast(symbol: "folder",
                  text: String(localized: "还没有设第 \(index + 1) 个常用文件夹", comment: "按 ⌥1–⌥3 但没有设对应的常用文件夹（TF-T24）；%lld 是第几个"),
                  detail: String(localized: "打开设置", comment: "提示条里可以点的链接：打开「设置 › 通用」"), action: .openSettings, duration: 4)
    }

    /// 常用文件夹不在（硬盘没接、被删、被改名）：顶部深色警告条 +「打开设置」，4 秒（TF-77、TF-78、TF-T25、TF-T26）
    func showFavoriteMissingToast(_ folder: FavoriteFolder, mode: BatchTransfer.Mode) {
        let text = mode == .move
            ? String(localized: "找不到常用文件夹“\(folder.name)”，文件没有移动。它所在的磁盘可能没有接上。", comment: "常用文件夹不在时移动（TF-T25）；%@ 是文件夹名")
            : String(localized: "找不到常用文件夹“\(folder.name)”，文件没有复制。它所在的磁盘可能没有接上。", comment: "常用文件夹不在时复制（TF-T26）；%@ 是文件夹名")
        showToast(symbol: "exclamationmark.triangle", text: text,
                  detail: String(localized: "打开设置", comment: "提示条里可以点的链接：打开「设置 › 通用」"), action: .openSettings,
                  tone: .warning, solid: true, duration: 4)
    }

    /// 右键菜单和「文件」菜单里的那一组（MN-03 至 MN-06、MN-29）：先全部「移动到“名字” ⌥N」，再全部「复制到“名字”」。
    /// 一个都没设时返回空（菜单和 0.6 一样）。文件夹在不在不查（菜单不碰磁盘，MN-06）；多选时文字也不带数量
    func favoriteMenuItems(_ context: FileMenuContext) -> [FileMenuItem] {
        let list = settings.favoriteFolders
        guard !list.isEmpty, context != .more, context != .menuBarView else { return [] }
        // 和「移动到文件夹…」「复制到文件夹…」完全相同的可用条件（MN-05）；因为受保护变灰时悬停说明原因（TF-27）
        let moveHelp = canTransfer && !canMove ? moveProtectedHint : nil
        // “送到第 N 个常用文件夹”的键写在这个文件夹选的方式那一项上（KC-145、SP8），读按键数据
        let moves = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.moveToFavorite(index)),
                         title: String(localized: "移动到“\(FavoriteFolders.menuName(folder.name))”", comment: "菜单：移动到常用文件夹（TF-T09）；%@ 是文件夹名"),
                         shortcut: folder.mode == .move ? menuShortcut(.favorite(index)) : nil, enabled: canMove, help: moveHelp)
        }
        let copies = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.copyToFavorite(index)),
                         title: String(localized: "复制到“\(FavoriteFolders.menuName(folder.name))”", comment: "菜单：复制到常用文件夹（TF-T10）；%@ 是文件夹名"),
                         shortcut: folder.mode == .copy ? menuShortcut(.favorite(index)) : nil, enabled: canTransfer)
        }
        return moves + copies
    }
}
