import AppKit
import SwiftUI

/// 图标视图：视图切换、选中集合、键盘（spec 第 3–5、9 节，技术方案 3.1）。
/// 图标视图里 currentIndex 的含义：恰好选中一张时指向它，否则为 nil；任何时候都不加载大图
extension BrowserModel {
    var isGrid: Bool { viewMode == .grid }
    var itemURLs: [URL] {
        let media = items // 命中时也要让观察者订阅列表变化。
        if let cachedItemURLs { return cachedItemURLs }
        let urls = media.map(\.url)
        cachedItemURLs = urls
        return urls
    }
    /// 选中的文件，按列表顺序
    /// 一次界面刷新里会被问很多遍（菜单、信息条、计数、各个按钮能不能用），选中几万张时每问一遍都要把列表过一遍，
    /// 整个窗口会卡上一两秒。所以算一次存起来，列表和选中集合不变就直接用
    var selectedItems: [MediaItem] {
        let all = items, selection = grid.selection      // 照常读一下，界面才知道它依赖这两样
        if let menuBarSelection { return menuBarSelection }
        if let c = selectedItemsCache, c.items == itemsVersion, c.grid == gridVersion { return c.value }
        let value = Self.selectedInOrder(all, selection)
        selectedItemsCache = (itemsVersion, gridVersion, value)
        return value
    }

    /// 列表里被选中的，按列表顺序。v0.8 第六部分第 0 步修（技术方案 3.2、第 5 节第一条）：以前“选中数等于列表数就当全选”，
    /// 选中集合里一旦有不在列表里的 URL（文件夹格子），3 个文件夹 + 20 张（共 23）会被算成全选 23 张，⌫ 会把没选的 3 张也扔掉。
    /// 现在先挑出来再比；全选时照样直接用原来的列表
    nonisolated static func selectedInOrder(_ all: [MediaItem], _ selection: Set<URL>) -> [MediaItem] {
        guard !selection.isEmpty else { return [] }
        let picked = all.filter { selection.contains($0.url) }
        return picked.count == all.count ? all : picked
    }
    /// 选中的照片数（v0.8 第六部分技术方案 3.2）：文件夹格子不算。“对几张照片做事”的地方都看它，所以自然跳过文件夹
    var selectionCount: Int { isGrid ? selectedItems.count : (current == nil ? 0 : 1) }
    /// 多选：选中的照片有 2 张及以上（界面上选了几格看 grid.isMultiple）
    var isMultiSelection: Bool { isGrid && selectedItems.count > 1 }

    /// 能不能切换视图：打开了文件夹，没有确认框和批量操作
    var canSwitchView: Bool {
        frameRequest == nil && hasOpenedFolder && pendingDelete == nil && !batchRunning && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil
    }

    // MARK: - 切换视图

    /// G、切换控件、菜单
    func toggleViewMode() { setViewMode(isGrid ? .gallery : .grid) }

    /// 能不能切到这个视图：只有子文件夹时没有画廊可切（GF-66）
    func canSelectViewMode(_ mode: ViewMode) -> Bool { canSwitchView && !(mode == .gallery && galleryUnavailable) }

    /// remember：这次是用户主动选的视图，记下来（spec V6-01）。从图标视图打开一张、再回去，都不算
    func setViewMode(_ mode: ViewMode, remember: Bool = true, returningFromShow: Bool = false) {
        guard canSelectViewMode(mode) else { return }
        if remember { settings.lastViewMode = mode }
        guard mode != viewMode else { return }
        captureScheduler.noteUserActivity()
        gridInfoTarget = nil
        if filterPanelOpen { closeFilterPanel() }
        switch mode {
        case .grid:
            // 画廊视图全屏时：先退出全屏，再切（spec V1-19）
            // 过渡图要在退出全屏、清掉大图之前拍下（spec V2-03）
            endPeekShowingJPEG()   // 临时看着 RAW：先换回 JPEG 的画面，过渡图按 JPEG 拍（PR-232）
            // 幻灯片进行中切到图标视图：自动退出（SL-103），过渡图已经按铺满的位置拍下
            if let origin = slideshowRuntime.origin, let saved = origin.grid {
                gridReturnAnchor = origin.gridAnchor
                if origin.picking { previewSelection = restoredPresentationGrid(saved, picking: true) }
            }
            let transition = makeViewSwitch(to: .grid, target: current?.url, returningFromShow: returningFromShow)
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
            if let saved = previewSelection {
                // 进大图之后筛选、类型可能变过：藏起来的已勾项和重新出现的都在这里收拾，和退出放映同一套
                grid = restoredPresentationGrid(saved, picking: true)
                previewSelection = nil
                pickingMode = true
            } else if pickingMode {
                grid = GridSelectionState(focus: cur?.url)   // 选片时只勾用户勾过的，刚看的这张不算
            } else {
                grid = .single(cur?.url)
            }
            flushDeferredRatingSort()
            gridKnownURLs = gridEntryURLs
            syncCurrentToGrid()
            if let focus = grid.focus ?? cur?.url { requestGridScroll(to: focus) }
            // 切到图标视图：「相机预览图」说明卡收起（spec PV3-01）
            collapseCameraPreviewHintIfNeeded()
        case .gallery:
            endSidebarSearch()
            // 显示选中的那一张；多选时显示最后点的那一张，选中收成它（spec SEL-04）。
            // 只在照片里挑：最后点的是文件夹时取选中照片里排最前的；只选了文件夹时取焦点所在的照片或第一张（GF-34）
            gridReturnAnchor = isPicking ? gridGeometry?.visibleAnchor() : nil
            if pickingMode && previewSelection == nil { previewSelection = grid }
            let target = GridSelection.representative(grid, items: itemURLs)
            let transition = makeViewSwitch(to: .gallery, target: target)
            grid = .single(target)
            cameFromGrid = false
            beginViewSwitch(transition)
            if let transition { gridGeometry?.hideThumbnailNow(transition.url) }
            // 先确定首张，避免刚建好的缩略图栏先定位旧选择、再同步滚到目标。
            currentIndex = target.flatMap { url in items.firstIndex { $0.url == url } }
            withAnimation(.easeInOut(duration: ViewSwitchTransition.duration)) { viewMode = .gallery }
            resumeStage()
        }
    }

    /// 图标视图里双击、回车、空格：进画廊视图看这一张（spec V3-01、V3-02）
    func openFromGrid(_ url: URL) {
        guard isGrid, canSwitchView, items.contains(where: { $0.url == url }) else { return }
        if pickingMode { previewSelection = grid }
        grid = .single(url)
        setViewMode(.gallery, remember: false)
        cameFromGrid = true
    }

    /// Esc、空格：回到图标视图，刚才看的那一张处于选中（spec V3-04、V3-05）
    func returnToGrid() {
        guard cameFromGrid, !isGrid else { return }
        setViewMode(.grid, remember: false)
    }

    /// 打开文件或文件夹前决定用哪种视图（spec V6-03、V6-04）。这里不改「上次的视图」的记忆。
    /// stayInGrid：从图标视图进子文件夹、回上一级，留在图标视图，不看设置（GF-42）
    func prepareView(forFolder: Bool, stayInGrid: Bool = false) {
        let mode: ViewMode = stayInGrid ? .grid : forFolder ? settings.viewModeForFolder : .gallery
        cameFromGrid = false
        viewSwitch = nil
        if mode == .gallery { endSidebarSearch() }
        guard mode != viewMode else { return }
        if mode == .grid {
            if isFullScreen { toggleFullScreen() }
            suspendStage()
            if let saved = previewSelection {
                previewSelection = nil
                grid = restoredPresentationGrid(saved, picking: true)
            }
        } else if pickingMode, previewSelection == nil {
            // 选片时从访达打开了同一个文件夹里的一张：整批勾选先存着，回网格时放回（换了文件夹由 apply 清掉）
            previewSelection = grid
        }
        viewMode = mode
    }

    /// 图标视图里打开文件夹之后：选中打开的那一张
    func selectInGridAfterOpen(_ index: Int?) {
        gridInfoTarget = nil
        let url = index.flatMap { items.indices.contains($0) ? items[$0].url : nil }
        // 选片时重新打开同一个文件夹：只把焦点移过去，勾选不动
        if pickingMode {
            if let url { grid.focus = url }
        } else {
            grid = .single(url)
        }
        gridKnownURLs = gridEntryURLs
        syncCurrentToGrid()
        if let url { requestGridScroll(to: url) }
    }

    func resetGridSelection() {
        moviePicks = MoviePickOrder()
        gridInfoTarget = nil
        gridReturnAnchor = nil
        pickingMode = false
        previewSelection = nil
        hiddenPicks.removeAll()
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

    /// 文件换了地址：没有显示在网格里的那几份勾选（筛选藏起的、进大图或开播前存下的、勾选的先后）跟着换。
    /// 网格里看得见的由 gridPendingRenames 处理
    func carryPicks(_ map: [URL: URL]) {
        guard !map.isEmpty else { return }
        hiddenPicks = Set(hiddenPicks.map { map[$0] ?? $0 })
        previewSelection = previewSelection?.renamed(map)
        moviePicks.rename(map)
        slideshowRuntime.origin?.rename(map)
    }

    /// 列表变了（筛选、同步、删除）：不在列表里的从选中里去掉（items 的 didSet 调用）
    func gridListChanged(old: [MediaItem]) {
        let had = grid.only
        let oldPicked = pickingMode ? Set(grid.selection.map { gridPendingRenames[$0] ?? $0 }) : []
        let previous = gridKnownURLs.isEmpty ? subfolders.map(\.url) + old.map(\.url) : gridKnownURLs
        grid = GridSelection.reconcile(grid, items: gridEntryURLs, oldItems: previous, renamed: gridPendingRenames)
        if pickingMode {
            let all = Set(allItems.map(\.url))
            let visible = Set(itemURLs)
            hiddenPicks.formIntersection(all)
            hiddenPicks.formUnion(oldPicked.intersection(all).subtracting(visible))
            grid.selection.formUnion(hiddenPicks.intersection(visible))
            hiddenPicks.subtract(visible)
        }
        gridPendingRenames = [:]
        gridKnownURLs = gridEntryURLs
        if !pickingMode, had != nil, grid.selection.isEmpty { gridLostOnlySelection = true }
        // 筛选移除、外部替换或重新进入选区时，卡片和后续快捷键立刻回到真实选区。
        if let target = gridInfoTarget,
           !items.contains(target) || (temporaryGridMenuTarget == nil && grid.selection.contains(target.url)) {
            gridInfoTarget = nil
            syncCurrentToGrid()
        }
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

    /// 让 currentIndex 跟上选中集合：选中的照片恰好一张时指向它（选中里的文件夹不算，技术方案 3.2），否则 nil
    func syncCurrentToGrid() {
        let index: Int?
        if let only = grid.only {
            index = isFolderEntry(only) ? nil : items.firstIndex { $0.url == only }
        } else if !subfolders.isEmpty, grid.selection.count <= subfolders.count + 1 {
            let photos = grid.selection.filter { !isFolderEntry($0) }
            index = photos.count == 1 ? items.firstIndex { $0.url == photos.first! } : nil
        } else {
            index = nil
        }
        if currentIndex != index { currentIndex = index }
        // 只选了文件夹格子：信息面板关掉，重新选中照片后不自己打开（GF-29）
        if infoVisible, gridSelectsOnlyFolders, gridInfoTarget == nil { setInfoVisible(false) }
        // 选中的换了：相机预览图气泡关掉（spec PV2-04）
        if cameraPreviewPopoverURL != current?.url { closeCameraPreviewPopover() }
        // 选择变了：「标签…」面板关掉（TG9-05）
        if tagsPanelTargets != nil, !tagsPanelOpen { closeTagsPanel() }
        refreshInfo()
    }

    /// 图标视图里所有改选中的操作都走这里
    func setGridSelection(_ new: GridSelectionState, scrollToFocus: Bool = false) {
        guard isGrid else { return }
        if grid.selection != new.selection {
            let media = subfolderURLs.isEmpty ? new.selection : new.selection.subtracting(subfolderURLs)
            moviePicks.record(media, hidden: hiddenPicks, in: items)
        }
        gridInfoTarget = nil
        var new = new
        // 选中换到别处：暂留的文件这时才离开列表（spec V8-03）。它自己还在选中里（比如全选）就继续留着，
        // 眼前看到的每一张都要能被选中、被删除
        // 批量评星暂留的文件同样处理（spec X7-05）：还在新选中集合里的继续留着，其余一起消失
        let stickies = stickyBatch.union(stickyURL.map { [$0] } ?? [])
        if !stickies.isEmpty, new.selection != grid.selection, !stickies.isSubset(of: new.selection) {
            let keep = stickies.intersection(new.selection)
            stickyURL = stickyURL.flatMap { keep.contains($0) ? $0 : nil }
            stickyBatch = keep.subtracting(stickyURL.map { [$0] } ?? [])
            let old = gridEntryURLs
            let fresh = resultList()
            if fresh != items {
                grid = new
                items = fresh          // didSet 里按新列表收拾 grid
                new = GridSelection.reconcile(new, items: gridEntryURLs, oldItems: old)
            }
        }
        gridLostOnlySelection = false
        grid = new
        gridKnownURLs = gridEntryURLs
        syncCurrentToGrid()
        if scrollToFocus, let focus = new.focus { requestGridScroll(to: focus) }
    }

    /// 点了某一格（spec X1-01 至 X1-04）：文件夹格子和照片格子一样（GF-48），⇧ 点按跨过的两种都选上
    func gridClick(_ url: URL, command: Bool, shift: Bool) {
        let urls = gridEntryURLs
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
        setGridSelection(GridSelection.replace(with: urls, state: grid, items: gridEntryURLs))
    }

    /// 关闭分组沿用旧版只选媒体。分组时整页与各组共用格子范围，隐藏项不参与。
    var visiblePickURLs: [URL] { dateGrouping == .none ? itemURLs : gridEntryURLs }
    var visiblePickCount: Int { items.count + (dateGrouping == .none ? 0 : subfolders.count) }
    var pickedVisibleCount: Int { dateGrouping == .none ? selectionCount : grid.selection.count }

    func pickAllVisibleMedia() {
        guard isGrid, !batchRunning, visiblePickCount > 0 else { return }
        pickingMode = true
        selectAllInGrid()
    }

    /// ⌘A 按当前网格范围选中。未分组沿用 GF-51 的媒体优先焦点与范围。
    func selectAllInGrid() {
        guard isGrid, !batchRunning, visiblePickCount > 0 else { return }
        if dateGrouping != .none {
            setGridSelection(GridSelection.selectAll(gridEntryURLs, state: grid))
            return
        }
        var state = grid
        if let focus = state.focus, isFolderEntry(focus) { state.focus = nil }
        if let anchor = state.anchor, isFolderEntry(anchor) { state.anchor = nil }
        var selected = GridSelection.selectAll(itemURLs, state: state)
        if pickingMode { selected.selection.formUnion(grid.selection.filter(isFolderEntry)) }
        setGridSelection(selected)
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

    /// 复用网格已排好的行，避免按每行固定列数跨过较短的日期组或文件夹行。
    private func groupedGridTarget(_ urls: [URL], rows: Int, paging: Bool = false) -> GridSelectionState? {
        guard dateGrouping != .none, !urls.isEmpty, let dated = gridGeometry?.layout.dated,
              dated.cells.count == urls.count else { return nil }
        let from = grid.focus.flatMap { urls.firstIndex(of: $0) } ?? min(max(gridFirstVisible, 0), urls.count - 1)
        if !paging && navigationGrid.selection.isEmpty { return .single(urls[from]) }
        guard let target = dated.verticalTarget(from: from, rows: rows) else { return nil }
        return .single(urls[target])
    }

    /// 图标视图里的按键：查判定表的 `.grid`（`BrowserModel+Keys.swift`）。
    /// 返回 nil：这个键和大图视图共用同一套处理（I、F、G、⌘F、⌘1–3、⌫、Esc、数字键等）
    func handleGridKey(_ chord: KeyChord, match: Keymap.Match?, isRepeat: Bool) -> Bool? {
        guard let binding = KeyBindings.command(for: chord, in: .grid) else { return handleGridAction(match, isRepeat: isRepeat) }
        if !binding.allowsRepeat, isRepeat { return true }   // 按住不放的重复吞掉、不执行
        let urls = gridEntryURLs
        switch binding.command {
        case .zoomIn: stepGridSize(larger: true)
        case .zoomOut: stepGridSize(larger: false)
        case .selectAll: pickAllVisibleMedia()
        case .deselectAll: cancelVisibleSelection()
        case .copy: actingOnInspectedItem { copySelection() }
        case .gridMove(let direction, let extend):
            if direction == .up || direction == .down,
               let target = groupedGridTarget(urls, rows: direction == .up ? -1 : 1) {
                moveGridRange(to: target, extend: extend)
                break
            }
            let new = extend
                ? GridSelection.extend(direction, state: navigationGrid, items: urls, columns: gridColumns, firstVisible: gridFirstVisible)
                : GridSelection.move(direction, state: navigationGrid, items: urls, columns: gridColumns, firstVisible: gridFirstVisible)
            moveGridFocus(new, extending: extend)
        case .gridEdge(let first):
            if !urls.isEmpty { moveGridRange(to: GridSelection.moveToEdge(first: first, items: urls), extend: chord.mods.contains(.shift)) }
        case .gridPage(let down):
            let rows = max(gridVisibleRows, 1)
            let target = groupedGridTarget(urls, rows: down ? rows : -rows, paging: true)
                ?? GridSelection.movePage(down: down, state: grid, items: urls, columns: gridColumns,
                                          rows: rows, firstVisible: gridFirstVisible)
            moveGridRange(to: target, extend: chord.mods.contains(.shift))
        case .gridOpen:
            gridOpenKey(space: chord.key == .code(KeyCode.space))
        case .enterFolder:
            // ⌘↓ 与回车使用相同的文件夹落点（GF-38 至 GF-40、VA4-02）
            if let folder = focusedFolderToEnter { enterFolder(folder) }
        default:
            break
        }
        return true
    }

    /// 文件夹只响应回车，空状态刚返回时也可重进；照片仍只在选中项里挑（GF-38 至 GF-40、VA4-02、V3-02）。
    func gridOpenKey(space: Bool) {
        if let folder = focusedFolderToEnter {
            if !space { enterFolder(folder) }
            return
        }
        if pickingMode, let focus = grid.focus, !isFolderEntry(focus) {
            openFromGrid(focus)
            return
        }
        guard !grid.selection.isEmpty else { return }
        if let focus = grid.focus, isFolderEntry(focus) { return }
        let photos = selectedItems
        guard !photos.isEmpty else { return }
        if let url = GridSelection.representative(grid, items: photos.map(\.url)) { openFromGrid(url) }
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
        default: break   // ⌘0、⌘9，旋转、缩放切换、缩略图栏、视频的几个键（spec K-12、K-14、K-15、K-17）
        }
        return true
    }

    // MARK: - 菜单栏「前往」（spec MB-06）

    func goPrevious() {
        if isGrid { moveGridFocus(GridSelection.move(.left, state: navigationGrid, items: gridEntryURLs, columns: gridColumns, firstVisible: gridFirstVisible)) } else { previous() }
    }

    func goNext() {
        if isGrid { moveGridFocus(GridSelection.move(.right, state: navigationGrid, items: gridEntryURLs, columns: gridColumns, firstVisible: gridFirstVisible)) } else { next() }
    }

    func goEdge(first: Bool) {
        if isGrid {
            let urls = gridEntryURLs
            guard !urls.isEmpty else { return }
            moveGridFocus(GridSelection.moveToEdge(first: first, items: urls))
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

    /// 图标视图底栏左边（v0.8 第二轮 UI-73、UI-T13）：「02 海岸 · 22 项」；筛选生效时「02 海岸 · 显示 12 / 共 46 项」。
    /// 有子文件夹时（GF-27）：「02 海岸 · 3 个文件夹 · 23 项」（“项”数筛选后剩下的照片），只有子文件夹时「婚礼 · 3 个文件夹」
    var gridBarFolderText: String {
        let folder = folderURL.map { FolderDisplayName.name(of: $0) } ?? ""
        let folders = subfolders.count
        if folders > 0 {
            if allItems.isEmpty {
                return folder.isEmpty ? String(localized: "\(folders) 个文件夹", comment: "GF-T02：只有子文件夹时的计数；%lld 是文件夹数")
                    : String(localized: "\(folder) · \(folders) 个文件夹", comment: "GF-T06：图标视图底栏左边，只有子文件夹；%1$@ 是文件夹名，%2$lld 是子文件夹数")
            }
            return folder.isEmpty ? Self.foldersAndItemsText(folders: folders, items: items.count)
                : String(localized: "\(folder) · \(folders) 个文件夹 · \(items.count) 项", comment: "GF-T05：图标视图底栏左边，有子文件夹也有照片；%1$@ 是文件夹名，%2$lld 是子文件夹数，%3$lld 是照片数")
        }
        return folder.isEmpty ? listCountText : folder + " · " + listCountText
    }

    /// 「3 个文件夹 · 23 项」（GF-T01）
    nonisolated static func foldersAndItemsText(folders: Int, items: Int) -> String {
        String(localized: "\(folders) 个文件夹 · \(items) 项", comment: "GF-T01：标题栏计数，有子文件夹也有照片；第一个 %lld 是文件夹数，第二个是照片数")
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
