import AVFoundation

/// 进度圆点上方的提示文字（技术方案第二部分 3.8）
enum ScrubReadout: Equatable, Sendable {
    /// 逐帧：百分之一秒的时间「0:14.28」（VT-23）
    case frame(String)
    /// 滚轮调进度：「0:22 · +5 秒」（WS1，尽量做）
    case wheel(String)

    var text: String {
        switch self {
        case .frame(let t), .wheel(let t): t
        }
    }
}

/// 逐帧（v0.7 VT2，技术方案第二部分 3.8、附录实验 4）。
/// 走一帧用系统的 `AVPlayerItem.step(byCount:)`；暂停后第一步之前先把时间对齐到屏幕上这一帧的开头，
/// 否则停在后半帧时前进会跳两帧、后退原地不动（实验 4 发现一）。时间只读播放器给的，不按帧号算（发现三）
extension VideoPlayerController {
    /// 新画面最多等这么久（解不出的帧，发现二：时间照走，画面不变，超时照常结束）
    static let frameWait: Duration = .milliseconds(250)

    /// 播放项准备好、时长读出来了才能逐帧（VT-27）
    var isReady: Bool {
        guard let playerItem = player.currentItem else { return false }
        return playerItem.status == .readyToPlay && duration > 0
    }

    /// 走一帧：+1 前进、−1 后退（VT-16）。播放中先暂停（VT-19）。一步没走完时又来的只记最新的一次（VT-18）
    func stepFrame(_ direction: Int) {
        guard direction != 0, isReady, !isScrubbing else { return }
        let direction = direction > 0 ? 1 : -1
        if frameStepping {
            framePending = direction
            return
        }
        if isPlaying { pause() }
        frameStepping = true
        frameTask = Task { [weak self] in
            var next: Int? = direction
            while let d = next, let self, !Task.isCancelled {
                await self.stepOnce(d)
                guard !Task.isCancelled else { return }
                next = self.framePending
                self.framePending = nil
            }
            guard !Task.isCancelled else { return }
            self?.frameStepping = false
            self?.frameTask = nil
        }
    }

    /// 测试用：等正在走的那一串走完
    func waitForFrameSteps() async {
        while let task = frameTask, frameStepping { await task.value }
    }

    /// 拖动进度和恢复播放优先于上一次逐帧。旧任务恢复时不能清掉新请求。
    func interruptFrameStepping() {
        frameTask?.cancel()
        frameTask = nil
        frameStepping = false
        framePending = nil
        frameAligned = false
        readout = nil
    }

    /// 换视频、停止时才拆掉画面输出。
    func resetFrameStepping() {
        interruptFrameStepping()
        if let output = frameOutput, let playerItem = player.currentItem, playerItem.outputs.contains(output) {
            playerItem.remove(output)
        }
        frameOutput = nil
        frameTrack = nil
    }

    // MARK: - 一步

    private func stepOnce(_ direction: Int) async {
        guard let playerItem = player.currentItem, isReady, let current = item else { return }
        if isPlaying { pause() }
        let output = attachFrameOutput(to: playerItem)
        if frameTrack == nil {
            let track = try? await playerItem.asset.loadTracks(withMediaType: .video).first
            guard !Task.isCancelled, player.currentItem === playerItem else { return }
            frameTrack = track
        }
        guard !Task.isCancelled, item == current, player.currentItem === playerItem else { return }
        // 对齐：零容差 seek 到当前时刻让画面输出交出这一帧，再 seek 到这一帧的显示时间
        if !frameAligned {
            let now = playerItem.currentTime()
            await zeroSeek(now)
            guard !Task.isCancelled else { return }
            if let shown = await displayTime(of: output, playerItem: playerItem, near: now) {
                guard !Task.isCancelled else { return }
                await zeroSeek(shown)
            }
            guard !Task.isCancelled, item == current, player.currentItem === playerItem else { return }
            frameAligned = true
        }
        // 到头到尾（VT-21）：前后没有帧就不动。最后一帧上前进必须自己挡（系统会把时间走到等于时长）
        guard hasFrame(direction, from: playerItem.currentTime(), playerItem: playerItem) else {
            showFrameReadout(playerItem)
            return
        }
        playerItem.step(byCount: direction)
        // 等新画面到（最多 250 毫秒），再读播放器给的时间
        let clock = ContinuousClock()
        let deadline = clock.now + Self.frameWait
        while clock.now < deadline, !output.hasNewPixelBuffer(forItemTime: playerItem.currentTime()) {
            if Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(2))
        }
        guard !Task.isCancelled, player.currentItem === playerItem else { return }
        _ = output.copyPixelBuffer(forItemTime: playerItem.currentTime(), itemTimeForDisplay: nil)
        guard item == current else { return }
        showFrameReadout(playerItem)
    }

    private func showFrameReadout(_ playerItem: AVPlayerItem) {
        let t = playerItem.currentTime().seconds
        if t.isFinite { currentTime = t }
        readout = .frame(Formatting.frameClock(currentTime))
    }

    private func attachFrameOutput(to playerItem: AVPlayerItem) -> AVPlayerItemVideoOutput {
        if let frameOutput, playerItem.outputs.contains(frameOutput) { return frameOutput }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        playerItem.add(output)
        frameOutput = output
        frameAligned = false
        return output
    }

    private func zeroSeek(_ time: CMTime) async {
        _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// 屏幕上这一帧的显示时间（办法 C）：等画面输出交出这一帧，问它的 itemTimeForDisplay
    private func displayTime(of output: AVPlayerItemVideoOutput, playerItem: AVPlayerItem, near time: CMTime) async -> CMTime? {
        let clock = ContinuousClock()
        let deadline = clock.now + Self.frameWait
        while clock.now < deadline, !output.hasNewPixelBuffer(forItemTime: time) {
            if Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(2))
        }
        var shown = CMTime.invalid
        guard !Task.isCancelled, output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &shown) != nil, shown.isValid, shown.isNumeric else {
            return nil
        }
        return shown
    }

    /// 从 time 所在的那一帧往 direction 方向还有没有帧。游标只回答「有没有」，不用它给的时间
    /// （它是轨道自己的时间，和影片时间线可以差一点）；问的位置挪到半帧处，差的这一点不会落到相邻那一帧
    private func hasFrame(_ direction: Int, from time: CMTime, playerItem: AVPlayerItem) -> Bool {
        guard let track = frameTrack else { return true }
        let frame = track.minFrameDuration
        let half = frame.isValid && frame.seconds > 0 ? CMTimeMultiplyByRatio(frame, multiplier: 1, divisor: 2)
            : CMTime(value: 1, timescale: 120)
        guard let cursor = track.makeSampleCursor(presentationTimeStamp: CMTimeAdd(time, half)) else { return true }
        return cursor.stepInPresentationOrder(byCount: Int64(direction)) != 0
    }
}

extension Formatting {
    /// 逐帧时的时间：向下取到百分之一秒，「0:14.28」「1:02:14.28」（VT-23；只有数字，中英文相同）
    static func frameClock(_ seconds: Double, locale: Locale = .autoupdatingCurrent) -> String {
        guard seconds.isFinite, seconds >= 0 else { return clock(0, locale: locale) + ".00" }
        // 先加一点再向下取，免得 14.28 这样的浮点数取成 14.27
        let hundredths = Int((seconds * 100 + 1e-6).rounded(.down))
        return clock(Double(hundredths / 100), locale: locale) + String(format: ".%02d", hundredths % 100)
    }
}
