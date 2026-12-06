import Foundation
import Testing
@testable import Yilan

// v0.7 B2：排序的类型和 listSortOrder（技术方案第三部分 3.3.1、3.3.2）。这一步只有名称，列表和 0.6 一样

/// Foundation 也有一个 SortOrder：测试里两个模块都导入了，指明用一览的
private typealias SortOrder = Yilan.SortOrder

private let sortFolder = URL(fileURLWithPath: "/tmp/yilan-sort-test")

private func sortItem(_ name: String, modified: Double = 1_000) -> MediaItem {
    let url = sortFolder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                     modificationDate: Date(timeIntervalSince1970: modified))
}

@Suite("排序（B2）：只有名称")
struct SortOrderTests {
    @Test("名称升序原样返回（传进来的就是名称顺序，不做字符串比较）；降序整个反过来")
    func byName() {
        let names = ["img2.jpg", "img10.jpg", "IMG_1.ARW", "IMG_1.JPG", "z.mov"]
        let items = names.map { sortItem($0) }
        #expect(ItemSorter.sorted(items, by: .nameAscending, capture: [:]) == items)
        #expect(ItemSorter.sorted(items, by: SortOrder(key: .name, ascending: false), capture: [:]) == items.reversed())
        #expect(ItemSorter.sorted([], by: .nameAscending, capture: [:], zone: TimeZone(identifier: "Asia/Shanghai")!).isEmpty)
    }

    @Test("排序方式按字符串存：{\"key\":\"captureTime\",\"ascending\":true}；默认名称升序")
    func codable() throws {
        #expect(SortOrder() == .nameAscending && SortOrder().key == .name && SortOrder().ascending)
        let data = try JSONEncoder().encode(SortOrder(key: .captureTime, ascending: true))
        let back = try JSONDecoder().decode(SortOrder.self, from: data)
        #expect(back == SortOrder(key: .captureTime, ascending: true))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["key"] as? String == "captureTime" && object["ascending"] as? Bool == true)
        #expect(SortKey.allCases.map(\.rawValue) == ["name", "captureTime", "modified"])
    }
}

@Suite("排序（B2）：模型", .serialized)
@MainActor
struct SortModelB2Tests {
    private func model(_ names: [String]) -> BrowserModel {
        let (d, _) = T5.suite()
        let (r, _) = T5.suite()
        let m = BrowserModel(settings: AppSettings(defaults: d), recents: RecentFolders(defaults: r))
        m.apply(FolderScanner.Result(folder: sortFolder, items: names.map { sortItem($0) }, initialIndex: 0))
        m.ratingLoadTask?.cancel()
        return m
    }

    @Test("打开文件夹：列表按名称升序，和 allFiles 相同（0.6 的顺序）；listSortOrder 是名称升序")
    func openIsNameOrder() {
        let m = model(["a.jpg", "b10.jpg", "b2.jpg", "c.mov"])
        #expect(m.sortOrder == .nameAscending && m.sortHeldOrder == nil && m.listSortOrder == .nameAscending)
        #expect(m.allItems == m.allFiles)
        #expect(m.items.map(\.name) == m.allFiles.map(\.name))
    }

    @Test("列表只按 listSortOrder 排：暂时保持的顺序优先于用户选的；重排后当前项不变")
    func listUsesListSortOrder() {
        let m = model(["a.jpg", "b.jpg", "c.jpg"])
        m.select(1)
        m.sortOrder = SortOrder(key: .name, ascending: false)
        m.rebuildList()
        #expect(m.allItems.map(\.name) == ["c.jpg", "b.jpg", "a.jpg"])
        #expect(m.current?.name == "b.jpg")
        m.sortHeldOrder = .nameAscending
        #expect(m.listSortOrder == .nameAscending)
        m.rebuildList()
        #expect(m.allItems.map(\.name) == ["a.jpg", "b.jpg", "c.jpg"])
        #expect(m.current?.name == "b.jpg")
    }
}
