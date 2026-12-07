import AppKit

/// 滚轮分流（v0.7 TW1、TW2、TW-26；技术方案第二部分 3.9）。
/// `ImageStageView` 的滚轮监听最先问 `routeWheel`：缩略图栏上的鼠标滚轮改成横滚缩略图栏，
/// 控制条上的滚轮吃掉（WS1 滚轮调进度这一版没做），其余照 0.6
extension BrowserModel {
    /// 一格移动两个缩略图（格子 76 + 间距 6，TW-03）
    nonisolated static let stripNotchStep: CGFloat = 2 * (76 + 6)
    /// 一格滚过去的时间
    nonisolated static let stripNotchDuration: TimeInterval = 0.18
    /// 控制条上停止滚动多久放开不淡出（同 TW-17 的 0.8 秒）
    static let barWheelLinger: Duration = .milliseconds(800)

    /// 返回 true：已处理（吃掉）；false：照 0.6 往下走（缩略图条自己滚、切换、缩放）
    func routeWheel(_ event: NSEvent) -> Bool {
        guard !isGrid, edit == nil, let content = window?.contentView else { return false }
        let size = content.bounds.size
        let p = event.locationInWindow
        let layout = StageLayout(size: size, mode: stageMode, panelOpen: infoVisible && current != nil)
        let target = StageZones.wheelTarget(x: p.x, yFromTop: size.height - p.y, layout: layout,
                                            dockShown: stageMode == .normal || edgeBottomRevealed,
                                            stripVisible: stripVisible && current != nil,
                                            // 幻灯片里轮到视频时整条幻灯片控制条都算（TW-25）；轮到照片时控制条上没有进度条，滚轮照样换张
                                            barShown: floatingBarVisible && current?.kind == .video && failure == nil,
                                            barWidth: slideshow != nil ? slideshowRuntime.barWidth : nil)
        switch target {
        case .stage:
            return false
        case .floatingBar:
            // TW-26：控制条上滚轮没有反应（不调进度、不切换、不缩放）；滚的时候控制条不淡出
            noteWheelOnFloatingBar()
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

    /// 是「鼠标滚轮」：一格一格的，或者有精确增量但没有手势阶段的平滑滚动鼠标（TW-04；判断同 ImageStageView.navigate）
    nonisolated static func isMouseWheel(precise: Bool, phaseEmpty: Bool, momentumEmpty: Bool) -> Bool {
        !precise || (phaseEmpty && momentumEmpty)
    }

    /// 缩略图条滚到哪里。delta < 0（大图上会切到下一个的那种滚法）往后滚（TW-02）；
    /// 一格一格的滚轮每格两个缩略图（TW-03），平滑滚动鼠标滚多少移动多少（TW-04）；夹在 0 和最大值之间
    nonisolated static func stripScrollTarget(from base: CGFloat, delta: CGFloat, notched: Bool, maxX: CGFloat) -> CGFloat {
        let limit = max(0, maxX)
        guard delta != 0 else { return min(max(base, 0), limit) }
        let moved = notched ? base + (delta < 0 ? stripNotchStep : -stripNotchStep) : base - delta
        return min(max(moved, 0), limit)
    }

    /// 只动滚动位置，不改当前文件（TW-05、TW-06）
    private func scrollStrip(deltaY: CGFloat, notched: Bool) {
        guard let scroll = stripScrollView else { return }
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
        let target = Self.stripScrollTarget(from: base, delta: deltaY, notched: notched, maxX: maxX)
        let origin = NSPoint(x: target, y: clip.bounds.origin.y)
        if notched && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stripWheelTarget = target
            stripWheelTime = now
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.stripNotchDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(origin)
            } completionHandler: {
                scroll.reflectScrolledClipView(clip)
            }
        } else {
            stripWheelTarget = nil
            clip.setBoundsOrigin(origin)
            scroll.reflectScrolledClipView(clip)
        }
    }

    /// 控制条上滚轮：挂上 .wheel，停止滚动 0.8 秒后放开（VX-13）
    func noteWheelOnFloatingBar() {
        setFloatingBarHold(.wheel, true)
        barWheelRelease?.cancel()
        barWheelRelease = Task { [weak self] in
            try? await Task.sleep(for: Self.barWheelLinger)
            guard !Task.isCancelled else { return }
            self?.setFloatingBarHold(.wheel, false)
        }
    }
}
