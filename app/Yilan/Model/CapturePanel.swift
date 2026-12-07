import Foundation

// 筛选面板「拍摄信息」一组要显示什么（v0.7 B6，技术方案第三部分 3.2.6）：纯函数，界面只照着画

/// 拍摄信息的五个分区（顺序固定，FL-25）
enum CapturePartition: Int, CaseIterable, Identifiable, Sendable {
    case day, camera, lens, focal, orientation

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .day: String(localized: "拍摄日期", comment: "筛选面板分区名、条件列表")
        case .camera: String(localized: "相机")
        case .lens: String(localized: "镜头")
        case .focal: String(localized: "焦距")
        case .orientation: String(localized: "方向", comment: "筛选面板分区名、条件列表")
        }
    }
}

enum CapturePanel {
    /// 相机、镜头先列几个（FL-49、FL-50）
    static let listLimit = 8
    /// 拍摄日期超过这么多天按月折叠（FL-58）
    static let dayLimit = 14

    /// 当前类型下出现哪些分区（FL-37、FL-40、FL-122）：种类（含「无记录」）有两种及以上，或这个分区在 effective 之后还有选择
    static func partitions(_ values: PartitionValues, effective f: BrowseFilter) -> [CapturePartition] {
        CapturePartition.allCases.filter { p in
            switch p {
            case .day: values.dayKinds >= 2 || f.captureDay.isActive
            case .camera: values.cameraKinds >= 2 || f.camera.isActive
            case .lens: values.lensKinds >= 2 || f.lens.isActive
            case .focal: values.bandKinds >= 2 || f.focal.isActive
            case .orientation: values.orientationKinds >= 2 || f.orientation.isActive
            }
        }
    }

    /// 相机、镜头的顺序（FL-46）：按当前类型下不筛选时的数量从多到少，相同按名字；
    /// 只看 available，不看筛选条件和 FilterFacets，所以勾选、改别的条件时不跳
    static func order(_ counts: [Int16: Int], names: [String]) -> [Int16] {
        counts.keys.sorted { a, b in
            let ca = counts[a] ?? 0, cb = counts[b] ?? 0
            if ca != cb { return ca > cb }
            return names[Int(a)].localizedStandardCompare(names[Int(b)]) == .orderedAscending
        }
    }

    /// 长列表先列前 8 个（FL-50 至 FL-52）：前 8 个之外已选中的直接补在后面，more 是没列出来的个数。
    /// expanded：点了「还有 N 项」，全部列出（more 为 0）。extra：选中、但哪个类型下都没有文件了的值（数量 0，FL-22），排在最后
    static func rows(order: [Int16], selected: Set<Int16>, expanded: Bool,
                     limit: Int = listLimit) -> (rows: [Int16], more: Int) {
        guard order.count > limit, !expanded else { return (order, 0) }
        let shown = order.enumerated().filter { $0.offset < limit || selected.contains($0.element) }.map(\.element)
        return (shown, order.count - shown.count)
    }

    /// 拍摄日期按月折叠时的一个月
    struct Month: Equatable, Identifiable {
        /// 这个月第一天的 day 值（当钥匙用）
        let id: Int32
        let days: [Int32]
    }

    /// 按月分组（日期从早到晚）
    static func months(_ days: [Int32]) -> [Month] {
        var result: [Month] = []
        var current: (key: Int, start: Int32, days: [Int32])?
        for day in days.sorted() {
            let c = DayText.calendar.dateComponents([.year, .month], from: DayText.date(day))
            let key = (c.year ?? 0) * 12 + (c.month ?? 0)
            if current?.key == key {
                current?.days.append(day)
            } else {
                if let current { result.append(Month(id: current.start, days: current.days)) }
                current = (key, day, [day])
            }
        }
        if let current { result.append(Month(id: current.start, days: current.days)) }
        return result
    }

    /// 月份勾选框的三态（FL-60）
    enum MonthCheck { case none, partial, all }

    static func check(_ month: Month, selected: Set<Int32>) -> MonthCheck {
        let n = month.days.filter(selected.contains).count
        return n == 0 ? .none : (n == month.days.count ? .all : .partial)
    }

    /// 文件夹里的日期跨了年份（FL-62）
    static func spansYears(_ days: [Int32]) -> Bool {
        Set(days.map { DayText.calendar.component(.year, from: DayText.date($0)) }).count > 1
    }
}

/// 拍摄日期的文字（FL-56、FL-62、FL-66）：day × 86400 当成 GMT 的时刻，用 GMT 日历排（不能用本机时区，否则会错一天）。
/// 格式串本身是本地化字符串：中文按文案表（「10 月 12 日 周一」，数字两边有空格），英文用系统的写法（「Mon, Oct 12」）
enum DayText {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "GMT")!
        return c
    }()

    static func date(_ day: Int32) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }

    private static func format(_ pattern: String, _ day: Int32) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date(day))
    }

    /// 面板里的一天：带星期，跨年时带年份
    static func full(_ day: Int32, withYear: Bool) -> String {
        withYear
            ? format(String(localized: "y 年 M 月 d 日 EEE", comment: "日期格式（DateFormatter）：拍摄日期的一天，跨年时带年份"), day)
            : format(String(localized: "M 月 d 日 EEE", comment: "日期格式（DateFormatter）：拍摄日期的一天，带星期"), day)
    }

    /// 收起的行、按钮摘要：不带星期
    static func short(_ day: Int32) -> String {
        format(String(localized: "M 月 d 日", comment: "日期格式（DateFormatter）：收起的行、按钮摘要里的一天"), day)
    }

    /// 条件列表里同一个月的第二天起只写日（只在中文里省，FL-76）
    static func dayOnly(_ day: Int32) -> String {
        format(String(localized: "d 日", comment: "日期格式（DateFormatter）：条件列表里同一个月的第二天起只写日；英文写全"), day)
    }

    static func month(_ day: Int32) -> String {
        format(String(localized: "y 年 M 月", comment: "日期格式（DateFormatter）：拍摄日期按月折叠时的月份"), day)
    }
}

extension CapturePanel {
    /// 收起的行右边写什么（FL-28）；没选是 nil（界面写灰色的「不限」）。按钮摘要（FL-66、FL-68）用同一套，
    /// 只差相机写短名、只选「无记录」时写「无相机记录」这类
    static func value(_ p: CapturePartition, _ f: BrowseFilter, table: FactsTable, forButton: Bool = false) -> String? {
        let noInfo = String(localized: "无记录", comment: "筛选面板：每个分区末尾的选项")
        switch p {
        case .day:
            let c = f.captureDay
            guard c.isActive else { return nil }
            if c.count > 1 { return String(localized: "\(c.count) 天", comment: "筛选：拍摄日期选了几天（至少 2）") }
            if let d = c.days.first { return DayText.short(d) }
            return forButton ? String(localized: "无拍摄日期", comment: "按钮摘要：拍摄日期只选了「无记录」") : noInfo
        case .camera, .lens:
            let c = p == .camera ? f.camera : f.lens
            guard c.isActive else { return nil }
            if c.count > 1 {
                return p == .camera ? String(localized: "\(c.count) 台相机", comment: "筛选：选了几台相机（至少 2）")
                    : String(localized: "\(c.count) 支镜头", comment: "筛选：选了几支镜头（至少 2）")
            }
            if let key = c.names.first {
                if p == .camera {
                    let id = table.cameraIDs[key]
                    if forButton, let id { return table.cameraShortNames[Int(id)] }
                    return id.map { table.cameraNames[Int($0)] } ?? c.display[key] ?? key
                }
                return table.lensName(forKey: key) ?? c.display[key] ?? key
            }
            guard forButton else { return noInfo }
            return p == .camera ? String(localized: "无相机记录", comment: "按钮摘要：相机只选了「无记录」")
                : String(localized: "无镜头记录", comment: "按钮摘要：镜头只选了「无记录」")
        case .focal:
            let c = f.focal
            guard c.isActive else { return nil }
            if c.count > 1 { return String(localized: "\(c.count) 个焦段", comment: "筛选：选了几个焦段（至少 2）") }
            if let b = c.bands.first { return b.shortTitle }
            return forButton ? String(localized: "无焦距记录", comment: "按钮摘要：焦距只选了「无记录」") : noInfo
        case .orientation:
            let c = f.orientation.selected
            guard !c.isEmpty else { return nil }
            if c.count > 1 { return String(localized: "\(c.count) 种方向", comment: "筛选：选了几种方向（至少 2）") }
            return c.first?.title
        }
    }
}
