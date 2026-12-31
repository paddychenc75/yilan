import AppKit
import Foundation

/// 一段幻灯片会话（技术方案第三部分 3.4.1）：不碰界面、不碰时钟的纯状态机。
/// 时刻都由调用方传进来（秒，单调递增），测试里用假的时间。`BrowserModel+Slideshow` 是外面那层薄薄的驱动：
/// 睡到点、换张、接各种暂停的来源
struct SlideshowSession: Equatable {
    enum Phase: Equatable {
        /// 等清晰的画面（SL-41）；最多 8 秒（SL-43）
        case waitingForImage
        /// 照片、动图、SVG、实况照片：在计时
        case timing
        /// 等视频播完（SL-48）
        case video
        /// 视频播完了，但有菜单 / 面板开着，等它关（SL-46、SL-47）
        case videoEnded
        /// 出错卡片：停 1 秒（SL-123、SL-124）
        case failed
    }

    /// 关掉后接着剩下的时间（SL-44、SL-46、SL-47）
    enum Hold: Hashable { case menu, intervalMenu, filterPanel, cheatSheet, movie, music }

    /// 一张照片最多等多久清晰画面（SL-43、SL-127）
    static let imageWaitLimit: Double = 8
    /// 出错卡片停多久（SL-123、SL-124）
    static let failureDwell: Double = 1
    /// 可选的间隔（SL-39）
    static let intervals = [2, 3, 5, 10]
    static let defaultInterval = 3

    /// 现在放的这一张；nil 只在测试里直接建空会话时出现
    var showing: URL?
    var phase: Phase = .waitingForImage
    /// 空格、控制条按钮、最小化、隐藏、睡眠（SL-60、SL-132、SL-133）
    var userPaused = false
    /// 底片仅跟随本次放映，切换照片、视频和全屏时都不改浏览偏好。
    var stripVisible = false
    /// 确认框开着（SL-74）
    var confirmPaused = false
    var holds: Set<Hold> = []
    /// 剩多少、从哪一刻开始在走
    var timer = SlideshowTimer()
    /// 这一张照片要停多久：间隔，动图是 max(间隔, 一遍的长度)（SL-56）
    private(set) var dwell: Double = 0
    /// 动图一遍的长度；不是动图为 0
    private(set) var animationLength: Double = 0
    /// 勾了随机顺序才有（SL11，技术方案 3.4.6）
    var deck: ShuffleDeck?
    /// 普通的旧式会话跟随目录，新放映按本轮已经确认的可见范围播放。
    var queue: [URL]?
    /// 开播时定下的完整一轮。queue 每次按它和当前列表重新算，去掉的回来了还在原来的位置
    var scope: SlideshowScope?
    /// 短片按整组选片做一轮，不用顺序放映时从当前位置截短的队列。
    var movieRange: MovieRange?
    var movieFailures = Set<URL>()
    var hasPhotos = true

    init(showing: URL? = nil, phase: Phase = .waitingForImage) {
        self.showing = showing
        self.phase = phase
    }

    /// 文件在外面改了名：还是同一项，不重新计时，队列、这一轮放过的都跟着换
    mutating func rename(_ map: [URL: URL]) {
        let to = { (url: URL) in map[url] ?? url }
        showing = showing.map(to)
        queue = queue?.map(to)
        scope?.rename(map)
        deck?.rename(map)
        movieFailures = Set(movieFailures.map(to))
        movieRange = movieRange.map { MovieRange(urls: Set($0.urls.map(to)), picked: $0.picked, skipped: $0.skipped) }
    }

    /// 放不出声音已经提示过
    var audioNoticed = false

    /// 计时在走：没暂停、没确认框、没有菜单 / 面板开着
    var isRunning: Bool { !userPaused && !confirmPaused && holds.isEmpty }
    /// 控制条画成暂停的样子（SL-74、SL-91）
    var looksPaused: Bool { userPaused || confirmPaused || holds.contains(.movie) }
    /// 轮到的视频该不该在播：菜单、面板开着时视频照常播（SL-46），暂停、确认框时停
    var videoShouldPlay: Bool { !looksPaused }

    // MARK: - 换张、显示、出错

    /// 轮到了新的一张（或从这一张开始）：视频等播完，照片等清晰画面（8 秒兜底）
    mutating func load(_ url: URL, isVideo: Bool, now: Double) {
        showing = url
        animationLength = 0
        if isVideo {
            phase = .video
            timer.clear()
        } else {
            phase = .waitingForImage
            startTimer(Self.imageWaitLimit, now: now)
        }
    }

    /// 画面显示出来了。RAW 先到的内嵌预览不算；相机预览图算（SL-41、SL-42）。
    /// animation：动图一遍的长度（SL-56）
    mutating func shown(isPreview: Bool, isCameraPreview: Bool, animation: Double, interval: Double, now: Double) {
        guard phase == .waitingForImage, !isPreview || isCameraPreview else { return }
        if let showing { movieFailures.remove(showing) }
        phase = .timing
        animationLength = animation
        dwell = max(interval, animation)
        startTimer(dwell, now: now)
    }

    /// 出错卡片：停 1 秒后换下一张（不管间隔是多少）
    mutating func failed(now: Double) {
        if let showing { movieFailures.insert(showing) }
        phase = .failed
        startTimer(Self.failureDwell, now: now)
    }

    /// 视频播完了。返回 true：现在就换下一张；false：等菜单、面板关掉（SL-46）
    mutating func videoEnded() -> Bool {
        guard phase == .video else { return false }
        if isRunning { return true }
        phase = .videoEnded
        return false
    }

    /// 到点了。返回 true：换下一张。等清晰画面的 8 秒到了：按已经显示的画面开始计时（SL-43）
    mutating func fire(now: Double, interval: Double) -> Bool {
        guard let deadline = timer.deadline(), now >= deadline - 0.000_1 else { return false }
        switch phase {
        case .waitingForImage:
            phase = .timing
            dwell = interval
            startTimer(interval, now: now)
            return false
        case .timing, .failed:
            timer.clear()
            return true
        case .video, .videoEnded:
            return false
        }
    }

    /// 改了间隔：在计时的照片按新间隔从头计时（SL-45）
    mutating func intervalChanged(_ interval: Double, now: Double) {
        guard phase == .timing else { return }
        dwell = max(interval, animationLength)
        startTimer(dwell, now: now)
    }

    /// 中途勾上随机顺序：在计时的照片从头计时（SL-118）；视频照常播
    mutating func restartTiming(now: Double) {
        guard phase == .timing else { return }
        startTimer(dwell, now: now)
    }

    // MARK: - 暂停的各种来源

    /// 空格、控制条按钮、最小化等。继续时照片从头计时（SL-61）。返回 true：要换下一张（暂停期间视频播完了）
    mutating func setUserPaused(_ on: Bool, now: Double) -> Bool {
        change(now: now, restart: true) { $0.userPaused = on }
    }

    /// 确认框开着 / 关了。关了以后这一张从头计时（SL-75）
    mutating func setConfirmPaused(_ on: Bool, now: Double) -> Bool {
        change(now: now, restart: true) { $0.confirmPaused = on }
    }

    /// 菜单、面板、速查表：关掉后接着剩下的时间（SL-44、SL-46、SL-47）
    mutating func setHold(_ hold: Hold, _ on: Bool, now: Double) -> Bool {
        change(now: now, restart: false) { s in
            if on { s.holds.insert(hold) } else { s.holds.remove(hold) }
        }
    }

    /// 计时停住或接着走。restart：恢复时在计时的照片从头计时，而不是接着剩下的
    private mutating func change(now: Double, restart: Bool, _ body: (inout SlideshowSession) -> Void) -> Bool {
        let was = isRunning
        body(&self)
        guard was != isRunning else { return false }
        if !isRunning {
            timer.freeze(at: now)
            return false
        }
        if restart, phase == .timing {
            timer.start(dwell, at: now)
        } else {
            timer.resume(at: now)
        }
        return phase == .videoEnded
    }

    private mutating func startTimer(_ seconds: Double, now: Double) {
        timer.start(seconds, at: now, running: isRunning)
    }
}

/// 计时器（技术方案 3.4.1）：时刻都由调用方传进来，测试里用假的时间
struct SlideshowTimer: Equatable {
    /// 还剩多少秒（在走的时候是「从 startedAt 起还剩多少」）；nil = 没在计
    private(set) var remaining: Double?
    /// 从哪一刻开始在走；nil = 停住了
    private(set) var startedAt: Double?

    /// 从头计；running 为 false 时只记下长度，等 resume
    mutating func start(_ seconds: Double, at now: Double, running: Bool = true) {
        remaining = seconds
        startedAt = running ? now : nil
    }

    /// 停住，记下剩多少
    mutating func freeze(at now: Double) {
        guard let s = startedAt, let r = remaining else { return }
        remaining = max(0, r - (now - s))
        startedAt = nil
    }

    /// 接着剩下的走
    mutating func resume(at now: Double) {
        guard remaining != nil, startedAt == nil else { return }
        startedAt = now
    }

    mutating func clear() {
        remaining = nil
        startedAt = nil
    }

    /// 在走的话，什么时候到点
    func deadline() -> Double? {
        guard let s = startedAt, let r = remaining else { return nil }
        return s + r
    }

    /// 停住时还剩多少（测试用）
    func left(at now: Double) -> Double? {
        guard let r = remaining else { return nil }
        guard let s = startedAt else { return r }
        return max(0, r - (now - s))
    }
}

/// 开播时的完整顺序（VA6-18）：从起点绕一圈。只在开播时定，之后新加进文件夹的不进来；
/// 删掉的、筛掉的留着位置，撤销、放开筛选后照原顺序接着放
struct SlideshowScope: Equatable {
    struct Entry: Equatable {
        /// 这一项的文件，原来的在前。「只删除 JPEG」后留下的 RAW 接在后面，撤销后又用回原来的
        var files: [URL]
        /// 上一次算的时候显示的是哪个文件；nil = 不在列表里
        var shown: URL?
    }

    private(set) var entries: [Entry]
    /// 不循环时放前几项：不循环开播是从起点到列表末尾，绕回去的那一段等改成循环、随机才放；循环着开播就是全部
    let tail: Int

    init(urls: [URL], tail: Int) {
        entries = urls.map { Entry(files: [$0], shown: $0) }
        self.tail = tail
    }

    mutating func rename(_ map: [URL: URL]) {
        for i in entries.indices {
            entries[i].files = entries[i].files.map { map[$0] ?? $0 }
            entries[i].shown = entries[i].shown.map { map[$0] ?? $0 }
        }
    }

    func index(of url: URL) -> Int? { entries.firstIndex { $0.shown == url } ?? entries.firstIndex { $0.files.contains(url) } }

    mutating func keep(_ url: URL, insteadOf old: URL) {
        guard let i = index(of: old), !entries[i].files.contains(url) else { return }
        entries[i].files.append(url)
    }

    /// 按现在的列表重新认一遍每一项。shown：这个文件现在由哪个文件代表（RAW + JPEG、实况合成一项）
    mutating func resolve(available: Set<URL>, shown: (URL) -> URL) {
        var seen = Set<URL>()
        for i in entries.indices {
            entries[i].shown = entries[i].files.lazy.map(shown).first { available.contains($0) && !seen.contains($0) }
            if let url = entries[i].shown { seen.insert(url) }
        }
    }

    /// 要放的队列。wraps：循环或随机用完整一轮；都没开时，正在放的那项在前一段里就只放前一段
    func queue(wraps: Bool, showing: Int?) -> [URL] {
        let whole = wraps || showing.map { $0 >= tail } ?? false
        return (whole ? entries[...] : entries.prefix(tail)).compactMap(\.shown)
    }

    /// 正在放的那项没了：往后找第一个还在的，后面没有了就往前找
    func neighbor(of index: Int, in queue: Set<URL>) -> URL? {
        let usable = { (entry: Entry) -> URL? in entry.shown.flatMap { queue.contains($0) ? $0 : nil } }
        return entries[index...].lazy.compactMap(usable).first ?? entries[..<index].reversed().lazy.compactMap(usable).first
    }
}

/// 随机顺序的一轮（SL11，技术方案 3.4.6）：放过的按先后记着，可以退回去再往前走；没放过的已经打乱排好。
/// 纯数据，随机数发生器由调用方传进来（测试里用固定种子）
struct ShuffleDeck: Equatable {
    /// 这一轮放过的，按放的先后
    private(set) var played: [URL]
    /// 现在在 played 的第几个（退回去时小于 played.count - 1）；played 是空的时为 -1
    private(set) var cursor: Int
    /// 这一轮还没放的，已经打乱
    private(set) var remaining: [URL]

    enum Step: Equatable {
        /// 换到这一张
        case show(URL)
        /// 这一轮放完了（往后没有了）
        case roundEnded
        /// 已经是这一轮的第 1 张，往前没有了
        case none
    }

    /// 当前这一张算这一轮的第 1 张，其余的打乱排在后面（SL-108、SL-118）
    init<G: RandomNumberGenerator>(items: [URL], current: URL, using rng: inout G) {
        played = [current]
        cursor = 0
        remaining = items.filter { $0 != current }.shuffled(using: &rng)
    }

    mutating func rename(_ map: [URL: URL]) {
        played = played.map { map[$0] ?? $0 }
        remaining = remaining.map { map[$0] ?? $0 }
    }

    /// 现在放的这一张
    var current: URL? { played.indices.contains(cursor) ? played[cursor] : nil }

    /// 「第几张」：这一轮已经放了几张（退回去时跟着减，SL-113）
    var position: Int { max(1, cursor + 1) }

    /// 往后一张会是哪一张（不动这一轮）：预加载用
    var upcoming: URL? {
        played.indices.contains(cursor + 1) ? played[cursor + 1] : remaining.first
    }

    /// 往后：先沿放过的往前，到头再取没放过的（SL-111）
    mutating func forward() -> Step {
        if played.indices.contains(cursor + 1) {
            cursor += 1
            return .show(played[cursor])
        }
        guard !remaining.isEmpty else { return .roundEnded }
        played.append(remaining.removeFirst())
        cursor = played.count - 1
        return .show(played[cursor])
    }

    /// 往前：回到刚才放过的那一张；已经是这一轮的第 1 张返回 .none（SL-110）
    mutating func back() -> Step {
        guard cursor > 0 else { return .none }
        cursor -= 1
        return .show(played[cursor])
    }

    /// 一轮放完、勾了循环：全部重新打乱开始新的一轮（SL-109）。多于一项时第一张不取上一轮最后那张
    mutating func newRound<G: RandomNumberGenerator>(items: [URL], using rng: inout G) -> URL? {
        let last = current
        var order = items.shuffled(using: &rng)
        if order.count > 1, order[0] == last, let other = order.indices.dropFirst().randomElement(using: &rng) {
            order.swapAt(0, other)
        }
        guard let first = order.first else {
            played = []
            cursor = -1
            remaining = []
            return nil
        }
        played = [first]
        cursor = 0
        remaining = Array(order.dropFirst())
        return first
    }

    /// 点缩略图、删除后跳到相邻的一张等不是这一轮自己换的：这一张算作已经放过，从剩下的里去掉，
    /// 之后接着放剩下的（SL-117）。本来就放过的：回到它那里
    mutating func jump(to url: URL) {
        if let i = played.firstIndex(of: url) {
            cursor = i
            return
        }
        remaining.removeAll { $0 == url }
        played.insert(url, at: cursor + 1)
        cursor += 1
    }

    mutating func jumpToBoundary(last: Bool) -> URL? {
        if last {
            played.append(contentsOf: remaining)
            remaining.removeAll()
        }
        cursor = last ? played.count - 1 : 0
        return current
    }

    /// 列表变了（删除、同步、改筛选）：不在列表里的去掉（SL-115）；新来的随机插进还没放的部分（SL-116）
    mutating func reconcile<G: RandomNumberGenerator>(with items: [URL], using rng: inout G) {
        let present = Set(items)
        let removedBefore = played.prefix(max(0, cursor + 1)).filter { !present.contains($0) }.count
        played.removeAll { !present.contains($0) }
        cursor = min(cursor - removedBefore, played.count - 1)
        remaining.removeAll { !present.contains($0) }
        var known = Set(played)
        known.formUnion(remaining)
        for url in items where !known.contains(url) {
            remaining.insert(url, at: Int.random(in: 0...remaining.count, using: &rng))
            known.insert(url)
        }
    }
}

/// 幻灯片用的随机数：平时是系统的；测试里给种子，每次一样（SplitMix64）
struct SlideshowRandom: RandomNumberGenerator {
    private var state: UInt64?
    private var system = SystemRandomNumberGenerator()

    init(seed: UInt64? = nil) { state = seed }

    mutating func next() -> UInt64 {
        guard var z = state else { return system.next() }
        z &+= 0x9E37_79B9_7F4A_7C15
        state = z
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 不熄屏（技术方案 3.4.10）。真的用 ProcessInfo 的活动；测试里换成只记次数的
@MainActor
protocol SleepBlocker: AnyObject {
    func begin()
    func end()
}

/// 幻灯片进行中不熄屏、不启动屏幕保护（SL-100 至 SL-102）。带「用户发起」：窗口被挡住、一览不在最前面时计时不被系统降速（SL-106）
@MainActor
final class SystemSleepBlocker: SleepBlocker {
    private var activity: NSObjectProtocol?

    func begin() {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .userInitiatedAllowingIdleSystemSleep],
            reason: "Slideshow")
    }

    func end() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
    }
}

/// 幻灯片的时钟：秒，单调递增。测试里设 manual，手动往前推（驱动任务不起，由测试调 slideshowTick）
@MainActor
final class SlideshowClock {
    private let origin = ContinuousClock.now
    /// 不为 nil：测试用的假时间
    var manual: Double?

    var now: Double {
        if let manual { return manual }
        let d = ContinuousClock.now - origin
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}

/// 幻灯片驱动的杂项（不被观察）：计时任务、各种监听、不熄屏。整个放在 BrowserModel 的一个属性里
@MainActor
final class SlideshowRuntime {
    let options = PresentationOptions()
    var origin: PresentationOrigin?
    /// 按本轮顺序排列的底片，列表变化、洗牌、跳到未放项目和结束时清空。
    var stripCache: [MediaItem]?
    /// 删除当前项或改筛选后，列表层给出的相邻项可能不在放映范围内。
    var nextInScope: URL?
    var clock = SlideshowClock()
    var sleepBlocker: SleepBlocker = SystemSleepBlocker()
    /// 睡到下一个时间点的任务
    var task: Task<Void, Never>?
    /// 菜单、最小化、隐藏、睡眠的通知
    var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// 正在跟踪的系统菜单（开始 / 结束跟踪的通知配对）
    var trackingMenus: Set<ObjectIdentifier> = []
    /// 盯筛选面板、确认框的观察是第几轮（开始、退出各加 1）：旧的一轮回调时对不上就不再登记
    var observeGeneration = 0
    /// 不熄屏的活动现在开着
    var blocking = false
    /// 暂停后到这一刻放开不熄屏（SL-101）
    var sleepReleaseAt: Double?
    /// 正在自动换张（淡入淡出、和点缩略图区分开）
    var autoStep = false
    /// 自动换到的那一张：它的画面换上来时淡入淡出 0.3 秒（SL-24）；手动换张时清掉（SL-25）
    var fadeURL: URL?
    /// 幻灯片控制条此刻的宽（控制条报上来；滚轮分流按它算控制条那一块，TW-25）
    var barWidth: CGFloat?
    /// 视频播完的回调晚一拍执行（播放器在回调之后还要改自己的状态）
    var endTask: Task<Void, Never>?
    /// 随机顺序用的随机数（测试里给种子）
    var random = SlideshowRandom()
    /// 「只删除 JPEG」正把当前换成留下的 RAW（from：删掉的 JPEG，to：RAW）：只在换列表的那一下有值，
    /// slideshowCurrentDidLoad 据此把它算作同一项、不重新计时
    var keptHalf: (from: URL, to: URL)?
}
