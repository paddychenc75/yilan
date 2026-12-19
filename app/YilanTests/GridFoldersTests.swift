import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分：图标视图里的文件夹格子——计数、选择、索引换算（FT25、FT26，PRD 决定 ②③⑥，技术方案 3.2、3.3、8.1）。
// 第 0 步先放“selectedItems 捷径”的修复、GridEntries 的换算、新字符串的英文单复数；其余由甲补

private func photo(_ name: String, in folder: URL = URL(fileURLWithPath: "/tmp/gf")) -> MediaItem {
    let url = folder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1, modificationDate: .distantPast)
}

private func subfolder(_ name: String, in folder: URL = URL(fileURLWithPath: "/tmp/gf")) -> Subfolder {
    Subfolder(url: folder.appendingPathComponent(name, isDirectory: true), fileID: nil)
}

private let names = ["aurora.jpg", "harbor_night.png", "IMG_2031.heic", "IMG_2034.jpg", "IMG_2035.heic", "IMG_2052.jpg", "river.mp4"]

@Suite("图标视图里的文件夹：选中的照片")
struct GridFolderSelectionTests {
    @Test("选中集合里混着文件夹：3 个文件夹 + 23 张里选 20 张，选中的照片是 20 张，不当成全选（技术方案 3.2、第 5 节）")
    func shortcutNotFooledByFolders() {
        let all = (0..<23).map { photo(String(format: "IMG_%04d.jpg", $0)) }
        let folders = ["1", "2", "10"].map { subfolder($0).url }
        let selection = Set(all.prefix(20).map(\.url) + folders)
        #expect(selection.count == all.count)   // 以前的捷径就是被这个骗了
        let picked = BrowserModel.selectedInOrder(all, selection)
        #expect(picked.count == 20)
        #expect(picked == Array(all.prefix(20)))
    }

    @Test("全选、什么都没选、选了几张：结果和以前一样，按列表顺序")
    func unchangedCases() {
        let all = (0..<5).map { photo("p\($0).jpg") }
        #expect(BrowserModel.selectedInOrder(all, Set(all.map(\.url))) == all)
        #expect(BrowserModel.selectedInOrder(all, []) == [])
        #expect(BrowserModel.selectedInOrder(all, [all[3].url, all[1].url]) == [all[1], all[3]])
    }

    @Test("模型里：选中数等于照片数但混着别的 URL 时，selectedItems、多选汇总、⌫ 的确认框都只算真正选中的照片")
    @MainActor
    func modelSelectedItems() throws {
        let folder = try MetaFixtures.copy(names)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        let items = try FolderScanner.scan(folder: folder)
        model.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: 0, sidecars: SidecarIndex.scan(folder: folder, media: items)))
        model.setViewMode(.grid)
        #expect(model.items.count == 7)
        let chosen = Array(model.items.prefix(4))
        let fakeFolders = ["01 选片", "02 精修", "03 交付"].map { folder.appendingPathComponent($0, isDirectory: true) }
        model.grid = GridSelectionState(selection: Set(chosen.map(\.url) + fakeFolders), focus: chosen[0].url,
                                        anchor: chosen[0].url, lastClicked: chosen[0].url)
        #expect(model.grid.selection.count == model.items.count)
        #expect(model.selectedItems == chosen)
        #expect(model.selectionSummary.count == 4)
        model.requestBatchDelete()
        let request = try #require(model.pendingBatchDelete)
        #expect(request.items.count == 4 && request.scope == BatchDeleteRequest.Scope.some)
        model.cancelBatchDelete()
    }
}

@Suite("图标视图里的文件夹：格子和照片的位置换算")
struct GridEntriesTests {
    @Test("文件夹在前、照片在后：第 4 格是第 1 张照片（技术方案第 5 节“索引换算错”）")
    func mapping() {
        let folders = ["1", "2", "10"].map { subfolder($0) }
        let items = ["a.jpg", "b.jpg"].map { photo($0) }
        let e = GridEntries(folders: folders, items: items)
        #expect(e.count == 5)
        #expect(e.entry(at: 0) == .folder(folders[0]))
        #expect(e.entry(at: 3) == .item(items[0]))
        #expect(e.entry(at: 5) == nil && e.entry(at: -1) == nil)
        #expect(e.itemIndex(forEntry: 3) == 0 && e.itemIndex(forEntry: 2) == nil && e.itemIndex(forEntry: 5) == nil)
        #expect(e.entryIndex(forItem: 1) == 4 && e.entryIndex(forItem: 2) == nil)
        #expect(e.index(of: folders[2].url) == 2 && e.index(of: items[1].url) == 4)
        #expect(e.urls == folders.map(\.url) + items.map(\.url))
    }

    @Test("第 0 步：没有子文件夹，图标视图的格子就是照片列表")
    @MainActor
    func emptySubfolders() throws {
        let folder = try MetaFixtures.copy(names)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        #expect(model.subfolders.isEmpty)
        #expect(model.gridEntries.items == model.items && model.gridEntryURLs == model.itemURLs)
    }
}

@Suite("图标视图里的文件夹：英文的单复数（GF-T01 至 GF-T06）")
struct GridFolderStringTests {
    private func en(_ key: String, _ args: CVarArg...) throws -> String {
        let bundle = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: Locale(identifier: "en"), arguments: args)
    }

    @Test("文件夹数、项数各自分单复数")
    func plurals() throws {
        #expect(try en("%lld 个文件夹 · %lld 项", 1, 1) == "1 folder · 1 item")
        #expect(try en("%lld 个文件夹 · %lld 项", 3, 23) == "3 folders · 23 items")
        #expect(try en("%lld 个文件夹", 1) == "1 folder")
        #expect(try en("%lld 个文件夹", 3) == "3 folders")
        #expect(try en("已选 %lld 个文件夹 · %lld 项", 2, 3) == "2 folders · 3 items selected")
        #expect(try en("已选 %lld 个文件夹 · %lld 项", 1, 1) == "1 folder · 1 item selected")
        #expect(try en("已选 %lld 个文件夹", 2) == "2 folders selected")
        #expect(try en("%@ · %lld 个文件夹 · %lld 项", "02 Coast", 3, 23) == "02 Coast · 3 folders · 23 items")
        #expect(try en("%@ · %lld 个文件夹", "Wedding", 1) == "Wedding · 1 folder")
        #expect(try en("已把“%@”加入个人收藏", "1 初选") == "Added “1 初选” to Favorites")
    }
}
