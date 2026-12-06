import Foundation

/// 格式分区里的一项（spec R5b-01、R5b-02）：所有 RAW 合成一项，heic/heif、jpg/jpeg、tif/tiff 合并
enum FormatGroup: String, CaseIterable, Sendable, Identifiable {
    case raw, heic, jpeg, png, webp, gif, tiff, bmp, svg
    case mp4, mov, m4v

    var id: String { rawValue }

    /// 胶囊上的名字（格式名不翻译）
    var title: String {
        switch self {
        case .raw: "RAW"
        case .heic: "HEIC"
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .webp: "WebP"
        case .gif: "GIF"
        case .tiff: "TIFF"
        case .bmp: "BMP"
        case .svg: "SVG"
        case .mp4: "MP4"
        case .mov: "MOV"
        case .m4v: "M4V"
        }
    }

    var kind: MediaKind {
        switch self {
        case .mp4, .mov, .m4v: .video
        default: .image
        }
    }

    static func of(_ item: MediaItem) -> FormatGroup? {
        if item.format == .raw { return .raw }
        switch item.url.pathExtension.lowercased() {
        case "heic", "heif", "hif": return .heic
        case "jpg", "jpeg": return .jpeg
        case "png": return .png
        case "webp": return .webp
        case "gif": return .gif
        case "tif", "tiff": return .tiff
        case "bmp": return .bmp
        case "svg": return .svg
        case "mp4": return .mp4
        case "mov": return .mov
        case "m4v": return .m4v
        default: return nil
        }
    }
}

/// 筛选时要看的一项的事实：文件本身 + 按项显示的星级、访达标签、锁定（v0.7 起只由 FactsTable.makeFacts 造）
struct ItemFacts {
    let item: MediaItem
    /// 星级；还没读出来时 nil（按未评星算）
    let rating: Int?
    /// 访达标签；还没读出来时 nil（按没有标签算）
    var tags: [FinderTag]? = nil
    /// 受保护（文件已锁定）
    var protected = false
    /// 拍摄信息；nil = 还没读出来（阶段 2 的五个拍摄信息条件用）
    var capture: CaptureRecord? = nil
}

/// 一种筛选条件（技术方案 4.3）：以后加色标、日期，就再写一个实现这个协议的类型
protocol FilterCriterion: Equatable, Sendable {
    var isActive: Bool { get }
    func matches(_ facts: ItemFacts) -> Bool
}

/// 星级分区（spec R5a）：不限 / N 星 / 未评星，单选；N 星再分「不低于」「等于」
struct RatingCriterion: FilterCriterion {
    enum Mode: Equatable, Sendable {
        case any
        case stars(Int)
        case unrated
    }

    /// 选了 N 星时怎么比（以后可以加「不高于」）
    enum Comparison: String, CaseIterable, Equatable, Sendable {
        case atLeast
        case exactly

        func test(_ rating: Int, _ n: Int) -> Bool {
            switch self {
            case .atLeast: rating >= n
            case .exactly: rating == n
            }
        }
    }

    var mode: Mode = .any
    var comparison: Comparison = .atLeast

    /// 5 星时「及以上」和「仅」是一回事，一律按及以上
    var effectiveComparison: Comparison {
        if case .stars(let n) = mode, n >= 5 { return .atLeast }
        return comparison
    }

    var isActive: Bool { mode != .any }

    func matches(_ facts: ItemFacts) -> Bool {
        // 视频没有星级：任何星级条件（包括“未评星”）都不包含视频
        if mode != .any, facts.item.kind == .video { return false }
        let r = facts.rating ?? 0
        switch mode {
        case .any: return true
        case .stars(let n): return effectiveComparison.test(r, n)
        case .unrated: return r == 0
        }
    }
}

/// 格式分区（spec R5b）：多选，同一分区里是“或”
struct FormatCriterion: FilterCriterion {
    var selected: Set<FormatGroup> = []

    var isActive: Bool { !selected.isEmpty }

    func matches(_ facts: ItemFacts) -> Bool {
        selected.isEmpty || FormatGroup.of(facts.item).map(selected.contains) == true
    }
}

/// 标签分区（v0.6 TG4）：多选，同一分区里是「带其中任何一个」；颜色标签按颜色号认，无色标签按名字认。
/// 不排除视频（视频也能有标签，TG4-10）
struct TagCriterion: FilterCriterion {
    var selected: Set<TagKey> = []
    /// 选中项的显示名（按钮摘要用，选中时记下来），不参与比较
    var names: [TagKey: String] = [:]

    var isActive: Bool { !selected.isEmpty }

    func matches(_ facts: ItemFacts) -> Bool {
        guard isActive else { return true }
        return (facts.tags ?? []).contains { selected.contains($0.key) }
    }

    static func == (a: TagCriterion, b: TagCriterion) -> Bool { a.selected == b.selected }
}

/// 保护分区（v0.6 LK2）：不限 / 只看已保护
struct ProtectionCriterion: FilterCriterion {
    var onlyProtected = false

    var isActive: Bool { onlyProtected }

    func matches(_ facts: ItemFacts) -> Bool { !onlyProtected || facts.protected }
}

/// 当前窗口的全部筛选条件；不同分区之间是“且”（spec R5-10、TG4-08）
struct BrowseFilter: Equatable, Sendable {
    var rating = RatingCriterion()
    var tags = TagCriterion()
    var protection = ProtectionCriterion()
    var format = FormatCriterion()

    var isActive: Bool { rating.isActive || tags.isActive || protection.isActive || format.isActive }
    /// 生效的筛选种类数（按钮“筛选 · 2”的数字，不是格式个数）
    var activeKinds: Int {
        (rating.isActive ? 1 : 0) + (tags.isActive ? 1 : 0) + (protection.isActive ? 1 : 0) + (format.isActive ? 1 : 0)
    }

    func matches(_ facts: ItemFacts) -> Bool {
        rating.matches(facts) && tags.matches(facts) && protection.matches(facts) && format.matches(facts)
    }

    /// 摘要的各部分：“≥4 星”“未评星”“RAW”“2 种格式”（spec R5-03）
    var summaryParts: [String] {
        var parts: [String] = []
        switch rating.mode {
        case .stars(let n):
            switch rating.effectiveComparison {
            case .atLeast where n >= 5: parts.append(String(localized: "5 星", comment: "筛选面板：选了 5 星时只有一种意思"))
            case .atLeast: parts.append(String(localized: "≥\(n) 星", comment: "筛选按钮摘要：星级不低于 N"))
            case .exactly: parts.append(String(localized: "仅 \(n) 星", comment: "筛选按钮摘要：星级正好是 N"))
            }
        case .unrated: parts.append(String(localized: "未评星"))
        case .any: break
        }
        // 标签：一个写显示名，两个及以上写「N 个标签」（spec TG4-11）
        if tags.selected.count == 1, let only = tags.selected.first {
            parts.append(tags.names[only] ?? TagFacet.fallbackName(only))
        } else if tags.selected.count > 1 {
            parts.append(String(localized: "\(tags.selected.count) 个标签", comment: "筛选按钮摘要：选了几个标签（TX-F02）"))
        }
        // 保护（LK2-03）
        if protection.isActive { parts.append(String(localized: "已保护", comment: "筛选胶囊、按钮摘要（TX-L03）")) }
        if format.selected.count == 1, let only = format.selected.first {
            parts.append(only.title)
        } else if format.selected.count > 1 {
            parts.append(String(localized: "\(format.selected.count) 种格式", comment: "筛选按钮摘要：选了几种格式"))
        }
        return parts
    }
}

/// 筛选面板里的一个标签胶囊（spec TG4-04）
struct TagFacet: Equatable, Sendable, Identifiable {
    let key: TagKey
    /// 显示名：颜色标签用系统语言下的默认名（七个胶囊），自定义标签就是名字
    let name: String
    let color: TagColor?

    var id: TagKey { key }

    static func fallbackName(_ key: TagKey) -> String {
        switch key {
        case .color(let c): TagNaming.current.name(c)
        case .name(let n): n
        }
    }
}

/// 面板和类型切换上的数量（spec R6）：每个分区的数量 = 类型 + 其他分区条件下的数量
struct FilterFacets: Equatable {
    /// 文件夹里实际有的格式（按固定顺序）
    var presentFormats: [FormatGroup] = []
    /// 每种格式在“类型 + 星级条件”下的数量
    var formatCounts: [FormatGroup: Int] = [:]
    /// 在“类型 + 格式条件”下的未评星数量
    var unratedCount = 0
    /// 在“类型 + 格式条件”下正好 N 星的图片数（下标 1…5；视频不算）
    var exactCounts = [Int](repeating: 0, count: 6)
    /// 文件夹里出现过的标签（不看类型和筛选）：颜色标签按红橙黄绿蓝紫灰在前，其余按名字（spec TG4-02、TG4-04）
    var presentTags: [TagFacet] = []
    /// 每个标签在「类型 + 其他分区条件」下的文件数（spec TG4-05）
    var tagCounts: [TagKey: Int] = [:]
    /// 文件夹里有受保护的文件（不看类型和筛选，LK2-01）
    var hasProtected = false
    /// 受保护、并且满足其他条件的文件数（LK2-02）
    var protectedCount = 0
    /// 结果数（类型 + 全部条件）
    var resultCount = 0
    /// 文件夹里全部文件数
    var total = 0

    /// 各类型在当前筛选条件下的结果数（类型切换上的数字，spec R6-03）：和面板的数量同一趟算出
    var typeCounts: [MediaFilter: Int] = [.all: 0, .images: 0, .videos: 0]

    /// 面板的数量和类型切换上的三个数字一趟算完（技术方案第三部分 3.2.4）：
    /// 每项先算出它在哪几个分区不符合（位掩码）；一个都没有 → 进结果，并给每个分区里它的值加 1；
    /// 正好一个分区不符合 → 只给那个分区里它的值加 1（「其他分区条件下的数量」）；两个及以上 → 跳过
    static func compute(table: FactsTable, type: MediaFilter, filter: BrowseFilter) -> FilterFacets {
        var facets = FilterFacets(total: table.facts.count)
        facets.presentFormats = table.presentFormats
        facets.presentTags = table.presentTags
        facets.hasProtected = table.hasProtected
        let ratingBit = FilterPartition.rating.bit, tagsBit = FilterPartition.tags.bit
        let protectionBit = FilterPartition.protection.bit, formatBit = FilterPartition.format.bit
        let unrated = RatingCriterion(mode: .unrated)
        var all = 0, images = 0, videos = 0
        for (row, facts) in table.facts.enumerated() {
            let keys = table.tagKeys[row]
            let mask = filter.failMask(facts, tagKeys: keys)
            let isVideo = facts.item.kind == .video
            if mask == 0 {
                all += 1
                if isVideo { videos += 1 } else { images += 1 }
            }
            guard mask & (mask &- 1) == 0, type.includes(facts.item) else { continue }   // 两个及以上不符合：跳过
            if mask == 0 { facets.resultCount += 1 }
            if facts.protected, mask & ~protectionBit == 0 { facets.protectedCount += 1 }
            if !keys.isEmpty, mask & ~tagsBit == 0 {
                for key in keys { facets.tagCounts[key, default: 0] += 1 }
            }
            if mask & ~ratingBit == 0 {
                if unrated.matches(facts) { facets.unratedCount += 1 }   // 只算图片（视频没有星级）
                if !isVideo, let r = facts.rating, (1...5).contains(r) { facets.exactCounts[r] += 1 }
            }
            if let group = table.formats[row], mask & ~formatBit == 0 { facets.formatCounts[group, default: 0] += 1 }
        }
        facets.typeCounts = [.all: all, .images: images, .videos: videos]
        return facets
    }

    /// 不经模型、直接给几张表（测试用）：先建表，再一趟算
    static func compute(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]] = [:], protected: Set<URL> = [],
                        type: MediaFilter, filter: BrowseFilter) -> FilterFacets {
        compute(table: FactsTable.make(items: items, ratings: ratings, tags: tags, protected: protected), type: type, filter: filter)
    }

    /// N 星及以上的数量（星上悬停的提示用）
    func atLeastCount(_ n: Int) -> Int { exactCounts[max(1, min(5, n))...].reduce(0, +) }

    /// 类型切换上的数字（测试用的直接入口）：和面板同一趟算出来的 typeCounts
    static func typeCounts(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]] = [:], protected: Set<URL> = [],
                           filter: BrowseFilter) -> [MediaFilter: Int] {
        compute(items: items, ratings: ratings, tags: tags, protected: protected, type: .all, filter: filter).typeCounts
    }
}

/// 一趟算数量时的分区：每个分区占位掩码的一位（技术方案第三部分 3.2.4）。阶段 2 加拍摄信息的五个
enum FilterPartition: Int, CaseIterable, Sendable {
    case rating, tags, protection, format

    var bit: UInt32 { 1 << UInt32(rawValue) }
}

extension BrowseFilter {
    /// 这一项在哪几个分区不符合（位见 FilterPartition）；0 = 全部符合，和 matches 是同一个判断。
    /// tagKeys：表里预先算好的这一项的标签键（去重），免得每次比都重新认一遍标签
    func failMask(_ facts: ItemFacts, tagKeys: [TagKey]) -> UInt32 {
        var mask: UInt32 = 0
        if rating.isActive, !rating.matches(facts) { mask |= FilterPartition.rating.bit }
        if tags.isActive, !tagKeys.contains(where: tags.selected.contains) { mask |= FilterPartition.tags.bit }
        if protection.isActive, !protection.matches(facts) { mask |= FilterPartition.protection.bit }
        if format.isActive, !format.matches(facts) { mask |= FilterPartition.format.bit }
        return mask
    }
}

/// 筛选用的事实表（技术方案第三部分 3.2.2）：和 allItems 一一对应，结果、数量、类型切换上的数字都从它算。
/// 模型上按 factsRevision 缓存，只在 `BrowserModel.makeFactsTable()` 里建（测试可以直接 make）
struct FactsTable {
    /// 每一项的事实，顺序和建表时的 items 相同
    let facts: [ItemFacts]
    /// 每一项的标签键（去重，保持第一次出现的顺序）
    let tagKeys: [[TagKey]]
    /// 每一项的格式分组
    let formats: [FormatGroup?]
    /// 地址 → 行号
    let rows: [URL: Int]
    /// 文件夹里实际有的格式（按固定顺序，不看类型和筛选）
    let presentFormats: [FormatGroup]
    /// 文件夹里出现过的标签（不看类型和筛选）：颜色标签按红橙黄绿蓝紫灰在前，其余按名字（spec TG4-02、TG4-04）
    let presentTags: [TagFacet]
    /// 文件夹里有受保护的文件（LK2-01）
    let hasProtected: Bool

    static let empty = make(items: [], ratings: [:], tags: [:], protected: [])

    /// 星级、标签、锁定都按项给（模型传 display*）；拍摄信息按显示文件的地址查
    static func make(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]], protected: Set<URL>,
                     capture: [URL: CaptureRecord] = [:]) -> FactsTable {
        var facts: [ItemFacts] = [], tagKeys: [[TagKey]] = [], formats: [FormatGroup?] = []
        facts.reserveCapacity(items.count)
        tagKeys.reserveCapacity(items.count)
        formats.reserveCapacity(items.count)
        var rows: [URL: Int] = [:]
        rows.reserveCapacity(items.count)
        var present = Set<FormatGroup>()
        // 每个标签第一次出现时的颜色（自定义标签带它自己的色点）
        var tagColors: [TagKey: TagColor?] = [:]
        var hasProtected = false
        for item in items {
            let f = makeFacts(item, rating: ratings[item.url], tags: tags[item.url], protected: protected.contains(item.url),
                              capture: capture[item.url])
            var keys: [TagKey] = []
            for tag in f.tags ?? [] {
                let key = tag.key
                if tagColors[key] == nil { tagColors[key] = .some(tag.color) }
                if !keys.contains(key) { keys.append(key) }
            }
            let group = FormatGroup.of(item)
            if let group { present.insert(group) }
            if f.protected { hasProtected = true }
            if rows[item.url] == nil { rows[item.url] = facts.count }
            facts.append(f)
            tagKeys.append(keys)
            formats.append(group)
        }
        // 颜色标签（七个）按红橙黄绿蓝紫灰在前，自定义标签（带色的、无色的）按名字在后
        let colorTags = tagColors.keys.compactMap { key -> TagColor? in if case .color(let c) = key { c } else { nil } }.sorted()
        let customTags = tagColors.compactMap { key, color -> TagFacet? in
            guard case .name(let n) = key else { return nil }
            return TagFacet(key: key, name: n, color: color ?? nil)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return FactsTable(facts: facts, tagKeys: tagKeys, formats: formats, rows: rows,
                          presentFormats: FormatGroup.allCases.filter(present.contains),
                          presentTags: colorTags.map { TagFacet(key: .color($0), name: TagNaming.current.name($0), color: $0) } + customTags,
                          hasProtected: hasProtected)
    }

    /// 一项的事实：只有这里造 ItemFacts（表里的每一行、不在表里的单个文件都走它）
    static func makeFacts(_ item: MediaItem, rating: Int?, tags: [FinderTag]?, protected: Bool,
                          capture: CaptureRecord? = nil) -> ItemFacts {
        ItemFacts(item: item, rating: rating, tags: tags, protected: protected, capture: capture)
    }

    /// 表里这一项（同一个文件的同一个版本）的行号
    func row(of item: MediaItem) -> Int? {
        rows[item.url].flatMap { facts[$0].item == item ? $0 : nil }
    }
}

extension FilterSelection {
    /// 改了筛选条件后当前文件不在新结果里：显示排在它后面的第一个；后面没有就显示前面最近的一个（spec F-03、PD-12）
    static func indexAfterFilterChange(keeping current: MediaItem?, in all: [MediaItem], newList: [MediaItem]) -> Int? {
        guard !newList.isEmpty else { return nil }
        guard let current else { return 0 }
        if let same = newList.firstIndex(of: current) { return same }
        guard let anchor = all.firstIndex(of: current) else { return 0 }
        var position: [URL: Int] = [:]
        for (i, item) in all.enumerated() { position[item.url] = i }
        if let after = newList.firstIndex(where: { (position[$0.url] ?? -1) > anchor }) { return after }
        return newList.lastIndex { (position[$0.url] ?? Int.max) < anchor } ?? 0
    }
}
