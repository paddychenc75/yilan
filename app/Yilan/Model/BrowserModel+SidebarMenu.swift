import AppKit

// 边栏的右键菜单（技术方案第二部分做法 A12，SB-159 至 SB-170、MN-23 至 MN-27）。
// 这里只排项、定灰不灰（纯数据，可单测）；变成系统菜单在 SidebarOutline（ContextMenuPresenter.makeMenu(entries:)）。
// 打开菜单时不碰盘：灰不灰只看边栏已经知道的（SidebarFolderFacts，SB-170、FV-95）。

/// 边栏右键菜单里选了一项要做的事
enum SidebarMenuCommand: Equatable, Sendable {
    /// 新建文件夹…（SB-162）：在这个文件夹里建，对话框见 NF
    case newFolder(URL)
    /// 在访达中显示（SB-163、GF-93）：边栏的行和图标视图的文件夹格子都按 URL（文件夹格子没有 NodeID，接口 C）
    case reveal(URL)
    /// 拷贝路径（SB-164）
    case copyPath(String)
    /// 加入个人收藏，加在最后（SB-165）
    case addFavorite(URL)
    /// 从个人收藏中移除（SB-165、SB-58）
    case removeFavorite(String)
    /// 推出这个盘（SB-167、FT11）：挂载点
    case eject(String)
}

/// 边栏右键菜单的一行
struct SidebarMenuEntry: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case command(SidebarMenuCommand)
        /// 设为常用文件夹 ›（第三部分给的子菜单，FV-88 至 FV-99）
        case favoriteSlots(FileMenuItem)
        case separator
    }

    var kind: Kind
    var title = ""
    /// 右边写的键（只是显示，作用对象是右键点的那个文件夹，MN-27）
    var shortcut: MenuShortcut? = nil
    var enabled = true

    static let separator = SidebarMenuEntry(kind: .separator)
}

extension BrowserModel {
    /// 这一行已经知道的状态。当前文件夹能不能写打开时已经在后台读过（folderWritable），右键它时用上；别的行不知道（nil）
    func sidebarFolderFacts(_ id: NodeID) -> SidebarFolderFacts {
        let isCurrent = folderURL.map { VolumeTable.normalized($0.standardizedFileURL.path) == id.path } ?? false
        return sidebar.facts(for: id, writable: isCurrent && !folderUnreadable ? folderWritable : nil)
    }

    /// “新建文件夹…”能不能点（SB-168 至 SB-170）：连不上、找不到、批量进行中、只读的盘、知道不能写时灰；
    /// 还不知道能不能写的照样能点，在对话框里说明（NF-18、NF-19）
    func sidebarCanNewFolder(_ facts: SidebarFolderFacts) -> Bool {
        frameRequest == nil && !facts.unreachable && !facts.missing && !facts.volumeReadOnly
            && facts.writable != false && !batchRunning && !batchModalOpen
    }

    /// 右键这一行弹出的菜单（SB-159、SB-244、MN-23 至 MN-25）：接口 C 的那几项，是盘时再加推出。组标题、说明行不是 NodeID，
    /// 不会到这里（SB-161）
    func sidebarMenu(for id: NodeID) -> [SidebarMenuEntry] {
        guard frameRequest == nil else { return [] }
        var entries = folderMenu(for: URL(fileURLWithPath: id.path, isDirectory: true), facts: sidebarFolderFacts(id))
        // 推出“盘名”（SB-167、FT11）：只有“位置”里可推出的盘那一行有（SB-151）；不灰，推不出去时按 SB-156、SB-157 说明。
        // 没做 FT11 时没有这一项和它上面的分隔线（SB-158、MN-26）
        if BuildFeature.eject.isBuilt, sidebar.isVolumeRow(id),
           let volume = sidebar.volumes.first(where: { $0.mountPoint == id.root.key }), volume.ejectable {
            entries.append(.separator)
            entries.append(SidebarMenuEntry(kind: .command(.eject(volume.mountPoint)), title: Self.ejectTitle(volume.name)))
        }
        return entries
    }

    /// 接口 C（v0.8 第六部分，技术方案 3.8、10.6；乙给、甲用）：按 URL 和已经知道的状态出一个文件夹的右键菜单里共用的几项，
    /// 边栏的行和图标视图的文件夹格子共用（GF-90、GF-98）。顺序照边栏行（SB-159）：新建文件夹…；分隔；在访达中显示 ⇧⌘R、拷贝路径；
    /// 分隔；加入个人收藏 / 从个人收藏中移除、设为常用文件夹 ›。没有“推出”（只有边栏里盘那一行有，sidebarMenu 自己加）。
    /// 文件夹格子要“打开 ⌘↓”放最前、“新建文件夹…”放最后（GF-90），由甲按 kind 重排；facts 用 sidebar.facts(forFolder:)
    func folderMenu(for url: URL, facts: SidebarFolderFacts) -> [SidebarMenuEntry] {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        let reachable = !facts.unreachable && !facts.missing
        var entries: [SidebarMenuEntry] = [
            SidebarMenuEntry(kind: .command(.newFolder(facts.url)), title: String(localized: "新建文件夹…", comment: "边栏右键菜单（SB-T22）"),
                             enabled: sidebarCanNewFolder(facts)),
            .separator,
            SidebarMenuEntry(kind: .command(.reveal(URL(fileURLWithPath: path, isDirectory: true))), title: String(localized: "在访达中显示"),
                             shortcut: MenuShortcut(key: "r", command: true, shift: true), enabled: reachable),
            SidebarMenuEntry(kind: .command(.copyPath(path)), title: String(localized: "拷贝路径", comment: "边栏右键菜单（SB-T24）")),
            .separator,
        ]
        if sidebar.isFavorite(path) {
            entries.append(SidebarMenuEntry(kind: .command(.removeFavorite(path)),
                                            title: String(localized: "从个人收藏中移除", comment: "边栏右键菜单（SB-T26）")))
        } else {
            entries.append(SidebarMenuEntry(kind: .command(.addFavorite(facts.url)),
                                            title: String(localized: "加入个人收藏", comment: "边栏右键菜单（SB-T25）")))
        }
        let slots = favoriteSlotSubmenu(for: facts)
        entries.append(SidebarMenuEntry(kind: .favoriteSlots(slots), title: slots.title, enabled: slots.enabled))
        return entries
    }

    func performSidebarMenu(_ command: SidebarMenuCommand) {
        guard frameRequest == nil else { return }
        switch command {
        case .newFolder(let url):
            // 在右键的这个文件夹里新建（SB-162、NF-03）；没打开文件夹（欢迎页）时也能用
            requestNewFolder(in: url)
        case .reveal(let url):
            revealSidebarFolder(url)
        case .copyPath(let path):
            // 完整路径作为文字放进剪贴板，不出提示条（SB-164）
            let board = AppPasteboard.shared
            board.clearContents()
            board.setString(path, forType: .string)
        case .addFavorite(let url):
            sidebar.addFavorites([url])
        case .removeFavorite(let path):
            sidebar.removeFavorite(path: path)
        case .eject(let mountPoint):
            ejectVolume(mountPoint)
        }
    }
}
