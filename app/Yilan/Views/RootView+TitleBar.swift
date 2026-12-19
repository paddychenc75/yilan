import AppKit
import SwiftUI

/// RootView 的标题栏一层（v0.8 第二轮界面准备提交从 RootView.swift 原样挪出，甲包负责）：
/// 文件名、右边一组、中间一组、筛选面板和条件列表、左上角一组、量宽度的隐藏视图
extension RootView {
    /// 视图切换控件：打开了文件夹才有（spec V2-04）；窗口窄时缩成一个按钮。
    /// 窄不窄按看图区宽（边栏停靠时）或窗口宽（不停靠时）判断，和 0.7 一样（技术方案第四部分第 5 节）
    func switchWidth(_ size: CGSize) -> CGFloat {
        model.hasOpenedFolder ? ViewSwitch.width(single: switchIsSingle(size)) : 0
    }

    /// size 是看图区那一层的大小；看图区比它左右各窄 contentInset
    func switchIsSingle(_ size: CGSize) -> Bool {
        size.width - 2 * model.stageContentInset < ViewSwitch.narrowBelow
    }

    // MARK: - 顶部：标题栏、类型切换

    @ViewBuilder
    func topBar(_ layout: StageLayout) -> some View {
        let size = layout.size
        // 窄不窄按看图区宽（不停靠时就是窗口宽，0.7）
        let compact = size.width - 2 * layout.stageInset < Theme.compactWidth
        let visible = topVisible
        let zoom = showsZoomControl ? model.zoomState : nil
        let widths = effectiveBarWidths(size)
        // 这一层的中线就是看图区的中线（看图区在这一层里左右各缩同样多），中间一组按它居中（SB-198）
        let tier = TopBarTier.choose(width: size.width, widths: widths, hasZoom: zoom != nil)
        let center = tier.centerWidth(widths)
        // 标题左边：停靠时对齐看图区左边，否则跟在左上角一组后面 14（SB-197）
        let titleLeft = TopBarTier.titleLeft(widths)
        // 文件名最多到筛选组左边再留 14，长名字截断，不和中间重叠
        let titleMax = max(0, size.width / 2 - center / 2 - TopBarTier.gap - titleLeft)
        let _ = ShotHooks.logTopBar(width: size.width, widths: widths, tier: tier)
        ZStack(alignment: .top) {
          if let session = model.edit {
            EditTopBar(session: session, zoom: model.zoomState, narrow: editNarrow(size),
                       titleMax: max(0, size.width - 560),
                       onZoom: { model.zoom($0) }, onCancel: { model.cancelEdit() },
                       onSave: { model.saveEdit() }, onReplace: { model.requestReplace() })
          } else {
            // 标题栏（高 56）：红绿灯、边栏按钮、视图切换在左上角那一层（titleBarLeadingGroup），这里只放文件名和右侧控件
            HStack(spacing: 14) {
                if !compact {
                    VStack(alignment: .leading, spacing: 1) {
                        titleText
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                            .legacyLegibilityShadow()
                        Text(subtitle)
                            .font(.system(size: 11))
                            .titleSubtitleStyle()
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: titleMax, alignment: .leading)
                    .allowsHitTesting(false)
                }
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    // 顶部缩放控件（spec E1）：[缩放] [序号] [工具组]
                    if let zoom, tier.zoom != .menu {
                        ZoomControl(state: zoom, percentOnly: tier.zoom == .percent, note: cameraPreviewZoomNote) { model.zoom($0) }
                    }
                    if model.isGrid {
                        if let content = gridCounter {
                            GridCounterPill(content: content, short: tier.counterShort, sortMark: model.sortMark) { model.resetSortToDefault() }
                        }
                    } else if let i = model.currentIndex {
                        CounterPill(index: i, total: model.items.count,
                                    rating: !model.stripVisible || layout.edgeless ? model.currentRating : nil,
                                    tag: (!model.stripVisible || layout.edgeless) && model.showingCameraPreview ? Self.previewTagText : nil,
                                    short: tier.counterShort,
                                    sortMark: model.sortMark) { model.resetSortToDefault() }
                    }
                    // 欢迎界面不显示工具组（设计稿“首次启动 · 欢迎”）
                    if model.hasOpenedFolder {
                        toolGroup(zoomInMenu: zoom != nil && tier.zoom == .menu)
                    }
                }
                .onHover { model.setHovering("tools", $0) }
            }
            .padding(.leading, titleLeft)
            .padding(.trailing, 16)
            .frame(height: Theme.titleBarHeight)

            if model.hasOpenedFolder {
                centerGroup(tier: tier)
                    // 悬停要写在撑大尺寸的 padding / frame / position 之前：macOS 15 上，写在后面会让撑出来的整片空白都吃掉点击
                    .onHover { model.setHovering("filter", $0) }
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity, alignment: tier.leftAligned ? .leading : .center)
                    .padding(.leading, tier.leftAligned ? TopBarTier.leftEdge(widths) : 0)
            }
            // 浏览时转过：工具组下方 4pt 的「保存旋转」胶囊（spec ED-41）
            if model.showsSaveRotation, !model.isGrid, let item = model.current {
                SaveRotationChip(lossless: model.currentSupportsLosslessRotation, protected: model.currentIsProtectedForWrite,
                                 menuOpen: model.rotationMenuOpen,
                                 copyName: EditNaming.baseName(item.url.deletingPathExtension().lastPathComponent, attempt: 1)
                                    + "." + item.url.pathExtension,
                                 onSave: { model.saveRotation() },
                                 onToggleMenu: { model.rotationMenuOpen.toggle() },
                                 onRotateOriginal: { model.saveRotation(toOriginal: true) },
                                 onSaveCopy: { model.saveRotation(toOriginal: false) })
                    .onHover { model.setHovering("rotationChip", $0) }
                    .padding(.top, Theme.titleBarHeight + 4)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
            }
          }
            topBarMeasurer
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // 全屏：从菜单栏下面滑出来
        .offset(y: layout.fullScreen ? (visible ? menuBarHeight : -Theme.titleBarHeight) : 0)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    /// 标题栏左上角一组（SB-195、SB-24，技术方案第四部分第 5 节）：红绿灯占位 52（系统画）、边栏按钮、视图切换，
    /// 左边 20、间距 14、高 56 里竖着居中，按钮左边在 86、视图切换左边在 132，开关边栏、自动收起、临时浮出都不动。
    /// 和顶部栏一起显示、隐藏，全屏时一起往下让；编辑时不显示（编辑的顶部栏自己有左边）
    @ViewBuilder
    func titleBarLeadingGroup(_ layout: StageLayout, window full: CGSize) -> some View {
        if model.edit == nil {
            let visible = topVisible
            HStack(spacing: TopBarTier.gap) {
                Color.clear.frame(width: 52, height: 12)   // 红绿灯占位
                SidebarToggleButton(shown: model.sidebarShown, enabled: model.canToggleSidebar) { model.toggleSidebar() }
                    .onHover { model.setHovering("sidebarToggle", $0) }
                if model.hasOpenedFolder {
                    ViewSwitch(mode: model.viewMode, single: switchIsSingle(layout.size)) { model.setViewMode($0) }
                        .onHover { model.setHovering("viewSwitch", $0) }
                }
            }
            .padding(.leading, TopBarTier.barLeading)
            .frame(height: Theme.titleBarHeight)
            .frame(width: full.width, height: full.height, alignment: .topLeading)
            .offset(y: layout.fullScreen ? (visible ? menuBarHeight : -Theme.titleBarHeight) : 0)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible && updater.sheetRelease == nil)
        }
    }

    /// 测量视图一直在量；没有序号、没有工具组时按 0 算
    func effectiveBarWidths(_ size: CGSize) -> TopBarWidths {
        var widths = barWidths
        widths.viewSwitch = switchWidth(size)
        // 看图区左边、这一层左边（窗口坐标）：停靠时 248 / 232（1280 宽、边栏 232），其余 0
        let presentation = model.sidebarPresentation
        widths.barMinX = presentation.inset
        widths.stageMinX = presentation.docked ? presentation.inset + StageFrame.gap : 0
        if model.isGrid {
            // 图标视图：计数和工具组是另一副样子（spec V1-14、V4a-01）
            widths.counter = gridCounter == nil ? 0 : gridCounterWidth
            widths.counterShort = gridCounter == nil ? 0 : gridCounterShortWidth
            widths.tools = gridToolsWidth
        } else if model.currentIndex == nil { widths.counter = 0; widths.counterShort = 0 }
        if !model.hasOpenedFolder { widths.tools = 0 }
        return widths
    }

    /// 缩放控件只在有可显示的图片时出现（spec E1-07）
    var showsZoomControl: Bool {
        // 临时查看 RAW 时对着 RAW 的画面（v0.7 PR12，设计稿 456）
        !model.isGrid && model.current != nil && model.failure == nil && model.displayedItem == model.stageItem
    }

    func toolGroup(zoomInMenu: Bool, grid: Bool? = nil) -> ToolGroup {
        let grid = grid ?? model.isGrid
        return ToolGroup(
            // 图标视图里信息按钮一直可用（spec TB-05）
            enabled: grid || (model.current != nil && model.failure == nil),
            infoSelected: showsInfoPanel,
            rotateSelected: model.rotation != 0,
            editUnsupported: model.editUnsupported,
            editBlockedByPreview: model.showingCameraPreview,
            editBlockedByRaw: model.editBlockedByRaw,
            showsEdit: !grid,
            showsRotate: !grid,
            onEdit: { model.enterEdit() },
            onRotate: { model.rotate(-1) },
            onInfo: model.toggleInfo,
            moreItems: model.fileMenu(.more),
            onAction: { model.perform($0) },
            zoomState: model.zoomState,
            zoomInMenu: zoomInMenu,
            onZoom: { model.zoom($0) },
            updateVersion: updater.dotVisible ? updater.available?.version : nil,
            onUpdate: { updater.showNotes() }
        )
    }

    /// 中间一组：全部 / 图片 / 视频 + 筛选按钮（spec R5-01）
    func centerGroup(tier: TopBarTier) -> some View {
        HStack(spacing: TopBarTier.groupSpacing) {
            FilterControl(selection: model.filter, counts: model.filteredCounts, compact: tier.segSlim) { model.setFilter($0) }
            FilterButton(summary: model.filterSummary, mode: tier.filter, open: model.filterPanelOpen,
                         action: { model.toggleFilterPanel() }, onClear: { model.clearFilterWithToast() },
                         onHoverBody: { hoveringFilterButton = $0 })
                .disabled(model.allItems.isEmpty)
                .opacity(model.allItems.isEmpty ? 0.35 : 1)
        }
    }

    /// 格式分区第三行的「实况」「RAW + JPEG」（v0.7 PR-98）：没有要出的就不给，分区照 0.6 只有两行
    var pairChips: AnyView? {
        let kinds = model.pairChipKinds
        guard !kinds.isEmpty else { return nil }
        return AnyView(PairFilterChips(kinds: kinds, counts: model.filterFacets.pairCounts,
                                       selected: model.browseFilter.format.pairKinds, onToggle: { model.togglePairKind($0) }))
    }

    /// 筛选面板：从按钮下方 8 展开，左缘对齐按钮；窗口窄时往左挪，不出窗口（spec R5-06、E1-13）。
    /// 筛选按钮左缘的 x
    func filterButtonLeft(size: CGSize, tier: TopBarTier, widths: TopBarWidths) -> CGFloat {
        let center = tier.centerWidth(widths)
        let groupLeft = tier.leftAligned ? TopBarTier.leftEdge(widths) : size.width / 2 - center / 2
        return groupLeft + (tier.segSlim ? widths.segSlim : widths.segFull) + TopBarTier.groupSpacing
    }

    /// 条件列表（FL-74 至 FL-78）：摘要写全了（逐段完整显示、按钮没缩）时不出；面板开着时不出。左缘对齐按钮，不出窗口
    @ViewBuilder
    func conditionList(size: CGSize) -> some View {
        let widths = effectiveBarWidths(size)
        let tier = TopBarTier.choose(width: size.width, widths: widths, hasZoom: showsZoomControl && model.zoomState != nil)
        let summary = model.filterSummary
        if summary.isActive, !(summary.writtenInFull && tier.filter == .full) {
            let left = filterButtonLeft(size: size, tier: tier, widths: widths)
            FilterConditionList(lines: summary.lines, matching: model.filterFacets.resultCount, total: model.filterFacets.baseCount)
                .padding(.top, 10 + 36 + 8)
                .padding(.leading, max(8, min(left, size.width - 330 - 8)))
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    func filterPanel(size: CGSize, tier: TopBarTier, widths: TopBarWidths) -> some View {
        let buttonLeft = filterButtonLeft(size: size, tier: tier, widths: widths)
        let computed = max(8, min(buttonLeft, size.width - FilterPanel.width - 8))
        // 打开期间位置不动：按钮上的摘要变长变短会让按钮挪动，面板仍留在打开时的位置（窗口变窄时仍不出界）
        let left = min(panelAnchor ?? computed, max(8, size.width - FilterPanel.width - 8))
        FilterPanel(filter: model.browseFilter, type: model.filter, facets: model.filterFacets,
                    loadingRatings: !model.ratingsLoaded && model.browseFilter.rating.isActive,
                    onRating: { model.setRatingCriterion($0) },
                    onComparison: { model.setRatingComparison($0) },
                    onToggleFormat: { model.toggleFormat($0) },
                    onToggleTag: { model.toggleTagFilter($0) },
                    onToggleNoColorTag: { model.toggleNoColorTagFilter() },
                    onToggleProtection: { model.toggleProtectionFilter() },
                    onClear: { model.clearFilterWithToast() },
                    canClear: model.canClearFilter,
                    // 面板从顶部 54 开始，离窗口底边至少留 16；头部、「排序」一行和底部大约 140；中间最高 420（FL-31）
                    maxSectionsHeight: max(80, min(420, size.height - 54 - 16 - 140)),
                    table: model.factsTable(),
                    captureProgress: model.captureProgress,
                    onCapture: { model.toggleCaptureValue($0) },
                    onCaptureMonth: { model.toggleCaptureMonth($0) },
                    sort: model.sortOrder,
                    onSort: { ContextMenuPresenter.show(model.sortMenuItems()) { model.perform($0) } },
                    pairChips: pairChips)
            // 面板自己吃掉落在它身上的点击，不让下面“点面板外关闭”收到
            .onTapGesture {}
            .onHover { model.setHovering("filterPanel", $0) }
            .padding(.top, 10 + 36 + 8)
            .padding(.leading, left)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            // 点面板外关闭（spec R5-07）。点击区就是这一整层自己：macOS 15 上，
            // 单独垫在下面的透明点击层会被这一层挡住，收不到点击
            .contentShape(Rectangle())
            .onTapGesture { model.closeFilterPanel() }
            // 面板出现后先等布局稳定；之后按钮因摘要变化而挪动时，面板留在原处
            .task { try? await Task.sleep(for: .milliseconds(400)); panelSettled = true }
            .onChange(of: computed) { old, _ in if panelSettled, panelAnchor == nil { panelAnchor = old } }
            .onDisappear { panelAnchor = nil; panelSettled = false }
            .transition(.opacity.combined(with: .offset(y: -6)))
    }

    /// 隐藏的测量视图：量出各控件每种样子的宽度（文字随语言变化），供 TopBarTier 选档
    var topBarMeasurer: some View {
        let sample = model.zoomState ?? ZoomState(percent: 100, isFit: true, canZoomIn: true, canZoomOut: false)
        let total = max(model.items.count, 1)
        return ZStack {
            FilterControl(selection: model.filter, counts: model.filteredCounts, compact: false) { _ in }
                .fixedSize().measure { barWidths.segFull = $0 }
            FilterControl(selection: model.filter, counts: model.filteredCounts, compact: true) { _ in }
                .fixedSize().measure { barWidths.segSlim = $0 }
            FilterButton(summary: model.filterSummary, mode: .full, open: false) {}
                .measure { barWidths.filterFull = $0 }
            FilterButton(summary: model.filterSummary, mode: .count, open: false) {}
                .measure { barWidths.filterCount = $0 }
            FilterButton(summary: model.filterSummary, mode: .icon, open: false) {}
                .measure { barWidths.filterIcon = $0 }
            ZoomControl(state: sample, percentOnly: false) { _ in }
                .fixedSize().measure { barWidths.zoomFull = $0 }
            ZoomControl(state: sample, percentOnly: true) { _ in }
                .fixedSize().measure { barWidths.zoomPercent = $0 }
            // 序号按最宽的情况量（带“· ★4”），切换缩略图栏时顶部栏不跳
            CounterPill(index: total - 1, total: total, rating: 4, sortMark: model.sortMark)
                .fixedSize().measure { barWidths.counter = $0 }
            CounterPill(index: total - 1, total: total, short: true, sortMark: model.sortMark)
                .fixedSize().measure { barWidths.counterShort = $0 }
            toolGroup(zoomInMenu: false, grid: false)
                .fixedSize().measure { barWidths.tools = $0 }
            toolGroup(zoomInMenu: false, grid: true)
                .fixedSize().measure { gridToolsWidth = $0 }
            if let content = gridCounter {
                GridCounterPill(content: content, sortMark: model.sortMark).fixedSize().measure { gridCounterWidth = $0 }
                GridCounterPill(content: content, short: true, sortMark: model.sortMark).fixedSize().measure { gridCounterShortWidth = $0 }
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 标题：画廊视图是当前文件名；图标视图是文件夹名（spec V1-15）
    var titleText: Text {
        // 文件夹名写显示的名字（SB-221、SB-222：“图片”、盘的根写卷名）
        if model.isGrid, let folder = model.folderURL { return Text(verbatim: FolderDisplayName.name(of: folder)) }
        // 临时查看 RAW 时是 RAW 的名字（PR-229）
        return model.stageItem.map { Text(verbatim: $0.name) } ?? Text("一览")
    }

    var subtitle: String {
        if model.isGrid, model.folderURL != nil { return model.folderCountText }
        guard let folder = model.folderURL else { return model.hasOpenedFolder ? "" : String(localized: "欢迎", comment: "欢迎界面时标题栏的副标题") }
        return FolderDisplayName.name(of: folder)
    }

    /// 相机预览图状态下缩放菜单最上面的小字（spec C1-10）
    var cameraPreviewZoomNote: String? {
        guard model.showingCameraPreview, let s = model.displayedPixelSize else { return nil }
        return String(localized: "相机预览图 · \("\(Int(s.width)) × \(Int(s.height))")", comment: "缩放菜单最上面的小字；%@ 是预览图的宽 × 高")
    }
}
