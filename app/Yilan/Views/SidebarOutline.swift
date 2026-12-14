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
        outline.indentationPerLevel = 14
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.autoresizesOutlineColumn = false
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.registerForDraggedTypes([.fileURL])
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
        scroll.hasHorizontalScroller = false     // 不横向滚动，深的层靠省略名字放下（SB-12）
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
            if let id = (item as? SidebarItem)?.nodeID { sidebar.toggleDisclosure(id) }
            return false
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
                // 说明行可以折行（找不到的那一句长）：按此刻的宽量
                let level = CGFloat(outlineView.level(forItem: item))
                let width = max(60, outlineView.bounds.width - level * outlineView.indentationPerLevel - 34)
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

        /// 只接“个人收藏”的空白处或两行之间（出插入线，SB-54）；停在某一行上、别的组里、拖来的是文件或包、已经在收藏里：不接（SB-56、SB-57）
        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                         proposedChildIndex index: Int) -> NSDragOperation {
            guard !sidebar.acceptableFavorites(draggedURLs(info)).isEmpty,
                  let insertion = favoriteInsertion(item: item, childIndex: index) else { return [] }
            outlineView.setDropItem(nil, dropChildIndex: insertion + 1)
            return .link
        }

        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
            guard let insertion = favoriteInsertion(item: item, childIndex: index) else { return false }
            return sidebar.addFavorites(draggedURLs(info), at: insertion) > 0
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

    /// source list 给最上层的行也留了一层缩进；设计稿（.fr8）里三角紧贴行的左边。整体往左挪这么多，层与层之间的缩进照系统
    static let leadingShift: CGFloat = 11

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var r = super.frameOfOutlineCell(atRow: row)
        guard !r.isEmpty else { return r }
        r.origin.x -= Self.leadingShift
        return r
    }

    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var r = super.frameOfCell(atColumn: column, row: row)
        r.origin.x -= Self.leadingShift
        r.size.width += Self.leadingShift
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
        super.reloadData()
    }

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
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isFocused ? .emphasized : .normal }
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
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -6),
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

    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let accessory = NSImageView()
    private var dimmed = false
    private var focused = false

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
        addSubview(icon)
        addSubview(name)
        addSubview(accessory)
        imageView = icon
        textField = name
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            accessory.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 4),
            accessory.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            accessory.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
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
        icon.contentTintColor = focused ? .white : .controlAccentColor
        name.textColor = .white
        accessory.contentTintColor = focused ? .white : NSColor.white.withAlphaComponent(0.44)
        icon.alphaValue = dimmed ? 0.45 : 1
        name.alphaValue = dimmed ? 0.45 : 1
    }
}

/// 说明行（SB-T13 至 SB-T16）：灰色小字；“正在读取…”带转圈；没有权限的“打开系统设置”是强调色链接（SB-97、SB-98）。
/// 不能选、不能右键（SB-161）
final class SidebarNoteCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.note")
    static let font = NSFont.systemFont(ofSize: 11.5)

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
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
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
