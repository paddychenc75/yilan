import AppKit

// 图标视图里的文件夹格子（v0.8 第六部分 FT25 至 FT27、FT29 至 FT32，技术方案 1、3.3 至 3.8）。
// 文件夹不变成 MediaItem：items、allItems 仍然只有照片和视频，图标视图把 subfolders 和 items 拼起来显示，文件夹在前。
// 选中集合 grid.selection 里文件夹和照片混在一起；对照片做的事一律经 selectedItems（只挑 items 里的），所以自然跳过文件夹。
// 文件夹格子只能进去、加进收藏、在访达中显示、拷贝路径、在里面新建文件夹：没有任何删除、移动、改名的入口（GF-140、GF-141）。

/// 图标视图里的一格：一个子文件夹，或者一张照片（视频、合成的一项）
enum GridEntry: Equatable, Sendable {
    case folder(Subfolder)
    case item(MediaItem)

    var url: URL {
        switch self {
        case .folder(let folder): folder.url
        case .item(let item): item.url
        }
    }
}

/// 图标视图的数据源：文件夹在前、照片在后（GF-05）。格子的位置（entry 下标）和照片的位置（items 下标）之间一律经它换算，
/// 免得有文件夹时打开、删除、评星打到别的照片上（技术方案第 5 节“索引换算错”）
struct GridEntries: Equatable, Sendable {
    let folders: [Subfolder]
    let items: [MediaItem]

    var count: Int { folders.count + items.count }
    var isEmpty: Bool { count == 0 }

    /// 第 index 格
    func entry(at index: Int) -> GridEntry? {
        guard index >= 0 else { return nil }
        if index < folders.count { return .folder(folders[index]) }
        let i = index - folders.count
        return i < items.count ? .item(items[i]) : nil
    }

    /// 第 index 格是照片时，它在 items 里的下标；是文件夹或越界时 nil
    func itemIndex(forEntry index: Int) -> Int? {
        let i = index - folders.count
        return index >= 0 && i >= 0 && i < items.count ? i : nil
    }

    /// items 里第 index 张在第几格
    func entryIndex(forItem index: Int) -> Int? {
        index >= 0 && index < items.count ? index + folders.count : nil
    }

    /// 这个 URL 在第几格（文件夹或照片）
    func index(of url: URL) -> Int? {
        if let i = folders.firstIndex(where: { $0.url == url }) { return i }
        return items.firstIndex { $0.url == url }.map { $0 + folders.count }
    }

    /// 全部格子的 URL，按格子的顺序（GridSelection 的方向键、⇧ 点按按这一串走，GF-49）
    var urls: [URL] { folders.map(\.url) + items.map(\.url) }
}

extension BrowserModel {
    /// 图标视图的数据源：文件夹在前、照片在后
    var gridEntries: GridEntries { GridEntries(folders: subfolders, items: items) }
    /// 图标视图全部格子的 URL，文件夹在前
    var gridEntryURLs: [URL] { subfolders.isEmpty ? itemURLs : subfolders.map(\.url) + itemURLs }

    /// 这个 URL 是不是一个文件夹格子
    func isFolderEntry(_ url: URL) -> Bool { subfolderURLs.contains(url) }

    /// 选中的文件夹格子，按格子的顺序
    var selectedFolders: [Subfolder] {
        let selection = grid.selection
        guard !subfolders.isEmpty, !selection.isEmpty else { return [] }
        return subfolders.filter { selection.contains($0.url) }
    }

    /// 选中了几个文件夹格子（选中集合里只会有眼前的格子，列表一变就收拾过）
    var selectedFolderCount: Int {
        guard isGrid, !subfolders.isEmpty else { return 0 }
        return grid.selection.count - selectedItems.count
    }

    /// 只选了文件夹格子、一张照片都没选（GF-29：信息按钮灰、I 没有反应）
    var gridSelectsOnlyFolders: Bool { isGrid && !grid.selection.isEmpty && selectedFolderCount == grid.selection.count }

    /// 这个文件夹里没有照片，只有子文件夹（GF-65）：只能用图标视图
    var showsOnlySubfolders: Bool { hasOpenedFolder && allItems.isEmpty && !subfolders.isEmpty }

    /// 画廊视图这时不能用（GF-66）
    var galleryUnavailable: Bool { showsOnlySubfolders }

    /// 什么都没有的文件夹（没有照片，也没有能显示的子文件夹）：空文件夹卡片（GF-70、GF-71）
    var showsEmptyFolderCard: Bool { hasOpenedFolder && allItems.isEmpty && subfolders.isEmpty }

    /// 筛选后照片一张不剩、但有文件夹格子（GF-73）：格子下面另起一行“没有符合条件的照片”
    var showsGridNoMatchRow: Bool {
        isGrid && hasOpenedFolder && !subfolders.isEmpty && !allItems.isEmpty && items.isEmpty
    }

    // MARK: - 子文件夹变了（打开、同步、自己新建，GF-100 至 GF-104）

    /// subfolders 的 didSet：选中集合跟着收拾（被删、被挪走的去掉，改名的跟过去），只剩子文件夹时换成图标视图
    func subfoldersDidChange(old: [Subfolder]) {
        if isGrid {
            grid = GridSelection.reconcile(grid, items: gridEntryURLs, oldItems: old.map(\.url) + itemURLs, renamed: gridPendingRenames)
            gridPendingRenames = [:]
            gridKnownURLs = gridEntryURLs
            syncCurrentToGrid()
        }
        enforceGridIfOnlySubfolders()
    }

    /// 同步读到的子文件夹（applySync）：nil = 这次没读子文件夹，不动。按文件编号认出改名的，选中跟过去（GF-101）
    func syncSubfolders(_ fresh: [Subfolder]?) {
        guard let fresh, fresh != subfolders else { return }
        let oldByID = Dictionary(subfolders.compactMap { f in f.fileID.map { ($0, f.url) } }, uniquingKeysWith: { a, _ in a })
        let freshURLs = Set(fresh.map(\.url))
        for folder in fresh {
            guard let id = folder.fileID, let was = oldByID[id], was != folder.url, !freshURLs.contains(was) else { continue }
            gridPendingRenames[was] = folder.url
        }
        subfolders = fresh
    }

    /// 一览自己在当前文件夹里建了一个文件夹（⇧⌘N、⌃⌘N）：当场出现格子，按名字排进去，不选中（GF-103a）
    func insertCreatedSubfolder(_ url: URL) {
        guard let folder = folderURL, url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path else { return }
        let standard = url.standardizedFileURL
        guard !subfolders.contains(where: { $0.url.standardizedFileURL == standard }) else { return }
        let id = (try? standard.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
            .flatMap { ($0 as? NSNumber)?.uint64Value }
        let entry = Subfolder(url: URL(fileURLWithPath: standard.path, isDirectory: true), fileID: id)
        subfolders = FolderIO.sortSubfolders(subfolders + [entry])
    }

    /// 一览自己删掉了当前文件夹里的一个文件夹（撤销“用所选项新建文件夹”后空了删掉）：格子当场消失
    func removeSubfolderEntry(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard subfolders.contains(where: { $0.url.standardizedFileURL.path == path }) else { return }
        subfolders.removeAll { $0.url.standardizedFileURL.path == path }
    }

    /// 文件夹里没有照片、只有子文件夹，而这时在画廊视图（打开时、移走或删掉最后一张时，GF-65、GF-68）：
    /// 换成图标视图，不记成“上次的视图”
    func enforceGridIfOnlySubfolders() {
        guard !applyingScan, showsOnlySubfolders, viewMode == .gallery, edit == nil else { return }
        stopSlideshow(.auto)
        if filterPanelOpen { closeFilterPanel() }
        fillWindow = false
        if isFullScreen { toggleFullScreen() }
        suspendStage()
        cameFromGrid = false
        viewSwitch = nil
        viewMode = .grid
        grid = .empty
        gridKnownURLs = gridEntryURLs
        syncCurrentToGrid()
    }

    // MARK: - 进出文件夹（GF-36 至 GF-47）

    /// 进这个子文件夹（双击、回车、⌘↓、右键“打开”）。不能换文件夹时出警告条、不换（GF-47）
    func enterFolder(_ folder: Subfolder) {
        guard isGrid, hasOpenedFolder else { return }
        if sidebarSwitchBlocked() { return }
        open(folder.url, asFolder: true, via: .descend)
    }

    /// 回车、⌘↓ 要进的文件夹：焦点在选中的文件夹格子上时是它（GF-38、GF-39）
    var focusedFolderToEnter: Subfolder? {
        guard let focus = grid.focus, grid.selection.contains(focus), isFolderEntry(focus) else { return nil }
        return subfolders.first { $0.url == focus }
    }

    /// 打开成功之后：新文件夹是刚才那个的上一级（或更上面）时，只选中路径经过的那个子文件夹格子，它是焦点、滚到看得见（GF-45、GF-46）
    func selectChildAfterAscending(from previous: URL?) {
        guard isGrid, let previous, let folder = folderURL else { return }
        let base = folder.standardizedFileURL.path
        let prev = previous.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard prev.hasPrefix(prefix) else { return }
        let firstComponent = String(prev.dropFirst(prefix.count).split(separator: "/").first ?? "")
        guard !firstComponent.isEmpty,
              let child = subfolders.first(where: { $0.url.standardizedFileURL.lastPathComponent == firstComponent }) else { return }
        grid = .single(child.url)
        gridKnownURLs = gridEntryURLs
        syncCurrentToGrid()
        requestGridScroll(to: child.url)
    }

    // MARK: - 文件夹格子的右键菜单（GF-90 至 GF-99，技术方案 3.8）

    /// 右键文件夹格子：不在选中里时先只选中它（GF-91）
    func prepareFolderContextMenu(_ folder: Subfolder) {
        if !grid.selection.contains(folder.url) { gridClick(folder.url, command: false, shift: false) }
    }

    /// 格子的已知状态（技术方案 3.8）：卷只读从卷表拿，能不能写不知道（打开菜单不碰盘，SB-170），其余为 false
    func gridFolderFacts(_ folder: Subfolder) -> SidebarFolderFacts {
        let path = folder.url.standardizedFileURL.path
        let volumes = sidebar.volumes
        let readOnly = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint))
            .flatMap { mp in volumes.first { $0.mountPoint == mp } }?.readOnly ?? false
        return SidebarFolderFacts(url: URL(fileURLWithPath: path, isDirectory: true), volumeReadOnly: readOnly,
                                  writable: readOnly ? false : nil, unreachable: false, denied: false, missing: false)
    }

    /// 菜单最前面的“打开”能不能点（GF-92、GF-47）
    var canEnterFolder: Bool { isGrid && canSwitchFolder }

    /// 文件夹格子右键菜单“打开”下面的几项（GF-90）：在访达中显示、拷贝路径 ／ 加入（移除）个人收藏、设为常用文件夹 › ／ 新建文件夹…。
    /// 项和文字取乙的接口 C（folderMenu），按画板 559 的顺序重排；没有“推出”。接口 C 还没给出项时按同一套文字自己排
    func gridFolderMenu(for folder: Subfolder) -> [SidebarMenuEntry] {
        let facts = gridFolderFacts(folder)
        var shared = folderMenu(for: facts.url, facts: facts).filter { $0.kind != .separator }
        if shared.isEmpty { shared = gridFolderMenuFallback(facts) }
        func pick(_ match: (SidebarMenuEntry) -> Bool) -> [SidebarMenuEntry] { shared.filter(match) }
        let finder = pick {
            if case .command(.reveal) = $0.kind { return true }
            if case .command(.copyPath) = $0.kind { return true }
            return false
        }
        let favorites = pick {
            if case .command(.addFavorite) = $0.kind { return true }
            if case .command(.removeFavorite) = $0.kind { return true }
            if case .favoriteSlots = $0.kind { return true }
            return false
        }
        let create = pick { if case .command(.newFolder) = $0.kind { return true }; return false }
        return [finder, favorites, create].filter { !$0.isEmpty }.joined(separator: [.separator]).map { $0 }
    }

    /// 接口 C 还是空的时候用：和边栏行的右键菜单同一套文字（SB-T22 至 SB-T27）
    private func gridFolderMenuFallback(_ facts: SidebarFolderFacts) -> [SidebarMenuEntry] {
        let path = facts.url.standardizedFileURL.path
        var entries: [SidebarMenuEntry] = [
            SidebarMenuEntry(kind: .command(.reveal(NodeID(root: SidebarRootID(kind: .bootVolume, key: "/"), path: path))),
                             title: String(localized: "在访达中显示"), shortcut: MenuShortcut(key: "r", command: true, shift: true)),
            SidebarMenuEntry(kind: .command(.copyPath(path)), title: String(localized: "拷贝路径", comment: "边栏右键菜单（SB-T24）")),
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
        entries.append(SidebarMenuEntry(kind: .command(.newFolder(facts.url)), title: String(localized: "新建文件夹…", comment: "边栏右键菜单（SB-T22）"),
                                        enabled: sidebarCanNewFolder(facts)))
        return entries
    }

    /// 选了格子右键菜单里的一项。加入、移出个人收藏多一条提示条（GF-78、GF-79），别的和边栏行一样（GF-93 至 GF-96）
    func performGridFolderMenu(_ command: SidebarMenuCommand, folder: Subfolder) {
        let name = FolderDisplayName.name(of: folder.url)
        switch command {
        case .addFavorite(let url):
            guard sidebar.addFavorites([url]) > 0 else { return }
            showToast(symbol: "checkmark.circle", text: String(localized: "已把“\(name)”加入个人收藏", comment: "GF-T10：从文件夹格子加入个人收藏；%@ 是文件夹名"),
                      duration: 2)
        case .removeFavorite(let path):
            sidebar.removeFavorite(path: path)
            showToast(symbol: "checkmark.circle", text: String(localized: "已把“\(name)”从个人收藏中移除", comment: "GF-T11：从文件夹格子移出个人收藏；%@ 是文件夹名"),
                      duration: 2)
        case .reveal:
            // 在访达里打开当前文件夹并选中这个子文件夹（GF-93，同 SB-163）
            NSWorkspace.shared.activateFileViewerSelecting([folder.url])
        default:
            performSidebarMenu(command)
        }
    }

    /// 在访达中显示选中的格子（GF-61）：照片的文件和选中的文件夹一起选中显示
    func revealGridSelection() {
        let urls = selectedItems.flatMap { grouping.files(of: $0) }.map(\.url) + selectedFolders.map(\.url)
        guard !urls.isEmpty else { return }
        handOff.reveal(urls)
    }

    // MARK: - 拖动（GF-80 至 GF-85、GF-110 至 GF-119）

    /// 按住文件夹格子拖（GF-83、GF-84，技术方案 3.6）：一次只拖按住的这一个，不管还选了什么；拖动板上只有 .yilanFolderDrag，
    /// 鼠标带着文件夹图形，原来的格子变淡。拖不出一览，放下后也从不碰文件（FolderDragSource）
    func beginFolderDrag(_ folder: Subfolder, event: NSEvent, from view: NSView, image: NSImage?) {
        guard isGrid, canBeginItemDrag, gridDragging.isEmpty, subfolders.contains(folder) else { return }
        let item = NSDraggingItem(pasteboardWriter: FolderDragWriter(folder.url))
        let size = image?.size ?? CGSize(width: 72, height: 54)
        let origin = view.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: origin.x - size.width / 2, y: origin.y - size.height / 2, width: size.width, height: size.height),
                              contents: image)
        gridDragging = [folder.url]
        let source = FolderDragSource { [weak self] in self?.gridDragging = [] }
        gridDragSource = source
        let session = view.beginDraggingSession(with: [item], event: event, source: source)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    /// 照片拖到这个文件夹格子上能不能放（GF-114）：拖动开始时在选中里的不算（拖到自己身上）；
    /// 当前文件夹在只读盘上时都不算；没做 FT31 时都不算（GF-119）。能不能写一时不知道的照 DR-06 照样能放
    func gridFolderAcceptsPhotoDrop(_ folder: Subfolder, dragged: Set<URL>) -> Bool {
        guard BuildFeature.dragToSidebar.isBuilt, isGrid, subfolders.contains(folder), !dragged.contains(folder.url) else { return false }
        return !gridFolderFacts(folder).volumeReadOnly
    }

    /// 照片放到文件夹格子上移动还是拷贝（GF-113，同 DR-07、DR-08）
    func gridFolderDropMode(_ paths: [String], to folder: Subfolder, modifiers: NSEvent.ModifierFlags) -> BatchTransfer.Mode {
        DropDecision.operation(source: paths.first ?? "", target: folder.url.standardizedFileURL.path,
                               mountPoints: sidebar.dropMountPoints, modifiers: modifiers)
    }

    /// 松手：和拖到边栏同一个函数（GF-113、GF-118）
    func dropPhotosOnFolderTile(_ paths: [String], folder: Subfolder, modifiers: NSEvent.ModifierFlags) {
        dropPhotos(paths, to: folder.url, mode: gridFolderDropMode(paths, to: folder, modifiers: modifiers))
    }
}


/// 文件夹格子的拖动源（GF-84，实验 E1）：一览外面一律不接（掩码 []，访达、桌面、程序坞的废纸篓、别的应用都放不下）；
/// 一览里面只给边栏的个人收藏“链接”。拖动结束时不管系统回报什么操作（哪怕是“删除”）都只恢复格子，不碰任何文件
final class FolderDragSource: NSObject, NSDraggingSource {
    private let onEnd: @MainActor () -> Void
    init(onEnd: @escaping @MainActor () -> Void) { self.onEnd = onEnd }

    nonisolated static func mask(for context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [] : [.link, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.mask(for: context)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { finish(operation) }
    }

    /// 拖动结束：回报什么操作都一样，只恢复格子（实验 E1：程序坞的废纸篓会回报 .delete，这里照样不碰文件）
    @MainActor
    func finish(_ operation: NSDragOperation) {
        onEnd()
    }
}
