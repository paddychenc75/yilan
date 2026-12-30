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
    var skippedFolderNote: String? = nil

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
        let folderNote = skippedFolderNote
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
            // 检查回来时正好有删除、撤销、保存或别的移动在进行（v0.8 RV-08）：等它做完再送，不悄悄作废。
            // 等的期间 favoriteSending 一直占着：再按没有反应，菜单项是灰的（FV-57、FV-85）
            while trashBusy || batchRunning { try? await Task.sleep(for: .milliseconds(50)) }
            favoriteSending = false
            // ⑦ 检查期间换了文件夹：这一次什么都不做、不建、不提示（FV-127）
            guard folderURL.map({ $0.standardizedFileURL.path == here.standardizedFileURL.path }) == true else { return }
            // 检查期间开了确认框或对话框（v0.8 RV-08）：同 FV-127，这一次不送、什么都不动
            guard pendingDelete == nil, !batchModalOpen, !pairCheckRunning else { return }
            // 等的期间被删掉、移走的那几张不再送（只送还在列表里的）；一张都不剩就什么都不做
            let present = Set(allItems.map { $0.url.standardizedFileURL.path })
            let targets = targets.filter { present.contains($0.url.standardizedFileURL.path) }
            guard !targets.isEmpty else { return }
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
                                                    destination: destination, isNew: check == .willCreate,
                                                    folderNote: folderNote) else { return false }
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
            text = String(localized: "找不到当前文件夹，什么都没动。", comment: "警告条：送到常用文件夹时当前文件夹不见了（FV-118、FV-T34）")
        case .unreachable(let volume):
            text = String(localized: "“\(volume)”现在连不上，什么都没动。", comment: "警告条：当前文件夹所在的网络盘连不上（FV-58、FV-T32）；%@ 是盘名")
        case .topLevel(let volume):
            text = String(localized: "“\(volume)”已经是盘的最上层，旁边没有地方放“\(name)”，什么都没动。",
                          comment: "警告条：当前文件夹旁边的、当前文件夹是盘的最上层（FV-52、FV-T31）；盘名、常用文件夹的名字")
        case .occupied(let parent):
            text = Self.favoriteOccupiedText(parent: parent, name: name)
        case .readOnlyVolume(let volume):
            text = String(localized: "“\(volume)”是只读的，没有建“\(name)”，什么都没动。",
                          comment: "警告条：要建常用文件夹的地方所在的盘是只读的（FV-56 ③、FV-T27）；盘名、常用文件夹的名字")
        case .noPermission(let parent):
            text = String(localized: "没有权限在“\(parent)”里建“\(name)”，什么都没动。",
                          comment: "警告条：要建常用文件夹的地方没有写入权限（FV-56 ④、FV-T28）；要建在的文件夹名、常用文件夹的名字")
        case .notWritable:
            text = String(localized: "没有权限写入“\(name)”，什么都没动。", comment: "警告条：常用文件夹已有但不能写（FV-56 ⑤、FV-T29）；%@ 是名字")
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
                            destination: URL? = nil, isNew: Bool = false, folderNote: String? = nil) async -> Bool {
        pendingFavoriteTransfer?.reply.answer(false)
        let reply = FavoriteConfirmReply()
        let target = destination ?? folder.fixedURL ?? URL(fileURLWithPath: "/")
        withAnimation(.easeOut(duration: 0.15)) {
            pendingFavoriteTransfer = FavoriteTransferRequest(mode: mode, folder: folder, destination: target, isNew: isNew, plan: plan,
                                                              selectedCount: selectedCount, reply: reply, skippedFolderNote: folderNote)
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

    /// 右键菜单和「文件」菜单里的那一组（FV-80 至 FV-86、MN-01、MN-19、MN-20）：先全部「移动到“名字”」，再全部「复制到“名字”」。
    /// 一个都没设时返回空（菜单和 0.6 一样）。文件夹在不在不查（菜单不碰磁盘，FV-85）；多选时文字也不带数量
    func favoriteMenuItems(_ context: FileMenuContext) -> [FileMenuItem] {
        let list = settings.favoriteFolders
        guard !list.isEmpty, context != .more, context != .menuBarView else { return [] }
        // 和「移动到文件夹…」「复制到文件夹…」完全相同的可用条件（0.7 MN-05、TF-27）；上一次的检查还没回来时也是灰的（FV-85、FV-57）。
        // 不因为“旁边没有位置”“正看着的就是它”“只读”变灰：点了按 FV-52 至 FV-58 提示。因为受保护变灰时悬停说明原因
        let moveHelp = canTransfer && !canMove ? moveProtectedHint : nil
        // “送到第 N 个常用文件夹”的键只写在这一块选的方式那一项上（FV-82、KC-145），读按键数据；没有键时两项都不写
        let moves = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.moveToFavorite(index)),
                         title: String(localized: "移动到“\(FavoriteFolders.menuName(folder.displayName))”", comment: "菜单：移动到常用文件夹（TF-T09）；%@ 是文件夹名"),
                         shortcut: folder.mode == .move ? menuShortcut(.favorite(index)) : nil, enabled: canMove && !favoriteSending,
                         help: moveHelp, note: Self.favoritePlaceNote(folder.place))
        }
        let copies = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.copyToFavorite(index)),
                         title: String(localized: "复制到“\(FavoriteFolders.menuName(folder.displayName))”", comment: "菜单：复制到常用文件夹（TF-T10）；%@ 是文件夹名"),
                         shortcut: folder.mode == .copy ? menuShortcut(.favorite(index)) : nil, enabled: canTransfer && !favoriteSending,
                         note: Self.favoritePlaceNote(folder.place))
        }
        return moves + copies
    }

    /// 菜单项名字后面的小灰字（FV-83、FV-121）：相对位置写在哪，固定的没有
    static func favoritePlaceNote(_ place: FavoriteFolder.Place) -> String? {
        switch place {
        case .fixed: nil
        case .inside: String(localized: "当前文件夹里", comment: "菜单项后面的小灰字：常用文件夹在当前文件夹里（FV-T19）")
        case .beside: String(localized: "当前文件夹旁边", comment: "菜单项后面的小灰字：常用文件夹在当前文件夹旁边（FV-T20）")
        }
    }

    // MARK: - 边栏里设为常用文件夹（v0.8 SP9，FV-88 至 FV-99，技术方案第三部分 2.10）

    /// 边栏右键菜单的“设为常用文件夹 ›”（第零部分 1.4）：子菜单列已设的每一个“第 N 个”，后面小灰字写它现在是什么、右边写它的键；
    /// 没设满时再加下一个空位（FV-89、FV-90）。facts 是边栏这一行已经知道的状态，打开菜单不碰磁盘（FV-95）
    func favoriteSlotSubmenu(for facts: SidebarFolderFacts) -> FileMenuItem {
        favoriteSlotFacts = facts
        let list = Array(settings.favoriteFolders.prefix(FavoriteFolders.limit))
        // 已经是第 K 个（FV-97）：只比固定的文件夹的标准化路径（不解析替身，同 0.7 TF-12 的“同一个”在选了之后由 setting 再认一次）
        let path = facts.url.standardizedFileURL.path
        let already = list.firstIndex { $0.place == .fixed && $0.path.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == path }
        var rows = list.enumerated().map { index, folder in
            FileMenuItem(kind: .action(.setFavoriteSlot(index, facts.url)), title: Self.favoriteSlotTitle(index),
                         shortcut: menuShortcut(.favorite(index)), enabled: already == nil,
                         mark: already == index ? .all : nil, note: Self.favoriteSlotNote(folder))
        }
        if list.count < FavoriteFolders.limit {
            let index = list.count
            rows.append(FileMenuItem(kind: .action(.setFavoriteSlot(index, facts.url)), title: Self.favoriteSlotTitle(index),
                                     shortcut: menuShortcut(.favorite(index)), enabled: already == nil,
                                     note: String(localized: "现在空着", comment: "设为常用文件夹子菜单的小灰字：这个位置还没设（FV-T41）")))
        }
        // 整项变灰、子菜单打不开（FV-95、SB-168、SB-169）：不能写、连不上、没有权限访问、找不到；批量进行中、确认框开着
        let gray = facts.volumeReadOnly || facts.writable == false || facts.unreachable || facts.denied || facts.missing
            || batchRunning || batchModalOpen
        return FileMenuItem(kind: .submenu(rows), title: String(localized: "设为常用文件夹", comment: "边栏右键菜单（SB-T27）"),
                            enabled: !gray)
    }

    /// 子菜单的行：“第 N 个”（FV-T37）
    static func favoriteSlotTitle(_ index: Int) -> String {
        String(localized: "第 \(index + 1) 个", comment: "FV-T37：设为常用文件夹子菜单的行；%lld 是第几个")
    }

    /// 子菜单的小灰字：这个位置现在是什么（FV-89、FV-T38 至 FV-T40）
    static func favoriteSlotNote(_ folder: FavoriteFolder) -> String {
        let name = FavoriteFolders.menuName(folder.displayName)
        return switch folder.place {
        case .inside: String(localized: "现在是当前文件夹里的“\(name)”", comment: "设为常用文件夹子菜单的小灰字（FV-T38）；%@ 是名字")
        case .beside: String(localized: "现在是当前文件夹旁边的“\(name)”", comment: "设为常用文件夹子菜单的小灰字（FV-T39）；%@ 是名字")
        case .fixed: String(localized: "现在是“\(name)”", comment: "设为常用文件夹子菜单的小灰字（FV-T40）；%@ 是文件夹名")
        }
    }

    /// 把第 index 个（从 0 数）换成 folder 这个固定的文件夹（FV-91 至 FV-93、FV-96、FV-98）。
    /// 取卷标识、认“同一个文件夹”、knownWritable 为 nil 时查能不能写都在读盘队上做（本机盘几毫秒，看起来是立即）。
    /// 种类变成固定的，记着的相对位置的名字保留，方式沿用这个位置原来的（空位是移动）——都由 FavoriteFolders.setting 做。
    /// 不能写：什么都不变，出 0.7 TF-T28 的警告条；结果是重复（经过替身才认出是同一个）：什么都不变、不提示（同 0.7 TF-12）
    func setFavoriteSlot(_ index: Int, folder url: URL, knownWritable: Bool?) {
        guard (0..<FavoriteFolders.limit).contains(index), index <= settings.favoriteFolders.count,
              !batchRunning, !batchModalOpen else { return }
        var probe = favoriteSlotProbe
        if knownWritable == true { probe.isWritable = { _ in true } }
        Task {
            // 查的这一会儿设置页里可能又改了：以改完的列表为准再算一次（最多三次，正常一次就过）
            for _ in 0..<3 {
                let list = settings.favoriteFolders
                guard index <= list.count else { return }
                let result = await DiskQueues.shared.run(for: url) { [probe] in FavoriteFolders.setting(url, at: index, in: list, probe: probe) }
                guard settings.favoriteFolders == list else { continue }
                applyFavoriteSlot(result, index: index, list: list)
                return
            }
        }
    }

    private func applyFavoriteSlot(_ result: FavoriteFolders.AddResult, index: Int, list: [FavoriteFolder]) {
        switch result {
        case .added(let next):
            guard next != list, next.indices.contains(index) else { return }
            let before = list.indices.contains(index) ? list[index] : nil
            let after = next[index]
            settings.favoriteFolders = next
            undoHistory.push(.favoriteSlot(FavoriteSlotChange(index: index, before: before, after: after)))
            let name = after.displayName
            let text = before == nil
                ? String(localized: "第 \(index + 1) 个常用文件夹设成了“\(name)”", comment: "提示条：边栏里设到空位之后（FV-92、FV-T43）；第几个、文件夹名")
                : String(localized: "第 \(index + 1) 个常用文件夹改成了“\(name)”", comment: "提示条：边栏里替换之后（FV-92、FV-T42）；第几个、文件夹名")
            // “撤销 ⌘Z”前面不画圆点（画板 536 “替换之后”，和送到常用文件夹的提示条一样）
            showToast(symbol: "folder", text: text, detail: String(localized: "撤销"),
                      action: .undo, duration: 4, dotless: true)
        case .readOnly(let name):
            showToast(symbol: "exclamationmark.triangle",
                      text: String(localized: "“\(name)”是只读的，不能设为常用文件夹", comment: "设置：选的文件夹不能写（TF-T28）；%@ 是文件夹名"),
                      tone: .warning, solid: true, duration: 4)
        case .duplicate, .full:
            return
        }
    }

    /// 撤销“设为常用文件夹”（FV-93）：这个位置变回替换前的样子；原来是空位的，去掉和替换后一样的那一块（找不到就什么都不做）。
    /// 设置页在这期间又改过这个位置也照样恢复（以撤销记录为准）。提示条消失，不另出提示
    func undoFavoriteSlot(_ change: FavoriteSlotChange) {
        var list = settings.favoriteFolders
        if let before = change.before {
            if list.indices.contains(change.index) {
                list[change.index] = before
            } else if list.count < FavoriteFolders.limit {
                list.append(before)
            }
        } else if let i = list.firstIndex(of: change.after) {
            list.remove(at: i)
        }
        if list != settings.favoriteFolders { settings.favoriteFolders = list }
        if toast?.action == .undo { hideToast() }
    }
}
