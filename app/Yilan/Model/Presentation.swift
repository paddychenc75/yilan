import AVFoundation
import Observation

/// 顺序和循环仍分别使用原有两个设置，菜单每次只提交一个组合。
enum PresentationOrder: Int, CaseIterable {
    case sequential, repeatAll, random, repeatRandom

    init(shuffled: Bool, loop: Bool) {
        self = shuffled ? (loop ? .repeatRandom : .random) : (loop ? .repeatAll : .sequential)
    }

    var shuffled: Bool { self == .random || self == .repeatRandom }
    var loop: Bool { self == .repeatAll || self == .repeatRandom }
    var title: String {
        switch self {
        case .sequential: String(localized: "顺序播放")
        case .repeatAll: String(localized: "顺序循环")
        case .random: String(localized: "随机播放")
        case .repeatRandom: String(localized: "随机循环")
        }
    }
}

enum PresentationScore: String, CaseIterable, Sendable {
    case single, hall, paper, camera, projector

    init(effect: ViewingEffect) {
        switch effect {
        case .plain: self = .single
        case .hall: self = .hall
        case .paper: self = .paper
        case .camera: self = .camera
        case .projector: self = .projector
        }
    }

    var title: String {
        switch self {
        case .single: String(localized: "窗边")
        case .hall: String(localized: "海平线")
        case .paper: String(localized: "小路")
        case .camera: String(localized: "周末散步")
        case .projector: String(localized: "最后一排")
        }
    }

    var detail: String {
        switch self {
        case .single: String(localized: "轻钢琴与纸面轻触")
        case .hall: String(localized: "钢琴、竖琴与空间回响")
        case .paper: String(localized: "木吉他与相纸声")
        case .camera: String(localized: "电钢琴与机械过片")
        case .projector: String(localized: "旧钢琴与片门声")
        }
    }

    /// 导出短片用的分段素材。应用内放映不知道何时停，用同名的完整循环版。
    var partsName: String { rawValue + "Parts" }

    var cues: [String] {
        switch self {
        case .single: ["touch"]
        case .hall: []
        case .paper: ["lay", "tap"]
        case .camera: ["turn"]
        case .projector: ["gate"]
        }
    }

    static func resource(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "m4a")
    }
}

/// 界面只提交指令。新指令可以撤销未开声的播放，但不能越过暂停或释放播放器的操作。
@MainActor
final class PresentationAudio {
    enum Command: Equatable, Sendable {
        /// `music` 是用户自己的文件，有它时不放自带配乐和换片声
        case play(PresentationScore, volume: Float, image: URL?, music: URL? = nil)
        case pause, stop
    }

    protocol Output: Actor {
        func apply(_ command: Command) async -> Bool
    }

    private let output: any Output
    private var pending: Task<Void, Never>?

    init(output: any Output = PresentationAudioPlayer()) {
        self.output = output
    }

    deinit { pending?.cancel() }

    @discardableResult
    func send(_ command: Command, onFailure: @escaping @MainActor () -> Void = {}) -> Task<Void, Never> {
        let previous = pending
        previous?.cancel()
        let task = Task { [output] in
            await previous?.value
            if case .play = command, Task.isCancelled { return }
            let success = await output.apply(command)
            if !success && !Task.isCancelled { onFailure() }
        }
        pending = task
        return task
    }

    func pause() { send(.pause) }
    func stop() { send(.stop) }
}

/// 音频设备的首次启动、暂停和销毁都可能同步等待系统服务，播放器始终留在同一条串行队列上。
private actor PresentationAudioPlayer: PresentationAudio.Output {
    private let queue = DispatchSerialQueue(label: "com.yilan.presentation.audio", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var track: AVAudioPlayer?
    private var cues: [AVAudioPlayer] = []
    private var loaded: Source?
    private var lastImage: URL?

    private enum Source: Equatable { case score(PresentationScore), music(URL) }

    private func player(_ name: String) -> AVAudioPlayer? {
        guard let url = PresentationScore.resource(name) else { return nil }
        return try? AVAudioPlayer(contentsOf: url)
    }

    func apply(_ command: PresentationAudio.Command) -> Bool {
        switch command {
        case .stop: stop()
        case .pause: pause()
        case let .play(score, volume, image, music): return play(score, volume: volume, image: image, music: music)
        }
        return true
    }

    private func play(_ score: PresentationScore, volume: Float, image: URL?, music: URL?) -> Bool {
        let source = music.map(Source.music) ?? .score(score)
        // 已经打开的文件被移走后还能响一阵，换片时发现就换回自带配乐
        if let music, !MusicFile.exists(music) { return false }
        let turn = lastImage != nil && image != nil && lastImage != image
        if source != loaded {
            stop()
            guard !Task.isCancelled else { return true }
            let opened = if let music { try? AVAudioPlayer(contentsOf: music) } else { player(score.rawValue) }
            guard let opened else { return false }
            track = opened
            opened.numberOfLoops = -1
            cues = music == nil ? score.cues.compactMap { player($0) } : []
            loaded = source
        }
        guard let track else { return false }
        guard !Task.isCancelled else { return true }
        if !track.isPlaying {
            // 启动过程中可能已经切到视频、暂停或退出。确认仍需播放后才放出声音。
            track.volume = 0
            guard track.play() else { return false }
            guard !Task.isCancelled else { track.pause(); return true }
        }
        lastImage = image
        track.volume = TestHostAudio.silent ? 0 : volume * 0.76
        if turn {
            for effect in cues {
                guard !Task.isCancelled else { break }
                effect.volume = 0
                effect.currentTime = 0
                effect.play()
                guard !Task.isCancelled else { effect.stop(); break }
                effect.volume = TestHostAudio.silent ? 0 : volume * 0.84
            }
        }
        return true
    }

    private func pause() {
        track?.pause()
        for effect in cues { effect.stop() }
    }

    private func stop() {
        pause()
        track = nil
        cues.removeAll()
        loaded = nil
        lastImage = nil
    }
}

/// 面板与快捷键读取同一份草稿。试听退出后不留播放器，手选曲目和静音分开。
@MainActor @Observable
final class PresentationOptions {
    var fromBeginning = false
    var effect: ViewingEffect?
    /// 照片配声选了哪一种。改了就记进设置，重启后还在（VA6-33）
    var sound = PresentationSound.follow { didSet { settings?.presentationSound = sound.stored } }
    /// 用户自己选的那一首，只记一首。换回自带后仍留在菜单里
    var music: URL? { didSet { settings?.presentationMusic = music?.path } }
    var musicMissing = false
    /// 画面上显示不显示拍摄日期，放映和导出短片共用，重启后还在（VA6-37）
    var date = PhotoDateStyle.none { didSet { settings?.presentationDate = date } }
    /// 本次放映提前读到的拍摄信息。文件夹的索引读到后以索引为准
    var records: [URL: CaptureRecord] = [:]
    /// 本次放映里环幕和无特效的日期进行到哪了，每次开播从头记
    var cue = PhotoDateCue()
    @ObservationIgnored var cueURL: URL?
    /// 测试里换成“没有声音设备”
    @ObservationIgnored var hasOutput: () -> Bool = { AudioDevice.hasOutput }
    /// 选完音乐后加一，放映选项重新打开
    var reopened = 0
    @ObservationIgnored var settings: AppSettings?
    /// 手选的自带配乐；跟随特效或用自己的音乐时没有
    var score: PresentationScore? {
        get { if case .score(let score) = sound { score } else { nil } }
        set { sound = newValue.map(PresentationSound.score) ?? .follow }
    }
    var auditioning = false
    let audio = PresentationAudio()
    @ObservationIgnored var auditionTask: Task<Void, Never>?
    @ObservationIgnored var resumeVideo: (() -> Void)?

    func endAudition(resume: Bool = true) {
        auditionTask?.cancel()
        auditionTask = nil
        if auditioning { audio.stop() }
        auditioning = false
        if resume { resumeVideo?() }
        resumeVideo = nil
    }

    /// 起点和特效只针对本次放映。间隔、顺序和手选配声独立保留。
    func endDraft(resume: Bool = true) {
        endAudition(resume: resume)
        fromBeginning = false
        effect = nil
    }
}

struct PresentationPlan {
    let list: [MediaItem]
    let movieItems: [MediaItem]
    /// 从起点绕一圈的完整一轮，放映中改成循环、随机时用；前 tail 项是不循环时要放的
    let scope: SlideshowScope
    let offset: Int
    let picked: Bool
    let skipped: Int
    let photoCount: Int
    var videoCount: Int { list.count - photoCount }

    init(source: [MediaItem], selection: Set<URL>?, start: URL?, photosOnly: Bool,
         wraps: Bool = false, unavailable: URL? = nil) {
        let selected = selection.map { BrowserModel.selectedInOrder(source, $0) } ?? source
        let visible = unavailable.map { url in selected.filter { $0.url != url } } ?? selected
        movieItems = visible
        picked = selection != nil
        skipped = (selection?.count ?? selected.count) - visible.count
        // 起点按原队列定位，再过滤视频。否则从视频开始「只放照片」会跳回之前的照片。
        let first = start.flatMap { url in visible.firstIndex { $0.url == url } } ?? 0
        offset = first
        let usable = { (items: ArraySlice<MediaItem>) in photosOnly ? items.filter { $0.kind == .image } : Array(items) }
        let ahead = usable(visible[first...]), before = usable(visible[..<first])
        scope = SlideshowScope(urls: (ahead + before).map(\.url), tail: wraps ? ahead.count + before.count : ahead.count)
        list = wraps ? ahead + before : ahead
        photoCount = list.count { $0.kind == .image }
    }

    var previews: [MediaItem] {
        guard list.count > 5 else { return list }
        return (0..<5).map { list[($0 * (list.count - 1) + 2) / 4] }
    }

    func duration(interval: Int, videoDurations: [URL: Double]) -> Double? {
        var sum = Double(photoCount) * Double(interval)
        for item in list where item.kind == .video {
            guard let value = videoDurations[item.url], value.isFinite, value > 0 else { return nil }
            sum += value
        }
        return sum
    }
}

struct PresentationOrigin {
    private(set) var grid: GridSelectionState?
    let gridAnchor: (url: URL, minY: CGFloat, scrollY: CGFloat)?
    let picking: Bool
    private(set) var preview: GridSelectionState?
    let effect: ViewingEffect
    private(set) var pausedVideo: URL?
    let time: Double
    let fill: Bool

    mutating func rename(_ map: [URL: URL]) {
        grid = grid?.renamed(map)
        preview = preview?.renamed(map)
        pausedVideo = pausedVideo.map { map[$0] ?? $0 }
    }
}

extension BrowserModel {
    var presentationOptions: PresentationOptions { slideshowRuntime.options }
    var presentationOrder: PresentationOrder {
        PresentationOrder(shuffled: settings.slideshowShuffle, loop: settings.slideshowLoop)
    }

    func choosePresentationOrder(_ order: PresentationOrder) {
        if order.loop != settings.slideshowLoop { toggleSlideshowLoop() }
        if order.shuffled != settings.slideshowShuffle { toggleSlideshowShuffle() }
    }

    var presentationSelection: Set<URL>? {
        if isPicking { return grid.selection.union(hiddenPicks) }
        return previewSelection?.selection.union(hiddenPicks)
    }

    var canStartPresentation: Bool {
        guard slideshow == nil, canToggleSlideshow else { return false }
        let blocked = failure == nil ? nil : failureItem
        if isPicking { return selectedItems.contains { $0 != blocked } }
        if let picked = previewSelection { return items.contains { $0 != blocked && picked.selection.contains($0.url) } }
        return items.contains { $0 != blocked }
    }

    func presentationPlan(photosOnly: Bool = false) -> PresentationPlan {
        let picked = presentationSelection
        let start = isGrid || picked != nil || presentationOptions.fromBeginning ? nil : current?.url
        return PresentationPlan(source: items, selection: picked, start: start, photosOnly: photosOnly,
                                wraps: presentationOrder != .sequential, unavailable: failure == nil ? nil : failureItem?.url)
    }

    func togglePresentation() {
        if slideshow != nil { stopSlideshow() } else { startPresentation() }
    }

    func startPresentation() { startPresentation(photosOnly: false) }

    func startPresentation(photosOnly: Bool, gridTarget: MediaItem? = nil) {
        let plan: PresentationPlan
        if let target = gridTarget {
            // 网格单项右键按命中项开播。选片时临时只放这一项，普通浏览从这里向后放。
            // 构造临时队列不能先改选区，否则退出时保存下来的就是错误的勾选。
            guard isGrid, canSwitchView, slideshow == nil, canToggleSlideshow, items.contains(target),
                  failure == nil || failureItem != target else { return }
            plan = PresentationPlan(source: items, selection: isPicking ? [target.url] : nil,
                                    start: target.url, photosOnly: photosOnly,
                                    wraps: presentationOrder != .sequential,
                                    unavailable: failure == nil ? nil : failureItem?.url)
        } else {
            guard canStartPresentation else { return }
            plan = presentationPlan(photosOnly: photosOnly)
        }
        guard let first = plan.list.first else { return }
        let options = presentationOptions
        // 首项可能在当前可见范围以外。必须在放映将焦点切到首项之前记录浏览位置。
        let origin = PresentationOrigin(grid: isGrid ? grid : nil, gridAnchor: isGrid ? gridGeometry?.visibleAnchor() : nil,
                                        picking: isPicking, preview: previewSelection,
                                        effect: viewingEffect,
                                        pausedVideo: cameFromGrid && !video.isPlaying ? video.item?.url : nil,
                                        time: video.currentTime, fill: fillWindow)
        if let effect = options.effect { viewingEffect = effect }
        options.endDraft(resume: false)
        startSlideshow(from: first, plan: plan, origin: origin)
    }

    /// 放映途中改筛选或移走文件时，同时收拾可见和隐藏的勾选。退出放映与 G 回网格共用。
    func restoredPresentationGrid(_ saved: GridSelectionState, picking: Bool) -> GridSelectionState {
        var state = saved
        if picking {
            state.selection.formUnion(hiddenPicks)
            hiddenPicks = state.selection.intersection(allItems.map(\.url)).subtracting(itemURLs)
        }
        return GridSelection.reconcile(state, items: gridEntryURLs, oldItems: gridKnownURLs)
    }

    func restorePresentation(_ origin: PresentationOrigin) {
        if let saved = origin.grid {
            let restored = restoredPresentationGrid(saved, picking: origin.picking)
            gridReturnAnchor = origin.gridAnchor
            previewSelection = origin.picking ? saved : nil
            setViewMode(.grid, remember: false, returningFromShow: true)
            pickingMode = origin.picking
            setGridSelection(restored, scrollToFocus: true)
            fillWindow = origin.fill
        } else {
            previewSelection = origin.preview
            if let url = origin.pausedVideo, let index = items.firstIndex(where: { $0.url == url }) {
                select(index)
                video.pause()
                video.seek(to: origin.time, precise: true)
            }
        }
    }

    var presentationScore: PresentationScore {
        presentationOptions.score ?? PresentationScore(effect: presentationOptions.effect ?? viewingEffect)
    }

    func syncPresentationSound() {
        let audio = presentationOptions.audio
        guard let session = slideshow else { return }
        guard !session.looksPaused, !video.isMuted, video.volume > 0,
              current?.kind == .image, session.phase != .failed else {
            audio.pause()
            return
        }
        guard session.phase == .timing, slideshowRuntime.clock.manual == nil else { return }
        let music = presentationMusic
        audio.send(.play(presentationScore, volume: video.volume, image: session.showing, music: music)) { [weak self] in
            self?.presentationAudioFailed(music)
        }
    }

    func presentationAudioFailed(_ music: URL? = nil) {
        // 没有出声的设备时怪不到音乐文件：用户选的那首留着，接上设备就能放
        if let music, presentationOptions.hasOutput() {
            Task { presentationMusicFailed(music, missing: await MusicFile.missing(music)) }
            return
        }
        if slideshow != nil {
            // 每换一张都会再试一次，提示一次放映只出一回
            guard slideshow?.audioNoticed == false else { return }
            slideshow?.audioNoticed = true
        }
        showToast(symbol: "speaker.slash", text: String(localized: "暂时无法播放背景音乐"), tone: .warning, duration: 3)
    }

    func togglePresentationAudition() {
        let options = presentationOptions
        if options.auditioning { options.endAudition(); return }
        guard slideshow == nil, !video.isMuted, video.volume > 0 else { return }
        if video.isPlaying, let url = video.item?.url {
            video.pause()
            options.resumeVideo = { [weak self] in
                guard let self, self.slideshow == nil, self.video.item?.url == url, !self.video.isPlaying else { return }
                self.video.play()
            }
        }
        stopLivePhoto()
        restartPresentationAudition()
    }

    /// 切歌只更换试听和计时，保留最初暂停的视频，直至本轮试听结束。
    func restartPresentationAudition() {
        let options = presentationOptions
        options.auditionTask?.cancel()
        guard slideshow == nil, !video.isMuted, video.volume > 0 else {
            options.endAudition()
            return
        }
        let music = presentationMusic
        options.audio.send(.play(presentationScore, volume: video.volume, image: nil, music: music)) { [weak self, weak options] in
            guard let options, options.auditioning else { return }
            // 自己的音乐放不出来时换回自带的，试听不停
            if let music, options.hasOutput() { self?.presentationAudioFailed(music); return }
            options.endAudition()
            self?.presentationAudioFailed()
        }
        options.auditioning = true
        options.auditionTask = Task { @MainActor [weak options] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            options?.endAudition()
        }
    }
}
