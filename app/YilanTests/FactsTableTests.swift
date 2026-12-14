import Foundation
import Testing
@testable import Yilan

// v0.7 B1：筛选结果和数量改从带版本号缓存的 FactsTable 一趟算出（技术方案第三部分 3.2.2、3.2.4、第 5 节）。
// 行为必须和 0.6 完全一样：这里把 0.6 的逐分区算法原样留作参照，随机生成的文件和条件逐项对照

private struct FactsRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let factsFolder = URL(fileURLWithPath: "/tmp/yilan-facts-test")
private let extensions = ["ARW", "CR3", "jpg", "JPEG", "heic", "png", "gif", "tif", "mov", "mp4", "m4v", "webp"]
private let tagPool: [FinderTag] = [
    FinderTag(name: "红色", color: .red), FinderTag(name: "Red", color: .red), FinderTag(name: "蓝色", color: .blue),
    FinderTag(name: "绿色", color: .green), FinderTag(name: "代码"), FinderTag(name: "书籍", color: .purple), FinderTag(name: "旅行"),
]

private func fakeItem(_ name: String) -> MediaItem {
    let url = factsFolder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                     modificationDate: Date(timeIntervalSince1970: 1_000))
}

/// 随机的一个文件夹：文件、星级（有的还没读到）、标签（有的还没读到）、锁定
private struct RandomFolder {
    var items: [MediaItem] = []
    var ratings: [URL: Int] = [:]
    var tags: [URL: [FinderTag]] = [:]
    var protected: Set<URL> = []

    init(count: Int, rng: inout FactsRandom) {
        for i in 0..<count {
            let item = fakeItem("f\(i).\(extensions.randomElement(using: &rng)!)")
            items.append(item)
            if Int.random(in: 0..<10, using: &rng) > 0 { ratings[item.url] = Int.random(in: 0...5, using: &rng) }
            switch Int.random(in: 0..<4, using: &rng) {
            case 0: break                                   // 还没读到
            case 1: tags[item.url] = []
            default: tags[item.url] = (0..<Int.random(in: 1...3, using: &rng)).map { _ in tagPool.randomElement(using: &rng)! }
            }
            if Int.random(in: 0..<5, using: &rng) == 0 { protected.insert(item.url) }
        }
    }
}

private func randomFilter(_ rng: inout FactsRandom) -> BrowseFilter {
    var f = BrowseFilter()
    switch Int.random(in: 0..<4, using: &rng) {
    case 0: break
    case 1: f.rating.mode = .unrated
    default: f.rating.mode = .stars(Int.random(in: 1...5, using: &rng))
    }
    f.rating.comparison = Bool.random(using: &rng) ? .atLeast : .exactly
    if Bool.random(using: &rng) {
        for tag in tagPool where Int.random(in: 0..<3, using: &rng) == 0 { f.tags.selected.insert(tag.key) }
    }
    f.protection.onlyProtected = Int.random(in: 0..<3, using: &rng) == 0
    if Bool.random(using: &rng) {
        for group in FormatGroup.allCases where Int.random(in: 0..<4, using: &rng) == 0 { f.format.selected.insert(group) }
    }
    return f
}

/// 0.6 的算法原样（BrowseFilter.swift 在 v0.6.0 的 FilterFacets.compute / typeCounts）：每个分区各复制一份条件，逐个文件各比一遍
private enum LegacyFacets {
    static func compute(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]], protected: Set<URL>,
                        type: MediaFilter, filter: BrowseFilter) -> FilterFacets {
        var noProtection = filter
        noProtection.protection = ProtectionCriterion()
        var facets = FilterFacets(total: items.count)
        var present = Set<FormatGroup>()
        var tagColors: [TagKey: TagColor?] = [:]
        var noTags = filter
        noTags.tags = TagCriterion()
        var unratedOnly = filter
        unratedOnly.rating = RatingCriterion(mode: .unrated)
        var noFormat = filter
        noFormat.format = FormatCriterion()
        var noRating = filter
        noRating.rating = RatingCriterion()
        for item in items {
            let group = FormatGroup.of(item)
            if let group { present.insert(group) }
            let itemTags = tags[item.url]
            for tag in itemTags ?? [] where tagColors[tag.key] == nil { tagColors[tag.key] = .some(tag.color) }
            let isProtected = protected.contains(item.url)
            if isProtected { facets.hasProtected = true }
            guard type.includes(item) else { continue }
            let facts = ItemFacts(item: item, rating: ratings[item.url], tags: itemTags, protected: isProtected)
            if isProtected, noProtection.matches(facts) { facets.protectedCount += 1 }
            if let itemTags, !itemTags.isEmpty, noTags.matches(facts) {
                for key in Set(itemTags.map(\.key)) { facets.tagCounts[key, default: 0] += 1 }
            }
            // v0.8 SP7 新加的数量：「没有颜色标签」在其他分区条件下的项数，参照算法同样逐个文件比
            if noTags.matches(facts), !(itemTags ?? []).contains(where: { $0.color != nil }) { facets.noColorTagCount += 1 }
            if filter.matches(facts) { facets.resultCount += 1 }
            if unratedOnly.matches(facts) { facets.unratedCount += 1 }
            if let group, noFormat.matches(facts) { facets.formatCounts[group, default: 0] += 1 }
            // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：各档数量把视频算进去
            if noRating.matches(facts), let r = facts.rating, (1...5).contains(r) { facets.exactCounts[r] += 1 }
        }
        facets.presentFormats = FormatGroup.allCases.filter(present.contains)
        let colorTags = tagColors.keys.compactMap { key -> TagColor? in if case .color(let c) = key { c } else { nil } }.sorted()
        let customTags = tagColors.compactMap { key, color -> TagFacet? in
            guard case .name(let n) = key else { return nil }
            return TagFacet(key: key, name: n, color: color ?? nil)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        facets.presentTags = colorTags.map { TagFacet(key: .color($0), name: TagNaming.current.name($0), color: $0) } + customTags
        return facets
    }

    static func typeCounts(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]], protected: Set<URL>,
                           filter: BrowseFilter) -> [MediaFilter: Int] {
        var counts: [MediaFilter: Int] = [.all: 0, .images: 0, .videos: 0]
        for item in items where filter.matches(ItemFacts(item: item, rating: ratings[item.url], tags: tags[item.url],
                                                          protected: protected.contains(item.url))) {
            counts[.all, default: 0] += 1
            counts[item.kind == .video ? .videos : .images, default: 0] += 1
        }
        return counts
    }

    static func results(items: [MediaItem], ratings: [URL: Int], tags: [URL: [FinderTag]], protected: Set<URL>,
                        type: MediaFilter, filter: BrowseFilter) -> [MediaItem] {
        items.filter { type.includes($0) && filter.matches(ItemFacts(item: $0, rating: ratings[$0.url], tags: tags[$0.url],
                                                                      protected: protected.contains($0.url))) }
    }
}

/// 新算法的结果去掉 0.6 没有的 typeCounts，才能和参照整体比较
private func withoutTypeCounts(_ f: FilterFacets) -> FilterFacets {
    var f = f
    f.typeCounts = FilterFacets().typeCounts
    return f
}

private func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

@Suite("筛选事实表（B1）：一趟算法和 0.6 逐项相同")
struct FactsTableTests {
    @Test("随机 1,000 项、随机条件 200 组：每个类型下的全部数量、类型切换上的数字、结果和 0.6 的逐分区算法逐项相同")
    func onePassCountsMatchReference() {
        var rng = FactsRandom(state: 0x5EED_0007)
        for round in 0..<10 {
            let folder = RandomFolder(count: round == 0 ? 0 : 1000, rng: &rng)
            let table = FactsTable.make(items: folder.items, ratings: folder.ratings, tags: folder.tags, protected: folder.protected)
            for k in 0..<20 {
                var f = randomFilter(&rng)
                // v0.8 SP7：三组里一组带「没有颜色标签」（不从随机数里取，0.7 的随机序列不变）
                f.tags.noColorTag = k % 3 == 0
                for type in MediaFilter.allCases {
                    let mine = FilterFacets.compute(table: table, type: type, filter: f)
                    let reference = LegacyFacets.compute(items: folder.items, ratings: folder.ratings, tags: folder.tags,
                                                         protected: folder.protected, type: type, filter: f)
                    #expect(withoutTypeCounts(mine) == reference, "第 \(round) 轮 \(type) \(f)")
                    #expect(mine.typeCounts == LegacyFacets.typeCounts(items: folder.items, ratings: folder.ratings, tags: folder.tags,
                                                                       protected: folder.protected, filter: f))
                    let results = table.facts.enumerated().filter { row, facts in
                        type.includes(facts.item) && f.failMask(facts, tagKeys: table.tagKeys[row]) == 0
                    }.map(\.element.item)
                    #expect(results == LegacyFacets.results(items: folder.items, ratings: folder.ratings, tags: folder.tags,
                                                            protected: folder.protected, type: type, filter: f))
                    #expect(mine.resultCount == results.count)
                }
            }
        }
    }

    @Test("位掩码和 matches 是同一个判断；只有一个分区不符合时只算进那个分区")
    func maskAgreesWithMatches() {
        var rng = FactsRandom(state: 42)
        let folder = RandomFolder(count: 300, rng: &rng)
        let table = FactsTable.make(items: folder.items, ratings: folder.ratings, tags: folder.tags, protected: folder.protected)
        for _ in 0..<50 {
            let f = randomFilter(&rng)
            for (row, facts) in table.facts.enumerated() {
                let mask = f.failMask(facts, tagKeys: table.tagKeys[row])
                #expect((mask == 0) == f.matches(facts))
                #expect(mask & ~FilterPartition.allCases.reduce(0) { $0 | $1.bit } == 0)
            }
        }
    }

    @Test("表：行号按地址和版本找；同地址换了版本的不算在表里")
    func rowLookup() {
        let a = fakeItem("a.jpg"), b = fakeItem("b.mov")
        let table = FactsTable.make(items: [a, b], ratings: [a.url: 3], tags: [:], protected: [b.url])
        #expect(table.row(of: b) == 1 && table.facts[1].protected && table.hasProtected)
        let newer = MediaItem(url: a.url, format: a.format, fileSize: 2, modificationDate: a.modificationDate)
        #expect(table.row(of: newer) == nil)
        #expect(FactsTable.empty.facts.isEmpty && FactsTable.empty.presentTags.isEmpty)
    }
}

@Suite("筛选事实表：模型上的缓存（B1）", .serialized)
@MainActor
struct FactsCacheModelTests {
    private func model(_ names: [String]) -> BrowserModel {
        let (d, _) = T5.suite()
        let (r, _) = T5.suite()
        let m = BrowserModel(settings: AppSettings(defaults: d), recents: RecentFolders(defaults: r))
        m.apply(FolderScanner.Result(folder: factsFolder, items: names.map(fakeItem), initialIndex: 0))
        m.ratingLoadTask?.cancel()
        m.tagLoadTask?.cancel()
        m.protectionLoadTask?.cancel()
        return m
    }

    @Test("星级、标签、锁定、列表任何一个变了 factsRevision 加 1、表重建；没变时用缓存")
    func revisionInvalidates() {
        let m = model(["a.jpg", "b.jpg", "c.mov"])
        let a = m.allItems[0].url
        _ = m.filterFacets
        let r0 = m.factsRevision
        #expect(m.factsCache?.revision == r0 && m.facetsCache?.revision == r0)
        _ = m.filterFacets
        _ = m.filteredCounts
        #expect(m.factsRevision == r0)                       // 只读不改版本
        m.ratings[a] = 4
        #expect(m.factsRevision > r0)
        #expect(m.factsTable().facts[0].rating == 4)
        let r1 = m.factsRevision
        m.tags[a] = [FinderTag(name: "红色", color: .red)]
        #expect(m.factsRevision > r1 && m.filterFacets.presentTags.map(\.key) == [.color(.red)])
        let r2 = m.factsRevision
        m.protectedURLs = [a]
        #expect(m.factsRevision > r2 && m.filterFacets.hasProtected)
        let r3 = m.factsRevision
        m.replaceFiles(Array(m.allFiles.dropFirst()), showing: nil)
        #expect(m.factsRevision > r3 && m.factsTable().facts.count == 2)
    }

    @Test("类型切换上的数字和面板同一趟算出：改条件、切类型都对得上 0.6")
    func typeCountsSharePass() {
        let m = model(["a.jpg", "b.jpg", "c.mov", "d.heic"])
        for (i, item) in m.allItems.enumerated() { m.ratings[item.url] = [5, 2, 0, 4][i] }
        m.setRatingCriterion(.stars(4))
        #expect(m.filteredCounts == [.all: 2, .images: 2, .videos: 0])
        #expect(m.filterFacets.typeCounts == m.filteredCounts)
        #expect(m.items.map(\.name) == ["a.jpg", "d.heic"])
        m.clearBrowseFilter()
        #expect(m.filteredCounts == m.counts)
    }

    @Test("不在表里的文件（刚扫到、还没进列表）也能判断符不符合")
    func matchesOutsideTable() {
        let m = model(["a.jpg"])
        let fresh = fakeItem("z.jpg")
        m.ratings[fresh.url] = 5
        m.setRatingCriterion(.stars(4))
        #expect(m.matchesBrowseFilter(fresh))
        #expect(!m.matchesBrowseFilter(fakeItem("y.jpg")))
    }
}

/// 一万项的筛选计算时间（技术方案第三部分第 6 节）。测试用 Debug 构建跑，线放宽到方案的 3 倍；
/// 实际数字写到 /tmp/yilan-filter-perf.txt（Release 下的数字用 YILAN_PERF 那组）
@Suite("筛选事实表：一万项的时间（B1）")
struct FilterPerformanceTests {
    static func run() -> (build: Double, firstCounts: Double, changeOnly: Double, twentyRebuilds: Double) {
        var rng = FactsRandom(state: 10_000)
        let folder = RandomFolder(count: 10_000, rng: &rng)
        var f = BrowseFilter()
        f.rating.mode = .stars(2)
        f.tags.selected = [.color(.red), .name("代码")]
        f.protection.onlyProtected = false
        f.format.selected = [.raw, .jpeg, .mov]
        let clock = ContinuousClock()
        var t = clock.now
        let table = FactsTable.make(items: folder.items, ratings: folder.ratings, tags: folder.tags, protected: folder.protected)
        let build = ms(clock.now - t)
        t = clock.now
        let facets = FilterFacets.compute(table: table, type: .all, filter: f)
        let result = table.facts.enumerated().filter { f.failMask($1, tagKeys: table.tagKeys[$0]) == 0 }
        let firstCounts = ms(clock.now - t)
        #expect(result.count == facets.resultCount)
        // 只改条件（表不重建）
        f.rating.mode = .stars(3)
        t = clock.now
        _ = FilterFacets.compute(table: table, type: .images, filter: f)
        let changeOnly = ms(clock.now - t)
        // 读取期间连续作废 20 次：每次建表 + 算数量
        t = clock.now
        for _ in 0..<20 {
            let again = FactsTable.make(items: folder.items, ratings: folder.ratings, tags: folder.tags, protected: folder.protected)
            _ = FilterFacets.compute(table: again, type: .all, filter: f)
        }
        let twenty = ms(clock.now - t)
        return (build, firstCounts, changeOnly, twenty)
    }

    @Test("一万项：建表 + 算数量 + 结果；只改条件；连续作废 20 次")
    func tenThousand() {
        let r = Self.run()
        let line = String(format: "build %.2f ms, counts+result %.2f ms, change-only %.2f ms, 20 rebuilds %.1f ms\n",
                          r.build, r.firstCounts, r.changeOnly, r.twentyRebuilds)
        try? line.write(toFile: "/tmp/yilan-filter-perf.txt", atomically: true, encoding: .utf8)
        #expect(r.build + r.firstCounts < 90, "\(line)")
        #expect(r.changeOnly < 30, "\(line)")
        #expect(r.twentyRebuilds < 1800, "\(line)")
    }
}
