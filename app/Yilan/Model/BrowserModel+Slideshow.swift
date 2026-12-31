import AppKit
import SwiftUI

/// 幻灯片怎么结束的（技术方案第三部分 3.4.2）：用户退出、放完了、被别的操作带着自动退出
enum SlideshowStop {
    case user, finished, auto
}

// 幻灯片（技术方案第三部分 3.4）：叠在「铺满 / 全屏」上的一段会话。会话本身是纯状态机（Slideshow.swift），
// 这里是外面那层薄薄的驱动：开始和退出、睡到点换张、各种暂停的来源、视频播完、按键
extension BrowserModel {
    /// 现在能不能开始 / 退出幻灯片（菜单、⇧⌘F）：打开了文件夹、没有确认框和批量操作（SL-14、SL-15）；进行中恒为真
    var canToggleSlideshow: Bool {
        if slideshow != nil { return true }
        return hasOpenedFolder && pendingDelete == nil && !batchModalOpen && !batchRunning
            && !pairCheckRunning && UpdateChecker.shared.sheetRelease == nil
    }

    /// 每张停多久（秒）
    var slideshowInterval: Double { Double(settings.slideshowInterval) }

    /// 「第几张」：当前这一张在当前列表里的位置（SL-92）；随机时是这一轮已经放了几张（SL-113）
    var slideshowPosition: Int {
        if let deck = slideshow?.deck { return deck.position }
        if let queue = slideshow?.queue, let url = current?.url { return (queue.firstIndex(of: url) ?? 0) + 1 }
        return (currentIndex ?? 0) + 1
    }

    var slideshowTotal: Int { slideshow?.queue?.count ?? items.count }

    func jumpInPresentation(toLast: Bool) {
        guard slideshow != nil else { return }
        let url: URL?
        if var deck = slideshow?.deck {
            url = deck.jumpToBoundary(last: toLast)
            slideshow?.deck = deck
        } else if let queue = slideshow?.queue {
            url = toLast ? queue.last : queue.first
        } else {
            url = toLast ? items.last?.url : items.first?.url
        }
        if let url, let index = items.firstIndex(where: { $0.url == url }) { select(index) }
    }

    /// 正在按随机顺序放（控制条的计数前画随机标记，SL-113）
    var slideshowShuffling: Bool { slideshow?.deck != nil }

    /// ⇧⌘F、菜单、右键：没在放时开始，正在放时退出（SL-09）。item 是右键点的那一张（SL-05、SL-06）
    func toggleSlideshow(from item: MediaItem? = nil) {
        if slideshow != nil {
            stopSlideshow(.user)
        } else {
            startSlideshow(from: item)
        }
    }

    /// 菜单栏「显示」、右键菜单、图标视图空白处右键里的那一项（SL-03 至 SL-08、SL-81）。菜单怎么拼由 D 决定
    func slideshowMenuItem() -> FileMenuItem {
        FileMenuItem(kind: .action(.toggleSlideshow),
                     title: slideshow != nil ? String(localized: "退出幻灯片") : String(localized: "幻灯片播放"),
                     shortcut: menuShortcut(.slideshow),
                     enabled: slideshow != nil || canStartPresentation)
    }

    // MARK: - 开始和退出（3.4.2）

    func startSlideshow(from item: MediaItem?, plan: PresentationPlan? = nil, origin: PresentationOrigin? = nil) {
        guard slideshow == nil, canToggleSlideshow else { return }
        // 当前列表是空的：不开始（SL-16）
        guard !items.isEmpty else {
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "这里没有可以放的内容"),
                      tone: .warning, duration: 4)
            return
        }
        if isGrid {
            // 图标视图：右键点的那一项 / 唯一选中的 / 有焦点的 / 第一项（SL-12），进大图再开始（SL-13）
            // 文件夹格子不算（GF-33）：唯一选中的、有焦点的是文件夹时往后找，最后是第一张照片
            let photo = { (url: URL?) in url.flatMap { self.isFolderEntry($0) ? nil : $0 } }
            let start = item?.url ?? photo(grid.only) ?? (grid.isMultiple ? photo(grid.focus) : nil) ?? items[0].url
            grid = .single(start)
            setViewMode(.gallery, remember: false)
            guard !isGrid else { return }
            // 退出后留在大图，这时按空格回图标视图（SL-38）
            cameFromGrid = true
        } else if let item, item != current, let index = items.firstIndex(of: item) {
            select(index)
        } else if current == nil {
            select(0)
        }
        guard let first = current else { return }
        endPeekShowingJPEG()   // 临时看着 RAW：先回到 JPEG（PR-232）
        // 一律适应窗口，记着的放大比例也清掉（SL-27；ZM 的保持放大在幻灯片里不生效）
        zoom(.fit)
        clearZoomCarry()
        closeSpeedMenu()
        dismissFillHint()
        // 正在播的实况停下，回到照片；放映中不画「实况」标记（SL-57、SL-58，showsLiveBadge 已看 slideshow）
        stopLivePhoto()
        // 视频不看自动播放、循环、倍速（SL-49 至 SL-51）；当前是视频就从头播（SL-55）
        video.slideshowMode = true
        video.slideshowAutoplay = true
        video.onPlayedToEnd = { [weak self] in self?.slideshowVideoDidEnd() }
        video.onPausedOutside = { [weak self] in
            guard let self, self.slideshow?.phase == .video, self.slideshow?.looksPaused == false else { return }
            self.setSlideshowPaused(true)
        }
        if first.kind == .video, video.isActive {
            video.seek(to: 0, precise: true)
            video.play()
        }
        presentationOptions.endAudition()
        presentationOptions.records = [:]
        presentationOptions.cue = PhotoDateCue()
        presentationOptions.cueURL = nil
        slideshowRuntime.origin = origin
        slideshowRuntime.stripCache = nil
        var session = SlideshowSession()
        if let plan {
            session.movieRange = MovieRange(urls: Set(plan.movieItems.map(\.url)), picked: plan.picked, skipped: plan.skipped)
        }
        session.hasPhotos = plan.map { $0.photoCount > 0 } ?? items.contains { $0.kind == .image }
        session.queue = plan?.list.map(\.url)
        session.scope = plan?.scope
        let now = slideshowRuntime.clock.now
        session.load(first.url, isVideo: first.kind == .video, now: now)
        // 勾着随机顺序：从这一张开始打乱（SL-108）
        if settings.slideshowShuffle {
            session.deck = ShuffleDeck(items: session.queue ?? items.map(\.url), current: first.url, using: &slideshowRuntime.random)
        }
        // 出错卡片要是这一张自己的才按出错算（SL-123）：上一张的 failure 换张时已在 loadCurrent 里当场清掉（阶段 5），
        // 这里再按 failureItem 核对一遍，不拿别的一项的出错算这一张失败、1 秒就跳过；没出结果时按等画面处理，
        // 加载结果出来再由 slideshowDidShow / slideshowDidFail 接上
        if failure != nil {
            if failureItem == first { session.failed(now: now) }
        } else if first.kind != .video, displayedItem == first, let shown = displayed {
            session.shown(isPreview: shown.isPreview, isCameraPreview: shown.isCameraPreview,
                          animation: Self.animationLength(shown), interval: slideshowInterval, now: now)
        }
        // 没铺满的话进入铺满：和用户自己打开铺满是同一种状态、同一种过渡（SL-19、SL-20）
        if stageMode == .normal || edgeBottomRevealed { resetEdgeReveal() }
        withAnimation(StageMotion.animation) { slideshow = session }
        slideshowRuntime.observeGeneration &+= 1
        syncPresentationSound()
        installSlideshowObservers()
        observeSlideshowSources()
        syncSlideshowSources()
        syncSlideshowSleep()
        // 控制条先显示 2.5 秒（SL-88）
        noteFloatingBarActivity()
        scheduleSlideshowDriver()
    }

    /// 退出幻灯片（任何方式）。停在退出时那一张，布局回到开始之前（SL-34、SL-35）；全屏状态不动（SL-22）。
    /// .user 时视频暂停在当前位置（SL-67）；.finished 出提示条（SL-93）；.auto 不出（SL-103、SL-104）
    func stopSlideshow(_ reason: SlideshowStop = .user) {
        guard slideshow != nil else { return }
        let rt = slideshowRuntime
        let origin = rt.origin
        let total = slideshowTotal
        let includesVideo = reason == .finished && visibleStripItems.contains { $0.kind == .video }
        rt.origin = nil
        rt.stripCache = nil
        rt.nextInScope = nil
        rt.options.audio.stop()
        rt.task?.cancel()
        rt.task = nil
        rt.endTask?.cancel()
        rt.endTask = nil
        for (center, token) in rt.observers { center.removeObserver(token) }
        rt.observers.removeAll()
        rt.observeGeneration &+= 1
        rt.sleepReleaseAt = nil
        rt.fadeURL = nil
        setSlideshowSleepBlocked(false)
        setFloatingBarHold(.slideshowPaused, false)
        setFloatingBarHold(.slideshowStrip, false)
        // 旧弹层的延迟关闭不能再改下一轮。系统菜单也占用 .menu，仍在跟踪时由其自行释放。
        if let holds = slideshow?.holds, holds.contains(.intervalMenu), !holds.contains(.menu) {
            setFloatingBarHold(.menu, false)
        }
        video.onPlayedToEnd = nil
        video.onPausedOutside = nil
        video.slideshowMode = false
        video.slideshowAutoplay = true
        if reason == .user, video.isPlaying { video.pause() }
        if stageMode != .normal { resetEdgeReveal() }
        withAnimation(StageMotion.animation) { slideshow = nil }
        if let origin {
            viewingEffect = origin.effect
            if reason != .auto {
                restorePresentation(origin)
            } else if origin.picking, let saved = origin.grid {
                // 自动退出时停在大图（SL-103）：开播前的整批勾选先放好，回网格时恢复
                previewSelection = saved
            }
        }
        if reason == .finished {
            showToast(symbol: "", text: String(localized: "幻灯片放完了"),
                      detail: includesVideo ? String(localized: "\(total) 项") :
                        String(localized: "共 \(total) 张", comment: "幻灯片放完的提示条后半句；数字是结束时当前列表的项数"),
                      duration: 2)
            // 幻灯片中欠下的「第一次遇到合成一项」提示（PR-271）：等「放完了」这条显示完再出，免得把它顶掉
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.slideshow == nil else { return }
                self.showPairHintIfDue()
            }
        } else {
            // 幻灯片中欠下的「第一次遇到合成一项」提示，退出后补出（PR-271）
            showPairHintIfDue()
        }
    }

    // MARK: - 计时驱动（3.4.3）

    /// 改会话的唯一入口：改完写回、按暂停与否决定视频播不播、不熄屏、重排计时；body 返回 true 时换下一张
    func updateSlideshow(_ body: (inout SlideshowSession, Double) -> Bool) {
        guard var s = slideshow else { return }
        let advance = body(&s, slideshowRuntime.clock.now)
        if s != slideshow { slideshow = s }
        video.slideshowAutoplay = s.videoShouldPlay
        syncPresentationSound()
        // 暂停着（含确认框）控制条一直显示（SL-91）
        if floatingBarHolds.contains(.slideshowPaused) != s.looksPaused { setFloatingBarHold(.slideshowPaused, s.looksPaused) }
        syncSlideshowSleep()
        if advance {
            slideshowAdvance()
        } else {
            scheduleSlideshowDriver()
        }
    }

    /// 睡到下一个时间点（到点换张，或暂停满 5 分钟放开不熄屏）。测试用假时间时不起任务，由测试调 slideshowTick
    func scheduleSlideshowDriver() {
        let rt = slideshowRuntime
        rt.task?.cancel()
        rt.task = nil
        guard let s = slideshow, rt.clock.manual == nil,
              let wake = [s.timer.deadline(), rt.sleepReleaseAt].compactMap({ $0 }).min() else { return }
        let delay = max(0, wake - rt.clock.now)
        rt.task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.slideshowTick()
        }
    }

    /// 到点了：放开不熄屏、换下一张、等清晰画面的 8 秒兜底
    func slideshowTick() {
        guard slideshow != nil else { return }
        let rt = slideshowRuntime
        if let release = rt.sleepReleaseAt, rt.clock.now >= release - 0.000_1 {
            rt.sleepReleaseAt = nil
            setSlideshowSleepBlocked(false)
        }
        let interval = slideshowInterval
        updateSlideshow { s, now in s.fire(now: now, interval: interval) }
    }

    /// `loadCurrent()` 开头：「接着放」规则的总入口。当前是 nil → 自动退出（SL-104）；还是这一张 → 不动、不重新计时
    /// （同一个文件被改写、位置变了，SL-77、SL-82）；换了一张 → 重新计时（SL-63、SL-73、SL-83、SL-125）
    func slideshowCurrentDidLoad() {
        guard let s = slideshow else { return }
        if let queue = s.queue, !queue.contains(where: { $0 == current?.url }) {
            guard let fallback = slideshowRuntime.nextInScope ?? queue.first,
                  let index = items.firstIndex(where: { $0.url == fallback }) else {
                stopSlideshow(.auto)
                return
            }
            currentIndex = index
        }
        slideshowRuntime.nextInScope = nil
        guard let item = current else {
            stopSlideshow(.auto)
            return
        }
        guard item.url != s.showing else { return }
        if let deck = s.deck, deck.current != item.url { slideshowRuntime.stripCache = nil }
        // 还是同一项、只是显示的文件换了（幻灯片中「只删除 JPEG」当前换成 RAW，⌘Z 后一对重新合上、换回 JPEG）：
        // 原来放的那个文件现在藏在这一项里，不算换了一张，不重新计时（SL-77）
        // 「只删除 JPEG」把当前换成留下的 RAW 也一样：还是这一项，不重新计时
        if let old = s.showing, grouping.shownURL(forFile: old) == item.url
            || (slideshowRuntime.keptHalf.map { $0.from == old && $0.to == item.url } ?? false) {
            updateSlideshow { s, _ in
                s.showing = item.url
                // 随机时列表变化已经把原来的文件从这一轮去掉（cursor 退了一格）：显示的文件接回原来的位置
                if s.deck != nil, s.deck?.current != item.url { s.deck?.jump(to: item.url) }
                return false
            }
            return
        }
        // 手动换张、点缩略图不淡入淡出（SL-25）
        if !slideshowRuntime.autoStep { slideshowRuntime.fadeURL = nil }
        updateSlideshow { s, now in
            s.load(item.url, isVideo: item.kind == .video, now: now)
            // 随机时不是这一轮自己换到的（点缩略图、删除后跳到相邻的一张）：算作已经放过（SL-117）
            if s.deck != nil, s.deck?.current != item.url { s.deck?.jump(to: item.url) }
            return false
        }
    }

    /// `show(_:for:)` 末尾：清晰的画面出来了才开始计时（SL-41 至 SL-43、SL-56）
    func slideshowDidShow(_ image: DecodedImage, for item: MediaItem) {
        guard let s = slideshow, s.phase == .waitingForImage, item.url == s.showing, item.kind != .video else { return }
        let interval = slideshowInterval
        updateSlideshow { s, now in
            s.shown(isPreview: image.isPreview, isCameraPreview: image.isCameraPreview,
                    animation: Self.animationLength(image), interval: interval, now: now)
            return false
        }
    }

    /// 给 `failure` 赋值之后：出错卡片停 1 秒跳过（SL-123、SL-124）
    func slideshowDidFail() {
        guard let s = slideshow, failure != nil, current?.url == s.showing else { return }
        updateSlideshow { s, now in
            s.failed(now: now)
            return false
        }
    }

    /// 换上这一张的画面时淡入淡出多久：自动换到的 0.3 秒（SL-24）；其余 nil，照平时（SL-25）。
    /// 「减弱动态效果」时大图区自己不淡（SL-26）
    func slideshowFade(for url: URL?) -> CFTimeInterval? {
        guard slideshow != nil, let url, url == slideshowRuntime.fadeURL else { return nil }
        return 0.3
    }

    /// 动图一遍的长度（SL-56）；不是动图为 0
    static func animationLength(_ image: DecodedImage) -> Double {
        image.isAnimated ? image.frameDurations.reduce(0, +) : 0
    }

    // MARK: - 换张（3.4.5）

    /// 幻灯片里上一张 / 下一张是第几项：按「循环播放」，不看「设置」里的到头循环（SL-65、SL-66）。nil = 到头了。
    /// 随机时按这一轮走（会把这一轮往前 / 往后挪一格，调了就要换过去）：往前回到刚才放过的，往后先沿放过的、
    /// 再取没放过的；一轮放完勾了循环就重新打乱（SL-109 至 SL-112）
    /// 往这边还有没有可以换的，只看不动（v0.8.1 BF22）
    func slideshowHasStep(_ delta: Int) -> Bool {
        guard let i = currentIndex, !items.isEmpty else { return false }
        if var deck = slideshow?.deck {
            switch delta > 0 ? deck.forward() : deck.back() {
            case .show: return true
            case .roundEnded: return settings.slideshowLoop
            case .none: return false
            }
        }
        if let queue = slideshow?.queue {
            guard let position = queue.firstIndex(of: items[i].url) else { return false }
            return settings.slideshowLoop || queue.indices.contains(position + (delta > 0 ? 1 : -1))
        }
        return settings.slideshowLoop || items.indices.contains(i + (delta > 0 ? 1 : -1))
    }

    func slideshowStepTarget(_ delta: Int) -> Int? {
        guard let i = currentIndex, !items.isEmpty else { return nil }
        if var deck = slideshow?.deck {
            var step = delta > 0 ? deck.forward() : deck.back()
            if step == .roundEnded, settings.slideshowLoop {
                slideshowRuntime.stripCache = nil
                step = deck.newRound(items: slideshow?.queue ?? items.map(\.url), using: &slideshowRuntime.random).map { .show($0) } ?? .none
            }
            slideshow?.deck = deck
            guard case .show(let url) = step else { return nil }
            return items.firstIndex { $0.url == url }
        }
        if let queue = slideshow?.queue {
            guard let position = queue.firstIndex(of: items[i].url) else { return nil }
            var next = position + (delta > 0 ? 1 : -1)
            if !queue.indices.contains(next) {
                guard settings.slideshowLoop else { return nil }
                next = next < 0 ? queue.count - 1 : 0
            }
            return items.firstIndex { $0.url == queue[next] }
        }
        let target = i + (delta > 0 ? 1 : -1)
        if items.indices.contains(target) { return target }
        guard settings.slideshowLoop else { return nil }
        return target < 0 ? items.count - 1 : 0
    }

    /// 自动换下一张。放完最后一张：勾了循环回第一张，没勾退出并出提示条（SL-93、SL-96、SL-99）
    func slideshowAdvance() {
        guard slideshow != nil else { return }
        guard let target = slideshowStepTarget(1) else {
            stopSlideshow(.finished)
            return
        }
        let rt = slideshowRuntime
        rt.autoStep = true
        rt.fadeURL = items[target].url
        defer { rt.autoStep = false }
        if target == currentIndex, items[target] == displayedItem {
            // 只有一项又勾了循环：原地再放一遍（select 对同一张什么都不做）
            replaySlideshowCurrent()
        } else {
            select(target)
        }
    }

    /// 同一张从头再放：照片重新计时，视频从头播（SL-99）
    private func replaySlideshowCurrent() {
        guard let item = current else { return }
        let interval = slideshowInterval
        updateSlideshow { s, now in
            s.load(item.url, isVideo: item.kind == .video, now: now)
            if failure != nil {
                s.failed(now: now)
            } else if item.kind != .video, let shown = displayed {
                s.shown(isPreview: shown.isPreview, isCameraPreview: shown.isCameraPreview,
                        animation: Self.animationLength(shown), interval: interval, now: now)
            }
            return false
        }
        if item.kind == .video, video.isActive {
            video.seek(to: 0, precise: true)
            if slideshow?.videoShouldPlay == true { video.play() }
        }
    }

    /// 视频播完（播放器的 onPlayedToEnd）。播放器在回调之后还要改自己的状态，晚一拍再换下一张（SL-48、SL-59）
    func slideshowVideoDidEnd() {
        let rt = slideshowRuntime
        rt.endTask?.cancel()
        let finished = slideshow?.showing
        rt.endTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.slideshow?.showing == finished else { return }
            self.slideshowRuntime.endTask = nil
            self.updateSlideshow { s, _ in s.videoEnded() }
        }
    }

    // MARK: - 暂停的各种来源（3.4.3）

    /// 空格、控制条按钮：暂停 / 继续（SL-60、SL-61）
    func toggleSlideshowPause() {
        guard let s = slideshow else { return }
        setSlideshowPaused(!s.userPaused)
    }

    /// 暂停时照片停止计时、视频同时暂停；继续时照片从头计时、视频接着播（SL-60、SL-61）
    func setSlideshowPaused(_ on: Bool) {
        guard let s = slideshow, s.userPaused != on else { return }
        updateSlideshow { s, now in s.setUserPaused(on, now: now) }
        guard current?.kind == .video, video.isActive else { return }
        if on {
            if video.isPlaying { video.pause() }
        } else if slideshow?.phase == .video, slideshow?.videoShouldPlay == true, !video.isPlaying {
            video.play()
        }
    }

    /// 间隔菜单里选了每张停多久：全应用记一个（SL-40）；在计时的这一张按新间隔从头计时（SL-45）
    func setSlideshowInterval(_ seconds: Int) {
        let value = AppSettings.validInterval(seconds)
        settings.slideshowInterval = value
        updateSlideshow { s, now in
            s.intervalChanged(Double(value), now: now)
            return false
        }
    }

    /// 间隔菜单里的「循环播放」（SL-96、SL-98）：之后到头时按它走，不影响这一张的计时
    func toggleSlideshowLoop() {
        settings.slideshowLoop.toggle()
        // 不循环时从中间开播，前面那一段原来不在队列里：改成循环后要绕回去放（反过来同理）
        refreshSlideshowQueue(wraps: settings.slideshowLoop || slideshow?.deck != nil)
    }

    /// 间隔菜单里的「随机顺序」（SL-108、SL-118 至 SL-120）：全应用记一个。进行中勾上：从这一张起把其余的打乱，
    /// 这一张算第 1 张、重新计时；取消：之后从这一张按列表顺序往后放
    func toggleSlideshowShuffle() {
        settings.slideshowShuffle.toggle()
        let on = settings.slideshowShuffle
        guard let showing = slideshow?.showing ?? current?.url else { return }
        refreshSlideshowQueue(wraps: on || settings.slideshowLoop)
        let urls = slideshow?.queue ?? items.map(\.url)
        slideshowRuntime.stripCache = nil
        updateSlideshow { s, now in
            if on {
                s.deck = ShuffleDeck(items: urls, current: showing, using: &slideshowRuntime.random)
                s.restartTiming(now: now)
            } else {
                s.deck = nil
            }
            return false
        }
    }

    /// `items` 变了（删除、同步、改筛选，`items.didSet`）：随机时这一轮跟着去掉没了的、插进新来的（SL-115、SL-116）
    func slideshowItemsDidChange() {
        slideshowRuntime.stripCache = nil
        refreshSlideshowQueue(wraps: settings.slideshowLoop || slideshow?.deck != nil)
        guard var deck = slideshow?.deck else { return }
        deck.reconcile(with: slideshow?.queue ?? items.map(\.url), using: &slideshowRuntime.random)
        if deck != slideshow?.deck { slideshow?.deck = deck }
    }

    /// 按开播时的完整顺序和现在的列表重新算队列：撤销删除、放开筛选、改成循环后，该放的都回到原来的位置
    private func refreshSlideshowQueue(wraps: Bool) {
        guard var scope = slideshow?.scope else { return }
        slideshowRuntime.stripCache = nil
        let position = slideshow?.showing.flatMap(scope.index(of:))
        if let half = slideshowRuntime.keptHalf { scope.keep(half.to, insteadOf: half.from) }
        scope.resolve(available: Set(items.map(\.url)), shown: grouping.shownURL(forFile:))
        let queue = scope.queue(wraps: wraps, showing: position)
        let present = Set(queue)
        if let position, let url = slideshow?.showing, !present.contains(url) {
            slideshowRuntime.nextInScope = scope.neighbor(of: position, in: present)
        }
        slideshow?.scope = scope
        slideshow?.hasPhotos = items.contains { $0.kind == .image && present.contains($0.url) }
        slideshow?.queue = queue
    }

    /// 随机时往后一张不挨着当前这一张：预加载它，并且不让「取消范围以外的解码」误杀（技术方案 3.4.6）
    var slideshowPreloadExtra: [MediaItem] {
        guard let url = slideshow?.deck?.upcoming, url != current?.url,
              let item = items.first(where: { $0.url == url }) else { return [] }
        return [item]
    }

    /// 菜单、间隔菜单、筛选面板、速查表开着：停住，关掉后接着剩下的时间（SL-44、SL-46、SL-47）
    func setSlideshowHold(_ hold: SlideshowSession.Hold, _ on: Bool) {
        guard let s = slideshow, s.holds.contains(hold) != on else { return }
        updateSlideshow { s, now in s.setHold(hold, on, now: now) }
    }

    /// 筛选面板、确认框：和模型的状态对一遍（观察到变化时、开始时调）
    func syncSlideshowSources() {
        guard let s = slideshow else { return }
        if s.holds.contains(.filterPanel) != filterPanelOpen { setSlideshowHold(.filterPanel, filterPanelOpen) }
        // 确认框开着：计时停住、控制条是暂停的样子；视频由 requestDelete 暂停（SL-74）。
        // 关掉后自动继续，这一张从头计时；删掉了由 slideshowCurrentDidLoad 放下一张（SL-75）
        let confirming = pendingDelete != nil || pendingBatchDelete != nil
        guard slideshow?.confirmPaused != confirming else { return }
        updateSlideshow { s, now in s.setConfirmPaused(confirming, now: now) }
        if !confirming, !trashBusy, let s = slideshow, s.phase == .video, s.videoShouldPlay,
           current?.url == s.showing, video.isActive, !video.isPlaying {
            video.play()
        }
    }

    /// 盯筛选面板、确认框（`withObservationTracking` 每次变化后重新登记）。会话结束或重新开始后旧的一轮不再登记
    private func observeSlideshowSources() {
        let generation = slideshowRuntime.observeGeneration
        withObservationTracking {
            _ = viewingEffect
            _ = presentationOptions.sound
            _ = presentationOptions.music
            _ = video.isMuted
            _ = video.volume
            _ = filterPanelOpen
            _ = pendingDelete
            _ = pendingBatchDelete
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.slideshow != nil, self.slideshowRuntime.observeGeneration == generation else { return }
                self.syncSlideshowSources()
                self.syncPresentationSound()
                self.observeSlideshowSources()
            }
        }
    }

    /// 系统菜单（右键、「⋯」、间隔菜单、菜单栏）开着时停住计时（SL-44、SL-46；菜单栏的也算，技术方案末节第 17 条）；
    /// 最小化、隐藏、睡眠时暂停，回来后保持暂停（SL-132、SL-133）；关掉窗口时结束（SL-134）
    private func installSlideshowObservers() {
        let rt = slideshowRuntime
        func add(_ center: NotificationCenter, _ name: Notification.Name, _ object: AnyObject?,
                 _ handler: @escaping @MainActor (BrowserModel) -> Void) {
            let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.slideshow != nil else { return }
                    handler(self)
                }
            }
            rt.observers.append((center, token))
        }
        let center = NotificationCenter.default
        add(center, NSMenu.didBeginTrackingNotification, nil) { $0.setSlideshowHold(.menu, true) }
        add(center, NSMenu.didEndTrackingNotification, nil) { $0.setSlideshowHold(.menu, false) }
        add(center, NSApplication.didHideNotification, nil) { $0.setSlideshowPaused(true) }
        add(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification, nil) { $0.setSlideshowPaused(true) }
        if let window {
            add(center, NSWindow.didMiniaturizeNotification, window) { $0.setSlideshowPaused(true) }
            add(center, NSWindow.willCloseNotification, window) { $0.stopSlideshow(.auto) }
        }
    }

    // MARK: - 不熄屏（3.4.10）

    /// 进行中不熄屏；暂停后 5 分钟放开（SL-101）；继续后重新不熄屏；退出后放开（SL-102）
    private func syncSlideshowSleep() {
        let rt = slideshowRuntime
        guard let s = slideshow else {
            rt.sleepReleaseAt = nil
            setSlideshowSleepBlocked(false)
            return
        }
        if s.userPaused {
            if rt.blocking, rt.sleepReleaseAt == nil { rt.sleepReleaseAt = rt.clock.now + Self.slideshowSleepGrace }
        } else {
            rt.sleepReleaseAt = nil
            setSlideshowSleepBlocked(true)
        }
    }

    /// 暂停后多久放开不熄屏（SL-101）
    static let slideshowSleepGrace: Double = 5 * 60

    private func setSlideshowSleepBlocked(_ on: Bool) {
        let rt = slideshowRuntime
        guard rt.blocking != on else { return }
        rt.blocking = on
        if on { rt.sleepBlocker.begin() } else { rt.sleepBlocker.end() }
    }

    // MARK: - 按键（3.4.8）

    /// 按键分发第 4 层：幻灯片进行中。返回 nil 交给下面几层（方向键走到 step 时由 slideshowStepTarget 接住；
    /// 打星、⌫、⌘Z、R、I、T、F、G、E、M、⌘1–⌘3、⌘F、⌥⌘F 都照常）
    func handleSlideshowKey(_ chord: KeyChord, match: Keymap.Match?, isRepeat: Bool) -> Bool? {
        guard slideshow != nil else { return nil }
        // “播放 / 暂停”的键（默认空格，⇧空格是派生键）：暂停 / 继续，包括从图标视图进来的（SL-60、SL-62）；
        // 换了键就跟着新键，空格不再暂停（8.37 KO-06）
        if match?.action == .videoMute {
            if !isRepeat { video.toggleMute(); syncPresentationSound(); revealFloatingBarForKey() }
            return true
        }
        if match?.action == .videoPlayPause {
            if !isRepeat { toggleSlideshowPause() }
            return true
        }
        // 后退 / 前进一帧：不逐帧（SL-52）；缩放的几个（Z、⌘+、⌘−、⌘0、⌘9）不缩放（SL-28）；铺满窗口不开关（SL-81）。
        // 按动作认，改了键照样（KC-108）
        switch match?.action {
        case .videoFrameBack?, .videoFrameForward?, .zoomIn?, .zoomOut?, .zoomActual?, .zoomFit?, .zoomToggle?, .fillWindow?: return true
        default: return nil
        }
    }
}
