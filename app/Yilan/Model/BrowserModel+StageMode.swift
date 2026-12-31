import AppKit
import SwiftUI

/// 大图区的布局形态（技术方案第一部分 4.1、第二部分 3.1）：平时 / 铺满窗口 / 全屏。
/// 是算出来的，不单独存；用户的开关只有 `settings.fillWindow` 一个
enum StageMode: Equatable, Sendable {
    case normal, fill, fullScreen
}

/// 进出铺满和放映的过渡。侧栏、顶栏、画面和控制条共用同一条曲线，起步轻、收尾缓，全程贴在一起。
nonisolated enum StageMotion {
    static let duration = 0.36
    static let c1 = CGPoint(x: 0.3, y: 0)
    static let c2 = CGPoint(x: 0.1, y: 1)
    static var animation: Animation { .timingCurve(c1.x, c1.y, c2.x, c2.y, duration: duration) }
    static var timing: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(c1.x), Float(c1.y), Float(c2.x), Float(c2.y))
    }
}

// 铺满窗口（VX10–VX13）
extension BrowserModel {
    /// 用户的「铺满窗口」开关（全应用一个，记在设置里，VX-21、VX-27）。幻灯片不改它（VX-28）
    var fillWindow: Bool {
        get { settings.fillWindow }
        set {
            if settings.fillWindow != newValue { focusedEffect = nil }
            settings.fillWindow = newValue
        }
    }

    /// 此刻大图区是哪种形态。只看开关和视图状态，不看当前是哪个文件、播没播、出没出错（VX-26、VX-34）；
    /// 没有当前文件（空列表、欢迎界面）时不铺满（VX-35）
    var stageMode: StageMode {
        if isFullScreen { return .fullScreen }
        let wants = fillWindow || slideshow != nil
        return viewMode == .gallery && current != nil && wants ? .fill : .normal
    }

    /// 适应窗口时这一项能不能放大超过 100%：图片总是可以；视频看 upscalesToEdge
    nonisolated static func fitsUpscaled(mode: StageMode, kind: MediaKind) -> Bool {
        kind == .image || upscalesToEdge(mode: mode, kind: kind)
    }

    /// 视频适应窗口时能不能放大超过 100%、一边贴到窗口边：铺满时（含幻灯片带来的铺满）可以（VX-22、VX-23）；
    /// 全屏算作已经铺满（VX-94），同样贴边。图片在哪种布局里都占满自己的区域（v0.8.2，fitsUpscaled）
    nonisolated static func upscalesToEdge(mode: StageMode, kind: MediaKind) -> Bool {
        switch mode {
        case .fill: true
        case .fullScreen: kind == .video
        case .normal: false
        }
    }

    /// 菜单项、右键菜单项、⇧F、控制条按钮能不能用（VX-49、VX-94）
    var canToggleFillWindow: Bool {
        viewMode == .gallery && current != nil && !isFullScreen
            && pendingDelete == nil && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil
            && slideshow == nil
    }

    /// 菜单里的文字：按开关写，全屏时也一样（VX-46、VX-50）
    var fillMenuTitle: String {
        fillWindow ? String(localized: "退出铺满窗口") : String(localized: "铺满窗口")
    }

    /// 「铺满窗口 ⇧F」那一项（VX-46、VX-47）：大图右键（.single）和菜单栏「显示」（.menuBarView）有，
    /// 图标视图右键、「⋯」、「文件」菜单里没有（VX-47、MN-31）。灰的情况同 VX-49；文字按开关写，全屏时也一样（VX-50）。
    /// 批量操作进行中也是灰的（MN-33）；菜单栏里主窗口不在前时灰（和「进入全屏幕」一样）
    func fillMenuItems(_ context: FileMenuContext) -> [FileMenuItem] {
        guard context == .single || context == .menuBarView else { return [] }
        let enabled = canToggleFillWindow && !batchRunning && (context != .menuBarView || mainWindowIsKey)
        return [FileMenuItem(kind: .action(.toggleFill), title: fillMenuTitle, shortcut: menuShortcut(.fillWindow), enabled: enabled)]
    }

    /// ⇧F、菜单、右键、控制条按钮：开关铺满窗口（VX-42 至 VX-52）
    func toggleFillWindow() {
        guard canToggleFillWindow else { return }
        // 顶部栏、缩略图栏、信息行和画面、侧栏一起过渡（VX-83、VX-84）
        resetEdgeReveal()
        withAnimation(StageMotion.animation) { fillWindow.toggle() }
        if fillWindow {
            // 第一次打开铺满：出提示，记成出现过（VX-36、VX-37）。幻灯片不经过这里，条件里再写一遍（VX-39）
            if !settings.didShowFillHint, slideshow == nil {
                settings.didShowFillHint = true
                showFillHint(.first)
            }
        } else {
            dismissFillHint()
        }
    }
}

// 铺满窗口的提示（VX-36 至 VX-41、VX-75、VX-98）
extension BrowserModel {
    /// 打星、打标签的闪现在上方（铺满、全屏的大图视图）
    var flashesAtTop: Bool { viewMode == .gallery && stageMode != .normal }

    /// 出一种提示，到时间淡出。全屏里不出（VX-98），幻灯片不出（VX-39）
    func showFillHint(_ hint: FillHint) {
        guard !isFullScreen, slideshow == nil else { return }
        // 顶部的提示条还在（例如刚出的「已清除筛选 · 恢复」）：新的替换旧的，两条不叠在一起（见 showToast）
        if let toast, !toast.bottom { hideToast() }
        fillHintTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { fillHint = hint }
        if ShotHooks.fillState != nil { return }   // 截图时一直留着
        fillHintTask = Task {
            try? await Task.sleep(for: hint.duration)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { fillHint = nil }
        }
    }

    /// 按任意键、点一下鼠标、星级闪现顶掉、退出铺满、进全屏：立刻消失，不再回来（VX-38、VX-75）
    func dismissFillHint() {
        fillHintTask?.cancel()
        fillHintTask = nil
        guard fillHint != nil else { return }
        withAnimation(.easeOut(duration: 0.15)) { fillHint = nil }
    }

    /// 窗口打开了：这次打开还没判断过短提示
    func fillWindowOpened() {
        fillRestoredHintPending = true
        checkRestoredFillHint()
    }

    /// 窗口第一次显示出当前文件时：铺满的开关已经是开的，出 2 秒短提示（VX-40）。
    /// 只判断一次：全屏里不出、之后退出全屏也不补（VX-98）
    func checkRestoredFillHint() {
        guard fillRestoredHintPending, current != nil else { return }
        fillRestoredHintPending = false
        if stageMode == .fill, fillWindow, fillHint == nil { showFillHint(.restored) }
    }
}

/// 边缘唤出的感应范围（VX-63 至 VX-71；技术方案第二部分 3.4）。铺满和全屏共用，只有「顶部进入多少才出现」不同
enum EdgeZones {
    /// 顶部进入多少以内叫出顶部栏：窗口里铺满 56（标题栏的高度，VX-63），全屏 2（碰到屏幕顶边，VX-71）
    static func topEnter(_ mode: StageMode) -> CGFloat { mode == .fullScreen ? 2 : 56 }
    /// 离开顶部这个范围后收回（VX-64）
    static let topExit: CGFloat = 86
    /// 叫出缩略图栏的底部感应区。hasVideoBar = 当前是能播放的视频（有控制条）：缩到控制条下沿以下约 12，
    /// 去点控制条时不会先叫出缩略图栏（VX-65、VX-67、VX-71）；其余（照片、RAW、动图、SVG、实况、出错卡片）120
    static func bottomEnter(hasVideoBar: Bool) -> CGFloat { hasVideoBar ? 12 : 120 }
    /// 离开底部这个范围 1 秒后收回（照片、视频相同）
    static let bottomExit: CGFloat = 120
    static let bottomDelay: Duration = .seconds(1)
}

// 边缘唤出（从 BrowserModel+FullScreen 搬来并改名，铺满窗口和全屏共用一套）
extension BrowserModel {
    /// 当前显示的是能播放的视频（有控制条）：和 RootView 决定画不画 VideoControlBar 的判断相同。
    /// 幻灯片里同样按当前这一张算（SL-29）
    var currentHasVideoBar: Bool { current?.kind == .video && failure == nil }

    /// 铺满时顶部栏被钉住、不收回（VX-60、VX-66）：筛选面板、「标签…」面板、相机预览说明气泡开着。
    /// 从顶部栏弹出的系统菜单开着时窗口收不到鼠标移动，顶部栏本来就不会收回，不用另记
    var edgeTopPinned: Bool { filterPanelOpen || tagsPanelOpen || cameraPreviewPopoverOpen }

    /// ⌘F 可以在顶栏已自动隐藏、全屏尚未触顶时打开筛选。面板可见期间保留它的锚点，
    /// 避免数字键已交给筛选、用户却看不到面板。关闭后立即恢复该模式原有的显隐规则。
    var showsTopBar: Bool { topToolbarVisible && slideshow == nil }

    var topToolbarVisible: Bool {
        if frameRequest != nil || filterPanelOpen { return true }
        switch stageMode {
        case .normal: return chromeVisible
        case .fill: return edgeTopRevealed || edgeTopPinned
        case .fullScreen: return edgeTopRevealed
        }
    }

    /// 缩略图栏上的「标签…」面板、相机预览说明气泡开着：缩略图栏不收回（它们挂在信息行上）
    var edgeBottomPinned: Bool { tagsPanelOpen || cameraPreviewPopoverOpen }

    /// 进出全屏、进出铺满：边缘状态从头算
    func resetEdgeReveal() {
        edgeBottomTask?.cancel()
        edgeBottomTask = nil
        edgeIdleTask?.cancel()
        edgeIdleTask = nil
        edgeHoveringDock = false
        edgeTopRevealed = ShotHooks.fullScreenState == "top"
        edgeBottomRevealed = ShotHooks.fullScreenState == "bottom"
        edgeArrowsVisible = ShotHooks.fullScreenState == "bottom" || ShotHooks.fullScreenState == "top"
    }

    /// 铺满、全屏时鼠标移动。yFromTop：鼠标到窗口顶边的距离；height：窗口内容高度
    func edgeMouseMoved(yFromTop: CGFloat, height: CGFloat) {
        let mode = stageMode
        guard mode != .normal, ShotHooks.fullScreenState == nil else { return }
        edgeLastMouse = (yFromTop, height)
        // 顶部：进入 56（全屏 2）出现，离开 86 收回；被面板钉住时不收回
        if yFromTop <= EdgeZones.topEnter(mode) {
            setEdgeTop(true)
        } else if yFromTop > EdgeZones.topExit, !edgeTopPinned {
            setEdgeTop(false)
        }
        // 底部：进入感应区出现；离开 120 后 1 秒收回；在两者之间移动不叫出也不收回。
        // 铺满时用 T 收起了缩略图栏：什么都不浮出（VX-69）。全屏照 0.6（VX-71）
        let fromBottom = height - yFromTop
        // 放映底片由控制条、T 或显示菜单打开，鼠标靠近操作区时不挪动进度条。
        let canReveal = slideshow == nil && (mode == .fullScreen || stripVisible)
        if canReveal, fromBottom <= EdgeZones.bottomEnter(hasVideoBar: currentHasVideoBar) {
            cancelEdgeBottomHide()
            setEdgeBottom(true)
        } else if fromBottom <= EdgeZones.bottomExit {
            if edgeBottomRevealed { cancelEdgeBottomHide() }
        } else {
            scheduleEdgeBottomHide()
        }
        // 箭头：只在全屏时出现（铺满时始终不显示，VX-22）；鼠标在动时淡入，静止 2 秒淡出，光标也一起隐藏。
        // 铺满时照片上光标不隐藏（VX-25）
        guard mode == .fullScreen else { return }
        if !edgeArrowsVisible {
            withAnimation(.easeOut(duration: 0.2)) { edgeArrowsVisible = true }
        }
        edgeIdleTask?.cancel()
        edgeIdleTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, isFullScreen, !edgeHoveringDock, !edgeTopRevealed else { return }
            withAnimation(.easeOut(duration: 0.35)) { edgeArrowsVisible = false }
            // 放映光标归浮栏自己的计时器，展开底片、菜单或暂停时仍可指向控件。
            if slideshow == nil, pendingDelete == nil, !infoVisible { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    /// 鼠标移出窗口（铺满时才会发生）：按离开两个感应区处理——顶部没被钉住就收回，底部 1 秒后收回
    func edgeMouseExited() {
        guard stageMode != .normal, ShotHooks.fullScreenState == nil else { return }
        edgeLastMouse = nil
        if !edgeTopPinned { setEdgeTop(false) }
        edgeHoveringDock = false
        scheduleEdgeBottomHide()
    }

    /// 钉住顶部栏、缩略图栏的面板关掉了：鼠标已经不在感应区里的，立刻收回（VX-66）
    func edgePinsChanged() {
        guard stageMode != .normal else { return }
        let outsideTop = edgeLastMouse.map { $0.yFromTop > EdgeZones.topExit } ?? true
        if !edgeTopPinned, outsideTop { setEdgeTop(false) }
        let outsideBottom = edgeLastMouse.map { $0.height - $0.yFromTop > EdgeZones.bottomExit } ?? true
        if !edgeBottomPinned, outsideBottom { scheduleEdgeBottomHide() }
    }

    /// 鼠标在浮出来的缩略图栏或视频控制条上：缩略图栏不收回
    func setEdgeDockHover(_ hovering: Bool) {
        edgeHoveringDock = hovering
        if hovering { cancelEdgeBottomHide() }
    }

    private func cancelEdgeBottomHide() {
        edgeBottomTask?.cancel()
        edgeBottomTask = nil
    }

    private func scheduleEdgeBottomHide() {
        guard edgeBottomRevealed, edgeBottomTask == nil, !edgeHoveringDock, !edgeBottomPinned else { return }
        edgeBottomTask = Task {
            try? await Task.sleep(for: EdgeZones.bottomDelay)
            edgeBottomTask = nil
            guard !Task.isCancelled, !edgeHoveringDock, !edgeBottomPinned else { return }
            setEdgeBottom(false)
        }
    }

    private func setEdgeTop(_ revealed: Bool) {
        guard revealed != edgeTopRevealed else { return }
        withAnimation(.easeOut(duration: 0.25)) { edgeTopRevealed = revealed }
    }

    private func setEdgeBottom(_ revealed: Bool) {
        guard revealed != edgeBottomRevealed else { return }
        withAnimation(.easeOut(duration: 0.25)) { edgeBottomRevealed = revealed }
    }
}

/// 让浮动控制条不淡出的原因（VX-13）：任何一个在，就不淡出、不藏光标；全部放开后重新计 2.5 秒
enum FloatingBarHold: Hashable, Sendable {
    case hover, scrub, volume, speedMenu, wheel, menu
    /// 幻灯片暂停着（含确认框开着）：控制条一直显示，光标不藏（SL-91）
    case slideshowPaused
    /// 展开底片期间保持缩略图开关可见，不打断放映计时。
    case slideshowStrip
    /// 鼠标停在跟着控制条的翻页键上（v0.8 UI-106）。不和控制条自己的 .hover 共用：两处共用时一处的“放开”会抵掉另一处的“按住”（实验 E5）
    case pager
}

/// 浮动控制条的显隐（VX-09 至 VX-20；技术方案第二部分 3.3）。和「自动隐藏控件」那套完全分开，互不读对方的状态
extension BrowserModel {
    /// T、显示菜单、标题栏和放映条共用同一开关。
    var effectiveStripVisible: Bool {
        get { slideshow?.stripVisible ?? stripVisible }
        set {
            guard effectiveStripVisible != newValue else { return }
            if slideshow != nil {
                slideshow?.stripVisible = newValue
                setFloatingBarHold(.slideshowStrip, newValue)
                noteFloatingBarActivity()
            } else {
                withAnimation(settings.reducesMotion ? nil : .easeInOut(duration: 0.25)) { stripVisible = newValue }
            }
        }
    }

    static let floatingBarIdle: Duration = .milliseconds(2500)

    /// 到点淡出时要不要一起藏光标（VX-10、VX-11、VX-18、VX-19）：视频在播、鼠标在窗口内容区里、没有盖在窗口上的框
    nonisolated static func hidesCursorWithFloatingBar(playing: Bool, mouseInWindow: Bool, overlayOpen: Bool) -> Bool {
        playing && mouseInWindow && !overlayOpen
    }

    /// 盖在窗口上的东西开着：确认框、批量框、更新说明、快捷键速查、系统表单（VX-19）
    var floatingBarOverlayOpen: Bool {
        frameRequest != nil || pendingDelete != nil || batchModalOpen || UpdateChecker.shared.sheetRelease != nil || cheatSheetOpen || window?.attachedSheet != nil
    }

    /// 鼠标在窗口里动了：出现并重新计时（光标由系统在鼠标移动时自己恢复，VX-12）
    func noteFloatingBarActivity() {
        showFloatingBar()
        scheduleFloatingBarHide()
    }

    /// 空格、J、L、M（之后还有逗号、句号）：出现并计时，不动光标（VX-14）。打星的数字键不调它（VX-72）
    func revealFloatingBarForKey() {
        showFloatingBar()
        scheduleFloatingBarHide()
    }

    func setFloatingBarHold(_ hold: FloatingBarHold, _ on: Bool) {
        if on {
            floatingBarHolds.insert(hold)
            showFloatingBar()
        } else if floatingBarHolds.remove(hold) != nil, floatingBarHolds.isEmpty {
            scheduleFloatingBarHide()
        }
    }

    private var floatingBarFade: (show: Double, hide: Double) {
        settings.reducesMotion ? (0.1, 0.1) : (0.15, 0.35)   // VX-20
    }

    private func showFloatingBar() {
        guard !floatingBarVisible else { return }
        withAnimation(.easeOut(duration: floatingBarFade.show)) { floatingBarVisible = true }
    }

    /// 照 scheduleHide() 的写法：只把时间点往后推，不新建任务（鼠标移动事件很密）
    private func scheduleFloatingBarHide() {
        floatingBarDeadline = .now + Self.floatingBarIdle
        guard floatingBarTask == nil else { return }
        floatingBarTask = Task {
            while floatingBarDeadline > .now {
                try? await Task.sleep(until: floatingBarDeadline, clock: .continuous)
                if Task.isCancelled { return }
            }
            floatingBarTask = nil
            guard floatingBarHolds.isEmpty, !ShotHooks.keepsChrome else { return }
            if floatingBarVisible {
                withAnimation(.easeOut(duration: floatingBarFade.hide)) { floatingBarVisible = false }
            }
            video.readout = nil   // 逐帧的百分之一秒时间跟控制条一起淡出（VT-23）
            // 幻灯片在放：照片上控制条和光标也一起淡出（SL-88）
            let playing = slideshow.map { !$0.looksPaused } ?? (currentHasVideoBar && video.isPlaying)
            if Self.hidesCursorWithFloatingBar(playing: playing, mouseInWindow: mouseInMainWindow, overlayOpen: floatingBarOverlayOpen) {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
    }

    /// 鼠标此刻在主窗口的内容区里（窗口在最前、没被别的窗口盖住才算）
    private var mouseInMainWindow: Bool {
        guard let window, window.isVisible, let content = window.contentView else { return false }
        let p = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard content.bounds.contains(p) else { return false }
        return NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
    }
}
