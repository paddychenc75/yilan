import AppKit
import SwiftUI

private struct GridTitleBackdrop: View {
    var display = ViewerContrast()

    var body: some View {
        let stops = Look.gridTopScrim(solid: display.solid)
        LinearGradient(stops: AmbientScrims.gradientStops(stops, fromTop: true), startPoint: .top, endPoint: .bottom)
            .frame(height: stops.last?.offset)
            .allowsHitTesting(false)
    }
}

extension RootView {
    /// 窗口宽（size 是看图区那一层的大小；边栏停靠时这一层比窗口窄一个边栏宽）
    func windowWidth(_ size: CGSize) -> CGFloat { size.width + model.sidebarPresentation.inset }

    /// 标题里的文件名一行（UI-26）：缩略图栏隐藏（或铺满时叫出的标题栏）、画廊视图、有当前项时才有
    func titleFileLine(_ layout: StageLayout, inline: Bool) -> TitleFileLine? {
        guard !model.isGrid, !model.stripVisible || layout.edgeless, let item = model.stageItem ?? model.current else { return nil }
        let tags = model.currentTags
        return TitleFileLine(name: item.name, inline: inline, tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                             locked: model.currentShowsProtected, lockHelp: model.currentProtectionText,
                             rating: model.currentRating)
    }

    /// 文件名、计数和缩放随当前照片变化，不挤压顶栏。收起底片时仍保留文件名。
    func toolbarLayout(_ size: CGSize, folder: ToolbarFolder? = nil, summary: ToolbarFilterSummary? = nil) -> ViewingToolbarLayout {
        var labels = ViewingToolbarLayout.Labels.localized
        // 分组后按钮写怎么分的，按它的字宽排
        if model.dateGrouping != .none {
            labels.sort = ViewingToolbarLayout.Labels.width(model.dateGrouping.buttonTitle)
            labels.arrange = labels.sort
        }
        let name = folder?.name ?? ToolbarFolder(model)?.name ?? ""
        let font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        let measured = ceil((name as NSString).size(withAttributes: [.font: font]).width)
        let summary = summary ?? ToolbarFilterSummary(model)
        return ViewingToolbarLayout(width: size.width, inset: model.sidebarPresentation.inset,
                                    grid: model.isGrid, media: !model.allItems.isEmpty,
                                    clear: model.canClearFilter || summary.criteria != nil,
                                    name: measured, labels: labels, summaryWidth: summary.width,
                                    foldersOnly: model.showsOnlySubfolders)
    }

    static func selectionButton(selecting: Bool, width: CGFloat, enabled: Bool, action: @escaping () -> Void) -> some View {
        let title = selecting ? String(localized: "取消") : ViewingToolbarLayout.Labels.selectAction
        return ViewingButton(title: title, width: width - 2 * ViewingToolbarLayout.groupInset, glassWidth: width,
                             enabled: enabled, action: action)
            .modifier(ViewingGlass())
    }

    @ViewBuilder
    func topBar(_ layout: StageLayout) -> some View {
        let size = layout.size
        let visible = model.showsTopBar
        ZStack(alignment: .top) {
            // 网格下面是接框选的集合视图。空白处先交给窗口，按钮仍在拖动层上面。
            if !layout.fullScreen {
                WindowDragStrip()
                    .frame(width: size.width, height: Theme.titleBarHeight)
                    .accessibilityHidden(true)
            }
            if model.isGrid {
                GridTitleBackdrop()
            } else if !usesStageScrims(layout) {
                Look.titleBarBand
                    .frame(height: Look.titleBarBandHeight)
                    .allowsHitTesting(false)
            }
            // 放映只显示底栏。普通浏览自动隐藏时仍保留顶栏，延续原有的淡入淡出和边缘唤出。
            if model.slideshow == nil, let folder = ToolbarFolder(model) {
                let summary = ToolbarFilterSummary(model)
                let plan = toolbarLayout(size, folder: folder, summary: summary)
                HStack(spacing: 0) {
                    HStack(spacing: plan.gap) {
                        ViewingNavigation(model: model, folder: folder, layout: plan,
                                          fileLine: titleFileLine(layout, inline: false))
                        if plan.browseWidth > 0 {
                            ViewingBrowseTools(model: model, layout: plan, filtering: summary, hoveringFilter: $hoveringFilterButton)
                        }
                    }
                    Spacer(minLength: plan.gap)
                    HStack(spacing: plan.gap) {
                        if model.showsEmptyFolderCard {
                            Text(verbatim: model.folderCountText).modifier(CounterText(sorted: false))
                        } else {
                            if plan.actionWidth > 0 {
                                ViewingActions(model: model, layout: plan, selecting: model.isGrid && toolbarSelecting,
                                               canPlay: canShowToolbarSlideshow,
                                               onFrame: addFrameToCurrent, onPlay: startToolbarSlideshow)
                            }
                            toolGroup(zoom: titleZoom, compact: true)
                                .frame(width: ViewingToolbarLayout.utility, height: ViewingToolbarLayout.height)
                                .modifier(ViewingGlass())
                            if model.isGrid {
                                Self.selectionButton(selecting: toolbarSelecting, width: plan.selectionWidth,
                                                     enabled: !model.batchRunning, action: toggleToolbarSelection)
                            }
                        }
                    }
                }
                .toolbarGlassContainer()
                .padding(.leading, plan.leading)
                .padding(.trailing, plan.trailing)
                .frame(height: Theme.titleBarHeight)
                .onHover { model.setHovering("tools", $0) }
                .onDisappear { model.setHovering("tools", false) }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .offset(y: layout.fullScreen ? (visible ? menuBarHeight : -Theme.titleBarHeight) : 0)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
    }

    /// 系统三键与侧栏开关固定在窗口坐标，切换视图由左箭头与目录菜单承接。
    func titleBarLeadingGroup(_ layout: StageLayout, window full: CGSize) -> some View {
        let visible = model.showsTopBar
        return SidebarToggleButton(shown: model.sidebarShown, enabled: model.canToggleSidebar) { model.toggleSidebar() }
            .onHover { model.setHovering("sidebarToggle", $0) }
            .padding(.leading, TopBarTier.sidebarButtonX)
            .frame(height: Theme.titleBarHeight)
            .frame(width: full.width, height: full.height, alignment: .topLeading)
            .offset(y: layout.fullScreen ? (visible ? menuBarHeight : -Theme.titleBarHeight) : 0)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible && updater.sheetRelease == nil)
            .accessibilityHidden(!visible)
    }

    /// 缩放控件只在有可显示的图片时能用（spec E1-07）
    var showsZoomControl: Bool {
        // 临时查看 RAW 时对着 RAW 的画面（v0.7 PR12，设计稿 456）
        !model.isGrid && model.current != nil && model.failure == nil && model.displayedItem == model.stageItem
    }

    /// 标题栏的缩放：照片能用；看视频、打不开时显示成灰的（v0.8 UI-110、UI-112）；图标视图没有
    var titleZoom: TitleZoom? {
        guard !model.isGrid, let current = model.current else { return nil }
        return TitleZoom.make(grid: false, hasCurrent: true, failed: model.failure != nil,
                              video: current.kind == .video, showsActive: showsZoomControl, state: model.zoomState)
    }

    func toolGroup(zoom: TitleZoom?, grid: Bool? = nil, compact: Bool = false) -> ToolGroup {
        let grid = grid ?? model.isGrid
        return ToolGroup(
            // 看视频、打不开时旋转灰（UI-110、UI-112）
            rotateEnabled: !grid && model.current?.kind != .video && model.current != nil && model.failure == nil,
            // 图标视图里信息按钮一直可用（spec TB-05），只选了文件夹格子时灰（GF-29、GF-32）；
            // 打不开时灰（UI-110），面板已经开着时还能点它关掉
            infoEnabled: grid ? (!model.gridSelectsOnlyFolders || model.infoVisible)
                              : (model.current != nil && (model.failure == nil || model.infoVisible)),
            infoSelected: showsInfoPanel,
            rotateSelected: model.rotation != 0,
            showsRotate: !grid,
            onRotate: { model.rotate(-1) },
            onInfo: model.toggleInfo,
            moreItems: model.fileMenu(.more),
            onAction: { model.perform($0) },
            zoomState: zoom?.state ?? (model.failure == nil ? model.zoomState : nil),
            zoomInMenu: zoom != nil,
            zoomEnabled: zoom?.isEnabled ?? true,
            onZoom: { model.zoom($0) },
            updateVersion: updater.dotVisible ? updater.available?.version : nil,
            onUpdate: { updater.showNotes() },
            compact: compact,
            onShortcuts: { model.perform(.cheatSheet) },
            viewingModel: model
        )
    }

    /// 有照片或视频才有筛选按钮；只有子文件夹、空文件夹、欢迎页没有（GF-67、UI-35）
    var showsFilterButton: Bool { model.hasOpenedFolder && !model.allItems.isEmpty }

    /// 格式分区第三行的「实况」「RAW + JPEG」（v0.7 PR-98）：没有要出的就不给，分区照 0.6 只有两行
    func pairChips(filter: BrowseFilter, facets: FilterFacets) -> AnyView? {
        let kinds = model.pairChipKinds
        guard !kinds.isEmpty else { return nil }
        return AnyView(PairFilterChips(kinds: kinds, counts: facets.pairCounts,
                                       selected: filter.format.pairKinds, onToggle: { model.togglePairKind($0) }))
    }

    /// 条件列表（FL-74 至 FL-78）：鼠标停在有条件的筛选按钮上时出现，面板开着时不出。右边对齐按钮，不出窗口
    @ViewBuilder
    func conditionList(size: CGSize) -> some View {
        let summary = ToolbarFilterSummary(model)
        if summary.details.isActive {
            let right = min(toolbarLayout(size, summary: summary).filterRight, size.width - TopBarTier.popoverMargin)
            let available = right - TopBarTier.popoverMargin
            FilterConditionList(lines: summary.details.lines, matching: summary.matching, total: summary.total)
                .visualEffect { content, geometry in
                    content.offset(x: max(0, geometry.size.width - available))
                }
                .padding(.top, Self.filterPopoverTop)
                .padding(.trailing, size.width - right)
                .frame(width: size.width, height: size.height, alignment: .topTrailing)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    /// 筛选面板：从按钮下方展开，右边对齐按钮右边（v0.8.1 FB8，画板 602）；碰到窗口左右边时往里挪，不出窗口（spec R5-06、E1-13）。
    /// 按钮右边的工具宽度不变，所以按钮上的字变长变短时面板不动
    @ViewBuilder
    /// topOffset：面板整体往下挪了多少（全屏时让开菜单栏）
    func filterPanel(size: CGSize, topOffset: CGFloat = 0) -> some View {
        let toolbar = toolbarLayout(size)
        let left = TopBarTier.popoverLeft(buttonRight: toolbar.filterRight,
                                          panelWidth: FilterPanel.width, layerWidth: size.width)
        let filter = model.browseFilter
        let facets = model.filterFacets
        FilterPanel(filter: filter, type: model.filter, facets: facets,
                    loadingRatings: !model.ratingsLoaded && filter.rating.isActive,
                    typeCounts: facets.typeCounts,
                    onType: { model.setFilter($0) },
                    onRating: { model.setRatingCriterion($0) },
                    onComparison: { model.setRatingComparison($0) },
                    onToggleFormat: { model.toggleFormat($0) },
                    onToggleTag: { model.toggleTagFilter($0) },
                    onToggleNoColorTag: { model.toggleNoColorTagFilter() },
                    onToggleProtection: { model.toggleProtectionFilter() },
                    onClear: { model.clearFilterWithToast() },
                    onClose: { model.closeFilterPanel() },
                    tip: YilanPopover.tip(button: toolbar.filterRight - toolbar.filterWidth / 2, panelLeft: left),
                    canClear: model.canClearFilter,
                    // 面板最低到窗口底上面 12（UI-115，画板 548）：中间一块按头部、「排序」一行和底部量到的高让出来，最高 420（FL-31）
                    maxSectionsHeight: 420,
                    maxHeight: size.height - Self.filterPopoverTop - topOffset - Self.filterPanelBottomGap,
                    table: model.factsTable(),
                    captureProgress: model.captureProgress,
                    onCapture: { model.toggleCaptureValue($0) },
                    onCaptureMonth: { model.toggleCaptureMonth($0) },
                    pairChips: pairChips(filter: filter, facets: facets))
            // 面板自己吃掉落在它身上的点击，不让下面“点面板外关闭”收到
            .onTapGesture {}
            .onHover { model.setHovering("filterPanel", $0) }
            .onDisappear { model.setHovering("filterPanel", false) }
            .padding(.top, Self.filterPopoverTop)
            .padding(.leading, left)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            // 点面板外关闭（spec R5-07）。点击区就是这一整层自己：macOS 15 上，
            // 单独垫在下面的透明点击层会被这一层挡住，收不到点击
            .contentShape(Rectangle())
            .onTapGesture { model.closeFilterPanel() }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
    }

    /// 筛选面板、条件列表离窗口顶（筛选按钮 31 高、在 56 里居中，下面再空 8）
    static let filterPopoverTop: CGFloat = 56
    /// 筛选面板最低到窗口底上面这么多（UI-115）
    static let filterPanelBottomGap: CGFloat = 12

    /// 相机预览图状态下缩放菜单最上面的小字（spec C1-10）
    var cameraPreviewZoomNote: String? {
        guard model.showingCameraPreview, let s = model.displayedPixelSize else { return nil }
        return String(localized: "相机预览图 · \("\(Int(s.width)) × \(Int(s.height))")", comment: "缩放菜单最上面的小字；%@ 是预览图的宽 × 高")
    }
}
