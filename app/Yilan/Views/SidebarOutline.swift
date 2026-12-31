import AppKit
import SwiftUI

// 边栏本体：AppKit 的 NSOutlineView（source list 样式，访达边栏同一种）包一层放进 SwiftUI（技术方案第二部分做法 A2）。
// 行用一览自己定的尺寸，不跟“系统设置 › 外观 › 边栏图标大小”变（SB-02）。
// 根列表沿用原生收藏、推出、拖放和右键。仅展示已知的当前位置，点箭头才通过 SidebarExplorer 列子目录。

extension SidebarList {
    /// 打开的目录恰好在收藏目录下时原位展开一层。当前目录本身已在根列表中时不再重复显示。
    var currentFavoriteChild: NodeID? {
        guard let current, currentRow == nil else { return nil }
        let parent = (current as NSString).deletingLastPathComponent
        guard let root = roots.first(where: {
            $0.group == .favorites && !$0.dimmed && $0.path == parent && note($0.nodeID) == nil
        }) else { return nil }
        return NodeID(root: root.id, path: current)
    }
}

/// 列表里的一项（NSOutlineView 按对象身份认行，所以按键复用）
final class SidebarItem: NSObject {
    enum Key: Hashable {
        case header(SidebarGroup)
        case folder(NodeID)
        case note(NodeID)
    }

    let key: Key
    var row: SidebarRow

    init(key: Key, row: SidebarRow) {
        self.key = key
        self.row = row
    }

    /// 文件夹行的身份；组标题、说明行没有（不弹菜单、不接拖放、不能拖，SB-161）
    var nodeID: NodeID? {
        if case .folder(let id) = key { return id }
        return nil
    }
}

struct SidebarOutline: NSViewRepresentable {
    @AppStorage("AppleShowScrollBars") private var scrollerPreference: String?
    let sidebar: SidebarModel
    /// 行变了的次数（读它让 SwiftUI 在变的时候调 updateNSView）
    let revision: Int
    let revealRevision: Int
    let keyboardSelection: NodeID?
    let keyboardFocus: Bool
    /// 右键一行时的菜单（SB-159）；不弹返回 nil
    let menuFor: (NodeID) -> NSMenu?
    /// 鼠标在边栏玻璃里（0.8 第一轮 SB-207；一层边栏没有三角，参数留着）
    var pointerInGlass = false
    /// 边栏宽（说明行按宽折行）
    var sidebarWidth: CGFloat = SidebarLayout.defaultWidth
    /// 截图用：摆成有文件夹拖到个人收藏的这个落点（SidebarModel.previewFavoriteInsertion）
    var previewInsertion: Int?
    /// 右键菜单开着的那一行（VP-55）
    var menuTarget: NodeID?
    var onExplore: ((NodeID) -> Void)?
    var onVisit: ((URL) -> Void)?
    var currentCount: Int = 0
    var navigationOnly = false
    /// 滚动区向右伸进侧栏边距的宽度：行仍留在边距以内，滚动条贴着侧栏的边
    var scrollerEdge: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator(sidebar: sidebar) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = SidebarOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        // 行高固定 32，不跟系统的“边栏图标大小”（UI-42；实验 X23：.custom 下小 / 中 / 大三档行高、字号、左边距一样）
        outline.rowSizeStyle = .custom
        outline.rowHeight = SidebarOutlineView.rowPitch
        outline.intercellSpacing = .zero          // 行和行之间不留空（SB-226）
        outline.selectionHighlightStyle = .none   // 选中的样子全由行背景自己画（SB-15、SB-16）
        outline.allowsTypeSelect = false          // 按字母不跳到同名文件夹（SB-141）
        outline.allowsEmptySelection = true
        outline.backgroundColor = .clear
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 0           // 没有层级（SB-226）
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.autoresizesOutlineColumn = false
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        // 访达的文件夹、一览的照片、图标视图的文件夹格子（接口 B）
        outline.registerForDraggedTypes([.fileURL, .yilanInternalDrag, .yilanFolderDrag])
        // 落点的样子自己画（放到行上的高亮 VP-52、两行之间的插入线 VP-54），不要系统的
        outline.draggingDestinationFeedbackStyle = .none
        outline.setDraggingSourceOperationMask(.every, forLocal: true)
        outline.setDraggingSourceOperationMask([.copy, .link, .generic], forLocal: false)
        outline.onClick = { [weak coordinator = context.coordinator] item in coordinator?.clicked(item) }
        outline.onDragRow = { [weak coordinator = context.coordinator] item, event in coordinator?.beginDrag(item, event: event) }
        outline.menuForItem = { [weak coordinator = context.coordinator] item in coordinator?.menu(for: item) }
        outline.onDropLeft = { [weak coordinator = context.coordinator] in coordinator?.clearDropFeedback() }
        outline.onMenuTarget = { [weak sidebar] id in sidebar?.menuTarget = id }
        context.coordinator.onExplore = onExplore
        context.coordinator.onVisit = onVisit
        context.coordinator.currentCount = currentCount
        context.coordinator.navigationOnly = navigationOnly
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.drawsBackground = false
        YilanScroller.configure(scroll, preference: scrollerPreference)
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        // source list 在第一行上面自带 10 点空白（sourceListTopPadding）：外面的面板从上内边距里扣掉它。
        // 用负的上内边距抵掉不可靠：滚动位置会回到 0，空白又出来（合并通栏框架后实测第一行低了 10）
        YilanScroller.extend(scroll, edge: scrollerEdge)
        context.coordinator.reload()
        context.coordinator.watchCurrent(in: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        YilanScroller.extend(scroll, edge: scrollerEdge)
        YilanScroller.compact(scroll, preference: scrollerPreference)
        let c = context.coordinator
        c.menuTarget = menuTarget
        c.onExplore = onExplore
        c.onVisit = onVisit
        c.currentCount = currentCount
        let selectionMoved = c.keyboardSelection != keyboardSelection
        c.keyboardSelection = keyboardSelection
        c.keyboardFocus = keyboardFocus
        c.menuFor = menuFor
        // 边栏拖宽拖窄：说明行按新的宽重算行高
        if c.lastWidth != sidebarWidth {
            c.lastWidth = sidebarWidth
            c.outline?.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<(c.outline?.numberOfRows ?? 0)))
        }
        if c.lastRevision != revision || c.navigationOnly != navigationOnly {
            c.navigationOnly = navigationOnly
            c.reload()
        } else { c.refreshRowStyles() }
        if c.lastReveal != revealRevision {
            c.lastReveal = revealRevision
            c.revealCurrent()
        }
        // 键盘换了选中的行：滚到看得见（SB-134）
        if selectionMoved, keyboardFocus { c.revealKeyboardSelection() }
        c.preview(insertion: previewInsertion)
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        let sidebar: SidebarModel
        weak var outline: SidebarOutlineView?
        var lastRevision = -1
        var lastReveal = 0
        var lastWidth: CGFloat = 0
        var keyboardSelection: NodeID?
        var keyboardFocus = false
        var menuTarget: NodeID?
        var onExplore: ((NodeID) -> Void)?
        var currentCount = 0
        var navigationOnly = false
        var onVisit: ((URL) -> Void)?
        var menuFor: ((NodeID) -> NSMenu?)?
        private var items: [SidebarItem] = []
        private var cache: [SidebarItem.Key: SidebarItem] = [:]
        /// 现在拖着的东西放下时插在个人收藏的第几项之前（GF-81）；没有落点时 nil
        private var favoriteSlot: FavoriteDropGeometry.Slot?
        /// 照片拖到上面、正高亮着的那一行
        private var dropTargetRow: Int?
        /// 截图摆出来的插入位置
        private var previewInsertion: Int?

        init(sidebar: SidebarModel) {
            self.sidebar = sidebar
        }

        // MARK: 照行重建

        private var branchReveal = 0

        func reload() {
            lastRevision = sidebar.revision &+ sidebar.explorer.treeRevision
            var newCache: [SidebarItem.Key: SidebarItem] = [:]
            let rows = sidebar.explorer.outlineRows(in: sidebar.list)
            items = rows.map { row in
                let key: SidebarItem.Key = switch row.kind {
                case .header(let g): .header(g)
                case .folder(let id): .folder(id)
                case .note(let id, _): .note(id)
                }
                let item = cache[key] ?? SidebarItem(key: key, row: row)
                item.row = row
                newCache[key] = item
                return item
            }
            cache = newCache
            guard let outline else { return }
            dropTargetRow = nil
            outline.reloadData()
            let explorer = sidebar.explorer
            if branchReveal != explorer.revealRevision, let branch = explorer.revealNode,
               let i = rows.firstIndex(where: { $0.nodeID == branch }) {
                if rows.indices.contains(i + 1), rows[i + 1].depth > rows[i].depth {
                    outline.scrollRowToVisible(i + 1)
                }
                outline.scrollRowToVisible(i)
            }
            branchReveal = explorer.revealRevision
            scheduleTrack()
            if let previewInsertion { showInsertion(at: previewInsertion) }
        }

        /// 只是键盘选中变了：重画行背景和文字颜色，不重建
        func refreshRowStyles() {
            guard let outline else { return }
            outline.enumerateAvailableRowViews { rowView, row in
                guard let item = outline.item(atRow: row) as? SidebarItem else { return }
                self.style(rowView as? SidebarRowView, cell: outline.view(atColumn: 0, row: row, makeIfNecessary: false), item: item)
            }
        }

        // MARK: 正在看的那一行还在不在眼前（VA3-26）

        private var trackPending = false

        func watchCurrent(in scroll: NSScrollView) {
            scroll.contentView.postsBoundsChangedNotifications = true
            scroll.contentView.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged), name: name, object: scroll.contentView)
            }
            scheduleTrack()
        }

        @objc private func viewportChanged(_ notification: Notification) { scheduleTrack() }

        /// 滚动和重建时一轮只算一次，也避开 SwiftUI 正在更新的时候改状态
        private func scheduleTrack() {
            guard !trackPending else { return }
            trackPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                trackPending = false
                trackCurrent()
            }
        }

        private func trackCurrent() {
            guard let outline, let clip = outline.enclosingScrollView?.contentView, clip.bounds.height > 0 else { return }
            let row = items.first { $0.row.isCurrent }.map { outline.row(forItem: $0) }.flatMap { $0 >= 0 ? outline.rect(ofRow: $0) : nil }
            let place = SidebarExplorer.CurrentPlace.of(row: row.map { $0.minY...$0.maxY }, visible: clip.bounds.minY...clip.bounds.maxY)
            if sidebar.explorer.currentPlace != place { sidebar.explorer.currentPlace = place }
            // 不在树里时按钮一直在底部，给最后一行留出滚到它上面的余地。其余情况滚过去它就消失了
            let bottom = place == .missing && sidebar.list.current != nil && !navigationOnly ? SidebarReturnButton.reserve : 0
            if let scroll = outline.enclosingScrollView, scroll.contentInsets.bottom != bottom { scroll.contentInsets.bottom = bottom }
        }

        /// 滚到高亮的那一行（SB-228）；没有高亮的行时不滚
        func revealCurrent() {
            guard let outline, let item = items.first(where: { $0.row.isCurrent }) else { return }
            let row = outline.row(forItem: item)
            if row >= 0 { outline.scrollRowToVisible(row) }
        }

        /// 滚到键盘选中的那一行
        func revealKeyboardSelection() {
            guard let outline, let selection = keyboardSelection, let item = cache[.folder(selection)] else { return }
            let row = outline.row(forItem: item)
            if row >= 0 { outline.scrollRowToVisible(row) }
        }

        // MARK: 点

        func clicked(_ item: SidebarItem) {
            guard let id = item.nodeID else { return }
            if item.row.depth > 0 && item.row.isCurrent {
                onVisit?(URL(fileURLWithPath: id.path, isDirectory: true))
            } else {
                sidebar.click(id)
            }
        }

        // MARK: 右键（SB-159 至 SB-161、SB-244）

        /// 文件夹行（收藏、盘）才有菜单；组标题、说明行没有
        func menu(for item: SidebarItem) -> NSMenu? {
            guard !navigationOnly, item.row.depth == 0, let id = item.nodeID else { return nil }
            return menuFor?(id)
        }

        // MARK: 数据源：一层，都在最上层

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            item == nil ? items.count : 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { items[index] }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { false }

        // MARK: 行和格子

        /// 行高：文件夹行 32；组标题按 UI-46 的上下留空（第一组 25、后面的 44），“位置”上面再加个人收藏组下的 10（设计稿 .fav-end）；说明行按字算高（11.5 号，放不下折行，SB-209）
        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            let base = SidebarOutlineView.rowPitch
            guard let item = item as? SidebarItem else { return base }
            switch item.key {
            case .header(let group): return group == .favorites ? SidebarHeaderCell.firstHeight : SidebarHeaderCell.locationsHeight
            case .folder: return base
            case .note:
                // 字从它说明的那一行的图标左边开始、离行右边 6（设计稿 .fr8.note）
                let width = max(60, outlineView.bounds.width - SidebarNoteCell.textLeading - 6)
                return SidebarNoteCell.height(SidebarNoteCell.plainText(item.row.kind), width: width)
            }
        }

        func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
            // 截图用（`--shot-sidebar-drop=行号`）：摆成拖放目标指在这一行（UI-44）
            if let drop = ShotHooks.sidebarDrop, drop == row { (rowView as? SidebarRowView)?.isTargetForDropOperation = true }
            if row == dropTargetRow { (rowView as? SidebarRowView)?.isTargetForDropOperation = true }
            // 截图用（`--shot-sidebar-hover=名字`）：行出现时摆成鼠标停在上面
            guard let name = ShotHooks.sidebarHover, !name.isEmpty, let item = outlineView.item(atRow: row) as? SidebarItem,
                  item.nodeID != nil, item.row.name == name else { return }
            (outlineView as? SidebarOutlineView)?.markHovered(row)
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            let view = SidebarRowView()
            if let item = item as? SidebarItem { style(view, cell: nil, item: item) }
            return view
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? SidebarItem else { return nil }
            switch item.key {
            case .header(let group):
                let cell = outlineView.makeView(withIdentifier: SidebarHeaderCell.identifier, owner: nil) as? SidebarHeaderCell ?? SidebarHeaderCell()
                let title = group == .favorites
                    ? String(localized: "sidebar.group.favorites", defaultValue: "个人收藏", comment: "边栏组标题（SB-T07）")
                    : String(localized: "sidebar.group.locations", defaultValue: "位置", comment: "边栏组标题（SB-T08）")
                // 字距 0.1（VP-14）
                cell.textField?.attributedStringValue = NSAttributedString(string: title, attributes: [
                    .kern: Look.sectionHeaderTracking, .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                    .foregroundColor: NSColor(Look.sectionHeader)])
                return cell
            case .folder(let id):
                let cell = outlineView.makeView(withIdentifier: SidebarFolderCell.identifier, owner: nil) as? SidebarFolderCell ?? SidebarFolderCell()
                let checking = sidebar.checkDisclosure(item.row, visible: { [weak outlineView, weak item] in
                    guard let outlineView, let item else { return false }
                    let index = outlineView.row(forItem: item)
                    return index >= 0 && outlineView.rowView(atRow: index, makeIfNecessary: false) != nil
                })
                cell.configure(item.row, note: sidebar.list.note(id), checking: checking)
                cell.onExplore = { [weak self] in
                    guard let self, let row = cache[.folder(id)]?.row, !row.leaf, !row.dimmed,
                          row.expanded || (!sidebar.explorer.isChecking(id.path) && !sidebar.explorer.isLeaf(id.path)) else { return }
                    sidebar.leaveKeyboardFocus(openPending: false)
                    if row.expanded { sidebar.collapseBranch(id) }
                    else { onExplore?(id) }
                }
                cell.onRetry = { [weak self] in
                    guard let self, cache[.folder(id)]?.row.failure != nil else { return }
                    onExplore?(id)
                }
                let canEject = !navigationOnly && item.row.ejectable && sidebar.isVolumeRow(id)
                cell.configureEject(mountPoint: canEject ? id.root.key : nil, name: item.row.name)
                cell.onEject = { [weak self] mountPoint in self?.sidebar.ejectVolume?(mountPoint) }
                style(nil, cell: cell, item: item)
                return cell
            case .note:
                let cell = outlineView.makeView(withIdentifier: SidebarNoteCell.identifier, owner: nil) as? SidebarNoteCell ?? SidebarNoteCell()
                cell.configure(item.row.kind)
                return cell
            }
        }

        /// 行背景：当前文件夹灰（白 13%，VP-16）；焦点在边栏时键盘选中的那一行 accentFill、图标和文字变白（VP-18）
        private func style(_ rowView: SidebarRowView?, cell: NSView?, item: SidebarItem) {
            let focused = keyboardFocus && item.nodeID != nil && item.nodeID == keyboardSelection
            if let rowView {
                rowView.isCurrent = item.row.isCurrent
                rowView.isFocused = focused
                rowView.isMenuTarget = item.nodeID != nil && item.nodeID == menuTarget
            }
            (cell as? SidebarFolderCell)?.setFocused(focused)
            (cell as? SidebarFolderCell)?.setCount(item.row.isCurrent ? currentCount : 0)
        }

        // MARK: 拖文件夹进“个人收藏”（SB-54 至 SB-57、GF-80 至 GF-85）

        /// 边栏里文件夹行拖出去：拖的是这个文件夹的路径（拖到“个人收藏”里就加进收藏，SB-55）
        func beginDrag(_ item: SidebarItem, event: NSEvent) {
            guard !navigationOnly, let outline, let id = item.nodeID else { return }
            let row = outline.row(forItem: item)
            guard row >= 0 else { return }
            let url = NSURL(fileURLWithPath: id.path, isDirectory: true)
            let dragItem = NSDraggingItem(pasteboardWriter: url)
            let rect = outline.rect(ofRow: row)
            let image = NSImage(size: rect.size)
            if let rowView = outline.rowView(atRow: row, makeIfNecessary: false),
               let rep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) {
                rowView.cacheDisplay(in: rowView.bounds, to: rep)
                image.addRepresentation(rep)
            }
            dragItem.setDraggingFrame(rect, contents: image)
            outline.beginDraggingSession(with: [dragItem], event: event, source: outline)
        }

        /// 拖来的文件夹：图标视图的文件夹格子（接口 B，只有 .yilanFolderDrag）或访达、边栏自己的文件夹（file URL）
        private func draggedFolders(_ info: NSDraggingInfo) -> (urls: [URL], fromTile: Bool) {
            let board = info.draggingPasteboard
            let tiles = (board.pasteboardItems ?? []).compactMap(FolderDragWriter.folderPath(on:))
            if !tiles.isEmpty { return (tiles.map { URL(fileURLWithPath: $0, isDirectory: true) }, true) }
            let objects = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []
            return (objects.compactMap { ($0 as? URL).map { ($0 as NSURL).filePathURL ?? $0 } }, false)
        }

        /// 访达、边栏自己的文件夹、文件夹格子：只接“个人收藏”的两行之间和这一组下面的空白（GF-81，出插入线）；停在某一行上、
        /// 别的组里、拖来的是文件或包、已经在收藏里：不接，不出插入线，那一行也不高亮（SB-56、SB-57、GF-84、GF-85、DR-13）。
        /// 一览自己拖出来的照片（带内部标记）：只接能放的文件夹行（DR-04 至 DR-06、DR-14），见 photoDropTarget；停多久都不展开（SB-241）
        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                         proposedChildIndex index: Int) -> NSDragOperation {
            guard !navigationOnly else { return [] }
            let point = outlineView.convert(info.draggingLocation, from: nil)
            if let paths = internalPaths(info) {
                showInsertion(nil)
                guard let target = photoDropTarget(at: point, in: outlineView) else {
                    markDropTarget(nil)
                    return []
                }
                outlineView.setDropItem(target.item, dropChildIndex: NSOutlineViewDropOnItemIndex)
                markDropTarget(target.row)
                let mode = photoDropMode(paths, to: target.id, modifiers: NSEvent.modifierFlags)
                return DropDecision.dragOperation(mode, offered: info.draggingSourceOperationMask)
            }
            markDropTarget(nil)
            let dragged = draggedFolders(info)
            guard !sidebar.acceptableFavorites(dragged.urls).isEmpty, let slot = favoriteSlot(at: point.y) else {
                showInsertion(nil)
                return []
            }
            favoriteSlot = slot
            showInsertion(slot.lineY)
            // 鼠标旁边是系统的“链接”样子，不带“+”（GF-82）。文件夹格子在一览里的掩码是 .generic（技术方案 3.6），没有 .link 时用它
            let offered = info.draggingSourceOperationMask
            if offered.contains(.link) { return .link }
            return dragged.fromTile && offered.contains(.generic) ? .generic : []
        }

        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
            let slot = favoriteSlot
            clearDropFeedback()
            guard !navigationOnly else { return false }
            if let paths = internalPaths(info) {
                guard let id = (item as? SidebarItem)?.nodeID, index == NSOutlineViewDropOnItemIndex,
                      sidebar.acceptsPhotoDrop(id) else { return false }
                // 移动还是拷贝以松手那一刻按着的键为准（DR-08）
                let mode = photoDropMode(paths, to: id, modifiers: NSEvent.modifierFlags)
                sidebar.dropPhotos?(paths, URL(fileURLWithPath: id.path, isDirectory: true), mode)
                return true
            }
            guard let slot else { return false }
            return sidebar.addFavorites(draggedFolders(info).urls, at: slot.index) > 0
        }

        /// 拖走了、放下了、取消了：插入线和放置高亮都收掉
        func clearDropFeedback() {
            favoriteSlot = nil
            markDropTarget(nil)
            showInsertion(previewInsertion.flatMap(insertionLine(at:)))
        }

        /// 落点（GF-81）：个人收藏每一行（连同下面的说明行）上下各 7 点算两行之间，最后一行下沿到“位置”两个字之间算这一组下面的空白
        private func favoriteSlot(at y: CGFloat) -> FavoriteDropGeometry.Slot? {
            guard let geometry = favoriteGeometry() else { return nil }
            return FavoriteDropGeometry.slot(y: y, rows: geometry.rows, headerBottom: geometry.headerBottom, limit: geometry.limit)
        }

        /// 个人收藏每一项占的竖直范围、组标题下沿、“位置”两个字的上沿（列表自己的坐标，从上往下）
        private func favoriteGeometry() -> (rows: [ClosedRange<CGFloat>], headerBottom: CGFloat, limit: CGFloat)? {
            guard let outline else { return nil }
            var rows: [ClosedRange<CGFloat>] = []
            var headerBottom: CGFloat?
            var limit: CGFloat?
            for (i, item) in items.enumerated() {
                let rect = outline.rect(ofRow: i)
                switch item.key {
                case .header(.favorites): headerBottom = rect.maxY
                case .header(.locations): limit = rect.minY + SidebarHeaderCell.favoritesEndGap + SidebarHeaderCell.laterTop
                case .folder where item.row.depth > 0:
                    // 当前项属于上方收藏，不占用新的收藏插入位。
                    if let last = rows.popLast() { rows.append(last.lowerBound...rect.maxY) }
                case .folder(let id) where id.root.kind == .favorite && limit == nil: rows.append(rect.minY...rect.maxY)
                case .note(let id) where id.root.kind == .favorite && limit == nil:
                    if let last = rows.popLast() { rows.append(last.lowerBound...rect.maxY) }
                default: break
                }
                if limit != nil { break }
            }
            guard let headerBottom, let limit else { return nil }
            return (rows, headerBottom, limit)
        }

        /// 插在第 index 项之前的插入线画在哪（截图摆落点用）
        private func insertionLine(at index: Int) -> CGFloat? {
            guard let g = favoriteGeometry() else { return nil }
            if g.rows.isEmpty { return g.headerBottom }
            return index < g.rows.count ? g.rows[max(0, index)].lowerBound : g.rows[g.rows.count - 1].upperBound
        }

        /// 截图（画板 560）：摆成有一个文件夹拖到个人收藏的这个落点
        func preview(insertion: Int?) {
            guard insertion != previewInsertion else { return }
            previewInsertion = insertion
            showInsertion(insertion.flatMap(insertionLine(at:)))
        }

        private func showInsertion(at index: Int) { showInsertion(insertionLine(at: index)) }

        private func showInsertion(_ y: CGFloat?) { outline?.showInsertionLine(at: y) }

        /// 照片拖到上面的那一行画放置高亮（VP-52）；自己管，不用系统的（draggingDestinationFeedbackStyle = .none）
        private func markDropTarget(_ row: Int?) {
            guard row != dropTargetRow, let outline else { return }
            if let old = dropTargetRow, old < outline.numberOfRows {
                (outline.rowView(atRow: old, makeIfNecessary: false) as? SidebarRowView)?.isTargetForDropOperation = false
            }
            dropTargetRow = row
            if let row { (outline.rowView(atRow: row, makeIfNecessary: false) as? SidebarRowView)?.isTargetForDropOperation = true }
        }

        // MARK: 一览的照片拖到文件夹行上（FT19、FT20，尽量做；做法 A14）

        /// 拖来的是一览自己的照片：内部标记里的路径；不是返回 nil（访达、别的应用的文件不接，DR-13）
        private func internalPaths(_ info: NSDraggingInfo) -> [String]? {
            guard let items = info.draggingPasteboard.pasteboardItems,
                  items.contains(where: { $0.types.contains(.yilanInternalDrag) }) else { return nil }
            return items.compactMap { $0.string(forType: .yilanInternalDrag) }
        }

        /// 鼠标下面那一行，能放就返回它（行的上下边缘也按压在那一行上算）。
        /// 组标题、说明行、空白处、不能放的行：nil，不高亮（DR-05、DR-14）。没做 FT19 时一律 nil（DR-40）
        private func photoDropTarget(at point: NSPoint, in outlineView: NSOutlineView) -> (item: SidebarItem, id: NodeID, row: Int)? {
            guard BuildFeature.dragToSidebar.isBuilt else { return nil }
            let row = outlineView.row(at: point)
            guard row >= 0, let item = outlineView.item(atRow: row) as? SidebarItem, let id = item.nodeID,
                  sidebar.acceptsPhotoDrop(id) else { return nil }
            return (item, id, row)
        }

        /// 移动还是拷贝（DR-07、DR-08）：照片所在的盘和目标所在的盘按路径比，不碰盘
        private func photoDropMode(_ paths: [String], to id: NodeID, modifiers: NSEvent.ModifierFlags) -> BatchTransfer.Mode {
            DropDecision.operation(source: paths.first ?? "", target: id.path, mountPoints: sidebar.dropMountPoints, modifiers: modifiers)
        }
    }
}

// MARK: - 列表本身

/// 点了不抢焦点（SB-82）：键盘焦点是模型里的状态，不让它当第一响应者；点一行交给模型
final class SidebarOutlineView: NSOutlineView {
    var onClick: ((SidebarItem) -> Void)?
    var onDragRow: ((SidebarItem, NSEvent) -> Void)?
    var menuForItem: ((SidebarItem) -> NSMenu?)?
    /// 拖着的东西离开了边栏、放下了、取消了
    var onDropLeft: (() -> Void)?

    override var acceptsFirstResponder: Bool { false }

    /// 行高 32，行和行之间不留空（SB-226）
    static let rowPitch: CGFloat = 32
    /// source list 在第一行上面自带的空白（macOS 11 起是 10；实验 X23 在小 / 中 / 大三档下都是 10）。SidebarView 从内容的上内边距 12 里扣掉
    static let sourceListTopPadding: CGFloat = 10

    /// 个人收藏的插入线（VP-54）
    private lazy var insertionLine: SidebarInsertionLine = {
        let view = SidebarInsertionLine()
        view.isHidden = true
        addSubview(view)
        return view
    }()

    /// 在列表的这个高度画插入线；nil 收起
    func showInsertionLine(at y: CGFloat?) {
        guard let y else {
            insertionLine.isHidden = true
            return
        }
        insertionLine.frame = NSRect(x: 0, y: y - SidebarInsertionLine.height / 2, width: bounds.width, height: SidebarInsertionLine.height)
        insertionLine.isHidden = false
        addSubview(insertionLine, positioned: .above, relativeTo: nil)
    }

    /// 每一格都从行背景的左边开始，箭头、图标、名字和计数的位置由格子自己摆。
    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        let r = rect(ofRow: row)
        return NSRect(x: 0, y: r.minY, width: r.width, height: r.height)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let row = self.row(at: p)
        // 收展与重试是独立点击区域，不能触发文件夹打开。
        if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: false),
           cell is SidebarFolderCell {
            for button in cell.subviews.compactMap({ $0 as? NSButton }) where !button.isHidden && button.isEnabled {
                if button.frame.contains(cell.convert(event.locationInWindow, from: nil)) {
                    button.mouseDown(with: event)
                    return
                }
            }
        }
        // 组标题、说明行：什么都不做
        guard row >= 0, let item = item(atRow: row) as? SidebarItem, item.nodeID != nil else { return }
        // ⌃点按：和右键一样弹菜单，不打开（SB-160）
        if event.modifierFlags.contains(.control) {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        // 等松手或拖动：松手 = 点一下打开（SB-80）；拖过 4 点 = 拖这个文件夹（SB-55）
        guard let window else { return }
        // 按下（VP-17 fillPress）：当前那一行不画
        let pressedRow = rowView(atRow: row, makeIfNecessary: false) as? SidebarRowView
        pressedRow?.isPressed = true
        defer { pressedRow?.isPressed = false }
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            if next.type == .leftMouseUp {
                // 在同一行上松手才算点（拖出这一行再松手不算）
                if self.row(at: convert(next.locationInWindow, from: nil)) == row { onClick?(item) }
                return
            }
            let q = convert(next.locationInWindow, from: nil)
            if hypot(q.x - p.x, q.y - p.y) > 4 {
                onDragRow?(item, event)
                return
            }
        }
    }

    // MARK: 悬停（设计稿 .fr8.hov：白 6% 底）

    private var hoveredRow = -1

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["sidebarHover"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["sidebarHover": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        markHovered(row(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        markHovered(-1)
    }

    /// 这一行变亮（鼠标停在上面）；-1 = 都不亮
    func markHovered(_ row: Int) {
        var target = row
        if target >= 0, let item = item(atRow: target) as? SidebarItem, item.nodeID == nil { target = -1 }   // 组标题、说明行不变亮
        guard target != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < numberOfRows { (rowView(atRow: hoveredRow, makeIfNecessary: false) as? SidebarRowView)?.isHovered = false }
        hoveredRow = target
        if target >= 0 { (rowView(atRow: target, makeIfNecessary: false) as? SidebarRowView)?.isHovered = true }
    }

    override func reloadData() {
        hoveredRow = -1
        super.reloadData()
    }

    /// 右键（SB-159 至 SB-161、SB-244）：文件夹行弹菜单，那一行外面一圈强调色细线（VP-55，SidebarModel.menuTarget）；
    /// 不打开、不把焦点移进边栏（SB-160）。组标题、说明行、空白处不弹。
    /// 不交给 NSTableView 的 menu(for:)：它会另画一个系统的蓝色圆角框
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) as? SidebarItem, item.nodeID != nil else { return nil }
        return menuForItem?(item)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        onMenuTarget?((row >= 0 ? item(atRow: row) as? SidebarItem : nil)?.nodeID)
    }

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        onMenuTarget?(nil)
    }

    /// 右键菜单开了（那一行）、关了（nil）
    var onMenuTarget: ((NodeID?) -> Void)?

    override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.link, .generic] : [.copy, .link, .generic]
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        onDropLeft?()
    }

    /// NSTableView 没有实现 draggingEnded（拖放目标协议里可选的方法），不能调 super：调了会抛“不认识的方法”，
    /// 系统随即中止这次拖动，拖动源收不到“拖动结束”，照片、文件夹格子一直是拖动中的淡样子，之后也拖不动（2026-12-20 实测）
    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDropLeft?()
    }

    // 自己画选中的样子：系统的选中高亮不要
    override func drawBackground(inClipRect clipRect: NSRect) {}
}

/// 个人收藏的插入线（VP-54，folders.css `.fav-end.on`）：2 点高、圆头的 accentRing 细线，左端一个 5 点的小圆圈（1.5 点描边）。
/// 线从圆心往右到离行背景右边 8，圆心离行背景左边 10；不接鼠标
final class SidebarInsertionLine: NSView {
    static let height: CGFloat = 10
    static let circleX: CGFloat = 10
    static let trailing: CGFloat = 8
    /// 圆圈里面的底色：停靠边栏的底 #1D1E20（folders.css 的 background）
    static let dotFill = NSColor(srgbRed: 0x1D / 255, green: 0x1E / 255, blue: 0x20 / 255, alpha: 1)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let ring = NSColor(Look.accentRing)
        let mid = bounds.midY
        let line = NSBezierPath(roundedRect: NSRect(x: Self.circleX, y: mid - 1, width: max(0, bounds.width - Self.trailing - Self.circleX), height: 2),
                                xRadius: 1, yRadius: 1)
        ring.setFill()
        line.fill()
        // 圆圈：外径 8（5 + 两边各 1.5 的描边），里面填边栏的底色，盖住线头
        let circle = NSBezierPath(ovalIn: NSRect(x: Self.circleX - 3.25, y: mid - 3.25, width: 6.5, height: 6.5))
        SidebarInsertionLine.dotFill.setFill()
        circle.fill()
        circle.lineWidth = 1.5
        ring.setStroke()
        circle.stroke()
    }
}

/// 行背景（UI-42 至 UI-44、SB-226）：高 32、行和行之间不留空、圆角 8。键盘选中 accentFill（VP-18）；当前文件夹白 13%（VP-16）；
/// 按下 fillPress、悬停白 6%（VP-17）。当前行同时是键盘选中时画键盘选中
final class SidebarRowView: NSTableRowView {
    var isCurrent = false { didSet { if oldValue != isCurrent { needsDisplay = true } } }
    var isFocused = false { didSet { if oldValue != isFocused { needsDisplay = true } } }
    var isPressed = false { didSet { if oldValue != isPressed { needsDisplay = true } } }
    var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }
    /// 右键菜单开着的那一行：外面一圈 1.5 点 accentRing（VP-55）
    var isMenuTarget = false { didSet { if oldValue != isMenuTarget { needsDisplay = true } } }

    static let radius: CGFloat = 8
    static let currentHoverFill = NSColor(YilanColor.selectionHover)

    override func drawBackground(in dirtyRect: NSRect) {
        // 层级由格子的缩进和箭头表达，背景只负责整行交互状态。
        let path = NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius)
        let fill: NSColor? = if isFocused {
            NSColor(Look.accentFill)
        } else if isCurrent {
            isHovered ? SidebarRowView.currentHoverFill : Look.sidebarCurrentFill
        } else if isPressed {
            Look.sidebarPressFill
        } else if isHovered {
            Look.sidebarHoverFill
        } else {
            nil
        }
        if let fill {
            fill.setFill()
            path.fill()
        }
        // 拖放目标盖过悬停（VP-52）：拖着照片时由边栏自己设，截图参数摆出来的也照样画
        if isTargetForDropOperation { Self.drawDropTarget(in: bounds, radius: Self.radius) }
        if isMenuTarget {
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: Self.radius - 0.75, yRadius: Self.radius - 0.75)
            ring.lineWidth = 1.5
            NSColor(Look.accentRing).setStroke()
            ring.stroke()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {}
    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isFocused || isTargetForDropOperation ? .emphasized : .normal }

    /// 放置高亮（VP-52，folders.css `.tree-row.target`）：图标、名字变白
    override var isTargetForDropOperation: Bool {
        didSet {
            guard oldValue != isTargetForDropOperation else { return }
            needsDisplay = true
            for case let cell as SidebarFolderCell in subviews { cell.setDropTarget(isTargetForDropOperation) }
        }
    }

    /// 系统的落点画法不要：统一在 drawBackground 里画一次（截图参数摆出来的也走这里）
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {}

    /// 放置高亮（VP-52）：强调色 32% 底、1.5 点 accentRing 内描边、外面 2 点 accentRing 25% 的光；从强调色算，不写死蓝色。
    /// 图标视图的文件夹格子当照片的放置目标时用同一个（技术方案 3.5）
    static func drawDropTarget(in bounds: NSRect, radius: CGFloat) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let ring = NSColor(Look.accentRing)
        let glow = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2), xRadius: radius + 2, yRadius: radius + 2)
        glow.append(NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).reversed)
        ring.withAlphaComponent(0.25).setFill()
        glow.fill()
        let body = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSColor(YilanColor.control).withAlphaComponent(0.32).setFill()
        body.fill()
        let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: radius - 0.75, yRadius: radius - 0.75)
        inner.lineWidth = 1.5
        ring.setStroke()
        inner.stroke()
    }
}

// MARK: - 格子

/// 组标题（UI-46，VP-14）：11.5 号半粗、#97999D、字距 0.1，左边离边栏内容左边 11。
/// 第一组的标题离内容顶 4，后面的组标题离上一组最后一行 23，标题下面离这一组第一行 6。
/// 字的行高按 15 算：第一组标题行高 4 + 15 + 6 = 25，后面的 23 + 15 + 6 = 44
final class SidebarHeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.header")
    static let lineHeight: CGFloat = 15
    static let firstHeight: CGFloat = 4 + lineHeight + textBottom
    static let laterHeight: CGFloat = laterTop + lineHeight + textBottom
    /// 后面的组标题：字的上沿离这一行的上沿（离上一组最后一行 23）
    static let laterTop: CGFloat = 23
    /// 个人收藏这一组下面多留的空白（设计稿 `.fav-end`：高 29、下边距 −19，版面上多出 10）：
    /// 拖文件夹进收藏时“这一组下面的空白”（GF-81）从最后一行下沿算 29 点，正好到“位置”两个字上面。
    /// 所以“位置”的字离个人收藏最后一行 33（画板 542、545、560）
    static let favoritesEndGap: CGFloat = 10
    /// “位置”组标题这一行的高（跟在个人收藏后面）
    static let locationsHeight: CGFloat = laterHeight + favoritesEndGap
    static let textLeading: CGFloat = 11
    /// 字的下边离行的下边（标题下面离这一组第一行 6）
    static let textBottom: CGFloat = 6

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        let label = NSTextField(labelWithString: "")
        label.attributedStringValue = NSAttributedString(string: "")
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = NSColor(Look.sectionHeader)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        // 不交给 textField：source list 会按行高改字号
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            // 11.5 号字的框约 14 高，比行高 15 矮 1：下边对齐时少让 0.5
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -(Self.textBottom + 0.5)),
        ])
        headerLabel = label
    }

    private var headerLabel: NSTextField?
    override var textField: NSTextField? {
        get { headerLabel }
        set {}
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// 文件夹行（SB-226，UI-43，VP-15、VP-16）：图标 18（#C2C5C9；当前文件夹 20、实心、accentTint，左右各往外让 1）、
/// 名字 13.5 号常规（当前文件夹半粗、白；从中间省略，SB-10；悬停全名，SB-11）、右边的小锁 / 警告和推出按钮。
/// 常规列图标在缩进后 +9，名字在 +36，右边留 8。窄栏遇常驻滚动条时收紧图文与行尾间隙。
final class SidebarFolderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.folder")
    static let iconLeading: CGFloat = 9
    static let iconSize: CGFloat = 18
    static let currentIconSize: CGFloat = 20
    static let nameLeading: CGFloat = 36
    static let trailing: CGFloat = 8
    static let font = NSFont.systemFont(ofSize: 13.5)
    static let currentFont = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
    /// 文字框自带左右各 2 点的留白（实测：字比框的左边靠右 2 点），框往左挪 2，字才落在设计稿的位置
    static let textFieldInset: CGFloat = 2

    private let disclosure = NSButton()
    private var depth = 0
    private let count = NSTextField(labelWithString: "")
    var onExplore: (() -> Void)?
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    /// 推出按钮（SB-151、SB-152，尽量做）：只有可推出的盘那一行有
    private let eject = SidebarEjectButton()
    private var dimmed = false
    private var current = false
    private let progress = NSProgressIndicator()
    private let retry = NSButton()
    var onRetry: (() -> Void)?
    private var focused = false
    private var dropTarget = false
    private var symbol = "folder"
    /// 点了推出按钮（挂载点）
    var onEject: ((String) -> Void)?
    private var ejectMountPoint: String?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        disclosure.title = ""
        disclosure.isBordered = false
        disclosure.bezelStyle = .regularSquare
        disclosure.imagePosition = .imageOnly
        disclosure.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
        disclosure.contentTintColor = NSColor(Look.sectionHeader)
        disclosure.target = self
        disclosure.action = #selector(openBranch)
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.setAccessibilityLabel(String(localized: "sidebar.note.loading", defaultValue: "正在读取…"))
        addSubview(progress)
        addSubview(disclosure)
        retry.isBordered = false
        retry.bezelStyle = .regularSquare
        retry.title = ""
        retry.imagePosition = .imageOnly
        retry.isHidden = true
        retry.target = self
        retry.action = #selector(retryListing)
        addSubview(retry)
        count.isHidden = true
        count.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        count.textColor = .secondaryLabelColor
        addSubview(count)
        icon.imageScaling = .scaleProportionallyDown
        name.font = Self.font
        name.lineBreakMode = .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = true
        name.maximumNumberOfLines = 1
        accessory.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        accessory.imageScaling = .scaleProportionallyDown
        eject.target = self
        eject.action = #selector(ejectClicked)
        eject.isHidden = true
        addSubview(icon)
        addSubview(name)
        addSubview(accessory)
        addSubview(eject)
        // 不把 icon 设成 imageView 出口：macOS 15 的 source list 会接管出口里图标的颜色，一律画成系统边栏的灰，
        // 当前文件夹的强调色（SB-16）就没了（2026-12-15 虚拟机实测；不设出口时 contentTintColor 照常生效）
        textField = name
    }

    /// 位置按设计稿算好直接摆（不用约束）：行高、字号固定，不随系统设置变
    override func layout() {
        super.layout()
        let h = bounds.height
        // 最窄面板 180，扣掉内边距还剩 160。按真实行宽适配，勿再扣一遍滚动条。
        let compact = bounds.width < 160
        let nameLeading = compact ? Self.nameLeading - 4 : Self.nameLeading
        var auxLeft = bounds.width - (compact ? Self.trailing - 2 : Self.trailing)
        if !eject.isHidden {
            auxLeft -= SidebarEjectButton.side
            eject.frame = NSRect(x: auxLeft, y: (h - SidebarEjectButton.side) / 2, width: SidebarEjectButton.side, height: SidebarEjectButton.side)
        }
        if !retry.isHidden {
            auxLeft -= 22
            retry.frame = NSRect(x: auxLeft, y: 0, width: 22, height: h)
        }
        if !accessory.isHidden {
            let side: CGFloat = 13
            auxLeft -= (eject.isHidden ? 0 : 4) + side
            accessory.frame = NSRect(x: auxLeft, y: (h - side) / 2, width: side, height: side)
        }
        if !count.isHidden {
            // intrinsicContentSize 不含文字框左右的留白，框要各往外让一份，不然最后一位右边会被切掉
            let size = count.intrinsicContentSize
            auxLeft -= size.width + (eject.isHidden && accessory.isHidden ? 0 : 4)
            count.frame = NSRect(x: auxLeft - Self.textFieldInset, y: ((h - size.height) / 2).rounded(),
                                 width: size.width + 2 * Self.textFieldInset, height: size.height)
        }
        let hasAux = !count.isHidden || !eject.isHidden || !accessory.isHidden || !retry.isHidden
        let nameRight = hasAux ? auxLeft - (compact ? 4 : 8) : auxLeft
        // 窄栏发生权限错误、计数很长时，优先保证可读的文件夹名。
        let nameBudget = max(0, nameRight - 14 - nameLeading - 44)
        let indent = 14 + min(SidebarIndent.offset(depth: depth, width: bounds.width), nameBudget)
        disclosure.frame = NSRect(x: indent - 14, y: 0, width: 21, height: h)
        progress.frame = NSRect(x: (disclosure.frame.midX - 6).rounded(), y: (h - 12) / 2, width: 12, height: 12)
        let side = current ? Self.currentIconSize : Self.iconSize
        let iconX = indent + Self.iconLeading - (side - Self.iconSize) / 2
        icon.frame = NSRect(x: iconX, y: (h - side) / 2, width: side, height: side)
        let nameHeight = ceil(name.intrinsicContentSize.height)
        let nameX = indent + nameLeading - Self.textFieldInset
        name.frame = NSRect(x: nameX, y: ((h - nameHeight) / 2).rounded(), width: max(0, nameRight + Self.textFieldInset - nameX), height: nameHeight)
    }

    @objc private func openBranch() { onExplore?() }
    @objc private func retryListing() { onRetry?() }

    override func prepareForReuse() {
        super.prepareForReuse()
        progress.stopAnimation(nil)
        onExplore = nil
        onRetry = nil
        retry.isHidden = true
    }

    func setCount(_ value: Int) {
        let text = value > 0 ? Formatting.count(value) : ""
        guard count.stringValue != text else { return }
        count.stringValue = text
        count.isHidden = text.isEmpty
        needsLayout = true
    }

    @objc private func ejectClicked() {
        if let ejectMountPoint { onEject?(ejectMountPoint) }
    }

    /// 推出按钮：可推出的盘的那一行才有（SB-151、SB-158），悬停提示和读屏 SB-T18
    func configureEject(mountPoint: String?, name: String) {
        ejectMountPoint = mountPoint
        let shown = mountPoint != nil
        eject.isHidden = !shown
        let title = BrowserModel.ejectTitle(name)
        eject.toolTip = shown ? title : nil
        eject.setAccessibilityLabel(shown ? title : nil)
        needsLayout = true
    }

    func setDropTarget(_ on: Bool) {
        guard dropTarget != on else { return }
        dropTarget = on
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: SidebarRow, note: SidebarNote?, checking: Bool = false) {
        depth = row.depth
        let hint = row.expanded ? String(localized: "收起") : String(localized: "查看“\(row.name)”的子文件夹")
        disclosure.image = row.reading ? nil : NSImage(systemSymbolName: row.expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
        disclosure.isHidden = row.leaf || checking
        disclosure.isEnabled = !disclosure.isHidden && !row.dimmed
        disclosure.toolTip = disclosure.isHidden ? nil : hint
        disclosure.setAccessibilityLabel(disclosure.toolTip)
        if row.reading { progress.startAnimation(nil) }
        else { progress.stopAnimation(nil) }

        retry.isHidden = row.failure == nil
        retry.isEnabled = !retry.isHidden
        retry.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        let cause = row.failure == .denied ? String(localized: "没有权限") : String(localized: "无法读取子文件夹")
        retry.toolTip = retry.isHidden ? nil : cause + " · " + String(localized: "重试")
        retry.setAccessibilityLabel(retry.toolTip)
        setAccessibilityHelp(retry.toolTip ?? (row.leaf ? String(localized: "没有子文件夹") : nil))
        symbol = row.symbol ?? "folder"
        name.stringValue = row.name
        // 悬停：全名（SB-15）；收藏里没连上的网络位置是“点一下连接…”（SB-T17，FT24）
        toolTip = row.hint ?? row.name
        name.toolTip = row.hint ?? row.name
        dimmed = row.dimmed
        current = row.isCurrent
        applyIcon()
        // 右边：没有权限的小锁（SB-97）、连不上的警告（SB-110）
        switch row.failure ?? note {
        case .denied: accessory.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        case .unreachable: accessory.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        default: accessory.image = nil
        }
        accessory.isHidden = accessory.image == nil
        applyColors()
        setAccessibilityLabel(row.name)
        needsLayout = true
    }

    func setFocused(_ on: Bool) {
        guard focused != on else { return }
        focused = on
        applyColors()
    }

    /// VA3：同级使用同一尺寸的线性图标，当前位置以整行底色和字重指示。
    private func applyIcon() {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        icon.image?.isTemplate = true
        self.name.font = current ? Self.currentFont : Self.font
    }

    /// 颜色：键盘选中、拖放落点都白；当前文件夹名字和图标都白；其余名字 #E0E0E2、图标 #C2C5C9；变淡的行 VP-20
    private func applyColors() {
        let strong = focused || dropTarget
        icon.contentTintColor = strong ? .white : current ? NSColor(YilanColor.selectionLabel)
            : dimmed ? Look.sidebarOfflineIcon : Look.sidebarRowIcon
        name.textColor = strong || current ? .white : dimmed ? Look.sidebarOfflineText : Look.sidebarRowText
        accessory.contentTintColor = strong ? .white : NSColor.white.withAlphaComponent(0.42)
        eject.onStrongRow = strong
    }
}

/// 推出按钮（画板 517 ⑨、设计稿 .fr8 .ej，SB-206、SB-152）：20 × 20、圆角 6，图标白 42%；悬停白 14% 底、图标变白；
/// 在键盘选中的行上是白色
final class SidebarEjectButton: NSButton {
    static let side: CGFloat = 20
    private var hovered = false { didSet { if oldValue != hovered { needsDisplay = true; updateTint() } } }
    var onStrongRow = false { didSet { if oldValue != onStrongRow { updateTint() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        title = ""
        image = NSImage(systemSymbolName: "eject.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))   // 图标 13（UI-48）
        image?.isTemplate = true
        setButtonType(.momentaryChange)
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateTint() {
        contentTintColor = hovered || onStrongRow ? .white : NSColor.white.withAlphaComponent(0.42)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovered = ShotHooks.sidebarEjectHover && !isHidden
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            NSColor.white.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

/// 说明行（SB-T13 至 SB-T16，SB-209）：11.5 号灰字（白 45%），字的左边和它说明的那一行的图标左边对齐，放不下折行；
/// “正在读取…”带转圈；没有权限的“打开系统设置”是强调色链接（SB-97、SB-98）。不能选、不能右键（SB-161）。
/// 格子左边 = 行背景左边，字在 +9（= 上一行图标的左边）
final class SidebarNoteCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.note")
    static let font = NSFont.systemFont(ofSize: 11.5)
    static let textLeading = SidebarFolderCell.iconLeading
    /// 设计稿 .fr8.note：上 1、下 5，行高 1.4
    static let lineHeight: CGFloat = 16
    static let topPadding: CGFloat = 1
    static let bottomPadding: CGFloat = 5

    private let label = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let link = NSButton(title: "", target: nil, action: nil)

    /// 字的样式（行高 16）
    static var attributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return [.font: font, .paragraphStyle: style, .foregroundColor: NSColor.white.withAlphaComponent(0.45)]
    }

    /// 这一行的高：按此刻的宽量，放不下折行
    static func height(_ text: String, width: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(with: NSSize(width: width, height: 400), options: [.usesLineFragmentOrigin], attributes: attributes)
        return max(lineHeight, ceil(rect.height)) + topPadding + bottomPadding
    }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.font = Self.font
        label.textColor = NSColor.white.withAlphaComponent(0.45)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.isDisplayedWhenStopped = false
        link.isBordered = false
        link.translatesAutoresizingMaskIntoConstraints = false
        link.target = self
        link.action = #selector(openSettings)
        link.attributedTitle = NSAttributedString(string: String(localized: "sidebar.note.openSettings", defaultValue: "打开系统设置", comment: "边栏没有权限的说明行里的链接（SB-T14）"),
                                                  attributes: [.font: Self.font, .foregroundColor: NSColor(YilanColor.control)])
        addSubview(label)
        addSubview(spinner)
        addSubview(link)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading),
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.topPadding),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            spinner.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 6),
            spinner.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 12),
            spinner.heightAnchor.constraint(equalToConstant: 12),
            link.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 0),
            link.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 这一行的全部文字（算行高用）
    static func plainText(_ kind: SidebarRow.Kind) -> String {
        guard case .note(_, let note) = kind else { return "" }
        return switch note {
        case .loading: String(localized: "sidebar.note.loading", defaultValue: "正在读取…", comment: "边栏：正在读取的说明行（SB-T13）")
        case .denied: String(localized: "sidebar.note.denied", defaultValue: "没有权限访问 · ", comment: "边栏：没有权限的说明行，后面接“打开系统设置”链接（SB-T14）")
            + String(localized: "sidebar.note.openSettings", defaultValue: "打开系统设置", comment: "边栏没有权限的说明行里的链接（SB-T14）")
        case .unreachable: String(localized: "sidebar.note.unreachable", defaultValue: "这个位置现在连不上", comment: "边栏：连不上的说明行（SB-T15）")
        case .missing: String(localized: "找不到这个文件夹，它所在的磁盘可能没有接上。")
        }
    }

    func configure(_ kind: SidebarRow.Kind) {
        guard case .note(_, let note) = kind else { return }
        spinner.stopAnimation(nil)
        link.isHidden = true
        let text: String
        switch note {
        case .loading:
            text = String(localized: "sidebar.note.loading", defaultValue: "正在读取…", comment: "边栏：正在读取的说明行（SB-T13）")
            spinner.startAnimation(nil)
        case .denied:
            text = String(localized: "sidebar.note.denied", defaultValue: "没有权限访问 · ", comment: "边栏：没有权限的说明行，后面接“打开系统设置”链接（SB-T14）")
            link.isHidden = false
        case .unreachable:
            text = String(localized: "sidebar.note.unreachable", defaultValue: "这个位置现在连不上", comment: "边栏：连不上的说明行（SB-T15）")
        case .missing:
            text = String(localized: "找不到这个文件夹，它所在的磁盘可能没有接上。")
        }
        label.attributedStringValue = NSAttributedString(string: text, attributes: Self.attributes)
    }

    /// 打开“系统设置 › 隐私与安全性 › 文件与文件夹”（SB-98）；打不开退回“隐私与安全性”首页（实验 X13 的退路）
    @objc private func openSettings() {
        let files = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        let privacy = URL(string: "x-apple.systempreferences:com.apple.preference.security")
        if let files, NSWorkspace.shared.open(files) { return }
        if let privacy { NSWorkspace.shared.open(privacy) }
    }
}
