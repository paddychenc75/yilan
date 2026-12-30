import AppKit

/// 滚轮分流（v0.7 TW1、TW2、WS1；技术方案第二部分 3.9）。
/// `ImageStageView` 的滚轮监听最先问 `routeWheel`：缩略图栏上的鼠标滚轮改成横滚缩略图栏，
/// 控制条上的滚轮调进度（WS1），其余照 0.6
extension BrowserModel {
    /// 一格移动两个缩略图（格子 76 + 间距 6，TW-03）
    nonisolated static let stripNotchStep: CGFloat = 2 * (76 + 6)
    /// 一格滚过去的时间
    nonisolated static let stripNotchDuration: TimeInterval = 0.18
    /// 控制条上停止滚动多久放开不淡出（同 TW-17 的 0.8 秒）
    static let barWheelLinger: Duration = .milliseconds(800)

    /// 返回 true：已处理（吃掉）；false：照 0.6 往下走（缩略图条自己滚、切换、缩放）
    func routeWheel(_ event: NSEvent) -> Bool {
        guard !isGrid, let content = window?.contentView else { return false }
        // 边栏停靠时看图区那一层从边栏右边开始：窗口坐标减去边栏宽（v0.8 SB-05）；看图区再往里 16（SB-196）；在边栏上滚的不归这里
        let inset = sidebarInset
        let size = CGSize(width: content.bounds.width - inset, height: content.bounds.height)
        let p = NSPoint(x: event.locationInWindow.x - inset, y: event.locationInWindow.y)
        guard p.x >= 0 else { return false }
        let layout = StageLayout(size: size, mode: stageMode, panelOpen: infoVisible && current != nil,
                                 stageInset: stageContentInset, slideshowCount: slideshow == nil ? nil : slideshowTotal)
        let target = StageZones.wheelTarget(x: p.x, yFromTop: size.height - p.y, layout: layout,
                                            dockShown: stageMode == .normal || edgeBottomRevealed,
                                            stripVisible: effectiveStripVisible && current != nil,
                                            barShown: wheelBarShown, barWidth: wheelBarWidth)
        switch target {
        case .stage:
            return false
        case .floatingBar:
            // WS1：控制条上滚轮调进度；一律不往下传（不切换、不缩放，TW-21）；滚的时候控制条不淡出
            noteWheelOnFloatingBar()
            // 触控板左右滑按此刻这条控制条的宽算（TW-19；幻灯片里是幻灯片控制条，TW-25）
            scrubWithWheel(event, barWidth: wheelBarWidth ?? layout.floatingBarWidth)
            return true
        case .strip:
            // 触控板、⇧ + 滚轮、左右为主：放行给缩略图条，和 0.6 相同（TW-07）
            guard Self.isMouseWheel(precise: event.hasPreciseScrollingDeltas, phaseEmpty: event.phase.isEmpty,
                                    momentumEmpty: event.momentumPhase.isEmpty),
                  !event.modifierFlags.contains(.shift),
                  abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) else { return false }
            scrollStrip(deltaY: event.scrollingDeltaY, notched: !event.hasPreciseScrollingDeltas)
            return true   // 一屏放得下时也吃掉，不切换文件（TW-10）
        }
    }

    /// 滚轮分流里有没有控制条那一块：当前是能播放的视频且浮动控制条没淡出（TW-14、TW-23）。
    /// 幻灯片里同一套：轮到视频时整条幻灯片控制条都算（TW-25）；轮到照片、动图、实况照片时控制条上没有进度条，
    /// 为假，落到画面，滚轮照样换张（SL-63）。幻灯片控制条和视频控制条共用 floatingBarVisible
    var wheelBarShown: Bool { floatingBarVisible && currentHasVideoBar }

    /// 控制条此刻的宽：幻灯片进行中是幻灯片控制条报上来的宽（按内容定宽，TW-25）；nil = 视频控制条（layout.floatingBarWidth）
    var wheelBarWidth: CGFloat? { slideshow != nil ? slideshowRuntime.barWidth : nil }

    /// 是「鼠标滚轮」：一格一格的，或者有精确增量但没有手势阶段的平滑滚动鼠标（TW-04；判断同 ImageStageView.navigate）
    nonisolated static func isMouseWheel(precise: Bool, phaseEmpty: Bool, momentumEmpty: Bool) -> Bool {
        !precise || (phaseEmpty && momentumEmpty)
    }

    /// 缩略图条滚到哪里。delta < 0（大图上会切到下一个的那种滚法）往后滚（TW-02）；
    /// 一格一格的滚轮每格两个缩略图（TW-03），平滑滚动鼠标滚多少移动多少（TW-04）；夹在 0 和最大值之间
    nonisolated static func stripScrollTarget(from base: CGFloat, delta: CGFloat, notched: Bool, maxX: CGFloat,
                                              step: CGFloat = stripNotchStep) -> CGFloat {
        let limit = max(0, maxX)
        guard delta != 0 else { return min(max(base, 0), limit) }
        let moved = notched ? base + (delta < 0 ? step : -step) : base - delta
        return min(max(moved, 0), limit)
    }

    /// 只动滚动位置，不改当前文件（TW-05、TW-06）。
    /// 交给缩略图条自己的 ScrollPosition 去滚（stripScroller），不直接改 NSClipView：绕过 SwiftUI 改的位置它不知道，
    /// macOS 15 上缩略图条一刷新（指针下换了一格、悬停提示出来）就被拉回它记着的位置，滚动来回抽搐
    func scrollStrip(deltaY: CGFloat, notched: Bool) {
        guard let scroll = stripScrollView, let scroller = stripScroller else { return }
        let clip = scroll.contentView
        let maxX = clip.documentRect.width - clip.bounds.width
        guard maxX > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // 连滚几格：上一格的动画还没走完时，在它的目标上累加
        let base: CGFloat
        if notched, let last = stripWheelTarget, now - stripWheelTime < Self.stripNotchDuration + 0.05 {
            base = last
        } else {
            base = clip.bounds.origin.x
        }
        let metrics = StripMetrics.presentation
        let step = slideshow == nil ? Self.stripNotchStep : 2 * (metrics.thumb.width + metrics.spacing)
        let target = Self.stripScrollTarget(from: base, delta: deltaY, notched: notched, maxX: maxX, step: step)
        let animated = notched && !settings.reducesMotion
        if animated {
            stripWheelTarget = target
            stripWheelTime = now
        } else {
            stripWheelTarget = nil
        }
        scroller(target, animated)
    }

    /// 控制条上滚轮：挂上 .wheel，停止滚动 0.8 秒后放开，提示和亮边一起消失（VX-13、TW-17）
    func noteWheelOnFloatingBar() {
        setFloatingBarHold(.wheel, true)
        barWheelRelease?.cancel()
        barWheelRelease = Task { [weak self] in
            try? await Task.sleep(for: Self.barWheelLinger)
            guard !Task.isCancelled, let self else { return }
            self.video.endWheelScrub()
            self.setFloatingBarHold(.wheel, false)
        }
    }

    /// 控制条上的一次滚动换成进度（WS1）。鼠标滚轮一格一步（TW-14），平滑滚动鼠标累计够一格算一步（TW-20），
    /// 方向和大图上相同：delta < 0（大图上会切到下一个的那种）前进（TW-15）。
    /// 触控板左右滑连续拖进度，惯性部分不算，上下滑吃掉（TW-19）。没准备好时只吃掉（TW-24）
    func scrubWithWheel(_ event: NSEvent, barWidth: CGFloat) {
        guard currentHasVideoBar, video.isReady else { return }
        if Self.isMouseWheel(precise: event.hasPreciseScrollingDeltas, phaseEmpty: event.phase.isEmpty,
                             momentumEmpty: event.momentumPhase.isEmpty) {
            // 上下滚为主；横向滚轮（⇧ 或左右滚的鼠标）也按同样的方向算
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
            guard delta != 0 else { return }
            if !event.hasPreciseScrollingDeltas {
                video.wheelStep(delta < 0 ? 1 : -1)
            } else {
                let steps = VideoTransport.smoothWheelSteps(&video.wheelSmooth, adding: delta)
                for _ in 0..<abs(steps) { video.wheelStep(steps < 0 ? 1 : -1) }
            }
            return
        }
        guard event.momentumPhase.isEmpty else { return }   // 惯性部分不算
        let phase: VideoPlayerController.SwipePhase
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            phase = .ended
        } else if event.phase.contains(.began) {
            phase = .began
        } else {
            phase = .changed
        }
        // 上下滑：没有反应（已经开始的左右滑照常收尾）
        guard video.wheelSwipe != nil || abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
        // 还原成手指移动的方向：向右是前进
        let finger = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        video.wheelSwipe(phase, fingerDX: finger, barWidth: barWidth)
    }
}
