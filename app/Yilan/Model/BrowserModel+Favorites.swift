import AppKit
import SwiftUI

// 送到常用文件夹（v0.7 D4-1，TF1；技术方案第五部分 3.6）。
// 菜单项和 ⌥1–⌥3 只是「跳过选文件夹面板的移动 / 复制」：磁盘那一层全部走现有的 performTransfer → planUnits → BatchTransfer.run，
// 重名、受保护、进度、停止、失败提示、撤销都不另写。这里只有：入口、动手之前的几道检查、超过 20 项的确认框、菜单项、几条提示条。
// 这个文件不碰磁盘：常用文件夹在不在由 FavoriteFolders.state(of:) 在后台查，也不建任何文件夹（TF-98）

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
    let plan: OpPlan
    /// 选中的总项数（受保护的那一行里的 X，TF-62）
    let selectedCount: Int
    let reply: FavoriteConfirmReply

    static func == (a: FavoriteTransferRequest, b: FavoriteTransferRequest) -> Bool { a.reply === b.reply }

    /// 真正会处理的项数（移动时已去掉受保护的，TF-59）
    var count: Int { plan.units.count }
    /// 叠放的前三张（按列表顺序，TF-58）
    var preview: [MediaItem] { plan.units.prefix(3).map(\.shown) }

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

    /// 菜单项、⌥1–⌥3 都走这里。index 从 0 起。每一步不过就停，文件不动（技术方案 3.6 的六步）
    func sendToFavorite(_ index: Int, mode: BatchTransfer.Mode, source: FavoriteSource) {
        let list = settings.favoriteFolders
        // ① 没设第 N 个：提示条 +「打开设置」（TF-30）。只有按键会走到这里，菜单里没有那一项
        guard list.indices.contains(index) else {
            showFavoriteUnsetToast(index)
            return
        }
        // ② 和「复制到 / 移动到文件夹…」相同的条件（TF-24、TF-26）；按键来的再加：筛选面板开着时没有反应（TF-35）
        guard canTransfer, !(source == .key && filterPanelOpen) else { return }
        // ③ 移动：全是受保护的。按键出警告条（TF-28），菜单里那一项本来就是灰的（TF-27）
        if mode == .move, !canMove {
            if source == .key {
                showToast(symbol: "lock", text: moveProtectedHint, tone: .warning, solid: true, duration: 4)
            }
            return
        }
        let folder = list[index]
        // v0.8 的相对位置（当前文件夹里 / 旁边的）怎么算目标、建文件夹在送出那一步做（技术方案第三部分 2.3）；
        // 数据层先只认固定的文件夹，别的种类没有反应（设置页还加不出这种块）
        guard let folderURL = folder.url else { return }
        let targets = transferTargets
        // ④ 后台查常用文件夹在不在（盘断开时可能慢，不在主线程上碰）。查的这一会儿占住，连按不会叠出第二次
        trashBusy = true
        Task {
            let state = await Task.detached(priority: .userInitiated) { FavoriteFolders.state(of: folder) }.value
            trashBusy = false
            // 不在：不做任何事，不建文件夹，超过 20 项也不弹确认框（TF-77、TF-78、TF-98）
            guard state != .missing else {
                showFavoriteMissingToast(folder, mode: mode)
                return
            }
            // ⑤「全部已经在这个文件夹里」和 ⑥ 计划、确认、执行都在 performTransfer 里（TF-51）；
            // 不写「复制到 / 移动到文件夹…」记住的上次的文件夹（TF-37）
            await performTransfer(mode, targets, to: folderURL, origin: .favorite, confirm: { plan in
                // 按项数算，移动时已去掉受保护的，复制不去（TF-53 至 TF-57）
                guard plan.units.count > Self.favoriteConfirmThreshold else { return true }
                guard await self.askFavoriteConfirm(mode, folder: folder, plan: plan, selectedCount: targets.count) else { return false }
                // 确认框开着期间可能拔了盘、换上了同名的另一块盘：确认之后、执行之前再查一次（含卷标识，D4-1 审查修正第 2 条）。
                // 不在就出 TF-77 的警告条，什么都不动。查的这一会儿照样占住
                self.trashBusy = true
                let again = await Task.detached(priority: .userInitiated) { FavoriteFolders.state(of: folder) }.value
                self.trashBusy = false
                guard again != .missing else {
                    self.showFavoriteMissingToast(folder, mode: mode)
                    return false
                }
                return true
            })
        }
    }

    /// 弹确认框并等用户点按钮。不读「删除前确认」，始终弹（TF-65）
    func askFavoriteConfirm(_ mode: BatchTransfer.Mode, folder: FavoriteFolder, plan: OpPlan, selectedCount: Int) async -> Bool {
        pendingFavoriteTransfer?.reply.answer(false)
        let reply = FavoriteConfirmReply()
        withAnimation(.easeOut(duration: 0.15)) {
            pendingFavoriteTransfer = FavoriteTransferRequest(mode: mode, folder: folder, plan: plan, selectedCount: selectedCount, reply: reply)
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
        let moves = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.moveToFavorite(index)),
                         title: String(localized: "移动到“\(FavoriteFolders.menuName(folder.name))”", comment: "菜单：移动到常用文件夹（TF-T09）；%@ 是文件夹名"),
                         shortcut: MenuShortcut(key: "\(index + 1)", option: true), enabled: canMove, help: moveHelp)
        }
        let copies = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.copyToFavorite(index)),
                         title: String(localized: "复制到“\(FavoriteFolders.menuName(folder.name))”", comment: "菜单：复制到常用文件夹（TF-T10）；%@ 是文件夹名"),
                         enabled: canTransfer)
        }
        return moves + copies
    }
}
