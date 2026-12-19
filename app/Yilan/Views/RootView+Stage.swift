import AppKit
import SwiftUI

/// RootView 的大图区（v0.8 第二轮界面准备提交从 RootView.swift 原样挪出，乙包负责）：
/// 大图、实况标记、箭头、缩略图栏、浮动控制条、闪现、提示条和信息面板的位置；以及 StageLayout、StageZones、AmbientBackground
extension RootView {
    // MARK: - 大图

    func stage(_ layout: StageLayout) -> some View {
        // 信息面板浮在图片上：图片区和面板开关无关，开关面板时图片不移动、不缩放
        if model.edit != nil {
            return ImageStage(content: stageContent, insets: editInsets(layout.size), zoomCommand: model.zoomCommand,
                              rotation: model.edit?.turns ?? 0, videoLayer: nil,
                              onNavigate: { _ in }, onZoomChanged: { model.zoomState = $0 },
                              onNeedsFullResolution: { model.requestFullResolution() },
                              onDisplayChanged: { model.displayDidChange(maxPixel: $0) },
                              crop: editCropConfig, straighten: model.edit?.angle ?? 0,
                              onCropChanged: { rect in model.edit?.crop = rect },
                              onMake: { model.stageView = $0 })
        }
        return ImageStage(
            content: stageContent,
            insets: galleryInsets(layout),
            zoomCommand: model.zoomCommand,
            rotation: model.edit?.turns ?? model.stageRotation,
            videoLayer: showsVideoLayer ? model.video.layer : nil,
            // 换图保持放大（D，ZM）；临时查看 RAW 的 JPEG ↔ RAW 按切换那一下的比例和位置（C17，PR-233）
            carry: model.slideshow != nil ? nil : model.peekToggled ? model.peekCarry : model.zoomCarry,
            onNavigate: { model.step($0) },
            onWheel: { model.routeWheel($0) },
            onZoomChanged: { model.zoomState = $0 },
            onNeedsFullResolution: { model.requestFullResolution() },
            onDisplayChanged: { model.displayDidChange(maxPixel: $0) },
            crop: editCropConfig, straighten: model.edit?.angle ?? 0,
            onCropChanged: { rect in model.edit?.crop = rect },
            contentHidden: hidesStageForSwitch(layout),
            flat: layout.edgeless,
            upscalesToEdge: model.displayedItem.map { BrowserModel.upscalesToEdge(mode: layout.mode, kind: $0.kind) } ?? false,
            fadeDuration: model.slideshowFade(for: model.displayedItem?.url),   // 幻灯片自动换张 0.3 秒（SL-24）
            allowsZoom: model.slideshow == nil,                                 // 幻灯片里不缩放（SL-28）
            swapsInstantly: model.peekToggled,   // JPEG ↔ RAW 原地替换，不淡入淡出（PR-228）
            blocked: model.cheatSheetOpen,                                      // 速查表开着时滚轮不换图（KH-16）
            // 适应窗口时把这一张拖到边栏的文件夹、访达（DR-01、DR-02，尽量做）；幻灯片里不拖
            onDragOut: BuildFeature.dragToSidebar.isBuilt && model.slideshow == nil
                ? { event, view in model.beginStageDrag(event: event, from: view) } : nil,
            onMake: { model.stageView = $0; model.attachLiveStage($0) }
        )
    }

    /// 大图左上角的「实况」标记（v0.7 PR-60 至 PR-71）：在大图之上、顶部栏之下。
    /// 位置跟着照片的显示区域（LivePhotoPlacement 自己观察，拖动、缩放时只重画这一层）；
    /// 铺满、全屏时和视频控制条同一个显隐（PR-69）
    @ViewBuilder
    func liveBadgeLayer(_ layout: StageLayout) -> some View {
        if model.showsLiveBadge, let video = model.liveVideo {
            let insets = galleryInsets(layout)
            let follows = layout.mode != .normal
            LivePhotoPlacement(player: model.livePlayer,
                               visible: CGRect(x: insets.left, y: insets.top, width: layout.size.width - insets.left - insets.right,
                                               height: layout.size.height - insets.top - insets.bottom)) {
                LivePhotoStageBadge(player: model.livePlayer, video: video.url) { model.toggleLivePhoto() }
                    .onHover { model.setFloatingBarHold(.hover, $0) }
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
            .opacity(!follows || model.floatingBarVisible ? 1 : 0)
            .allowsHitTesting(!follows || model.floatingBarVisible)
            .id(video.url)
        }
    }

    /// 浏览时图片区距窗口四边：照片和视频相同（VX-01），铺满和全屏四边为 0（VX-22）
    func galleryInsets(_ layout: StageLayout) -> NSEdgeInsets {
        layout.stageInsets(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    // MARK: - 视图切换动画（spec V2-03）

    /// 要画的过渡图；减弱动态效果时没有
    var activeViewSwitch: ViewSwitchTransition? { reduceMotion ? nil : model.viewSwitch }

    /// 过渡图的起点和终点。算不出来（那一张不在列表里、矩形不在窗口里）时为 nil，这次只淡入淡出
    func viewSwitchRects(_ t: ViewSwitchTransition, _ layout: StageLayout) -> (from: CGRect, to: CGRect)? {
        let size = layout.size
        let insets = layout.viewSwitchGalleryInsets(toGrid: t.toGrid, fromFill: t.fromFill, stripVisible: model.stripVisible)
        let area = ViewSwitchGeometry.galleryArea(size: size, insets: insets)
        let gallery = ViewSwitchGeometry.galleryRect(area: area, pixelSize: t.galleryPixelSize, aspect: t.thumbnailAspect,
                                                     allowsUpscale: t.galleryAllowsUpscale)
        let grid: CGRect
        if let source = t.gridSourceRect {
            grid = source
        } else {
            guard let index = model.items.firstIndex(where: { $0.url == t.url }) else { return nil }
            let metrics = GridMetrics(size: model.gridSize, width: max(gridWidth(size), 1),
                                      sideMargin: DockGeometry.gridSideMargin(docked: layout.docked))
            grid = ViewSwitchGeometry.predictedGridRect(index: index, count: model.items.count, metrics: metrics,
                                                        viewportHeight: size.height, aspect: t.thumbnailAspect)
        }
        guard ViewSwitchGeometry.isUsable(gallery, in: size), ViewSwitchGeometry.isUsable(grid, in: size) else { return nil }
        return t.toGrid ? (gallery, grid) : (grid, gallery)
    }

    /// 去画廊的过渡图还盖着：大图区先不显示画面
    func hidesStageForSwitch(_ layout: StageLayout) -> Bool {
        guard let t = activeViewSwitch, !t.toGrid, model.edit == nil else { return false }
        return viewSwitchRects(t, layout) != nil
    }

    /// 回图标视图的过渡图还在飞：那一格先不画缩略图
    func gridHiddenThumbnail(_ layout: StageLayout) -> URL? {
        guard let t = activeViewSwitch, t.toGrid, viewSwitchRects(t, layout) != nil else { return nil }
        return t.url
    }

    /// 当前是能播放的视频（出错的不算）
    var isVideo: Bool { model.current?.kind == .video && model.failure == nil }

    /// 缩略图栏此刻真的在屏幕上（StageLayout.floatingBarBottom 的 stripShown）
    func stripShown(_ layout: StageLayout) -> Bool {
        layout.edgeless ? model.stripVisible && model.edgeBottomRevealed : model.stripVisible
    }

    /// 视频控制条底边离窗口底边：144 / 36 / 16（VX-03）
    func videoBarBottom(_ layout: StageLayout) -> CGFloat {
        StageLayout.floatingBarBottom(mode: layout.mode, stripShown: stripShown(layout))
    }

    /// 播放器画面盖在当前视频的静帧上
    var showsVideoLayer: Bool {
        isVideo && model.video.item != nil && model.video.item == model.displayedItem
    }

    var stageContent: ImageStageView.Content? {
        guard let item = model.displayedItem, model.failure == nil else { return nil }
        if let d = model.displayed {
            return .init(url: item.url, image: d.image, pixelSize: d.pixelSize, frames: d.frames,
                         frameDurations: d.frameDurations, allowsUpscale: item.format == .svg,
                         identity: ObjectIdentifier(d), keepsZoom: item.kind == .image && d.frames.count <= 1)
        }
        if let p = model.placeholder {
            // 放大着换图时占位图按原图尺寸摆，才能套用保持放大的比例（ZM-08）
            let original = model.placeholderPixelSize
            return .init(url: item.url, image: p, pixelSize: original ?? CGSize(width: p.width, height: p.height),
                         frames: [], frameDurations: [], allowsUpscale: original == nil || item.format == .svg,
                         identity: ObjectIdentifier(p), keepsZoom: original != nil)
        }
        return nil
    }

    /// 大播放按钮：视频停着时显示，和其他控件一起自动隐藏
    var showsVideoGlyph: Bool {
        isVideo && model.displayedItem == model.current && model.displayed != nil && !model.video.isPlaying
    }

    /// 画面区的中心（大播放钮）
    func stageCenter(_ layout: StageLayout) -> CGPoint {
        layout.stageCenter(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    // MARK: - 图片区里的控件：箭头、播放按钮、视频控制条、缩略图栏

    @ViewBuilder
    func stageControls(_ layout: StageLayout) -> some View {
        let size = layout.size
        if model.current != nil {
            ZStack(alignment: .topLeading) {
                arrows(layout)
                    .opacity(arrowsVisible ? 1 : 0)
                    .allowsHitTesting(arrowsVisible)
                // 暂停着时画面中间的播放钮一直在，不跟控件一起淡出（VX-11）
                if showsVideoGlyph {
                    VideoPosterOverlay { model.video.play() }
                        .onHover { model.setHovering("bigplay", $0) }
                        .position(stageCenter(layout))
                }

                dockLayer(layout)
                    .frame(width: size.width, height: size.height)
                    .offset(y: layout.fullScreen && !bottomVisible ? 24 : 0)
                    .opacity(bottomVisible ? 1 : 0)
                    .allowsHitTesting(bottomVisible)

                // 浮动控制条：自己的 2.5 秒显隐，三种形态相同（VX-10 至 VX-17）
                floatingBarLayer(layout)
                    .frame(width: size.width, height: size.height)
                    .opacity(model.floatingBarVisible ? 1 : 0)
                    .allowsHitTesting(model.floatingBarVisible)

                starBar(layout)
                fillHintLayer(layout)
                    .animation(.easeOut(duration: 0.2), value: model.fillHint)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    /// 按键评星的闪现胶囊（spec R3a）：只在按 0–5 后出现，不能点。平时在底部（照片按缩略图栏让开，视频在控制条上方 12）；
    /// 铺满、全屏在上方居中、距顶 28（VX-72、VX-79），水平按控制条那块区域居中（铺满让开面板时是面板左边）
    @ViewBuilder
    func starBar(_ layout: StageLayout) -> some View {
        let visible = model.ratingFlash != nil && model.pendingDelete == nil
        let placement = StarBar.flashPlacement(mode: layout.mode, isVideo: isVideo, stripVisible: model.stripVisible)
        StarBar(rating: model.ratingFlash?.value ?? model.currentRating ?? 0, enabled: true, flash: model.ratingFlash)
            .modifier(FlashPlacing(placement: placement, layout: layout))
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.2), value: visible)
        // ⌃ 快捷键的标签闪现：位置同评星闪现（TG8-05、VX-78）
        if let flash = model.tagFlash, model.pendingDelete == nil {
            TagFlashView(flash: flash)
                .modifier(FlashPlacing(placement: placement, layout: layout))
                .transition(.opacity)
                .id(flash.serial)
        }
    }

    /// 铺满窗口的提示（VX-36、VX-40）：上方居中、距顶 28，按控制条那块区域居中；最宽为区域宽 − 32（VX-41）
    @ViewBuilder
    func fillHintLayer(_ layout: StageLayout) -> some View {
        if let hint = model.fillHint, model.stageMode == .fill {
            let region = layout.barRegion
            FillHintView(hint: hint, maxWidth: region.width - 32)
                .frame(width: region.width)
                .padding(.top, FillHint.top)
                .offset(x: region.minX)
                .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    /// 浮动控制条那一层：视频控制条；幻灯片进行中画幻灯片控制条，不画视频控制条（SL-87）
    func floatingBarLayer(_ layout: StageLayout) -> some View {
        ZStack(alignment: .bottom) {
            if let show = model.slideshow {
                // 内容定宽，在控制条那块区域里水平居中（信息面板让开时是面板左边，SL-84）；左右各留至少 32
                SlideshowBar(video: model.video, isVideo: isVideo, paused: show.looksPaused,
                             position: model.slideshowPosition, total: model.items.count,
                             interval: model.settings.slideshowInterval, loop: model.settings.slideshowLoop,
                             shuffle: model.slideshowShuffling,
                             onHold: { model.setFloatingBarHold($0, $1) },
                             onPrevious: { model.previous() },
                             onTogglePause: { model.toggleSlideshowPause() },
                             onNext: { model.next() },
                             onInterval: { model.setSlideshowInterval($0) },
                             onToggleLoop: { model.toggleSlideshowLoop() },
                             onToggleShuffle: { model.toggleSlideshowShuffle() },
                             onClose: { model.stopSlideshow() })
                    .frame(maxWidth: max(0, layout.barRegion.width - 64))
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.slideshowRuntime.barWidth = $0 }
                    .onHover {
                        model.setHovering("sbar", $0)
                        model.setEdgeDockHover($0)
                        model.setFloatingBarHold(.hover, $0)
                    }
                    .padding(.bottom, videoBarBottom(layout))
                    .frame(width: layout.barRegion.width)
                    .offset(x: layout.barRegion.minX)
                    .frame(width: layout.size.width, alignment: .leading)
                    .animation(.easeOut(duration: 0.25), value: videoBarBottom(layout))
                    .transition(.opacity)
            } else if isVideo {
                // 浮在画面上，按窗口（铺满让开面板时按面板左边那块）水平居中（VX-02、VX-89）
                VideoControlBar(video: model.video, settings: model.settings,
                                onHold: { model.setFloatingBarHold($0, $1) },
                                fill: model.isFullScreen ? .disabled : model.fillWindow ? .on : .off,
                                onToggleFill: { model.toggleFillWindow() },
                                speed: model.video.speed,
                                onSpeed: { model.toggleSpeedMenu() },
                                speedMenu: model.speedMenuOpen
                                    ? AnyView(SpeedMenu(current: model.video.speed) { model.chooseSpeed($0) }) : nil)
                    // 控制条不在了（切到照片、进编辑）：倍速菜单跟着关
                    .onDisappear { model.closeSpeedMenu() }
                    .frame(width: layout.floatingBarWidth)
                    .onHover {
                        model.setHovering("vbar", $0)
                        model.setEdgeDockHover($0)
                        model.setFloatingBarHold(.hover, $0)
                    }
                    .padding(.bottom, videoBarBottom(layout))
                    .frame(width: layout.size.width, alignment: .leading)
                    .offset(x: layout.floatingBarCenterX - layout.floatingBarWidth / 2)
                    .animation(.easeOut(duration: 0.25), value: videoBarBottom(layout))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// 缩略图栏那一层：跟 bottomVisible（平时随自动隐藏，铺满、全屏随边缘唤出）
    func dockLayer(_ layout: StageLayout) -> some View {
        ZStack(alignment: .bottom) {
            if model.stripVisible {
                ThumbnailDock(
                    items: model.items,
                    current: model.current,
                    meta: dockMeta,
                    width: layout.dockWidth,
                    fresh: model.freshURLs,
                    ratings: model.displayRatings,
                    onSelect: { model.select($0) },
                    // 缩略图上点右键：先切到那一张，再弹菜单（spec M2-01）
                    onContext: { index in
                        guard model.canShowContextMenu else { return }
                        // 点的是别的视频时菜单里没有「存当前画面」两项（VT-33），见 stripContextMenu
                        ContextMenuPresenter.show(model.stripContextMenu(at: index), upward: true, openWith: { model.openWithItems() }) { model.perform($0) }
                    },
                    previewSeen: model.cameraPreviewSeen,
                    tags: model.displayTags,
                    protectedURLs: model.displayProtected,
                    pairBadges: model.displayPairBadges,
                    previewPopover: previewPopoverHook,
                    tagsPanel: tagsPanelHook,
                    onStripScrollView: { model.stripScrollView = $0 },
                    onStripScroller: { model.stripScroller = $0 },
                    onPeek: { model.togglePeekOther() },
                    // 缩略图拖到边栏的文件夹、访达（DR-01，尽量做）
                    onDragOut: BuildFeature.dragToSidebar.isBuilt ? { model.beginStripDrag(at: $0) } : nil
                )
                .onHover {
                    model.setHovering("dock", $0)
                    model.setEdgeDockHover($0)
                }
                .padding(.bottom, 16)
                .transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    func arrows(_ layout: StageLayout) -> some View {
        let size = layout.size
        // 箭头高度在画面区的中线上（照片和视频的画面区相同，切换时箭头不跳）
        let y = stageCenter(layout).y
        // 全屏时离边 24，窗口里离边 20；边栏停靠时贴看图区两边（SB-200）。信息面板打开时右箭头不移动，留在原处被面板盖住：
        // 同时淡出并且不接收点击，免得透过玻璃面板隐约看到它（跟面板一起动画，见 setInfoVisible 里的 withAnimation）
        return ZStack {
            NavArrow(isNext: false, enabled: model.canGoPrevious) { model.previous() }
                .position(x: layout.leftArrowX, y: y)
            NavArrow(isNext: true, enabled: model.canGoNext) { model.next() }
                .position(x: layout.rightArrowX, y: y)
                .opacity(layout.panelOpen ? 0 : 1)
                .allowsHitTesting(!layout.panelOpen)
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: - 不随自动隐藏的：提示条、信息面板、删除确认

    @ViewBuilder
    func overlays(_ layout: StageLayout) -> some View {
        let size = layout.size
        let toastTop: CGFloat = layout.fullScreen ? (model.edgeTopRevealed ? menuBarHeight + 66 : 24) : 66
        ZStack(alignment: .top) {
            if showsInfoPanel {
                let top = layout.fullScreen ? (model.edgeTopRevealed ? menuBarHeight + InfoPanel.top : 16) : InfoPanel.top
                // 面板浮在上面，但不能盖住缩略图栏和视频控制条：最多到它们上沿再留 12；
                // 缩略图栏关掉、或全屏时底部控件没出现，可以到距底 16。放不下的内容在面板里滚动
                // 图标视图：到信息条上沿（距底 16 + 高 40）
                let chromeTop = model.isGrid ? 16 + GridInfoBar.height
                    : layout.bottomChromeTop(isVideo: isVideo, stripShown: stripShown(layout), barBottom: videoBarBottom(layout))
                if model.isGrid, model.current == nil {
                    gridSummaryPanel
                        .onHover { model.setHovering("info", $0) }
                        .padding(.top, top)
                        .padding(.trailing, InfoPanel.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(.opacity.combined(with: .offset(x: 24)))
                } else {
                InfoPanel(
                    item: model.current,
                    content: model.info,
                    maxHeight: max(160, size.height - top - StageLayout.panelBottomMargin(chromeTop: chromeTop)),
                    onClose: { model.setInfoVisible(false) },
                    onReveal: model.revealCurrentInFinder,
                    onCopy: model.copyInfo,
                    onCopyCoordinates: model.copyCoordinates,
                    rating: model.currentRating,
                    showsRating: model.currentIsRatable,
                    ratingLocation: model.current.map { model.ratingLocationDescription(for: $0) } ?? "",
                    canRate: model.canRateCurrent,
                    onRate: { model.rateCurrent($0, fromKeyboard: false) },
                    cameraPreview: model.showingCameraPreview ? model.displayed.map(CameraPreviewNote.make)
                        : model.gridCameraPreviewSize.map { CameraPreviewNote(size: $0, hasOriginalSize: false, isSmall: false) },
                    tags: model.currentTags,
                    protected: model.currentShowsProtected,
                    protectionText: model.currentProtectionText,
                    pair: model.currentPair,
                    ratingNote: model.currentRatingMismatch,
                    // 受保护的照片上悬停不出现 ×（LK7-01）
                    onRemoveTag: !model.currentIsProtected ? { tag in
                        if let item = model.current { model.removeTag(tag.key, from: item) }
                    } : nil,
                    funnels: model.funnels,
                    onFunnel: { model.toggleFunnel($0) }
                )
                .onHover { model.setHovering("info", $0) }
                .padding(.top, top)
                .padding(.trailing, InfoPanel.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(.opacity.combined(with: .offset(x: 24)))
                }
            }

            // 提示卡片（快捷键变化、.xmp 说明）：顶部栏下面，不压暗、不挡操作
            if let hint = model.hint {
                // 用户点了才算看过（相机预览图那张，spec PV3-03）
                HintCardView(card: hint, onPrimary: {
                    if hint == .shortcutsChanged { SettingsWindow.shared.show(pane: .shortcuts) }
                    model.dismissHintByUser()
                }, onClose: { model.dismissHintByUser() })
                .onHover { model.setHovering("hint", $0) }
                .padding(.top, toastTop)
                .transition(.opacity.combined(with: .offset(y: -8)))
            }

            // 新版本提示（spec U2-01、U2-02）：一次只显示一个卡片，快捷键 / .xmp 卡片优先
            if updater.noticeVisible, model.hint == nil, let release = updater.available {
                UpdateNoticeCard(version: "v" + release.version, current: updater.current.display, narrow: size.width < 760,
                                 onOpen: { updater.showNotes() }, onClose: { updater.dismissNotice() })
                    .onHover { model.setHovering("update", $0) }
                    .padding(.horizontal, size.width < 760 ? 16 : 0)
                    .padding(.top, size.width < 760 ? (layout.fullScreen ? toastTop - 6 : 60) : toastTop)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
            if updater.checking {
                UpdateCheckingChip().padding(.top, toastTop).transition(.opacity)
            }

            // 提示条画在信息面板上面：窄窗口里居中的提示条可能和面板重叠，不能被盖住
            if let toast = model.toast, toast.bottom {
                // 编辑保存后的提示条：缩略图栏上方 16（设计稿 edit 08）
                EditToastView(toast: toast, maxWidth: size.width - 64) { model.performToastAction($0) }
                    .onHover { model.toastHovered = $0 }
                    .padding(.bottom, model.isGrid ? 16 + GridInfoBar.height + 16
                             : layout.bottomToastOffset(isVideo: isVideo, stripVisible: model.stripVisible, barBottom: videoBarBottom(layout)))
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .transition(.opacity)
                    .id(toast.serial)
            } else if let forward = model.folderSearchChip {
                // 找上一个 / 下一个文件夹超过 0.5 秒：底部带转圈的提示，位置同底部提示条（GO-19，设计稿 523）
                FolderSearchChip(forward: forward)
                    .padding(.bottom, model.isGrid ? 16 + GridInfoBar.height + 16
                             : layout.bottomToastOffset(isVideo: isVideo, stripVisible: model.stripVisible, barBottom: videoBarBottom(layout)))
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .transition(.opacity)
            }
            if let toast = model.toast, !toast.bottom {
                // 窗口很窄时提示条两边至少留 24，放不下就截短正文（撤销链接始终完整）
                ToastView(toast: toast) { model.performToastAction($0) }
                    // 第一次遇到合成一项的提示：鼠标停着不消失、移开重新计时（PR-267）；别的顶部提示条照 0.6 不管悬停
                    .onHover { if toast.action == .openPairSettings { model.toastHovered = $0 } }
                    // 会折行的警告条按「窗口宽度减 32」算（PR-145），别的照 0.6 两边各留 24
                    .frame(maxWidth: max(0, size.width - (toast.wraps ? 32 : 48)))
                    .padding(.top, toastTop)
                    .transition(.opacity)
                    .id(toast.serial)
            }

            if model.isDecodingRaw {
                RawDecodingChip().padding(.top, toastTop + 4).transition(.opacity)
            }

            // 没有权限读文件夹等打开问题：常驻提示，下次打开时消失
            if let message = model.openError, model.toast == nil {
                ToastView(toast: Toast(symbol: "lock", text: message, serial: 0))
                    .padding(.top, 66)
                    .padding(.horizontal, 40)
            }

            editAlerts(size)

            // 当场验明超过 0.5 秒：「正在核对… n / N」，在提示条的位置（PR-24）
            if let check = model.pairCheck {
                PairCheckBanner(progress: check)
                    .padding(.top, toastTop)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }

            // 批量操作：进度条在顶部栏下面（spec X3-07）
            if let progress = model.batchProgress, progress.visible {
                BatchProgressBar(progress: progress, counter: model.batchCounter) { model.stopBatch() }
                    .padding(.top, toastTop)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
            if let request = model.pendingBatchDelete {
                BatchDeleteConfirm(request: request, onCancel: model.cancelBatchDelete, onConfirm: model.confirmBatchDelete)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
            // 送到常用文件夹一次超过 20 项（v0.7 D4-1，TF-53）：蓝色的确认框
            if let request = model.pendingFavoriteTransfer {
                FavoriteTransferConfirm(request: request, onCancel: { model.answerFavoriteConfirm(false) },
                                        onConfirm: { model.answerFavoriteConfirm(true) })
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
            if let report = model.batchReport {
                BatchReportAlert(report: report, onAction: { model.dismissBatchReport(performAction: true) },
                                 onDone: { model.dismissBatchReport(performAction: false) })
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
            if let report = model.itemListReport {
                ItemListReportAlert(report: report, onAction: { model.dismissItemListReport(performAction: true) },
                                    onDone: { model.dismissItemListReport(performAction: false) })
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
            if let alert = model.strandedAlert {
                StrandedAlertView(alert: alert, onAction: model.strandedAlertAction, onDone: model.dismissStrandedAlert)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }

            if let pending = model.pendingDelete {
                DeleteConfirm(
                    item: pending,
                    name: pending.name,
                    note: model.pendingDeleteNote,
                    dontAsk: $model.deleteDontAsk,
                    onCancel: model.cancelDelete,
                    onConfirm: model.confirmDelete
                )
                .frame(width: size.width, height: size.height)
                .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .animation(.easeOut(duration: 0.2), value: model.hint)
        .animation(.easeOut(duration: 0.2), value: model.isDecodingRaw)
    }

    var dockMeta: DockMeta {
        guard let item = model.current else { return DockMeta(name: "", dimensions: nil, trailing: "", failed: false) }
        if model.failure != nil {
            let tags = model.currentTags
            return DockMeta(name: item.name, dimensions: nil, trailing: item.formatName, failed: true,
                            tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                            locked: model.currentShowsProtected, lockHelp: model.currentProtectionText)
        }
        // 临时查看 RAW：文件名、尺寸写 RAW 的；RAW 还没解出来时尺寸先用 JPEG 画面的（PR-228、PR-229）
        let shownFile = model.stageItem ?? item
        let decoded = model.displayedItem == shownFile || model.displayedItem == item ? model.displayed : nil
        var dims: String?
        // 像素尺寸按惯例不加千位分隔符（4032 × 3024）；原地改写后旧画面暂留时按新方向
        if decoded != nil, let s = model.displayedPixelSize, s.width > 0 { dims = "\(Int(s.width)) × \(Int(s.height))" }
        var parts: [String] = []
        if let d = decoded?.duration { parts.append(Formatting.duration(d)) }
        // 合成的一项：大小是两个文件的合计，格式段写「RAW + JPEG」「实况 · HEIF」（PR-54、PR-55）
        parts.append(Formatting.fileSize(model.entryBytes(item)))
        let pair = model.currentPairFormat
        var liveFormat: String?
        var peek: DockMeta.PeekMeta?
        if let pair {
            if pair.live {
                liveFormat = pair.text
            } else {
                // RAW + JPEG：格式段可以点，临时查看 RAW（PR-225、PR-227）；看着 RAW 时文件名后面有小标（PR-228、PR-229）
                let back = model.peekBackTitle
                peek = .init(format: pair.text, formatHelp: model.peekingOther ? back : String(localized: "临时查看 RAW", comment: "菜单项（PR-225）"),
                             chip: !model.peekingOther ? nil : model.peekLoading ? .loading : .viewing, chipHelp: back)
            }
        } else {
            var format = item.formatName
            if let detail = decoded?.formatDetail { format += " · \(detail)" }
            parts.append(format)
        }
        let tags = model.currentTags
        return DockMeta(name: shownFile.name, dimensions: dims, trailing: parts.joined(separator: " · "), failed: false,
                        tag: model.showingCameraPreview ? Self.previewTagText : nil,
                        tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                        locked: model.currentShowsProtected, lockHelp: model.currentProtectionText, liveFormat: liveFormat,
                        keepsTrailing: pair != nil, peek: peek)
    }
}

/// 舞台布局规则。平时和全屏（设计稿 08 · 信息面板）：信息面板在任何窗口宽度下都浮在图片上，
/// 图片、视频、缩略图栏、视频控制条都按整个窗口居中，开关面板时不移动；
/// 右箭头也不移动，面板打开时留在原处被面板盖住（隐藏且不能点）。
/// 铺满窗口（v0.7 VX-89 至 VX-92）：面板开着、面板左边还够 320 时，画面和控制条让到面板左边那块里居中。
/// 所有数字集中在这里（纯计算，能单独测），RootView 不再自己加减
struct StageLayout {
    let size: CGSize
    let mode: StageMode
    let panelOpen: Bool
    /// v0.8 通栏：看图区离这一层左右两边（StageFrame.contentInset）。边栏停靠时 16（这一层从边栏宽开始，看图区再往里 16）；
    /// 其余 0，一切照 0.7（SB-29）
    var stageInset: CGFloat = 0

    /// 全屏特有的处理（菜单栏高度的偏移、缩略图栏用全屏的宽度、顶部栏滑入滑出）仍按这个判断
    var fullScreen: Bool { mode == .fullScreen }
    /// 四周收起（铺满、全屏）：画面四边为 0，顶部栏和缩略图栏要鼠标到边缘才出来
    var edgeless: Bool { mode != .normal }

    /// 箭头按钮直径
    nonisolated static let arrowSize: CGFloat = 44
    /// 铺满时画面右边给信息面板让出的宽度：面板宽 + 面板离窗口右边 + 再留 16（设计稿 infoAvoid）
    nonisolated static let fillPanelAvoid: CGFloat = InfoPanel.trailing + InfoPanel.width + 16
    /// 面板左边剩下的宽度不足这个数时不让，面板盖在画面上（VX-91）
    nonisolated static let fillMinRegion: CGFloat = 320

    /// 边栏停靠着（看图区比这一层窄）
    var docked: Bool { stageInset > 0 }
    /// 箭头离这一层的边：边栏停靠时贴看图区边（左箭头左边对齐看图区左边，SB-200）；否则全屏 24，窗口里 20（0.7）
    var edge: CGFloat { docked ? stageInset : fullScreen ? 24 : 20 }
    /// 图片区左右边距：和面板无关。边栏停靠时离看图区边 32（SB-201），否则离窗口边 32（0.7）
    var imageSideInset: CGFloat { edgeless ? 0 : Theme.imageInsetSide + stageInset }
    /// 缩略图栏的宽（SB-202）：停靠时和看图区一样宽，否则照 0.7（DockGeometry）
    var dockWidth: CGFloat { DockGeometry.width(contentWidth: size.width, stageInset: stageInset, fullScreen: fullScreen) }
    /// 图标视图底栏的宽（SB-204）：停靠时和看图区一样宽，否则照 0.7 最宽 900（图标视图没有全屏的另一套）
    var gridBarWidth: CGFloat { DockGeometry.width(contentWidth: size.width, stageInset: stageInset, fullScreen: false) }
    /// 面板左边的 x
    var panelLeft: CGFloat { size.width - InfoPanel.trailing - InfoPanel.width }
    /// 箭头中心的 x
    var leftArrowX: CGFloat { edge + Self.arrowSize / 2 }
    var rightArrowX: CGFloat { size.width - edge - Self.arrowSize / 2 }

    /// 铺满且画面让开信息面板（VX-89、VX-91）。全屏、平时都不让（VX-92、VX-97）
    var avoidsPanel: Bool {
        mode == .fill && panelOpen && size.width - Self.fillPanelAvoid >= Self.fillMinRegion
    }

    /// 接口 C（v0.8 第二轮界面，技术方案第五部分 8.5）：照片区，这一层的坐标（左上角为原点）。丙的卡片按它居中。
    /// TODO(乙)：avoidPanel 是信息面板让位（UI-60 至 UI-62）；准备提交里还不让位，等于有当前项时 stageInsets 围出的那一块
    func mediaRect(stripVisible: Bool, avoidPanel: Bool) -> CGRect {
        let insets = stageInsets(stripVisible: stripVisible, hasCurrent: true)
        return CGRect(x: insets.left, y: insets.top, width: max(0, size.width - insets.left - insets.right),
                      height: max(0, size.height - insets.top - insets.bottom))
    }

    /// 画面可以占的区域离窗口四边（给 ImageStage 的 insets）。和「是不是视频」「在不在播」无关（VX-01、VX-08）
    func stageInsets(stripVisible: Bool, hasCurrent: Bool) -> NSEdgeInsets {
        switch mode {
        case .normal:
            let bottom = stripVisible && hasCurrent ? Theme.imageInsetBottom : Theme.imageInsetBottomNoStrip
            return NSEdgeInsets(top: Theme.imageInsetTop, left: imageSideInset, bottom: bottom, right: imageSideInset)
        case .fill:
            return NSEdgeInsets(top: 0, left: 0, bottom: 0, right: avoidsPanel ? Self.fillPanelAvoid : 0)
        case .fullScreen:
            return NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        }
    }

    /// 切换视图的过渡图在画廊那一端的画面区（VX-88）：铺满时按 G 回图标视图，开关在那一刻已经关掉，
    /// 但画面还在铺满的位置上，过渡图要从铺满的画面区起飞；其余照当前形态
    func viewSwitchGalleryInsets(toGrid: Bool, fromFill: Bool, stripVisible: Bool) -> NSEdgeInsets {
        let mode: StageMode = toGrid && fromFill ? .fill : self.mode
        return StageLayout(size: size, mode: mode, panelOpen: panelOpen, stageInset: stageInset)
            .stageInsets(stripVisible: stripVisible, hasCurrent: true)
    }

    /// 控制条（视频的、幻灯片的）和提示在哪块区域里水平居中：平时和全屏是整个窗口；
    /// 铺满且让开面板时是面板左边那块（VX-89）
    var barRegion: (minX: CGFloat, width: CGFloat) {
        avoidsPanel ? (0, size.width - Self.fillPanelAvoid) : (0, size.width)
    }

    /// 控制条宽：最多 640，区域宽 − 64（VX-04、VX-89）
    var floatingBarWidth: CGFloat { max(0, min(Theme.videoBarWidth, barRegion.width - 64)) }

    /// 控制条中心的 x（按窗口算、不按画面算，VX-02）
    var floatingBarCenterX: CGFloat { barRegion.minX + barRegion.width / 2 }

    /// 控制条底边离窗口底边（VX-03、VX-67、VX-69）。
    /// stripShown = 缩略图栏此刻真的在屏幕上：平时看 stripVisible（自动隐藏控件藏起它时仍算在，控制条不跟着掉）；
    /// 铺满 / 全屏看 stripVisible && 底部边缘叫出来了（T 收起时永远为假，控制条留在 16）
    static func floatingBarBottom(mode: StageMode, stripShown: Bool) -> CGFloat {
        if stripShown { return Theme.videoBarBottom }
        return mode == .normal ? Theme.videoBarBottomNoStrip : Theme.videoBarBottomFill
    }

    /// 画面区中心（大播放钮的位置）
    func stageCenter(stripVisible: Bool, hasCurrent: Bool) -> CGPoint {
        let i = stageInsets(stripVisible: stripVisible, hasCurrent: hasCurrent)
        return CGPoint(x: i.left + (size.width - i.left - i.right) / 2, y: i.top + (size.height - i.top - i.bottom) / 2)
    }

    /// 底部控件（缩略图栏、视频控制条）上沿离窗口底边的距离；都没有时是 0。
    /// stripShown 同 floatingBarBottom；barBottom 是控制条此刻的底边距。铺满且让开面板时控制条在面板左边，不算
    func bottomChromeTop(isVideo: Bool, stripShown: Bool, barBottom: CGFloat) -> CGFloat {
        let dock = stripShown ? Theme.imageInsetBottom : 0
        let bar = isVideo && !avoidsPanel ? barBottom + Theme.videoBarHeight : 0
        return max(dock, bar)
    }

    /// 底部提示条（编辑保存、存当前画面等）底边离窗口底边（VX-33、VT-39）：视频上在控制条上方 12
    /// （平时 202、T 收起 94、铺满 74、缩略图栏浮出来时 202），控制条淡没淡出都是这里；照片上照 0.6（缩略图栏上方 16，否则 40）
    func bottomToastOffset(isVideo: Bool, stripVisible: Bool, barBottom: CGFloat) -> CGFloat {
        if isVideo { return barBottom + Theme.videoBarHeight + 12 }
        return stripVisible && !edgeless ? Theme.imageInsetBottom + 16 : 40
    }

    /// 信息面板底边离窗口底边至少多少：在底部控件上面留 12；没有底部控件时距底 16
    static func panelBottomMargin(chromeTop: CGFloat) -> CGFloat {
        chromeTop > 0 ? chromeTop + 12 : 16
    }
}

/// 把闪现（星级、标签）摆到 StarBar.flashPlacement 给的位置
private struct FlashPlacing: ViewModifier {
    let placement: FlashPlacement
    let layout: StageLayout

    func body(content: Content) -> some View {
        switch placement {
        case .bottom(let b):
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, b)
        case .top(let t):
            let region = layout.barRegion
            content
                .frame(width: region.width)
                .padding(.top, t)
                .offset(x: region.minX)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// 窗口里哪一块算「大图区」（右键菜单用，spec M1-01）：顶部栏、缩略图栏、信息面板以外的地方。
/// 铺满时没浮出来的顶部栏、缩略图栏的位置算大图区（topShown、stripShown 传「此刻在不在屏幕上」）；
/// 全屏照 0.6：顶部不排除、缩略图栏按 T 的开关算
enum StageZones {
    /// stageInset：看图区离这一层左右两边（边栏停靠时 16，StageLayout.stageInset）
    static func isStage(x: CGFloat, yFromTop: CGFloat, size: CGSize, mode: StageMode,
                        stripShown: Bool, topShown: Bool, infoVisible: Bool, stageInset: CGFloat = 0) -> Bool {
        guard x >= 0, x <= size.width, yFromTop >= 0, yFromTop <= size.height else { return false }
        let fullScreen = mode == .fullScreen
        // 顶部栏
        if !fullScreen, topShown, yFromTop < Theme.titleBarHeight { return false }
        // 缩略图栏（它自己的缩略图各有右键，spec M2）
        if stripShown {
            let dockWidth = DockGeometry.width(contentWidth: size.width, stageInset: stageInset, fullScreen: fullScreen)
            let inDockX = abs(x - size.width / 2) <= dockWidth / 2
            if inDockX, yFromTop > size.height - Theme.imageInsetBottom + 8 { return false }
        }
        // 信息面板
        if infoVisible, x > size.width - InfoPanel.trailing - InfoPanel.width, yFromTop > InfoPanel.top - 8 { return false }
        return true
    }
}

/// 滚轮落在哪一块（v0.7 TW1、TW2、TW-26；技术方案第二部分 3.9）：鼠标在哪里滚轮就管哪里
enum WheelTarget: Equatable, Sendable { case strip, floatingBar, stage }

extension StageZones {
    /// 滚轮分流，只在这一处判断。用几何位置，不用悬停状态：控制条淡出后它原来的位置算画面（TW-23）。
    /// stripVisible = T 的开关；dockShown = 缩略图栏此刻浮出来了（铺满、全屏看底部边缘，平时为真）；
    /// barShown = 有控制条且没淡出
    /// barWidth：控制条此刻的宽；nil = 视频控制条的宽（layout.floatingBarWidth）。幻灯片控制条按内容定宽，由它报上来（TW-25）
    static func wheelTarget(x: CGFloat, yFromTop: CGFloat, layout: StageLayout,
                            dockShown: Bool, stripVisible: Bool, barShown: Bool, barWidth: CGFloat? = nil) -> WheelTarget {
        let size = layout.size
        guard x >= 0, x <= size.width, yFromTop >= 0, yFromTop <= size.height else { return .stage }
        let stripShown = stripVisible && dockShown
        let fromBottom = size.height - yFromTop
        // 控制条：整条（按钮、音量都算）
        if barShown {
            let bottom = StageLayout.floatingBarBottom(mode: layout.mode, stripShown: stripShown)
            let half = (barWidth ?? layout.floatingBarWidth) / 2
            if abs(x - layout.floatingBarCenterX) <= half, fromBottom >= bottom, fromBottom <= bottom + Theme.videoBarHeight {
                return .floatingBar
            }
        }
        // 缩略图栏（信息行在里面，TW-01）：和 isStage 用同一条线
        if stripShown {
            let dockWidth = layout.dockWidth
            if abs(x - size.width / 2) <= dockWidth / 2, yFromTop > size.height - Theme.imageInsetBottom + 8 { return .strip }
        }
        return .stage
    }
}

/// 环境光背景：当前图片模糊后铺满窗口，再叠一层暗角（设计稿 .amb + .vig）
struct AmbientBackground: View {
    let image: CGImage?
    let id: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        // 设计稿 inset:-18%：比窗口大一圈，模糊边缘不露底
                        .frame(width: geo.size.width * 1.36, height: geo.size.height * 1.36)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        .id(id)
                        .transition(.opacity)
                } else {
                    // 没有图片（出错、空文件夹、欢迎）时的环境光，用品牌色（设计稿“无法打开”画板）：
                    // 左上 brand-teal-deep 70%，右下 brand-sun 15% → 半径一半处 brand-teal 16%（一点暖色太阳光）。
                    // 透明度按亮度（0.2126R+0.7152G+0.0722B）算过：原来左上 indigo 亮度约 51×0.70≈36、
                    // 右下 plum 约 76×0.46≈35；现在 teal-deep 约 49×0.70≈34、sun 约 228×0.15≈34，
                    // 两团光和原来一样暗，卡片和文字可读性不变
                    ZStack {
                        RadialGradient(colors: [Theme.Brand.tealDeep.opacity(0.70), .clear],
                                       center: UnitPoint(x: 0.3, y: 0.3), startRadius: 0,
                                       endRadius: max(geo.size.width, geo.size.height) * 0.6)
                        RadialGradient(stops: [.init(color: Theme.Brand.sun.opacity(0.15), location: 0),
                                               .init(color: Theme.Brand.teal.opacity(0.16), location: 0.5),
                                               .init(color: .clear, location: 1)],
                                       center: UnitPoint(x: 0.75, y: 0.7), startRadius: 0,
                                       endRadius: max(geo.size.width, geo.size.height) * 0.6)
                    }
                    .blur(radius: 40)
                    .brightness(-0.04)   // 设计稿 brightness(.8)，颜色本身很暗，约等于整体压暗一点
                    .transition(.opacity)
                }
                // 暗角：radial-gradient(120% 90% at 50% 45%, 透明 40%, 黑 50% 100%)；
                // 设计稿里没有图片的状态（出错、空文件夹、欢迎）不加暗角
                if image != nil {
                EllipticalGradient(
                    stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.5), location: 1)],
                    center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5
                )
                .frame(width: geo.size.width * 2.4, height: geo.size.height * 1.8)
                .position(x: geo.size.width / 2, y: geo.size.height * 0.45)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .animation(.easeInOut(duration: reduceMotion ? 0.15 : 0.5), value: id)
        }
        .allowsHitTesting(false)
    }
}
