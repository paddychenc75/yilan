import Foundation

/// 顶部筛选按钮的摘要和悬停时的条件列表（v0.7 FL-65 至 FL-78，技术方案第三部分 3.2.7）。纯函数，按生效的那一份算
/// （暂时不起作用的值不写、不计数，FL-124）
struct FilterSummary: Equatable {
    /// 条件列表的一行：左边条件名，右边最多 3 个值的全名，total 是这种条件一共选了几个值（FL-77）
    struct Line: Equatable {
        let title: String
        let values: [String]
        let total: Int

        /// 右边那一列：顿号（英文逗号）连起来，超过 3 个加「等 N 个」/「and M more」
        var text: String {
            let joined = values.joined(separator: String(localized: "、", comment: "条件列表里多个值之间的分隔（英文是逗号加空格）"))
            guard total > values.count else { return joined }
            // 中文写一共几个，英文写没写出来的几个（FL-77）
            let n = FilterSummary.isChinese ? total : total - values.count
            return joined + String(localized: " 等 \(n) 个", comment: "条件列表：一种条件选了超过 3 个值。中文 N 是总数，英文 N 是没写出来的个数")
        }
    }

    /// 「≥4 星」「10 月 12 日」「长焦」…，按面板的顺序（FL-65）
    var parts: [String] = []
    /// 每一段有没有被省略、是不是只选了一个值
    private var partsFull: [Bool] = []
    var lines: [Line] = []

    /// 生效的条件种类数
    var kinds: Int { parts.count }
    var isActive: Bool { !parts.isEmpty }
    /// 不超过 3 种用「 · 」连；超过写「N 项条件」（FL-69）；没有筛选是 nil
    var buttonText: String? {
        guard isActive else { return nil }
        return kinds > 3 ? String(localized: "\(kinds) 项条件", comment: "筛选按钮摘要：超过 3 种条件时只写种类数") : parts.joined(separator: " · ")
    }
    /// 每种只选了一个值、没合并、名字没被省略（FL-74）。按钮缩成数字时由视图再判一次
    var writtenInFull: Bool { kinds <= 3 && !partsFull.contains(false) }

    static var isChinese: Bool { (Bundle.main.preferredLocalizations.first ?? "zh-Hans").hasPrefix("zh") }

    /// 镜头名超过 16 个字符从中间省略（FL-66，和设计稿 midEll 一样：前 7 + … + 后 7）
    static func middleEllipsis(_ s: String, max: Int = 16) -> String {
        guard s.count > max else { return s }
        return String(s.prefix(max / 2 - 1)) + "…" + String(s.suffix(max / 2 - 1))
    }

    /// pairPart：格式分区里「实况」「RAW + JPEG」两个胶囊在摘要里怎么写，由 C 提供（3.2.8）；没选这两个时返回 nil
    static func make(_ f: BrowseFilter, type: MediaFilter = .all, table: FactsTable, pairPart: (BrowseFilter) -> String? = { _ in nil }) -> FilterSummary {
        var s = FilterSummary()
        func add(_ title: String, _ part: String, full: Bool, _ values: [String], total: Int? = nil) {
            s.parts.append(part)
            s.partsFull.append(full)
            s.lines.append(Line(title: title, values: Array(values.prefix(3)), total: total ?? values.count))
        }
        let noInfo = String(localized: "无记录", comment: "筛选面板：每个分区末尾的选项")

        // 类型也算一个条件，排在最前（v0.8.1 FB3、FB9）
        if type != .all {
            let name = String(localized: type.title)
            add(String(localized: "类型", comment: "筛选面板：类型分区的标题"), name, full: true, [name])
        }
        // 星级、标签、保护（0.6 的写法，FL-75 的全名）
        switch f.rating.mode {
        case .stars(let n):
            let full: String
            switch f.rating.effectiveComparison {
            case .atLeast where n >= 5: full = String(localized: "5 星", comment: "筛选面板：选了 5 星时只有一种意思")
            case .atLeast: full = String(localized: "\(n) 星及以上")
            case .exactly: full = String(localized: "仅 \(n) 星")
            }
            add(String(localized: "星级"), f.summaryParts[0], full: true, [full])
        case .unrated: add(String(localized: "星级"), String(localized: "未评星"), full: true, [String(localized: "未评星")])
        case .any: break
        }
        if f.tags.isActive {
            // 「没有颜色标签」排在最前，算一个（v0.8 SP-11）
            let names = (f.tags.noColorTag ? [TagCriterion.noColorTagTitle] : [])
                + f.tags.selected.map { f.tags.names[$0] ?? TagFacet.fallbackName($0) }
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let part = names.count == 1 ? names[0] : String(localized: "\(names.count) 个标签", comment: "筛选按钮摘要：选了几个标签（TX-F02）")
            add(String(localized: "标签"), part, full: names.count == 1, names)
        }
        if f.protection.isActive {
            let p = String(localized: "已保护", comment: "筛选胶囊、按钮摘要（TX-L03）")
            add(String(localized: "filter.line.protection", defaultValue: "保护", comment: "条件列表：保护那一行的名字（不用「保护」做键：0.6 去掉的那个键不能再出现，SM-07）"), p, full: true, [p])
        }
        // 格式：0.6 的胶囊加 C 的两个胶囊，算同一种条件
        let formats = FormatGroup.allCases.filter(f.format.selected.contains).map(\.title)
        let pair = pairPart(f)
        let formatCount = f.format.selected.count + f.format.pairKinds.count
        if formatCount > 0 {
            let values = formats + (pair.map { [$0] } ?? [])
            let part = formatCount == 1 ? (values.first ?? "")
                : String(localized: "\(formatCount) 种格式", comment: "筛选按钮摘要：选了几种格式")
            add(String(localized: "格式"), part, full: formatCount == 1, values, total: formatCount)
        }

        // 拍摄信息五个分区（FL-66 至 FL-68）
        let c = f.captureDay
        if c.isActive {
            var values: [String] = []
            var lastMonth: DateComponents?
            for day in c.days.sorted() {
                let m = DayText.calendar.dateComponents([.year, .month], from: DayText.date(day))
                // 同一个月的第二天起只写日（中文，FL-76；英文的格式串写全）
                values.append(m == lastMonth ? DayText.dayOnly(day) : DayText.short(day))
                lastMonth = m
            }
            if c.none { values.append(noInfo) }
            add(CapturePartition.day.title, CapturePanel.value(.day, f, table: table, forButton: true) ?? "", full: c.count == 1, values)
        }
        for p in [CapturePartition.camera, .lens] {
            let c = p == .camera ? f.camera : f.lens
            guard c.isActive else { continue }
            let ids = p == .camera ? table.cameraIDs : table.lensIDs
            let counts = (p == .camera ? table.available[.all]?.cameras : table.available[.all]?.lenses) ?? [:]
            let names = p == .camera ? table.cameraNames : table.lensNames
            // 按面板里的顺序：文件多的在前，表里没有的（删光了）在后
            let order = CapturePanel.order(counts, names: names)
            let known = order.filter { id in c.names.contains { ids[$0] == id } }.map { names[Int($0)] }
            let gone = c.names.filter { ids[$0] == nil || !order.contains(ids[$0]!) }.sorted().map { c.display[$0] ?? $0 }
            var values = known + gone
            if c.none { values.append(noInfo) }
            var part = CapturePanel.value(p, f, table: table, forButton: true) ?? ""
            var full = c.count == 1
            if p == .lens, c.count == 1, !c.names.isEmpty {
                let short = middleEllipsis(part)
                if short != part { full = false; part = short }
            }
            add(p.title, part, full: full, values)
        }
        if f.focal.isActive {
            var values = FocalBand.allCases.filter(f.focal.bands.contains).map(\.chipTitle)
            if f.focal.none { values.append(noInfo) }
            add(CapturePartition.focal.title, CapturePanel.value(.focal, f, table: table, forButton: true) ?? "",
                full: f.focal.count == 1, values)
        }
        if f.orientation.isActive {
            let values = Orientation.allCases.filter(f.orientation.selected.contains).map(\.title)
            add(CapturePartition.orientation.title, CapturePanel.value(.orientation, f, table: table, forButton: true) ?? "",
                full: values.count == 1, values)
        }
        return s
    }
}
