import AppKit
import SwiftUI

/// RootView 的标题栏一层（v0.8 第二轮界面准备提交从 RootView.swift 原样挪出，甲包负责）：
/// 文件名、右边一组、中间一组、筛选面板和条件列表、左上角一组、量宽度的隐藏视图
extension RootView {
    /// 窗口宽（size 是看图区那一层的大小；边栏停靠时这一层比窗口窄一个边栏宽）
    func windowWidth(_ size: CGSize) -> CGFloat { size.width + model.sidebarPresentation.inset }

    /// 视图切换控件：打开了文件夹才有（spec V2-04）；窗口不到 900 宽时合成一个按钮（UI-22）
    func switchWidth(_ size: CGSize) -> CGFloat {
        model.hasOpenedFolder ? ViewSwitch.width(single: switchIsSingle(size)) : 0
    }

    func switchIsSingle(_ size: CGSize) -> Bool {
        windowWidth(size) < ViewSwitch.narrowBelow
    }

    /// 空文件夹（没有图片和视频，也没有子文件夹）：中间一组、右边一组都不显示，右边只写“0 项”（UI-35、GF-70）。
    /// 只有子文件夹时中间一组照样不显示，右边是计数、竖线、信息、⋯（GF-67）
    var titleBarEmptyFolder: Bool { model.showsEmptyFolderCard }

    /// 标题里的文件名一行（UI-26）：缩略图栏隐藏（或铺满时叫出的标题栏）、画廊视图、有当前项时才有
    func titleFileLine(_ layout: StageLayout, inline: Bool) -> TitleFileLine? {
        guard !model.isGrid, !model.stripVisible || layout.edgeless, let item = model.stageItem ?? model.current else { return nil }
        let tags = model.currentTags
        return TitleFileLine(name: item.name, inline: inline, tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                             locked: model.currentShowsProtected, lockHelp: model.currentProtectionText,
                             rating: model.currentRating)
    }

    // MARK: - 顶部：标题栏、类型切换

    @ViewBuilder
    func topBar(_ layout: StageLayout) -> some View {
        let size = layout.size
        let window = windowWidth(size)
        let visible = topVisible
        let zoom = titleZoom
        let widths = effectiveBarWidths(size)
        let tier = TopBarTier.choose(width: size.width, widths: widths, hasZoom: zoom != nil)
        let center = tier.centerWidth(widths)
        // 标题的左边（“‹”的左边，FT33）：停靠时 max(视图切换右边 + 12, 边栏宽 + 8)，不停靠时视图切换右边 + 12（UI-24；最窄那一档 + 6）。
        // 文件夹名按钮跟在“‹”后面 2（GO-100）
        let titleLeft = TopBarTier.titleLeft(widths)
        let centerLeft = tier.leftAligned ? TopBarTier.leftEdge(widths) : TopBarTier.centerX(width: size.width, widths: widths) - center / 2
        // 文件夹名按钮最多多宽：标题最多到中间一组左边再留 14，有“‹”时再少 32（GO-101）
        let titleMax = TopBarTier.folderButtonMax(width: size.width, widths: widths, tier: tier, hasEnclosing: model.showsEnclosingButton,
                                                  emptyFolder: titleBarEmptyFolder, onlySubfolders: model.showsOnlySubfolders)
        let _ = ShotHooks.logTopBar(width: size.width, widths: widths, tier: tier)
        ZStack(alignment: .top) {
            // 标题栏底带（VP-01）：这一层停靠时从边栏右边开始，所以底带只铺在看图区上方（UI-20）。
            // 平时看照片、视频时不画，换成氛围上压暗的底，环境光关时纯黑（UI-131、UI-132）
            if !usesStageScrims(layout) {
                Look.titleBarBand
                    .frame(height: Look.titleBarBandHeight)
                    .allowsHitTesting(false)
            }
          if let session = model.edit {
            EditTopBar(session: session, zoom: model.zoomState, narrow: editNarrow(size),
                       titleMax: max(0, size.width - 560),
                       onZoom: { model.zoom($0) }, onCancel: { model.cancelEdit() },
                       onSave: { model.saveEdit() }, onReplace: { model.requestReplace() })
          } else {
            // 标题栏（高 56）：红绿灯、边栏按钮、视图切换在左上角那一层（titleBarLeadingGroup），这里放“‹”、文件夹名按钮和右边一组。
            // “‹”和文件夹名按钮放在同一层：停靠边栏时跟着标题挪到边栏右边，全屏、铺满时跟着顶部栏出现（GO-99）
            HStack(spacing: 0) {
                if model.showsEnclosingButton {
                    EnclosingFolderButton(enabled: model.enclosingButtonEnabled, iconView: model.enclosingButtonShowsIconView) {
                        model.pressEnclosingButton()
                    }
                    .padding(.trailing, EnclosingFolderButton.spacing)
                    .onHover { model.setHovering("enclosing", $0) }
                }
                if let content = model.pathMenuContent {
                    FolderTitleButton(content: content, windowWidth: window,
                                      fileLine: titleFileLine(layout, inline: window < FolderTitleButton.compactBelow),
                                      willOpen: { model.pathMenuWillOpen() },
                                      onChoose: { model.choosePathMenuItem($0) })
                        .frame(maxWidth: max(46, titleMax), alignment: .leading)
                        .onHover { model.setHovering("title", $0) }
                }
                Spacer(minLength: 0)
                rightGroup(layout, tier: tier, zoom: zoom)
                    .onHover { model.setHovering("tools", $0) }
            }
            .padding(.leading, titleLeft)
            .padding(.trailing, TopBarTier.trailing)
            .frame(height: Theme.titleBarHeight)

            if model.hasOpenedFolder && !model.allItems.isEmpty {
                centerGroup(tier: tier, micro: window < TopBarTier.microBelow)
                    // 悬停要写在撑大尺寸的 padding / frame / position 之前：macOS 15 上，写在后面会让撑出来的整片空白都吃掉点击
                    .onHover { model.setHovering("filter", $0) }
                    .frame(height: Theme.titleBarHeight)
                    .position(x: centerLeft + center / 2, y: Theme.titleBarHeight / 2)
                    .frame(width: size.width, height: Theme.titleBarHeight, alignment: .topLeading)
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
            topBarMeasurer(window: window, layout: layout)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // 全屏：从菜单栏下面滑出来
        .offset(y: layout.fullScreen ? (visible ? menuBarHeight : -Theme.titleBarHeight) : 0)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    /// 右边一组（UI-32 至 UI-35）：缩放、计数、竖线、旋转、编辑、信息、⋯，之间隔 4；空文件夹只写“0 项”
    @ViewBuilder
    func rightGroup(_ layout: StageLayout, tier: TopBarTier, zoom: TitleZoom?) -> some View {
        if titleBarEmptyFolder {
            Text(verbatim: model.folderCountText).modifier(CounterText(sorted: false))
        } else {
            HStack(spacing: TopBarTier.rightSpacing) {
                if let zoom, tier.zoom != .menu, !tier.compactTools {
                    // 看视频、打不开时灰的（UI-110、UI-112，画板 552、553）
                    switch zoom {
                    case .active(let state):
                        ZoomControl(state: state, percentOnly: true, note: cameraPreviewZoomNote, titleBar: true) { model.zoom($0) }
                    case .disabled(let percent):
                        DisabledTitleZoom(percent: percent)
                    }
                }
                if model.isGrid {
                    if let content = gridCounter {
                        GridCounterPill(content: content, short: tier.counterShort, sortMark: model.sortMark) { model.resetSortToDefault() }
                    }
                } else if let i = model.currentIndex {
                    CounterPill(index: i, total: model.items.count,
                                tag: (!model.stripVisible || layout.edgeless) && model.showingCameraPreview ? Self.previewTagText : nil,
                                short: tier.counterShort,
                                sortMark: model.sortMark) { model.resetSortToDefault() }
                }
                // 欢迎界面不显示工具组（设计稿“首次启动 · 欢迎”）
                if model.hasOpenedFolder {
                    toolGroup(zoomInMenu: zoom != nil && (tier.zoom == .menu || tier.compactTools), compact: tier.compactTools)
                }
            }
        }
    }

    /// 标题栏左上角一组（SB-195、UI-11、UI-21、UI-22）：红绿灯占位 52（系统画）、边栏按钮（左边 86）、视图切换（左边 132），
    /// 高 56 里竖着居中，开关边栏、自动收起、临时浮出都不动。和顶部栏一起显示、隐藏，全屏时一起往下让；编辑时不显示
    @ViewBuilder
    func titleBarLeadingGroup(_ layout: StageLayout, window full: CGSize) -> some View {
        if model.edit == nil {
            let visible = topVisible
            HStack(spacing: 0) {
                Color.clear.frame(width: 52, height: 12)   // 红绿灯占位
                    .padding(.trailing, TopBarTier.sidebarButtonX - TopBarTier.barLeading - 52)
                SidebarToggleButton(shown: model.sidebarShown, enabled: model.canToggleSidebar,
                                    showsTitle: !model.hasOpenedFolder && full.width > 800) { model.toggleSidebar() }
                    .onHover { model.setHovering("sidebarToggle", $0) }
                if model.hasOpenedFolder {
                    ViewSwitch(mode: model.viewMode, single: switchIsSingle(layout.size), galleryDisabled: model.galleryUnavailable) { model.setViewMode($0) }
                        .padding(.leading, TopBarTier.viewSwitchX - TopBarTier.sidebarButtonX - TopBarTier.sidebarButtonWidth)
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
        let window = windowWidth(size)
        // 最窄那一档文件夹名按钮离视图切换 6（画板 546），其余 12（UI-24）
        widths.titleGap = TopBarTier.titleGap(windowWidth: window)
        // 文件夹名按钮（和窄窗时跟在后面的文件名一行，至少留 90）
        var fileLineShortfall: CGFloat = 0
        if model.pathMenuContent == nil {
            widths.identity = 0
        } else if barFileLineWidth > 0 {
            if window < FolderTitleButton.compactBelow {
                widths.identity = barWidths.identity + 3 + min(barFileLineWidth, 90)
                fileLineShortfall = max(0, barFileLineWidth - 90)
            } else {
                widths.identity = max(barWidths.identity, min(barFileLineWidth + 12, FolderTitleButton.maxWidth))
            }
        }
        // 返回上一级的“‹”算标题的一部分（FT33、GO-101）：选档、中间一组靠左时的左缘都把它算进去
        if widths.identity > 0, model.showsEnclosingButton { widths.identity += TopBarTier.enclosingSlot }
        if model.isGrid {
            // 图标视图：计数和工具组是另一副样子（spec V1-14、V4a-01）
            widths.counter = gridCounter == nil ? 0 : gridCounterWidth
            widths.counterShort = gridCounter == nil ? 0 : gridCounterShortWidth
            widths.tools = gridToolsWidth
            widths.toolsCompact = gridToolsWidth
        } else if model.currentIndex == nil { widths.counter = 0; widths.counterShort = 0 }
        if !model.hasOpenedFolder { widths.tools = 0; widths.toolsCompact = 0 }
        // 窄窗：中间一组靠左时后面还空着的地方让给文件名一行（画板 546 文件名整个写得下）
        widths.identity = TopBarTier.identityWithRoom(width: size.width, widths: widths, hasZoom: titleZoom != nil,
                                                      fileLineShortfall: fileLineShortfall)
        return widths
    }

    /// 文件名一行量到的宽（放在 barWidths 里会和 identity 混在一起，单独存在 TopBarWidths.fileLine 里）
    var barFileLineWidth: CGFloat { titleFileLineShown ? barWidths.fileLine : 0 }

    /// 文件名一行此刻显示着
    var titleFileLineShown: Bool { !model.isGrid && !model.stripVisible && model.current != nil }

    /// 缩放控件只在有可显示的图片时能用（spec E1-07）
    var showsZoomControl: Bool {
        // 临时查看 RAW 时对着 RAW 的画面（v0.7 PR12，设计稿 456）
        !model.isGrid && model.current != nil && model.failure == nil && model.displayedItem == model.stageItem
    }

    /// 标题栏的缩放：照片能用；看视频、打不开时显示成灰的（v0.8 UI-110、UI-112）；图标视图没有
    var titleZoom: TitleZoom? {
        TitleZoom.make(grid: model.isGrid, hasCurrent: model.current != nil, failed: model.failure != nil,
                       video: model.current?.kind == .video, showsActive: showsZoomControl, state: model.zoomState)
    }

    func toolGroup(zoomInMenu: Bool, grid: Bool? = nil, compact: Bool = false) -> ToolGroup {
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
            zoomState: titleZoom?.state ?? (model.failure == nil ? model.zoomState : nil),
            zoomInMenu: zoomInMenu,
            zoomEnabled: titleZoom?.isEnabled ?? true,
            onZoom: { model.zoom($0) },
            updateVersion: updater.dotVisible ? updater.available?.version : nil,
            onUpdate: { updater.showNotes() },
            compact: compact,
            // 左边有计数才画竖线（图标视图没有选中、空列表时也有“N 项”）
            divider: grid ? gridCounter != nil : model.currentIndex != nil
        )
    }

    /// 中间一组：类型分段（或合成的菜单）+ 筛选按钮（spec R5-01，UI-28 至 UI-31）
    func centerGroup(tier: TopBarTier, micro: Bool = false) -> some View {
        HStack(spacing: TopBarTier.groupSpacing) {
            FilterControl(selection: model.filter, counts: model.filteredCounts, compact: tier.segSlim, micro: micro) { model.setFilter($0) }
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

    /// 筛选按钮左缘的 x（从顶部栏这一层的左边量）
    func filterButtonLeft(size: CGSize, tier: TopBarTier, widths: TopBarWidths) -> CGFloat {
        let center = tier.centerWidth(widths)
        let groupLeft = tier.leftAligned ? TopBarTier.leftEdge(widths) : TopBarTier.centerX(width: size.width, widths: widths) - center / 2
        return groupLeft + (tier.segSlim ? widths.segSlim : widths.segFull) + TopBarTier.groupSpacing
    }

    /// 条件列表（FL-74 至 FL-78）：摘要写全了（逐段完整显示、按钮没缩）时不出；面板开着时不出。左缘对齐按钮，不出窗口
    @ViewBuilder
    func conditionList(size: CGSize) -> some View {
        let widths = effectiveBarWidths(size)
        let tier = TopBarTier.choose(width: size.width, widths: widths, hasZoom: titleZoom != nil)
        let summary = model.filterSummary
        if summary.isActive, !(summary.writtenInFull && tier.filter == .full) {
            let left = filterButtonLeft(size: size, tier: tier, widths: widths)
            FilterConditionList(lines: summary.lines, matching: model.filterFacets.resultCount, total: model.filterFacets.baseCount)
                .padding(.top, Self.filterPopoverTop)
                .padding(.leading, max(8, min(left, size.width - 330 - 8)))
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    /// 筛选面板：从按钮下方展开，在按钮下面居中（画板 548）；碰到窗口左右边时往里挪，离边至少 16，不出窗口（spec R5-06、E1-13）
    @ViewBuilder
    /// topOffset：面板整体往下挪了多少（全屏时让开菜单栏）
    func filterPanel(size: CGSize, tier: TopBarTier, widths: TopBarWidths, topOffset: CGFloat = 0) -> some View {
        let computed = TopBarTier.popoverLeft(buttonLeft: filterButtonLeft(size: size, tier: tier, widths: widths),
                                              buttonWidth: tier.filterButtonWidth(widths), panelWidth: FilterPanel.width,
                                              layerWidth: size.width)
        // 打开期间位置不动：按钮上的摘要变长变短会让按钮挪动，面板仍留在打开时的位置（窗口变窄时仍不出界）
        let margin = TopBarTier.popoverMargin
        let left = min(panelAnchor ?? computed, max(margin, size.width - FilterPanel.width - margin))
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
                    // 面板最低到窗口底上面 12（UI-115，画板 548）：中间一块按头部、「排序」一行和底部量到的高让出来，最高 420（FL-31）
                    maxSectionsHeight: 420,
                    maxHeight: size.height - Self.filterPopoverTop - topOffset - Self.filterPanelBottomGap,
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
            .padding(.top, Self.filterPopoverTop)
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

    /// 筛选面板、条件列表离窗口顶（筛选按钮 31 高、在 56 里居中，下面再空 8）
    static let filterPopoverTop: CGFloat = 52
    /// 筛选面板最低到窗口底上面这么多（UI-115）
    static let filterPanelBottomGap: CGFloat = 12

    /// 隐藏的测量视图：量出各控件每种样子的宽度（文字随语言变化），供 TopBarTier 选档
    func topBarMeasurer(window: CGFloat, layout: StageLayout) -> some View {
        let sample = model.zoomState ?? ZoomState(percent: 100, isFit: true, canZoomIn: true, canZoomOut: false)
        let total = max(model.items.count, 1)
        return ZStack {
            FilterControl(selection: model.filter, counts: model.filteredCounts, compact: false) { _ in }
                .fixedSize().measure { barWidths.segFull = $0 }
            FilterControl(selection: model.filter, counts: model.filteredCounts, compact: true, micro: window < TopBarTier.microBelow) { _ in }
                .fixedSize().measure { barWidths.segSlim = $0 }
            if let content = model.pathMenuContent {
                FolderTitleButton(content: content, windowWidth: window, willOpen: { false }, onChoose: { _ in })
                    .fixedSize().measure { barWidths.identity = $0 }
            }
            if let line = titleFileLine(layout, inline: window < FolderTitleButton.compactBelow) {
                line.fixedSize().measure { barWidths.fileLine = $0 }
            }
            FilterButton(summary: model.filterSummary, mode: .full, open: false) {}
                .measure { barWidths.filterFull = $0 }
            FilterButton(summary: model.filterSummary, mode: .count, open: false) {}
                .measure { barWidths.filterCount = $0 }
            FilterButton(summary: model.filterSummary, mode: .icon, open: false) {}
                .measure { barWidths.filterIcon = $0 }
            ZoomControl(state: sample, percentOnly: true, titleBar: true) { _ in }
                .fixedSize().measure { barWidths.zoomFull = $0; barWidths.zoomPercent = $0 }
            CounterPill(index: total - 1, total: total, sortMark: model.sortMark)
                .fixedSize().measure { barWidths.counter = $0 }
            CounterPill(index: total - 1, total: total, short: true, sortMark: model.sortMark)
                .fixedSize().measure { barWidths.counterShort = $0 }
            toolGroup(zoomInMenu: false, grid: false)
                .fixedSize().measure { barWidths.tools = $0 }
            toolGroup(zoomInMenu: false, grid: false, compact: true)
                .fixedSize().measure { barWidths.toolsCompact = $0 }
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

    /// 相机预览图状态下缩放菜单最上面的小字（spec C1-10）
    var cameraPreviewZoomNote: String? {
        guard model.showingCameraPreview, let s = model.displayedPixelSize else { return nil }
        return String(localized: "相机预览图 · \("\(Int(s.width)) × \(Int(s.height))")", comment: "缩放菜单最上面的小字；%@ 是预览图的宽 × 高")
    }
}
