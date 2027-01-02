import Foundation

/// “显示日期”的三档，放映和导出短片共用（VA6-37、VX2-12）
nonisolated enum PhotoDateStyle: String, CaseIterable, Sendable {
    case none, month, day

    var title: String {
        switch self {
        case .none: String(localized: "不显示")
        case .month: String(localized: "年月")
        case .day: String(localized: "年月日")
        }
    }
}

/// 画在照片上的拍摄日期。只收拍摄时间，按拍摄地的当地日期取年月日；没有拍摄时间时为 nil（VA6-39）
nonisolated struct PhotoDate: Sendable, Equatable {
    /// 年、月、日（选年月时没有日），月和日补零
    let parts: [String]
    var dotted: String { parts.joined(separator: ".") }

    /// 环幕和无特效把年份和月日分开写：2025、10月18日；英文 2025、October 18（VA6-45）
    func words(chinese: Bool = Self.chinese) -> (year: String, rest: String) {
        guard parts.count > 1, let month = Int(parts[1]) else { return (parts.first ?? "", "") }
        let day = parts.count > 2 ? Int(parts[2]) : nil
        if chinese { return (parts[0], "\(month)月" + (day.map { "\($0)日" } ?? "")) }
        return (parts[0], Self.english.monthSymbols[month - 1] + (day.map { " \($0)" } ?? ""))
    }

    static let chinese = (Bundle.main.preferredLocalizations.first ?? "zh-Hans").hasPrefix("zh")
    private static let english: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }()

    init?(clock: Double?, style: PhotoDateStyle) {
        guard style != .none, let clock, clock.isFinite else { return nil }
        let c = DayText.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: clock))
        guard let year = c.year, let month = c.month, let day = c.day else { return nil }
        let date = [String(format: "%04d", year), String(format: "%02d", month), String(format: "%02d", day)]
        parts = style == .day ? date : Array(date.prefix(2))
    }
}

/// 环幕和无特效的日期什么时候出现、什么时候淡出。放映按实际换片往里记，短片按顺序从头记一遍，
/// 两边用同一份判断（VA6-46 至 51、VX2-13）。时间单位是秒，起点由调用的一方定
nonisolated struct PhotoDateCue: Equatable {
    // 画板 1182、1183 的时间
    static let wallOut = 0.3, wallIn = 0.6
    static let titleDelay = 0.2, titleIn = 0.4, titleOut = 0.6, titleCut = 0.16
    /// 无特效全显多久。每张 2 秒时留到换片
    static func hold(_ interval: Int, video: Bool = false) -> Double {
        switch interval {
        case ...2: video ? 1.6 : .infinity
        case 3: 1.6
        case ..<10: 2.4
        default: 3
        }
    }

    struct Level: Equatable {
        let date: PhotoDate
        let url: URL?
        let alpha: Double
    }
    private struct Fade: Equatable {
        let date: PhotoDate
        let url: URL?
        let level, start: Double
    }

    private var turns = 0
    private var reduced = false
    // 环幕：墙上亮着的字和正在暗下去的字
    private var lit: PhotoDate?
    private var litStart = 0.0, litDelay = 0.0, litBase = 0.0
    private var dimming: Fade?
    // 无特效：这一张要出现的字、换片时还没淡完的字、上一次的日期
    private var title: Fade?
    private var hold = 0.0
    private var cut: Fade?
    private var last: PhotoDate?

    static func ramp(_ t: Double, _ from: Double, _ length: Double) -> Double {
        let x = min(1, max(0, (t - from) / length))
        return x * x * (3 - 2 * x)
    }

    /// 换到一张照片。soft 是自动换片，旧字可以跟着淡出；手动换片当场消失
    mutating func turn(to date: PhotoDate?, url: URL?, at now: Double, hold: Double, soft: Bool = true, reduced: Bool = false) {
        self.reduced = reduced
        turnWall(date, now)
        let level = titleAlpha(now)
        cut = nil
        if soft, !reduced, level > 0, let title { cut = Fade(date: title.date, url: title.url, level: level, start: now) }
        title = nil
        if let date, date != last {
            title = Fade(date: date, url: url, level: 1, start: now)
            self.hold = hold
            last = date
        }
        turns += 1
    }

    private mutating func turnWall(_ date: PhotoDate?, _ now: Double) {
        guard date != lit || turns == 0 else { return }
        let level = litAlpha(now)
        if let lit, level > 0 { dimming = Fade(date: lit, url: nil, level: level, start: now) }
        lit = date
        litStart = now
        litDelay = Self.wallOut
        litBase = turns == 0 || reduced ? 1 : 0
        if reduced { dimming = nil }
        if let old = dimming, old.date == date {
            // 翻回去时旧字还没暗完，从现在的亮度接着亮
            litBase = dimAlpha(now)
            litDelay = 0
            dimming = nil
        }
    }

    /// 放映中关掉了日期：墙上不留字，再打开时直接是那一张的日期
    mutating func hush() {
        lit = nil
        dimming = nil
        title = nil
        cut = nil
        turns = 0
    }

    /// 中途换了特效：墙上直接是当前日期，无特效不补放
    mutating func settle() {
        litBase = 1
        dimming = nil
        title = nil
        cut = nil
    }

    private func litAlpha(_ now: Double) -> Double {
        lit == nil ? 0 : litBase + (1 - litBase) * Self.ramp(now - litStart, litDelay, Self.wallIn)
    }

    private func dimAlpha(_ now: Double) -> Double {
        dimming.map { $0.level * (1 - Self.ramp(now - $0.start, 0, Self.wallOut)) } ?? 0
    }

    private func titleAlpha(_ now: Double) -> Double {
        guard let title else { return 0 }
        let t = now - title.start, shown = Self.titleDelay + Self.titleIn + hold
        if reduced { return t >= Self.titleDelay && t < shown ? 1 : 0 }
        return Self.ramp(t, Self.titleDelay, Self.titleIn) * (1 - Self.ramp(t, shown, Self.titleOut))
    }

    /// 墙上此刻有哪些字。日期没变时一直是同一个字、同样的亮度
    func wall(at now: Double) -> [Level] {
        [dimming.map { Level(date: $0.date, url: nil, alpha: dimAlpha(now)) },
         lit.map { Level(date: $0, url: nil, alpha: litAlpha(now)) }].compactMap { $0 }.filter { $0.alpha > 0.001 }
    }

    /// 无特效此刻有哪些字。leaving 是上一张还没淡完的，current 是这一张的
    func titles(at now: Double) -> (leaving: Level?, current: Level?) {
        let old = cut.map { Level(date: $0.date, url: $0.url, alpha: $0.level * max(0, 1 - (now - $0.start) / Self.titleCut)) }
        let new = title.map { Level(date: $0.date, url: $0.url, alpha: titleAlpha(now)) }
        return (old.flatMap { $0.alpha > 0.001 ? $0 : nil }, new.flatMap { $0.alpha > 0.001 ? $0 : nil })
    }

    /// 到这一刻以后不会再变，不用逐帧画
    var wallEnd: Double {
        max(litStart + litDelay + Self.wallIn, dimming.map { $0.start + Self.wallOut } ?? 0)
    }
    var titleEnd: Double {
        let shown = title.map { $0.start + Self.titleDelay + Self.titleIn + (hold.isFinite ? hold + Self.titleOut : 0) }
        return max(shown ?? 0, cut.map { $0.start + Self.titleCut } ?? 0)
    }
}

/// 日期层盯着的几样东西：画面上是哪一张、它的日期、现在怎么画
struct PresentationDateKey: Equatable {
    var url: URL?
    var date: PhotoDate?
    var scene = ViewingEffect.plain
}

extension BrowserModel {
    /// 动图和照片一样套特效，日期也跟着特效画（0.9.1 B16）
    var presentationDateKey: PresentationDateKey {
        guard slideshow != nil, presentationOptions.date != .none, failure == nil else { return PresentationDateKey() }
        let scene = usesPrintStage ? presentedViewingEffect : .plain
        // 无特效看画面上真的是哪一张：下一张还没解码好时，旧照片还在，不能先写新日期
        // 环幕在下一张还没有图可用时也留着旧照片（PrintRoll），日期一起等
        let url = scene == .plain ? displayedItem?.url : current.flatMap { hasEffectImage(for: $0) ? $0.url : nil }
        return PresentationDateKey(url: url, date: presentationDate(for: url), scene: scene)
    }

    private func hasEffectImage(for item: MediaItem) -> Bool {
        activeEffectImage != nil || ThumbnailStore.large.cached(item) != nil || ThumbnailStore.shared.cached(item) != nil
    }

    func turnPresentationDate(from old: PresentationDateKey, to new: PresentationDateKey, reduced: Bool) {
        guard slideshow != nil else { return }
        if presentationOptions.date == .none { presentationOptions.cue.hush() }
        guard let url = new.url else { return }
        guard presentationOptions.cueURL != url || old.date != new.date else {
            if old.scene != new.scene { presentationOptions.cue.settle() }
            return
        }
        presentationOptions.cueURL = url
        presentationOptions.cue.turn(to: new.date, url: url, at: ProcessInfo.processInfo.systemUptime,
                                     hold: PhotoDateCue.hold(settings.slideshowInterval, video: current?.kind == .video),
                                     soft: slideshowFade(for: url) != nil, reduced: reduced)
    }

    /// 放映中这一项该显示的日期。没在放映、没打开、没有拍摄时间或还没读到时为 nil
    func presentationDate(for url: URL?) -> PhotoDate? {
        guard slideshow != nil, presentationOptions.date != .none, let url else { return nil }
        let record = captureRecords[url] ?? presentationOptions.records[url]
        return PhotoDate(clock: record?.wallClock, style: presentationOptions.date)
    }

    /// 当前这张和前后各两张里，文件夹的索引还没读到的（外接盘、刚打开的大文件夹）
    var presentationDateNeeds: [MediaItem] {
        guard slideshow != nil, presentationOptions.date != .none else { return [] }
        return [0, 1, -1, 2, -2].compactMap { $0 == 0 ? current : effectNeighbor($0) }
            .filter { captureRecords[$0.url] == nil && presentationOptions.records[$0.url] == nil }
    }

    /// 在后台提前读，不等它换片。读到一张记一张
    func readPresentationDates(_ items: [MediaItem]) async {
        for item in items {
            guard !Task.isCancelled else { return }
            let record = await CaptureReader.read(item)
            // 读到一半被取消的视频会返回空记录，不能记成“没有拍摄时间”
            guard !Task.isCancelled, slideshow != nil else { return }
            presentationOptions.records[item.url] = record
        }
    }
}
