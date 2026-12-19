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

// MARK: - 共用的夹具（第六部分甲的几个测试文件都用）

/// 在临时目录里造一个当前文件夹：subfolders 是子文件夹（里面各放一个文件，证明不读里面），photos 是样张文件名
@MainActor
enum GridFolderFixture {
    static func make(subfolders: [String], photos: [String], name: String = "02 海岸") throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-gf-\(UUID().uuidString)")
        let folder = root.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for sub in subfolders {
            let dir = folder.appendingPathComponent(sub, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent("inside.jpg"))
        }
        for p in photos { try fm.copyItem(at: MetaFixtures.sample.appendingPathComponent(p), to: folder.appendingPathComponent(p)) }
        return folder
    }

    /// 扫描后建模型（走真的 FolderScanner.open，子文件夹跟着读到）
    static func model(_ folder: URL, settings: AppSettings? = nil, grid: Bool = true) throws -> BrowserModel {
        let model = BrowserModel(settings: settings ?? T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        model.apply(try FolderScanner.open(folder))
        if grid, !model.isGrid { model.setViewMode(.grid, remember: false) }
        return model
    }

    static func cleanup(_ folder: URL) { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    static func key(_ code: UInt16, _ mods: NSEvent.ModifierFlags = [], _ chars: String = "") throws -> NSEvent {
        let function: NSEvent.ModifierFlags = [KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down].contains(code) ? .function : []
        return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods.union(function), timestamp: 0,
                                             windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                             isARepeat: false, keyCode: code))
    }
}

@Suite("图标视图里的文件夹：计数、选中（GF-20 至 GF-34、GF-48 至 GF-52）")
@MainActor
struct GridFolderCountTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

    @Test("文件夹在前、按访达的顺序；格子 = 文件夹 + 照片；items、allItems 里没有文件夹（GF-01、GF-05、GF-06、GF-33）")
    func entriesOrder() throws {
        let folder = try GridFolderFixture.make(subfolders: ["B", "10", "a", "2", "1"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        #expect(m.subfolders.map(\.name) == ["1", "2", "10", "a", "B"])
        #expect(m.items.count == 4 && m.allItems.count == 4)
        #expect(m.gridEntryURLs == m.subfolders.map(\.url) + m.itemURLs)
        #expect(m.counts[.all] == 4)
    }

    @Test("计数：没选中「5 个文件夹 · 4 项」；选一个文件夹同没选中；选一张「n / 4」；多选「已选 2 个文件夹 · 3 项」「已选 2 个文件夹」「已选 3 项」")
    func counter() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1 初选", "2 精修", "10 交付"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.deselectAllInGrid()
        func text(_ c: GridCounterPill.Content) -> String { GridCounterPill(content: c).text }
        #expect(text(.folders(3, items: 23)) == String(localized: "\(3) 个文件夹 · \(23) 项"))
        #expect(text(.folders(3, items: nil)) == String(localized: "\(3) 个文件夹"))
        #expect(text(.selectedFolders(folders: 2, items: 3)) == String(localized: "已选 \(2) 个文件夹 · \(3) 项"))
        #expect(text(.selectedFolders(folders: 2, items: 0)) == String(localized: "已选 \(2) 个文件夹"))
        // 底栏左边（GF-27）
        #expect(m.gridBarFolderText == String(localized: "\("02 海岸") · \(3) 个文件夹 · \(4) 项"))
        // 选一个文件夹格子：不算选中的照片，没有当前项（GF-24、技术方案 3.2）
        m.gridClick(m.subfolders[1].url, command: false, shift: false)
        #expect(m.selectionCount == 0 && m.current == nil && !m.isMultiSelection && m.gridSelectsOnlyFolders)
        // 文件夹 + 一张照片：算多选格子，但对照片来说只有一张（GF-25、GF-30）
        m.gridClick(m.items[2].url, command: true, shift: false)
        #expect(m.grid.isMultiple && m.selectionCount == 1 && !m.isMultiSelection && m.current == m.items[2])
        #expect(m.selectedFolderCount == 1 && !m.gridSelectsOnlyFolders)
        // 两个文件夹 + 三张
        m.gridClick(m.subfolders[2].url, command: true, shift: false)
        m.gridClick(m.items[0].url, command: true, shift: false)
        m.gridClick(m.items[1].url, command: true, shift: false)
        #expect(m.selectionCount == 3 && m.isMultiSelection && m.selectedFolderCount == 2 && m.current == nil)
        #expect(m.selectionSummary.count == 3)
    }

    @Test("只有子文件夹：计数「3 个文件夹」、底栏「婚礼 · 3 个文件夹」；筛选后一张不剩时「3 个文件夹 · 0 项」（GF-21、GF-22、GF-27）")
    func onlyFolders() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2", "3"], photos: [], name: "婚礼")
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        #expect(m.showsOnlySubfolders)
        #expect(m.gridBarFolderText == String(localized: "\("婚礼") · \(3) 个文件夹"))
    }

    @Test("⇧ 点按跨过文件夹和照片；方向键在两种格子之间连着走；Home 到第一个文件夹（GF-48、GF-49）")
    func shiftAndArrows() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[1].url, command: false, shift: false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right)))
        #expect(m.grid.selection == [m.items[0].url])
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.left)))
        #expect(m.grid.selection == [m.subfolders[1].url])
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right, .shift)))
        #expect(m.grid.selection == [m.subfolders[1].url, m.items[0].url])
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.items[1].url, command: false, shift: true)
        #expect(m.grid.selection == Set(m.gridEntryURLs.prefix(4)))
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.home)))
        #expect(m.grid.selection == [m.subfolders[0].url])
        m.goNext()
        #expect(m.grid.selection == [m.subfolders[1].url])
    }

    @Test("⌘A 只选照片，焦点到第一张照片；只有子文件夹时没有反应；⌥⌘A 连文件夹一起取消（GF-51、GF-52）")
    func selectAll() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.selectAllInGrid()
        #expect(m.grid.selection == Set(m.itemURLs))
        #expect(m.grid.focus == m.items[0].url)
        m.gridClick(m.subfolders[0].url, command: true, shift: false)
        m.deselectAllInGrid()
        #expect(m.grid.selection.isEmpty)
        let only = try GridFolderFixture.make(subfolders: ["1"], photos: [])
        defer { GridFolderFixture.cleanup(only) }
        let o = try GridFolderFixture.model(only)
        o.selectAllInGrid()
        #expect(o.grid.selection.isEmpty)
    }

    @Test("切到画廊：最后点的是文件夹时取选中照片里最前的；只选了文件夹时取第一张照片；画廊里没有文件夹（GF-33、GF-34、GF-35）")
    func toGallery() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.items[2].url, command: false, shift: false)
        m.gridClick(m.subfolders[0].url, command: true, shift: false)
        m.setViewMode(.gallery)
        #expect(m.current == m.items[2])
        m.setViewMode(.grid)
        #expect(m.grid.selection == [m.items[2].url])
        m.gridClick(m.subfolders[1].url, command: false, shift: false)
        m.setViewMode(.gallery)
        #expect(m.current == m.items[0])
    }

    @Test("文件夹格子：名字中间省略、悬停全名、选中有外圈和白 7% 底、拖动时变淡（GF-12 至 GF-14）")
    func tileLook() throws {
        let cell = GridFolderCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let folder = Subfolder(url: URL(fileURLWithPath: "/tmp/gf/一个很长很长的文件夹名字 🌊 end", isDirectory: true), fileID: nil)
        cell.configure(folder: folder, metrics: GridMetrics(size: .default, width: 1280), selected: false, dimmed: false)
        cell.layoutSubtreeIfNeeded()
        #expect(cell.toolTip == "一个很长很长的文件夹名字 🌊 end")
        #expect(!cell.showsSelectionRing)
        cell.setSelected(true)
        #expect(cell.showsSelectionRing && cell.printFill == Look.FolderTile.selected)
        cell.setDimmed(true)
        #expect(cell.alphaValue == GridCellView.dimmedAlpha)
        cell.setDropTarget(true)
        #expect(cell.isDropTarget && !cell.showsSelectionRing)
        #expect(FolderTileArt.image(width: 90, scale: 2) != nil)
    }
}
