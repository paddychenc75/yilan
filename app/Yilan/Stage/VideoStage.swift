import AVFoundation
import Observation
import SwiftUI

/// 跑单元测试时（一览是测试宿主）播放不出声：测试里播的 river.mp4、实况的小视频都带音轨，会从扬声器放出来。
/// 只给播放的 AVPlayerItem 挂一个音量为 0 的混音，不动播放器的 isMuted / volume（测试要检查它们跟着设置走）。
/// 用户正常打开一览时没有 XCTestConfigurationFilePath，这里什么都不做，产品行为不变
enum TestHostAudio {
    static let silent = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static func silence(_ item: AVPlayerItem) {
        guard silent else { return }
        // 文件里的音轨编号一般是 1、2；多给几个，不存在的编号会被忽略
        let mix = AVMutableAudioMix()
        mix.inputParameters = (1...16).map { id in
            let parameters = AVMutableAudioMixInputParameters()
            parameters.trackID = CMPersistentTrackID(id)
            parameters.setVolume(0, at: .zero)
            return parameters
        }
        item.audioMix = mix
    }
}

/// 视频播放的接入点：切到视频时 prepare，切走时 stop（停止加载）
@MainActor
protocol VideoStageController: AnyObject {
    /// 切到这个视频：准备播放器；默认停在第一帧，设置里打开“自动播放”时直接播放
    func prepare(_ item: MediaItem)
    func play()
    func pause()
    /// 切走：暂停并停止加载（释放 AVPlayerItem）
    func stop()
    var isPlaying: Bool { get }
}

/// 播放控制里的纯计算，方便单独测试
enum VideoTransport {
    /// 快退 / 快进的步长（J / L）
    static let skipSeconds: Double = 5

    /// 跳转目标：限制在 0 到时长之间
    static func seekTarget(from current: Double, by delta: Double, duration: Double) -> Double {
        let target = current + delta
        guard duration.isFinite, duration > 0 else { return max(0, target) }
        return min(max(0, target), duration)
    }

    /// 进度条上某个位置（0…1）对应的时间
    static func time(atFraction fraction: Double, duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        return min(max(0, fraction), 1) * duration
    }

    static func fraction(of time: Double, duration: Double) -> Double {
        guard duration.isFinite, duration > 0, time.isFinite else { return 0 }
        return min(max(0, time / duration), 1)
    }

    /// 已经播到结尾：再按播放时从头开始
    static func isAtEnd(_ time: Double, duration: Double) -> Bool {
        duration > 0 && time >= duration - 0.05
    }

    enum EndAction: Equatable { case restart, stop }

    /// 播到结尾后：设置里打开了“循环播放”就从头再播，否则停在最后一帧
    static func endAction(loop: Bool) -> EndAction { loop ? .restart : .stop }
}

/// 基于 AVPlayer 的播放器。整个窗口共用一个播放器和一个画面层，切换视频时只换 AVPlayerItem
@MainActor
@Observable
final class VideoPlayerController: VideoStageController {
    private(set) var item: MediaItem?
    private(set) var isPlaying = false
    /// 一览导出的短片，画面里已经有特效：按原片显示，不再套一层
    private(set) var hasBuiltInEffect = false
    /// 认出过的短片。翻回来时当场就按原片显示，不先闪一下特效框
    @ObservationIgnored private var knownMovies: Set<MediaItem> = []
    /// 逐帧（VideoStepping.swift）走完一步时也写它
    var currentTime: Double = 0
    private(set) var duration: Double = 0
    /// 已缓冲到的位置（进度条上浅色的一段）
    private(set) var bufferedTime: Double = 0
    private(set) var isMuted = false
    var volume: Float = 1 {
        didSet {
            player.volume = volume
            if volume > 0, isMuted { setMuted(false) }
        }
    }
    /// 正在拖动进度条：这期间不让播放进度覆盖拖动位置
    private(set) var isScrubbing = false

    // MARK: 倍速（v0.7 VT1，技术方案第二部分 3.7）

    /// 倍速菜单的五档（VT-02）
    static let speeds: [Float] = [0.5, 1, 1.25, 1.5, 2]
    /// 选定的倍速。不存盘：控制器整个应用只有一个，所以换视频、换文件夹都保持，退出一览后回到 1×（VT-08）
    private(set) var speed: Float = 1
    /// 幻灯片进行中由幻灯片设成 true：生效的倍速一律 1×，播完不循环（VT-12、SL5）；关掉后回到原来选的倍速
    var slideshowMode = false { didSet { if slideshowMode != oldValue { applyRate() } } }
    /// 播到结尾时叫一次（幻灯片用来换下一张）；在处理循环之前调
    @ObservationIgnored var onPlayedToEnd: (@MainActor () -> Void)?
    @ObservationIgnored var onPausedOutside: (@MainActor () -> Void)?
    /// 幻灯片里换到视频时播不播：不看「自动播放」，由幻灯片按暂停与否决定（SL-49、SL-64）
    @ObservationIgnored var slideshowAutoplay = true
    /// 此刻真正生效的倍速
    var effectiveSpeed: Float { slideshowMode ? 1 : speed }

    // MARK: 逐帧（v0.7 VT2，Stage/VideoStepping.swift）

    /// 进度圆点上方的提示：逐帧时的百分之一秒时间（VT-23）、滚轮调进度的「0:22 · +5 秒」（TW-17）。控制条淡出时清掉
    var readout: ScrubReadout?
    /// 时间已经对齐到当前这一帧的开头（实验 4 发现一）。播放、跳转、拖进度、换视频、循环重播都清掉
    @ObservationIgnored var frameAligned = false
    /// 逐帧用的画面输出：第一次逐帧时才挂到当前的播放项上，换视频时丢掉（平时播放不多拷一份帧）
    @ObservationIgnored var frameOutput: AVPlayerItemVideoOutput?
    /// 当前视频的画面轨道（看前后还有没有帧用）
    @ObservationIgnored var frameTrack: AVAssetTrack?
    /// 一步正在走；走的期间又来的按键只记最新的一次（VT-18）
    @ObservationIgnored var frameStepping = false
    @ObservationIgnored var framePending: Int?
    /// 正在走的那一串（测试等它走完）
    @ObservationIgnored var frameTask: Task<Void, Never>?

    // MARK: 滚轮调进度（v0.7 WS1，Stage/VideoWheelScrub.swift）

    /// 控制条边缘亮起：滚轮现在管控制条（TW-17）。停止滚动 0.8 秒后熄灭
    var wheelGlow = false
    /// 这一次连续滚动开始时的位置（算累计秒数）、上一步的目标（连滚几格在它上面累加）；nil = 不在滚
    @ObservationIgnored var wheelOrigin: Double?
    @ObservationIgnored var wheelLast: Double?
    /// 平滑滚动鼠标累计的量，够 30 算一步（TW-20）
    @ObservationIgnored var wheelSmooth: CGFloat = 0
    /// 触控板左右滑：开始时的进度和手指累计移动的距离（TW-19）
    @ObservationIgnored var wheelSwipe: (fraction: Double, distance: CGFloat)?
    /// 这一次滚到了结尾：播到结尾按停住处理，不循环（TW-16）。别的跳转、播放会清掉
    @ObservationIgnored var wheelHoldsAtEnd = false

    /// 画面层：由大图区挂在图片的位置上，跟着缩放、旋转一起变
    @ObservationIgnored let layer: AVPlayerLayer
    @ObservationIgnored let player: AVPlayer
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var failObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    /// 播放器打不开当前视频（格式不支持、文件损坏等）时通知外面显示出错卡片；第二个参数是系统给的错误说明
    @ObservationIgnored var onPlaybackFailed: (@MainActor (MediaItem, String?) -> Void)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// 拖动前在播：松手后接着播（触控板滑到结尾时由 VideoWheelScrub 改成不播，TW-16）
    @ObservationIgnored var wasPlayingBeforeScrub = false
    @ObservationIgnored private let loopAtEnd: @MainActor () -> Bool
    @ObservationIgnored private let autoplay: @MainActor () -> Bool

    init(loopAtEnd: @escaping @MainActor () -> Bool, autoplay: @escaping @MainActor () -> Bool) {
        self.loopAtEnd = loopAtEnd
        self.autoplay = autoplay
        player = AVPlayer()
        player.actionAtItemEnd = .pause
        // 视频不预加载整段：只有切到它时才开始加载，而且不在后台提前缓冲太多
        player.automaticallyWaitsToMinimizeStalling = true
        layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = nil
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // 停下以后上面的计时不再来，另外盯着播放状态
        stopObservation = player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in
            Task { @MainActor in
                if let self, self.stoppedOutside { self.checkOutsidePause() }
            }
        }
    }

    @ObservationIgnored private var outsideCheck: Task<Void, Never>?
    @ObservationIgnored private var stopObservation: NSKeyValueObservation?

    var isActive: Bool { item != nil }

    // MARK: - VideoStageController

    func prepare(_ item: MediaItem) {
        guard item != self.item else { return }
        if let previous = self.item, previous.hasSameContent(as: item) {
            self.item = item
            return
        }
        stop()
        self.item = item
        hasBuiltInEffect = knownMovies.contains(item)
        let playerItem = AVPlayerItem(url: item.url)
        // 只缓冲前面几秒，不把整段读进来
        playerItem.preferredForwardBufferDuration = 5
        // 变速不变调（VT-07）：显式写明算法，不依赖系统默认（实验 5：.spectral 在 2 倍时有偏差且更费 CPU）
        playerItem.audioTimePitchAlgorithm = .timeDomain
        TestHostAudio.silence(playerItem)
        player.replaceCurrentItem(with: playerItem)
        player.isMuted = isMuted
        player.volume = volume
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didReachEnd() }
        }
        // 播放中途出错
        failObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: playerItem, queue: .main
        ) { [weak self] note in
            let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            MainActor.assumeIsolated { self?.playbackFailed(item, message: message) }
        }
        // 打开时就失败：status 变成 .failed（KVO 回调可能在任意线程，回到主线程再处理）
        statusObservation = playerItem.observe(\.status, options: [.initial, .new]) { @Sendable [weak self] observed, _ in
            guard observed.status == .failed else { return }
            let message = observed.error?.localizedDescription
            Task { @MainActor in self?.playbackFailed(item, message: message) }
        }
        loadTask = Task { [weak self] in
            let seconds = try? await playerItem.asset.load(.duration).seconds
            guard let self, !Task.isCancelled, self.player.currentItem === playerItem else { return }
            if let seconds, seconds.isFinite { self.duration = seconds }
            guard !self.hasBuiltInEffect else { return }
            let marked = await MovieExporter.hasEffect(at: item.url)
            guard marked, !Task.isCancelled, self.player.currentItem === playerItem else { return }
            self.knownMovies.insert(item)
            self.hasBuiltInEffect = true
        }
        if slideshowMode ? slideshowAutoplay : autoplay() { play() }
    }

    func play() {
        guard item != nil else { return }
        interruptFrameStepping()
        if VideoTransport.isAtEnd(currentTime, duration: duration) {
            wheelHoldsAtEnd = false
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = 0
        }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        resetFrameStepping()
        endWheelScrub(force: true)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        player.pause()
        // 释放 AVPlayerItem：停止网络/磁盘读取和解码
        player.replaceCurrentItem(with: nil)
        item = nil
        hasBuiltInEffect = false
        isPlaying = false
        isScrubbing = false
        currentTime = 0
        duration = 0
        bufferedTime = 0
    }

    // MARK: - 控制

    func skip(by seconds: Double) {
        guard item != nil else { return }
        seek(to: VideoTransport.seekTarget(from: currentTime, by: seconds, duration: duration), precise: true)
    }

    func seek(to seconds: Double, precise: Bool) {
        seek(toTime: CMTime(seconds: seconds, preferredTimescale: precise ? 1_000_000_000 : 600),
             seconds: seconds, precise: precise)
    }

    /// 从主播放器进入选帧时保留原始时基。29.97 fps 等帧边界用 600 重新取整可能落到前一帧。
    func seekToFrame(_ time: CMTime) {
        let target: CMTime
        if !time.isNumeric || time.seconds <= 0 {
            target = .zero
        } else if duration > 0 && time.seconds > duration {
            target = CMTime(seconds: duration, preferredTimescale: 1_000_000_000)
        } else {
            target = time
        }
        seek(toTime: target, seconds: target.seconds, precise: true)
    }

    private func seek(toTime time: CMTime, seconds: Double, precise: Bool) {
        interruptFrameStepping()
        wheelHoldsAtEnd = false
        currentTime = seconds
        let tolerance = precise ? CMTime.zero : CMTime(seconds: 0.1, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    func toggleMute() { setMuted(!isMuted) }

    /// 选一档倍速（VT-03）：播放中立刻按新速度播、不停顿；暂停中仍然暂停，下次播放用新速度
    func setSpeed(_ s: Float) {
        guard Self.speeds.contains(s), s != speed else { return }
        speed = s
        applyRate()
    }

    /// 倍速按钮上、菜单里的字：「1×」「1.25×」（中英文相同，VT-01）
    nonisolated static func label(_ s: Float) -> String { String(format: "%g×", Double(s)) }

    /// 生效的倍速交给播放器：只设 defaultRate（play() 和循环时都按它播）；
    /// 正在播时同时设 rate。暂停时不碰 rate（暂停时设 rate 会让视频自己播起来，实验 5）
    private func applyRate() {
        player.defaultRate = effectiveSpeed
        if isPlaying, !isScrubbing, player.rate != 0 { player.rate = effectiveSpeed }
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        player.isMuted = muted
    }

    /// 拖动进度条开始：暂停，松手后恢复
    func beginScrub() {
        guard !isScrubbing else { return }
        interruptFrameStepping()
        isScrubbing = true
        wasPlayingBeforeScrub = isPlaying
        player.pause()
    }

    func scrub(toFraction fraction: Double) {
        seek(to: VideoTransport.time(atFraction: fraction, duration: duration), precise: false)
    }

    func endScrub(atFraction fraction: Double) {
        seek(to: VideoTransport.time(atFraction: fraction, duration: duration), precise: true)
        isScrubbing = false
        guard wasPlayingBeforeScrub else { return }
        // 放映中拖到、滑到结尾就是播完。这时播放器是停着的，系统不会再报“播完”
        if slideshowMode, fraction >= 1 { didReachEnd() } else { play() }
    }

    // MARK: - 播放进度

    private func tick() {
        guard let playerItem = player.currentItem else { return }
        if !isScrubbing {
            let t = player.currentTime().seconds
            if t.isFinite { currentTime = t }
        }
        if duration == 0, playerItem.duration.seconds.isFinite { duration = playerItem.duration.seconds }
        if let range = playerItem.loadedTimeRanges.last?.timeRangeValue {
            let end = range.end.seconds
            if end.isFinite { bufferedTime = end }
        }
        // 外部原因（例如耳机拔出）暂停时同步状态
        if stoppedOutside { checkOutsidePause() }
    }

    private var stoppedOutside: Bool { isPlaying && !isScrubbing && player.timeControlStatus == .paused && player.rate == 0 }

    /// 不是一览按的暂停：摘下 AirPods、系统的媒体键。放映也要跟着显示暂停。
    /// 播到结尾、中途读坏了也会先停一下，稍等它们各自的通知先到，仍停着才算
    private func checkOutsidePause() {
        guard outsideCheck == nil, let playing = player.currentItem else { return }
        outsideCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self else { return }
            self.outsideCheck = nil
            guard self.stoppedOutside, self.player.currentItem === playing, playing.status == .readyToPlay, playing.error == nil else { return }
            self.isPlaying = false
            let now = self.player.currentTime().seconds
            if !VideoTransport.isAtEnd(now, duration: self.duration) { self.onPausedOutside?() }
        }
    }

    private func playbackFailed(_ failed: MediaItem, message: String?) {
        // 已经切到别的视频：旧的错误不管
        guard let item, failed.hasSameContent(as: item) else { return }
        stop()
        onPlaybackFailed?(item, message)
    }

    private func didReachEnd() {
        // 幻灯片中例外，负责人 2026-12-07 定：在幻灯片控制条上用滚轮滚到结尾当作播完，照常换下一张（SL-54、TW-25），
        // 所以 onPlayedToEnd 不看 wheelHoldsAtEnd；平时看视频没有这个回调，按 TW-16 停在结尾
        onPlayedToEnd?()
        // 幻灯片里播完不循环，不看「播完后循环」（SL5）；用滚轮滚到结尾也不循环（TW-16）
        let heldByWheel = wheelHoldsAtEnd
        wheelHoldsAtEnd = false
        switch VideoTransport.endAction(loop: loopAtEnd() && !slideshowMode && !heldByWheel) {
        case .restart:
            frameAligned = false
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            currentTime = 0
            player.play()
            isPlaying = true
        case .stop:
            isPlaying = false
            currentTime = duration
        }
    }
}

/// 视频静帧上的大播放按钮（设计稿 .bigplay：78pt 圆形玻璃）
struct VideoPosterOverlay: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.white)
                .offset(x: 3)
                .frame(width: 78, height: 78)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .systemGlass(Circle(), interactive: true)
        .help(Shortcuts.help(String(localized: "播放"), .videoPlayPause))   // KC-165、v0.8 8.37 KO-17
        .accessibilityLabel("播放")
    }
}
