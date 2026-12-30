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
    var showMonth = false
    var showCaption = false
    /// 和放映共用同一个选择，在这里换了放映也跟着换（VX2-09）
    let options: PresentationOptions
    var score: PresentationScore? {
        get { options.score }
        set { options.score = newValue }
    }
    var music: URL? { options.sound == .music ? options.music : nil }
    /// 导出途中文件不见了，成片换用的说明，写在“短片已导出”下面（VX2-11）
    private(set) var substitution: String?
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
    var duration: Double { Double(scope.source.count * interval) }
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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy / MM"
        photos = scope.arranged(order, dates: dates).map { item in
            let month = showMonth ? dates[item.url].map { formatter.string(from: Date(timeIntervalSince1970: $0)) } : nil
            return MoviePhoto(item: item, month: month ?? "", rotation: item.url == rotated ? rotation : 0)
        }
    }

    /// 未读过的元数据只在选择年月或按拍摄时间排列时读取，不拖慢默认预览。
    func updateOrder() async {
        pause()
        image = nil
        if (order == .date || showMonth) && !missingDates.isEmpty {
            loadingDates = true
            while let item = missingDates.last {
                let record = await CaptureReader.read(item)
                if Task.isCancelled { return }
                dates[item.url] = record.wallClock
                missingDates.removeLast()
            }
        }
        loadingDates = false
        arrange()
        seek(to: 0)
    }

    func plan(preview: Bool = false) -> MoviePlan {
        let h = preview ? 540 : height
        return MoviePlan(photos: photos, interval: interval, width: h * 16 / 9, height: h,
                         effect: effect, reduceMotion: reduceMotion,
                         caption: showCaption && effect == .paper ? name : "", showMonth: showMonth,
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
        pause()
        guard !loadingDates, phase == .editing else { return }
        notice = nil
        seconds = play && time >= duration ? 0 : max(0, min(time, duration))
        let plan = plan(preview: true)
        let start = seconds
        playing = play
        playback = Task { [weak self, preview] in
            do {
                let first = try await preview.image(plan, at: start)
                try Task.checkCancellation()
                self?.image = first
                guard play else { return }
                await self?.pendingAudioPause?.value
                try Task.checkCancellation()
                try await self?.audio.play(plan, at: start)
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
                    self?.seek(to: start, play: play)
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
        phase = .writing
        exportTask = Task { [weak self] in
            do {
                // 点导出时发现文件不见了：先换回自带配乐，照常导出
                await self?.checkMusic()
                guard let snapshot = self?.plan() else { return }
                let report: @Sendable (Double) -> Void = { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.phase == .writing else { return }
                        self.progress = max(self.progress, fraction)
                    }
                }
                do {
                    try await MovieExporter.write(snapshot, to: url, progress: report)
                } catch let lost as MusicFile.Unreadable {
                    // 途中读不到了：用自带配乐从头做完，成片里不会前后两首混在一起
                    var fallback = snapshot
                    fallback.music = nil
                    try await MovieExporter.write(fallback, to: url, progress: report)
                    self?.substituted(lost.url, by: snapshot.score)
                }
                self?.progress = 1
                self?.phase = .saved(url)
            } catch is CancellationError {
                self?.phase = .editing
            } catch {
                self?.phase = .failed(error.localizedDescription)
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
        if case .failed = phase { phase = .editing }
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
        var parts = [String(localized: "\(scope.source.count) 张照片")]
        if scope.wrappedPhotos > 0, order == .grid, !scope.shuffled {
            parts.append(String(localized: "含前 \(scope.wrappedPhotos) 张"))
        }
        if scope.skippedVideos > 0 { parts.append(String(localized: "跳过 \(scope.skippedVideos) 段视频")) }
        if scope.skippedOthers > 0 { parts.append(String(localized: "另跳过 \(scope.skippedOthers) 项")) }
        return parts.joined(separator: " · ")
    }
}
