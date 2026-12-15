import AppKit
import SwiftUI

// 边栏本体：AppKit 的 NSOutlineView（source list 样式，访达边栏同一种）包一层放进 SwiftUI（技术方案第二部分做法 A2）。
// 2026-12-15 通栏（技术方案第四部分第 4 节、实验 X23）：行用一览自己定的尺寸，不跟“系统设置 › 外观 › 边栏图标大小”变（SB-02）：
// 行距 29（行背景 28）、名字 13、图标 16 灰色（只有当前文件夹强调色）、三角是自己画的按钮（平时很浅，鼠标进玻璃或焦点在边栏时变亮）。
// 一行从左到右（行背景左边算 0）：6 + 层级缩进、三角 12、空 6、图标 16、空 6、名字。
// 界面只把 SidebarTree 拍平的行照着画；点名字打开、点三角展开都交回 SidebarModel。这里不碰盘。

/// 大纲里的一项（NSOutlineView 按对象身份认行，所以按键复用）
final class SidebarItem: NSObject {
    enum Key: Hashable {
        case header(SidebarGroup)
        case folder(NodeID)
        case note(NodeID)
        /// 很深的路径中间折起来的那一行（SB-213），身份是折起来的第一层
        case fold(NodeID)
    }

    let key: Key
    var row: SidebarRow
    var children: [SidebarItem] = []

    init(key: Key, row: SidebarRow) {
        self.key = key
        self.row = row
    }

    /// 文件夹行的身份；组标题、说明行、折叠行没有（不弹菜单、不接拖放、不能拖，SB-161、SB-217）
    var nodeID: NodeID? {
        if case .folder(let id) = key { return id }
        return nil
    }

    /// 键盘能停的行（文件夹行、折叠行）的身份，和 SidebarModel.keyboardSelection 比
    var selectionID: NodeID? {
        switch key {
        case .folder(let id), .fold(let id): id
        case .header, .note: nil
        }
    }

    var isFold: Bool {
        if case .fold = key { return true }
        return false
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
    /// 鼠标在边栏玻璃里（SB-207：三角变亮）
    var pointerInGlass = false

    func makeCoordinator() -> Coordinator { Coordinator(sidebar: sidebar) }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = SidebarOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        // 行距固定 29，不跟系统的“边栏图标大小”（SB-02；实验 X23：.custom 下小 / 中 / 大三档行高、字号、左边距一样）
        outline.rowSizeStyle = .custom
        outline.rowHeight = SidebarOutlineView.rowPitch
        outline.intercellSpacing = .zero          // 行与行之间的 1 靠行背景上下各缩 0.5，点在两行之间也算点到行上
        outline.selectionHighlightStyle = .none   // 选中的样子全由行背景自己画（SB-15、SB-16）
        outline.allowsTypeSelect = false          // 按字母不跳到同名文件夹（SB-141）
        outline.allowsEmptySelection = true
        outline.backgroundColor = .clear
        outline.floatsGroupRows = false
        outline.indentationPerLevel = SidebarIndent.perLevel   // 每层 10、最多缩 6 层，位置见 SidebarOutlineView.frameOfCell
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
        scroll.hasHorizontalScroller = false     // 不横向滚动，深的层靠省略名字放下；缩进最多 6 层（SB-12）
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        // source list 在第一行上面自带 10 点空白：抵掉，第一个组标题的位置只由组标题行自己定（SB-208），外面的面板只管内边距
        scroll.contentInsets = NSEdgeInsets(top: -SidebarOutlineView.builtInTopPadding, left: 0, bottom: 0, right: 0)
        scroll.clipsToBounds = true
        context.coordinator.reload()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        let selectionMoved = c.keyboardSelection != keyboardSelection
        c.keyboardSelection = keyboardSelection
        c.keyboardFocus = keyboardFocus
        c.menuFor = menuFor
        // 三角变亮：鼠标在玻璃里，或者焦点在边栏里（SB-207）
        c.outline?.trianglesBright = pointerInGlass || keyboardFocus || ShotHooks.sidebarHover != nil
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
                case .fold(let id, _): .fold(id)
                }
                let item = cache[key] ?? SidebarItem(key: key, row: row)
                item.row = row
                item.children = []
                newCache[key] = item
                switch row.kind {
                case .header:
                    newTop.append(item)
                    stack = []
                case .folder, .fold:
                    // 折叠行挂在第 1 层下面、是当前文件夹上一级的哥哥（SB-212）：和文件夹行一样按层级接，自己没有孩子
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
            guard let outline, let selection = keyboardSelection, let item = cache[.folder(selection)] ?? cache[.fold(selection)] else { return }
            let row = outline.row(forItem: item)
            if row >= 0 { outline.scrollRowToVisible(row) }
        }

        // MARK: 点

        func clicked(_ item: SidebarItem) {
            // 折叠行：中间几层原地展开，不打开文件夹、焦点不动（SB-214）
            if item.isFold {
                sidebar.unfold()
                return
            }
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

        /// 行高（技术方案第四部分第 4 节）：文件夹行、折叠行 29；组标题第一组 20、后面的 32（设计稿 .gh 的上下留空，SB-208）；
        /// 说明行按字算高（11.5 号，放不下折行，SB-209）
        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            let base = SidebarOutlineView.rowPitch
            guard let item = item as? SidebarItem else { return base }
            switch item.key {
            case .header(let group): return group == .favorites ? SidebarHeaderCell.firstHeight : SidebarHeaderCell.laterHeight
            case .folder, .fold: return base
            case .note:
                // 字从它说明的那一行的图标左边开始、离行右边 6（设计稿 .fr8.note），说明行比那一行深一层，按 level - 1 算缩进
                let level = outlineView.level(forItem: item) - 1
                let width = max(60, outlineView.bounds.width - SidebarOutlineView.iconX(level: level) - 6)
                return SidebarNoteCell.height(SidebarNoteCell.plainText(item.row.kind), width: width)
            }
        }

        /// 截图用（`--shot-sidebar-hover=名字`）：行出现时摆成鼠标停在上面
        func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
            guard let name = ShotHooks.sidebarHover, !name.isEmpty, let item = outlineView.item(atRow: row) as? SidebarItem,
                  (name == "fold" && item.isFold) || (item.nodeID != nil && item.row.name == name) else { return }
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
            case .fold:
                let cell = outlineView.makeView(withIdentifier: SidebarFoldCell.identifier, owner: nil) as? SidebarFoldCell ?? SidebarFoldCell()
                cell.configure(item.row)
                cell.onPress = { [weak self] in self?.sidebar.unfold() }
                style(nil, cell: cell, item: item)
                return cell
            }
        }

        /// 行背景：当前文件夹灰（白 13%，SB-15）；焦点在边栏时键盘选中的那一行强调色、图标、三角和文字变白（SB-16、SB-220）
        private func style(_ rowView: SidebarRowView?, cell: NSView?, item: SidebarItem) {
            let focused = keyboardFocus && item.selectionID != nil && item.selectionID == keyboardSelection
            if let rowView {
                rowView.isCurrent = item.row.isCurrent
                rowView.isFocused = focused
            }
            (cell as? SidebarFolderCell)?.setFocused(focused)
            (cell as? SidebarFoldCell)?.focused = focused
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

    /// 行距 29：行背景 28，行与行之间空 1（SB-02）
    static let rowPitch: CGFloat = 29
    /// source list 在第一行上面自带的空白（macOS 11 起是 10；实验 X23 在小 / 中 / 大三档下都是 10）。SidebarOutline 用滚动区的
    /// 上内边距把它抵掉了
    static let builtInTopPadding: CGFloat = 10
    /// 外面的面板还要为这段空白让多少：已经在里面抵掉，是 0（SidebarView 原来减它，留着这个名字免得两边对不上）
    static let sourceListTopPadding: CGFloat = 0
    /// 三角的位置：行背景左边 + 6 + 层级缩进，宽 12（SB-02、设计稿 .fr8 .dt）
    static let triangleInset: CGFloat = 6
    static let triangleWidth: CGFloat = 12

    /// 第 level 层的三角左边（行背景左边是 0）
    static func triangleX(level: Int) -> CGFloat { triangleInset + SidebarIndent.indent(level: level) }
    /// 第 level 层的格子左边 = 三角右边：图标在格子里 +6，名字 +28
    static func cellX(level: Int) -> CGFloat { triangleX(level: level) + triangleWidth }
    /// 第 level 层的图标左边（说明行的字和它对齐，SB-209）
    static func iconX(level: Int) -> CGFloat { cellX(level: level) + SidebarFolderCell.iconLeading }

    /// 三角变亮（SB-207）：鼠标在边栏玻璃里，或者焦点在边栏里。变了就把看得见的三角都重画一遍（不重排、不重载）
    var trianglesBright = false {
        didSet {
            guard oldValue != trianglesBright else { return }
            for case let button as SidebarDisclosureButton in disclosureButtons where button.superview != nil { button.needsDisplay = true }
        }
    }

    /// 缩进每层 10、最多 6 层（SB-12、SB-184）：系统按层级算的位置不用，三角和格子都按封顶后的层级自己放，第 7 层起和第 6 层对齐。
    /// 说明行按它说明的那一行算（字和那一行的图标对齐），组标题占满一行
    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        guard row >= 0, let item = item(atRow: row), isExpandable(item) else { return .zero }
        let r = rect(ofRow: row)
        return NSRect(x: Self.triangleX(level: level(forRow: row)), y: r.minY, width: Self.triangleWidth, height: r.height)
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        let r = rect(ofRow: row)
        guard row >= 0, let item = item(atRow: row) as? SidebarItem else { return super.frameOfCell(atColumn: column, row: row) }
        let x: CGFloat = switch item.key {
        case .header: 0
        case .folder, .fold: Self.cellX(level: level(forRow: row))
        case .note: Self.cellX(level: level(forRow: row) - 1)
        }
        // 右边拉到行背景的右边：推出按钮、小锁 / 警告图标离行背景右边 6 点（画板 517 ⑥ ⑨）
        return NSRect(x: x, y: r.minY, width: max(0, r.maxX - x), height: r.height)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let row = self.row(at: p)
        guard row >= 0, let item = item(atRow: row) as? SidebarItem else { return }
        // 组标题、说明行：什么都不做
        switch item.key {
        case .folder: break
        case .fold:
            // 折叠行（SB-214、SB-217）：⌃点按不弹菜单；双击也只算一次；不能拖
            guard !event.modifierFlags.contains(.control), event.clickCount == 1 else { return }
        case .header, .note: return
        }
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
                if !item.isFold { onDragRow?(item, event) }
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
        if target >= 0, let item = item(atRow: target) as? SidebarItem, item.selectionID == nil { target = -1 }   // 组标题、说明行不变亮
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

    // MARK: 展开三角按钮：自己画（SB-207），并且复用（v0.8 内存）

    /// 要过的展开三角按钮。NSOutlineView 每次 reloadData 都给有三角的行新建按钮，旧按钮被系统的通知观察者留着、
    /// 一直不放（macOS 27 实测；单独的 NSOutlineView 也一样）。边栏换一次文件夹整个重载一次，13 行有三角就多 13 个，
    /// 换 20 次多 260 个，内存跟着换的次数一直涨。这里把已经从行上摘下来的旧按钮拿回来用，按钮总数不再增长
    private var disclosureButtons: [NSView] = []
    /// 刚给出去、还没装到行上的按钮（不能马上再给一次）。装上了就划掉；整个重载时全部划掉
    private var disclosureHandedOut: Set<ObjectIdentifier> = []

    /// 系统的三角颜色改不了，换成自己画的 SidebarDisclosureButton（实验 X23）：系统按钮的点击动作（target、action）照搬过来，
    /// 点、⌥ 点（展开全部）、读屏的“按下”仍走大纲自己的处理，交给代理的 shouldExpandItem / shouldCollapseItem
    override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        guard identifier == NSOutlineView.disclosureButtonIdentifier else { return super.makeView(withIdentifier: identifier, owner: owner) }
        for button in disclosureButtons where button.superview != nil { disclosureHandedOut.remove(ObjectIdentifier(button)) }
        let reused = disclosureButtons.first { $0.superview == nil && !disclosureHandedOut.contains(ObjectIdentifier($0)) }
        let button: NSView
        if let reused {
            button = reused
        } else {
            guard let system = super.makeView(withIdentifier: identifier, owner: owner) as? NSButton else { return nil }
            button = SidebarDisclosureButton(copying: system)
            disclosureButtons.append(button)
        }
        disclosureHandedOut.insert(ObjectIdentifier(button))
        return button
    }

    /// 要过的展开三角按钮个数（测试用）
    var disclosureButtonCount: Int { disclosureButtons.count }

    /// 右键（SB-159 至 SB-161）：文件夹行弹菜单，那一行出现系统的环形外框（交给 NSTableView 画）；不打开、不把焦点移进边栏（SB-160）。
    /// 组标题、说明行、折叠行、空白处不弹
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

/// 展开三角（设计稿 .fr8 .dt）：12 宽的位置里画一个 9 点的 ›（线宽 0.9，圆头），展开时朝下。
/// 颜色（SB-207）：平时白 26%；鼠标进了边栏玻璃或焦点在边栏里白 55%；键盘选中的行、拖放落点的行白色。
/// 按钮样式仍是 .disclosure：读屏照样读成“展开三角”、值是展开 / 收起（实验 X23）
final class SidebarDisclosureButton: NSButton {
    init(copying system: NSButton) {
        super.init(frame: system.frame)
        identifier = system.identifier
        target = system.target
        action = system.action
        setButtonType(.pushOnPushOff)
        bezelStyle = .disclosure
        title = ""
        state = system.state
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var state: NSControl.StateValue { didSet { if oldValue != state { needsDisplay = true } } }

    private var rowView: SidebarRowView? { superview as? SidebarRowView }

    var color: NSColor {
        if let rowView, rowView.isFocused || rowView.isTargetForDropOperation { return .white }
        let bright = (rowView?.superview as? SidebarOutlineView)?.trianglesBright ?? false
        return NSColor.white.withAlphaComponent(bright ? 0.55 : 0.26)
    }

    override func draw(_ dirtyRect: NSRect) {
        // 设计稿的 › 是 24 格的 M9 6 l6 6 -6 6，画在 9 点里：缩放 0.375，居中
        let scale: CGFloat = 9 / 24
        let path = NSBezierPath()
        path.move(to: NSPoint(x: -3 * scale, y: -6 * scale))
        path.line(to: NSPoint(x: 3 * scale, y: 0))
        path.line(to: NSPoint(x: -3 * scale, y: 6 * scale))
        path.lineWidth = 2.4 * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        var t = AffineTransform(translationByX: bounds.midX, byY: bounds.midY)
        if state == .on { t.rotate(byDegrees: isFlipped ? 90 : -90) }   // 展开：朝下
        path.transform(using: t)
        color.setStroke()
        path.stroke()
    }
}

/// 行背景（设计稿 .fr8）：高 28（上下各缩 0.5）、圆角 8；当前文件夹白 13%；悬停白 6%；焦点在边栏时键盘选中的那一行强调色
final class SidebarRowView: NSTableRowView {
    var isCurrent = false { didSet { if oldValue != isCurrent { needsDisplay = true } } }
    var isFocused = false { didSet { if oldValue != isFocused { needsDisplay = true; redrawTriangle() } } }
    var isHovered = false {
        didSet {
            guard oldValue != isHovered else { return }
            needsDisplay = true
            for case let cell as SidebarFoldCell in subviews { cell.hovered = isHovered }
        }
    }

    static let radius: CGFloat = 8

    private var backgroundRect: NSRect { bounds.insetBy(dx: 0, dy: 0.5) }

    override func drawBackground(in dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: backgroundRect, xRadius: Self.radius, yRadius: Self.radius)
        if isFocused {
            NSColor.controlAccentColor.setFill()
            path.fill()
        } else if isCurrent {
            NSColor.white.withAlphaComponent(0.13).setFill()
            path.fill()
        } else if isHovered {
            NSColor.white.withAlphaComponent(0.06).setFill()
            path.fill()
        }
    }

    private func redrawTriangle() {
        for case let button as SidebarDisclosureButton in subviews { button.needsDisplay = true }
    }

    override func drawSelection(in dirtyRect: NSRect) {}
    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isFocused || isTargetForDropOperation ? .emphasized : .normal }

    /// 拖放落点（画板 527 .dp8，DR-04）：强调色底，外面一圈 2 点的浅蓝光；图标、三角变白。不用 source list 自己的蓝色高亮（实验 X11）
    override var isTargetForDropOperation: Bool {
        didSet {
            guard oldValue != isTargetForDropOperation else { return }
            needsDisplay = true
            redrawTriangle()
            for case let cell as SidebarFolderCell in subviews { cell.setDropTarget(isTargetForDropOperation) }
        }
    }

    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        let rect = backgroundRect.insetBy(dx: 2, dy: 2)
        let glow = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2), xRadius: Self.radius + 2, yRadius: Self.radius + 2)
        NSColor(srgbRed: 10 / 255, green: 132 / 255, blue: 1, alpha: 0.4).setFill()
        glow.fill()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: Self.radius, yRadius: Self.radius).fill()
    }
}

// MARK: - 格子

/// 组标题（SB-50、SB-208）：11 号半粗、白 60% 垫淡暗影（设计稿白 42%，亮照片上读不出来才调），左边和第 0 层的三角对齐（设计稿 .gh：离行背景左边 8）。
/// 第一组的标题行高 20（字离玻璃上边 14 = 面板内边距 12 + 2），后面的 32（离上一组最后一行 14）；字下面离这一组第一行 5
final class SidebarHeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.header")
    static let firstHeight: CGFloat = 20
    static let laterHeight: CGFloat = 32
    static let textLeading: CGFloat = 8
    /// 字（行高 13）的下边离行的下边
    static let textBottom: CGFloat = 5
    /// 设计稿白 42%；很亮的照片上对比只有约 1.7:1 读不出来，提到 60% 再垫暗影（2026-12-15，见验收 对照.md）
    static let textAlpha: CGFloat = 0.6
    static let haloAlpha: CGFloat = 0.45

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = NSColor.white.withAlphaComponent(Self.textAlpha)
        // 很亮的照片上玻璃变成浅灰，白字只靠不透明度读不出来：字后面垫一圈很淡的暗影（暗照片上看不出来）
        let halo = NSShadow()
        halo.shadowColor = NSColor.black.withAlphaComponent(Self.haloAlpha)
        halo.shadowBlurRadius = 3
        halo.shadowOffset = .zero
        label.wantsLayer = true
        label.shadow = halo
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        // 不交给 textField：source list 会按行高改字号
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            // 11 号字的框比 CSS 的行高 13 高约 1，下边对齐时往下多让 1
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -(Self.textBottom - 1)),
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

/// 文件夹行（设计稿 .fr8，SB-206）：图标 16（灰色 58%，当前文件夹强调色）、名字 13 号（白 86%，当前文件夹白色；从中间省略，SB-10；
/// 悬停全名，SB-11）、右边的小锁 / 警告（白 42%）和推出按钮。变淡的行图标和名字 45%（SB-62、SB-110）。
/// 格子左边就是三角的右边：图标在 +6，名字在 +28；名字右边离行背景右边至少 6，和右边的小图标之间空 6
final class SidebarFolderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.folder")
    static let iconLeading: CGFloat = 6
    static let iconSize: CGFloat = 16
    static let nameLeading: CGFloat = 28
    static let trailing: CGFloat = 6
    static let font = NSFont.systemFont(ofSize: 13)
    /// 文字框自带左右各 2 点的留白（实测：字比框的左边靠右 2 点），框往左挪 2，字才落在设计稿的位置
    static let textFieldInset: CGFloat = 2

    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    /// 推出按钮（SB-151、SB-152，尽量做）：只有可推出的盘那一行有
    private let eject = SidebarEjectButton()
    private var dimmed = false
    private var current = false
    private var focused = false
    private var dropTarget = false
    /// 点了推出按钮（挂载点）
    var onEject: ((String) -> Void)?
    private var ejectMountPoint: String?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.imageScaling = .scaleProportionallyDown
        icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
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
        imageView = icon
        textField = name
    }

    /// 位置按设计稿算好直接摆（不用约束）：行高、字号固定，不随系统设置变
    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = NSRect(x: Self.iconLeading, y: (h - Self.iconSize) / 2, width: Self.iconSize, height: Self.iconSize)
        // 右边一组（设计稿 .fr8 .aux）：小锁 / 警告、推出按钮，之间空 4，离行背景右边 6
        var auxLeft = bounds.width - Self.trailing
        if !eject.isHidden {
            auxLeft -= SidebarEjectButton.side
            eject.frame = NSRect(x: auxLeft, y: (h - SidebarEjectButton.side) / 2, width: SidebarEjectButton.side, height: SidebarEjectButton.side)
        }
        if !accessory.isHidden {
            let side: CGFloat = 13
            auxLeft -= (eject.isHidden ? 0 : 4) + side
            accessory.frame = NSRect(x: auxLeft, y: (h - side) / 2, width: side, height: side)
        }
        let hasAux = !eject.isHidden || !accessory.isHidden
        let nameRight = hasAux ? auxLeft - 6 : bounds.width - Self.trailing
        let nameHeight = ceil(name.intrinsicContentSize.height)
        let nameX = Self.nameLeading - Self.textFieldInset
        name.frame = NSRect(x: nameX, y: ((h - nameHeight) / 2).rounded(), width: max(0, nameRight + Self.textFieldInset - nameX), height: nameHeight)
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

    func configure(_ row: SidebarRow, state: Children) {
        let symbol = row.symbol ?? "folder"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.image?.isTemplate = true
        name.stringValue = row.name
        // 悬停：全名（SB-15）；收藏里没连上的网络位置是“点一下连接…”（SB-T17，FT24）
        toolTip = row.hint ?? row.name
        name.toolTip = row.hint ?? row.name
        dimmed = row.dimmed
        current = row.isCurrent
        // 右边：没有权限的小锁（SB-97）、连不上的警告（SB-110）
        switch state {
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

    /// 颜色（技术方案第四部分第 4 节的表）：键盘选中、拖放落点都白；当前文件夹名字白、图标强调色；其余名字白 86%、图标白 58%
    private func applyColors() {
        let strong = focused || dropTarget
        icon.contentTintColor = strong ? .white : current ? .controlAccentColor : NSColor.white.withAlphaComponent(0.58)
        name.textColor = strong || current ? .white : NSColor.white.withAlphaComponent(0.86)
        accessory.contentTintColor = strong ? .white : NSColor.white.withAlphaComponent(0.42)
        eject.onStrongRow = strong
        icon.alphaValue = dimmed ? 0.45 : 1
        name.alphaValue = dimmed ? 0.45 : 1
    }
}

/// 很深的路径中间折起来的那一行（设计稿 .fr8.fold，SB-213）：没有三角；16 × 16、圆角 5 的小方块（白 12%）里一个“⋯”（白 75%）；
/// 文字 SB-T36（白 50%，放不下末尾省略）。悬停：小方块白 20%、“⋯”变白；键盘选中：小方块白 28%、字和“⋯”白。
/// 悬停提示和读屏都是 SB-T37；读屏当它是一个按钮，“按下”等于点它（SB-219）
final class SidebarFoldCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.fold")
    private let badge = SidebarFoldBadge()
    private let label = NSTextField(labelWithString: "")
    var onPress: (() -> Void)?
    var hovered = false { didSet { if oldValue != hovered { applyColors() } } }
    var focused = false { didSet { if oldValue != focused { applyColors() } } }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.font = SidebarFolderCell.font
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        addSubview(badge)
        addSubview(label)
        // 不交给 textField：交给它后 source list 在键盘选中（强调色背景）时把字压到约 57%，设计稿要白
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let h = bounds.height
        let side = SidebarFolderCell.iconSize
        badge.frame = NSRect(x: SidebarFolderCell.iconLeading, y: (h - side) / 2, width: side, height: side)
        let textHeight = ceil(label.intrinsicContentSize.height)
        let x = SidebarFolderCell.nameLeading - SidebarFolderCell.textFieldInset
        label.frame = NSRect(x: x, y: ((h - textHeight) / 2).rounded(),
                             width: max(0, bounds.width - x - SidebarFolderCell.trailing + SidebarFolderCell.textFieldInset), height: textHeight)
    }

    /// 文字：“中间 3 层”（SB-T36）；悬停和读屏：“折起来的 3 层：客户 › 婚礼 › 2026-10-12 张三 李四”（SB-T37）
    func configure(_ row: SidebarRow) {
        guard case .fold(_, let count) = row.kind else { return }
        label.stringValue = Self.title(count: count)
        let help = Self.help(count: count, names: row.hint ?? "")
        toolTip = help
        label.toolTip = help
        setAccessibilityLabel(help)
    }

    static func title(count: Int) -> String {
        String(localized: "中间 \(count) 层", comment: "边栏折叠行的文字（SB-T36）：很深的路径中间折起来的层数，至少 2")
    }

    static func help(count: Int, names: String) -> String {
        String(localized: "折起来的 \(count) 层：\(names)", comment: "边栏折叠行的悬停提示和读屏（SB-T37）：层数和折掉的几层名字（用“ › ”连起来，名字原样写）。层数至少 2，英文不用分单复数")
    }

    private func applyColors() {
        label.textColor = focused ? .white : NSColor.white.withAlphaComponent(0.5)
        badge.fill = NSColor.white.withAlphaComponent(focused ? 0.28 : hovered ? 0.2 : 0.12)
        badge.dots = focused || hovered ? .white : NSColor.white.withAlphaComponent(0.75)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}

/// 折叠行里的小方块和“⋯”（设计稿 more：24 格里 x = 6、12、18 的三个半径 1.4 的点，画在 12 点里）
final class SidebarFoldBadge: NSView {
    var fill = NSColor.white.withAlphaComponent(0.12) { didSet { needsDisplay = true } }
    var dots = NSColor.white.withAlphaComponent(0.75) { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        let scale: CGFloat = 12 / 24
        let r = 1.4 * scale
        dots.setFill()
        for dx in [-6.0, 0, 6] as [CGFloat] {
            let c = NSPoint(x: bounds.midX + dx * scale, y: bounds.midY)
            NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
        }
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
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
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
/// 格子左边 = 上一行的格子左边，字在 +6（= 上一行图标的左边）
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
                                                  attributes: [.font: Self.font, .foregroundColor: NSColor.controlAccentColor])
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
