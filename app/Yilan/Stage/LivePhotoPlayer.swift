import AVFoundation
import Observation
import QuartzCore

/// 实况照片的小播放器（v0.7 PR2，技术方案第四部分 3.18）：点「实况」标记从头放一遍那段小视频，放完回到照片。
/// 不借用视频那一套（控制条、自动播放、倍速、逐帧都不出现，PR-66、PR-67）：自己一个 AVPlayer，
/// 画面层挂进 ImageStageView 装图片的那个图层里，盖在照片上，缩放、平移、旋转都跟着照片走（PR-62）。
/// 声音跟着视频播放器的静音和音量走（PR-68）：起播时照抄，播放期间盯着 video.isMuted / volume，变了就跟。
/// 只读这段视频，不碰任何文件（spec 第 5 节）
@MainActor
@Observable
final class LivePhotoPlayer {
    /// 正在播的小视频；nil = 没在播（显示照片）
    private(set) var playing: URL?
    /// 已放了多少秒（标记上的「1.2 / 2.8」，PR-63）
    private(set) var elapsed: Double = 0
    /// 时长：悬停提示和播放中的总长（PR-61）。durationURL 是这个时长属于哪一段视频
    private(set) var duration: Double?
    private(set) var durationURL: URL?
    /// 照片在大图区里的显示区域（ImageStageView 的坐标，左上角为原点）：标记贴着它的左上角（PR-60、PR-70）。
    /// 放在这里而不放在 BrowserModel 上：拖动、缩放时每一帧都变，只让标记那一层重画
    var photoFrame: CGRect?

    /// 播放超过这么久还没起来就算播不了（PR-72）
    static let startTimeout: Duration = .seconds(1)

    /// 起播失败
    enum Failure: Error { case unreadable }

    @ObservationIgnored private let audio: VideoPlayerController
    @ObservationIgnored private(set) var player: AVPlayer?
    @ObservationIgnored private var layer: AVPlayerLayer?
    @ObservationIgnored private weak var stage: ImageStageView?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var timeObserver: Any?
    /// 一次播放一个编号：stop 之后迟到的回调认不出自己，什么都不做
    @ObservationIgnored private var generation = 0
    /// 自己放完时叫一次（模型用来收尾，例如测试里等它）
    @ObservationIgnored var onFinish: (() -> Void)?

    init(audio: VideoPlayerController) {
        self.audio = audio
    }

    /// 读这段视频的时长（标记出现时后台读，读到之前提示只写「播放实况」，PR-61）
    func loadDuration(for video: URL) async {
        guard durationURL != video else { return }
        let seconds = try? await AVURLAsset(url: video).load(.duration).seconds
        guard let seconds, seconds.isFinite, seconds > 0 else { return }
        duration = seconds
        durationURL = video
    }

    /// 从头播放一遍。stage 为 nil 时（测试、大图区还没建好）照样播，只是没有画面层。
    /// 读不出、1 秒内没起来：抛 Failure，画面保持照片（PR-72）
    func play(_ video: URL, in stage: ImageStageView?, muted: Bool, volume: Float) async throws {
        stop()
        generation += 1
        let serial = generation
        let item = AVPlayerItem(url: video)
        TestHostAudio.silence(item)
        let player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.isMuted = muted
        player.volume = volume
        player.preventsDisplaySleepDuringVideoPlayback = false
        self.player = player
        playing = video
        elapsed = 0
        if durationURL != video { duration = nil }

        // 等它准备好：失败或 1 秒内没起来就算播不了
        let ready = await Self.waitUntilReady(item, timeout: Self.startTimeout)
        guard serial == generation else { return }   // 等的时候已经被停下或换了一段
        guard ready else {
            stop()
            throw Failure.unreadable
        }
        let total = item.duration.seconds
        if total.isFinite, total > 0 {
            duration = total
            durationURL = video
        }
        // 画面层：盖在照片上，frame 由 ImageStageView 跟着照片摆
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        self.layer = layer
        self.stage = stage
        stage?.setLiveLayer(layer)

        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, serial == self.generation else { return }
                self.stop()
                self.onFinish?()
            }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, serial == self.generation else { return }
                self.elapsed = max(0, time.seconds.isFinite ? time.seconds : 0)
            }
        }
        followAudio(serial)
        player.play()
    }

    /// 停下，拿掉画面层，回到照片（PR-64、PR-65）
    func stop() {
        generation += 1
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if layer != nil { stage?.setLiveLayer(nil) }
        layer = nil
        stage = nil
        if playing != nil { playing = nil }
        if elapsed != 0 { elapsed = 0 }
    }

    /// 播放期间跟着视频播放器的静音和音量（PR-68）。变一次登记一次；停下后（编号变了）不再登记
    private func followAudio(_ serial: Int) {
        withObservationTracking {
            _ = audio.isMuted
            _ = audio.volume
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, serial == self.generation, let player = self.player else { return }
                player.isMuted = self.audio.isMuted
                player.volume = self.audio.volume
                self.followAudio(serial)
            }
        }
    }

    /// 等 AVPlayerItem 准备好；失败或超时返回 false
    private static func waitUntilReady(_ item: AVPlayerItem, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            switch item.status {
            case .readyToPlay: return true
            case .failed: return false
            default: try? await Task.sleep(for: .milliseconds(20))
            }
        }
        return item.status == .readyToPlay
    }
}
