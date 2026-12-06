import Foundation
import Testing
@testable import Yilan

// v0.7 C2：列表经过分组这一层（技术方案第四部分 3.5）。阶段 1 合成开关写死全关：
// 分组是空表，allItems 就是 allFiles，display* 就是按文件的三张表，列表和 0.6 完全一样

private struct ListRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let fakeFolder = URL(fileURLWithPath: "/tmp/yilan-list-test")

private func fake(_ name: String, size: Int64 = 100) -> MediaItem {
    let url = fakeFolder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: size,
                     modificationDate: Date(timeIntervalSince1970: 1_000_000))
}

private let pairingOn = PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true)

/// 临时文件夹：处处「看起来是一对」的文件（内容随便写，只扫描不解码）
private func pairLookingFolder() throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-list-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (i, name) in ["DSC_0001.JPG", "DSC_0001.NEF", "IMG_0002.HEIC", "IMG_0002.MOV", "IMG_0003.JPG", "clip.mp4"].enumerated() {
        try Data(repeating: UInt8(i), count: 100 + i).write(to: dir.appendingPathComponent(name))
    }
    return dir
}

@Suite("列表经过分组（C2）：开关全关时和 0.6 一样", .serialized)
@MainActor
struct ListModelTests {
    @Test("开关写死全关：分组是空表，allItems == allFiles，同名的 RAW + JPEG、HEIC + MOV 各自一项")
    func offMeansSixPointOh() throws {
        let dir = try pairLookingFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir)
        #expect(model.pairingSettings == .off)
        #expect(model.grouping == .empty && model.grouping.isEmpty)
        #expect(model.allFiles.count == 6)
        #expect(model.allItems == model.allFiles)
        #expect(model.items.map(\.name) == ["clip.mp4", "DSC_0001.JPG", "DSC_0001.NEF", "IMG_0002.HEIC", "IMG_0002.MOV", "IMG_0003.JPG"])
        for item in model.allFiles {
            #expect(model.entryBytes(item) == item.fileSize)
            #expect(model.shownItem(for: item) == item)
        }
    }

    @Test("开关全关：display* 就是按文件的三张表")
    func displayTablesEqualPerFileTables() throws {
        let dir = try pairLookingFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir)
        let jpg = try #require(model.allFiles.first { $0.name == "DSC_0001.JPG" })
        let raw = try #require(model.allFiles.first { $0.name == "DSC_0001.NEF" })
        model.ratings = [jpg.url: 2, raw.url: 5]
        model.tags = [raw.url: [FinderTag(name: "客户")]]
        model.protectedURLs = [raw.url]
        #expect(model.displayRatings == model.ratings)
        #expect(model.displayTags == model.tags)
        #expect(model.displayProtected == model.protectedURLs)
        #expect(model.displayRating(for: jpg) == 2 && model.displayRating(for: raw) == 5)
        #expect(model.displayTags(for: jpg) == nil)
    }

    @Test("replaceFiles：删掉一个文件后当前项不变、不重新加载；rebuildList 原地不动")
    func replaceAndRebuildKeepCurrent() throws {
        let dir = try pairLookingFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir, initial: 3)
        let current = try #require(model.current)
        #expect(current.name == "IMG_0002.HEIC")
        let serialBefore = model.itemsVersion
        model.replaceFiles(model.allFiles.filter { $0.name != "DSC_0001.NEF" }, showing: current)
        #expect(model.itemsVersion != serialBefore)
        #expect(model.current == current && model.currentIndex == 2)
        #expect(model.allItems == model.allFiles && model.allFiles.count == 5)
        model.rebuildList()
        #expect(model.current == current && model.currentIndex == 2)
        #expect(model.allItems.count == 5)
    }

    @Test("noteCreatedFile：新文件按名称插进去；reveal 时显示它，否则当前项不变")
    func noteCreated() throws {
        let dir = try pairLookingFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir, initial: 1)
        let current = try #require(model.current)
        let created = dir.appendingPathComponent("DSC_0001 编辑.JPG")
        try Data(count: 10).write(to: created)
        let fresh = try #require(FolderScanner.item(at: created))
        model.noteCreatedFile(fresh, reveal: false)
        #expect(model.current == current)
        #expect(model.allFiles.map(\.name) == FolderScanner.naturalSorted(model.allFiles).map(\.name))
        #expect(model.allFiles.contains(fresh))
        // 同一个文件再来一次（例如导出覆盖了同名）：不会出现两份
        model.noteCreatedFile(fresh, reveal: true)
        #expect(model.allFiles.filter { $0.url == fresh.url }.count == 1)
        #expect(model.current == fresh)
    }

    @Test("按名称二分插入 = 拼起来再按名称排序（随机文件名，固定种子）")
    func insertingByNameMatchesNaturalSort() {
        var rng = ListRandom(state: 7)
        let stems = ["IMG_1", "IMG_2", "IMG_10", "img_3", "IMG_1 编辑", "IMG_1 编辑 2", "a", "B", "照片", "DSC_0001", "dsc_0002"]
        let exts = ["JPG", "jpg", "NEF", "MOV", "HEIC", "png", "mp4"]
        for _ in 0..<300 {
            var names = Set<String>()
            for _ in 0..<Int.random(in: 0...20, using: &rng) {
                let name = stems.randomElement(using: &rng)! + "." + exts.randomElement(using: &rng)!
                if !names.contains(where: { $0.lowercased() == name.lowercased() }) { names.insert(name) }
            }
            let all = names.sorted().shuffled(using: &rng).map { fake($0) }
            let split = Int.random(in: 0...all.count, using: &rng)
            let existing = FolderScanner.naturalSorted(Array(all[..<split]))
            let added = Array(all[split...])
            #expect(BrowserModel.insertingByName(added, into: existing) == FolderScanner.naturalSorted(existing + added))
            #expect(BrowserModel.firstByName(added) == FolderScanner.naturalSorted(added).first)
        }
    }
}

@Suite("按项显示的星级、标签、锁定（C2，开关打开时的合并规则）")
struct ListDisplayTests {
    private let jpg = fake("DSC_0001.JPG"), raw = fake("DSC_0001.NEF")
    private let heic = fake("IMG_0002.HEIC"), mov = fake("IMG_0002.MOV")
    private let single = fake("IMG_0003.JPG")

    private var grouping: FileGrouping {
        FileGrouping.make(files: [jpg, raw, heic, mov, single], companionNames: [], settings: pairingOn, verified: [], rejected: [])
    }

    @Test("星级：RAW + JPEG 显示较高的（PR-148）；实况只看照片（PR-305）；都没读到时没有键")
    func ratings() {
        let g = grouping
        #expect(g.groups.count == 2 && !g.isEmpty)
        let table = [jpg.url: 2, raw.url: 4, heic.url: 1, mov.url: 5, single.url: 3]
        let shown = ListDisplay.ratings(table, grouping: g)
        #expect(shown[jpg.url] == 4 && shown[heic.url] == 1 && shown[single.url] == 3)
        // 按文件的值原样留着（关掉开关时各自显示）
        #expect(shown[raw.url] == 4 && shown[mov.url] == 5)
        #expect(ListDisplay.ratings([raw.url: 3], grouping: g)[jpg.url] == 3)
        #expect(ListDisplay.ratings([:], grouping: g)[jpg.url] == nil)
        let group = g.group(for: jpg)!
        #expect(ListDisplay.rating(of: group, in: table) == 4)
    }

    @Test("标签：两个文件的合集，显示文件的在前，按标签去重（PR-154、PR-155）")
    func tags() {
        let a = FinderTag(name: "客户"), b = FinderTag(name: "精选"), c = FinderTag(name: "待修")
        let table: [URL: [FinderTag]] = [jpg.url: [a, b], raw.url: [b, c], mov.url: [c]]
        let shown = ListDisplay.tags(table, grouping: grouping)
        #expect(shown[jpg.url] == [a, b, c])
        #expect(shown[heic.url] == [c])   // 实况也是两个文件的合集
        #expect(shown[raw.url] == [b, c])
        #expect(ListDisplay.tags([:], grouping: grouping)[jpg.url] == nil)
    }

    @Test("锁定：任何一个文件锁定，这一项就受保护（PR-206）")
    func protected() {
        let shown = ListDisplay.protected([raw.url, single.url], grouping: grouping)
        #expect(shown == [raw.url, jpg.url, single.url])
        #expect(ListDisplay.protected([heic.url], grouping: grouping) == [heic.url])
    }
}
