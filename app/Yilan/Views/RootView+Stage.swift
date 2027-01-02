import AppKit
import SwiftUI

/// RootView 的大图区（v0.8 第二轮界面准备提交从 RootView.swift 原样挪出，乙包负责）：
/// 大图、实况标记、箭头、缩略图栏、浮动控制条、闪现、提示条和信息面板的位置；以及 StageLayout、StageZones、AmbientBackground
extension RootView {
    // MARK: - 大图

    /// 大图区：照片后面的环境光（UI-50）和大图本身
    func stage(_ layout: StageLayout) -> some View {
        let clip = stageClip(layout)
        let effectImage = model.activeEffectImage
        let usesEffect = model.usesPrintStage
        return ZStack(alignment: .topLeading) {
            ambientGlow(layout)
            if model.presentationDateKey.scene == .hall, ambientOn { HallDateWall() }
            imageStage(layout, coveredByEffect: usesEffect)
                // 放大着时照片只画在照片区里（画板 555）：不伸到标题栏和缩略图栏下面，信息行的字不压在照片上。
                // 只裁画出来的样子，整块照旧接拖动、滚轮；能拖到哪按同一块算（zoomClipInsets → ImageStageView）
                .mask(alignment: .topLeading) {
                    Rectangle().frame(width: clip.width, height: clip.height).offset(x: clip.minX, y: clip.minY)
                }
            if usesEffect, !hidesStageForSwitch(layout) {
                let area = effectArea(layout)
                ViewingEffectStage(model: model, image: effectImage)
                    .frame(width: area.width, height: area.height)
                    .position(x: area.midX, y: area.midY)
            }
            TitleDateLayer(model: model, photo: fittedPhotoRect(layout), size: layout.size, covers: dateCovers(layout))
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .onChange(of: model.presentationDateKey, initial: true) { model.turnPresentationDate(from: $0, to: $1, reduced: reduceMotion) }
        .task(id: model.presentationDateNeeds) { await model.readPresentationDates(model.presentationDateNeeds) }
    }

    /// 放映中此刻盖在画面上的控制条和底片
    private func dateCovers(_ layout: StageLayout) -> [CGRect] {
        guard let show = model.slideshow else { return [] }
        return [model.floatingBarVisible ? layout.presentationBar(width: model.slideshowRuntime.barWidth) : .zero,
                show.stripVisible ? layout.presentationStrip : .zero].filter { !$0.isEmpty }
    }

    private func effectArea(_ layout: StageLayout) -> CGRect {
        layout.effectRect(model.presentedViewingEffect, stripVisible: model.stripVisible)
    }

    private func effectVideoRect(_ layout: StageLayout) -> CGRect? {
        guard isVideo, let poster = model.activeEffectImage else { return nil }
        return EffectPhoto(image: poster, rotation: model.stageRotation)
            .videoRect(in: effectArea(layout), effect: model.presentedViewingEffect)
    }

    /// 大图画在哪块里：平时放大着（不是视频）是照片区；其余是整个这一层
    func stageClip(_ layout: StageLayout) -> CGRect {
        guard !(model.zoomState?.isFit ?? true) else { return CGRect(origin: .zero, size: layout.size) }
        return StageLayout.rect(size: layout.size, insets: zoomClipInsets(layout))
    }

    /// 放大着时画面画在的那块离这一层四边：平时的布局（不是视频）是照片区，其余是 0（整个这一层）。
    /// 不看现在是不是放大着（zoomState 晚一轮才回来），交给大图区限制拖动范围：照片的边最远拖到这块的边上
    func zoomClipInsets(_ layout: StageLayout) -> NSEdgeInsets {
        guard !isVideo else { return NSEdgeInsets() }
        return layout.zoomedClipInsets(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    private func imageStage(_ layout: StageLayout, coveredByEffect: Bool) -> ImageStage {
        // 信息面板浮在照片上，照片区不跟着面板变（SB-21）；解码尺寸只看屏幕（displayDidChange）
        return ImageStage(
            content: stageContent,
            insets: galleryInsets(layout),
            zoomClip: zoomClipInsets(layout),
            zoomCommand: model.zoomCommand,
            rotation: model.stageRotation,
            videoLayer: showsVideoLayer && !coveredByEffect ? model.video.layer : nil,
            effectVideoRect: effectVideoRect(layout),
            // 换图保持放大（ZM）；临时查看 RAW 的 JPEG ↔ RAW 按切换那一下的比例和位置（C17，PR-233）
            carry: model.stageCarry,
            onNavigate: { $0 > 0 ? model.next() : model.previous() },   // 和按键一样：先关筛选面板（v0.8.1 BF19）
            onWheel: { model.routeWheel($0) },
            onZoomChanged: { model.zoomState = $0 },
            onNeedsFullResolution: { model.requestFullResolution() },
            onDisplayChanged: { model.displayDidChange(maxPixel: $0) },
            // 保留 AppKit 舞台的滚轮、缩放和解码回调，完全隐藏底图，避免在相纸空隙透出重影。
            contentHidden: coveredByEffect || hidesStageForSwitch(layout),
            pausesAnimation: coveredByEffect,   // 动图在特效里放时，下面藏着的这份不跟着放
            flat: layout.edgeless,
            upscalesToEdge: model.displayedItem.map { BrowserModel.upscalesToEdge(mode: layout.mode, kind: $0.kind) } ?? false,
            fadeDuration: model.slideshowFade(for: model.displayedItem?.url),   // 幻灯片自动换张 0.3 秒（SL-24）
            allowsZoom: model.slideshow == nil,                                 // 幻灯片里不缩放（SL-28）
            swapsInstantly: model.peekToggled,   // JPEG ↔ RAW 原地替换，不淡入淡出（PR-228）
            blocked: model.floatingBarOverlayOpen,                              // 速查表、确认框、更新说明开着时滚轮不换图（KH-16、v0.8.1 BF18）
            // 适应窗口时把这一张拖到边栏的文件夹、访达（DR-01、DR-02，尽量做）；幻灯片里不拖
            onDragOut: BuildFeature.dragToSidebar.isBuilt && model.slideshow == nil
                ? { event, view in model.beginStageDrag(event: event, from: view) } : nil,
            // 单击视频画面播放 / 暂停（v0.8 VX16，UI-117）；幻灯片里不切换（UI-123）
            onVideoClick: model.slideshow == nil ? { model.toggleVideoByClick() } : nil,
            clickContext: StageClick.Context(isVideo: isVideo, slideshow: model.slideshow != nil,
                                             livePhoto: model.liveVideo != nil),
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

    /// 浏览时图片区距窗口四边：照片和视频相同（VX-01），铺满和全屏四边为 0（VX-22）。
    /// 信息面板浮在照片上，开关时照片不动、不缩放（SB-21；2026-12-19 负责人定，取消 UI-60 的让位）
    func galleryInsets(_ layout: StageLayout) -> NSEdgeInsets {
        layout.stageInsets(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    /// “环境光背景”开着（`--shot-ambient=off` 当作关，不写进设置）
    var ambientOn: Bool { model.settings.ambientBackground && !ShotHooks.ambientOff }

    /// 当前照片适应窗口时在这一层里的位置：按像素尺寸和旋转算，不看大图区回报（放大、拖动时翻页键的判断不跟着跑）
    func fittedPhotoRect(_ layout: StageLayout) -> CGRect? {
        if let frame = effectVideoRect(layout) { return frame }
        guard let content = stageContent else { return nil }
        let turns = model.stageRotation
        let px = turns % 2 != 0 ? CGSize(width: content.pixelSize.height, height: content.pixelSize.width) : content.pixelSize
        let area = layout.mediaRect(stripVisible: model.stripVisible)
        let upscale = content.allowsUpscale || (model.displayedItem.map { BrowserModel.upscalesToEdge(mode: layout.mode, kind: $0.kind) } ?? false)
        let rect = StageLayout.fittedRect(pixelSize: px, in: area, allowsUpscale: upscale)
        return rect.width > 0 ? rect : nil
    }

    /// 画廊视图里看照片或视频（不是打不开的）：氛围、压暗、纯黑按 UI-126 至 UI-132 画在看图那一层
    var showsMediaBackdrop: Bool { !model.isGrid && model.current != nil && model.failure == nil }

    /// 平时的布局（不铺满、不全屏）看照片或视频：标题栏底带、缩略图栏衬底都不画，
    /// 开着环境光时换成压暗的两层，关着时纯黑（UI-131、UI-132）
    func usesStageScrims(_ layout: StageLayout) -> Bool {
        showsMediaBackdrop && layout.mode == .normal
    }

    /// 氛围（UI-126 至 UI-135，画板 565）：0.7 那张模糊小图铺满看图那一层（这一层停靠时从边栏右边开始，裁在里面，不画进边栏），
    /// 加暗角；平时的布局里标题栏、缩略图栏后面各压一层渐暗的底。“环境光背景”关时看图那一层纯黑。
    /// 照片和视频一样（视频用缩略图那一帧，播放时不跟着变）；铺满、全屏、幻灯片也画，这时没有压暗的两层
    @ViewBuilder
    func ambientGlow(_ layout: StageLayout) -> some View {
        if showsMediaBackdrop {
            if ambientOn {
                AmbientBackdrop(image: model.ambient, id: model.ambientItemURL)
                if layout.mode == .normal {
                    AmbientScrims(size: layout.size, top: topVisible, bottom: model.stripVisible && bottomVisible)
                }
            } else {
                Color.black.allowsHitTesting(false)
            }
        }
    }

    // MARK: - 视图切换动画（spec V2-03）

    /// 要画的过渡图；减弱动态效果时没有
    var activeViewSwitch: ViewSwitchTransition? { reduceMotion ? nil : model.viewSwitch }

    /// 过渡图的起点和终点。算不出来（那一张不在列表里、矩形不在窗口里）时为 nil，这次只淡入淡出
    func viewSwitchRects(_ t: ViewSwitchTransition, _ layout: StageLayout) -> (from: CGRect, to: CGRect)? {
        let size = layout.size
        let area = layout.viewSwitchGalleryArea(toGrid: t.toGrid, fromFill: t.fromFill, stripVisible: model.stripVisible)
        let gallery = ViewSwitchGeometry.galleryRect(area: area, pixelSize: t.galleryPixelSize, aspect: t.thumbnailAspect,
                                                     allowsUpscale: t.galleryAllowsUpscale)
        let grid: CGRect
        if let source = t.gridSourceRect {
            grid = source.offsetBy(dx: t.sourceInset - ((layout.windowWidth ?? size.width) - size.width), dy: 0)
        } else {
            // 日期标题不占媒体下标，尚未布局时退回淡入淡出，避免飞到错误分组。
            guard model.dateGrouping == .none else { return nil }
            let entries = model.gridEntries
            guard let index = entries.index(of: t.url) else { return nil }
            let anchor = t.returnAnchor.flatMap { saved in
                entries.index(of: saved.url).map { (index: $0, minY: saved.minY, scrollY: saved.scrollY) }
            }
            let metrics = GridMetrics(size: model.gridSize, width: max(gridWidth(size), 1),
                                      sideMargin: DockGeometry.gridSideMargin(docked: layout.docked))
            grid = ViewSwitchGeometry.predictedGridRect(index: index, count: entries.count, metrics: metrics,
                                                        viewportHeight: size.height, aspect: t.thumbnailAspect, anchor: anchor)
        }
        guard ViewSwitchGeometry.isUsable(gallery, in: size), ViewSwitchGeometry.isUsable(grid, in: size) else { return nil }
        return t.toGrid ? (gallery, grid) : (grid, gallery)
    }

    /// 去画廊的过渡图还盖着：大图区先不显示画面
    func hidesStageForSwitch(_ layout: StageLayout) -> Bool {
        guard let t = activeViewSwitch, !t.toGrid else { return false }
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
        model.slideshow?.stripVisible ?? (model.stripVisible && (!layout.edgeless || model.edgeBottomRevealed))
    }

    /// 视频控制条底边离窗口底边：144 / 36 / 16（VX-03）
    func videoBarBottom(_ layout: StageLayout) -> CGFloat {
        if model.slideshow != nil { return StageLayout.barGap }
        return StageLayout.floatingBarBottom(mode: layout.mode, stripShown: stripShown(layout), short: layout.short)
    }

    /// 播放器画面盖在当前视频的静帧上
    var showsVideoLayer: Bool {
        isVideo && model.video.item != nil && model.video.item == model.displayedItem
    }

    var stageContent: ImageStageView.Content? {
        guard let item = model.displayedItem, model.failure == nil else { return nil }
        if let d = model.displayed {
            return .init(url: item.url, image: d.image, pixelSize: d.pixelSize, frames: d.frames,
                         frameDurations: d.frameDurations, allowsUpscale: item.kind == .image,
                         identity: ObjectIdentifier(d), keepsZoom: item.kind == .image && d.frames.count <= 1)
        }
        if let p = model.placeholder {
            // 放大着换图时占位图按原图尺寸摆，才能套用保持放大的比例（ZM-08）；平时按缩略图自己的尺寸，放大到照片区那么大
            let original = model.placeholderPixelSize
            return .init(url: item.url, image: p, pixelSize: original ?? CGSize(width: p.width, height: p.height),
                         frames: [], frameDurations: [], allowsUpscale: original == nil || item.kind == .image,
                         identity: ObjectIdentifier(p), keepsZoom: original != nil)
        }
        return nil
    }

    /// 大播放按钮：视频停着时显示，和其他控件一起自动隐藏
    var showsVideoGlyph: Bool {
        isVideo && model.displayedItem == model.current && model.displayed != nil && model.canResumeVideoFromPoster
    }

    /// 画面区的中心（大播放钮）
    func stageCenter(_ layout: StageLayout) -> CGPoint {
        if let frame = effectVideoRect(layout) { return CGPoint(x: frame.midX, y: frame.midY) }
        return layout.stageCenter(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    // MARK: - 图片区里的控件：箭头、播放按钮、视频控制条、缩略图栏

    @ViewBuilder
    func stageControls(_ layout: StageLayout) -> some View {
        let size = layout.size
        if model.current != nil {
            ZStack(alignment: .topLeading) {
                // 显不显示由各个键自己按 PagerMode 算（跟着视频控制条的键不看 arrowsVisible，UI-141）
                arrows(layout)
                // 暂停着时画面中间的播放钮一直在，不跟控件一起淡出（VX-11）
                if showsVideoGlyph {
                    VideoPosterOverlay { model.resumeVideoFromPoster() }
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
                // 1077：信息浮层和底片都不改变放映条的位置。
                let width = layout.slideshowWidth
                SlideshowBar(video: model.video, isVideo: isVideo, paused: show.looksPaused,
                             position: model.slideshowPosition, total: model.slideshowTotal,
                             interval: model.settings.slideshowInterval, loop: model.settings.slideshowLoop,
                             shuffle: model.slideshowShuffling,
                             onHold: { model.setFloatingBarHold($0, $1) },
                             onPrevious: { model.previous() },
                             onTogglePause: { model.toggleSlideshowPause() },
                             onNext: { model.next() },
                             onInterval: { model.setSlideshowInterval($0) },
                             onToggleLoop: { model.toggleSlideshowLoop() },
                             onToggleShuffle: { model.toggleSlideshowShuffle() },
                             onClose: { model.stopSlideshow() }, model: model,
                             availableWidth: width)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.slideshowRuntime.barWidth = $0 }
                    .frame(maxWidth: width)
                    .onHover {
                        model.setHovering("sbar", $0)
                        model.setEdgeDockHover($0)
                        model.setFloatingBarHold(.hover, $0)
                    }
                    .padding(.bottom, StageLayout.barGap)
                    .frame(width: layout.size.width)
                    .transition(.opacity)
            } else if isVideo {
                // 浮在画面上，按窗口（铺满让开面板时按面板左边那块）水平居中（VX-02、VX-89）
                VideoControlBar(video: model.video, settings: model.settings,
                                onHold: { model.setFloatingBarHold($0, $1) },
                                fill: model.isFullScreen ? .disabled : model.fillWindow ? .on : .off,
                                onToggleFill: { model.toggleFillWindow() },
                                onCopyFrame: model.showsFrameActions ? { model.perform(.copyFrame) } : nil,
                                canCopyFrame: model.canGrabFrame,
                                speed: model.video.speed,
                                onSpeed: { model.toggleSpeedMenu() },
                                speedMenu: model.speedMenuOpen
                                    ? AnyView(SpeedMenu(current: model.video.speed) { model.chooseSpeed($0) }) : nil)
                    // 控制条不在了（切到照片）：倍速菜单跟着关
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
                    .animation(reduceMotion ? nil : StageMotion.animation, value: videoBarBottom(layout))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// 缩略图栏那一层：跟 bottomVisible（平时随自动隐藏，铺满、全屏随边缘唤出）。
    /// 不带玻璃（UI-53）：后面的衬底（VP-27）只在铺满、全屏和打不开的图时画（UI-131）
    func dockLayer(_ layout: StageLayout) -> some View {
        let presenting = layout.isSlideshow
        let rail = layout.presentationStrip
        return ZStack(alignment: .bottom) {
            if model.effectiveStripVisible {
                // 平时看照片、视频时不画（换成压暗的底或纯黑，UI-131）；铺满、全屏叫出缩略图栏时照旧画（UI-134）；
                // 打不开的图开着环境光时照旧画
                if !presenting && (layout.edgeless || (ambientOn && !usesStageScrims(layout))) {
                    Look.stripBackdrop
                        .frame(height: layout.stripBottomInset)
                        .frame(maxWidth: .infinity)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                let stripItems = model.visibleStripItems
                ThumbnailDock(
                    items: stripItems,
                    current: model.current,
                    meta: dockMeta,
                    width: presenting ? rail.width : layout.dockWidth,
                    metaInset: showsZoomControl && !isVideo && model.slideshow == nil ? (layout.barRegion.width < 730 ? 80 : 150) : 0,
                    short: layout.short,
                    presentation: presenting,
                    fresh: model.freshURLs,
                    ratings: model.displayRatings,
                    onSelect: { index in
                        guard stripItems.indices.contains(index) else { return }
                        if let actual = model.items.firstIndex(of: stripItems[index]) { model.select(actual) }
                    },
                    // 缩略图上点右键：先切到那一张，再弹菜单（spec M2-01）
                    onContext: { target in
                        guard model.canShowContextMenu, stripItems.indices.contains(target),
                              let index = model.items.firstIndex(of: stripItems[target]) else { return }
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
                    onDragOut: BuildFeature.dragToSidebar.isBuilt && model.slideshow == nil ? { model.beginStripDrag(at: $0) } : nil
                )
                .background {
                    if presenting { Color.clear.modifier(YilanPanel(radius: 15)) }
                }
                .onHover {
                    model.setHovering("dock", $0)
                    if !presenting { model.setEdgeDockHover($0) }
                }
                .onDisappear {
                    model.setHovering("dock", false)
                    model.setEdgeDockHover(false)
                }
                .padding(.bottom, presenting ? layout.size.height - rail.maxY : layout.dockBottom)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
            }
            if showsZoomControl, !isVideo, model.slideshow == nil, let state = titleZoom?.state {
                ZoomControl(state: state, percentOnly: layout.barRegion.width < 730, note: cameraPreviewZoomNote,
                            onZoom: { model.zoom($0) })
                    .frame(width: layout.dockWidth, alignment: .trailing)
                    .padding(.bottom, layout.dockBottom + (model.stripVisible ? layout.dockHeight - 38 : 6))
                    .onHover { model.setHovering("zoomBar", $0) }
                    .onDisappear { model.setHovering("zoomBar", false) }
            }
            if let saved = model.previewSelection, model.slideshow == nil {
                Text(String(format: String(localized: "已选 %lld 项"), saved.selection.count))
                    .font(.system(size: YilanMetrics.smallLabelSize)).padding(.horizontal, 9).frame(height: 32)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(width: layout.dockWidth, alignment: .leading)
                    .padding(.bottom, layout.dockBottom + (model.stripVisible ? layout.dockHeight - 36 : 8))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// 左右翻页键（第三轮细节第 48–53 条，取代 UI-57 的“平时没有底”；规格 UI-100 至 UI-109）：圆形液态玻璃，直径 44，离窗口边 / 边栏边 / 面板边 16；
    /// 窗口 ≥ 900 时照片区左右留 68，键常驻在留白里不压画面，照片放大着也一样（UI-143）；不够 68 的一侧靠近 80 点内或键盘聚焦才出现，照片视频一样（UI-138、UI-140）；
    /// 信息面板开着时右键跟着面板滑到面板左边，看照片一直显示、看视频跟着控制条（UI-141）；到头时 40% 透明、不能点
    func arrows(_ layout: StageLayout) -> some View {
        // 箭头高度在画面区的中线上（照片和视频的画面区相同，切换时箭头不跳）
        let y = stageCenter(layout).y
        let zoomed = !(model.zoomState?.isFit ?? true)
        let photo = model.failure != nil ? nil : fittedPhotoRect(layout)
        // 幻灯片里没有视频控制条（SL-87），照照片的规则
        let modes = layout.pagerModes(photo: photo, zoomed: zoomed, video: isVideo && model.slideshow == nil)
        return StagePagers(
            size: layout.size, y: y,
            left: .init(x: layout.leftArrowX, mode: modes.left, enabled: model.canGoPrevious),
            right: layout.showsRightPager(zoomed: zoomed)
                ? .init(x: layout.rightArrowX, mode: modes.right, enabled: model.canGoNext) : nil,
            zone: layout.pagerZone(stripShown: stripShown(layout)),
            barVisible: model.floatingBarVisible,
            chromeVisible: arrowsVisible,
            onHoldBar: { model.setFloatingBarHold(.pager, $0) },
            onPrevious: { model.previous() }, onNext: { model.next() })
    }

    // MARK: - 不随自动隐藏的：提示条、信息面板、删除确认

    @ViewBuilder
    func overlays(_ layout: StageLayout) -> some View {
        let size = layout.size
        let toastBottom = model.isGrid ? StageLayout.gridBarBottom + GridInfoBar.height + 16
            : layout.bottomToastOffset(isVideo: isVideo, stripVisible: model.effectiveStripVisible,
                                       barBottom: videoBarBottom(layout))
        // 提示条离窗口顶 65（UI-88）
        let toastTop: CGFloat = layout.fullScreen ? (model.showsTopBar ? menuBarHeight + 65 : 24) : 65
        ZStack(alignment: .top) {
            if showsInfoPanel {
                // 上边离窗口顶 64，矮窗 56（UI-63）
                let top = layout.panelTop(showsTopBar: model.showsTopBar, menuBarHeight: menuBarHeight)
                // 面板浮在上面，但不能盖住缩略图栏和视频控制条：最多到它们上沿再留 12；
                // 缩略图栏关掉、或全屏时底部控件没出现，可以到距底 16。放不下的内容在面板里滚动
                // 图标视图：到底栏上沿（距底 12 + 高 40，UI-73）
                let chromeTop = model.isGrid ? StageLayout.gridBarBottom + GridInfoBar.height
                    : layout.bottomChromeTop(isVideo: isVideo, stripShown: stripShown(layout),
                                             barBottom: videoBarBottom(layout))
                if model.isGrid, model.infoItem == nil {
                    gridSummaryPanel
                        .onHover { model.setHovering("info", $0) }
                        .onDisappear { model.setHovering("info", false) }
                        .padding(.top, top)
                        .padding(.trailing, InfoPanel.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 24)))
                } else if let item = model.infoItem {
                let locked = model.isProtected(item)
                let pair = model.pairSummary(for: item)
                let ratable = RatingFileIO.isRatable(item)
                InfoPanel(
                    item: item,
                    content: model.info,
                    short: layout.short,
                    failed: model.failure != nil,
                    maxHeight: layout.panelBounds(top: top, chromeTop: chromeTop).height,
                    onClose: { model.setInfoVisible(false) },
                    onReveal: { model.revealInfoItem(item) },
                    onCopy: model.copyInfo,
                    onCopyCoordinates: model.copyCoordinates,
                    rating: model.displayRating(for: item),
                    showsRating: ratable,
                    ratingLocation: model.ratingLocationDescription(for: item),
                    canRate: ratable && model.failure == nil && model.folderWritable,
                    onRate: { model.rateInfoItem(item, value: $0) },
                    cameraPreview: model.showingCameraPreview ? model.displayed.map(CameraPreviewNote.make)
                        : model.infoCameraPreviewSize.map { CameraPreviewNote(size: $0, hasOriginalSize: false, isSmall: false) },
                    tags: model.displayedTags(for: item),
                    protected: locked,
                    protectionText: pair?.protectionText,
                    pair: pair,
                    ratingNote: model.ratingMismatch(for: item),
                    // 受保护的照片上悬停不出现 ×（LK7-01）
                    onRemoveTag: !locked ? { tag in
                        if model.infoVisible, model.infoItem == item { model.removeTag(tag.key, from: item) }
                    } : nil,
                    funnels: model.funnels,
                    onFunnel: { model.toggleFunnel($0) },
                    frameTitle: model.infoFrameTitle,
                    onFrame: { model.frameInfoItem(item) }
                )
                .onHover { model.setHovering("info", $0) }
                .onDisappear { model.setHovering("info", false) }
                .padding(.top, top)
                .padding(.trailing, InfoPanel.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 24)))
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
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }

            // 新版本提示（spec U2-01、U2-02）：一次只显示一个卡片，快捷键 / .xmp 卡片优先
            if updater.noticeVisible, model.hint == nil, let release = updater.available {
                UpdateNoticeCard(version: "v" + release.version, current: updater.current.display, narrow: size.width < 760,
                                 onOpen: { updater.showNotes() }, onClose: { updater.dismissNotice() })
                    .onHover { model.setHovering("update", $0) }
                    .padding(.horizontal, size.width < 760 ? 16 : 0)
                    .padding(.top, size.width < 760 ? (layout.fullScreen ? toastTop - 6 : 60) : toastTop)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }
            if updater.checking {
                UpdateCheckingChip().padding(.top, toastTop).transition(.opacity)
            }

            // 提示条画在信息面板上面：窄窗口里居中的提示条可能和面板重叠，不能被盖住
            if let toast = model.toast, toast.bottom {
                // 底部提示条：缩略图栏上方 16
                BottomToastView(toast: toast, onAction: { model.performToastAction($0, of: toast) }, onFocus: { model.toastFocused = $0 })
                    .onHover { model.toastHovered = $0 }
                    .padding(.horizontal, 32)
                    .padding(.bottom, toastBottom)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .transition(.opacity)
                    .id(toast.serial)
            } else if let forward = model.folderSearchChip {
                // 找上一个 / 下一个文件夹超过 0.5 秒：底部带转圈的提示，位置同底部提示条（GO-19，设计稿 523）
                FolderSearchChip(forward: forward)
                    .padding(.bottom, toastBottom)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .transition(.opacity)
            }
            if let toast = model.toast, !toast.bottom {
                // 窗口很窄时提示条两边至少留 24，放不下就截短正文（撤销链接始终完整）
                ToastView(toast: toast, onAction: { model.performToastAction($0, of: toast) }, onFocus: { model.toastFocused = $0 })
                    // 鼠标停在上面时不消失（VA5-82）；第一次遇到同名文件的提示移开后重新计时（PR-267）
                    .onHover { model.toastHovered = $0 }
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
                    .padding(.top, toastTop)
                    .padding(.horizontal, 40)
            }


            // 当场验明超过 0.5 秒：「正在核对… n / N」，在提示条的位置（PR-24）
            if let check = model.pairCheck {
                PairCheckBanner(progress: check)
                    .padding(.top, toastTop)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }
            // 移动、删除、推出前等星级写完：同一条进度条（0.9.1 B2）
            if let wait = model.ratingWait {
                BatchProgressBar(progress: wait, counter: model.ratingWaitCounter) { model.cancelRatingWait() }
                    .padding(.top, toastTop)
            }

            // 批量操作：进度条在顶部栏下面（spec X3-07）
            if let progress = model.batchProgress, progress.visible {
                BatchProgressBar(progress: progress, counter: model.batchCounter) { model.stopBatch() }
                    .padding(.top, toastTop)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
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
            // 打不开的图片：尺寸那一段只写「无法读取」（UI-54、画板 553）
            return DockMeta(name: item.name, dimensions: nil, trailing: "", failed: true,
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
        // 段和段之间是全角空格加中点（UI-54）
        return DockMeta(name: shownFile.name, dimensions: dims, trailing: parts.joined(separator: Look.metaSeparator), failed: false,
                        tag: model.showingCameraPreview ? Self.previewTagText : nil,
                        tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                        locked: model.currentShowsProtected, lockHelp: model.currentProtectionText, liveFormat: liveFormat,
                        keepsTrailing: pair != nil, peek: peek)
    }
}

/// 翻页键的显示方式（v0.8 第六部分接口 D，UI-103、UI-104、UI-106）
enum PagerMode: Equatable, Sendable {
    /// 常驻（画面外留白 ≥ 68，pagerRestRule）
    case always
    /// 靠近这一侧 80 点以内或键盘聚焦才出现（pagerPeek）
    case peek
    /// 视频、留白不够：和视频控制条一起出现、一起淡出（pagerWithVideoBar）
    case followsBar
}

/// 舞台布局规则。平时：照片区上 64、左右 32（边栏停靠时离看图区边 32）、下 132 或 24（UI-52）；
/// 平时信息面板浮在照片上，照片区不变（SB-21；UI-60 的让位 2026-12-19 取消）。
/// 普通铺满窗口（VX-89 至 VX-92）给面板让位。放映（1077）也使用 .fill，但信息浮在画面上，底片和放映条始终居中。
/// 所有数字集中在这里（纯计算，能单独测），RootView 不再自己加减
struct StageLayout {
    let size: CGSize
    let mode: StageMode
    let panelOpen: Bool
    /// v0.8 通栏：看图区离这一层左右两边（StageFrame.contentInset）。边栏停靠时 16（这一层从边栏宽开始，看图区再往里 16）；其余 0
    var stageInset: CGFloat = 0
    /// 整个窗口的宽（停靠时比这一层宽一个边栏）；不给时当作和这一层一样宽（没有停靠的边栏）
    var windowWidth: CGFloat?
    /// 普通浏览为 nil；放映共用这一项来计算画面、底片、控制条和命中范围。
    var slideshowCount: Int?
    var isSlideshow: Bool { slideshowCount != nil }

    /// 全屏特有的处理（菜单栏高度的偏移、缩略图栏用全屏的宽度、顶部栏滑入滑出）仍按这个判断
    var fullScreen: Bool { mode == .fullScreen }
    /// 四周收起（铺满、全屏）：画面四边为 0，顶部栏和缩略图栏要鼠标到边缘才出来
    var edgeless: Bool { mode != .normal }

    /// 翻页键直径（参数表 pagerSize）
    nonisolated static let arrowSize: CGFloat = Look.pagerSize
    /// 铺满时画面右边给信息面板让出的宽度：面板宽 + 面板离窗口右边 + 再留 16（设计稿 infoAvoid）
    nonisolated static let fillPanelAvoid: CGFloat = InfoPanel.trailing + InfoPanel.width + 16
    /// 面板左边剩下的宽度不足这个数时不让，面板盖在画面上（VX-91）
    nonisolated static let fillMinRegion: CGFloat = 320

    /// 窗口矮（UI-52、UI-53、UI-63）
    var short: Bool { size.height < Look.shortWindowHeight }
    /// 照片区下边（缩略图栏显示时）：132，矮窗 116（UI-52）
    var stripBottomInset: CGFloat { short ? Look.photoBottomWithStripShort : Look.photoBottomWithStrip }
    /// 缩略图栏的高、离窗口底（UI-53）：116 / 8；矮窗 102 / 10
    var dockHeight: CGFloat { short ? 102 : 116 }
    var dockBottom: CGFloat { short ? 10 : 8 }
    /// 缩略图栏上沿离窗口底
    var dockTop: CGFloat { dockHeight + dockBottom }

    /// 边栏停靠着（看图区比这一层窄）
    var docked: Bool { stageInset > 0 }
    /// 翻页键离这一层的边（这一层停靠时从边栏右边开始）：16（第三轮细节第 49 条）；全屏照 0.7 的 24（UI-59）
    var edge: CGFloat { fullScreen ? 24 : Look.edgeInset }
    /// 窗口宽不小于这个数时，照片区左右各留 68，翻页键常驻在留白里（UI-138，画板 566 推荐做法）
    nonisolated static let wideGutterMinWindow: CGFloat = 900
    /// 照片区左右留 68（窗口 ≥ 900、平时的布局）
    var wideGutters: Bool { !edgeless && (windowWidth ?? size.width) >= Self.wideGutterMinWindow }
    /// 图片区左右边距（这一层的坐标，停靠时这一层从边栏右边开始）：和面板无关（UI-52）。
    /// 窗口 ≥ 900：16 + 44 + 8 = 68，翻页键放在留白里不压画面（UI-138）；
    /// < 900：照旧，边栏停靠时离看图区边 32（SB-201，离这一层边 48），否则离窗口边 32。铺满、全屏 0
    var imageSideInset: CGFloat {
        if edgeless { return 0 }
        return wideGutters ? Look.pagerRestGutter : Theme.imageInsetSide + stageInset
    }
    /// 缩略图栏的宽（SB-202）：停靠时和看图区一样宽，否则最宽 900（DockGeometry）
    var dockWidth: CGFloat { DockGeometry.width(contentWidth: size.width, stageInset: stageInset, fullScreen: fullScreen) }
    /// 图标视图底栏的宽（SB-204）：停靠时和看图区一样宽，否则最宽 900（图标视图没有全屏的另一套）
    var gridBarWidth: CGFloat { DockGeometry.width(contentWidth: size.width, stageInset: stageInset, fullScreen: false) }
    /// 面板左边的 x
    var panelLeft: CGFloat { size.width - InfoPanel.trailing - InfoPanel.width }
    /// 翻页键中心的 x：左键离这一层左边 16；右键离窗口右边 16，信息面板开着时离面板左边 16（第三轮细节第 49 条，取代 UI-57 的位置）
    var leftArrowX: CGFloat { edge + Self.arrowSize / 2 }
    var rightArrowX: CGFloat { pagerRightEdge - edge - Self.arrowSize / 2 }
    /// 右键靠着的那条边：平时信息面板开着时是面板左边，否则是窗口右边
    var pagerRightEdge: CGFloat { panelOpen && mode == .normal ? panelLeft : size.width }

    /// 翻页键“靠近才出现”的范围（第三轮细节第 51 条），这一层的坐标：标题栏下面到缩略图栏上沿（缩略图栏不在时到底）；
    /// 左边是这一层左边，右边是 pagerRightEdge（信息面板开着时是面板左边）
    func pagerZone(stripShown: Bool) -> StagePagers.Zone {
        StagePagers.Zone(top: fullScreen ? 0 : Theme.titleBarHeight,
                         bottom: stripShown ? size.height - dockTop : size.height,
                         right: pagerRightEdge)
    }

    /// 铺满且画面让开信息面板（VX-89、VX-91）。全屏、平时都不让（VX-92、VX-97）
    var avoidsPanel: Bool {
        mode == .fill && !isSlideshow && panelOpen && size.width - Self.fillPanelAvoid >= Self.fillMinRegion
    }

    /// 接口 C（v0.8 第二轮界面，技术方案第五部分 8.5）：照片区，这一层的坐标（左上角为原点）。丙的卡片按它居中。
    /// 和信息面板开没开无关（SB-21）
    func mediaRect(stripVisible: Bool) -> CGRect {
        let insets = stageInsets(stripVisible: stripVisible, hasCurrent: true)
        return CGRect(x: insets.left, y: insets.top, width: max(0, size.width - insets.left - insets.right),
                      height: max(0, size.height - insets.top - insets.bottom))
    }

    /// 特效画在哪块里。放映时放映机、相机、环幕让开底部的放映条，上下各隔 16；
    /// 放映条自动隐藏时也留着，画面不跳（VA2-24）
    func effectRect(_ effect: ViewingEffect, stripVisible: Bool) -> CGRect {
        let media = mediaRect(stripVisible: stripVisible)
        // 悬影的吊线从窗口顶部垂下，侧片一直延伸到内容区外沿，主片仍与原图同心。相纸本身离放映条足够远。
        if effect == .paper { return mode == .normal ? CGRect(x: 0, y: 0, width: size.width, height: 2 * media.midY) : media }
        guard isSlideshow, effect != .plain else { return media }
        let bottom = 2 * Self.barGap + SlideshowBar.height
        return CGRect(x: media.minX, y: media.minY + Self.barGap, width: media.width,
                      height: max(0, media.height - Self.barGap - bottom))
    }

    /// 画面可以占的区域离窗口四边（给 ImageStage 的 insets）。和「是不是视频」「在不在播」无关（VX-01、VX-08）；
    func stageInsets(stripVisible: Bool, hasCurrent: Bool) -> NSEdgeInsets {
        switch mode {
        case .normal:
            let bottom = stripVisible && hasCurrent ? stripBottomInset : Theme.imageInsetBottomNoStrip
            return NSEdgeInsets(top: Theme.imageInsetTop, left: imageSideInset, bottom: bottom, right: imageSideInset)
        case .fill:
            return NSEdgeInsets(top: 0, left: 0, bottom: 0, right: avoidsPanel ? Self.fillPanelAvoid : 0)
        case .fullScreen:
            return NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        }
    }

    /// 平时的布局里照片放大着时画面只画在这块里（画板 555）：就是照片区（stageInsets 的四边）。
    /// 窗口 ≥ 900 时左右各让出 68，放大的画面不伸进翻页键所在的留白，键常驻也不压画面（UI-138、UI-143）。
    /// 铺满、全屏是整个这一层（四边 0）。放大时能拖到哪也按这块算（ZoomPan.clamp）
    func zoomedClipInsets(stripVisible: Bool, hasCurrent: Bool) -> NSEdgeInsets {
        guard mode == .normal else { return NSEdgeInsets() }
        return stageInsets(stripVisible: stripVisible, hasCurrent: hasCurrent)
    }

    func zoomedClip(stripVisible: Bool, hasCurrent: Bool) -> CGRect {
        Self.rect(size: size, insets: zoomedClipInsets(stripVisible: stripVisible, hasCurrent: hasCurrent))
    }

    /// 这一层去掉四边后的那块（这一层的坐标）
    nonisolated static func rect(size: CGSize, insets: NSEdgeInsets) -> CGRect {
        CGRect(x: insets.left, y: insets.top, width: max(0, size.width - insets.left - insets.right),
               height: max(0, size.height - insets.top - insets.bottom))
    }

    /// 照片适应窗口时在照片区里的位置（这一层的坐标）：按比例放到最大，不放大超过 100%（allowsUpscale 除外），居中。
    /// 环境光和翻页键的常驻 / 靠近才出现都按它算，不依赖大图区回报的位置（放大、拖动时不跟着跑）
    nonisolated static func fittedRect(pixelSize: CGSize, in area: CGRect, allowsUpscale: Bool) -> CGRect {
        guard pixelSize.width > 0, pixelSize.height > 0, area.width > 0, area.height > 0 else { return .zero }
        var s = min(area.width / pixelSize.width, area.height / pixelSize.height)
        if !allowsUpscale { s = min(s, 1) }
        let w = pixelSize.width * s, h = pixelSize.height * s
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    /// 翻页键是常驻还是靠近才出现（参数表 pagerRestRule）：照片外留白 ≥ 16 + 44 + 8 = 68 时常驻。
    /// photo 为 nil（打不开、还没出画面）时常驻；zoomed 时窗口 ≥ 900 两边常驻（UI-143），< 900 两边都靠近才出现（UI-144）
    func pagerRests(photo: CGRect?, zoomed: Bool) -> (left: Bool, right: Bool) {
        if zoomed { return (zoomedPagersRest, zoomedPagersRest) }
        guard let photo, photo.width > 0 else { return (true, true) }
        let need = Look.pagerRestGutter - 0.5
        return (photo.minX >= need, pagerRightEdge - photo.maxX >= need)
    }

    /// 接口 D（v0.8 第六部分，技术方案 3.10、10.6）：一侧翻页键用哪种显示方式。margin 是画面到这一侧那条边的留白。
    /// 留白 ≥ 68 常驻；不够时靠近才出现，照片和视频一样（UI-140，2026-12-20 起视频不再跟着控制条）。
    /// 铺满、全屏的键另有显隐规则（VX-22、UI-59），照旧
    func pagerMode(margin: CGFloat) -> PagerMode {
        margin >= Look.pagerRestGutter - 0.5 ? .always : .peek
    }

    /// 照片放大着时两个键常驻（UI-143）：平时的布局、窗口 ≥ 900。这时照片区左右各留 68，放大的画面只画在照片区里
    /// （RootView.stageClip 按 stageInsets 裁），键在留白里不压画面。窗口 < 900、铺满、全屏照旧靠近才出现（UI-144、UI-142）。
    /// 开着信息面板时右键不画（showsRightPager），左键照这一条
    var zoomedPagersRest: Bool { wideGutters }

    /// 两侧各用哪种显示方式。photo 是画面适应窗口时的位置（视频是视频画面），nil（打不开、还没出画面）时两边常驻；
    /// 照片放大着：窗口 ≥ 900 两边常驻（UI-143），否则两边都靠近才出现（UI-144，画板 555）；视频不放大。
    /// 窗口宽度跨过 900 时 SwiftUI 重新算这里，键跟着换规则，不用再动鼠标（UI-145）。
    /// 信息面板开着时（平时的布局）右键靠在面板左边、压在画面上：看照片一直显示，看视频跟着控制条一起出现、淡出（UI-141）
    func pagerModes(photo: CGRect?, zoomed: Bool, video: Bool) -> (left: PagerMode, right: PagerMode) {
        if zoomed && !video { return zoomedPagersRest ? (.always, .always) : (.peek, .peek) }
        guard let photo, photo.width > 0 else { return (.always, .always) }
        let left = pagerMode(margin: photo.minX)
        var right = pagerMode(margin: pagerRightEdge - photo.maxX)
        if right == .peek && panelOpen && mode == .normal { right = video ? .followsBar : .always }
        return (left, right)
    }

    /// 右键显不显示：信息面板开着时，放大着（或铺满、全屏）不显示（UI-57 照旧，第三轮细节第 54 条）
    func showsRightPager(zoomed: Bool) -> Bool {
        !(panelOpen && (zoomed || mode != .normal))
    }

    /// 切换视图的过渡图在画廊那一端的画面区（VX-88）：铺满时按 G 回图标视图，开关在那一刻已经关掉，
    /// 但画面还在铺满的位置上，过渡图要从铺满的画面区起飞；其余照当前形态
    /// 回网格时边栏已恢复，铺满时的原图仍要按整个窗口计算，再换算到当前内容层。
    func viewSwitchGalleryArea(toGrid: Bool, fromFill: Bool, stripVisible: Bool) -> CGRect {
        let width = toGrid && fromFill ? (windowWidth ?? size.width) : size.width
        let insets = viewSwitchGalleryInsets(toGrid: toGrid, fromFill: fromFill, stripVisible: stripVisible)
        return ViewSwitchGeometry.galleryArea(size: CGSize(width: width, height: size.height), insets: insets)
            .offsetBy(dx: size.width - width, dy: 0)
    }

    func viewSwitchGalleryInsets(toGrid: Bool, fromFill: Bool, stripVisible: Bool) -> NSEdgeInsets {
        let mode: StageMode = toGrid && fromFill ? .fill : self.mode
        let width = toGrid && fromFill ? (windowWidth ?? size.width) : size.width
        return StageLayout(size: CGSize(width: width, height: size.height), mode: mode, panelOpen: panelOpen,
                           stageInset: stageInset, windowWidth: windowWidth, slideshowCount: slideshowCount)
            .stageInsets(stripVisible: stripVisible, hasCurrent: true)
    }

    /// 控制条（视频的、幻灯片的）和提示在哪块区域里水平居中：平时和全屏是整个窗口；
    /// 铺满且让开面板时是面板左边那块（VX-89）
    var barRegion: (minX: CGFloat, width: CGFloat) {
        avoidsPanel ? (0, size.width - Self.fillPanelAvoid) : (0, size.width)
    }

    /// 底片浮在固定播放条上方。绘制、右键与滚轮统一用窗口左上角为原点。
    static let presentationStripGap: CGFloat = 12
    static var presentationStripBottom: CGFloat { barGap + SlideshowBar.height + presentationStripGap }
    static var presentationStripTop: CGFloat { presentationStripBottom + StripMetrics.presentation.railHeight }

    var presentationStrip: CGRect {
        guard let count = slideshowCount, count > 0 else { return .zero }
        let metrics = StripMetrics.presentation
        let content = CGFloat(count) * (metrics.thumb.width + metrics.spacing) - metrics.spacing + 2 * metrics.sidePadding
        let width = min(max(0, size.width - 32), content)
        return CGRect(x: (size.width - width) / 2, y: size.height - Self.presentationStripTop,
                      width: width, height: metrics.railHeight)
    }

    var slideshowWidth: CGFloat {
        max(0, size.width - (size.width < 680 ? 32 : 64))
    }

    /// 放映条按内容定宽。未测得宽度或控件隐藏时，不占用视频条原来的热区。
    func presentationBar(width: CGFloat?) -> CGRect {
        guard let width, width > 0 else { return .zero }
        return CGRect(x: (size.width - width) / 2, y: size.height - Self.barGap - SlideshowBar.height,
                      width: width, height: SlideshowBar.height)
    }

    /// 控制条宽：最多 640，区域宽 − 64（VX-04、VX-89）
    /// v0.8 第二轮界面 UI-89：取 640 和“看图区宽 − 40”中小的那个（看图区：停靠时这一层左右各去掉 16；铺满让位时是面板左边那块）
    var floatingBarWidth: CGFloat { max(0, min(Theme.videoBarWidth, barRegion.width - 2 * stageInset - 40)) }
    /// 控制条的高：不到 378 宽折成两排时 70，否则 46（UI-89，同 VideoControlBar.height）
    var floatingBarHeight: CGFloat {
        floatingBarWidth < Look.videoBarTwoRowsBelow ? Look.videoBarTwoRowHeight : Theme.videoBarHeight
    }

    /// 控制条中心的 x（按窗口算、不按画面算，VX-02）
    var floatingBarCenterX: CGFloat { barRegion.minX + barRegion.width / 2 }

    /// 控制条底边离窗口底边（VX-03、VX-67、VX-69）。
    /// stripShown = 缩略图栏此刻真的在屏幕上：平时看 stripVisible（自动隐藏控件藏起它时仍算在，控制条不跟着掉）；
    /// 铺满 / 全屏看 stripVisible && 底部边缘叫出来了（T 收起时永远为假，控制条留在 16）
    /// v0.8 第二轮界面 UI-89、画板 552：离照片区下边 16（设计稿 video.css：控制条在画面区里 bottom 16）。
    /// 平时缩略图栏显示时 132 + 16 = 148（矮窗 116 + 16 = 132），T 收起时 24 + 16 = 40；铺满、全屏 16，浮出缩略图栏时同平时
    static func floatingBarBottom(mode: StageMode, stripShown: Bool, short: Bool = false) -> CGFloat {
        if stripShown { return (short ? Look.photoBottomWithStripShort : Look.photoBottomWithStrip) + barGap }
        return mode == .normal ? Theme.imageInsetBottomNoStrip + barGap : barGap
    }

    /// 控制条离照片区下边（UI-89）
    nonisolated static let barGap: CGFloat = 16
    /// 图标视图底栏离窗口底（UI-73）
    nonisolated static let gridBarBottom: CGFloat = 12

    /// 画面区中心（大播放钮的位置）
    func stageCenter(stripVisible: Bool, hasCurrent: Bool) -> CGPoint {
        let i = stageInsets(stripVisible: stripVisible, hasCurrent: hasCurrent)
        return CGPoint(x: i.left + (size.width - i.left - i.right) / 2, y: i.top + (size.height - i.top - i.bottom) / 2)
    }

    /// 底部控件（缩略图栏、视频控制条）上沿离窗口底边的距离；都没有时是 0。
    /// stripShown 同 floatingBarBottom；barBottom 是控制条此刻的底边距。铺满且让开面板时控制条在面板左边，不算
    func bottomChromeTop(isVideo: Bool, stripShown: Bool, barBottom: CGFloat) -> CGFloat {
        if isSlideshow { return stripShown ? Self.presentationStripTop : Self.barGap + SlideshowBar.height }
        let dock = stripShown ? stripBottomInset : 0
        let bar = isVideo && !avoidsPanel ? barBottom + floatingBarHeight : 0
        return max(dock, bar)
    }

    /// 底部提示条（存当前画面等）底边离窗口底边（VX-33、VT-39）：视频上在控制条上方 12
    /// （平时 202、T 收起 94、铺满 74、缩略图栏浮出来时 202），控制条淡没淡出都是这里；照片上照 0.6（缩略图栏上方 16，否则 40）
    func bottomToastOffset(isVideo: Bool, stripVisible: Bool, barBottom: CGFloat) -> CGFloat {
        if isSlideshow { return bottomChromeTop(isVideo: isVideo, stripShown: stripVisible, barBottom: barBottom) + 12 }
        if isVideo { return barBottom + floatingBarHeight + 12 }
        return stripVisible && !edgeless ? stripBottomInset + 16 : 40
    }

    /// 信息面板底边离窗口底边至少多少：在底部控件上面留 12；没有底部控件时距底 16
    static func panelBottomMargin(chromeTop: CGFloat) -> CGFloat {
        chromeTop > 0 ? chromeTop + 12 : 16
    }

    func panelTop(showsTopBar: Bool, menuBarHeight: CGFloat) -> CGFloat {
        let top = short ? InfoPanel.topShort : InfoPanel.top
        return fullScreen ? (showsTopBar ? menuBarHeight + top : 16) : top
    }

    /// 面板最大可用区域。底部留给底片和放映条，右键也按同一边界判断。
    func panelBounds(top: CGFloat, chromeTop: CGFloat) -> CGRect {
        CGRect(x: size.width - InfoPanel.trailing - InfoPanel.width, y: top, width: InfoPanel.width,
               height: max(160, size.height - top - Self.panelBottomMargin(chromeTop: chromeTop)))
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
                        stripShown: Bool, topShown: Bool, infoVisible: Bool, stageInset: CGFloat = 0,
                        slideshowCount: Int? = nil, slideshowBarWidth: CGFloat? = nil) -> Bool {
        guard x >= 0, x <= size.width, yFromTop >= 0, yFromTop <= size.height else { return false }
        if let slideshowCount {
            let layout = StageLayout(size: size, mode: mode, panelOpen: infoVisible, stageInset: stageInset,
                                     slideshowCount: slideshowCount)
            let point = CGPoint(x: x, y: yFromTop)
            if stripShown, layout.presentationStrip.contains(point) { return false }
            if layout.presentationBar(width: slideshowBarWidth).contains(point) { return false }
            guard infoVisible else { return true }
            let top = layout.panelTop(showsTopBar: false, menuBarHeight: 0)
            let chromeTop = layout.bottomChromeTop(isVideo: false, stripShown: stripShown, barBottom: StageLayout.barGap)
            return !layout.panelBounds(top: top, chromeTop: chromeTop).contains(point)
        }
        let fullScreen = mode == .fullScreen
        // 顶部栏
        if !fullScreen, topShown, yFromTop < Theme.titleBarHeight { return false }
        // 缩略图栏（它自己的缩略图各有右键，spec M2）
        if stripShown {
            let dockWidth = DockGeometry.width(contentWidth: size.width, stageInset: stageInset, fullScreen: fullScreen)
            let inDockX = abs(x - size.width / 2) <= dockWidth / 2
            let dockTop = StageLayout(size: size, mode: mode, panelOpen: false).dockTop
            if inDockX, yFromTop > size.height - dockTop { return false }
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
    /// barWidth：放映控制条按内容定宽，由它报上来（TW-25）。普通视频用 layout.floatingBarWidth。
    static func wheelTarget(x: CGFloat, yFromTop: CGFloat, layout: StageLayout,
                            dockShown: Bool, stripVisible: Bool, barShown: Bool, barWidth: CGFloat? = nil) -> WheelTarget {
        let size = layout.size
        guard x >= 0, x <= size.width, yFromTop >= 0, yFromTop <= size.height else { return .stage }
        if layout.isSlideshow {
            let point = CGPoint(x: x, y: yFromTop)
            if stripVisible, layout.presentationStrip.contains(point) { return .strip }
            if barShown, layout.presentationBar(width: barWidth).contains(point) { return .floatingBar }
            return .stage
        }
        let stripShown = stripVisible && dockShown
        let fromBottom = size.height - yFromTop
        // 控制条：整条（按钮、音量都算）
        if barShown {
            let bottom = StageLayout.floatingBarBottom(mode: layout.mode, stripShown: stripShown, short: layout.short)
            if abs(x - layout.floatingBarCenterX) <= layout.floatingBarWidth / 2,
               fromBottom >= bottom, fromBottom <= bottom + layout.floatingBarHeight {
                return .floatingBar
            }
        }
        // 缩略图栏（信息行在里面，TW-01）：和 isStage 用同一条线
        if stripShown {
            let dockWidth = layout.dockWidth
            if abs(x - size.width / 2) <= dockWidth / 2, yFromTop > size.height - layout.dockTop { return .strip }
        }
        return .stage
    }
}

/// 窗口底色（VP-25）。RootView 在“环境光背景”开着、没有当前项、出错时画它，其余是 Theme.stage。
/// 氛围本身不在这里画：画廊视图里看照片、视频时由 AmbientBackdrop 铺在看图那一层（UI-128，停靠时不进边栏）。
/// image、id 不再用，签名照旧（RootView.body 不改）
struct AmbientBackground: View {
    let image: CGImage?
    let id: URL?

    var body: some View {
        (ShotHooks.ambientOff ? Look.stageBackgroundAmbientOff : Look.stageBackground)
            .allowsHitTesting(false)
    }
}

/// 氛围（UI-128、UI-129，就是 0.7 的 AmbientBackground）：96 像素宽的模糊小图按比例填满这一层 1.36 倍的框、居中，
/// 超出的裁掉；上面一层暗角。换文件 0.5 秒淡入淡出（减弱动态效果 0.15 秒）。位置只看这一层，不跟照片走
struct AmbientBackdrop: View {
    let image: CGImage?
    let id: URL?
    @ViewerReduceMotion private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: size.width * Look.ambientOverscan, height: size.height * Look.ambientOverscan)
                        .position(x: size.width / 2, y: size.height / 2)
                        .id(id)
                        .transition(.opacity)
                    // 暗角：radial-gradient(120% 90% at 50% 45%, 透明 40%, 黑 50% 100%)
                    let vignette = Self.vignetteFrame(size)
                    EllipticalGradient(
                        stops: [.init(color: .clear, location: Look.ambientVignetteClearUntil),
                                .init(color: .black.opacity(Look.ambientVignetteEdge), location: 1)],
                        center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5
                    )
                    .frame(width: vignette.width, height: vignette.height)
                    .position(x: vignette.midX, y: vignette.midY)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .animation(.easeInOut(duration: reduceMotion ? Look.ambientFadeReduced : Look.ambientFade), value: id)
        }
        .allowsHitTesting(false)
    }

    /// 小图填满的框（这一层的坐标）：宽高各 1.36 倍，中心在这一层中心
    nonisolated static func imageFrame(_ size: CGSize) -> CGRect {
        let w = size.width * Look.ambientOverscan, h = size.height * Look.ambientOverscan
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// 暗角椭圆外接的框：横半径 = 宽 × 1.2、纵半径 = 高 × 0.9，中心在横向 50%、纵向 45%
    nonisolated static func vignetteFrame(_ size: CGSize) -> CGRect {
        let w = size.width * Look.ambientVignetteRadius.width * 2, h = size.height * Look.ambientVignetteRadius.height * 2
        return CGRect(x: size.width / 2 - w / 2, y: size.height * Look.ambientVignetteCenterY - h / 2, width: w, height: h)
    }
}

/// 标题栏、缩略图栏后面压暗的两层（UI-130）：#0E0F10 竖向渐变，按离窗口边的点数给不透明度；
/// 跟着标题栏、缩略图栏一起淡入淡出（收起缩略图栏、自动隐藏控件时）
struct AmbientScrims: View {
    let size: CGSize
    let top: Bool
    let bottom: Bool

    var body: some View {
        let topHeight = Look.topScrim.last?.offset ?? 0
        let bottomHeight = Look.bottomScrim.last?.offset ?? 0
        ZStack(alignment: .topLeading) {
            LinearGradient(stops: Self.gradientStops(Look.topScrim, fromTop: true), startPoint: .top, endPoint: .bottom)
                .frame(width: size.width, height: topHeight)
                .opacity(top ? 1 : 0)
            LinearGradient(stops: Self.gradientStops(Look.bottomScrim, fromTop: false), startPoint: .top, endPoint: .bottom)
                .frame(width: size.width, height: bottomHeight)
                .offset(y: size.height - bottomHeight)
                .opacity(bottom ? 1 : 0)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.25), value: top)
        .animation(.easeInOut(duration: 0.25), value: bottom)
    }

    /// 换成 SwiftUI 的渐变点（从上往下 0–1）。上面那层从窗口顶往下排；下面那层离底的点数反过来排
    nonisolated static func gradientStops(_ stops: [Look.ScrimStop], fromTop: Bool) -> [Gradient.Stop] {
        let height = max(stops.last?.offset ?? 1, 1)
        let ordered = fromTop ? stops : stops.reversed()
        return ordered.map {
            Gradient.Stop(color: Look.scrimColor.opacity($0.opacity), location: fromTop ? $0.offset / height : 1 - $0.offset / height)
        }
    }
}
