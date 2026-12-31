import AppKit

// 图标视图里的文件夹格子（v0.8 第六部分 FT25 至 FT27、FT29 至 FT32，技术方案 1、3.3 至 3.8）。
// 文件夹不变成 MediaItem：items、allItems 仍然只有照片和视频，只有网格混排，未分组时仍文件夹在前。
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

/// 混排只改变格子到原始数组的映射，绝不向 items、放映或批量文件操作注入文件夹。
struct GridEntries: Equatable, Sendable {
    let folders: [Subfolder]
    let items: [MediaItem]
    let groups: [MediaDateSection]
    // 原始序号先是所有文件夹，再是全部媒体。不分组时直接用原始序号。
    private let order: [Int]?
    private let orderedURLs: [URL]?

    var count: Int { folders.count + items.count }
    var isEmpty: Bool { count == 0 }

    init(folders: [Subfolder], items: [MediaItem], rule: GroupRule = .init(),
         capture: [URL: CaptureRecord] = [:], sort: ItemSortOrder = .nameAscending,
         ratings: [URL: Int] = [:], zone: TimeZone = .autoupdatingCurrent) {
        // 不分组仍保留目录优先。只改变网格使用的副本，侧栏目录树继续按显示名称排列。
        if rule.unit == .none, sort.key.isTime {
            self.folders = folders.sorted { a, b in
                let lhs = sort.key.folderDate(a), rhs = sort.key.folderDate(b)
                if let lhs, let rhs, lhs != rhs { return sort.ascending ? lhs < rhs : lhs > rhs }
                if (lhs == nil) != (rhs == nil) { return rhs == nil }
                return FolderScanner.naturalLess(a.url.lastPathComponent, b.url.lastPathComponent)
            }
        } else {
            self.folders = folders
        }
        self.items = items
        guard rule.unit != .none, !folders.isEmpty else {
            order = nil
            orderedURLs = nil
            groups = rule.sections(items, capture: capture, zone: zone)
            return
        }

        // 分组只看所选日期，组内先后只看排序（VA5-108）。文件日期按绝对时间比较，夏令时切换时也和媒体排序一致。
        let base = folders.count
        let stamps = folders.map { rule.date.stamp($0, zone: zone) } + items.map { rule.date.stamp($0, capture: capture, zone: zone) }
        let keys = rule.keys(stamps)
        func clock(_ date: Date) -> Double { CaptureReader.wallClock(of: date, zone: zone) }
        func url(_ i: Int) -> URL { i < base ? folders[i].url : items[i - base].url }
        func rank(_ i: Int) -> Double? {
            switch sort.key {
            case .name: return nil
            case .added, .created, .modified:
                let date = i < base ? sort.key.folderDate(folders[i]) : sort.key.fileDate(of: items[i - base])
                return date?.timeIntervalSince1970
            case .rating:
                return i < base ? 0 : Double(ratings[items[i - base].url] ?? 0)
            case .captureTime:
                if i < base { return sort.key.folderDate(folders[i]).map(clock) }
                return capture[items[i - base].url]?.wallClock ?? clock(items[i - base].modificationDate)
            }
        }
        let ranks = (0..<keys.count).map(rank)
        func before(_ a: Int, _ b: Int) -> Bool {
            if keys[a] != keys[b] { return rule.precedes(keys[a], keys[b]) }
            if sort.key != .name {
                let lhs = ranks[a], rhs = ranks[b]
                if let lhs, let rhs, lhs != rhs { return sort.ascending ? lhs < rhs : lhs > rhs }
                if (lhs == nil) != (rhs == nil) { return rhs == nil }
            }
            let left = url(a).lastPathComponent, right = url(b).lastPathComponent
            return sort.key == .name && !sort.ascending
                ? FolderScanner.naturalLess(right, left) : FolderScanner.naturalLess(left, right)
        }

        // 媒体已按同样的规则排好，只排目录再线性归并，保留媒体之间的相对顺序。
        var merged: [Int] = []
        let end = base + items.count
        merged.reserveCapacity(end)
        var next = base
        for folder in folders.indices.sorted(by: before) {
            while next < end && before(next, folder) {
                merged.append(next)
                next += 1
            }
            merged.append(folder)
        }
        merged.append(contentsOf: next..<end)
        order = merged
        orderedURLs = merged.map(url)
        groups = rule.sections(merged.map { stamps[$0] }, keys: merged.map { keys[$0] })
    }

    func entry(at index: Int) -> GridEntry? {
        guard (0..<count).contains(index) else { return nil }
        let raw = order?[index] ?? index
        return raw < folders.count ? .folder(folders[raw]) : .item(items[raw - folders.count])
    }

    func itemIndex(forEntry index: Int) -> Int? {
        guard (0..<count).contains(index) else { return nil }
        let item = (order?[index] ?? index) - folders.count
        return item >= 0 ? item : nil
    }

    func entryIndex(forItem index: Int) -> Int? {
        guard items.indices.contains(index) else { return nil }
        let raw = index + folders.count
        if let order { return order.firstIndex(of: raw) }
        return raw
    }

    func index(of url: URL) -> Int? {
        if let orderedURLs { return orderedURLs.firstIndex(of: url) }
        if let i = folders.firstIndex(where: { $0.url == url }) { return i }
        return items.firstIndex { $0.url == url }.map { $0 + folders.count }
    }

    var urls: [URL] { orderedURLs ?? (folders.map(\.url) + items.map(\.url)) }
}

extension BrowserModel {
    /// 同一份顺序供渲染、键盘和日期跳转使用。目录或媒体变化时清除，点选和滚动不重新排版。
    var gridEntries: GridEntries {
        let folders = subfolders, media = items
        guard dateGrouping != .none || (!folders.isEmpty && listSortOrder.key.isTime) else {
            return GridEntries(folders: folders, items: media)
        }
        let rule = groupRule
        if let cached = groupedGridCache, cached.rule == rule, cached.sort == listSortOrder { return cached.entries }
        let result = GridEntries(folders: folders, items: media, rule: rule, capture: arrangedCapture,
                                 sort: listSortOrder,
                                 ratings: listSortOrder.key == .rating ? displayRatings : [:])
        groupedGridCache = (rule, listSortOrder, result)
        return result
    }

    var gridEntryURLs: [URL] { subfolders.isEmpty ? itemURLs : gridEntries.urls }

    /// 这个 URL 是不是一个文件夹格子
    func isFolderEntry(_ url: URL) -> Bool { subfolderURLs.contains(url) }

    /// 选中的文件夹格子，按格子的顺序
    var selectedFolders: [Subfolder] {
        let selection = grid.selection
        guard !subfolders.isEmpty, !selection.isEmpty else { return [] }
        if dateGrouping != .none {
            let entries = gridEntries
            return (0..<entries.count).compactMap { index in
                guard case .folder(let folder)? = entries.entry(at: index), selection.contains(folder.url) else { return nil }
                return folder
            }
        }
        return gridEntries.folders.filter { selection.contains($0.url) }
    }

    /// 选中了几个文件夹格子（选中集合里只会有眼前的格子，列表一变就收拾过）
    var selectedFolderCount: Int {
        guard isGrid, !subfolders.isEmpty else { return 0 }
        return grid.selection.count - selectedItems.count
    }

    /// 媒体操作的确认框区分“选了多少格”和“将处理多少项”。
    var skippedFolderNote: String? {
        let count = selectedFolderCount
        return count > 0 ? String(localized: "跳过 \(count) 个文件夹") : nil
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
            let previous = gridKnownURLs.isEmpty ? old.map(\.url) + itemURLs : gridKnownURLs
            grid = GridSelection.reconcile(grid, items: gridEntryURLs, oldItems: previous, renamed: gridPendingRenames)
            gridPendingRenames = [:]
            gridKnownURLs = gridEntryURLs
            syncCurrentToGrid()
        }
        enforceGridIfOnlySubfolders()
    }

    /// 同步读到的子文件夹（applySync）：nil = 这次没读子文件夹，不动。按文件编号认出改名的，选中跟过去（GF-101）
    func syncSubfolders(_ fresh: [Subfolder]?) {
        guard let fresh else { return }
        if let folderURL { sidebar.explorer.recordSubfolders(in: folderURL, entries: fresh, roots: sidebar.list.roots) }
        guard fresh != subfolders else { return }
        let oldByID = Dictionary(subfolders.compactMap { f in f.fileID.map { ($0, f.url) } }, uniquingKeysWith: { a, _ in a })
        let freshURLs = Set(fresh.map(\.url))
        for folder in fresh {
            guard let id = folder.fileID, let was = oldByID[id], was != folder.url, !freshURLs.contains(was) else { continue }
            gridPendingRenames[was] = folder.url
        }
        subfolders = fresh
    }

    /// 一览自己在当前文件夹里建了一个文件夹（⇧⌘N、⌃⌘N）：当场出现格子，按名字排进去，不选中（GF-103a）
    /// 文件编号直接用建好时记下的（st_ino，和 FolderIO 列子文件夹用的 fileIdentifierKey 是同一个数，v0.8 RV-12）：
    /// 之后在访达里被改名，同步时靠它认出来、选中跟过去（GF-101）。不在主线程碰盘
    func insertCreatedSubfolder(_ created: CreatedFolder) {
        let url = created.url
        guard let folder = folderURL, url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path else { return }
        let standard = url.standardizedFileURL
        guard !subfolders.contains(where: { $0.url.standardizedFileURL == standard }) else { return }
        let entry = Subfolder(url: URL(fileURLWithPath: standard.path, isDirectory: true), fileID: created.fileID,
                              creationDate: created.creationDate, modificationDate: created.modificationDate,
                              addedDate: created.addedDate)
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
        guard !applyingScan, showsOnlySubfolders, viewMode == .gallery else { return }
        stopSlideshow(.auto)
        if filterPanelOpen { closeFilterPanel() }
        fillWindow = false
        if isFullScreen { toggleFullScreen() }
        suspendStage()
        cameFromGrid = false
        viewSwitch = nil
        viewMode = .grid
        grid = .empty
        if let saved = previewSelection {
            previewSelection = nil
            grid = restoredPresentationGrid(saved, picking: true)
        }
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

    /// 回车、⌘↓ 进入焦点所在的已选文件夹（GF-38、GF-39），或空状态返回时刚定位的原目录（VA4-02）。
    var focusedFolderToEnter: Subfolder? {
        guard isGrid, let focus = grid.focus, isFolderEntry(focus),
              grid.selection.contains(focus) || (grid.selection.isEmpty && focus == returnedFolderFocus) else { return nil }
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

    /// 格子的已知状态（技术方案 3.8）：用乙的 sidebar.facts(forFolder:)，卷只读从卷表拿，能不能写不知道（打开菜单不碰盘，SB-170）
    func gridFolderFacts(_ folder: Subfolder) -> SidebarFolderFacts { sidebar.facts(forFolder: folder.url) }

    /// 菜单最前面的“打开”能不能点（GF-92、GF-47）
    var canEnterFolder: Bool { isGrid && canSwitchFolder }

    /// 文件夹格子右键菜单“打开”下面的几项（GF-90）：在访达中显示、拷贝路径 ／ 加入（移除）个人收藏、设为常用文件夹 › ／ 新建文件夹…。
    /// 项和文字取乙的接口 C（folderMenu），按画板 559 的顺序重排（不依赖接口 C 给出的顺序）；没有“推出”
    func gridFolderMenu(for folder: Subfolder) -> [SidebarMenuEntry] {
        let facts = gridFolderFacts(folder)
        let shared = folderMenu(for: facts.url, facts: facts).filter { $0.kind != .separator }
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
