import AppKit
import SwiftUI

/// 图标视图的排列（spec V1-01、V1-08）：等大的格子，从左到右、从上到下。位置全由 GridMetrics 算出来，
/// 和键盘移动用的是同一套列数
final class GridLayout: NSCollectionViewLayout {
    var metrics = GridMetrics(size: .default, width: 1280) { didSet { if metrics != oldValue { invalidateLayout() } } }
    var count = 0
    /// 筛选后只剩文件夹：格子下面多一行说明（v0.8 GF-73，技术方案 3.3 的附加视图）
    var noMatchRow = false { didSet { if noMatchRow != oldValue { invalidateLayout() } } }

    var dated: GridDateLayout?

    func frame(at index: Int) -> CGRect {
        if let dated, dated.cells.indices.contains(index) { return dated.cells[index] }
        return metrics.cellFrame(at: index)
    }

    var rows: Int { count == 0 ? 0 : (count - 1) / metrics.columns + 1 }

    /// 说明行的位置：最后一行格子下面，左右和格子对齐
    var noMatchFrame: CGRect {
        let y = count == 0 ? GridMetrics.topInset : frame(at: count - 1).maxY + GridMetrics.rowGap
        return CGRect(x: metrics.sideMargin, y: y, width: max(0, metrics.width - metrics.sideMargin * 2), height: GridNoMatchRowView.height)
    }

    override var collectionViewContentSize: NSSize {
        NSSize(width: metrics.width, height: (dated?.height ?? metrics.contentHeight(count: count)) + (noMatchRow ? GridNoMatchRowView.height : 0))
    }

    /// 和这块区域相交的格子
    func indexes(in rect: CGRect) -> Range<Int> {
        if let dated { return GridDateLayout.visible(dated.cells, in: rect) }
        guard count > 0 else { return 0..<0 }
        let cols = metrics.columns
        let first = max(0, Int(floor((rect.minY - GridMetrics.topInset) / metrics.rowStride)))
        let last = min(rows - 1, Int(floor((rect.maxY - GridMetrics.topInset) / metrics.rowStride)))
        guard first <= last else { return 0..<0 }
        return (first * cols)..<min(count, (last + 1) * cols)
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        var result = indexes(in: rect).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
        if let dated {
            for index in GridDateLayout.visible(dated.headings, in: rect) {
                let path = IndexPath(item: index, section: 0)
                if let header = layoutAttributesForSupplementaryView(ofKind: GridDateHeading.kind, at: path) {
                    result.append(header)
                }
            }
        }
        if noMatchRow, noMatchFrame.intersects(rect),
           let row = layoutAttributesForSupplementaryView(ofKind: GridNoMatchRowView.kind, at: IndexPath(item: 0, section: 0)) {
            result.append(row)
        }
        return result
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: NSCollectionView.SupplementaryElementKind,
                                                       at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        if elementKind == GridDateHeading.kind, let dated, dated.headings.indices.contains(indexPath.item) {
            let a = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: elementKind, with: indexPath)
            a.frame = dated.headings[indexPath.item]
            return a
        }
        guard noMatchRow, elementKind == GridNoMatchRowView.kind else { return nil }
        let a = NSCollectionViewLayoutAttributes(forSupplementaryViewOfKind: elementKind, with: indexPath)
        a.frame = noMatchFrame
        return a
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.item < count else { return nil }
        let a = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        a.frame = frame(at: indexPath.item)
        return a
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { false }
}

/// 网格本体。选中由浏览模型说了算（技术方案 3.2）：这里不用系统自带的选择，只把点按、框选报给模型
final class GridCollectionNSView: NSCollectionView {
    weak var coordinator: GridCollection.Coordinator?
    private let band = CALayer()

    /// 按键全部由窗口层面的监听交给浏览模型（spec 第 9 节），这里不接
    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let coordinator else { return }
        if event.modifierFlags.contains(.control) {
            coordinator.blankContextClick(event)
            return
        }
        coordinator.trackBand(from: event, in: self)
    }

    override func rightMouseDown(with event: NSEvent) { coordinator?.blankContextClick(event) }

    // MARK: 照片拖到文件夹格子上（v0.8 FT31，技术方案 3.7）：只认一览自己拖的照片（.yilanInternalDrag）

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        coordinator?.photoDragUpdated(sender, in: self) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        coordinator?.photoDragUpdated(sender, in: self) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { coordinator?.photoDragEnded() }

    override func draggingEnded(_ sender: NSDraggingInfo) { coordinator?.photoDragEnded() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        coordinator?.performPhotoDrop(sender, in: self) ?? false
    }

    override func wantsPeriodicDraggingUpdates() -> Bool { true }

    func showBand(_ rect: CGRect?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let rect {
            if band.superlayer == nil {
                band.borderWidth = 1
                band.cornerRadius = 2
                band.zPosition = 100
                layer?.addSublayer(band)
            }
            band.borderColor = NSColor(Look.accentRing).cgColor
            band.backgroundColor = Look.marqueeFill.cgColor
            band.frame = rect
        } else {
            band.removeFromSuperlayer()
        }
        CATransaction.commit()
    }
}

/// 图标视图网格的滚动区。v0.8 FT33：在这里接两指往右滑、三指轻扫，回到上一级（spec GO-102 至 GO-104）。
/// 只认手势开头明显往右的那一次（EnclosingGesture.SwipeStart）；上下滚动、往左滑照常交给系统滚动
final class GridScrollView: NSScrollView {
    weak var model: BrowserModel?
    /// 切回网格时，SwiftUI 可能先提交选中项、稍后才把实际视口交给 AppKit。
    /// 只在完成一次有效布局后补定位，不依赖下一轮主队列一定已经排好。
    fileprivate var revealAfterLayout: (() -> Void)?

    override func layout() {
        super.layout()
        guard let revealAfterLayout, window != nil, contentView.bounds.height >= 1,
              let documentView, documentView.frame.height >= 1 else { return }
        self.revealAfterLayout = nil
        revealAfterLayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && revealAfterLayout != nil { needsLayout = true }
    }

    private var swipeStart = EnclosingGesture.SwipeStart()
    /// 正在跟踪一次轻扫：这次手势剩下的滚动事件（含惯性）都吃掉，不滚格子
    private var trackingSwipe = false
    private var trackingSince: TimeInterval = 0

    override func scrollWheel(with event: NSEvent) {
        revealAfterLayout = nil
        if trackingSwipe {
            // 跟踪一直没收尾（例如网格被换掉）：过 3 秒、又开始了新的一次手势时放掉
            if event.phase.contains(.began), event.timestamp - trackingSince > 3 { trackingSwipe = false } else { return }
        }
        // 系统设置“在页面之间轻扫”不是两指时不接（GO-104）；有没有判成轻扫都先看完这一个事件
        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled, event.hasPreciseScrollingDeltas,
              let model, model.acceptsEnclosingGesture else {
            super.scrollWheel(with: event)
            return
        }
        let verdict = swipeStart.feed(began: event.phase.contains(.began), changed: event.phase.contains(.changed),
                                      momentum: !event.momentumPhase.isEmpty,
                                      deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY)
        guard verdict == .swipeBack else {
            super.scrollWheel(with: event)
            return
        }
        trackSwipe(event)
    }

    /// 交给系统跟踪这次轻扫（只许往“后退”的方向：0 到 1），手指抬起、系统判成滑完了才回上一级，一次只回一次
    private func trackSwipe(_ event: NSEvent) {
        trackingSwipe = true
        trackingSince = event.timestamp
        var done = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: 0, max: 1) {
            [weak self] _, phase, isComplete, stop in
            MainActor.assumeIsolated {
                if EnclosingGesture.commits(phase: phase, alreadyDone: done) {
                    done = true
                    self?.model?.goEnclosingByGesture()
                }
                if isComplete {
                    self?.trackingSwipe = false
                    stop.pointee = true
                }
            }
        }
    }

    /// 系统设成“用三指轻扫”（或“两指或三指”）时的三指轻扫（GO-104）
    override func swipe(with event: NSEvent) {
        if EnclosingGesture.isBackSwipe(deltaX: event.deltaX, deltaY: event.deltaY), let model, model.goEnclosingByGesture() { return }
        super.swipe(with: event)
    }
}

/// 图标视图的网格（设计稿 11）：NSCollectionView 包一层
struct GridCollection: NSViewRepresentable {
    @ViewerReduceMotion private var reduced
    @AppStorage("AppleShowScrollBars") private var scrollerPreference: String?
    let model: BrowserModel
    let entries: GridEntries
    /// 筛选后只剩文件夹：格子下面的说明行（GF-73）
    var noMatchRow = false
    var dateGrouping: DateGrouping = .none
    var dateListVersion = 0
    let selection: Set<URL>
    var picking = false
    var focus: URL?
    /// 要显示星标的评分；评星关掉时传空
    let ratings: [URL: Int]
    let size: GridSize
    let viewport: CGSize
    /// 格子离滚动区左右（GridMetrics.sideMargin）：边栏停靠时 8，其余 24（v0.8 SB-203）
    var sideMargin: CGFloat = 24
    let scrollRequest: GridScrollRequest?
    /// 正在拖出去的文件：变淡（spec X8）
    var dimmed: Set<URL> = []
    /// 切换动画里过渡图正飞向这一张：先不画它的缩略图，落位后再露出来（spec V2-03）
    var hiddenThumbnail: URL?
    /// 这次运行里大图显示过相机预览图的文件：角标是黄色「预览」（PV1）
    var previewSeen: Set<URL> = []
    /// 访达标签：右上角的色点（TG1-03）
    var tags: [URL: [FinderTag]] = [:]
    /// 受保护的文件：左上角的小锁（LK1-02）
    var protectedURLs: Set<URL> = []
    /// 合成的一项的角标（v0.7 PR-49）
    var pairBadges: [URL: TypeBadge] = [:]

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = GridScrollView()
        scroll.model = model
        scroll.drawsBackground = false
        YilanScroller.configure(scroll, preference: scrollerPreference)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.scrollerInsets = NSEdgeInsets(top: 60, left: 0, bottom: 64, right: 0)
        let view = GridCollectionNSView()
        view.coordinator = context.coordinator
        view.collectionViewLayout = context.coordinator.layout
        view.backgroundColors = [.clear]
        view.isSelectable = false
        view.register(GridItem.self, forItemWithIdentifier: GridItem.identifier)
        view.register(GridFolderItem.self, forItemWithIdentifier: GridFolderItem.identifier)
        view.register(GridDateHeading.self, forSupplementaryViewOfKind: GridDateHeading.kind, withIdentifier: GridDateHeading.identifier)
        view.register(GridNoMatchRowView.self, forSupplementaryViewOfKind: GridNoMatchRowView.kind, withIdentifier: GridNoMatchRowView.identifier)
        view.registerForDraggedTypes([.yilanInternalDrag])
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        scroll.documentView = view
        context.coordinator.attach(view, scroll: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        YilanScroller.compact(scroll, preference: scrollerPreference)
        context.coordinator.update(self)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) { coordinator.detach() }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        let model: BrowserModel
        let layout = GridLayout()
        private weak var view: GridCollectionNSView?
        private weak var scroll: GridScrollView?
        /// 格子：文件夹在前、照片在后。格子的位置一律经它换算（技术方案 3.3）
        private var entries = GridEntries(folders: [], items: [])
        private var lastGrouping: DateGrouping = .none
        private var lastDateVersion = 0
        private var selection: Set<URL> = []
        private var ratings: [URL: Int] = [:]
        private var dimmed: Set<URL> = []
        private var previewSeen: Set<URL> = []
        private var tags: [URL: [FinderTag]] = [:]
        private var protectedURLs: Set<URL> = []
        private var pairBadges: [URL: TypeBadge] = [:]
        private var hiddenThumbnail: URL?
        private var lastScrollSerial: Int?
        private var lastHeight: CGFloat = 0
        private var boundsObserver: NSObjectProtocol?
        /// 在多选中的一张上按下、没带修饰键：松手时才收成只选它（按住可以拖出去）
        private var reduced = false
        private var pendingClick: URL?

        init(model: BrowserModel) { self.model = model }

        func attach(_ view: GridCollectionNSView, scroll: GridScrollView) {
            self.view = view
            self.scroll = scroll
            model.gridGeometry = self
            scroll.contentView.postsBoundsChangedNotifications = true
            boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView,
                                                                    queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportVisible() }
            }
        }

        func detach() {
            scroll?.revealAfterLayout = nil
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
            boundsObserver = nil
            // 快速来回切换时，新网格可能已经登记上了：只摘掉自己
            if model.gridGeometry === self { model.gridGeometry = nil }
        }

        // MARK: 跟上模型

        func update(_ p: GridCollection) {
            guard let view else { return }
            reduced = p.reduced
            let metrics = GridMetrics(size: p.size, width: max(p.viewport.width, 1), sideMargin: p.sideMargin)
            let metricsChanged = metrics != layout.metrics
            let fresh = p.entries
            let itemsChanged = fresh != entries
            let rowChanged = p.noMatchRow != layout.noMatchRow
            let groupChanged = p.dateGrouping != lastGrouping || (p.dateGrouping != .none && p.dateListVersion != lastDateVersion)
            lastGrouping = p.dateGrouping
            lastDateVersion = p.dateListVersion
            // 拆合引起的重排（PR-17）：重排前记下锚点项和它离可见区顶端的距离
            let anchor = itemsChanged ? keptAnchor() : nil
            entries = fresh
            selection = p.selection
            ratings = p.ratings
            dimmed = p.dimmed
            previewSeen = p.previewSeen
            tags = p.tags
            protectedURLs = p.protectedURLs
            pairBadges = p.pairBadges
            hiddenThumbnail = p.hiddenThumbnail
            if itemsChanged || metricsChanged || rowChanged || groupChanged {
                layout.dated = entries.groups.isEmpty ? nil : GridDateLayout(metrics: metrics, groups: entries.groups)
                layout.count = entries.count
                layout.metrics = metrics
                layout.noMatchRow = p.noMatchRow
                if itemsChanged || rowChanged || groupChanged {
                    view.reloadData()
                } else {
                    layout.invalidateLayout()
                    for case let item as GridItem in view.visibleItems() { item.cell.reloadThumbnailForSize(metrics) }
                    for case let item as GridFolderItem in view.visibleItems() { item.cell.setMetrics(metrics) }
                }
                view.setFrameSize(layout.collectionViewContentSize)
                if let anchor { restore(anchor) }
            }
            // 不重建，只改看得见的格子的状态
            let visible = view.visibleItems()
            for case let item as GridItem in visible {
                guard let file = item.cell.item else { continue }
                item.cell.setSelected(selection.contains(file.url))
                item.cell.setPicking(p.picking, focused: p.focus == file.url)
                item.cell.setRating(ratings[file.url] ?? 0)
                item.cell.setDimmed(dimmed.contains(file.url))
                item.cell.setPreviewSeen(previewSeen.contains(file.url))
                item.cell.setTagColors(FinderTags.dotColors(tags[file.url] ?? []))
                item.cell.setLocked(protectedURLs.contains(file.url))
                item.cell.setPairBadge(pairBadges[file.url])
                item.cell.setThumbnailHidden(hiddenThumbnail == file.url)
            }
            for case let item as GridFolderItem in visible {
                guard let folder = item.cell.folder else { continue }
                item.cell.reducesMotion = reduced
                item.cell.setSelected(selection.contains(folder.url))
                item.cell.setPicking(p.picking, focused: p.focus == folder.url)
                item.cell.setDimmed(dimmed.contains(folder.url))
            }
            model.gridColumns = metrics.columns
            model.gridVisibleRows = metrics.visibleRows(height: p.viewport.height)
            let heightChanged = abs(p.viewport.height - lastHeight) > 0.5
            lastHeight = p.viewport.height
            let returning = model.isGrid ? model.gridReturnAnchor : nil
            if let returning, scroll?.contentView.bounds.height ?? 0 >= 1, entries.index(of: returning.url) != nil {
                scroll?.revealAfterLayout = nil
                model.gridReturnAnchor = nil
                lastScrollSerial = p.scrollRequest?.serial
                view.layoutSubtreeIfNeeded()
                restore(returning)
            } else if let request = p.scrollRequest, request.serial != lastScrollSerial {
                if let returning, entries.index(of: returning.url) == nil { model.gridReturnAnchor = nil }
                lastScrollSerial = request.serial
                view.layoutSubtreeIfNeeded()
                reveal(request.url)
            } else if metricsChanged || heightChanged, let focus = model.grid.focus {
                // 重排后焦点项保持可见（spec V1-08、V5-03）
                view.layoutSubtreeIfNeeded()
                reveal(focus)
            }
            reportVisible()
        }

        /// 模型刚因拆合重排过（gridKeepAnchor 对得上这一版 items）：锚点项是焦点（看得见时），否则第一个看得见的格子。
        /// 在 items 换成新的之前调，frame 按旧的排法算
        private func keptAnchor() -> (url: URL, minY: CGFloat, scrollY: CGFloat)? {
            guard let version = model.gridKeepAnchor else { return nil }
            model.gridKeepAnchor = nil
            guard version == model.itemsVersion else { return nil }
            return visibleAnchor()
        }

        func visibleAnchor() -> (url: URL, minY: CGFloat, scrollY: CGFloat)? {
            guard let scroll, let view else { return nil }
            let clip = scroll.contentView.bounds
            let visible = view.indexPathsForVisibleItems().map(\.item).filter { $0 >= 0 && $0 < entries.count }.sorted()
            let index: Int?
            if let focus = model.grid.focus, let f = entries.index(of: focus), visible.contains(f),
               layout.frame(at: f).intersects(clip) {
                index = f
            } else {
                index = visible.first { layout.frame(at: $0).maxY > clip.minY }
            }
            guard let index, let entry = entries.entry(at: index) else { return nil }
            return (entry.url, layout.frame(at: index).minY, clip.minY)
        }

        private func restore(_ anchor: (url: URL, minY: CGFloat, scrollY: CGFloat)) {
            guard let scroll, let view, let index = entries.index(of: anchor.url) else { return }
            let clip = scroll.contentView
            let y = GridMetrics.anchoredOffset(anchorBefore: anchor.minY, anchorAfter: layout.frame(at: index).minY,
                                               current: anchor.scrollY, viewportHeight: clip.bounds.height,
                                               contentHeight: layout.collectionViewContentSize.height)
            guard abs(y - clip.bounds.minY) > 0.5 else { return }
            view.layoutSubtreeIfNeeded()
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
        }

        /// 滚到这一张完整露在顶部栏和信息条之间
        private func reveal(_ url: URL) {
            guard let scroll else { return }
            scroll.revealAfterLayout = nil
            guard let index = entries.index(of: url) else { return }
            let frame = layout.frame(at: index)
            let clip = scroll.contentView
            if scroll.window == nil || clip.bounds.height < 1 || (view?.frame.height ?? 0) < 1 {
                let request = model.gridScrollRequest
                let focus = model.grid.focus
                scroll.revealAfterLayout = { [weak self] in
                    guard let self, self.model.gridGeometry === self, self.model.isGrid,
                          self.model.gridScrollRequest == request, self.model.grid.focus == focus,
                          self.model.gridReturnAnchor == nil else { return }
                    self.reveal(url)
                }
                scroll.needsLayout = true
                return
            }
            // 高度用 SwiftUI 给的：这时候 AppKit 那边可能还没按新尺寸排过，clip 的高度是旧的
            let height = lastHeight > 0 ? lastHeight : clip.bounds.height
            // 和切换动画预测落点用的是同一个算法（ViewSwitchGeometry.predictedGridRect）
            guard let y = GridMetrics.revealOffset(for: frame, current: clip.bounds.minY, viewportHeight: height,
                                                   contentHeight: layout.collectionViewContentSize.height) else { return }
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
        }

        /// 切到画廊的那一刻：被选中的那一格立即不画缩略图（过渡图从这里飞走，网格自己在淡出，
        /// 不能留一张在原处）。正在移除的视图 SwiftUI 不再更新，只能直接改
        func hideThumbnailNow(_ url: URL) {
            hiddenThumbnail = url
            guard let view else { return }
            for case let item as GridItem in view.visibleItems() where item.cell.item?.url == url {
                item.cell.setThumbnailHidden(true)
                item.cell.layoutSubtreeIfNeeded()
            }
        }

        /// 这一张的缩略图现在在网格视图里的位置（左上为原点，y 向下；网格贴在窗口左上角，也就是窗口里的位置）。
        /// 格子不在屏幕上、或缩略图完全滚出可见区时返回 nil（切换动画用，spec V2-03）
        func thumbnailRect(for url: URL) -> CGRect? {
            guard let view, let scroll, let index = entries.index(of: url),
                  let cell = (view.item(at: IndexPath(item: index, section: 0)) as? GridItem)?.cell, cell.item?.url == url
            else { return nil }
            let clip = scroll.contentView
            guard clip.bounds.height >= 1 else { return nil }
            let frame = layout.frame(at: index)
            let rect = cell.thumbnailFrame.offsetBy(dx: frame.minX - clip.bounds.minX, dy: frame.minY - clip.bounds.minY)
            let visible = CGRect(x: 0, y: 0, width: clip.bounds.width, height: lastHeight > 0 ? lastHeight : clip.bounds.height)
            return rect.intersects(visible) ? rect : nil
        }

        /// 第一张露在顶部栏下面的是第几个（没有焦点时键盘从它开始，spec V4-01）
        private func reportVisible() {
            guard let scroll, !entries.isEmpty else { return }
            let y = scroll.contentView.bounds.minY + 56
            if let dated = layout.dated {
                let visible = GridDateLayout.visible(dated.cells, in: CGRect(x: 0, y: y, width: 1, height: 1))
                model.gridFirstVisible = min(visible.lowerBound, entries.count - 1)
                return
            }
            let row = max(0, Int(ceil((y - GridMetrics.topInset) / layout.metrics.rowStride)))
            model.gridFirstVisible = min(row * layout.metrics.columns, entries.count - 1)
        }

        // MARK: 数据

        func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { entries.count }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            if case .folder(let folder)? = entries.entry(at: indexPath.item) {
                return folderItem(folder, in: collectionView, at: indexPath)
            }
            let made = collectionView.makeItem(withIdentifier: GridItem.identifier, for: indexPath)
            guard let item = made as? GridItem, case .item(let file)? = entries.entry(at: indexPath.item) else { return made }
            let cell = item.cell
            cell.configure(item: file, metrics: layout.metrics, selected: selection.contains(file.url),
                           rating: ratings[file.url] ?? 0, dimmed: dimmed.contains(file.url))
            cell.setPreviewSeen(previewSeen.contains(file.url))
            cell.setTagColors(FinderTags.dotColors(tags[file.url] ?? []))
            cell.setLocked(protectedURLs.contains(file.url))
            cell.setPairBadge(pairBadges[file.url])
            cell.setThumbnailHidden(hiddenThumbnail == file.url)
            cell.setPicking(model.isPicking, focused: model.grid.focus == file.url)
            cell.onMouseDown = { [weak self] file, event in self?.mouseDown(file.url, event) }
            cell.onMouseUp = { [weak self] file, _ in self?.mouseUp(file.url) }
            cell.onContextClick = { [weak self] file, _ in self?.contextClick(file) }
            cell.onDrag = { [weak self, weak cell] file, event in
                guard let self, let cell else { return }
                self.pendingClick = nil
                self.model.beginGridDrag(file, event: event, from: cell)
            }
            return item
        }

        /// 文件夹格子只用已访问目录的直接子文件作封面，不扫描子目录。
        private func folderItem(_ folder: Subfolder, in collectionView: NSCollectionView, at indexPath: IndexPath) -> NSCollectionViewItem {
            let made = collectionView.makeItem(withIdentifier: GridFolderItem.identifier, for: indexPath)
            guard let item = made as? GridFolderItem else { return made }
            let cell = item.cell
            cell.reducesMotion = reduced
            cell.configure(folder: folder, metrics: layout.metrics, selected: selection.contains(folder.url), dimmed: dimmed.contains(folder.url))
            cell.showRecentCover(model.recents.folders, memory: model.folderMemory)
            cell.setDropTarget(dropTarget == folder.url)
            cell.setPicking(model.isPicking, focused: model.grid.focus == folder.url)
            cell.onMouseDown = { [weak self] folder, event in self?.mouseDown(folder.url, event) }
            cell.onMouseUp = { [weak self] folder, _ in self?.mouseUp(folder.url) }
            cell.onContextClick = { [weak self, weak cell] folder, event in
                guard let self, let cell else { return }
                self.folderContextClick(folder, event: event, in: cell)
            }
            cell.onDrag = { [weak self, weak cell] folder, event in
                guard let self, let cell else { return }
                self.pendingClick = nil
                self.model.beginFolderDrag(folder, event: event, from: cell, image: cell.dragImage())
            }
            cell.onOpen = { [weak self] folder in self?.model.enterFolder(folder) }
            return item
        }

        func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                            at indexPath: IndexPath) -> NSView {
            if kind == GridDateHeading.kind {
                let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: GridDateHeading.identifier, for: indexPath)
                if let heading = layout.dated?.heading(at: indexPath.item) {
                    (view as? GridDateHeading)?.configure(model: model, heading: heading, entries: entries)
                }
                return view
            }
            let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: GridNoMatchRowView.identifier, for: indexPath)
            (view as? GridNoMatchRowView)?.onClear = { [weak self] in self?.model.clearFilterWithToast() }
            return view
        }

        /// 滚出屏幕：还没开始的缩略图任务取消（spec V7-02）
        func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                            forRepresentedObjectAt indexPath: IndexPath) {
            (item as? GridItem)?.cell.cancelLoading()
        }

        // MARK: 鼠标

        /// 先等松手，拖动不切换选择、不打开大图。修饰键沿用原生范围和增减语义。
        private func mouseDown(_ url: URL, _ event: NSEvent) {
            pendingClick = nil
            guard event.clickCount == 1 else { return }
            let command = event.modifierFlags.contains(.command)
            let shift = event.modifierFlags.contains(.shift)
            if command || shift {
                if command && !shift && !model.isPicking { model.beginPicking() }
                model.pickingMode = true
                model.gridClick(url, command: command, shift: shift)
            } else {
                pendingClick = url
            }
        }

        private func mouseUp(_ url: URL) {
            defer { pendingClick = nil }
            guard pendingClick == url, model.isGrid, !model.batchRunning else { return }
            if model.isPicking {
                model.pickingMode = true
                model.gridClick(url, command: true, shift: false)
            } else if let folder = model.subfolders.first(where: { $0.url == url }) {
                model.enterFolder(folder)
            } else {
                model.openFromGrid(url)
            }
        }

        /// 文件夹菜单只处理命中目录，选片时不改变正在操作的批次。
        private func folderContextClick(_ folder: Subfolder, event: NSEvent, in cell: NSView) {
            guard model.canShowGridMenu else { return }
            if !model.isPicking { model.prepareFolderContextMenu(folder) }
            ContextMenuPresenter.popUp(Self.folderMenu(model, folder), upward: false)
        }

        /// 文件夹格子的右键菜单：打开（写 ⌘↓）、分隔，后面是 gridFolderMenu 排好的几项
        static func folderMenu(_ model: BrowserModel, _ folder: Subfolder) -> NSMenu {
            var entries: [ContextMenuPresenter.Entry] = [
                ContextMenuPresenter.Entry(title: String(localized: "打开"),
                                           shortcut: MenuShortcut(key: String(UnicodeScalar(NSDownArrowFunctionKey)!), command: true),
                                           enabled: model.canEnterFolder, run: { model.enterFolder(folder) }),
                .separator,
            ]
            entries += model.gridFolderMenu(for: folder).map { entry -> ContextMenuPresenter.Entry in
                switch entry.kind {
                case .separator:
                    return .separator
                case .command(let command):
                    return ContextMenuPresenter.Entry(title: entry.title, shortcut: entry.shortcut, enabled: entry.enabled,
                                                      run: { model.performGridFolderMenu(command, folder: folder) })
                case .favoriteSlots(let item):
                    return ContextMenuPresenter.Entry(title: entry.title, enabled: entry.enabled, submenu: item.submenu ?? [],
                                                      perform: { model.perform($0) })
                }
            }
            return ContextMenuPresenter.makeMenu(entries: entries)
        }

        // MARK: 照片拖到文件夹格子上（FT31，技术方案 3.7）

        /// 现在高亮的那个文件夹格子
        private var dropTarget: URL?

        private func internalPaths(_ info: NSDraggingInfo) -> [String]? {
            guard let items = info.draggingPasteboard.pasteboardItems,
                  items.contains(where: { $0.types.contains(.yilanInternalDrag) }) else { return nil }
            return items.compactMap { $0.string(forType: .yilanInternalDrag) }
        }

        /// 鼠标下面能放的文件夹格子（GF-112、GF-114）
        private func folderUnder(_ info: NSDraggingInfo, in view: GridCollectionNSView) -> Subfolder? {
            let point = view.convert(info.draggingLocation, from: nil)
            for index in layout.indexes(in: CGRect(origin: point, size: CGSize(width: 1, height: 1))) {
                let frame = layout.frame(at: index)
                guard frame.contains(point), case .folder(let folder)? = entries.entry(at: index) else { continue }
                let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
                if let cell = (view.item(at: IndexPath(item: index, section: 0)) as? GridFolderItem)?.cell,
                   !cell.touches(CGRect(origin: local, size: CGSize(width: 1, height: 1))) { return nil }
                return model.gridFolderAcceptsPhotoDrop(folder, dragged: model.grid.selection) ? folder : nil
            }
            return nil
        }

        func setDropTarget(_ url: URL?) {
            guard url != dropTarget, let view else { return }
            dropTarget = url
            for case let item as GridFolderItem in view.visibleItems() {
                item.cell.setDropTarget(item.cell.folder?.url == url && url != nil)
            }
        }

        func photoDragUpdated(_ info: NSDraggingInfo, in view: GridCollectionNSView) -> NSDragOperation {
            guard let paths = internalPaths(info) else { return [] }
            autoscroll(info)
            guard let folder = folderUnder(info, in: view) else {
                setDropTarget(nil)
                return []
            }
            setDropTarget(folder.url)
            let mode = model.gridFolderDropMode(paths, to: folder, modifiers: NSEvent.modifierFlags)
            return DropDecision.dragOperation(mode, offered: info.draggingSourceOperationMask)
        }

        func photoDragEnded() { setDropTarget(nil) }

        func performPhotoDrop(_ info: NSDraggingInfo, in view: GridCollectionNSView) -> Bool {
            defer { setDropTarget(nil) }
            guard let paths = internalPaths(info), let folder = folderUnder(info, in: view) else { return false }
            // 移动还是拷贝以松手那一刻按着的键为准（DR-08）
            model.dropPhotosOnFolderTile(paths, folder: folder, modifiers: NSEvent.modifierFlags)
            return true
        }

        /// 拖着照片停在上下边缘：自动滚动（GF-117，同框选的做法）
        private func autoscroll(_ info: NSDraggingInfo) {
            guard let scroll else { return }
            let clip = scroll.contentView
            let p = clip.convert(info.draggingLocation, from: nil)
            let visible = clip.bounds
            var delta: CGFloat = 0
            if p.y < visible.minY + 60 { delta = -min(28, (visible.minY + 60 - p.y) * 0.5 + 2) }
            if p.y > visible.maxY - 70 { delta = min(28, (p.y - (visible.maxY - 70)) * 0.5 + 2) }
            guard delta != 0 else { return }
            let maxY = max(0, layout.collectionViewContentSize.height - visible.height)
            let y = min(max(visible.minY + delta, 0), maxY)
            guard y != visible.minY else { return }
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
        }

        /// 在某一张上点右键（spec M2-03、X4-01）
        private func contextClick(_ file: MediaItem) {
            guard model.canShowGridMenu,
                  let menu = model.withGridMenuTarget(file, { model.fileMenu(.gridItem) }) else { return }
            let selection = model.grid.selection
            ContextMenuPresenter.show(menu, openWith: { [model] in
                model.withGridMenuTarget(file) { model.openWithItems() } ?? []
            }) { [model] action in
                model.performGridContextAction(action, target: file, selection: selection)
            }
        }

        /// 在空白处点右键（spec M5-01）
        func blankContextClick(_ event: NSEvent) {
            guard model.canShowGridMenu else { return }
            model.showGridBlankMenu()
        }

        /// 在空白处按下：拖动超过 4 点是框选，不拖是取消选中（spec X1-06、X1-08 至 X1-10）
        func trackBand(from down: NSEvent, in view: GridCollectionNSView) {
            guard let window = view.window, let scroll, !model.batchRunning else { return }
            let command = down.modifierFlags.contains(.command), shift = down.modifierFlags.contains(.shift)
            let start = view.convert(down.locationInWindow, from: nil)
            let base = command || shift ? model.grid.selection : []
            var dragging = false
            NSEvent.startPeriodicEvents(afterDelay: 0.05, withPeriod: 0.03)
            defer { NSEvent.stopPeriodicEvents() }
            while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic]) {
                if event.type == .leftMouseUp { break }
                let inWindow = window.mouseLocationOutsideOfEventStream
                if event.type == .periodic {
                    guard dragging else { continue }
                    // 离可见区上下边缘 40 点以内：自动滚动，越近越快
                    let clip = scroll.contentView
                    let p = clip.convert(inWindow, from: nil)
                    let visible = clip.bounds
                    var delta: CGFloat = 0
                    if p.y < visible.minY + 40 { delta = -min(28, (visible.minY + 40 - p.y) * 0.5 + 2) }
                    if p.y > visible.maxY - 40 { delta = min(28, (p.y - (visible.maxY - 40)) * 0.5 + 2) }
                    guard delta != 0 else { continue }
                    let maxY = max(0, layout.collectionViewContentSize.height - visible.height)
                    let y = min(max(visible.minY + delta, 0), maxY)
                    guard y != visible.minY else { continue }
                    clip.scroll(to: NSPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(clip)
                }
                let now = view.convert(inWindow, from: nil)
                if !dragging {
                    guard hypot(now.x - start.x, now.y - start.y) > 4 else { continue }
                    dragging = true
                }
                let rect = CGRect(x: min(start.x, now.x), y: min(start.y, now.y), width: abs(now.x - start.x), height: abs(now.y - start.y))
                view.showBand(rect)
                let hit = urls(touching: rect, in: view)
                // ⌘：框内的在原有选择上切换；⇧：加入；都没按：只选框内的
                let new = command ? base.symmetricDifference(hit) : base.union(hit)
                if !new.isEmpty { model.pickingMode = true }
                model.gridViewSelectionChanged(new)
                view.displayIfNeeded()
            }
            view.showBand(nil)
            if !dragging, !command, !shift { model.deselectAllInGrid() }
        }

        /// 框碰到缩略图或文件名的文件
        private func urls(touching rect: CGRect, in view: GridCollectionNSView) -> Set<URL> {
            var result: Set<URL> = []
            for index in layout.indexes(in: rect) where index < entries.count {
                let frame = layout.frame(at: index)
                guard frame.intersects(rect), let url = entries.entry(at: index)?.url else { continue }
                let local = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
                let made = view.item(at: IndexPath(item: index, section: 0))
                if let cell = (made as? GridItem)?.cell {
                    if cell.touches(local) { result.insert(url) }
                } else if let cell = (made as? GridFolderItem)?.cell {
                    if cell.touches(local) { result.insert(url) }
                } else if frame.insetBy(dx: GridMetrics.boxInset, dy: GridMetrics.boxInset).intersects(rect) {
                    result.insert(url)
                }
            }
            return result
        }
    }
}
