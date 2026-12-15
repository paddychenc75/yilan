import AppKit
import SwiftUI

// 边栏本体：AppKit 的 NSOutlineView（source list 样式，访达边栏同一种）包一层放进 SwiftUI（技术方案第二部分做法 A2）。
// 行高、字号、图标大小、展开三角都用系统边栏控件自己的，跟随“系统设置 › 外观 › 边栏图标大小”（SB-02）。
// 界面只把 SidebarTree 拍平的行照着画；点名字打开、点三角展开都交回 SidebarModel。这里不碰盘。

/// 大纲里的一项（NSOutlineView 按对象身份认行，所以按键复用）
final class SidebarItem: NSObject {
    enum Key: Hashable {
        case header(SidebarGroup)
        case folder(NodeID)
        case note(NodeID)
    }

    let key: Key
    var row: SidebarRow
    var children: [SidebarItem] = []

    init(key: Key, row: SidebarRow) {
        self.key = key
        self.row = row
    }

    var nodeID: NodeID? {
        if case .folder(let id) = key { return id }
        return nil
    }
}

struct SidebarOutline: NSViewRepresentable {
    let sidebar: SidebarModel
    /// 树变了的次数（读它让 SwiftUI 在变的时候调 updateNSView）
    let revision: Int
    let revealRevision: Int
    let keyboardSelection: NodeID?
    let keyboardFocus: Bool
    /// 右键一行时的菜单（SB-159）；不弹返回 nil
    let menuFor: (NodeID) -> NSMenu?

    func makeCoordinator() -> Coordinator { Coordinator(sidebar: sidebar) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = SidebarOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default           // 跟随系统的“边栏图标大小”（SB-02）
        outline.selectionHighlightStyle = .none   // 选中的样子全由行背景自己画（SB-15、SB-16）
        outline.allowsTypeSelect = false          // 按字母不跳到同名文件夹（SB-141）
        outline.allowsEmptySelection = true
        outline.backgroundColor = .clear
        outline.floatsGroupRows = false
        outline.indentationPerLevel = SidebarIndent.perLevel   // 最多缩 8 层，见 SidebarOutlineView.indentOverflow
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.autoresizesOutlineColumn = false
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.registerForDraggedTypes([.fileURL, .yilanInternalDrag])
        outline.setDraggingSourceOperationMask(.every, forLocal: true)
        outline.setDraggingSourceOperationMask([.copy, .link, .generic], forLocal: false)
        outline.onClick = { [weak coordinator = context.coordinator] item in coordinator?.clicked(item) }
        outline.onDragRow = { [weak coordinator = context.coordinator] item, event in coordinator?.beginDrag(item, event: event) }
        outline.menuForItem = { [weak coordinator = context.coordinator] item in coordinator?.menu(for: item) }
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false     // 不横向滚动，深的层靠省略名字放下；缩进最多 8 层（SB-12）
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)
        context.coordinator.reload()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        let selectionMoved = c.keyboardSelection != keyboardSelection
        c.keyboardSelection = keyboardSelection
        c.keyboardFocus = keyboardFocus
        c.menuFor = menuFor
        if c.lastRevision != revision { c.reload() } else { c.refreshRowStyles() }
        if c.lastReveal != revealRevision {
            c.lastReveal = revealRevision
            c.revealCurrent()
        }
        // 键盘换了选中的行：滚到看得见（SB-134）
        if selectionMoved, keyboardFocus { c.revealKeyboardSelection() }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        let sidebar: SidebarModel
        weak var outline: SidebarOutlineView?
        var lastRevision = -1
        var lastReveal = 0
        var keyboardSelection: NodeID?
        var keyboardFocus = false
        var menuFor: ((NodeID) -> NSMenu?)?
        private var top: [SidebarItem] = []
        private var cache: [SidebarItem.Key: SidebarItem] = [:]
        /// 照模型的状态展开、收起时，代理放行（用户点三角时不直接展开，交给模型）
        private var syncing = false

        init(sidebar: SidebarModel) {
            self.sidebar = sidebar
        }

        // MARK: 照树重建

        func reload() {
            lastRevision = sidebar.revision
            rebuild(from: sidebar.tree.rows())
            guard let outline else { return }
            syncing = true
            outline.reloadData()
            syncExpansion(top, in: outline)
            syncing = false
        }

        /// 把拍平的行按层级接回一棵树：组标题和根在最上层，说明行挂在它说明的那一行下面
        private func rebuild(from rows: [SidebarRow]) {
            var newCache: [SidebarItem.Key: SidebarItem] = [:]
            var newTop: [SidebarItem] = []
            var stack: [SidebarItem] = []
            for row in rows {
                let key: SidebarItem.Key = switch row.kind {
                case .header(let g): .header(g)
                case .folder(let id): .folder(id)
                case .note(let id, _): .note(id)
                }
                let item = cache[key] ?? SidebarItem(key: key, row: row)
                item.row = row
                item.children = []
                newCache[key] = item
                switch row.kind {
                case .header:
                    newTop.append(item)
                    stack = []
                case .folder:
                    if row.depth == 0 || stack.count < row.depth {
                        newTop.append(item)
                        stack = [item]
                    } else {
                        stack[row.depth - 1].children.append(item)
                        stack = Array(stack.prefix(row.depth)) + [item]
                    }
                case .note:
                    if row.depth >= 1, stack.count >= row.depth { stack[row.depth - 1].children.append(item) }
                }
            }
            cache = newCache
            top = newTop
        }

        private func syncExpansion(_ items: [SidebarItem], in outline: NSOutlineView) {
            for item in items {
                guard case .folder = item.key else { continue }
                let wants = item.row.disclosure == .expanded
                if wants, !outline.isItemExpanded(item) { outline.expandItem(item) }
                if !wants, outline.isItemExpanded(item) { outline.collapseItem(item) }
                if wants { syncExpansion(item.children, in: outline) }
            }
        }

        /// 只是键盘选中变了：重画行背景和文字颜色，不重建
        func refreshRowStyles() {
            guard let outline else { return }
            outline.enumerateAvailableRowViews { rowView, row in
                guard let item = outline.item(atRow: row) as? SidebarItem else { return }
                self.style(rowView as? SidebarRowView, cell: outline.view(atColumn: 0, row: row, makeIfNecessary: false), item: item)
            }
        }

        /// 滚到当前文件夹那一行（SB-76）：落在自动展开的那一棵里
        func revealCurrent() {
            guard let outline, let current = sidebar.tree.current else { return }
            let preferred = sidebar.tree.currentRoot
            var fallback: Int?
            for row in 0..<outline.numberOfRows {
                guard let item = outline.item(atRow: row) as? SidebarItem, let id = item.nodeID, id.path == current else { continue }
                if id.root == preferred {
                    outline.scrollRowToVisible(row)
                    return
                }
                if fallback == nil { fallback = row }
            }
            if let fallback { outline.scrollRowToVisible(fallback) }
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
            sidebar.click(id)
        }

        // MARK: 右键（SB-159 至 SB-161）

        /// 文件夹行（收藏、盘、子文件夹）才有菜单；组标题、说明行没有
        func menu(for item: SidebarItem) -> NSMenu? {
            guard let id = item.nodeID else { return nil }
            return menuFor?(id)
        }

        // MARK: 数据源

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let item = item as? SidebarItem else { return top.count }
            return item.children.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let item = item as? SidebarItem else { return top[index] }
            return item.children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let item = item as? SidebarItem, case .folder = item.key else { return false }
            return item.row.disclosure != .none
        }

        // MARK: 展开三角：交给模型（SB-74、SB-75、SB-83）

        func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
            if syncing { return true }
            guard let id = (item as? SidebarItem)?.nodeID else { return false }
            if isDragExpansion {
                // 拖着停在收起的行上约 1 秒，系统来展开（DR-10）：只展开、不来回切；系统会反复问。
                // 这个版本的一览还没读成功过的受保护位置停多久都不展开，拖动途中不弹授权框（DR-11）
                // 只展开鼠标停了约 1 秒的那一行：路过的行不展开（系统在拖动中也会问到刚划过的行）
                if dragHover?.id == id, let since = dragHover?.since, Date().timeIntervalSince(since) >= Self.springDelay,
                   sidebar.grantedForDrag(id.path), !sidebar.tree.isExpanded(id) { sidebar.expand(id) }
                return false
            }
            sidebar.toggleDisclosure(id)
            return false
        }

        /// 最近一次 validateDrop 的时间：之后不久系统来问展开、而且不是鼠标按在三角上，就是拖动中的自动展开
        private var lastDropValidation: Date?
        /// 拖动中鼠标下面的那一行和停上去的时刻（DR-10：停约 1 秒才展开）
        private var dragHover: (id: NodeID, since: Date)?
        static let springDelay: TimeInterval = 0.9
        private var isDragExpansion: Bool {
            guard let last = lastDropValidation, Date().timeIntervalSince(last) < 0.5 else { return false }
            return NSApp.currentEvent?.type != .leftMouseDown
        }

        func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
            if syncing { return true }
            if let id = (item as? SidebarItem)?.nodeID { sidebar.toggleDisclosure(id) }
            return false
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { false }

        func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { true }

        // MARK: 行和格子

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            let base = outlineView.rowHeight
            guard let item = item as? SidebarItem else { return base }
            switch item.key {
            case .header: return max(24, base - 4)
            case .folder: return base
            case .note:
                // 说明行可以折行（找不到的那一句长）：按此刻的宽量。字从上一层图标的左边开始、离行右边 6（设计稿 .fr8.note），
                // 说明行比它说明的那一行深一层，所以按 level - 1 算缩进；缩进最多 8 层（SB-184），和格子的位置一致
                let indent = SidebarIndent.indent(level: outlineView.level(forItem: item) - 1)
                let width = max(60, outlineView.bounds.width - indent - SidebarNoteCell.textInset - 6)
                let text = SidebarNoteCell.plainText(item.row.kind)
                let rect = (text as NSString).boundingRect(with: NSSize(width: width, height: 200), options: [.usesLineFragmentOrigin],
                                                           attributes: [.font: SidebarNoteCell.font])
                return max(22, ceil(rect.height) + 8)
            }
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
                cell.textField?.stringValue = group == .favorites
                    ? String(localized: "sidebar.group.favorites", defaultValue: "个人收藏", comment: "边栏组标题（SB-T07）")
                    : String(localized: "sidebar.group.locations", defaultValue: "位置", comment: "边栏组标题（SB-T08）")
                return cell
            case .folder(let id):
                let cell = outlineView.makeView(withIdentifier: SidebarFolderCell.identifier, owner: nil) as? SidebarFolderCell ?? SidebarFolderCell()
                cell.configure(item.row, state: sidebar.tree.state(id))
                // 推出按钮：只在盘本身那一行（SB-151）；row.ejectable 已经算上了 BuildFeature.eject（SB-158）
                let isVolumeRoot = id.root.kind == .volume && sidebar.isVolumeRow(id)
                cell.configureEject(mountPoint: item.row.ejectable && isVolumeRoot ? id.root.key : nil, name: item.row.name)
                cell.onEject = { [weak self] mountPoint in self?.sidebar.ejectVolume?(mountPoint) }
                style(nil, cell: cell, item: item)
                return cell
            case .note:
                let cell = outlineView.makeView(withIdentifier: SidebarNoteCell.identifier, owner: nil) as? SidebarNoteCell ?? SidebarNoteCell()
                cell.configure(item.row.kind)
                return cell
            }
        }

        /// 行背景：当前文件夹灰（白 12%，SB-15）；焦点在边栏时键盘选中的那一行强调色、图标和文字变白（SB-16）
        private func style(_ rowView: SidebarRowView?, cell: NSView?, item: SidebarItem) {
            let focused = keyboardFocus && item.nodeID != nil && item.nodeID == keyboardSelection
            if let rowView {
                rowView.isCurrent = item.row.isCurrent
                rowView.isFocused = focused
            }
            (cell as? SidebarFolderCell)?.setFocused(focused)
        }

        // MARK: 拖文件夹进“个人收藏”（SB-54 至 SB-57）

        /// 边栏里文件夹行拖出去：拖的是这个文件夹的路径（拖到“个人收藏”里就加进收藏，SB-55）
        func beginDrag(_ item: SidebarItem, event: NSEvent) {
            guard let outline, let id = item.nodeID else { return }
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

        /// 拖来的文件夹路径
        private func draggedURLs(_ info: NSDraggingInfo) -> [URL] {
            let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []
            return objects.compactMap { ($0 as? URL).map { ($0 as NSURL).filePathURL ?? $0 } }
        }

        /// 访达、边栏自己的文件夹：只接“个人收藏”的空白处或两行之间（出插入线，SB-54）；停在某一行上、别的组里、拖来的是文件或包、
        /// 已经在收藏里：不接（SB-56、SB-57、DR-13）。
        /// 一览自己拖出来的照片（带内部标记）：只接能放的文件夹行（DR-04 至 DR-06、DR-14），见 photoDropTarget
        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                         proposedChildIndex index: Int) -> NSDragOperation {
            lastDropValidation = Date()
            let hovered = outlineView.row(at: outlineView.convert(info.draggingLocation, from: nil))
            let hoveredID = hovered >= 0 ? (outlineView.item(atRow: hovered) as? SidebarItem)?.nodeID : nil
            if hoveredID != dragHover?.id { dragHover = hoveredID.map { ($0, Date()) } }
            if let paths = internalPaths(info) {
                guard let target = photoDropTarget(info, in: outlineView) else { return [] }
                outlineView.setDropItem(target.item, dropChildIndex: NSOutlineViewDropOnItemIndex)
                let mode = photoDropMode(paths, to: target.id, modifiers: NSEvent.modifierFlags)
                return DropDecision.dragOperation(mode, offered: info.draggingSourceOperationMask)
            }
            guard !sidebar.acceptableFavorites(draggedURLs(info)).isEmpty,
                  let insertion = favoriteInsertion(item: item, childIndex: index) else { return [] }
            outlineView.setDropItem(nil, dropChildIndex: insertion + 1)
            return .link
        }

        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
            lastDropValidation = nil
            dragHover = nil
            if let paths = internalPaths(info) {
                guard let id = (item as? SidebarItem)?.nodeID, index == NSOutlineViewDropOnItemIndex,
                      sidebar.acceptsPhotoDrop(id) else { return false }
                // 移动还是拷贝以松手那一刻按着的键为准（DR-08）
                let mode = photoDropMode(paths, to: id, modifiers: NSEvent.modifierFlags)
                sidebar.dropPhotos?(paths, URL(fileURLWithPath: id.path, isDirectory: true), mode)
                return true
            }
            guard let insertion = favoriteInsertion(item: item, childIndex: index) else { return false }
            return sidebar.addFavorites(draggedURLs(info), at: insertion) > 0
        }

        // MARK: 一览的照片拖到文件夹行上（FT19、FT20，尽量做；做法 A14）

        /// 拖来的是一览自己的照片：内部标记里的路径；不是返回 nil（访达、别的应用的文件不接，DR-13）
        private func internalPaths(_ info: NSDraggingInfo) -> [String]? {
            guard let items = info.draggingPasteboard.pasteboardItems,
                  items.contains(where: { $0.types.contains(.yilanInternalDrag) }) else { return nil }
            return items.compactMap { $0.string(forType: .yilanInternalDrag) }
        }

        /// 鼠标下面那一行，能放就返回它（落在行的上下边缘时系统提议“两行之间”，这里一律按压在那一行上算）。
        /// 组标题、说明行、空白处、不能放的行：nil，不高亮（DR-05、DR-14）。没做 FT19 时一律 nil（DR-40）
        private func photoDropTarget(_ info: NSDraggingInfo, in outlineView: NSOutlineView) -> (item: SidebarItem, id: NodeID)? {
            guard BuildFeature.dragToSidebar.isBuilt else { return nil }
            let row = outlineView.row(at: outlineView.convert(info.draggingLocation, from: nil))
            guard row >= 0, let item = outlineView.item(atRow: row) as? SidebarItem, let id = item.nodeID,
                  sidebar.acceptsPhotoDrop(id) else { return nil }
            return (item, id)
        }

        /// 移动还是拷贝（DR-07、DR-08）：照片所在的盘和目标所在的盘按路径比，不碰盘
        private func photoDropMode(_ paths: [String], to id: NodeID, modifiers: NSEvent.ModifierFlags) -> BatchTransfer.Mode {
            DropDecision.operation(source: paths.first ?? "", target: id.path, mountPoints: sidebar.dropMountPoints, modifiers: modifiers)
        }

        /// 落点换成“加在收藏里的第几项之前”；不在收藏的两行之间返回 nil
        private func favoriteInsertion(item: Any?, childIndex index: Int) -> Int? {
            guard item == nil, index != NSOutlineViewDropOnItemIndex else { return nil }
            // 最上层：[个人收藏标题, 收藏…, 位置标题, …]。在标题之后、位置标题之前（含位置标题正上方）都算收藏里
            guard let locations = top.firstIndex(where: { $0.key == .header(.locations) }) else { return nil }
            guard index >= 1, index <= locations else { return nil }
            return index - 1
        }
    }
}

// MARK: - 大纲本身

/// 点了不抢焦点（SB-82）：键盘焦点是模型里的状态，不让它当第一响应者；点名字、图标交给模型，点三角照系统
final class SidebarOutlineView: NSOutlineView {
    var onClick: ((SidebarItem) -> Void)?
    var onDragRow: ((SidebarItem, NSEvent) -> Void)?
    var menuForItem: ((SidebarItem) -> NSMenu?)?

    override var acceptsFirstResponder: Bool { false }

    /// source list 给最上层的行也留了一层缩进；设计稿（.fr8）里三角的中线离行背景左边 15（画板 513：行 18、三角 28–38）。
    /// 整体往左挪这么多，层与层之间的缩进照系统
    static let leadingShift: CGFloat = 4
    /// source list 在第一行上面自带的空白（macOS 11 起是 10）
    static let sourceListTopPadding: CGFloat = 10

    /// 缩进最多 8 层（SB-12、SB-184，负责人 2026-12-15 定）：系统按层级缩进，第 9 层起多出来的部分挪回来。
    /// 展开三角和格子（图标、名字）挪同样多；说明行按它说明的那一行算，三者不错位
    func indentOverflow(atRow row: Int) -> CGFloat {
        guard row >= 0, let item = item(atRow: row) as? SidebarItem else { return 0 }
        let isNote = if case .note = item.key { true } else { false }
        return SidebarIndent.overflow(level: level(forRow: row), isNote: isNote)
    }

    /// 浅层三角相对“层数 × 14”和行顶的位置、大小：层很深时系统算出的三角超出这一列、返回空，照它推算
    private var outlineCellTemplate: (dx: CGFloat, dy: CGFloat, size: NSSize)?

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var r = super.frameOfOutlineCell(atRow: row)
        let overflow = indentOverflow(atRow: row)
        let level = CGFloat(level(forRow: row))
        if r.isEmpty {
            // 系统给空：没有三角的行（照样返回空），或者层太深、三角被挤出了这一列（挪回封顶的位置后照样画）
            guard overflow > 0, let item = item(atRow: row), isExpandable(item), let t = outlineCellTemplate else { return r }
            r = NSRect(x: t.dx + level * indentationPerLevel, y: rect(ofRow: row).minY + t.dy, width: t.size.width, height: t.size.height)
        } else if overflow == 0 {
            outlineCellTemplate = (r.minX - level * indentationPerLevel, r.minY - rect(ofRow: row).minY, r.size)
        }
        r.origin.x -= Self.leadingShift + overflow
        return r
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var r = super.frameOfCell(atColumn: column, row: row)
        let overflow = indentOverflow(atRow: row)
        r.origin.x -= Self.leadingShift + overflow
        r.size.width += Self.leadingShift + overflow
        // 右边也拉到行背景的右边：推出按钮、小锁 / 警告图标离行背景右边 6 点（画板 517 ⑥ ⑨）
        if let rowView = rowView(atRow: row, makeIfNecessary: false) {
            r.size.width = max(r.width, rowView.frame.maxX - r.minX)
        }
        return r
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let row = self.row(at: p)
        guard row >= 0, let item = item(atRow: row) as? SidebarItem else { return }
        guard case .folder = item.key else { return }   // 组标题、说明行：什么都不做
        // ⌃点按：和右键一样弹菜单，不打开（SB-160）
        if event.modifierFlags.contains(.control) {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        // 点三角：照系统展开、收起（代理把它交给模型）
        if frameOfOutlineCell(atRow: row).insetBy(dx: -3, dy: -3).contains(p) {
            super.mouseDown(with: event)
            return
        }
        // 等松手或拖动：松手 = 点一下打开（SB-80）；拖过 4 点 = 拖这个文件夹（SB-55）
        guard let window else { return }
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

    // MARK: 悬停（设计稿 .fr8.hov：白 7% 底）

    private var hoveredRow = -1

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["sidebarHover"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["sidebarHover": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        setHovered(row(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHovered(-1)
    }

    private func setHovered(_ row: Int) {
        var target = row
        if target >= 0, let item = item(atRow: target) as? SidebarItem, item.nodeID == nil { target = -1 }   // 组标题、说明行不变亮
        guard target != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < numberOfRows { (rowView(atRow: hoveredRow, makeIfNecessary: false) as? SidebarRowView)?.isHovered = false }
        hoveredRow = target
        if target >= 0 { (rowView(atRow: target, makeIfNecessary: false) as? SidebarRowView)?.isHovered = true }
    }

    override func reloadData() {
        hoveredRow = -1
        disclosureHandedOut.removeAll()
        super.reloadData()
    }

    // MARK: 展开三角按钮复用（v0.8 内存）

    /// 要过的展开三角按钮。NSOutlineView 每次 reloadData 都给有三角的行新建按钮，旧按钮被系统的通知观察者留着、
    /// 一直不放（macOS 27 实测；单独的 NSOutlineView 也一样）。边栏换一次文件夹整个重载一次，13 行有三角就多 13 个，
    /// 换 20 次多 260 个，内存跟着换的次数一直涨。这里把已经从行上摘下来的旧按钮拿回来用，按钮总数不再增长
    private var disclosureButtons: [NSView] = []
    /// 刚给出去、还没装到行上的按钮（不能马上再给一次）。装上了就划掉；整个重载时全部划掉
    private var disclosureHandedOut: Set<ObjectIdentifier> = []

    override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        guard identifier == NSOutlineView.disclosureButtonIdentifier else { return super.makeView(withIdentifier: identifier, owner: owner) }
        for button in disclosureButtons where button.superview != nil { disclosureHandedOut.remove(ObjectIdentifier(button)) }
        let reused = disclosureButtons.first { $0.superview == nil && !disclosureHandedOut.contains(ObjectIdentifier($0)) }
        guard let button = reused ?? super.makeView(withIdentifier: identifier, owner: owner) else { return nil }
        if reused == nil { disclosureButtons.append(button) }
        disclosureHandedOut.insert(ObjectIdentifier(button))
        return button
    }

    /// 要过的展开三角按钮个数（测试用）
    var disclosureButtonCount: Int { disclosureButtons.count }

    /// 右键（SB-159 至 SB-161）：文件夹行弹菜单，那一行出现系统的环形外框（交给 NSTableView 画）；不打开、不把焦点移进边栏（SB-160）。
    /// 组标题、说明行、空白处不弹
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) as? SidebarItem, item.nodeID != nil,
              let built = menuForItem?(item) else { return nil }
        menu = built
        return super.menu(for: event)
    }

    override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.link, .generic] : [.copy, .link, .generic]
    }

    // 自己画选中的样子：系统的选中高亮不要
    override func drawBackground(inClipRect clipRect: NSRect) {}
}

/// 行背景（设计稿 .fr8）：圆角 7；当前文件夹白 12%；焦点在边栏时键盘选中的那一行强调色
final class SidebarRowView: NSTableRowView {
    var isCurrent = false { didSet { if oldValue != isCurrent { needsDisplay = true } } }
    var isFocused = false { didSet { if oldValue != isFocused { needsDisplay = true } } }
    var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }

    override func drawBackground(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        if isFocused {
            NSColor.controlAccentColor.setFill()
            path.fill()
        } else if isCurrent {
            NSColor.white.withAlphaComponent(0.12).setFill()
            path.fill()
        } else if isHovered {
            NSColor.white.withAlphaComponent(0.07).setFill()
            path.fill()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {}
    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isFocused || isTargetForDropOperation ? .emphasized : .normal }

    /// 拖放落点（画板 527 .dp8，DR-04）：强调色底，外面一圈 2 点的浅蓝光；图标、三角变白。不用 source list 自己的蓝色高亮（实验 X11）
    override var isTargetForDropOperation: Bool {
        didSet {
            guard oldValue != isTargetForDropOperation else { return }
            needsDisplay = true
            for case let cell as SidebarFolderCell in subviews { cell.setDropTarget(isTargetForDropOperation) }
        }
    }

    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 3)
        let glow = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2), xRadius: 9, yRadius: 9)
        NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 0.45).setFill()
        glow.fill()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
    }
}

// MARK: - 格子

/// 组标题（SB-50）：灰色 11 号字，不能点、不能收起
final class SidebarHeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.header")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = NSColor.white.withAlphaComponent(0.44)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        // 不交给 textField：source list 会把它的字号按行高改大
        NSLayoutConstraint.activate([
            // 字的左边和第一层三角的左边对齐（画板 513 .gh：离行背景左边 8）
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -13),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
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

/// 文件夹行（设计稿 .fr8）：三角（大纲自带）、图标（SF Symbols，强调色）、名字（从中间省略，SB-10；悬停全名，SB-11）、
/// 右边的小锁 / 警告 / 转圈。变淡的行图标和名字 45%（SB-62、SB-110）
final class SidebarFolderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.folder")
    /// 图标中线、名字左边离格子左边多少（格子左边 = 三角中线 + 6）
    static let iconCenter: CGFloat = 15.5
    static let nameLeading: CGFloat = 30

    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    /// 推出按钮（SB-151、SB-152，尽量做）：只有可推出的盘那一行有
    private let eject = SidebarEjectButton()
    private var dimmed = false
    private var focused = false
    private var dropTarget = false
    /// 点了推出按钮（挂载点）
    var onEject: ((String) -> Void)?
    private var ejectMountPoint: String?
    private var accessoryToEject: NSLayoutConstraint?
    private var nameToEject: NSLayoutConstraint?
    private var ejectWidth: NSLayoutConstraint?
    private var accessoryToEdge: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.imageScaling = .scaleProportionallyDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        name.lineBreakMode = .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = true
        name.maximumNumberOfLines = 1
        name.translatesAutoresizingMaskIntoConstraints = false
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        accessory.translatesAutoresizingMaskIntoConstraints = false
        accessory.contentTintColor = NSColor.white.withAlphaComponent(0.44)
        accessory.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        eject.translatesAutoresizingMaskIntoConstraints = false
        eject.target = self
        eject.action = #selector(ejectClicked)
        eject.isHidden = true
        addSubview(icon)
        addSubview(name)
        addSubview(accessory)
        addSubview(eject)
        imageView = icon
        textField = name
        // 推出按钮在最右（设计稿 .fr8 .aux：行的右内边距 6，和小锁、警告之间 4）
        let toEject = accessory.trailingAnchor.constraint(equalTo: eject.leadingAnchor, constant: -4)
        // 没有推出按钮时：小锁、警告图形的中线离行右边约 15（画板 517 ⑤ ⑥）
        let toEdge = accessory.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9)
        accessoryToEject = toEject
        accessoryToEdge = toEdge
        // 没有推出按钮的行，名字一直可以写到行右边 6 处（不给看不见的推出按钮留位置）
        let nameToEject = name.trailingAnchor.constraint(lessThanOrEqualTo: eject.leadingAnchor, constant: 0)
        let ejectWidth = eject.widthAnchor.constraint(equalToConstant: 0)
        self.nameToEject = nameToEject
        self.ejectWidth = ejectWidth
        let nameLead = name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.nameLeading)
        nameLead.priority = .defaultHigh
        NSLayoutConstraint.activate([
            // 图标中线、名字左边按设计稿 .fr8 放（画板 513：三角中线 33、图标中线 54.5、名字 69），不随各个图标的宽窄变；
            // 系统边栏图标调大时名字不压图标（图标框本身比图形宽一圈）
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconCenter),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLead,
            name.leadingAnchor.constraint(greaterThanOrEqualTo: icon.trailingAnchor),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameToEject,
            accessory.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 4),
            toEdge,
            accessory.centerYAnchor.constraint(equalTo: centerYAnchor),
            eject.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            eject.centerYAnchor.constraint(equalTo: centerYAnchor),
            ejectWidth,
            eject.heightAnchor.constraint(equalToConstant: SidebarEjectButton.side),
        ])
    }

    @objc private func ejectClicked() {
        if let ejectMountPoint { onEject?(ejectMountPoint) }
    }

    /// 推出按钮：可推出的盘的那一行才有（SB-151、SB-158），悬停提示和读屏 SB-T18
    func configureEject(mountPoint: String?, name: String) {
        ejectMountPoint = mountPoint
        let shown = mountPoint != nil
        eject.isHidden = !shown
        accessoryToEdge?.isActive = !shown
        accessoryToEject?.isActive = shown
        ejectWidth?.constant = shown ? SidebarEjectButton.side : 0
        nameToEject?.constant = shown ? -4 : 0
        let title = BrowserModel.ejectTitle(name)
        eject.toolTip = shown ? title : nil
        eject.setAccessibilityLabel(shown ? title : nil)
    }

    func setDropTarget(_ on: Bool) {
        guard dropTarget != on else { return }
        dropTarget = on
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ row: SidebarRow, state: Children) {
        let symbol = row.symbol ?? "folder"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.image?.isTemplate = true
        name.stringValue = row.name
        // 悬停：全名（SB-15）；收藏里没连上的网络位置是“点一下连接…”（SB-T17，FT24）
        toolTip = row.hint ?? row.name
        name.toolTip = row.hint ?? row.name
        dimmed = row.dimmed
        // 右边：没有权限的小锁（SB-97）、连不上的警告（SB-110）
        switch state {
        case .denied: accessory.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
        case .unreachable: accessory.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        default: accessory.image = nil
        }
        accessory.isHidden = accessory.image == nil
        applyColors()
        setAccessibilityLabel(row.name)
    }

    func setFocused(_ on: Bool) {
        guard focused != on else { return }
        focused = on
        applyColors()
    }

    private func applyColors() {
        let strong = focused || dropTarget
        icon.contentTintColor = strong ? .white : .controlAccentColor
        name.textColor = .white
        accessory.contentTintColor = strong ? .white : NSColor.white.withAlphaComponent(0.44)
        icon.alphaValue = dimmed ? 0.45 : 1
        name.alphaValue = dimmed ? 0.45 : 1
    }
}

/// 推出按钮（画板 517 ⑨、设计稿 .fr8 .ej）：20 × 20、圆角 6，图标灰（白 60%）；悬停白 12% 底、图标变白（SB-152）
final class SidebarEjectButton: NSButton {
    static let side: CGFloat = 20
    private var hovered = false { didSet { if oldValue != hovered { needsDisplay = true; updateTint() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        title = ""
        image = NSImage(systemSymbolName: "eject", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        image?.isTemplate = true
        setButtonType(.momentaryChange)
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateTint() {
        contentTintColor = hovered ? .white : NSColor.white.withAlphaComponent(0.6)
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
            NSColor.white.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

/// 说明行（SB-T13 至 SB-T16）：灰色小字；“正在读取…”带转圈；没有权限的“打开系统设置”是强调色链接（SB-97、SB-98）。
/// 不能选、不能右键（SB-161）
final class SidebarNoteCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.note")
    static let font = NSFont.systemFont(ofSize: 11.5)
    /// 第一层的说明行，字离大纲左边多远（行背景左边 0，字 28：画板 517 ⑤ 行 18、字 46）
    static let textInset: CGFloat = 28

    private let label = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let link = NSButton(title: "", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.font = Self.font
        label.textColor = NSColor.white.withAlphaComponent(0.44)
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
                                                  attributes: [.font: Self.font, .foregroundColor: NSColor.controlAccentColor])
        addSubview(label)
        addSubview(spinner)
        addSubview(link)
        NSLayoutConstraint.activate([
            // 和上一层的图标左边对齐（画板 517 ⑤：行 18、字 46）：格子比上一层深一层（14），图标左边在上一层格子 +7
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarFolderCell.iconCenter - 8.5 - 14),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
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
        switch note {
        case .loading:
            label.stringValue = String(localized: "sidebar.note.loading", defaultValue: "正在读取…", comment: "边栏：正在读取的说明行（SB-T13）")
            spinner.startAnimation(nil)
        case .denied:
            label.stringValue = String(localized: "sidebar.note.denied", defaultValue: "没有权限访问 · ", comment: "边栏：没有权限的说明行，后面接“打开系统设置”链接（SB-T14）")
            link.isHidden = false
        case .unreachable:
            label.stringValue = String(localized: "sidebar.note.unreachable", defaultValue: "这个位置现在连不上", comment: "边栏：连不上的说明行（SB-T15）")
        case .missing:
            label.stringValue = String(localized: "找不到这个文件夹，它所在的磁盘可能没有接上。")
        }
    }

    /// 打开“系统设置 › 隐私与安全性 › 文件与文件夹”（SB-98）；打不开退回“隐私与安全性”首页（实验 X13 的退路）
    @objc private func openSettings() {
        let files = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        let privacy = URL(string: "x-apple.systempreferences:com.apple.preference.security")
        if let files, NSWorkspace.shared.open(files) { return }
        if let privacy { NSWorkspace.shared.open(privacy) }
    }
}
