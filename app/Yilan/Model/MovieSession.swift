import AppKit
import Observation
import SwiftUI

/// 预览只保留一份渲染缓存。拖动时过期的请求不再排队解码。
private actor MoviePreview {
    private var plan: MoviePlan?
    private var renderer: MovieRenderer?

    func image(_ plan: MoviePlan, at time: Double) throws -> CGImage {
        try Task.checkCancellation()
        if renderer == nil || self.plan != plan {
            self.plan = plan
            renderer = MovieRenderer(plan: plan)
        }
        return try renderer!.image(frame: plan.frame(at: time))
    }
}

@Observable @MainActor
final class MovieSession: Identifiable {
    enum Phase: Equatable {
        case editing, writing, stopping, failed(String), saved(URL)
    }

    let id = UUID()
    let scope: MovieScope
    let resumeVideo: URL?
    let originGeneration: Int
    private let rotated: URL?
    private let rotation: Int
    private let volume: Float
    private let ambientBackground: Bool
    private let reduceMotion: Bool
    private let preview = MoviePreview()
    private let audio = MoviePreviewAudio()
    @ObservationIgnored private var pendingAudioPause: Task<Void, Never>?
    @ObservationIgnored private var playback: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var dates: [URL: Double]
    @ObservationIgnored private var missingDates: [MediaItem]

    var name: String
    var effect: ViewingEffect
    var interval: Int
    var height = 1080
    var order = MovieScope.Order.grid
    var showCaption = false
    /// 和放映共用同一个选择，在这里换了放映也跟着换（VX2-09）
    let options: PresentationOptions
    var dateStyle: PhotoDateStyle {
        get { options.date }
        set { options.date = newValue }
    }
    var score: PresentationScore? {
        get { options.score }
        set { options.score = newValue }
    }
    var music: URL? { options.sound == .music ? options.music : nil }
    /// 导出途中文件不见了，成片换用的说明，写在“短片已导出”下面（VX2-11）
    private(set) var substitution: String?
    /// 打不开、不放进短片的照片。预览碰到或导出前查到就记下
    private(set) var unreadable = Set<URL>()
    /// 画面上方的提示条，按钮是“选择音乐”
    private(set) var toast: String?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored var musicFailed: (URL, Bool) -> Void = { _, _ in }
    var muted: Bool
    private(set) var phase = Phase.editing
    private(set) var progress = 0.0
    private(set) var seconds = 0.0
    private(set) var playing = false
    private(set) var image: CGImage?
    private(set) var notice: String?
    private(set) var loadingDates = false
    private(set) var photos = [MoviePhoto]()
    var writing: Bool { phase == .writing || phase == .stopping }
    var duration: Double { Double(photos.count * interval) }
    var resolvedScore: PresentationScore { score ?? PresentationScore(effect: effect) }
    var fileName: String {
        var stem = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".mp4") { stem.removeLast(4) }
        if stem.isEmpty || stem == "." || stem == ".." { stem = String(localized: "照片短片") }
        return String(stem.prefix(100)).replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-") + ".mp4"
    }

    init(model: BrowserModel, scope: MovieScope, reduceMotion: Bool) {
        self.scope = scope
        self.reduceMotion = reduceMotion
        name = model.folderURL?.lastPathComponent ?? String(localized: "照片短片")
        effect = model.viewingEffect
        interval = model.settings.slideshowInterval
        options = model.presentationOptions
        ambientBackground = model.settings.ambientBackground
        muted = model.video.isMuted || model.video.volume == 0
        volume = model.video.volume > 0 ? model.video.volume : 1
        resumeVideo = model.video.isPlaying ? model.video.item?.url : nil
        originGeneration = model.slideshowRuntime.observeGeneration
        rotated = model.current?.url
        rotation = model.rotation
        dates = [:]
        missingDates = []
        for item in scope.source {
            if let record = model.captureRecords[item.url] { dates[item.url] = record.wallClock }
            else { missingDates.append(item) }
        }
        arrange()
    }

    private func arrange() {
        photos = scope.arranged(order, dates: dates).filter { !unreadable.contains($0.url) }.map { item in
            MoviePhoto(item: item, date: PhotoDate(clock: dates[item.url], style: dateStyle), rotation: item.url == rotated ? rotation : 0)
        }
    }

    /// 忘掉之前打不开的，重新从全部照片查起：盘接好以后它们又能打开了
    private func recheckPhotos() {
        guard !unreadable.isEmpty else { return }
        unreadable.removeAll()
        arrange()
    }

    /// 跳过打不开的照片。一张都不剩时不动，返回 false，由调用方报错
    private func skip(_ bad: Set<URL>) -> Bool {
        guard !bad.isEmpty else { return true }
        guard photos.contains(where: { !bad.contains($0.item.url) }) else { return false }
        unreadable.formUnion(bad)
        arrange()
        return true
    }

    /// 导出完成后写在“短片已导出”下面：换了配乐、跳过了照片。都没有就写文件名
    var exportNote: String? {
        let skipped = unreadable.isEmpty ? nil : String(localized: "跳过 \(unreadable.count) 张打不开的照片。")
        let lines = [substitution, skipped].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// 未读过的元数据只在显示日期或按拍摄时间排列时读取，不拖慢默认预览。
    func updateOrder() async {
        pause()
        image = nil
        if (order == .date || dateStyle != .none) && !missingDates.isEmpty {
            loadingDates = true
            while let item = missingDates.last {
                let record = await CaptureReader.read(item)
                if Task.isCancelled { return }
                dates[item.url] = record.wallClock
                missingDates.removeLast()
            }
        }
        loadingDates = false
        unreadable.removeAll()
        arrange()
        seek(to: 0)
    }

    func plan(preview: Bool = false) -> MoviePlan {
        let h = preview ? 540 : height
        return MoviePlan(photos: photos, interval: interval, width: h * 16 / 9, height: h,
                         effect: effect, reduceMotion: reduceMotion,
                         caption: showCaption && effect == .paper ? name : "",
                         score: muted ? nil : resolvedScore, volume: volume, music: muted ? nil : music, ambientBackground: ambientBackground)
    }

    var soundTitle: String { music?.lastPathComponent ?? resolvedScore.title }
    var soundDetail: String { music == nil ? resolvedScore.detail : String(localized: "你选的音乐") }

    func showNotice(_ text: String) {
        toastTask?.cancel()
        toast = text
        var spoken = AttributedString(text)
        spoken.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(spoken).post()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func hideNotice() {
        toastTask?.cancel()
        toast = nil
    }

    /// 打开窗口时看一眼文件还在不在，不在就换回自带配乐
    func checkMusic() async {
        guard let url = music, await MusicFile.missing(url) else { return }
        musicFailed(url, true)
    }

    func pause() {
        playback?.cancel()
        playback = nil
        if playing {
            // UI 不等设备停机。下一次播放要等所有已发出的暂停，避免迟到的暂停截断新声音。
            pendingAudioPause = Task.detached(priority: .userInitiated) { [audio, pendingAudioPause] in
                await pendingAudioPause?.value
                await audio.pause()
            }
        }
        playing = false
    }

    func seek(to time: Double, play: Bool = false) {
        guard !loadingDates, phase == .editing else { return pause() }
        // 从头播放才重新查。拖动、接着放不查，免得总时长跳来跳去
        let restart = play && (time <= 0 || time >= duration)
        if restart { recheckPhotos() }
        show(at: restart ? 0 : time, play: play)
    }

    private func show(at time: Double, play: Bool) {
        pause()
        guard !loadingDates, phase == .editing else { return }
        notice = nil
        seconds = play && time >= duration ? 0 : max(0, min(time, duration))
        let plan = plan(preview: true)
        let start = seconds
        // 无特效的日期开播后才淡入。停在开头时画它已经亮起的那一刻，否则选了日期预览里看不到（VX2-13）
        let still = !play && start == 0 && effect == .plain && dateStyle != .none
            ? PhotoDateCue.titleDelay + PhotoDateCue.titleIn : start
        playing = play
        playback = Task { [weak self, preview] in
            do {
                let first = try await preview.image(plan, at: still)
                try Task.checkCancellation()
                self?.image = first
                guard play else { return }
                await self?.pendingAudioPause?.value
                try Task.checkCancellation()
                do {
                    try await self?.audio.play(plan, at: start)
                } catch let error where !(error is MusicFile.Unreadable || error is CancellationError) {
                    // 没有声音设备，或设备起不来：不是照片和音乐的问题，画面照常放
                    Log.app.error("短片预览没有声音：\(error.localizedDescription, privacy: .public)")
                    if !Task.isCancelled { self?.showNotice(String(localized: "暂时无法播放背景音乐")) }
                }
                try Task.checkCancellation()
                let clock = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(30))
                    let t = min(plan.duration, start + ProcessInfo.processInfo.systemUptime - clock)
                    let next = try await preview.image(plan, at: t)
                    try Task.checkCancellation()
                    self?.seconds = t
                    self?.image = next
                    if t >= plan.duration { self?.pause(); break }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.pause()
                if let lost = error as? MusicFile.Unreadable {
                    // 画面照常，声音换回自带的，接着放
                    self?.musicFailed(lost.url, await MusicFile.missing(lost.url))
                    self?.show(at: start, play: play)
                    return
                }
                if let lost = error as? MoviePhotoUnreadable, self?.skip([lost.item.url]) == true {
                    self?.show(at: start, play: play)
                    return
                }
                self?.image = nil
                self?.notice = error.localizedDescription
            }
        }
    }

    func write(to url: URL) {
        guard !writing, !loadingDates, !photos.isEmpty else { return }
        pause()
        progress = 0
        substitution = nil
        recheckPhotos()
        phase = .writing
        // 从逐张试开照片到写完都不让 Mac 自动睡眠（人离开也能写完）；屏幕照常熄灭，结束、取消、失败都放开
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Exporting movie")
        exportTask = Task { [weak self] in
            defer { ProcessInfo.processInfo.endActivity(awake) }
            do {
                // 点导出时发现文件不见了：先换回自带配乐，照常导出
                await self?.checkMusic()
                guard let items = self?.photos.map(\.item) else { return }
                let bad = try await MovieRenderer.unreadable(items)
                guard self?.skip(bad) == true else {
                    guard items.count > 1 else { throw MoviePhotoUnreadable(item: items[0], underlying: CocoaError(.fileReadCorruptFile)) }
                    throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: String(localized: "\(items.count) 张照片都打不开")])
                }
                let report: @Sendable (Double) -> Void = { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.phase == .writing else { return }
                        self.progress = max(self.progress, fraction)
                    }
                }
                var lost: MusicFile.Unreadable?
                while true {
                    guard var snapshot = self?.plan() else { return }
                    if lost != nil { snapshot.music = nil }
                    do {
                        try await MovieExporter.write(snapshot, to: url, progress: report)
                        if let lost { self?.substituted(lost.url, by: snapshot.score) }
                        break
                    } catch let error as MusicFile.Unreadable where lost == nil {
                        // 途中读不到了：用自带配乐从头做完，成片里不会前后两首混在一起
                        lost = error
                    } catch let error as MoviePhotoUnreadable {
                        // 查过之后才坏的（盘断开、文件被删）：去掉它从头做
                        guard self?.skip([error.item.url]) == true else { throw error }
                    }
                }
                self?.progress = 1
                self?.phase = .saved(url)
            } catch is CancellationError {
                self?.phase = .editing
            } catch {
                let gone = !FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path)
                self?.phase = .failed(gone ? BrowserModel.folderVanishedText : error.localizedDescription)
            }
            self?.exportTask = nil
        }
    }

    private func substituted(_ url: URL, by score: PresentationScore?) {
        if options.music == url, options.sound == .music { options.sound = .follow; options.musicMissing = !MusicFile.exists(url) }
        let name = MusicFile.shortName(url), used = (score ?? resolvedScore).title
        substitution = MusicFile.exists(url) ? String(localized: "“\(name)”读不了，配乐用了“\(used)”。")
            : String(localized: "找不到“\(name)”，配乐用了“\(used)”。")
    }

    func cancelWriting() {
        guard phase == .writing else { return }
        phase = .stopping
        exportTask?.cancel()
    }

    func backToEditing() {
        guard case .failed = phase else { return }
        phase = .editing
        recheckPhotos()
    }
}

extension BrowserModel {
    func openMovie() {
        guard movieRequest == nil, frameRequest == nil, canOpenFromOutside else { return }
        let scope = movieScope
        guard !scope.source.isEmpty else {
            showToast(symbol: "photo", text: String(localized: "没有可导出的照片"), tone: .warning, duration: 3)
            return
        }
        presentationOptions.endAudition()
        // 和相框一样：没读完的打开到此为止，不然关掉窗口后突然跳到刚才点的文件夹
        cancelNavigationForFrame()
        let session = MovieSession(model: self, scope: scope, reduceMotion: settings.reducesMotion(
            system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
        setSlideshowHold(.movie, true)
        if video.isPlaying { video.pause() }
        stopLivePhoto()
        session.musicFailed = { [weak self] in self?.presentationMusicFailed($0, missing: $1) }
        movieRequest = session
        Task { await session.checkMusic() }
    }

    /// 先结束成功页的模态状态，否则从访达双击短片会被外部打开保护拦下。
    func revealSavedMovie(_ session: MovieSession) {
        guard movieRequest === session, case let .saved(url) = session.phase else { return }
        closeMovie(session)
        handOff.reveal([url])
    }

    func closeMovie(_ session: MovieSession) {
        guard movieRequest === session, !session.writing else { return }
        session.pause()
        movieRequest = nil
        guard session.originGeneration == slideshowRuntime.observeGeneration else { return }
        setSlideshowHold(.movie, false)
        if let url = session.resumeVideo, current?.url == url, video.item?.url == url,
           !video.isPlaying, slideshow?.videoShouldPlay != false { video.play() }
    }
}

extension MovieSession {
    var orders: [MovieScope.Order] {
        var result: [MovieScope.Order] = [.grid, .date]
        if scope.picked { result.append(.picked) }
        if scope.wrappedPhotos > 0 || scope.shuffled { result.append(.beginning) }
        return result
    }

    func orderName(_ order: MovieScope.Order) -> String {
        switch order {
        case .grid:
            if scope.shuffled { return String(localized: "本轮随机顺序") }
            if scope.wrappedPhotos > 0 { return String(localized: "从当前起") }
            return String(localized: "网格顺序")
        case .beginning: return String(localized: "网格 · 从头开始")
        case .picked: return String(localized: "勾选顺序")
        case .date: return String(localized: "拍摄时间")
        }
    }

    var outputName: String {
        if case let .saved(url) = phase { return url.lastPathComponent }
        return fileName
    }

    var summary: String {
        var parts = [String(localized: "\(photos.count) 张照片")]
        let wrapped = scope.source.suffix(scope.wrappedPhotos).filter { !unreadable.contains($0.url) }.count
        if wrapped > 0, order == .grid, !scope.shuffled {
            parts.append(String(localized: "含前 \(wrapped) 张"))
        }
        if !unreadable.isEmpty { parts.append(String(localized: "跳过 \(unreadable.count) 张打不开的")) }
        if scope.skippedVideos > 0 { parts.append(String(localized: "跳过 \(scope.skippedVideos) 段视频")) }
        if scope.skippedOthers > 0 { parts.append(String(localized: "另跳过 \(scope.skippedOthers) 项")) }
        return parts.joined(separator: " · ")
    }
}
