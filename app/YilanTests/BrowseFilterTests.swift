import AppKit
import Foundation
import Testing
@testable import Yilan

// 筛选（spec 第 6 节）

private func item(_ name: String) -> MediaItem {
    let url = URL(fileURLWithPath: "/tmp/yilan-filter/\(name)")
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                     modificationDate: Date(timeIntervalSince1970: 1_000))
}

private func defaults() -> UserDefaults {
    let name = "yilan-filter-test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    T5.pairingOff(d)   // 0.6 的行为：三个合成开关显式关（PR-36 默认开；技术方案第四部分 3.20）
    return d
}

@Suite("筛选模型")
struct BrowseFilterModelTests {
    let items = ["a.ARW", "b.CR3", "c.jpg", "d.JPEG", "e.heic", "f.HEIF", "g.png", "h.mov", "i.mp4", "j.gif"].map(item)

    @Test("格式分组：RAW 合并，heic/heif、jpg/jpeg 合并")
    func groups() {
        #expect(items.map { FormatGroup.of($0) } == [.raw, .raw, .jpeg, .jpeg, .heic, .heic, .png, .mov, .mp4, .gif])
        #expect(FormatGroup.mp4.kind == .video)
    }

    @Test("星级：不低于 N、未评星；没读出来的按未评星")
    func rating() {
        let f = RatingCriterion(mode: .stars(3))
        #expect(f.matches(ItemFacts(item: items[0], rating: 4)))
        #expect(!f.matches(ItemFacts(item: items[0], rating: 2)))
        #expect(!f.matches(ItemFacts(item: items[0], rating: nil)))
        #expect(RatingCriterion(mode: .unrated).matches(ItemFacts(item: items[0], rating: nil)))
    }

    @Test("格式之间是或，星级和格式之间是且；摘要和种类数")
    func combine() {
        var f = BrowseFilter()
        f.format.selected = [.raw, .jpeg]
        f.rating.mode = .stars(4)
        let ratings: [URL: Int] = [items[0].url: 5, items[2].url: 3, items[3].url: 4, items[4].url: 5]
        let result = items.filter { f.matches(ItemFacts(item: $0, rating: ratings[$0.url])) }
        #expect(result.map(\.name) == ["a.ARW", "d.JPEG"])
        #expect(f.activeKinds == 2)
        #expect(f.summaryParts.count == 2)
        f.format.selected = [.raw]
        #expect(f.summaryParts.last == "RAW")
    }

    @Test("数量：格式数按其他条件算，类型排除的不计；列出文件夹里实际有的格式")
    func facets() {
        var f = BrowseFilter()
        f.rating.mode = .stars(4)
        let ratings: [URL: Int] = [items[0].url: 5, items[3].url: 4, items[7].url: 4]
        let facets = FilterFacets.compute(items: items, ratings: ratings, type: .images, filter: f)
        #expect(facets.presentFormats == [.raw, .heic, .jpeg, .png, .gif, .mp4, .mov])
        #expect(facets.formatCounts[.raw] == 1)
        #expect(facets.formatCounts[.jpeg] == 1)
        #expect(facets.formatCounts[.mov] == nil)        // 类型是图片，视频不计
        #expect(facets.resultCount == 2)
        #expect(facets.unratedCount == 6)                // 图片里未评星的（8 张图片，2 张有星）
        #expect(facets.total == 10)
        let types = FilterFacets.typeCounts(items: items, ratings: ratings, filter: f)
        // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：4 星的 h.mov 也算（VR-18）
        #expect(types[.all] == 3 && types[.images] == 2 && types[.videos] == 1)
    }

    @Test("改条件后当前文件不在结果里：后面第一个，否则前面最近的")
    func selection() {
        let all = items
        let newList = [items[1], items[5], items[8]]
        #expect(FilterSelection.indexAfterFilterChange(keeping: items[3], in: all, newList: newList) == 1)   // d → f
        #expect(FilterSelection.indexAfterFilterChange(keeping: items[9], in: all, newList: newList) == 2)   // j → i（前面最近）
        #expect(FilterSelection.indexAfterFilterChange(keeping: items[5], in: all, newList: newList) == 1)   // 还在
        #expect(FilterSelection.indexAfterFilterChange(keeping: items[0], in: all, newList: []) == nil)
    }

    @Test("2000 个文件：过滤 + 全部数量在 20 毫秒内")
    func performance() {
        let many = (0..<2000).map { i in item("p\(i).\(["ARW", "jpg", "heic", "mov"][i % 4])") }
        var ratings: [URL: Int] = [:]
        for (i, it) in many.enumerated() { ratings[it.url] = i % 6 }
        var f = BrowseFilter()
        f.rating.mode = .stars(3)
        f.format.selected = [.raw, .jpeg]
        // 连跑 5 次取中位数：机器一忙，单独一次可能被别的程序抢走时间。平时约 12 毫秒
        var times: [Duration] = []
        for _ in 0..<5 {
            let start = ContinuousClock.now
            let result = many.filter { f.matches(ItemFacts(item: $0, rating: ratings[$0.url])) }
            let facets = FilterFacets.compute(items: many, ratings: ratings, type: .all, filter: f)
            _ = FilterFacets.typeCounts(items: many, ratings: ratings, filter: f)
            times.append(ContinuousClock.now - start)
            #expect(result.count == facets.resultCount)
        }
        #expect(times.sorted()[2] < .milliseconds(20), "五次分别用了 \(times)")
    }
}

@Suite("筛选：浏览模型", .serialized)
@MainActor
struct BrowseFilterBrowserTests {
    private func model(_ names: [String], ratings: [Int]) -> BrowserModel {
        let m = BrowserModel(settings: AppSettings(defaults: defaults()), recents: RecentFolders(defaults: defaults()))
        let list = names.map(item)
        m.apply(FolderScanner.Result(folder: URL(fileURLWithPath: "/tmp/yilan-filter"), items: list, initialIndex: 0))
        m.ratingLoadTask?.cancel()
        for (i, it) in list.enumerated() { m.ratings[it.url] = ratings[i] }
        m.ratingsLoaded = true
        return m
    }

    @Test("筛选后序号和方向键只在结果里；清除后回到全部")
    func basic() {
        let m = model(["a.jpg", "b.jpg", "c.jpg", "d.jpg"], ratings: [5, 1, 4, 0])
        m.setRatingCriterion(.stars(4))
        #expect(m.items.map(\.name) == ["a.jpg", "c.jpg"])
        #expect(m.current?.name == "a.jpg")
        m.next()
        #expect(m.current?.name == "c.jpg")
        m.clearBrowseFilter()
        #expect(m.items.count == 4)
        #expect(m.current?.name == "c.jpg")
    }

    @Test("结果为 0 时清除筛选：回到设筛选前在看的那张（F1-03）")
    func clearAfterEmptyReturns() {
        let m = model(["a.jpg", "b.jpg", "c.jpg", "d.jpg"], ratings: [1, 2, 3, 4])
        m.select(2)                                      // 在看 c
        m.setRatingCriterion(.stars(5))                  // 没有 5 星
        #expect(m.items.isEmpty)
        #expect(m.current == nil)
        m.clearBrowseFilter()
        #expect(m.items.count == 4)
        #expect(m.current?.name == "c.jpg")
    }

    @Test("结果为 0 时清除筛选：回到那张后大图重新加载，不留空白（F1-03 回归）")
    func clearAfterEmptyLoadsStage() async {
        let m = model(["a.jpg", "b.jpg", "c.jpg", "d.jpg"], ratings: [1, 2, 3, 4])
        m.select(2)
        m.setRatingCriterion(.stars(5))
        #expect(m.current == nil)
        #expect(await stageShows(m, "c.jpg") == false)   // 结果为 0 时大图区是空的
        m.clearBrowseFilter()
        #expect(m.current?.name == "c.jpg")
        // 发起了加载：大图区归到这张（测试里文件不存在，显示出错卡片也算有内容）
        #expect(await stageShows(m, "c.jpg"))
        // 改成另一个有结果的条件也一样
        m.setRatingCriterion(.stars(5))
        m.setRatingCriterion(.stars(4))
        #expect(m.current?.name == "d.jpg")
        #expect(await stageShows(m, "d.jpg"))
    }

    /// 大图区归到了这个文件（图、缩略图占位或出错卡片），最多等 2 秒
    private func stageShows(_ m: BrowserModel, _ name: String) async -> Bool {
        for _ in 0..<200 {
            if m.displayedItem?.name == name && (m.displayed != nil || m.placeholder != nil || m.failure != nil) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test("结果为 0 后改成另一个有结果的条件：按变空前那张的位置选（F1-03）")
    func relaxAfterEmpty() {
        let m = model(["a.jpg", "b.jpg", "c.jpg", "d.jpg"], ratings: [4, 1, 1, 4])
        m.select(2)                                      // 在看 c（1 星）
        m.setRatingCriterion(.stars(5))
        #expect(m.items.isEmpty)
        m.setRatingCriterion(.stars(4))                  // a、d：c 不在里面，显示它后面的第一个
        #expect(m.current?.name == "d.jpg")
    }

    @Test("结果不为 0 时清除筛选：和以前一样停在当前这张（F1-03）")
    func clearNonEmptyUnchanged() {
        let m = model(["a.jpg", "b.jpg", "c.jpg", "d.jpg"], ratings: [5, 1, 4, 0])
        m.select(1)                                      // b
        m.setRatingCriterion(.stars(4))                  // a、c：b 不在，显示 c
        #expect(m.current?.name == "c.jpg")
        m.clearBrowseFilter()
        #expect(m.current?.name == "c.jpg")
    }

    @Test("给当前文件改星导致不符合：暂留到切走（F-01、F-02）")
    func sticky() {
        let m = model(["a.jpg", "b.jpg", "c.jpg"], ratings: [5, 5, 5])
        m.setRatingCriterion(.stars(4))
        m.next()                                         // b
        // 直接改内存里的星级（不写盘），模拟打星
        m.ratings[m.current!.url] = 2
        m.ratingsDidChange()
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg", "c.jpg"])   // b 暂留
        #expect(ToolbarFilterSummary(m).counts == "2/3")             // 暂留不能算作符合项
        #expect(m.current?.name == "b.jpg")
        m.next()
        #expect(m.current?.name == "c.jpg")
        #expect(m.items.map(\.name) == ["a.jpg", "c.jpg"])            // 切走后消失
        #expect(m.currentIndex == 1)
    }

    @Test("切换类型时另一类的已选格式、以及星级条件自动取消（R5b-07）；任何星级条件都不含视频；结果为空时显示空状态")
    func typeSwitchAndEmpty() {
        let m = model(["a.jpg", "b.mov", "c.mp4", "d.jpg"], ratings: [5, 0, 0, 0])
        m.setRatingCriterion(.unrated)
        #expect(m.items.map(\.name) == ["b.mov", "c.mp4", "d.jpg"])   // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：没打星的视频算未评星（VR-18）
        var f = BrowseFilter()
        f.format.selected = [.jpeg, .mov]
        f.rating.mode = .stars(1)
        m.setBrowseFilter(f)
        m.setFilter(.images)
        m.setFilter(.all)
        m.setBrowseFilter(f)
        m.clearBrowseFilter()
        f.rating.mode = .any
        m.setBrowseFilter(f)
        m.setFilter(.videos)
        #expect(m.browseFilter.format.selected == [.mov])
        #expect(!m.browseFilter.rating.isActive)
        m.setFilter(.images)
        m.setRatingCriterion(.stars(5))
        f = m.browseFilter
        f.format.selected = [.png]
        m.setBrowseFilter(f)
        #expect(m.items.isEmpty)
        #expect(m.showsEmptyFilterResult)
        #expect(m.current == nil)
    }

    @Test("换文件夹后筛选清空")
    func resetOnFolderChange() {
        let m = model(["a.jpg", "b.jpg"], ratings: [5, 0])
        m.setRatingCriterion(.unrated)
        m.filterPanelOpen = true
        m.apply(FolderScanner.Result(folder: URL(fileURLWithPath: "/tmp/yilan-filter-2"), items: [item("x.jpg")], initialIndex: 0))
        #expect(!m.browseFilter.isActive)
        #expect(!m.filterPanelOpen)
    }

    @Test("「及以上」和「仅」：保留 N，立即生效；数量跟着变；视频不在结果里")
    func comparisonModes() {
        let m = model(["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.mov"], ratings: [3, 4, 3, 0, 3])
        // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：3 星的 e.mov 也在结果里、也算进数量（VR-18、VR-20）
        m.setRatingCriterion(.stars(3))
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg", "c.jpg", "e.mov"])
        #expect(m.browseFilter.summaryParts == [String(localized: "≥\(3) 星")])
        m.setRatingComparison(.exactly)
        #expect(m.browseFilter.rating.mode == .stars(3))
        #expect(m.items.map(\.name) == ["a.jpg", "c.jpg", "e.mov"])
        #expect(m.filterFacets.resultCount == 3)
        #expect(m.browseFilter.summaryParts == [String(localized: "仅 \(3) 星")])
        #expect(m.filterFacets.exactCounts[3] == 3 && m.filterFacets.atLeastCount(3) == 4)
    }

    @Test("5 星：两种方式是一回事，按及以上；摘要是 ≥5 星")
    func levelFive() {
        let m = model(["a.jpg", "b.jpg"], ratings: [5, 4])
        m.setRatingComparison(.exactly)
        m.setRatingCriterion(.stars(5))
        #expect(m.browseFilter.rating.effectiveComparison == .atLeast)
        #expect(m.items.map(\.name) == ["a.jpg"])
        #expect(m.browseFilter.summaryParts == [String(localized: "5 星")])
    }

    @Test("清除筛选、换文件夹后回到及以上")
    func comparisonReset() {
        let m = model(["a.jpg"], ratings: [3])
        m.setRatingCriterion(.stars(3))
        m.setRatingComparison(.exactly)
        m.clearBrowseFilter()
        #expect(m.browseFilter.rating.comparison == .atLeast)
        m.setRatingComparison(.exactly)
        m.resetBrowseFilter()
        #expect(m.browseFilter.rating.comparison == .atLeast)
    }

    @Test("面板开着时数字键只选星级、绝不评星：再按同一个数字切换方式，0 = 不限")
    func digitsInPanel() throws {
        let m = model(["a.jpg", "b.jpg"], ratings: [3, 0])
        m.filterPanelOpen = true
        func press(_ keyCode: UInt16, _ chars: String) throws {
            let e = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: 0, context: nil, characters: chars,
                                                  charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode))
            #expect(m.handleKey(e))
        }
        try press(20, "3")
        #expect(m.browseFilter.rating.mode == .stars(3) && m.browseFilter.rating.comparison == .atLeast)
        try press(20, "3")
        #expect(m.browseFilter.rating.comparison == .exactly)
        try press(20, "3")
        #expect(m.browseFilter.rating.comparison == .atLeast)
        try press(29, "0")
        #expect(m.browseFilter.rating.mode == .any)
        // 当前照片的星级没被改，也没有写入或撤销记录
        #expect(m.ratings[m.allItems[0].url] == 3 && m.ratings[m.allItems[1].url] == 0)
        #expect(!m.canUndo)
        // 面板关上后数字键回到评星（这里的文件是假的，评星会因读不到文件而提示，不改筛选）
        m.filterPanelOpen = false
        try press(18, "1")
        #expect(m.browseFilter.rating.mode == .any)
    }

    @Test("点已选中的那颗星 = 回到不限")
    func toggleOff() {
        // StarRow 点当前已亮的最后一颗传 0，面板把 0 当成不限
        let m = model(["a.jpg"], ratings: [3])
        m.setRatingCriterion(.stars(3))
        m.setRatingCriterion(.any)
        #expect(!m.browseFilter.rating.isActive)
    }

    // v0.7 VR 视频评星改变了 0.6 的表现，负责人 2026-12-07 同意：「只看视频」时点星和数字键照常选星级（VR-19）
    @Test("有星级条件时没有符合的视频就切不过去；「只看视频」时点星和数字键照常选星级（v0.7 VR-19）")
    func noRatingWithVideos() {
        let m = model(["a.jpg", "b.mov"], ratings: [3, 0])
        // 有星级条件时「视频」的数量是 0，切不过去（按钮置灰）
        m.setRatingCriterion(.stars(3))
        m.setFilter(.videos)
        #expect(m.filter != .videos)
        m.setRatingCriterion(.any)
        m.setFilter(.videos)
        #expect(m.filter == .videos)
        m.setRatingCriterion(.stars(4))
        m.filterPanelOpen = true
        m.filterDigit(2)
        #expect(m.browseFilter.rating.mode == .stars(2))
        #expect(m.items.isEmpty)                                       // b.mov 没打星
    }

    @Test("5 星的摘要写「5 星」，不写 ≥5")
    func fiveSummary() {
        let m = model(["a.jpg"], ratings: [5])
        m.setRatingCriterion(.stars(5))
        #expect(m.browseFilter.summaryParts == [String(localized: "5 星")])
    }

    @Test("面板开着时切换（方向键、滚轮、箭头按钮都走这里）先关面板")
    func navigationClosesPanel() {
        let m = model(["a.jpg", "b.jpg"], ratings: [0, 0])
        m.filterPanelOpen = true
        m.next()
        #expect(!m.filterPanelOpen)
        #expect(m.current?.name == "b.jpg")
    }
}

// MARK: - 标签筛选「没有颜色标签」（v0.8 SP7，spec SP-01 至 SP-17、SP-40 至 SP-42）

private func tagItem(_ name: String) -> MediaItem { item(name) }
private let grayTag = FinderTag(name: "灰色", color: .gray)
private let greenTag = FinderTag(name: "绿色", color: .green)
private let redTag = FinderTag(name: "红色", color: .red)

private func noColor(_ also: Set<TagKey> = []) -> BrowseFilter {
    var f = BrowseFilter()
    f.tags.noColorTag = true
    f.tags.selected = also
    return f
}

@Suite("标签筛选：没有颜色标签")
struct NoColorTagTests {
    // PRD 第 5 节 SP7：5 张里 2 张灰、1 张绿，选「没有颜色标签」→ 剩 2 张、写「符合 2 个」
    @Test("5 张里 2 灰 1 绿：选它后结果 2 张，胶囊数量 2（SP-05、SP-15 的例子）")
    func prdExample() {
        let items = ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"].map(tagItem)
        let tags: [URL: [FinderTag]] = [items[0].url: [grayTag], items[1].url: [grayTag], items[2].url: [greenTag]]
        let before = FilterFacets.compute(items: items, ratings: [:], tags: tags, type: .all, filter: BrowseFilter())
        #expect(before.noColorTagCount == 2)
        let after = FilterFacets.compute(items: items, ratings: [:], tags: tags, type: .all, filter: noColor())
        #expect(after.resultCount == 2)
        #expect(after.noColorTagCount == 2)       // 数量不看标签条件本身
        #expect(after.tagCounts[.color(.gray)] == 2 && after.tagCounts[.color(.green)] == 1)
    }

    @Test("颜色标签：七种颜色都算，不管名字（带颜色的自定义标签也算）；无色的自定义标签不算（SP-03）")
    func whatCounts() {
        let it = tagItem("a.jpg")
        let c = noColor().tags
        #expect(c.matches(ItemFacts(item: it, rating: nil, tags: [])))
        #expect(c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "书籍")])))
        #expect(c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "书籍"), FinderTag(name: "代码")])))
        #expect(!c.matches(ItemFacts(item: it, rating: nil, tags: [redTag])))
        #expect(!c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "Red", color: .red)])))
        #expect(!c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "代码", color: .blue)])))   // 带色的自定义标签
        #expect(!c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "Rouge", color: .red), FinderTag(name: "书籍")])))
        for color in TagColor.allCases {
            #expect(!c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "x", color: color)])))
        }
    }

    @Test("标签还没读出来的项按没有标签算（SP-16）；视频也算（SP-14）")
    func unreadAndVideo() {
        let photo = tagItem("a.jpg"), video = tagItem("b.mov")
        #expect(noColor().tags.matches(ItemFacts(item: photo, rating: nil, tags: nil)))
        let facets = FilterFacets.compute(items: [photo, video], ratings: [:], tags: [:], type: .all, filter: noColor())
        #expect(facets.resultCount == 2 && facets.noColorTagCount == 2)
        #expect(facets.typeCounts[.videos] == 1)
        let videos = FilterFacets.compute(items: [photo, video], ratings: [:], tags: [:], type: .videos, filter: noColor())
        #expect(videos.noColorTagCount == 1 && videos.resultCount == 1)
    }

    @Test("和红色一起选是「或」：没有颜色标签的加上带红色的（SP-08）")
    func orWithTags() {
        let items = ["a.jpg", "b.jpg", "c.jpg", "d.jpg"].map(tagItem)
        let tags: [URL: [FinderTag]] = [items[0].url: [redTag], items[1].url: [greenTag], items[2].url: [FinderTag(name: "书籍")]]
        let f = noColor([.color(.red)])
        let table = FactsTable.make(items: items, ratings: [:], tags: tags, protected: [])
        let result = table.facts.filter { f.matches($0) }.map(\.item.name)
        #expect(result == ["a.jpg", "c.jpg", "d.jpg"])
        let facets = FilterFacets.compute(table: table, type: .all, filter: f)
        #expect(facets.resultCount == 3)
        // failMask 和 matches 是同一个判断
        for (row, facts) in table.facts.enumerated() {
            #expect((f.failMask(facts, tagKeys: table.tagKeys[row]) == 0) == f.matches(facts))
        }
    }

    @Test("数量看其他分区条件：类型、星级、格式、保护（SP-05、SP-09）；星级等分区的数量也把它算进去")
    func otherPartitions() {
        let items = ["a.jpg", "b.jpg", "c.png", "d.jpg"].map(tagItem)
        let tags: [URL: [FinderTag]] = [items[3].url: [redTag]]
        let ratings: [URL: Int] = [items[0].url: 4, items[1].url: 2, items[2].url: 4, items[3].url: 4]
        var f = noColor()
        f.rating = RatingCriterion(mode: .stars(3))
        let facets = FilterFacets.compute(items: items, ratings: ratings, tags: tags, type: .all, filter: f)
        #expect(facets.resultCount == 2)                     // a、c
        #expect(facets.noColorTagCount == 2)                 // ≥3 星里没有颜色标签的：a、c（d 有红色）
        #expect(facets.exactCounts[2] == 1 && facets.exactCounts[4] == 2)   // 星级的数量按「没有颜色标签」算：b、a、c
        f.format.selected = [.jpeg]
        let jpeg = FilterFacets.compute(items: items, ratings: ratings, tags: tags, type: .all, filter: f)
        #expect(jpeg.noColorTagCount == 1 && jpeg.resultCount == 1)
        #expect(jpeg.formatCounts[.png] == 1)
    }

    @Test("文件夹里只有无色的自定义标签：数量等于全部项数；全部都有颜色标签：数量 0（SP-40、SP-41）")
    func edges() {
        let items = ["a.jpg", "b.jpg", "c.jpg"].map(tagItem)
        let onlyCustom = Dictionary(uniqueKeysWithValues: items.map { ($0.url, [FinderTag(name: "书籍")]) })
        #expect(FilterFacets.compute(items: items, ratings: [:], tags: onlyCustom, type: .all, filter: BrowseFilter()).noColorTagCount == 3)
        let allColored = Dictionary(uniqueKeysWithValues: items.map { ($0.url, [greenTag]) })
        let facets = FilterFacets.compute(items: items, ratings: [:], tags: allColored, type: .all, filter: BrowseFilter())
        #expect(facets.noColorTagCount == 0)
        #expect(FilterFacets.compute(items: items, ratings: [:], tags: allColored, type: .all, filter: noColor()).resultCount == 0)
    }

    @Test("选了它算选了 1 个；比较时算进去（清除、恢复、缓存不漏，SP-10、SP-13）")
    func countAndEquality() {
        var a = BrowseFilter()
        #expect(!a.isActive && a.tags.selectedCount == 0)
        a.tags.noColorTag = true
        #expect(a.isActive && a.tags.isActive && a.tags.selectedCount == 1 && a.activeKinds == 1)
        #expect(a != BrowseFilter())
        a.tags.selected = [.color(.red)]
        #expect(a.tags.selectedCount == 2 && a.activeKinds == 1)
    }

    @Test("摘要：只有它写「没有颜色标签」，和别的一起写「N 个标签」（N 含它）；条件列表的值写「没有颜色标签」（SP-11、SP-12）")
    func summary() {
        let title = String(localized: "没有颜色标签", comment: "筛选面板标签分区的胶囊、按钮摘要、条件列表（v0.8 SP-T01）")
        let only = noColor()
        #expect(only.summaryParts == [title])
        let s = FilterSummary.make(only, table: .empty)
        #expect(s.parts == [title] && s.buttonText == title)
        #expect(s.lines.first?.values == [title] && s.lines.first?.total == 1)
        #expect(s.writtenInFull)
        var both = noColor([.color(.red)])
        both.tags.names[.color(.red)] = "红色"
        let two = String(localized: "\(2) 个标签", comment: "筛选按钮摘要：选了几个标签（TX-F02）")
        #expect(both.summaryParts == [two])
        let s2 = FilterSummary.make(both, table: .empty)
        #expect(s2.parts == [two])
        #expect(s2.lines.first?.values == [title, "红色"] && s2.lines.first?.total == 2)
    }
}

@Suite("标签筛选：没有颜色标签（浏览模型）", .serialized)
@MainActor
struct NoColorTagModelTests {
    private func folder() throws -> URL {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "harbor_night.png", "river.mp4", "gears.gif"])
        try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["灰色\n1"])
        try writeTagAttribute(dir.appendingPathComponent("IMG_2034.jpg"), entries: ["灰色\n1"])
        try writeTagAttribute(dir.appendingPathComponent("harbor_night.png"), entries: ["绿色\n2"])
        try writeTagAttribute(dir.appendingPathComponent("gears.gif"), entries: ["书籍"])
        return dir
    }

    @Test("点一下选中、再点取消；结果和数量；清除筛选一并清掉、「恢复」能恢复；换文件夹清空（SP-07、SP-13、SP-15）")
    func toggleClearRestore() async throws {
        let dir = try folder()
        let m = try T5.model(dir)
        _ = await T5.waitFor { m.tagsLoaded }
        #expect(m.filterFacets.noColorTagCount == 2)        // river.mp4（视频）、gears.gif（只有无色标签）
        m.toggleNoColorTagFilter()
        #expect(Set(m.items.map(\.name)) == ["river.mp4", "gears.gif"])
        #expect(m.filterFacets.resultCount == 2)
        #expect(m.filterSummary.buttonText == String(localized: "没有颜色标签", comment: "筛选面板标签分区的胶囊、按钮摘要、条件列表（v0.8 SP-T01）"))
        m.clearFilterWithToast()
        #expect(!m.browseFilter.tags.noColorTag && m.items.count == 5)
        m.restoreClearedFilter()
        #expect(m.browseFilter.tags.noColorTag && m.items.count == 2)
        m.toggleNoColorTagFilter()
        #expect(!m.browseFilter.isActive && m.items.count == 5)
        m.toggleNoColorTagFilter()
        let other = try MetaFixtures.copy(["aurora.jpg"])
        m.apply(FolderScanner.Result(folder: other, items: try FolderScanner.scan(folder: other), initialIndex: 0,
                                     sidecars: SidecarIndex.scan(folder: other, media: [])))
        #expect(!m.browseFilter.isActive)
    }

    @Test("合成的一项按两个文件标签的合集算：RAW 灰、JPEG 没有 → 有颜色标签（SP-04）")
    func pairUnion() async throws {
        let dir = try pairTmpFolder("notag-pair", ["A.ARW", "A.JPG", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeTagAttribute(dir.appendingPathComponent("A.ARW"), entries: ["灰色\n1"])
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]))
        #expect(await T5.waitFor { m.tagsLoaded })
        #expect(m.items.count == 2)
        #expect(await T5.waitFor { m.filterFacets.noColorTagCount == 1 })
        m.toggleNoColorTagFilter()
        #expect(m.items.map(\.name) == ["B.JPG"])
    }

    @Test("生效时给当前这一张打上颜色标签：暂留，数量立即减 1（SP-15）")
    func stickyAfterTagging() async throws {
        let dir = try folder()
        let m = try T5.model(dir)
        _ = await T5.waitFor { m.tagsLoaded }
        m.toggleNoColorTagFilter()
        let cur = try #require(m.current)
        #expect(m.filterFacets.noColorTagCount == 2)
        m.toggleTag(.color(.gray), source: .menu)
        _ = await T5.waitFor { !m.tagWriteBusy }
        #expect(await T5.waitFor { m.filterFacets.noColorTagCount == 1 })
        #expect(m.current == cur)                   // 当前这一张暂留
        #expect(m.items.contains(cur))
    }
}
