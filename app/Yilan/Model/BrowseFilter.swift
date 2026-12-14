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
    /// 拍摄信息；nil = 还没读出来（五个拍摄信息分区都按「无记录」算，FL-19）
    var capture: CaptureRecord? = nil
    /// 合成的种类（「实况」「RAW + JPEG」胶囊用，C 给值；没合成是 nil）
    var pair: GroupKind? = nil
    /// RAW + JPEG 的另一个文件的格式（v0.7 PR-91：选 RAW、选 JPEG 都能筛出这一项，两个胶囊各算一次）；
    /// 和显示文件同一种格式、实况照片的小视频（PR-92）都是 nil
    var otherFormat: FormatGroup? = nil
    /// 从 capture 换算好的小整数：匹配时不比字符串（相机、镜头的编号由 FactsTable 填）
    var shot = ShotFacts()
}

// MARK: - 拍摄信息的五个分区（v0.7 FL1–FL7，技术方案第三部分 3.2.2、3.2.3）

/// 焦段（FL-53、FL-54）
enum FocalBand: Int, CaseIterable, Sendable, Hashable, Comparable {
    case ultraWide, wide, normal, tele, superTele

    static func < (a: FocalBand, b: FocalBand) -> Bool { a.rawValue < b.rawValue }

    /// 先四舍五入到整数毫米再归段；含下限不含上限（FL-54、FL-55）。没有值、不大于 0 的是 nil（FL-12）
    static func of(_ mm: Double?) -> FocalBand? {
        guard let mm, mm.isFinite, mm > 0 else { return nil }
        switch mm.rounded() {
        case ..<24: return .ultraWide
        case ..<35: return .wide
        case ..<70: return .normal
        case ..<200: return .tele
        default: return .superTele
        }
    }

    /// 面板胶囊、条件列表里的全名（「长焦 200+」）
    var chipTitle: String {
        switch self {
        case .ultraWide: String(localized: "超广角 <24", comment: "筛选面板焦距胶囊：等效焦距小于 24 mm")
        case .wide: String(localized: "广角 24–35", comment: "筛选面板焦距胶囊：24 到 35 mm")
        case .normal: String(localized: "标准 35–70", comment: "筛选面板焦距胶囊：35 到 70 mm")
        case .tele: String(localized: "中长焦 70–200", comment: "筛选面板焦距胶囊：70 到 200 mm")
        case .superTele: String(localized: "长焦 200+", comment: "筛选面板焦距胶囊：200 mm 及以上")
        }
    }

    /// 短名（收起的行、按钮摘要，不带数字）
    var shortTitle: String {
        switch self {
        case .ultraWide: String(localized: "超广角", comment: "焦段短名（收起的行、按钮摘要）")
        case .wide: String(localized: "广角", comment: "焦段短名（收起的行、按钮摘要）")
        case .normal: String(localized: "标准", comment: "焦段短名（收起的行、按钮摘要）")
        case .tele: String(localized: "中长焦", comment: "焦段短名（收起的行、按钮摘要）")
        case .superTele: String(localized: "长焦", comment: "焦段短名（收起的行、按钮摘要）")
        }
    }
}

/// 方向（FL-63、FL-64）：按转正后的宽高算，图片和视频都算；没有「无记录」
enum Orientation: Int, CaseIterable, Sendable, Hashable, Comparable {
    case landscape, portrait, square

    static func < (a: Orientation, b: Orientation) -> Bool { a.rawValue < b.rawValue }

    /// 长边 ÷ 短边不超过 1.05 算方（1000 × 1040 方，1000 × 1060 竖）；宽高读不出的不属于任何方向（FL-45）
    static func of(width: Int?, height: Int?) -> Orientation? {
        guard let w = width, let h = height, w > 0, h > 0 else { return nil }
        if Double(max(w, h)) <= Double(min(w, h)) * 1.05 { return .square }
        return w > h ? .landscape : .portrait
    }

    var title: String {
        switch self {
        case .landscape: String(localized: "横", comment: "筛选面板方向胶囊、按钮摘要：横的")
        case .portrait: String(localized: "竖", comment: "筛选面板方向胶囊、按钮摘要：竖的")
        case .square: String(localized: "方", comment: "筛选面板方向胶囊、按钮摘要：方的")
        }
    }
}

/// 一项的拍摄信息换算成小整数（FactsTable 建表时算好）：nil = 无记录
struct ShotFacts: Equatable, Sendable {
    /// 拍摄日期：wallClock ÷ 86400 取整（当地日期，FL-57）
    var day: Int32?
    /// 相机、镜头在表里的编号
    var camera: Int16?
    var lens: Int16?
    var band: FocalBand?
    var orientation: Orientation?

    /// 不看相机、镜头编号的部分（编号要整张表一起定）
    init(_ record: CaptureRecord?) {
        guard let record else { return }
        day = record.wallClock.map { Int32(clamping: Int(($0 / 86_400).rounded(.down))) }
        band = FocalBand.of(record.focalLength)
        orientation = Orientation.of(width: record.displayWidth, height: record.displayHeight)
    }

    init() {}
}

/// 相机、镜头名字的归一（FL-10）：去首尾空白后转小写；只差大小写或首尾空格的算同一个
enum CaptureName {
    static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

/// 拍摄日期分区：多选；none =「无记录」
struct DayCriterion: FilterCriterion {
    var days: Set<Int32> = []
    var none = false

    var isActive: Bool { !days.isEmpty || none }
    /// 选了几个值（「无记录」也算一个，FL-68）
    var count: Int { days.count + (none ? 1 : 0) }

    func matches(_ facts: ItemFacts) -> Bool {
        guard isActive else { return true }
        guard let day = facts.shot.day else { return none }
        return days.contains(day)
    }
}

/// 相机、镜头分区：存归一后的名字（表会重建，编号会变），比的时候换成编号（BrowseFilter.compiled）
struct NameCriterion: Equatable, Sendable {
    var names: Set<String> = []
    var none = false
    /// 选中时记下的显示名（归一名 → 显示名），不参与比较（同 TagCriterion.names）
    var display: [String: String] = [:]

    var isActive: Bool { !names.isEmpty || none }
    var count: Int { names.count + (none ? 1 : 0) }

    /// 不经编号、直接比名字（不在表里的单个文件用）。相机、镜头由调用方给出这一项的名字
    func matches(name: String?) -> Bool {
        guard isActive else { return true }
        guard let name else { return none }
        return names.contains(CaptureName.key(name))
    }

    /// 编好号的一份（ids：选中的名字在表里的编号；表里没有的名字没有编号，永远不中，数量 0，FL-127）
    func matches(id: Int16?, ids: Set<Int16>) -> Bool {
        guard isActive else { return true }
        guard let id else { return none }
        return ids.contains(id)
    }

    static func == (a: NameCriterion, b: NameCriterion) -> Bool { a.names == b.names && a.none == b.none }
}

/// 焦距分区：多选焦段；none =「无记录」
struct FocalCriterion: FilterCriterion {
    var bands: Set<FocalBand> = []
    var none = false

    var isActive: Bool { !bands.isEmpty || none }
    var count: Int { bands.count + (none ? 1 : 0) }

    func matches(_ facts: ItemFacts) -> Bool {
        guard isActive else { return true }
        guard let band = facts.shot.band else { return none }
        return bands.contains(band)
    }
}

/// 方向分区：多选；没有「无记录」，宽高读不出的不在结果里（FL-45）
struct OrientationCriterion: FilterCriterion {
    var selected: Set<Orientation> = []

    var isActive: Bool { !selected.isEmpty }

    func matches(_ facts: ItemFacts) -> Bool {
        guard isActive else { return true }
        return facts.shot.orientation.map(selected.contains) == true
    }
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
        // v0.7 起视频也按星级算（VR-18）：没打星的视频算「未评星」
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
    /// 第三行的「实况」「RAW + JPEG」胶囊（C 的 PR14；口径由 C 在这里定，技术方案第三部分 3.2.8）
    var pairKinds: Set<GroupKind> = []

    var isActive: Bool { !selected.isEmpty || !pairKinds.isEmpty }

    /// 同一分区里是「任何一个」：格式中了，或合成的种类中了
    func matches(_ facts: ItemFacts) -> Bool {
        guard isActive else { return true }
        if FormatGroup.of(facts.item).map(selected.contains) == true { return true }
        if facts.otherFormat.map(selected.contains) == true { return true }
        return facts.pair.map(pairKinds.contains) == true
    }
}

/// 标签分区（v0.6 TG4）：多选，同一分区里是「带其中任何一个」；颜色标签按颜色号认，无色标签按名字认。
/// 不排除视频（视频也能有标签，TG4-10）。
/// v0.8 SP7：多一个「没有颜色标签」，和所选标签之间也是「或」（SP-08）
struct TagCriterion: FilterCriterion {
    var selected: Set<TagKey> = []
    /// 选中项的显示名（按钮摘要用，选中时记下来），不参与比较
    var names: [TagKey: String] = [:]
    /// 「没有颜色标签」选中了（SP-01）
    var noColorTag = false

    var isActive: Bool { !selected.isEmpty || noColorTag }

    /// 选了几个（分区标题右边的「已选 N 个」、摘要的「N 个标签」，「没有颜色标签」算 1 个，SP-10、SP-11）
    var selectedCount: Int { selected.count + (noColorTag ? 1 : 0) }

    func matches(_ facts: ItemFacts) -> Bool {
        guard isActive else { return true }
        if noColorTag, !Self.hasColorTag(facts) { return true }
        return (facts.tags ?? []).contains { selected.contains($0.key) }
    }

    /// 这一项带不带颜色标签（SP-03）：七种颜色的任何一个都算，不管名字（带颜色的自定义标签也算），无色的不算。
    /// facts.tags 是按项合并好的（合成的一项是两个文件的合集，SP-04）；还没读出来是 nil，按「没有」算（SP-16）
    static func hasColorTag(_ facts: ItemFacts) -> Bool {
        (facts.tags ?? []).contains { $0.color != nil }
    }

    // 「没有颜色标签」也算进比较：清除 / 恢复、缓存比较不漏（SP-13）
    static func == (a: TagCriterion, b: TagCriterion) -> Bool { a.selected == b.selected && a.noColorTag == b.noColorTag }

    /// 「没有颜色标签」（SP-T01）：筛选面板的胶囊、按钮摘要、条件列表、空结果卡片都用这一句
    static var noColorTagTitle: String {
        String(localized: "没有颜色标签", comment: "筛选面板标签分区的胶囊、按钮摘要、条件列表（v0.8 SP-T01）")
    }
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
    // 拍摄信息的五个分区（v0.7 FL1–FL5）
    var captureDay = DayCriterion()
    var camera = NameCriterion()
    var lens = NameCriterion()
    var focal = FocalCriterion()
    var orientation = OrientationCriterion()

    var isActive: Bool {
        rating.isActive || tags.isActive || protection.isActive || format.isActive || hasCaptureCriteria
    }

    /// 拍摄信息的五个分区里有生效的（拍摄信息读回来时要不要重算结果，技术方案第三部分 3.2.5）
    var hasCaptureCriteria: Bool {
        captureDay.isActive || camera.isActive || lens.isActive || focal.isActive || orientation.isActive
    }

    /// 拍摄信息里生效的分区数（小标题右边的「N 项生效」，FL-29）
    var activeCaptureKinds: Int {
        [captureDay.isActive, camera.isActive, lens.isActive, focal.isActive, orientation.isActive].filter { $0 }.count
    }

    /// 生效的筛选种类数（按钮“筛选 · 2”的数字，不是格式个数；FL-69 含拍摄信息的五种）
    var activeKinds: Int {
        (rating.isActive ? 1 : 0) + (tags.isActive ? 1 : 0) + (protection.isActive ? 1 : 0) + (format.isActive ? 1 : 0)
            + activeCaptureKinds
    }

    /// 不经事实表判断一项（单个文件用）：相机、镜头按名字比
    func matches(_ facts: ItemFacts) -> Bool {
        rating.matches(facts) && tags.matches(facts) && protection.matches(facts) && format.matches(facts)
            && captureDay.matches(facts) && camera.matches(name: facts.capture?.camera)
            && lens.matches(name: facts.capture?.lens) && focal.matches(facts) && orientation.matches(facts)
    }

    /// 摘要的各部分：“≥4 星”“未评星”“RAW”“2 种格式”（spec R5-03）。只管 0.6 的四种；
    /// 含拍摄信息的完整摘要见 FilterSummary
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
        // 标签：一个写显示名，两个及以上写「N 个标签」（spec TG4-11）；「没有颜色标签」算一个（v0.8 SP-11）
        if tags.selectedCount == 1, tags.noColorTag {
            parts.append(TagCriterion.noColorTagTitle)
        } else if tags.selectedCount == 1, let only = tags.selected.first {
            parts.append(tags.names[only] ?? TagFacet.fallbackName(only))
        } else if tags.selectedCount > 1 {
            parts.append(String(localized: "\(tags.selectedCount) 个标签", comment: "筛选按钮摘要：选了几个标签（TX-F02）"))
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

    /// 去掉「在当前类型下一个文件都没有、但别的类型下有」的值（暂时不起作用，FL-121 至 FL-127、FL-129）。纯函数。
    /// 每个值各看各的：当前类型下有 → 留；当前类型下没有、全部里有 → 去掉；哪个类型下都没有（删光了）→ 留，照常生效。
    /// 「无记录」同理；星级、标签、保护不做（和 0.6 一样）。类型是「全部」时什么都不去掉
    func effective(for type: MediaFilter, in table: FactsTable) -> BrowseFilter {
        guard type != .all, isActive else { return self }
        let here = table.available[type] ?? PartitionValues(), all = table.available[.all] ?? PartitionValues()
        func keep<T>(_ values: Set<T>, _ inHere: (T) -> Bool, _ inAll: (T) -> Bool) -> Set<T> {
            values.filter { inHere($0) || !inAll($0) }
        }
        func keepFlag(_ on: Bool, _ inHere: Bool, _ inAll: Bool) -> Bool { on && (inHere || !inAll) }
        var f = self
        f.format.selected = keep(format.selected, here.formats.contains, all.formats.contains)
        f.format.pairKinds = keep(format.pairKinds, here.pairKinds.contains, all.pairKinds.contains)
        f.captureDay.days = keep(captureDay.days, here.days.contains, all.days.contains)
        f.captureDay.none = keepFlag(captureDay.none, here.noDay, all.noDay)
        f.camera.names = keep(camera.names, { table.cameraIDs[$0].map { here.cameras[$0] != nil } ?? false },
                              { table.cameraIDs[$0].map { all.cameras[$0] != nil } ?? false })
        f.camera.none = keepFlag(camera.none, here.noCamera, all.noCamera)
        f.lens.names = keep(lens.names, { table.lensIDs[$0].map { here.lenses[$0] != nil } ?? false },
                            { table.lensIDs[$0].map { all.lenses[$0] != nil } ?? false })
        f.lens.none = keepFlag(lens.none, here.noLens, all.noLens)
        f.focal.bands = keep(focal.bands, here.bands.contains, all.bands.contains)
        f.focal.none = keepFlag(focal.none, here.noBand, all.noBand)
        f.orientation.selected = keep(orientation.selected, here.orientations.contains, all.orientations.contains)
        return f
    }

    /// 编好号的一份：相机、镜头的名字换成表里的编号，一趟匹配里只做整数集合查找（技术方案第三部分 3.2.3）
    func compiled(in table: FactsTable) -> CompiledFilter {
        CompiledFilter(filter: self,
                       cameraIDs: Set(camera.names.compactMap { table.cameraIDs[$0] }),
                       lensIDs: Set(lens.names.compactMap { table.lensIDs[$0] }))
    }
}

/// 编好号的筛选条件（只在同一张表上用）
struct CompiledFilter {
    let filter: BrowseFilter
    let cameraIDs: Set<Int16>
    let lensIDs: Set<Int16>

    /// 这一项在哪几个分区不符合（位见 FilterPartition）；0 = 全部符合
    func failMask(_ facts: ItemFacts, tagKeys: [TagKey]) -> UInt32 {
        var mask = filter.baseFailMask(facts, tagKeys: tagKeys)
        guard filter.hasCaptureCriteria else { return mask }
        if !filter.captureDay.matches(facts) { mask |= FilterPartition.day.bit }
        if !filter.camera.matches(id: facts.shot.camera, ids: cameraIDs) { mask |= FilterPartition.camera.bit }
        if !filter.lens.matches(id: facts.shot.lens, ids: lensIDs) { mask |= FilterPartition.lens.bit }
        if !filter.focal.matches(facts) { mask |= FilterPartition.focal.bit }
        if !filter.orientation.matches(facts) { mask |= FilterPartition.orientation.bit }
        return mask
    }
}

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
    /// 没有颜色标签、并且满足其他分区条件的项数（v0.8 SP-05，数法同 tagCounts）
    var noColorTagCount = 0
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

    // 拍摄信息五个分区、合成胶囊的数量（「类型 + 其他分区条件」下，FL-34）。只有 compute(table:type:chosen:) 算
    var dayCounts: [Int32: Int] = [:]
    var cameraCounts: [Int16: Int] = [:]
    var lensCounts: [Int16: Int] = [:]
    var bandCounts: [FocalBand: Int] = [:]
    var orientationCounts: [Orientation: Int] = [:]
    var noDayCount = 0, noCameraCount = 0, noLensCount = 0, noBandCount = 0
    var pairCounts: [GroupKind: Int] = [:]
    /// 当前类型下不筛选时的项数（条件列表最后一行的 M，FL-78）
    var baseCount = 0

    /// 面板的数量和类型切换上的三个数字一趟算完（技术方案第三部分 3.2.4）：
    /// 每项先算出它在哪几个分区不符合（位掩码）；一个都没有 → 进结果，并给每个分区里它的值加 1；
    /// 正好一个分区不符合 → 只给那个分区里它的值加 1（「其他分区条件下的数量」）；两个及以上 → 跳过。
    /// 这一个入口把 filter 原样用在每个类型上（0.6 的口径，不算拍摄信息的数量）
    static func compute(table: FactsTable, type: MediaFilter, filter: BrowseFilter) -> FilterFacets {
        let c = filter.compiled(in: table)
        return compute(table: table, type: type, all: c, images: c, videos: c, captureCounts: false)
    }

    /// 用户选的条件（原样，含暂时不起作用的值）：每个类型用它自己的 effective（FL-121），并算拍摄信息各分区的数量
    static func compute(table: FactsTable, type: MediaFilter, chosen: BrowseFilter) -> FilterFacets {
        let all = chosen.compiled(in: table)
        let images = chosen.effective(for: .images, in: table)
        let videos = chosen.effective(for: .videos, in: table)
        return compute(table: table, type: type, all: all,
                       images: images == chosen ? all : images.compiled(in: table),
                       videos: videos == chosen ? all : videos.compiled(in: table), captureCounts: true)
    }

    private static func compute(table: FactsTable, type: MediaFilter, all allFilter: CompiledFilter,
                                images imageFilter: CompiledFilter, videos videoFilter: CompiledFilter,
                                captureCounts: Bool) -> FilterFacets {
        var facets = FilterFacets(total: table.facts.count)
        facets.presentFormats = table.presentFormats
        facets.presentTags = table.presentTags
        facets.hasProtected = table.hasProtected
        if captureCounts { facets.baseCount = table.available[type]?.count ?? 0 }
        let ratingBit = FilterPartition.rating.bit, tagsBit = FilterPartition.tags.bit
        let protectionBit = FilterPartition.protection.bit, formatBit = FilterPartition.format.bit
        let dayBit = FilterPartition.day.bit, cameraBit = FilterPartition.camera.bit, lensBit = FilterPartition.lens.bit
        let focalBit = FilterPartition.focal.bit, orientationBit = FilterPartition.orientation.bit
        let unrated = RatingCriterion(mode: .unrated)
        let sameForKinds = imageFilter.filter == allFilter.filter && videoFilter.filter == allFilter.filter
        var all = 0, images = 0, videos = 0
        for (row, facts) in table.facts.enumerated() {
            let keys = table.tagKeys[row]
            let isVideo = facts.item.kind == .video
            let maskAll = allFilter.failMask(facts, tagKeys: keys)
            let maskKind = sameForKinds ? maskAll : (isVideo ? videoFilter : imageFilter).failMask(facts, tagKeys: keys)
            if maskAll == 0 { all += 1 }
            if maskKind == 0 { if isVideo { videos += 1 } else { images += 1 } }
            guard type.includes(facts.item) else { continue }
            let mask = type == .all ? maskAll : maskKind
            guard mask & (mask &- 1) == 0 else { continue }   // 两个及以上不符合：跳过
            if mask == 0 { facets.resultCount += 1 }
            if facts.protected, mask & ~protectionBit == 0 { facets.protectedCount += 1 }
            if mask & ~tagsBit == 0 {
                for key in keys { facets.tagCounts[key, default: 0] += 1 }
                if !TagCriterion.hasColorTag(facts) { facets.noColorTagCount += 1 }   // 视频照算（SP-14）
            }
            if mask & ~ratingBit == 0 {
                if unrated.matches(facts) { facets.unratedCount += 1 }   // 图片和视频都算（v0.7 VR-20）
                if let r = facts.rating, (1...5).contains(r) { facets.exactCounts[r] += 1 }
            }
            if mask & ~formatBit == 0 {
                if let group = table.formats[row] { facets.formatCounts[group, default: 0] += 1 }
                if let other = facts.otherFormat { facets.formatCounts[other, default: 0] += 1 }
                if captureCounts, let pair = facts.pair { facets.pairCounts[pair, default: 0] += 1 }
            }
            guard captureCounts else { continue }
            let shot = facts.shot
            if mask & ~dayBit == 0 {
                if let d = shot.day { facets.dayCounts[d, default: 0] += 1 } else { facets.noDayCount += 1 }
            }
            if mask & ~cameraBit == 0 {
                if let c = shot.camera { facets.cameraCounts[c, default: 0] += 1 } else { facets.noCameraCount += 1 }
            }
            if mask & ~lensBit == 0 {
                if let l = shot.lens { facets.lensCounts[l, default: 0] += 1 } else { facets.noLensCount += 1 }
            }
            if mask & ~focalBit == 0 {
                if let b = shot.band { facets.bandCounts[b, default: 0] += 1 } else { facets.noBandCount += 1 }
            }
            if mask & ~orientationBit == 0, let o = shot.orientation { facets.orientationCounts[o, default: 0] += 1 }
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

/// 一趟算数量时的分区：每个分区占位掩码的一位（技术方案第三部分 3.2.4），顺序和面板一致
enum FilterPartition: Int, CaseIterable, Sendable {
    case rating, tags, protection, format, day, camera, lens, focal, orientation

    var bit: UInt32 { 1 << UInt32(rawValue) }
}

extension BrowseFilter {
    /// 这一项在哪几个分区不符合（位见 FilterPartition）；0 = 全部符合，和 matches 是同一个判断。
    /// tagKeys：表里预先算好的这一项的标签键（去重）。相机、镜头按名字比；同一张表上反复比时用 compiled(in:)
    func failMask(_ facts: ItemFacts, tagKeys: [TagKey]) -> UInt32 {
        var mask = baseFailMask(facts, tagKeys: tagKeys)
        guard hasCaptureCriteria else { return mask }
        if !captureDay.matches(facts) { mask |= FilterPartition.day.bit }
        if !camera.matches(name: facts.capture?.camera) { mask |= FilterPartition.camera.bit }
        if !lens.matches(name: facts.capture?.lens) { mask |= FilterPartition.lens.bit }
        if !focal.matches(facts) { mask |= FilterPartition.focal.bit }
        if !orientation.matches(facts) { mask |= FilterPartition.orientation.bit }
        return mask
    }

    /// 0.6 的四个分区
    func baseFailMask(_ facts: ItemFacts, tagKeys: [TagKey]) -> UInt32 {
        var mask: UInt32 = 0
        if rating.isActive, !rating.matches(facts) { mask |= FilterPartition.rating.bit }
        if tags.isActive, !(tags.noColorTag && !TagCriterion.hasColorTag(facts)), !tagKeys.contains(where: tags.selected.contains) {
            mask |= FilterPartition.tags.bit
        }
        if protection.isActive, !protection.matches(facts) { mask |= FilterPartition.protection.bit }
        if format.isActive, !format.matches(facts) { mask |= FilterPartition.format.bit }
        return mask
    }
}

/// 某个类型下、不看筛选条件，实际有哪些值（分区出不出现、列哪些值、哪些值暂时不起作用都看它，FL-37、FL-119、FL-121）
struct PartitionValues: Equatable, Sendable {
    var days: Set<Int32> = []
    /// 相机、镜头：编号 → 不筛选时的数量（列表按它排，FL-46）
    var cameras: [Int16: Int] = [:]
    var lenses: [Int16: Int] = [:]
    var bands: Set<FocalBand> = []
    var orientations: Set<Orientation> = []
    /// 有没有这一项「无记录」的文件
    var noDay = false, noCamera = false, noLens = false, noBand = false
    var formats: Set<FormatGroup> = []
    var pairKinds: Set<GroupKind> = []
    /// 这个类型下的项数
    var count = 0

    /// 各分区有几种值（「无记录」算一种，FL-37）
    var dayKinds: Int { days.count + (noDay ? 1 : 0) }
    var cameraKinds: Int { cameras.count + (noCamera ? 1 : 0) }
    var lensKinds: Int { lenses.count + (noLens ? 1 : 0) }
    var bandKinds: Int { bands.count + (noBand ? 1 : 0) }
    var orientationKinds: Int { orientations.count }

    mutating func add(_ facts: ItemFacts, format: FormatGroup?) {
        count += 1
        let shot = facts.shot
        if let d = shot.day { days.insert(d) } else { noDay = true }
        if let c = shot.camera { cameras[c, default: 0] += 1 } else { noCamera = true }
        if let l = shot.lens { lenses[l, default: 0] += 1 } else { noLens = true }
        if let b = shot.band { bands.insert(b) } else { noBand = true }
        if let o = shot.orientation { orientations.insert(o) }
        if let format { formats.insert(format) }
        if let other = facts.otherFormat { formats.insert(other) }
        if let pair = facts.pair { pairKinds.insert(pair) }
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
    /// 相机、镜头：编号 → 显示名（同一组里文件最多的那个写法，FL-10）；相机另有去掉厂商名的短名（FL-66）
    let cameraNames: [String]
    let cameraShortNames: [String]
    let lensNames: [String]
    /// 归一后的名字 → 编号
    let cameraIDs: [String: Int16]
    let lensIDs: [String: Int16]
    /// 每个类型下实际有的值
    let available: [MediaFilter: PartitionValues]

    static let empty = make(items: [], ratings: [:], tags: [:], protected: [])

    /// 星级、标签、锁定都按项给（模型传 display*）；拍摄信息按显示文件的地址查；pairs：合成的种类（C 给）；
    /// otherFormats：RAW + JPEG 另一个文件的格式（C 给，PR-91）
    static func make(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]], protected: Set<URL>,
                     capture: [URL: CaptureRecord] = [:], pairs: [URL: GroupKind] = [:],
                     otherFormats: [URL: FormatGroup] = [:]) -> FactsTable {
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
        var cameras = NameBook(), lenses = NameBook()
        for item in items {
            let record = capture[item.url]
            var f = makeFacts(item, rating: ratings[item.url], tags: tags[item.url], protected: protected.contains(item.url),
                              capture: record)
            f.pair = pairs[item.url]
            let group = FormatGroup.of(item)
            if let other = otherFormats[item.url], other != group { f.otherFormat = other }
            if let name = record?.camera { f.shot.camera = cameras.id(for: name, make: record?.make) }
            if let name = record?.lens { f.shot.lens = lenses.id(for: name, make: nil) }
            var keys: [TagKey] = []
            for tag in f.tags ?? [] {
                let key = tag.key
                if tagColors[key] == nil { tagColors[key] = .some(tag.color) }
                if !keys.contains(key) { keys.append(key) }
            }
            if let group { present.insert(group) }
            if let other = f.otherFormat { present.insert(other) }
            if f.protected { hasProtected = true }
            if rows[item.url] == nil { rows[item.url] = facts.count }
            facts.append(f)
            tagKeys.append(keys)
            formats.append(group)
        }
        var available: [MediaFilter: PartitionValues] = [.all: PartitionValues(), .images: PartitionValues(), .videos: PartitionValues()]
        for (row, f) in facts.enumerated() {
            available[.all]!.add(f, format: formats[row])
            available[f.item.kind == .video ? .videos : .images]!.add(f, format: formats[row])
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
                          hasProtected: hasProtected,
                          cameraNames: cameras.displayNames, cameraShortNames: cameras.shortNames, lensNames: lenses.displayNames,
                          cameraIDs: cameras.ids, lensIDs: lenses.ids, available: available)
    }

    /// 一项的事实：只有这里造 ItemFacts（表里的每一行、不在表里的单个文件都走它）
    static func makeFacts(_ item: MediaItem, rating: Int?, tags: [FinderTag]?, protected: Bool,
                          capture: CaptureRecord? = nil) -> ItemFacts {
        ItemFacts(item: item, rating: rating, tags: tags, protected: protected, capture: capture, shot: ShotFacts(capture))
    }

    /// 表里这一项（同一个文件的同一个版本）的行号
    func row(of item: MediaItem) -> Int? {
        rows[item.url].flatMap { facts[$0].item == item ? $0 : nil }
    }

    /// 归一名 → 显示名（表里没有的返回 nil）
    func cameraName(forKey key: String) -> String? { cameraIDs[key].map { cameraNames[Int($0)] } }
    func lensName(forKey key: String) -> String? { lensIDs[key].map { lensNames[Int($0)] } }
}

/// 建表时给相机、镜头名字编号：归一后相同的算一个，显示名取文件最多的写法（同样多取先出现的）
private struct NameBook {
    var ids: [String: Int16] = [:]
    private var forms: [[String: Int]] = []
    private var firstForm: [String] = []
    private var makes: [String?] = []

    mutating func id(for name: String, make: String?) -> Int16? {
        let key = CaptureName.key(name)
        guard !key.isEmpty else { return nil }
        let id: Int16
        if let known = ids[key] {
            id = known
        } else {
            guard forms.count < Int(Int16.max) else { return nil }
            id = Int16(forms.count)
            ids[key] = id
            forms.append([:])
            firstForm.append(name)
            makes.append(make)
        }
        forms[Int(id)][name, default: 0] += 1
        return id
    }

    var displayNames: [String] {
        forms.indices.map { i in
            let best = forms[i].values.max() ?? 0
            if forms[i][firstForm[i]] == best { return firstForm[i] }
            return forms[i].filter { $0.value == best }.keys.sorted().first ?? firstForm[i]
        }
    }

    /// 去掉开头的厂商名（厂商的第一个词，不分大小写）；去掉后是空的就用全名（FL-66）
    var shortNames: [String] {
        zip(displayNames, makes).map { name, make in
            guard let brand = make?.split(separator: " ").first.map(String.init), !brand.isEmpty,
                  name.count > brand.count, name.lowercased().hasPrefix(brand.lowercased() + " ") else { return name }
            let rest = name.dropFirst(brand.count + 1).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? name : rest
        }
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

/// 拍摄信息分区里的一个可点的值（面板回调用）
enum CaptureValue: Hashable, Sendable {
    case day(Int32), dayNone
    /// 相机、镜头带显示名（归一由模型做）
    case camera(String), cameraNone
    case lens(String), lensNone
    case band(FocalBand), bandNone
    case orientation(Orientation)
}

extension BrowseFilter {
    /// 在生效的那一份上改出来的条件，并回用户原来选的、在当前类型下暂时不起作用的值（chosen 里有、effective 里没有的，FL-125）
    func addingDormant(of chosen: BrowseFilter, effective: BrowseFilter) -> BrowseFilter {
        guard chosen != effective else { return self }
        var f = self
        f.format.selected.formUnion(chosen.format.selected.subtracting(effective.format.selected))
        f.format.pairKinds.formUnion(chosen.format.pairKinds.subtracting(effective.format.pairKinds))
        f.captureDay.days.formUnion(chosen.captureDay.days.subtracting(effective.captureDay.days))
        if chosen.captureDay.none, !effective.captureDay.none { f.captureDay.none = true }
        for key in chosen.camera.names.subtracting(effective.camera.names) {
            f.camera.names.insert(key)
            f.camera.display[key] = chosen.camera.display[key]
        }
        if chosen.camera.none, !effective.camera.none { f.camera.none = true }
        for key in chosen.lens.names.subtracting(effective.lens.names) {
            f.lens.names.insert(key)
            f.lens.display[key] = chosen.lens.display[key]
        }
        if chosen.lens.none, !effective.lens.none { f.lens.none = true }
        f.focal.bands.formUnion(chosen.focal.bands.subtracting(effective.focal.bands))
        if chosen.focal.none, !effective.focal.none { f.focal.none = true }
        f.orientation.selected.formUnion(chosen.orientation.selected.subtracting(effective.orientation.selected))
        return f
    }
}
