import Foundation
import Testing
@testable import Yilan

// v0.7 B5：拍摄信息的五个分区、「暂时不起作用」、数量（技术方案第三部分 3.2.2 至 3.2.4、第 7 节）

let captureFilterFolder = URL(fileURLWithPath: "/tmp/yilan-capture-filter")

func cfItem(_ name: String) -> MediaItem {
    let url = captureFilterFolder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                     modificationDate: Date(timeIntervalSince1970: 1_000))
}

/// day：从 1970-01-01 起第几天（当地日期）
func cfRecord(camera: String? = nil, make: String? = nil, lens: String? = nil, focal: Double? = nil,
              day: Int? = nil, w: Int? = nil, h: Int? = nil) -> CaptureRecord {
    CaptureRecord(wallClock: day.map { Double($0) * 86_400 + 3_600 }, make: make, camera: camera, lens: lens,
                  focalLength: focal, displayWidth: w, displayHeight: h)
}

@Suite("拍摄信息筛选：纯函数（B5）")
struct CaptureFilterTests {
    @Test("FL-54、FL-55：焦段含下限不含上限，先四舍五入；0 和负数无记录")
    func focalBands() {
        #expect(FocalBand.of(35) == .normal && FocalBand.of(70) == .tele && FocalBand.of(200) == .superTele)
        #expect(FocalBand.of(23.4) == .ultraWide && FocalBand.of(23.5) == .wide)
        #expect(FocalBand.of(34.6) == .normal && FocalBand.of(199.5) == .superTele && FocalBand.of(199.4) == .tele)
        #expect(FocalBand.of(0) == nil && FocalBand.of(-5) == nil && FocalBand.of(nil) == nil)
    }

    @Test("FL-64：1.05 倍以内算方；宽高读不出的没有方向（FL-45）")
    func orientation() {
        #expect(Orientation.of(width: 1000, height: 1040) == .square)
        #expect(Orientation.of(width: 1000, height: 1060) == .portrait)
        #expect(Orientation.of(width: 1060, height: 1000) == .landscape)
        #expect(Orientation.of(width: nil, height: 10) == nil && Orientation.of(width: 0, height: 10) == nil)
    }

    private func table(_ rows: [(String, CaptureRecord?)]) -> FactsTable {
        let items = rows.map { cfItem($0.0) }
        var capture: [URL: CaptureRecord] = [:]
        for (item, row) in zip(items, rows) { capture[item.url] = row.1 }
        return FactsTable.make(items: items, ratings: [:], tags: [:], protected: [], capture: capture)
    }

    @Test("FL-10：相机名只差大小写和首尾空格算同一个，显示名取文件最多的写法；短名去掉厂商（FL-66）")
    func cameraNames() {
        let t = table([("a.jpg", cfRecord(camera: "Sony α7 IV", make: "Sony")), ("b.jpg", cfRecord(camera: "sony α7 iv ", make: "Sony")),
                       ("c.jpg", cfRecord(camera: "Sony α7 IV", make: "Sony")), ("d.jpg", cfRecord(camera: "iPhone 16 Pro", make: "Apple"))])
        #expect(t.cameraNames == ["Sony α7 IV", "iPhone 16 Pro"])
        #expect(t.cameraShortNames == ["α7 IV", "iPhone 16 Pro"])
        #expect(t.facts.map(\.shot.camera) == [0, 0, 0, 1])
        #expect(t.available[.all]?.cameras == [0: 3, 1: 1])
    }

    @Test("FL-37、FL-39、FL-106：分区按当前类型下的种类数出现；视频下没有镜头、焦距（FL-120）")
    func partitionsFollowType() {
        let t = table([("a.jpg", cfRecord(camera: "A", lens: "L1", focal: 50, day: 10, w: 30, h: 20)),
                       ("b.jpg", cfRecord(camera: "A", lens: "L2", focal: 300, day: 11, w: 20, h: 30)),
                       ("c.mov", cfRecord(camera: "B", day: 11, w: 30, h: 20)),
                       ("d.mov", cfRecord(camera: "C", day: 12, w: 30, h: 20))])
        let all = t.available[.all]!, images = t.available[.images]!, videos = t.available[.videos]!
        #expect(all.lensKinds == 3 && all.bandKinds == 3)            // 两支镜头 + 视频的无记录
        #expect(images.cameraKinds == 1 && images.lensKinds == 2)    // 图片下只有一台相机：相机分区不出现
        #expect(videos.lensKinds == 1 && videos.bandKinds == 1)      // 视频下镜头、焦距只有无记录
        #expect(videos.cameraKinds == 2 && Set(videos.cameras.keys) == [t.cameraIDs["b"]!, t.cameraIDs["c"]!])
        #expect(all.orientationKinds == 2 && videos.orientationKinds == 1)
        let empty = table([("x.png", nil)]).available[.all]!
        #expect(empty.dayKinds == 1 && empty.cameraKinds == 1 && empty.orientationKinds == 0)
    }

    @Test("FL-41 至 FL-45：选「无记录」只剩没有这一项的；选了别的值时没记录的不在结果里")
    func noInfoOption() {
        let t = table([("a.jpg", cfRecord(camera: "A")), ("b.png", cfRecord()), ("c.png", nil)])
        var f = BrowseFilter()
        f.camera.none = true
        let c = f.compiled(in: t)
        #expect(t.facts.map { c.failMask($0, tagKeys: []) == 0 } == [false, true, true])
        let facets = FilterFacets.compute(table: t, type: .all, chosen: f)
        #expect(facets.noCameraCount == 2 && facets.cameraCounts == [0: 1] && facets.resultCount == 2)
        f.camera = NameCriterion(names: ["a"])
        #expect(FilterFacets.compute(table: t, type: .all, chosen: f).resultCount == 1)
        // 方向没有无记录：宽高读不出的不在结果里
        var o = BrowseFilter()
        o.orientation.selected = [.landscape, .portrait, .square]
        #expect(FilterFacets.compute(table: t, type: .all, chosen: o).resultCount == 0)
    }

    @Test("FL-121 至 FL-127、FL-129：effective 去掉当前类型下没有、别的类型下有的值")
    func dormantValues() {
        let t = table([("a.jpg", cfRecord(camera: "A", focal: 300, day: 10)), ("b.jpg", cfRecord(camera: "A", focal: 50, day: 10)),
                       ("c.mov", cfRecord(camera: "B", day: 11))])
        var f = BrowseFilter()
        f.focal.bands = [.superTele]
        f.camera.names = ["b", "gone"]               // gone：哪个类型下都没有 → 照常生效（FL-127）
        f.captureDay.days = [10, 11]
        f.format.selected = [.mov, .jpeg]
        let v = f.effective(for: .videos, in: t)
        #expect(v.focal.bands.isEmpty)               // 长焦只有图片有：暂时不起作用（FL-122）
        #expect(v.camera.names == ["b", "gone"])
        #expect(v.captureDay.days == [10, 11])       // 日期保留完整范围（VA5-04）
        #expect(v.format.selected == [.mov])         // 0.6 的格式胶囊也一样（FL-129）
        #expect(f.effective(for: .all, in: t) == f)
        let i = f.effective(for: .images, in: t)
        #expect(i.camera.names == ["gone"] && i.format.selected == [.jpeg] && i.focal.bands == [.superTele])
        // 视频下的无记录：焦距的无记录只有视频有，在图片下暂时不起作用
        var n = BrowseFilter()
        n.focal.none = true
        #expect(!n.effective(for: .images, in: t).focal.none && n.effective(for: .videos, in: t).focal.none)
    }

    @Test("FL-34：一趟算出的数量和逐分区朴素算法相同（随机 1,000 项、随机条件、三个类型，含暂时不起作用）")
    func onePassCountsMatchReference() {
        var rng = SystemRandomNumberGenerator()
        let cams = ["A", "B", "c ", "C"], lenses = ["L1", "L2", "L3"], exts = ["jpg", "ARW", "mov", "png"]
        var rows: [(String, CaptureRecord?)] = []
        for i in 0..<1000 {
            let ext = exts.randomElement(using: &rng)!
            let r: CaptureRecord? = Int.random(in: 0..<8, using: &rng) == 0 ? nil :
                cfRecord(camera: Bool.random(using: &rng) ? cams.randomElement(using: &rng) : nil,
                         lens: ext == "mov" ? nil : lenses.randomElement(using: &rng),
                         focal: ext == "mov" ? nil : [nil, 20, 30, 50, 100, 400].randomElement(using: &rng)!,
                         day: [nil, 1, 2, 3].randomElement(using: &rng)!,
                         w: [nil, 30, 20, 100].randomElement(using: &rng)!, h: [nil, 20, 30, 102].randomElement(using: &rng)!)
            rows.append(("f\(i).\(ext)", r))
        }
        let t = table(rows)
        for _ in 0..<40 {
            var f = BrowseFilter()
            if Bool.random(using: &rng) { f.captureDay.days = Set([1, 2, 3, 9].filter { _ in Bool.random(using: &rng) }) }
            f.captureDay.none = Int.random(in: 0..<3, using: &rng) == 0
            if Bool.random(using: &rng) { f.camera.names = Set(["a", "b", "c"].filter { _ in Bool.random(using: &rng) }) }
            f.lens.none = Int.random(in: 0..<3, using: &rng) == 0
            if Bool.random(using: &rng) { f.focal.bands = Set(FocalBand.allCases.filter { _ in Bool.random(using: &rng) }) }
            if Bool.random(using: &rng) { f.orientation.selected = Set(Orientation.allCases.filter { _ in Bool.random(using: &rng) }) }
            if Bool.random(using: &rng) { f.format.selected = [.mov, .raw] }
            for type in MediaFilter.allCases {
                let mine = FilterFacets.compute(table: t, type: type, chosen: f)
                let e = f.effective(for: type, in: t)
                let inType = t.facts.filter { type.includes($0.item) }
                func count(_ g: BrowseFilter, _ pick: (ItemFacts) -> Bool) -> Int { inType.filter { g.matches($0) && pick($0) }.count }
                #expect(mine.resultCount == count(e) { _ in true })
                var noDay = e; noDay.captureDay = DayCriterion()
                for d in Int32(1)...3 { #expect((mine.dayCounts[d] ?? 0) == count(noDay) { $0.shot.day == d }) }
                #expect(mine.noDayCount == count(noDay) { $0.shot.day == nil })
                var noCam = e; noCam.camera = NameCriterion()
                for (id, _) in t.cameraNames.enumerated() {
                    #expect((mine.cameraCounts[Int16(id)] ?? 0) == count(noCam) { $0.shot.camera == Int16(id) })
                }
                var noBand = e; noBand.focal = FocalCriterion()
                for b in FocalBand.allCases { #expect((mine.bandCounts[b] ?? 0) == count(noBand) { $0.shot.band == b }) }
                var noOri = e; noOri.orientation = OrientationCriterion()
                for o in Orientation.allCases { #expect((mine.orientationCounts[o] ?? 0) == count(noOri) { $0.shot.orientation == o }) }
                #expect(mine.baseCount == inType.count)
                // 类型切换上的数字：每个类型用自己的 effective
                for kind in [MediaFilter.images, .videos] {
                    let ek = f.effective(for: kind, in: t)
                    #expect(mine.typeCounts[kind] == t.facts.filter { kind.includes($0.item) && ek.matches($0) }.count)
                }
            }
        }
    }

    @Test("FL-33、FL-8：和星级、格式一起用是「同时满足」")
    func combinesWithExistingCriteria() {
        let items = ["a.jpg", "b.jpg", "c.jpg"].map(cfItem)
        let capture = [items[0].url: cfRecord(focal: 300), items[1].url: cfRecord(focal: 300), items[2].url: cfRecord(focal: 50)]
        let t = FactsTable.make(items: items, ratings: [items[0].url: 4, items[1].url: 2, items[2].url: 5], tags: [:],
                                protected: [], capture: capture)
        var f = BrowseFilter()
        f.focal.bands = [.superTele]
        f.rating.mode = .stars(4)
        let facets = FilterFacets.compute(table: t, type: .all, chosen: f)
        #expect(facets.resultCount == 1)
        #expect(facets.bandCounts == [.superTele: 1, .normal: 1])   // 星级条件下的焦段数量
        #expect(facets.exactCounts[2] == 1 && facets.exactCounts[4] == 1)   // 焦距条件下的星级数量
    }

    // 阶段 5 设计稿对照（画板 416、417、419）：FL-32 展开分区后滚到哪
    @Test("FL-32：露得全的分区滚最少的量整个露出来；比可见区高的让那一行贴顶；已经看得见的不滚；不滚出内容")
    func expandScrollTarget() {
        // 可见 420、内容 470：镜头分区 286…438 露不全，往下滚 18
        #expect(FilterScroll.target(frame: CGRect(x: 0, y: 286, width: 304, height: 152), offset: 0, viewport: 420, contentHeight: 470) == 18)
        // 已经整个看得见：不滚
        #expect(FilterScroll.target(frame: CGRect(x: 0, y: 100, width: 304, height: 152), offset: 0, viewport: 420, contentHeight: 470) == nil)
        // 比可见区高（拍摄日期 30 天）：那一行贴着顶
        #expect(FilterScroll.target(frame: CGRect(x: 0, y: 250, width: 304, height: 600), offset: 0, viewport: 420, contentHeight: 900) == 250)
        // 上面被滚出去了一截：滚回到它的顶
        #expect(FilterScroll.target(frame: CGRect(x: 0, y: 40, width: 304, height: 100), offset: 80, viewport: 420, contentHeight: 900) == 40)
        // 不超过内容底：最多滚到 内容高 − 可见高
        #expect(FilterScroll.target(frame: CGRect(x: 0, y: 400, width: 304, height: 300), offset: 0, viewport: 420, contentHeight: 500) == 80)
    }
}
