import AppKit
import SwiftUI

/// 主窗口：深色舞台 + 环境光 + 大图 + 浮在上面的玻璃控件
struct RootView: View {
    @State private var model = BrowserModel.shared
    @State private var window: NSWindow?
    @State private var monitors = EventMonitors()
    /// 筛选面板打开时的左缘（打开期间固定）
    @State private var panelAnchor: CGFloat?
    @State private var panelSettled = false
    /// 鼠标停在筛选按钮上（小叉以外）：摘要没写全时出条件列表（v0.7 FL-75）
    @State private var hoveringFilterButton = ShotHooks.filterHover
    /// 正在拖入文件：遮罩上的说明
    @State private var drop: DropSummary?
    /// 顶部栏控件的实测宽度（中英文不同），决定收缩到哪一档
    @State private var barWidths = TopBarWidths()
    /// 图标视图里计数和工具组的实测宽度
    @State private var gridCounterWidth: CGFloat = 96
    @State private var gridCounterShortWidth: CGFloat = 60
    @State private var gridToolsWidth: CGFloat = 70
    @State private var updater = UpdateChecker.shared
    /// 系统「减弱动态效果」：视图切换只淡入淡出（spec V2-03）
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let full = geo.size
            // 边栏停靠时看图区那一层只占边栏右边（v0.8 SB-05、SB-196）：背景铺满整个窗口，其余按剩下的宽度排，用 padding 推到右边；
            // 看图区在这一层里再往里各缩 16（StageFrame），照片、箭头、缩略图栏、格子从它取位置。标题栏横贯整个窗口，
            // 左上角一组单独一层（TitleBarLeadingGroup），右边的标题、中间一组、右边一组在这一层里按看图区摆
            let presentation = model.sidebarPresentation
            let stageFrame = StageFrame.make(windowWidth: full.width, presentation: presentation)
            let inset = stageFrame.contentMinX
            let size = CGSize(width: max(0, full.width - inset), height: full.height)
            let layout = StageLayout(size: size, mode: model.stageMode, panelOpen: showsInfoPanel, stageInset: stageFrame.contentInset)
            ZStack(alignment: .topLeading) {
            // 背景：铺满整个窗口（边栏下面也是同一片环境光）
            ZStack {
              if model.isGrid {
                // 图标视图：纯色背景，不用环境光（spec V1-09）
                GridStage.background
              } else {
                Theme.stage
                // 出错时没有可用的图片颜色：用设计稿“无法打开”画板的青绿环境光
                // 设置里关掉“环境光背景”时，看图只用纯黑舞台；欢迎、出错等卡片仍用设计稿的渐变
                if model.settings.ambientBackground || model.current == nil || model.failure != nil {
                    AmbientBackground(image: model.failure == nil ? model.ambient : nil,
                                      id: model.failure == nil ? model.ambientItemURL : nil)
                }
                // 编辑中：背景在环境光上再盖 32% 黑（设计稿 edit 02）
                if model.edit != nil {
                    Color.black.opacity(0.32).allowsHitTesting(false).transition(.opacity)
                }
              }
            }
            .frame(width: full.width, height: full.height)
            ZStack {
              if model.isGrid {
                gridStage(layout)
                    .transition(.opacity)
              } else {
                stage(layout)
                liveBadgeLayer(layout)
                popupCatcher(size)
                if let session = model.edit {
                    editControls(session, layout: layout)
                } else {
                    stageControls(layout)
                }
              }
                // 视图切换的过渡图：在两个视图上面、顶部栏下面（spec V2-03）
                if let t = activeViewSwitch, let rects = viewSwitchRects(t, layout) {
                    ViewSwitchOverlay(image: t.image, from: rects.from, to: rects.to) { model.viewSwitchLanded(t.serial) }
                        .frame(width: size.width, height: size.height)
                        .id(t.serial)
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
                topBar(layout)
                cards(size, docked: stageFrame.docked)
                overlays(layout)
                updateSheet(size)
                // 筛选面板画在提示卡片、提示条上面（spec R5-06）
                if model.filterPanelOpen && model.hasOpenedFolder && topVisible {
                    let widths = effectiveBarWidths(size)
                    let tier = TopBarTier.choose(width: size.width, widths: widths,
                                                 hasZoom: showsZoomControl && model.zoomState != nil)
                    filterPanel(size: size, tier: tier, widths: widths)
                        .offset(y: layout.fullScreen ? menuBarHeight : 0)
                } else if hoveringFilterButton && model.hasOpenedFolder && topVisible {
                    conditionList(size: size)
                        .offset(y: layout.fullScreen ? menuBarHeight : 0)
                }
            }
            .frame(width: size.width, height: size.height)
            .padding(.leading, inset)
            // 边栏（停靠、或自动收起时临时浮出）：画在看图区上面，拖入遮罩、速查表下面
            sidebarLayer(presentation, size: full)
            // 边栏停靠时，标题栏里边栏玻璃上方那一段也能拖窗口、双击照系统设置（SB-205）
            if presentation.docked && model.edit == nil {
                WindowDragStrip()
                    .frame(width: inset, height: Theme.sidebarGlassTop)
                    .allowsHitTesting(topVisible)
            }
            // 标题栏左上角一组（红绿灯、边栏按钮、视图切换，SB-195）：位置写死，开关边栏都不动；
            // 画在边栏和临时浮出的暗层上面，看得见、点得到（SB-45）
            titleBarLeadingGroup(layout, window: full)
            // 快捷键速查（KH1）：盖住顶部栏、卡片、提示条、筛选面板和边栏，在整个窗口里居中，栏数按整个窗口的宽算
            // （v0.8 画板 508：边栏开着时压暗也盖住边栏）；在拖入遮罩下面。
            // 出现和消失 0.12 秒淡入淡出，只作用在这一层；减弱动态效果时不动画
            ZStack {
                if model.cheatSheetOpen {
                    CheatSheetLayer(size: full) { model.closeCheatSheet() }
                        .transition(.opacity)
                }
            }
            .frame(width: full.width, height: full.height)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: model.cheatSheetOpen)
            // 新建文件夹的对话框和失败提示框：盖住整个窗口，包括边栏（v0.8 NF-06、画板 525、526）
            folderDialogLayer(full)
            ZStack {
                if let drop {
                    DropOverlay(summary: drop)
                }
            }
            .frame(width: full.width, height: full.height)
            }
            .frame(width: full.width, height: full.height)
            .onAppear { model.sidebarLayoutChanged(windowWidth: full.width) }
            .onChange(of: full.width) { _, w in model.sidebarLayoutChanged(windowWidth: w) }
            // 玻璃悬停提示（小漏斗、实况标记、临时看 RAW）画在最上层，按整个窗口算位置、不出窗口边（GlassTip.swift）
            .glassTipLayer()
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .background(WindowAccessor(onWindow: {
            window = $0
            KeyRouter.shared.mainWindow = $0
            model.attach(window: $0)
            // 打开窗口时就是铺满的（VX-27）：顶部栏没出来，红绿灯也先藏着
            if model.stageMode == .fill { setTrafficLights(visible: topVisible) }
        }, onMouseExited: { model.edgeMouseExited() },
           trafficLightLeft: TopBarTier.barLeading))
        .onAppear {
            monitors.install(model: model, window: { window })
            // 边栏：列卷、检查收藏、在后台重读展开过的层（受保护位置一律不碰，SB-91、SB-92）
            model.sidebar.start()
            // 截图参数 `--shot-sidebar=hidden`：边栏收起（会记进 --defaults-suite 指定的独立设置域）
            if ShotHooks.sidebar == "hidden" { model.sidebar.userWantsVisible = false }
            if ShotHooks.sidebar == "overlay" {
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    model.sidebar.overlayOpen = true
                }
            }
            // 打开窗口时铺满的开关已经是开的：出 2 秒短提示（VX-40）
            model.fillWindowOpened()
            if ShotHooks.openSettings { SettingsWindow.shared.show() }
            ShotRunner.keys()
            ShotRunner.seedFavorites(model: model)
            if let path = ShotHooks.dropPath { drop = DropSummary.describe(URL(fileURLWithPath: path)) }
            ShotRunner.run(model: model)
        }
        .onDisappear { monitors.remove() }
        .onChange(of: model.current != nil) { _, has in if has { model.checkRestoredFillHint() } }
        // 红绿灯跟着顶部栏：铺满时顶部栏没出来，红绿灯也藏着（VX-22）
        .onChange(of: topVisible) { _, visible in setTrafficLights(visible: visible) }
        // 钉住顶部栏、缩略图栏的面板关掉了：鼠标不在感应区里的立刻收回（VX-66）
        .onChange(of: model.edgeTopPinned) { model.edgePinsChanged() }
        .onChange(of: model.edgeBottomPinned) { model.edgePinsChanged() }
        // 确认框、批量框、更新说明一类盖在窗口上的东西出现：光标立刻回来；关掉后控制条重新计时（VX-19）
        .onChange(of: model.floatingBarOverlayOpen) { _, open in
            if open { NSCursor.setHiddenUntilMouseMoves(false) } else { model.noteFloatingBarActivity() }
        }
        // 速查表开着时出现了确认框、更新说明等模态层：表让开，不压在框上面（技术方案第五部分 3.7）
        .onChange(of: model.sidebarPresentation.state) { model.sidebarLayoutChanged(windowWidth: model.sidebar.windowWidth) }
        .onChange(of: model.cheatSheetBlocked) { _, blocked in if blocked { model.closeCheatSheet() } }
        // 过渡图落位、目标视图里那一张也出来了：拿掉过渡图
        .onChange(of: model.viewSwitchCanFinish) { _, done in if done { model.endViewSwitch() } }
        // 全屏时红绿灯由系统跟着菜单栏一起显示，要先恢复成不透明
        .onChange(of: model.isFullScreen) { _, fullScreen in
            setTrafficLights(visible: fullScreen || topVisible)
        }
        // 改了自动隐藏或延迟：先把控件显示出来，按新设置重新计时
        .onChange(of: model.settings.autoHideControls) { model.noteMouseActivity() }
        .onChange(of: model.settings.hideDelay) { model.noteMouseActivity() }
        // SwiftUI 生命周期下，访达“打开方式”、拖到程序坞图标、`open -a` 的文件都走这里
        .onOpenURL { model.open($0) }
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onDrop(of: [.fileURL], delegate: FileDropDelegate(summary: $drop) { model.open($0) })
    }

    /// 图标视图里没有选中、多选时面板也能开（spec V10-04、V10-05）
    private var showsInfoPanel: Bool {
        model.infoVisible && model.edit == nil && (model.current != nil || (model.isGrid && model.hasOpenedFolder))
    }

    /// 视图切换控件：打开了文件夹才有（spec V2-04）；窗口窄时缩成一个按钮。
    /// 窄不窄按看图区宽（边栏停靠时）或窗口宽（不停靠时）判断，和 0.7 一样（技术方案第四部分第 5 节）
    private func switchWidth(_ size: CGSize) -> CGFloat {
        model.hasOpenedFolder ? ViewSwitch.width(single: switchIsSingle(size)) : 0
    }

    /// size 是看图区那一层的大小；看图区比它左右各窄 contentInset
    private func switchIsSingle(_ size: CGSize) -> Bool {
        size.width - 2 * model.stageContentInset < ViewSwitch.narrowBelow
    }


    // MARK: - 编辑模式（spec 21）

    /// 窄窗口（< 800）：标题隐藏、缩放只留百分比、工具条去掉「比例」字样和「复原」
    private func editNarrow(_ size: CGSize) -> Bool { size.width < 800 }

    /// 编辑中图片区：上 76、下 92（窄窗 84）、左右 56（窄窗 40）
    private func editInsets(_ size: CGSize) -> NSEdgeInsets {
        let narrow = editNarrow(size)
        // 拉直的刻度尺开着时，图片区下边让到 150（设计稿 96、97）
        let bottom: CGFloat = model.edit?.straightenOpen == true ? 150 : (narrow ? 84 : 92)
        return NSEdgeInsets(top: 76, left: narrow ? 40 : 56, bottom: bottom, right: narrow ? 40 : 56)
    }

    /// 编辑中的裁切框设置（含拉直角度、拖刻度尺时的密参考线）
    private var editCropConfig: CropOverlayView.Config? {
        model.edit.map { .init(editedSize: $0.editedSize, crop: $0.crop, ratio: $0.ratioValue,
                               angle: $0.angle, fineGrid: $0.straightening) }
    }

    /// 菜单、面板开着时：点别处关掉
    @ViewBuilder
    private func popupCatcher(_ size: CGSize) -> some View {
        if model.edit?.anyPopupOpen == true || model.rotationMenuOpen || model.speedMenuOpen {
            Color.black.opacity(0.001)
                .frame(width: size.width, height: size.height)
                .onTapGesture {
                    model.edit?.closePopups()
                    model.rotationMenuOpen = false
                    model.closeSpeedMenu()   // 倍速菜单：点外面关掉，不改速度（VT-04）
                }
        }
    }

    /// 底部编辑工具条，占原缩略图栏的位置（距底 20）；拉直的刻度尺在它上方 10（spec E6-02）
    private func editControls(_ session: EditSession, layout: StageLayout) -> some View {
        let narrow = editNarrow(layout.size)
        return VStack(spacing: 10) {
            if session.straightenOpen {
                StraightenRuler(session: session, width: narrow ? 340 : 440)
                    .transition(.opacity)
            }
            EditToolbar(session: session, narrow: narrow) { model.rotate($0) }
        }
            .padding(.bottom, 20)
            .frame(width: layout.size.width, height: layout.size.height, alignment: .bottom)
    }

    /// 编辑中的提示框：替换确认、保存失败
    @ViewBuilder
    private func editAlerts(_ size: CGSize) -> some View {
        if let session = model.edit {
            if session.confirmReplace {
                EditAlert(symbol: "photo", title: String(localized: "替换原图？"),
                          message: String(localized: "编辑后的图片会存成“\(session.item.name)”。\n原图移到废纸篓，按 ⌘Z 可以找回。",
                                          comment: "替换原图确认框；%@ 是原文件名"),
                          secondary: String(localized: "取消"), primary: String(localized: "替换"),
                          onSecondary: { session.confirmReplace = false }, onPrimary: { model.confirmReplace() })
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            } else if let failure = session.failure {
                EditAlert(symbol: "exclamationmark.triangle", symbolColor: Theme.yellow, title: String(localized: "没能保存"),
                          message: failure.message + "\n" + String(localized: "原图没有任何改动，编辑也还在。"),
                          secondary: String(localized: "存到其他位置…"), primary: String(localized: "好"),
                          onSecondary: { model.saveEditElsewhere() }, onPrimary: { session.failure = nil })
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - 大图

    private func stage(_ layout: StageLayout) -> some View {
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
    private func liveBadgeLayer(_ layout: StageLayout) -> some View {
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
    private func galleryInsets(_ layout: StageLayout) -> NSEdgeInsets {
        layout.stageInsets(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    // MARK: - 视图切换动画（spec V2-03）

    /// 要画的过渡图；减弱动态效果时没有
    private var activeViewSwitch: ViewSwitchTransition? { reduceMotion ? nil : model.viewSwitch }

    /// 过渡图的起点和终点。算不出来（那一张不在列表里、矩形不在窗口里）时为 nil，这次只淡入淡出
    private func viewSwitchRects(_ t: ViewSwitchTransition, _ layout: StageLayout) -> (from: CGRect, to: CGRect)? {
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
    private func hidesStageForSwitch(_ layout: StageLayout) -> Bool {
        guard let t = activeViewSwitch, !t.toGrid, model.edit == nil else { return false }
        return viewSwitchRects(t, layout) != nil
    }

    /// 回图标视图的过渡图还在飞：那一格先不画缩略图
    private func gridHiddenThumbnail(_ layout: StageLayout) -> URL? {
        guard let t = activeViewSwitch, t.toGrid, viewSwitchRects(t, layout) != nil else { return nil }
        return t.url
    }

    /// 当前是能播放的视频（出错的不算）
    private var isVideo: Bool { model.current?.kind == .video && model.failure == nil }

    /// 缩略图栏此刻真的在屏幕上（StageLayout.floatingBarBottom 的 stripShown）
    private func stripShown(_ layout: StageLayout) -> Bool {
        layout.edgeless ? model.stripVisible && model.edgeBottomRevealed : model.stripVisible
    }

    /// 视频控制条底边离窗口底边：144 / 36 / 16（VX-03）
    private func videoBarBottom(_ layout: StageLayout) -> CGFloat {
        StageLayout.floatingBarBottom(mode: layout.mode, stripShown: stripShown(layout))
    }

    /// 播放器画面盖在当前视频的静帧上
    private var showsVideoLayer: Bool {
        isVideo && model.video.item != nil && model.video.item == model.displayedItem
    }

    private var stageContent: ImageStageView.Content? {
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
    private var showsVideoGlyph: Bool {
        isVideo && model.displayedItem == model.current && model.displayed != nil && !model.video.isPlaying
    }

    /// 画面区的中心（大播放钮）
    private func stageCenter(_ layout: StageLayout) -> CGPoint {
        layout.stageCenter(stripVisible: model.stripVisible, hasCurrent: model.current != nil)
    }

    // MARK: - 控件显示规则

    /// 顶部一排：窗口里随自动隐藏；全屏时鼠标碰到顶边才出现；
    /// 铺满时鼠标进入顶部 56 才出现，被筛选面板等钉住时不收回，不看「自动隐藏控件」（VX-63、VX-66、VX-70）
    private var topVisible: Bool {
        if model.edit != nil { return true }   // 编辑中顶部栏一直在
        switch model.stageMode {
        case .normal: return model.chromeVisible
        case .fill: return model.edgeTopRevealed || model.edgeTopPinned
        case .fullScreen: return model.edgeTopRevealed
        }
    }

    /// 缩略图栏：全屏、铺满时鼠标到底部边缘才浮出来（VX-65、VX-70、VX-71）
    private var bottomVisible: Bool {
        switch model.stageMode {
        case .normal: return model.chromeVisible
        case .fill: return model.edgeBottomRevealed || model.edgeBottomPinned
        case .fullScreen: return model.edgeBottomRevealed
        }
    }

    /// 左右箭头：全屏时鼠标在动、或者上下控件出现时显示；铺满时始终不显示（VX-22）
    private var arrowsVisible: Bool {
        switch model.stageMode {
        case .normal: return model.chromeVisible
        case .fill: return false
        case .fullScreen:
            return model.edgeArrowsVisible || model.edgeBottomRevealed || model.edgeTopRevealed
        }
    }

    /// 全屏时菜单栏的高度：标题栏控件放在菜单栏下面
    private var menuBarHeight: CGFloat {
        let h = NSApp.mainMenu?.menuBarHeight ?? 0
        return h > 0 ? h : 24
    }

    // MARK: - 顶部：标题栏、类型切换

    @ViewBuilder
    private func topBar(_ layout: StageLayout) -> some View {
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
    private func titleBarLeadingGroup(_ layout: StageLayout, window full: CGSize) -> some View {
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

    /// 更新说明表单：挂在窗口上，背景压暗 38%（spec U3）
    @ViewBuilder
    private func updateSheet(_ size: CGSize) -> some View {
        if let release = updater.sheetRelease {
            ZStack(alignment: .top) {
                Color.black.opacity(0.38)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                UpdateSheet(release: release, current: updater.current.display, language: LanguageSettings.shared.running,
                            maxHeight: min(620, size.height - 80),
                            onSkip: { updater.skip() }, onLater: { updater.later() }, onDownload: { updater.openDownload() })
                    .padding(.top, 40)
            }
            .frame(width: size.width, height: size.height)
            .transition(.opacity)
        }
    }

    /// 测量视图一直在量；没有序号、没有工具组时按 0 算
    private func effectiveBarWidths(_ size: CGSize) -> TopBarWidths {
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
    private var showsZoomControl: Bool {
        // 临时查看 RAW 时对着 RAW 的画面（v0.7 PR12，设计稿 456）
        !model.isGrid && model.current != nil && model.failure == nil && model.displayedItem == model.stageItem
    }

    private func toolGroup(zoomInMenu: Bool, grid: Bool? = nil) -> ToolGroup {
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
    private func centerGroup(tier: TopBarTier) -> some View {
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
    private var pairChips: AnyView? {
        let kinds = model.pairChipKinds
        guard !kinds.isEmpty else { return nil }
        return AnyView(PairFilterChips(kinds: kinds, counts: model.filterFacets.pairCounts,
                                       selected: model.browseFilter.format.pairKinds, onToggle: { model.togglePairKind($0) }))
    }

    /// 筛选面板：从按钮下方 8 展开，左缘对齐按钮；窗口窄时往左挪，不出窗口（spec R5-06、E1-13）。
    /// 筛选按钮左缘的 x
    private func filterButtonLeft(size: CGSize, tier: TopBarTier, widths: TopBarWidths) -> CGFloat {
        let center = tier.centerWidth(widths)
        let groupLeft = tier.leftAligned ? TopBarTier.leftEdge(widths) : size.width / 2 - center / 2
        return groupLeft + (tier.segSlim ? widths.segSlim : widths.segFull) + TopBarTier.groupSpacing
    }

    /// 条件列表（FL-74 至 FL-78）：摘要写全了（逐段完整显示、按钮没缩）时不出；面板开着时不出。左缘对齐按钮，不出窗口
    @ViewBuilder
    private func conditionList(size: CGSize) -> some View {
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
    private func filterPanel(size: CGSize, tier: TopBarTier, widths: TopBarWidths) -> some View {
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

    /// 空结果卡片里的条件：类型（不是全部时）+ 摘要，例如“视频 · ≥5 星”
    private var filterConditionText: String {
        var parts: [String] = []
        switch model.filter {
        case .images: parts.append(String(localized: "图片"))
        case .videos: parts.append(String(localized: "视频"))
        case .all: break
        }
        return (parts + model.filterSummary.parts).joined(separator: " · ")
    }

    /// 隐藏的测量视图：量出各控件每种样子的宽度（文字随语言变化），供 TopBarTier 选档
    private var topBarMeasurer: some View {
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

    // MARK: - 图片区里的控件：箭头、播放按钮、视频控制条、缩略图栏

    @ViewBuilder
    private func stageControls(_ layout: StageLayout) -> some View {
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
    private func starBar(_ layout: StageLayout) -> some View {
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

    /// 新建文件夹、用所选项新建文件夹的对话框，建失败的提示框（v0.8 NF-06、NF-26）：整个窗口变暗，居中
    private func folderDialogLayer(_ size: CGSize) -> some View {
        ZStack {
            if let dialog = model.folderDialog {
                NewFolderDialog(dialog: dialog, name: Binding(get: { model.folderDialog?.name ?? "" }, set: { model.setFolderDialogName($0) }),
                                onCancel: { model.cancelFolderDialog() }, onCreate: { model.submitFolderDialog() })
                    .transition(.opacity)
            }
            if let failure = model.folderCreateFailure {
                FolderCreateFailureAlert(failure: failure) { model.dismissFolderCreateFailure() }
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(.easeOut(duration: 0.15), value: model.folderDialog?.serial)
        .animation(.easeOut(duration: 0.15), value: model.folderCreateFailure)
    }

    /// 铺满窗口的提示（VX-36、VX-40）：上方居中、距顶 28，按控制条那块区域居中；最宽为区域宽 − 32（VX-41）
    @ViewBuilder
    private func fillHintLayer(_ layout: StageLayout) -> some View {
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
    private func floatingBarLayer(_ layout: StageLayout) -> some View {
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
    private func dockLayer(_ layout: StageLayout) -> some View {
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

    private func arrows(_ layout: StageLayout) -> some View {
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
    private func overlays(_ layout: StageLayout) -> some View {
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

    /// 标题：画廊视图是当前文件名；图标视图是文件夹名（spec V1-15）
    private var titleText: Text {
        // 文件夹名写显示的名字（SB-221、SB-222：“图片”、盘的根写卷名）
        if model.isGrid, let folder = model.folderURL { return Text(verbatim: FolderDisplayName.name(of: folder)) }
        // 临时查看 RAW 时是 RAW 的名字（PR-229）
        return model.stageItem.map { Text(verbatim: $0.name) } ?? Text("一览")
    }

    private var subtitle: String {
        if model.isGrid, model.folderURL != nil { return model.folderCountText }
        guard let folder = model.folderURL else { return model.hasOpenedFolder ? "" : String(localized: "欢迎", comment: "欢迎界面时标题栏的副标题") }
        return FolderDisplayName.name(of: folder)
    }

    private var dockMeta: DockMeta {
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

    /// 「相机预览图」标签的文字（spec TX-01）
    static var previewTagText: String { String(localized: "相机预览图") }

    /// 相机预览图状态下缩放菜单最上面的小字（spec C1-10）
    private var cameraPreviewZoomNote: String? {
        guard model.showingCameraPreview, let s = model.displayedPixelSize else { return nil }
        return String(localized: "相机预览图 · \("\(Int(s.width)) × \(Int(s.height))")", comment: "缩放菜单最上面的小字；%@ 是预览图的宽 × 高")
    }

    // MARK: - 图标视图（设计稿 11）

    /// 网格的宽度就是窗口宽度：信息面板浮在缩略图上面，开关面板时缩略图不重新排列（spec V10-02，和画廊视图一致）
    private func gridWidth(_ size: CGSize) -> CGFloat { size.width }

    private func gridStage(_ layout: StageLayout) -> some View {
        let size = layout.size
        let width = gridWidth(size)
        return ZStack(alignment: .topLeading) {
            GridCollection(model: model, items: model.items, selection: model.grid.selection,
                           ratings: model.displayRatings, size: model.gridSize,
                           viewport: CGSize(width: width, height: size.height),
                           sideMargin: DockGeometry.gridSideMargin(docked: layout.docked), scrollRequest: model.gridScrollRequest,
                           dimmed: model.gridDragging, hiddenThumbnail: gridHiddenThumbnail(layout),
                           previewSeen: model.cameraPreviewSeen, tags: model.displayTags,
                           protectedURLs: model.displayProtected, pairBadges: model.displayPairBadges)
                .frame(width: width, height: size.height)
            // 顶部和底部各一段渐暗（spec V1-09）
            VStack(spacing: 0) {
                LinearGradient(stops: [.init(color: GridStage.color.opacity(0.96), location: 0.45), .init(color: GridStage.color.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom).frame(height: 74)
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: GridStage.color.opacity(0.94), location: 0.2), .init(color: GridStage.color.opacity(0), location: 1)],
                               startPoint: .bottom, endPoint: .top).frame(height: 86)
            }
            .allowsHitTesting(false)
            if model.hasOpenedFolder {
                gridInfoBar
                    .frame(width: layout.gridBarWidth)
                    .padding(.bottom, 16)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
            }
            // 按键评星的闪现：信息条上方（spec V4-04）
            StarBar(rating: model.ratingFlash?.value ?? model.currentRating ?? 0, enabled: true, flash: model.ratingFlash)
                .frame(width: size.width, height: size.height, alignment: .bottom)
                .padding(.bottom, 16 + GridInfoBar.height + 12)
                .opacity(model.ratingFlash != nil && model.pendingDelete == nil ? 1 : 0)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: model.ratingFlash != nil)
            // ⌃ 快捷键的标签闪现：信息条上方（TG8-05）
            if let flash = model.tagFlash, model.pendingDelete == nil {
                TagFlashView(flash: flash)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .padding(.bottom, 16 + GridInfoBar.height + 12)
                    .transition(.opacity)
                    .id(flash.serial)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private var gridInfoBar: GridInfoBar {
        let folder = model.folderURL.map { FolderDisplayName.name(of: $0) } ?? ""
        if model.isMultiSelection {
            let s = model.selectionSummary
            return GridInfoBar(left: .summary(title: s.selectedText, detail: s.composition), trailing: s.totalText,
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        guard let item = model.current else {
            return GridInfoBar(left: .summary(title: folder, detail: model.listCountText),
                               trailing: model.items.isEmpty ? "" : model.listSummary.totalText,
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        let trailing = model.gridItemTrailing
        let tags = model.currentTags
        return GridInfoBar(left: .file(name: item.name, tag: model.cameraPreviewSeen.contains(item.url) || model.gridCameraPreviewSize != nil ? Self.previewTagText : nil,
                                       tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                                       locked: model.currentShowsProtected, lockHelp: model.currentProtectionText),
                           dims: trailing?.dims, trailing: trailing?.rest ?? "", liveFormat: trailing?.live,
                           size: model.gridSize, onSize: { model.setGridSize($0) },
                           previewPopover: previewPopoverHook, tagsPanel: tagsPanelHook)
    }

    /// 「标签…」面板（TG9）：开关和内容都在模型里
    private var tagsPanelHook: TagsPanelHook? {
        TagsPanelHook(
            isOpen: Binding(get: { model.tagsPanelOpen }, set: { if !$0 { model.closeTagsPanel() } }),
            rows: model.tagsPanelOpen ? model.tagsPanelRows : [],
            applied: model.tagsPanelAppliedCount,
            onToggle: { model.tagsPanelToggle($0) })
    }

    /// 黄色「相机预览图」点了弹出的气泡（PV2）：开关状态和内容都在模型里
    private var previewPopoverHook: PreviewPopoverHook {
        PreviewPopoverHook(
            isOpen: Binding(get: { model.cameraPreviewPopoverOpen }, set: { if !$0 { model.closeCameraPreviewPopover() } }),
            content: model.cameraPreviewPopoverContent,
            onToggle: { model.toggleCameraPreviewPopover() },
            onExport: { model.exportFromCameraPreviewPopover() })
    }

    /// 右上角的计数（spec V1-14）；空列表时不显示
    private var gridCounter: GridCounterPill.Content? {
        guard model.isGrid, model.hasOpenedFolder else { return nil }
        if model.isMultiSelection { return .selected(model.grid.selection.count) }
        if let i = model.currentIndex { return .position(index: i, total: model.items.count) }
        return .total(model.items.count)
    }

    /// 多选、没有选中时的信息面板（spec V10-04、V10-05）
    private var gridSummaryPanel: GridSummaryPanel {
        if model.isMultiSelection {
            let s = model.selectionSummary
            return GridSummaryPanel(title: s.selectedText, lines: [s.composition], totalSize: s.sizeText,
                                    onClose: { model.setInfoVisible(false) }, onReveal: { model.perform(.reveal) })
        }
        return GridSummaryPanel(title: model.folderURL.map { FolderDisplayName.name(of: $0) } ?? "", lines: [model.folderCountText],
                                totalSize: GridSummary(model.allItems, size: model.entryBytes).sizeText,
                                onClose: { model.setInfoVisible(false) },
                                onReveal: { if let folder = model.folderURL { NSWorkspace.shared.activateFileViewerSelecting([folder]) } })
    }

    // MARK: - 卡片

    /// 边栏停靠时，欢迎卡片、空文件夹卡片在看图区里上下也居中：标题栏下沿（56）到窗口底的中间，
    /// 1280 × 800 时卡片中线在 428（画板 516、524 的 .welc8 从 56 起）；不停靠时照 0.7 在整个窗口里居中
    static let dockedCardTop: CGFloat = 56

    @ViewBuilder
    private func cards(_ size: CGSize, docked: Bool) -> some View {
        if let failure = model.failure, let item = model.current {
            ErrorCard(name: item.name, failure: failure, hasNext: model.canGoNext,
                      onReveal: model.revealCurrentInFinder, onNext: model.next)
                .offset(y: -34)
                .onHover { model.setHovering("card", $0) }
        } else if model.hasOpenedFolder && model.allItems.isEmpty {
            DockedCardLayout(top: docked ? Self.dockedCardTop : 0) {
                EmptyFolderCard(sidebarVisible: model.sidebarShown, folderName: model.folderURL.map { FolderDisplayName.name(of: $0) } ?? "",
                                onOpen: model.showOpenPanel)
            }
        } else if model.showsEmptyFilterResult {
            EmptyFilterResultCard(condition: filterConditionText, onClear: model.clearFilterWithToast)
                .onHover { model.setHovering("card", $0) }
        } else if !model.hasOpenedFolder {
            DockedCardLayout(top: docked ? Self.dockedCardTop : 0) {
                WelcomeCard(
                    recents: model.recents.existing(limit: 3),
                    onOpen: model.showOpenPanel,
                    onOpenRecent: { model.open($0.url) },
                    onRemoveRecent: { model.recents.remove($0) }
                )
            }
        }
    }

    // MARK: - 窗口

    private func setTrafficLights(visible: Bool) {
        guard let window else { return }
        let visible = visible || window.styleMask.contains(.fullScreen)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = visible ? 0.15 : 0.35
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(kind)?.animator().alphaValue = visible ? 1 : 0
            }
        }
    }
}

/// 欢迎卡片、空文件夹卡片的摆法：放得下时在“离顶 top 到底”这一段里上下居中，放不下（窗口很矮）时退回在整块里居中（0.7）；
/// 左右总是居中。top 为 0 就是 0.7 的摆法
struct DockedCardLayout: Layout {
    var top: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(bounds.size))
            let y = Self.centerY(height: bounds.height, card: size.height, top: top)
            view.place(at: CGPoint(x: bounds.midX, y: bounds.minY + y), anchor: .center, proposal: ProposedViewSize(bounds.size))
        }
    }

    /// 卡片中线离这一块顶边多远
    static func centerY(height: CGFloat, card: CGFloat, top: CGFloat) -> CGFloat {
        card <= height - top ? top + (height - top) / 2 : height / 2
    }
}

/// 图标视图的背景色（设计稿 .gstage：#0c0c0e）
enum GridStage {
    static let color = Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255)
    static var background: some View { color }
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

/// 把 SwiftUI 横向滚动视图背后的 NSScrollView 交出去（缩略图栏的滚轮横滚，TW1）
struct EnclosingScrollViewFinder: NSViewRepresentable {
    let found: (NSScrollView) -> Void

    final class Probe: NSView {
        var found: ((NSScrollView) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }
        func report() {
            guard window != nil, let scroll = enclosingScrollView else { return }
            found?(scroll)
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe(frame: .zero)
        probe.found = found
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.found = found
        DispatchQueue.main.async { probe.report() }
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

/// 鼠标的事件监听。按键的监听在 `KeyRouter`（v0.8 起全程序只有那一个 keyDown 监听）
@MainActor
final class EventMonitors {
    private var tokens: [Any] = []

    func install(model: BrowserModel, window: @escaping @MainActor () -> NSWindow?) {
        remove()
        // 大图区的右键菜单（spec M1）。在窗口层面接：箭头、播放按钮、出错卡片这些盖在大图上的控件上点右键也要弹（spec M1-03）
        tokens.append(NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            guard ContextClick.matches(event), let w = window(), event.window === w, w.attachedSheet == nil,
                  let content = w.contentView, !model.isGrid, model.canShowContextMenu else { return event }
            model.dismissFillHint()   // 这个监听吃掉事件时后面的监听收不到，在这里也关一次（VX-38）
            // 边栏停靠时看图区从边栏右边开始（v0.8 SB-05）：在边栏上点的不归这里
            let inset = model.sidebarInset
            let size = CGSize(width: content.bounds.width - inset, height: content.bounds.height)
            let p = NSPoint(x: event.locationInWindow.x - inset, y: event.locationInWindow.y)
            guard p.x >= 0, !model.sidebar.overlayOpen else { return event }
            guard StageZones.isStage(x: p.x, yFromTop: size.height - p.y, size: size, mode: model.stageMode,
                                     stripShown: model.stageMode == .fill ? model.stripVisible && model.edgeBottomRevealed : model.stripVisible,
                                     topShown: model.stageMode == .fill ? model.edgeTopRevealed || model.edgeTopPinned : true,
                                     infoVisible: model.infoVisible, stageInset: model.stageContentInset) else { return event }
            ContextMenuPresenter.show(model.fileMenu(.single), openWith: { model.openWithItems() }) { model.perform($0) }
            return nil
        } as Any)
        tokens.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown, .rightMouseDown]) { event in
            if let w = window(), event.window === w {
                // 点一下鼠标铺满的提示立刻消失，这次点击照常起作用（VX-38）
                if event.type == .leftMouseDown || event.type == .rightMouseDown { model.dismissFillHint() }
                // 用鼠标点了（不论点在哪）：键盘焦点回到图片，强调色的选中行消失（v0.8 SB-82、SB-143）。右键、⌃点按不算（SB-160）
                if event.type == .leftMouseDown, !event.modifierFlags.contains(.control) { model.sidebar.leaveKeyboardFocus(openPending: false) }
                model.noteMouseActivity()
                model.noteFloatingBarActivity()
                if model.stageMode != .normal, event.type == .mouseMoved || event.type == .leftMouseDragged {
                    let height = w.contentView?.bounds.height ?? w.frame.height
                    model.edgeMouseMoved(yFromTop: height - event.locationInWindow.y, height: height)
                }
            }
            return event
        } as Any)
        // 速查表开着时在菜单栏里选了一项：先关表再执行（KH-40）。「显示」菜单里直接调模型的那些项也经过这里
        menuObservers.append(NotificationCenter.default.addObserver(forName: NSMenu.willSendActionNotification, object: nil, queue: .main) { note in
            // 在主队列上投递（queue: .main），菜单项只在主线程上用
            nonisolated(unsafe) let item = note.userInfo?["MenuItem"] as? NSMenuItem
            MainActor.assumeIsolated {
                if let item { model.menuItemWillSend(item) }
            }
        })
        // 右键菜单、「⋯」菜单等系统菜单开着：控制条不淡出（VX-13）。菜单开着时主线程的计时任务仍会跑，所以要另设
        for (name, on) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            menuObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { model.setFloatingBarHold(.menu, on) }
            })
        }
    }

    private var menuObservers: [NSObjectProtocol] = []

    func remove() {
        tokens.forEach { NSEvent.removeMonitor($0) }
        tokens.removeAll()
        menuObservers.forEach(NotificationCenter.default.removeObserver)
        menuObservers.removeAll()
    }
}

/// 取得 SwiftUI 所在的 NSWindow，并按设计稿配置：透明标题栏、内容铺满、深色
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    /// 鼠标移出窗口内容区（铺满时边缘唤出按「离开」处理）
    var onMouseExited: (() -> Void)? = nil
    /// 红绿灯第一个按钮的左边距：边栏看得见时在边栏左上角（SB-03、SB-04），收起时 20
    var trafficLightLeft: CGFloat = 20

    func makeNSView(context: Context) -> NSView {
        let view = WindowObservingView()
        view.onWindow = onWindow
        view.onMouseExited = onMouseExited
        view.trafficLightLeft = trafficLightLeft
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? WindowObservingView)?.trafficLightLeft = trafficLightLeft
    }

    final class WindowObservingView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        var onMouseExited: (() -> Void)?
        var trafficLightLeft: CGFloat = 20 {
            didSet { if oldValue != trafficLightLeft { keeper?.move(left: trafficLightLeft) } }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseExited(with event: NSEvent) {
            onMouseExited?()
        }
        private var observers: [NSObjectProtocol] = []
        private var keeper: TrafficLightKeeper?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            guard let window else { keeper = nil; return }
            WindowStyler.configure(window)
            onWindow?(window)
            // 系统在很多时候会把红绿灯放回默认位置（缩放、退出全屏、换屏幕、标题栏重新布局……），
            // 由它在这些时候都重新摆正
            keeper = TrafficLightKeeper(window: window, left: trafficLightLeft)
            // 上次的位置可能在已经断开的显示器上：启动时（等系统恢复完窗口位置）和显示器变化时检查
            WindowPlacement.ensureOnScreen(window)
            DispatchQueue.main.async { [weak window] in
                MainActor.assumeIsolated { if let window { WindowPlacement.ensureOnScreen(window) } }
            }
            observers.append(NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak window] _ in
                MainActor.assumeIsolated { if let window { WindowPlacement.ensureOnScreen(window) } }
            })
        }

        override func layout() {
            super.layout()
            keeper?.place()
        }
    }
}

@MainActor
enum WindowStyler {
    static func configure(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 5 / 255, green: 5 / 255, blue: 6 / 255, alpha: 1)
        window.acceptsMouseMovedEvents = true
        window.minSize = NSSize(width: 640, height: 440)
        window.isMovableByWindowBackground = false
        window.titlebarSeparatorStyle = .none
        // 系统设置里选了「总是以标签页打开」时，窗口会带标签栏，标题栏结构跟着变，红绿灯位置就不对了
        window.tabbingMode = .disallowed
    }

    /// 设计稿标题栏高 56，红绿灯（12pt，间距 8）距左 20、垂直居中。
    /// 系统默认标题栏只有约 28pt，这里把标题栏容器加高到 56，再把三个按钮摆到中线上
    /// left：第一个按钮（12pt）左边距；height：标题栏高，按钮在里面垂直居中
    static func positionTrafficLights(_ window: NSWindow, left: CGFloat = 20, height: CGFloat = 56, insistHeight: Bool = true) {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let titlebar = close.superview,
              let container = titlebar.superview else { return }
        if insistHeight {
            var frame = container.frame
            if frame.height != height || frame.origin.y != window.frame.height - height {
                frame.size.height = height
                frame.origin.y = window.frame.height - height
                container.frame = frame
            }
        }
        // 按此刻标题栏的实际高度算（设置之后再读；系统可能已经改回 28），不用想要的 56
        for (button, origin) in buttonOrigins(window, titlebar: titlebar, left: left)
        where button.frame.origin != origin {
            button.setFrameOrigin(origin)
        }
    }

    /// 三个按钮应在的位置（标题栏坐标）：在标题栏的实际高度里垂直居中，并且整个按钮一定在标题栏里面（不会被裁掉）
    private static func buttonOrigins(_ window: NSWindow, titlebar: NSView, left: CGFloat) -> [(NSButton, NSPoint)] {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
        let barHeight = titlebar.bounds.height
        return buttons.enumerated().map { i, button in
            let size = button.frame.size
            let y = min(max(0, (barHeight - size.height) / 2), max(0, barHeight - size.height))
            return (button, NSPoint(x: left + CGFloat(i) * 20 - (size.width - 12) / 2, y: y))
        }
    }

    /// 红绿灯不在应在的位置上（insistHeight 时还要求标题栏容器是设计的高度）
    static func trafficLightsNeedPlacing(_ window: NSWindow, left: CGFloat = 20, height: CGFloat = 56, insistHeight: Bool = true) -> Bool {
        guard !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let titlebar = close.superview,
              let container = titlebar.superview else { return false }
        if insistHeight, container.frame.height != height || container.frame.origin.y != window.frame.height - height { return true }
        return buttonOrigins(window, titlebar: titlebar, left: left).contains { $0.0.frame.origin != $0.1 }
    }
}

/// 让红绿灯一直待在设计的位置（spec F1-02）。
/// 系统会在很多时候把标题栏容器和三个按钮放回默认位置：缩放、结束拖拽调整大小、成为 / 失去主窗口和键窗口、
/// 退出全屏、换屏幕或缩放比例、标题栏自己重新布局等。这里在所有这些时候重新摆正，
/// 并直接盯着标题栏容器和按钮的 frame：被别人改了就在下一轮摆回来。
/// 摆正时只在位置真的不同时才设置 frame，自己引起的 frame 通知下一轮再看时已经一致，不会循环；
/// 万一系统和这里反复争（1 秒内超过 30 次），先停下，等下一次窗口事件再摆。全屏和进出全屏的过程中不摆
@MainActor
final class TrafficLightKeeper {
    private weak var window: NSWindow?
    private(set) var left: CGFloat
    private(set) var height: CGFloat
    /// 只在主线程改；deinit 里移除
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private var watchedViews: [ObjectIdentifier] = []
    private var pending = false
    private var transitioning = false
    private var transitionSerial = 0
    private var corrections: [Date] = []
    /// 系统反复把标题栏改回默认高度时退让：不再加高，只在系统给的高度里居中（下一次窗口事件再试）
    private(set) var yielded = false
    private var gaveUp = false
    /// 测试用：摆正（真的改了位置）的次数
    private(set) var placements = 0

    init(window: NSWindow, left: CGFloat = 20, height: CGFloat = 56) {
        self.window = window
        self.left = left
        self.height = height
        let center = NotificationCenter.default
        let events: [Notification.Name] = [
            NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
            NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
            NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification,
            NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification,
        ]
        for name in events {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowEvent() }
            })
        }
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.beginTransition() }
            })
        }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.transitioning = false
                    self?.windowEvent()
                }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowEvent() }
        })
        place()
        // 启动时系统还会再布局一次标题栏（恢复窗口位置、第一次显示），之后再补一次
        placeSoon()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// 进出全屏的动画中不摆；万一没收到结束通知（进出全屏失败），3 秒后恢复
    private func beginTransition() {
        transitioning = true
        transitionSerial += 1
        let serial = transitionSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.transitioning, self.transitionSerial == serial else { return }
                self.transitioning = false
                self.windowEvent()
            }
        }
    }

    /// 窗口事件：重新开始计数，立即摆一次，下一轮再看一次（有的系统调整在通知之后才发生）
    private func windowEvent() {
        corrections.removeAll()
        yielded = false
        gaveUp = false
        place()
        placeSoon()
    }

    /// 下一轮再摆（合并多次请求）
    func placeSoon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.pending = false
                self?.place()
            }
        }
    }

    func place() {
        guard let window, !transitioning, !window.styleMask.contains(.fullScreen) else { return }
        watchFrames(window)
        // 退让后不再加高标题栏，只在系统给的高度里居中
        let insist = !yielded
        guard WindowStyler.trafficLightsNeedPlacing(window, left: left, height: height, insistHeight: insist) else { return }
        let now = Date()
        corrections = corrections.filter { now.timeIntervalSince($0) < 1 } + [now]
        if corrections.count > 30 {
            guard !gaveUp else { return }
            if insist {
                // 系统一直把标题栏改回去：不再坚持 56，按系统给的实际高度把按钮居中摆好（完整可见），再计一轮
                yielded = true
                corrections.removeAll()
                WindowStyler.positionTrafficLights(window, left: left, height: height, insistHeight: false)
                placements += 1
            } else {
                gaveUp = true   // 连居中都在争：先停下，等下一次窗口事件
            }
            return
        }
        WindowStyler.positionTrafficLights(window, left: left, height: height, insistHeight: insist)
        placements += 1
    }

    /// 换位置（v0.8 边栏停靠时红绿灯进边栏左上角，收起时回到 20，SB-03、SB-04、SB-24）：立刻摆，之后照常盯着
    func move(left: CGFloat, height: CGFloat? = nil) {
        let newHeight = height ?? self.height
        guard left != self.left || newHeight != self.height else { return }
        self.left = left
        self.height = newHeight
        windowEvent()
    }

    /// 标题栏容器、标题栏和三个按钮的 frame 被改动时（系统重新布局）下一轮摆回来
    private func watchFrames(_ window: NSWindow) {
        guard let close = window.standardWindowButton(.closeButton), let titlebar = close.superview,
              let container = titlebar.superview else { return }
        let views = [container, titlebar] + [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap(window.standardWindowButton)
        let ids = views.map(ObjectIdentifier.init)
        guard ids != watchedViews else { return }
        watchedViews = ids
        for view in views {
            view.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeSoon() }
            })
        }
    }
}

extension View {
    /// 量出视图的宽度（顶部栏收缩用）
    func measure(_ report: @escaping (CGFloat) -> Void) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.width } action: { report($0) }
    }
}

/// 找上一个 / 下一个文件夹超过 0.5 秒时底部的提示（GO-19，设计稿 523 的 btoast）：转圈、“正在找下一个文件夹…”、灰色的“按 Esc 取消”
struct FolderSearchChip: View {
    let forward: Bool

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(.white).frame(width: 16, height: 16)
            Text(forward ? String(localized: "正在找下一个文件夹…", comment: "GO-T06 前半句：底部提示，带转圈")
                         : String(localized: "正在找上一个文件夹…", comment: "GO-T07 前半句：往前找时"))
                .font(.system(size: 12.5, weight: .medium))
            + Text(verbatim: " ")
            + Text(String(localized: "按 Esc 取消", comment: "GO-T06、GO-T07 后半句（灰色）"))
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Theme.text3)
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .fixedSize()
        .thickGlass(Capsule())
        .allowsHitTesting(false)
    }
}

/// 标题栏里边栏玻璃上方那一段（v0.8 SB-205）：边栏停靠时这里没有大图区接鼠标，放一块透明的视图——
/// 按住拖动移动窗口，双击照系统设置（和大图区的标题栏那一段同一套，TitleBarDoubleClick）
struct WindowDragStrip: NSViewRepresentable {
    final class StripView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 { TitleBarDoubleClick.perform(on: window) }
            else if event.clickCount == 1 { window.performDrag(with: event) }
        }
        // 窗口不在前面时点一下也能直接拖（和标题栏一样）
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
    }

    func makeNSView(context: Context) -> StripView { StripView() }
    func updateNSView(_ nsView: StripView, context: Context) {}
}
