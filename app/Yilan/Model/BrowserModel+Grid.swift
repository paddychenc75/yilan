import AppKit
import SwiftUI

/// 图标视图：视图切换、选中集合、键盘（spec 第 3–5、9 节，技术方案 3.1）。
/// 图标视图里 currentIndex 的含义：恰好选中一张时指向它，否则为 nil；任何时候都不加载大图
extension BrowserModel {
    var isGrid: Bool { viewMode == .grid }
    var itemURLs: [URL] { items.map(\.url) }
    /// 选中的文件，按列表顺序
    /// 一次界面刷新里会被问很多遍（菜单、信息条、计数、各个按钮能不能用），选中几万张时每问一遍都要把列表过一遍，
    /// 整个窗口会卡上一两秒。所以算一次存起来，列表和选中集合不变就直接用
    var selectedItems: [MediaItem] {
        let all = items, selection = grid.selection      // 照常读一下，界面才知道它依赖这两样
        if let c = selectedItemsCache, c.items == itemsVersion, c.grid == gridVersion { return c.value }
        // 选中集合里只会有列表里的文件（列表一变就收拾过），数量相同就是全选
        let value = selection.isEmpty ? [] : selection.count == all.count ? all : all.filter { selection.contains($0.url) }
        selectedItemsCache = (itemsVersion, gridVersion, value)
        return value
    }
    var selectionCount: Int { isGrid ? grid.selection.count : (current == nil ? 0 : 1) }
    /// 多选：选中 2 张及以上
    var isMultiSelection: Bool { isGrid && grid.selection.count > 1 }

    /// 能不能切换视图：打开了文件夹，没有在编辑，没有确认框和批量操作
    var canSwitchView: Bool {
        hasOpenedFolder && edit == nil && pendingDelete == nil && !batchRunning && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil
    }

    // MARK: - 切换视图

    /// G、切换控件、菜单
    func toggleViewMode() { setViewMode(isGrid ? .gallery : .grid) }

    /// remember：这次是用户主动选的视图，记下来（spec V6-01）。从图标视图打开一张、再回去，都不算
    func setViewMode(_ mode: ViewMode, remember: Bool = true) {
        guard canSwitchView else { return }
        if remember { settings.lastViewMode = mode }
        guard mode != viewMode else { return }
        if filterPanelOpen { closeFilterPanel() }
        switch mode {
        case .grid:
            // 画廊视图全屏时：先退出全屏，再切（spec V1-19）
            // 过渡图要在退出全屏、清掉大图之前拍下（spec V2-03）
            endPeekShowingJPEG()   // 临时看着 RAW：先换回 JPEG 的画面，过渡图按 JPEG 拍（PR-232）
            let transition = makeViewSwitch(to: .grid, target: current?.url)
            // 幻灯片进行中切到图标视图：自动退出（SL-103），过渡图已经按铺满的位置拍下
            stopSlideshow(.auto)
            // 铺满时切到图标视图等于关掉开关（VX-57）；用切视图自己的过渡，不另播退出铺满（VX-88）
            fillWindow = false
            if isFullScreen { toggleFullScreen() }
            let cur = current
            suspendStage()
            cameFromGrid = false
            beginViewSwitch(transition)
            // 过渡图从大图的位置飞走：大图区正在淡出，画面立即藏起，不留两张
            if transition != nil { stageView?.contentHidden = true }
            withAnimation(.easeInOut(duration: 0.25)) { viewMode = .grid }
            noteMouseActivity()   // 图标视图里控件始终显示（spec V1-18）
            // 选中集合变成只有当前这一张，并滚到完整可见（spec SEL-03）
            grid = .single(cur?.url)
            gridKnownURLs = itemURLs
            syncCurrentToGrid()
            if let cur { requestGridScroll(to: cur.url) }
            // 切到图标视图：「相机预览图」说明卡收起（spec PV3-01）
            collapseCameraPreviewHintIfNeeded()
        case .gallery:
            // 显示选中的那一张；多选时显示最后点的那一张，选中收成它（spec SEL-04）
            let target = GridSelection.representative(grid, items: itemURLs)
            let transition = makeViewSwitch(to: .gallery, target: target)
            grid = .single(target)
            cameFromGrid = false
            beginViewSwitch(transition)
            if let transition { gridGeometry?.hideThumbnailNow(transition.url) }
            withAnimation(.easeInOut(duration: 0.25)) { viewMode = .gallery }
            currentIndex = target.flatMap { url in items.firstIndex { $0.url == url } }
            resumeStage()
        }
    }

    /// 图标视图里双击、回车、空格：进画廊视图看这一张（spec V3-01、V3-02）
    func openFromGrid(_ url: URL) {
        guard isGrid, canSwitchView, items.contains(where: { $0.url == url }) else { return }
        grid = .single(url)
        setViewMode(.gallery, remember: false)
        cameFromGrid = true
    }

    /// Esc、空格：回到图标视图，刚才看的那一张处于选中（spec V3-04、V3-05）
    func returnToGrid() {
        guard cameFromGrid, !isGrid else { return }
        setViewMode(.grid, remember: false)
    }

    /// 打开文件或文件夹前决定用哪种视图（spec V6-03、V6-04）。这里不改「上次的视图」的记忆
    func prepareView(forFolder: Bool) {
        let mode: ViewMode = forFolder ? settings.viewModeForFolder : .gallery
        cameFromGrid = false
        viewSwitch = nil
        guard mode != viewMode else { return }
        if mode == .grid {
            if isFullScreen { toggleFullScreen() }
            suspendStage()
        }
        viewMode = mode
    }

    /// 图标视图里打开文件夹之后：选中打开的那一张
    func selectInGridAfterOpen(_ index: Int?) {
        let url = index.flatMap { items.indices.contains($0) ? items[$0].url : nil }
        grid = .single(url)
        gridKnownURLs = itemURLs
        syncCurrentToGrid()
        if let url { requestGridScroll(to: url) }
    }

    func resetGridSelection() {
        grid = .empty
        gridKnownURLs = []
        gridPendingRenames = [:]
        gridLostOnlySelection = false
        cameFromGrid = false
    }

    func requestGridScroll(to url: URL) {
        serial += 1
        gridScrollRequest = GridScrollRequest(url: url, serial: serial)
    }

    // MARK: - 选中集合

    /// 列表变了（筛选、同步、删除）：不在列表里的从选中里去掉（items 的 didSet 调用）
    func gridListChanged(old: [MediaItem]) {
        let had = grid.only
        grid = GridSelection.reconcile(grid, items: itemURLs, oldItems: old.map(\.url), renamed: gridPendingRenames)
        gridPendingRenames = [:]
        gridKnownURLs = itemURLs
        if had != nil, grid.selection.isEmpty { gridLostOnlySelection = true }
    }

    /// 现有的各条路径（筛选、同步、单张删除）调 select() 时，在图标视图里走这里：不加载大图
    func adoptInGrid(_ index: Int?) {
        // 唯一选中的那一张刚被拿掉：调用方给的那一张顶上（单张删除后选中后面一张，spec V4-06）
        if gridLostOnlySelection, grid.selection.isEmpty, let index, items.indices.contains(index) {
            grid = .single(items[index].url)
        }
        gridLostOnlySelection = false
        if index == nil, let current { emptyResultAnchor = current }
        syncCurrentToGrid()
    }

    /// 让 currentIndex 跟上选中集合：恰好一张时指向它，否则 nil
    func syncCurrentToGrid() {
        let index = grid.only.flatMap { url in items.firstIndex { $0.url == url } }
        if currentIndex != index { currentIndex = index }
        // 选中的换了：相机预览图气泡关掉（spec PV2-04）
        if cameraPreviewPopoverURL != current?.url { closeCameraPreviewPopover() }
        // 选择变了：「标签…」面板关掉（TG9-05）
        if tagsPanelTargets != nil, !tagsPanelOpen { closeTagsPanel() }
        refreshInfo()
    }

    /// 图标视图里所有改选中的操作都走这里
    func setGridSelection(_ new: GridSelectionState, scrollToFocus: Bool = false) {
        guard isGrid else { return }
        var new = new
        // 选中换到别处：暂留的文件这时才离开列表（spec V8-03）。它自己还在选中里（比如全选）就继续留着，
        // 眼前看到的每一张都要能被选中、被删除
        // 批量评星暂留的文件同样处理（spec X7-05）：还在新选中集合里的继续留着，其余一起消失
        let stickies = stickyBatch.union(stickyURL.map { [$0] } ?? [])
        if !stickies.isEmpty, new.selection != grid.selection, !stickies.isSubset(of: new.selection) {
            let keep = stickies.intersection(new.selection)
            stickyURL = stickyURL.flatMap { keep.contains($0) ? $0 : nil }
            stickyBatch = keep.subtracting(stickyURL.map { [$0] } ?? [])
            let old = itemURLs
            let fresh = resultList()
            if fresh != items {
                grid = new
                items = fresh          // didSet 里按新列表收拾 grid
                new = GridSelection.reconcile(new, items: itemURLs, oldItems: old)
            }
        }
        gridLostOnlySelection = false
        grid = new
        gridKnownURLs = itemURLs
        syncCurrentToGrid()
        if scrollToFocus, let focus = new.focus { requestGridScroll(to: focus) }
    }

    /// 点了某一张（spec X1-01 至 X1-04）
    func gridClick(_ url: URL, command: Bool, shift: Bool) {
        let urls = itemURLs
        // 不在眼前列表里的文件（集合视图里留着复用的旧格子）不接（macOS 15 复查第 1、2 条）
        guard isGrid, !batchRunning, urls.contains(url) else { return }
        let new: GridSelectionState
        if shift { new = GridSelection.shiftClick(url, state: grid, items: urls, union: command) }
        else if command { new = GridSelection.commandClick(url, state: grid) }
        else { new = GridSelection.click(url) }
        setGridSelection(new)
    }

    /// 框选时视图报上来的选中集合（spec X1-08）
    func gridViewSelectionChanged(_ urls: Set<URL>) {
        guard isGrid, !batchRunning, urls != grid.selection else { return }
        setGridSelection(GridSelection.replace(with: urls, state: grid, items: itemURLs))
    }

    /// ⌘A（spec X1-05）
    func selectAllInGrid() {
        guard isGrid, !batchRunning else { return }
        setGridSelection(GridSelection.selectAll(itemURLs, state: grid))
    }

    /// ⌥⌘A、Esc、点空白处（spec X1-06）
    func deselectAllInGrid() {
        guard isGrid, !batchRunning, !grid.selection.isEmpty else { return }
        setGridSelection(GridSelection.deselectAll(grid))
    }

    // MARK: - 缩略图大小（spec V5）

    var gridSize: GridSize { settings.gridSize }

    func setGridSize(_ size: GridSize) {
        guard size != settings.gridSize else { return }
        settings.gridSize = size
        if let focus = grid.focus { requestGridScroll(to: focus) }
    }

    func stepGridSize(larger: Bool) { setGridSize(larger ? gridSize.larger : gridSize.smaller) }

    // MARK: - 键盘（spec 第 9 节）

    /// 图标视图里的按键：查判定表的 `.grid`（`BrowserModel+Keys.swift`）。
    /// 返回 nil：这个键和大图视图共用同一套处理（I、F、G、⌘F、⌘1–3、⌫、Esc、数字键等）
    func handleGridKey(_ chord: KeyChord, match: Keymap.Match?, isRepeat: Bool) -> Bool? {
        guard let binding = KeyBindings.command(for: chord, in: .grid) else { return handleGridAction(match, isRepeat: isRepeat) }
        if !binding.allowsRepeat, isRepeat { return true }   // 按住不放的重复吞掉、不执行
        let urls = itemURLs
        switch binding.command {
        case .zoomIn: stepGridSize(larger: true)
        case .zoomOut: stepGridSize(larger: false)
        case .selectAll: selectAllInGrid()
        case .deselectAll: deselectAllInGrid()
        case .copy: copySelection()
        case .gridMove(let direction, let extend):
            let new = extend
                ? GridSelection.extend(direction, state: grid, items: urls, columns: gridColumns, firstVisible: gridFirstVisible)
                : GridSelection.move(direction, state: grid, items: urls, columns: gridColumns, firstVisible: gridFirstVisible)
            setGridSelection(new, scrollToFocus: true)
        case .gridEdge(let first):
            if !urls.isEmpty { setGridSelection(GridSelection.moveToEdge(first: first, items: urls), scrollToFocus: true) }
        case .gridPage(let down):
            setGridSelection(GridSelection.movePage(down: down, state: grid, items: urls, columns: gridColumns,
                                                    rows: gridVisibleRows, firstVisible: gridFirstVisible), scrollToFocus: true)
        case .gridOpen:
            // 回车、空格：看大图（spec V3-02）。没有选中时没有反应
            if !grid.selection.isEmpty, let url = GridSelection.representative(grid, items: urls) { openFromGrid(url) }
        default:
            break
        }
        return true
    }

    /// 图标视图里按动作认的键（技术方案第一部分 3.5 第 8 层）：放大 / 缩小调缩略图大小；上一个 / 下一个 / 第一个 / 最后一个
    /// 用户自己加的键等于“前往”菜单的那一项（KC-110）；没有作用的动作吃掉（KC-111）。别的动作返回 nil，交给共用那一层
    private func handleGridAction(_ match: Keymap.Match?, isRepeat: Bool) -> Bool? {
        guard let action = match?.action else { return nil }
        let handled: Bool
        switch action {
        case .zoomIn, .zoomOut, .goPrevious, .goNext, .goFirst, .goLast: handled = true
        default: handled = gridSwallowedActions.contains(action)
        }
        guard handled else { return nil }
        if !action.defaults.repeats, isRepeat { return true }
        switch action {
        case .zoomIn: stepGridSize(larger: true)
        case .zoomOut: stepGridSize(larger: false)
        case .goPrevious: goPrevious()
        case .goNext: goNext()
        case .goFirst: goEdge(first: true)
        case .goLast: goEdge(first: false)
        default: break   // ⌘0、⌘9，旋转、编辑、缩放切换、缩略图栏、视频的几个键（spec K-12、K-14、K-15、K-17）
        }
        return true
    }

    // MARK: - 菜单栏「前往」（spec MB-06）

    func goPrevious() {
        if isGrid { setGridSelection(GridSelection.move(.left, state: grid, items: itemURLs, columns: gridColumns, firstVisible: gridFirstVisible), scrollToFocus: true) } else { previous() }
    }

    func goNext() {
        if isGrid { setGridSelection(GridSelection.move(.right, state: grid, items: itemURLs, columns: gridColumns, firstVisible: gridFirstVisible), scrollToFocus: true) } else { next() }
    }

    func goEdge(first: Bool) {
        if isGrid {
            guard !items.isEmpty else { return }
            setGridSelection(GridSelection.moveToEdge(first: first, items: itemURLs), scrollToFocus: true)
        } else if first { self.first() } else { last() }
    }

    /// ⌘C：拷贝选中的文件；没有选中时没有反应（spec K-10）
    func copySelection() {
        let selected = selectedItems
        guard !selected.isEmpty else { return }
        copyFiles(selected)
    }
}

// MARK: - 信息条、计数、面板上的汇总（spec V1-10 至 V1-15、V10-04、V10-05）

/// 图标视图里一组文件的汇总
struct GridSummary: Equatable, Sendable {
    var count = 0
    var images = 0
    var videos = 0
    var bytes: Int64 = 0

    /// size：一项的大小（合成的一项是两个文件的合计，v0.7 PR-55）
    init(_ items: [MediaItem], size: (MediaItem) -> Int64 = \.fileSize) {
        count = items.count
        for item in items {
            if item.kind == .video { videos += 1 } else { images += 1 }
            bytes += size(item)
        }
    }

    /// 「已选 5 项」
    var selectedText: String { String(localized: "已选 \(count) 项", comment: "多选时的计数；%lld 是数量") }

    /// 「4 张图片 · 1 个视频」；只有一种时只写那一种
    var composition: String {
        var parts: [String] = []
        if images > 0 { parts.append(String(localized: "\(images) 张图片", comment: "多选的构成；%lld 是数量")) }
        if videos > 0 { parts.append(String(localized: "\(videos) 个视频", comment: "多选的构成；%lld 是数量")) }
        return parts.joined(separator: " · ")
    }

    var sizeText: String { Formatting.fileSize(bytes) }
    /// 「合计 86.4 MB」：图标视图底栏右边，多选时（v0.8 第二轮 UI-73、UI-T14）
    var totalText: String { String(localized: "合计 \(sizeText)", comment: "图标视图底栏右边，多选时；%@ 是文件大小（UI-T14）") }
}

extension BrowserModel {
    /// 选中文件的汇总（多选时用）
    var selectionSummary: GridSummary {
        let selected = selectedItems
        if let c = selectionSummaryCache, c.items == itemsVersion, c.grid == gridVersion { return c.value }
        let value = GridSummary(selected, size: entryBytes)
        selectionSummaryCache = (itemsVersion, gridVersion, value)
        return value
    }
    /// 眼前列表的汇总（没有选中时用）
    var listSummary: GridSummary {
        let all = items
        if let c = listSummaryCache, c.items == itemsVersion { return c.value }
        let value = GridSummary(all, size: entryBytes)
        listSummaryCache = (itemsVersion, value)
        return value
    }

    /// 图标视图底栏左边（v0.8 第二轮 UI-73、UI-T13）：「02 海岸 · 22 项」；筛选生效时「02 海岸 · 显示 12 / 共 46 项」
    var gridBarFolderText: String {
        let folder = folderURL.map { FolderDisplayName.name(of: $0) } ?? ""
        return folder.isEmpty ? listCountText : folder + " · " + listCountText
    }

    /// 空文件夹卡片（UI-84）：当前文件夹有没有子文件夹。边栏已经读过这一层就按边栏读到的算（列出了子文件夹算有；
    /// 读过但是空的、没权限、连不上、找不到算没有）；边栏没读过（边栏收起时一般没读过）时，看一眼这个文件夹本身的
    /// 第一层（只在没有图片和视频、要显示这张卡片时看，结果按文件夹和这次扫描记住，不往下读子层）
    var emptyFolderHasSubfolders: Bool {
        guard let folder = folderURL else { return false }
        let tree = sidebar.tree
        if let path = tree.current, let root = tree.currentRoot,
           let known = Self.knownSubfolders(tree.state(NodeID(root: root, path: path))) {
            return known
        }
        return SubfolderProbe.shared.hasSubfolders(folder, version: itemsVersion)
    }

    /// 边栏读到的这一层：有结论时返回有没有子文件夹；还没读过（或正在第一次读）返回 nil
    nonisolated static func knownSubfolders(_ state: Children) -> Bool? {
        switch state {
        case .unread: nil
        case .pathOnly: true
        case .loaded(let list): !list.isEmpty
        case .loading(_, _, let previous): previous.map { !$0.isEmpty }
        case .denied, .unreachable, .missing: false
        }
    }

    /// 「46 个项目」：文件夹里的总数，不随筛选变（spec V1-15）
    var folderCountText: String { String(localized: "\(allItems.count) 项", comment: "图标视图标题下面、信息条上的项目数；%lld 是数量") }

    /// 没有选中时信息条左边文件夹名后面的文字：筛选生效时「显示 12 / 共 46 个项目」（spec V1-12）
    var listCountText: String {
        items.count == allItems.count
            ? folderCountText
            : String(localized: "显示 \(items.count) / 共 \(allItems.count) 项", comment: "筛选生效时信息条上的项目数")
    }

    /// 信息条右边：「5712 × 3808 · 3.9 MB · HEIF」，拆成尺寸和其余两段（窗口窄时尺寸先让位）
    /// 图标视图里当前这张会显示相机预览图：在画廊视图里已经看到过，或者系统读不到它的尺寸（spec C1-16）。
    /// 后一种不用打开大图就知道
    var gridCameraPreviewSize: CGSize? {
        guard viewMode == .grid, let item = current, gridMeta?.url == item.url else { return nil }
        return gridMeta?.cameraPreviewSize
    }

    var gridItemTrailing: (dims: String?, rest: String, live: String?)? {
        guard let item = current else { return nil }
        let meta = gridMeta?.url == item.url ? gridMeta : nil
        var dims: String?
        if let w = meta?.pixelWidth, let h = meta?.pixelHeight, w > 0, h > 0 { dims = "\(w) × \(h)" }
        // 系统读不到尺寸的 RAW：写相机预览图的尺寸（和画廊视图的信息行一致，spec C1-06）
        else if let p = meta?.cameraPreviewSize { dims = "\(Int(p.width)) × \(Int(p.height))" }
        var parts: [String] = []
        if item.kind == .video, let d = ThumbnailStore.shared.cached(item)?.duration { parts.append(Formatting.duration(d)) }
        // 合成的一项：两个文件的合计、「RAW + JPEG」「实况 · HEIF」（PR-54、PR-55）
        parts.append(Formatting.fileSize(entryBytes(item)))
        let pair = currentPairFormat
        if let pair, !pair.live { parts.append(pair.text) } else if pair == nil { parts.append(item.formatName) }
        return (dims, parts.joined(separator: " · "), pair?.live == true ? pair?.text : nil)
    }
}

/// 空文件夹卡片用：看一眼文件夹第一层有没有子文件夹（不算隐藏的、不算 .app 这类包），结果按“文件夹 + 第几次扫描”记住，
/// 画界面时不会反复读盘
@MainActor
final class SubfolderProbe {
    static let shared = SubfolderProbe()
    private var cache: [String: Bool] = [:]

    func hasSubfolders(_ folder: URL, version: Int) -> Bool {
        let key = "\(version)|\(folder.path)"
        if let hit = cache[key] { return hit }
        let value = Self.probe(folder)
        if cache.count > 64 { cache.removeAll() }
        cache[key] = value
        return value
    }

    nonisolated static func probe(_ folder: URL) -> Bool {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                       options: [.skipsHiddenFiles]) else { return false }
        return urls.contains { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return v?.isDirectory == true && v?.isPackage != true
        }
    }
}

