import Foundation

/// 一项实际用了哪种日期（VA5-107）。组标题按这个顺序列出。
enum GroupDateKind: Int, CaseIterable, Sendable {
    case taken, added, created, modified

    var title: String {
        switch self {
        case .taken: String(localized: "group.kind.taken", defaultValue: "拍摄", comment: "日期组标题里的日期种类")
        case .added: String(localized: "group.kind.added", defaultValue: "添加", comment: "日期组标题里的日期种类")
        case .created: String(localized: "group.kind.created", defaultValue: "创建", comment: "日期组标题里的日期种类")
        case .modified: String(localized: "group.kind.modified", defaultValue: "修改", comment: "日期组标题里的日期种类")
        }
    }

    var missing: String {
        switch self {
        case .taken: String(localized: "没有拍摄时间")
        case .added: String(localized: "没有添加时间")
        case .created: String(localized: "没有创建时间")
        case .modified: String(localized: "没有修改时间")
        }
    }
}

/// 分桶和标题共用的日期。文件时间已换到本地日历，拍摄记录本来就是相机当地时间。
struct GroupStamp: Equatable, Sendable {
    let clock: Double?
    let kind: GroupDateKind
    /// 按拍摄时间分组时的文件夹：单独一组，两种顺序都在最前（VA5-104）
    var pinned = false
}

/// 分组用哪种日期（VA5-102、VA5-103），和排序方式无关。
enum GroupDate: String, CaseIterable, Sendable {
    case automatic, added, captureTime, created, modified

    init(sort key: SortKey) {
        self = switch key {
        case .added: .added
        case .captureTime: .captureTime
        case .created: .created
        case .modified: .modified
        case .name, .rating: .automatic
        }
    }

    private var sortKey: SortKey? {
        switch self {
        case .automatic: nil
        case .added: .added
        case .captureTime: .captureTime
        case .created: .created
        case .modified: .modified
        }
    }

    var title: String {
        sortKey?.title ?? String(localized: "groupDate.automatic", defaultValue: "自动", comment: "分组日期：照片视频按拍摄时间，文件夹按添加时间")
    }

    /// 选项下面那句说明
    var note: String {
        switch self {
        case .automatic: String(localized: "照片和视频按拍摄时间，文件夹按添加时间。")
        case .captureTime: String(localized: "文件夹没有拍摄时间，单独放在最前面。")
        case .added: String(localized: "没有添加时间的归到“日期未知”，放在最后。")
        case .created: String(localized: "没有创建时间的归到“日期未知”，放在最后。")
        case .modified: String(localized: "没有修改时间的归到“日期未知”，放在最后。")
        }
    }

    var usesCapture: Bool { self == .automatic || self == .captureTime }

    func stamp(_ item: MediaItem, capture: [URL: CaptureRecord], zone: TimeZone) -> GroupStamp {
        func file(_ key: SortKey, _ kind: GroupDateKind) -> GroupStamp {
            GroupStamp(clock: key.fileDate(of: item).map { CaptureReader.wallClock(of: $0, zone: zone) }, kind: kind)
        }
        switch self {
        case .automatic, .captureTime: return GroupStamp(clock: capture[item.url]?.wallClock, kind: .taken)
        case .added: return file(.added, .added)
        case .created: return file(.created, .created)
        case .modified: return file(.modified, .modified)
        }
    }

    func stamp(_ folder: Subfolder, zone: TimeZone) -> GroupStamp {
        func stamp(_ date: Date?, _ kind: GroupDateKind) -> GroupStamp {
            GroupStamp(clock: date.map { CaptureReader.wallClock(of: $0, zone: zone) }, kind: kind)
        }
        switch self {
        case .automatic:
            if folder.addedDate == nil, let created = folder.creationDate { return stamp(created, .created) }
            return stamp(folder.addedDate, .added)
        case .captureTime: return GroupStamp(clock: nil, kind: .taken, pinned: true)
        case .added: return stamp(folder.addedDate, .added)
        case .created: return stamp(folder.creationDate, .created)
        case .modified: return stamp(folder.modificationDate, .modified)
        }
    }
}

/// 区间属于传入的列表。网格用混排格子的下标，底片和放映仍只用媒体下标。
struct MediaDateSection: Equatable, Sendable {
    let title: String
    /// 用了哪种日期，或缺哪种
    var detail = ""
    let range: Range<Int>
}

enum DateGrouping: String, CaseIterable, Sendable {
    case none, recent, day, month, year

    /// 面板分段里的字
    var title: String {
        switch self {
        case .none: String(localized: "不分组")
        case .recent: String(localized: "按远近")
        case .day: String(localized: "按日")
        case .month: String(localized: "按月")
        case .year: String(localized: "按年")
        }
    }

    /// 工具栏按钮上的字。中文和分段相同，英文多一个 By
    var buttonTitle: String {
        switch self {
        case .none: String(localized: "不分组")
        case .recent: String(localized: "group.button.recent", defaultValue: "按远近", comment: "分组后工具栏按钮上的字")
        case .day: String(localized: "group.button.day", defaultValue: "按日", comment: "分组后工具栏按钮上的字")
        case .month: String(localized: "group.button.month", defaultValue: "按月", comment: "分组后工具栏按钮上的字")
        case .year: String(localized: "group.button.year", defaultValue: "按年", comment: "分组后工具栏按钮上的字")
        }
    }

    /// 工具栏按钮提示的开头
    var summary: String {
        switch self {
        case .none: String(localized: "不分组")
        case .recent: String(localized: "按远近分组")
        case .day: String(localized: "按日分组")
        case .month: String(localized: "按月分组")
        case .year: String(localized: "按年分组")
        }
    }
}

/// 一次分组的全部设置。排序、网格和组标题都用同一份。
struct GroupRule: Equatable, Sendable {
    var unit = DateGrouping.none
    var date = GroupDate.automatic
    var newestFirst = true
    /// 本地的今天，从 1970-01-01 数的天数。只有“按远近”用它
    var today: Int32 = GroupRule.day(of: Date())

    static func day(of date: Date, zone: TimeZone = .autoupdatingCurrent) -> Int32 {
        day(CaptureReader.wallClock(of: date, zone: zone))
    }

    private static func day(_ clock: Double) -> Int32 { Int32(clamping: Int((clock / 86_400).rounded(.down))) }

    // 固定的几组比任何年月都大，新的在上。单独放的文件夹最大，缺日期的最小。
    private static let pinned = Int.max, unknown = Int.min
    private enum Near: Int { case month = 1, week, yesterday, today, future
        var key: Int { Int.max - 10 + rawValue }
    }

    /// 和日期筛选共用 GMT 日历。按日无需日历转换，月和年仅转换每个不同的日期一次。
    func keys(_ stamps: [GroupStamp]) -> [Int] {
        var byDay: [Int32: Int] = [:]
        return stamps.map { stamp in
            if stamp.pinned { return Self.pinned }
            guard let clock = stamp.clock else { return Self.unknown }
            let day = Self.day(clock)
            if unit == .day { return Int(day) }
            if unit == .recent {
                switch Int(today) - Int(day) {
                case ..<0: return Near.future.key
                case 0: return Near.today.key
                case 1: return Near.yesterday.key
                case 2...7: return Near.week.key
                case 8...30: return Near.month.key
                default: break
                }
            }
            if let cached = byDay[day] { return cached }
            let components = DayText.calendar.dateComponents([.year, .month], from: DayText.date(day))
            let key = (components.year ?? 0) * 12 + (unit == .year ? 0 : (components.month ?? 1) - 1)
            byDay[day] = key
            return key
        }
    }

    /// 两个不同的组谁在前。单独放的文件夹总在最前，缺日期的总在最后（VA5-104、VA5-106）
    func precedes(_ a: Int, _ b: Int) -> Bool {
        if a == Self.pinned || b == Self.unknown { return true }
        if b == Self.pinned || a == Self.unknown { return false }
        return newestFirst ? a > b : a < b
    }

    /// 一次稳定分桶，组内沿用传入的先后。
    func arrange(_ ranked: [MediaItem], capture: [URL: CaptureRecord], zone: TimeZone = .autoupdatingCurrent) -> [MediaItem] {
        guard unit != .none, ranked.count > 1 else { return ranked }
        let keys = keys(ranked.map { date.stamp($0, capture: capture, zone: zone) })
        var buckets: [Int: [MediaItem]] = [:]
        for i in ranked.indices { buckets[keys[i], default: []].append(ranked[i]) }
        return buckets.keys.sorted { $0 != $1 && precedes($0, $1) }.flatMap { buckets[$0] ?? [] }
    }

    /// 过滤后直接读连续段。格式化器只按每次列表变化创建一次。
    func sections(_ visible: [MediaItem], capture: [URL: CaptureRecord], zone: TimeZone = .autoupdatingCurrent) -> [MediaDateSection] {
        guard unit != .none, !visible.isEmpty else { return [] }
        let stamps = visible.map { date.stamp($0, capture: capture, zone: zone) }
        return sections(stamps, keys: keys(stamps))
    }

    func sections(_ stamps: [GroupStamp], keys: [Int]) -> [MediaDateSection] {
        guard unit != .none, !stamps.isEmpty else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans")
        formatter.calendar = DayText.calendar
        formatter.timeZone = DayText.calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(unit == .day ? "yMMMMdEEE" : unit == .year ? "y" : "yMMMM")
        let comma = String(localized: "group.kind.separator", defaultValue: "、", comment: "日期组标题里两种日期之间的分隔")
        func title(_ key: Int, _ clock: Double?) -> String {
            switch key {
            case Self.pinned: return String(localized: "group.folders", defaultValue: "文件夹", comment: "按拍摄时间分组时，文件夹单独一组的标题")
            case Self.unknown: return String(localized: "日期未知")
            case Near.future.key: return String(localized: "今天以后")
            case Near.today.key: return String(localized: "今天")
            case Near.yesterday.key: return String(localized: "昨天")
            case Near.week.key: return String(localized: "过去 7 天")
            case Near.month.key: return String(localized: "过去 30 天")
            default: return clock.map { formatter.string(from: Date(timeIntervalSince1970: $0)) } ?? ""
            }
        }
        var sections: [MediaDateSection] = []
        var start = 0
        var kinds: Set<GroupDateKind> = []
        for end in 1...stamps.count {
            kinds.insert(stamps[end - 1].kind)
            guard end == stamps.count || keys[end] != keys[start] else { continue }
            let missing = stamps[start].clock == nil
            let detail = GroupDateKind.allCases.filter(kinds.contains).map { missing ? $0.missing : $0.title }.joined(separator: comma)
            sections.append(MediaDateSection(title: title(keys[start], stamps[start].clock), detail: detail, range: start..<end))
            start = end
            kinds = []
        }
        return sections
    }
}

extension BrowserModel {
    /// 现在生效的分组。`groupToday` 在重排列表时更新，网格和底片总用同一天。
    var groupRule: GroupRule {
        GroupRule(unit: dateGrouping, date: groupDate, newestFirst: groupsNewestFirst, today: groupToday)
    }

    /// 分组要等拍摄信息
    var groupsByCapture: Bool { dateGrouping != .none && groupDate.usesCapture }

    func applyDateGrouping(_ group: DateGrouping, date: GroupDate? = nil, newestFirst: Bool? = nil) {
        guard canChangeSort else { return }
        dateGrouping = group
        settings.dateGrouping = group
        if let date { groupDate = date }
        settings.groupDate = groupDate
        if let newestFirst {
            groupsNewestFirst = newestFirst
            settings.groupsNewestFirst = newestFirst
        }
        rebuildList(keeping: current)
        if isGrid, let focus = grid.focus { requestGridScroll(to: focus) }
    }

    /// 过了零点、改了系统时间或换了时区（VA5-105）。选中的和看到的位置不动。
    func groupDayDidChange(zoneChanged: Bool = false) {
        guard hasOpenedFolder, dateGrouping != .none else { return }
        guard zoneChanged || (dateGrouping == .recent && GroupRule.day(of: groupNow()) != groupToday) else { return }
        rebuildList(keeping: current, keepGridAnchor: true)
    }

    func jumpToDate(_ target: URL) {
        guard isGrid, gridEntryURLs.contains(target) else { return }
        var next = grid
        next.focus = target
        next.anchor = target
        setGridSelection(next, scrollToFocus: true)
    }

    func ratingOrderDidChange() {
        guard sortOrder.key == .rating, ratingsLoaded else { return }
        ratingSortDeferred = true
        if isGrid { flushDeferredRatingSort() }
    }

    func flushDeferredRatingSort() {
        guard ratingSortDeferred else { return }
        ratingSortDeferred = false
        guard sortOrder.key == .rating else { return }
        rebuildList(keeping: current)
        if isGrid, let focus = grid.focus { requestGridScroll(to: focus) }
    }
}
