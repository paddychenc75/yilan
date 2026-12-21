import AppKit
import SwiftUI

/// 主窗口：深色舞台 + 环境光 + 大图 + 浮在上面的玻璃控件
///
/// v0.8 第二轮界面起拆成四个文件（技术方案第五部分第 8 节第 0 步）：这里只留 body、状态、编辑模式、控件显隐规则和窗口相关的东西；
/// 标题栏在 RootView+TitleBar.swift（甲），大图区在 RootView+Stage.swift（乙），图标视图和卡片在 RootView+Cards.swift（丙）。
/// 别的文件要用到的状态和函数不写 private（模块内可见）。body 的层次结构谁都不改，要加一层就并进自己文件里已有的那一层函数
struct RootView: View {
    @State var model = BrowserModel.shared
    @State private var window: NSWindow?
    @State private var monitors = EventMonitors()
    /// 筛选面板打开时的左缘（打开期间固定）
    @State var panelAnchor: CGFloat?
    @State var panelSettled = false
    /// 鼠标停在筛选按钮上（小叉以外）：摘要没写全时出条件列表（v0.7 FL-75）
    @State var hoveringFilterButton = ShotHooks.filterHover
    /// 正在拖入文件：遮罩上的说明
    @State private var drop: DropSummary?
    /// 顶部栏控件的实测宽度（中英文不同），决定收缩到哪一档
    @State var barWidths = TopBarWidths()
    /// 图标视图里计数和工具组的实测宽度
    @State var gridCounterWidth: CGFloat = 96
    @State var gridCounterShortWidth: CGFloat = 60
    @State var gridToolsWidth: CGFloat = 70
    @State var updater = UpdateChecker.shared
    /// 系统「减弱动态效果」：视图切换只淡入淡出（spec V2-03）
    @Environment(\.accessibilityReduceMotion) var reduceMotion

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
            let layout = StageLayout(size: size, mode: model.stageMode, panelOpen: showsInfoPanel, stageInset: stageFrame.contentInset,
                                     windowWidth: full.width)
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
                                                 hasZoom: titleZoom != nil)
                    filterPanel(size: size, tier: tier, widths: widths, topOffset: layout.fullScreen ? menuBarHeight : 0)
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
    var showsInfoPanel: Bool {
        model.infoVisible && model.edit == nil && (model.current != nil || (model.isGrid && model.hasOpenedFolder))
    }

    // MARK: - 编辑模式（spec 21）

    /// 窄窗口（< 800）：标题隐藏、缩放只留百分比、工具条去掉「比例」字样和「复原」
    func editNarrow(_ size: CGSize) -> Bool { size.width < 800 }

    /// 编辑中图片区：上 76、下 92（窄窗 84）、左右 56（窄窗 40）
    func editInsets(_ size: CGSize) -> NSEdgeInsets {
        let narrow = editNarrow(size)
        // 拉直的刻度尺开着时，图片区下边让到 150（设计稿 96、97）
        let bottom: CGFloat = model.edit?.straightenOpen == true ? 150 : (narrow ? 84 : 92)
        return NSEdgeInsets(top: 76, left: narrow ? 40 : 56, bottom: bottom, right: narrow ? 40 : 56)
    }

    /// 编辑中的裁切框设置（含拉直角度、拖刻度尺时的密参考线）
    var editCropConfig: CropOverlayView.Config? {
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
    func editAlerts(_ size: CGSize) -> some View {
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
                          secondary: String(localized: "存到其他位置"), primary: String(localized: "好"),
                          onSecondary: { model.saveEditElsewhere() }, onPrimary: { session.failure = nil })
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - 控件显示规则

    /// 顶部一排：窗口里随自动隐藏；全屏时鼠标碰到顶边才出现；
    /// 铺满时鼠标进入顶部 56 才出现，被筛选面板等钉住时不收回，不看「自动隐藏控件」（VX-63、VX-66、VX-70）
    var topVisible: Bool {
        if model.edit != nil { return true }   // 编辑中顶部栏一直在
        switch model.stageMode {
        case .normal: return model.chromeVisible
        case .fill: return model.edgeTopRevealed || model.edgeTopPinned
        case .fullScreen: return model.edgeTopRevealed
        }
    }

    /// 缩略图栏：全屏、铺满时鼠标到底部边缘才浮出来（VX-65、VX-70、VX-71）
    var bottomVisible: Bool {
        switch model.stageMode {
        case .normal: return model.chromeVisible
        case .fill: return model.edgeBottomRevealed || model.edgeBottomPinned
        case .fullScreen: return model.edgeBottomRevealed
        }
    }

    /// 左右箭头：全屏时鼠标在动、或者上下控件出现时显示；铺满时始终不显示（VX-22）
    var arrowsVisible: Bool {
        switch model.stageMode {
        case .normal: return model.chromeVisible
        case .fill: return false
        case .fullScreen:
            return model.edgeArrowsVisible || model.edgeBottomRevealed || model.edgeTopRevealed
        }
    }

    /// 全屏时菜单栏的高度：标题栏控件放在菜单栏下面
    var menuBarHeight: CGFloat {
        let h = NSApp.mainMenu?.menuBarHeight ?? 0
        return h > 0 ? h : 24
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

    /// 「相机预览图」标签的文字（spec TX-01）
    static var previewTagText: String { String(localized: "相机预览图") }

    /// 「标签…」面板（TG9）：开关和内容都在模型里
    var tagsPanelHook: TagsPanelHook? {
        TagsPanelHook(
            isOpen: Binding(get: { model.tagsPanelOpen }, set: { if !$0 { model.closeTagsPanel() } }),
            rows: model.tagsPanelOpen ? model.tagsPanelRows : [],
            applied: model.tagsPanelAppliedCount,
            onToggle: { model.tagsPanelToggle($0) })
    }

    /// 黄色「相机预览图」点了弹出的气泡（PV2）：开关状态和内容都在模型里
    var previewPopoverHook: PreviewPopoverHook {
        PreviewPopoverHook(
            isOpen: Binding(get: { model.cameraPreviewPopoverOpen }, set: { if !$0 { model.closeCameraPreviewPopover() } }),
            content: model.cameraPreviewPopoverContent,
            onToggle: { model.toggleCameraPreviewPopover() },
            onExport: { model.exportFromCameraPreviewPopover() })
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
        // 鼠标“后退”侧键（v0.8 FT33，spec GO-105、GO-108、8.34 GO-112）：在主窗口任何地方按一下，和点“‹”一样：
        // 图标视图里回到上一级（就是 ⌘↑），画廊视图里切到图标视图；不能做的时候不管，事件照常往下传
        tokens.append(NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            guard EnclosingGesture.isBackButton(event.buttonNumber), let w = window(), event.window === w,
                  w.attachedSheet == nil, model.pressBackMouseButton() else { return event }
            return nil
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
