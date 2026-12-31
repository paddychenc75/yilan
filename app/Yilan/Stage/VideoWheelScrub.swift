import Foundation

/// 滚轮调进度的纯计算（v0.7 WS1，技术方案第二部分 3.9）
extension VideoTransport {
    /// 鼠标滚轮一格一步：时长不到 1 分钟是 1 秒，否则 5 秒（TW-14、TW-30）。按视频本身的时间，不随倍速变（VT-10）
    static func wheelStep(duration: Double) -> Double {
        duration < 60 ? 1 : 5
    }

    /// 平滑滚动鼠标：累计够这么多算一步（TW-20，和 ImageStageView.navigate 的阈值一致）
    static let smoothWheelThreshold: CGFloat = 30

    /// 平滑滚动鼠标累计 delta，返回这次凑够了几步（带方向，和 delta 同号），余下的留在 accumulated 里
    static func smoothWheelSteps(_ accumulated: inout CGFloat, adding delta: CGFloat) -> Int {
        accumulated += delta
        let steps = Int(accumulated / smoothWheelThreshold)
        accumulated -= CGFloat(steps) * smoothWheelThreshold
        return steps
    }
}

/// 滚轮在控制条上调进度（WS1）：提示「0:22 · +5 秒」、边缘亮起，停止滚动 0.8 秒后一起消失（由模型的计时调 endWheelScrub）
extension VideoPlayerController {
    /// 进度圆点上方的提示文字：新的时间 + 这一次连续滚动累计的秒数（TW-17）。负号是「−」（U+2212）
    nonisolated static func wheelReadout(time: Double, moved: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let clock = Formatting.clock(time, locale: locale)
        let seconds = Int(abs(moved).rounded())
        if moved < 0, seconds > 0 {
            return String(localized: "\(clock) · −\(seconds) 秒", comment: "滚轮往回调进度时圆点上方的提示；%1$@ 是新时间，%2$lld 是累计后退的秒数（TW-17）")
        }
        return String(localized: "\(clock) · +\(seconds) 秒", comment: "滚轮往前调进度时圆点上方的提示；%1$@ 是新时间，%2$lld 是累计前进的秒数（TW-17）")
    }

    /// 鼠标滚轮一格：direction +1 前进、−1 后退（TW-14、TW-15）。夹在头尾之间，到头到尾停住（TW-16）；
    /// 播放中跳过去接着播，暂停中保持暂停（TW-18）。没准备好时没有反应（TW-24）
    func wheelStep(_ direction: Int) {
        guard direction != 0, isReady, !isScrubbing, wheelSwipe == nil else { return }
        let origin = wheelOrigin ?? currentTime
        let base = wheelLast ?? currentTime
        let step = VideoTransport.wheelStep(duration: duration) * (direction > 0 ? 1 : -1)
        let target = VideoTransport.seekTarget(from: base, by: step, duration: duration)
        seek(to: target, precise: true)
        wheelOrigin = origin
        wheelLast = target
        wheelHoldsAtEnd = target >= duration
        showWheelReadout(target, origin: origin)
    }

    /// 触控板左右滑（TW-19）：手指每滑过控制条宽度的 1%，进度变化总时长的 1%；向右前进。惯性部分由调用方丢掉
    enum SwipePhase { case began, changed, ended }

    func wheelSwipe(_ phase: SwipePhase, fingerDX: CGFloat, barWidth: CGFloat) {
        guard isReady, barWidth > 0 else { return }
        if wheelSwipe == nil {
            guard phase != .ended, !isScrubbing else { return }
            wheelOrigin = wheelOrigin ?? currentTime
            wheelSwipe = (VideoTransport.fraction(of: currentTime, duration: duration), 0)
            beginScrub()
        }
        guard var swipe = wheelSwipe else { return }
        swipe.distance += fingerDX
        let fraction = min(max(swipe.fraction + Double(swipe.distance / barWidth), 0), 1)
        let target = VideoTransport.time(atFraction: fraction, duration: duration)
        if phase == .ended {
            wheelSwipe = nil
            // 放映中滑到结尾当作播完，换下一张（SL-54）；提示跟着这段视频一起收掉
            if fraction >= 1, slideshowMode, wasPlayingBeforeScrub {
                endScrub(atFraction: fraction)
                endWheelScrub(force: true)
                return
            }
            // 滑到结尾就停住：不从头再播、不循环（TW-16）
            if fraction >= 1 { wasPlayingBeforeScrub = false }
            endScrub(atFraction: fraction)
            wheelLast = target
            wheelHoldsAtEnd = target >= duration
        } else {
            wheelSwipe = swipe
            scrub(toFraction: fraction)
        }
        showWheelReadout(target, origin: wheelOrigin ?? target)
    }

    private func showWheelReadout(_ target: Double, origin: Double) {
        wheelGlow = true
        readout = .wheel(Self.wheelReadout(time: target, moved: target - origin))
    }

    /// 停止滚动 0.8 秒后（或换视频）：提示和亮边一起消失，下一次滚动重新累计。
    /// 触控板还按着没松开时不收（force 除外）；force 时只清状态、不再跳转
    func endWheelScrub(force: Bool = false) {
        if wheelSwipe != nil {
            guard force else { return }
            wheelSwipe = nil
        }
        wheelOrigin = nil
        wheelLast = nil
        wheelSmooth = 0
        if wheelGlow { wheelGlow = false }
        if case .wheel = readout { readout = nil }
    }
}
