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
    @Test("目录与照片在本地同一天同组，跨月年用同一日历，自动时缺添加日才用创建日，未知日期置后")
    func sharedCalendar() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let midnight = try #require(CaptureReader.wallClock(exif: "2026:01:01 00:00:00", subsec: nil))
        let when = Date(timeIntervalSince1970: midnight - 8 * 3600)
        var dirs = ["2", "3", "4", "5", "6"].map { subfolder($0) }
        dirs[0].addedDate = when
        dirs[0].creationDate = when.addingTimeInterval(55 * 86_400)
        dirs[1].addedDate = when.addingTimeInterval(-1)
        dirs[2].creationDate = when.addingTimeInterval(10 * 86_400)
        dirs[3].creationDate = when.addingTimeInterval(33 * 86_400)
        let files = ["1.jpg", "10.mp4", "12.jpg"].map { photo($0) }
        let records = [files[0].url: CaptureRecord(wallClock: midnight + 1),
                       files[1].url: CaptureRecord(wallClock: midnight + 12)]
        func snapshot(_ grouping: DateGrouping, descending: Bool = true) -> GridEntries {
            GridEntries(folders: dirs, items: files, rule: GroupRule(unit: grouping, newestFirst: descending),
                        capture: records, zone: zone)
        }
        let day = snapshot(.day)
        #expect(day.groups.map(\.range) == [0..<1, 1..<2, 2..<5, 5..<6, 6..<8])
        #expect(day.urls == [dirs[3].url, dirs[2].url, files[0].url, dirs[0].url,
                             files[1].url, dirs[1].url, dirs[4].url, files[2].url])
        #expect(day.groups.last?.title == String(localized: "日期未知"))
        #expect(snapshot(.day, descending: false).urls.first == dirs[1].url)
        #expect(snapshot(.day, descending: false).groups.last?.range == 6..<8)
        #expect(snapshot(.month).groups.map(\.range) == [0..<1, 1..<5, 5..<6, 6..<8])
        #expect(snapshot(.year).groups.map(\.range) == [0..<5, 5..<6, 6..<8])
        for i in 0..<day.count {
            let url = try #require(day.entry(at: i)?.url)
            #expect(day.urls[i] == url && day.index(of: url) == i)
            if let j = day.itemIndex(forEntry: i) {
                #expect(day.entryIndex(forItem: j) == i && files[j].url == url)
            } else {
                #expect(dirs.contains { $0.url == url })
            }
        }
        #expect(day.entry(at: -1) == nil && day.itemIndex(forEntry: day.count) == nil)
        #expect(day.entryIndex(forItem: files.count) == nil)
        let plain = snapshot(.none)
        #expect(plain.groups.isEmpty && plain.urls == dirs.map(\.url) + files.map(\.url))
    }

    @Test("排序只管组内先后，不改变分组，拍摄口径目录用创建日，星级视为未评，同值按自然名称升序")
    func sortWithinSharedGroup() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        let noon = Date(timeIntervalSince1970: 43_200)
        var early = subfolder("10"), late = subfolder("2")
        early.addedDate = noon
        late.addedDate = noon
        early.creationDate = noon
        early.modificationDate = noon.addingTimeInterval(200_000)
        late.creationDate = noon.addingTimeInterval(5)
        late.modificationDate = noon
        let media = MediaItem(url: photo("5.jpg").url, format: photo("5.jpg").format,
                              fileSize: 1, modificationDate: noon.addingTimeInterval(500))
        func sorted(_ key: SortKey, _ ascending: Bool, stars: Int = 0) -> [String] {
            let grid = GridEntries(folders: [late, early], items: [media], rule: GroupRule(unit: .day),
                                   capture: [media.url: CaptureRecord(wallClock: 43_201)],
                                   sort: ItemSortOrder(key: key, ascending: ascending),
                                   ratings: [media.url: stars], zone: zone)
            #expect(grid.groups.map(\.range) == [0..<3])
            return grid.urls.map(\.lastPathComponent)
        }
        #expect(sorted(.name, true) == ["2", "5.jpg", "10"])
        #expect(sorted(.name, false) == ["10", "5.jpg", "2"])
        #expect(sorted(.captureTime, true) == ["10", "5.jpg", "2"])
        #expect(sorted(.modified, false) == ["10", "5.jpg", "2"])
        #expect(sorted(.rating, false, stars: 4) == ["5.jpg", "2", "10"])
        #expect(sorted(.rating, false) == ["2", "5.jpg", "10"])
    }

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

    @Test("VA4-12、13、19：上下和翻页按日期组的实际行移动，短行不跳组，目录与照片共同参与单组全选")
    func groupedNavigation() throws {
        let folder = try GridFolderFixture.make(subfolders: ["甲", "乙"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let metrics = GridMetrics(size: .default, width: 1280)
        try #require(metrics.columns > 2)
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let later = day.addingTimeInterval(2 * 86400)
        var dirs = m.subfolders
        dirs[0].addedDate = later
        dirs[1].addedDate = day
        m.subfolders = dirs
        for (i, offset) in [2, 1, 0, -1].enumerated() {
            let clock = CaptureReader.wallClock(of: day.addingTimeInterval(Double(offset * 86_400)))
            m.captureRecords[m.items[i].url] = CaptureRecord(wallClock: clock)
        }
        m.applyDateGrouping(.day)
        let groups = m.gridEntries.groups
        try #require(groups.map(\.range) == [0..<2, 2..<3, 3..<5, 5..<6])
        let coordinator = GridCollection.Coordinator(model: m)
        defer { coordinator.detach() }
        coordinator.layout.dated = GridDateLayout(metrics: metrics, groups: groups)
        m.gridGeometry = coordinator
        m.gridColumns = metrics.columns
        m.gridVisibleRows = 2
        let urls = m.gridEntryURLs
        try #require(urls.count == 6)
        m.gridClick(urls[1], command: false, shift: false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.down, .shift)))
        #expect(m.grid.focus == urls[2] && m.grid.selection == Set(urls[1...2]))
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.down)))
        #expect(m.grid.focus == urls[3])
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right)))
        #expect(m.grid.focus == urls[4])
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.up)))
        #expect(m.grid.focus == urls[2])
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.pageDown)))
        #expect(m.grid.focus == urls[5])
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.pageUp)))
        #expect(m.grid.focus == urls[2] && m.grid.selection == Set(urls[1...2]))
        let tuesday = Set(urls[groups[2].range])
        #expect(tuesday.contains(dirs[1].url))
        m.changeVisiblePicks(tuesday)
        #expect(m.grid.selection == Set(urls[1...4]))
        m.changeVisiblePicks(tuesday)
        #expect(m.grid.selection == Set(urls[1...2]))
    }

    @Test("只有目录也可按日分组、跳转、全选和反选，移除焦点按旧网格找邻居，不读取后代")
    func directoriesOnly() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2", "3"], photos: [])
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        #expect(m.showsOnlySubfolders && m.isGrid && m.items.isEmpty)
        var dirs = m.subfolders
        try #require(dirs.count == 3)
        for i in dirs.indices {
            let attrs = try dirs[i].url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            #expect(dirs[i].creationDate == attrs.creationDate && dirs[i].modificationDate == attrs.contentModificationDate)
        }
        let now = Date()
        dirs[0].addedDate = now
        dirs[1].addedDate = now.addingTimeInterval(-3 * 86_400)
        dirs[2].addedDate = now
        m.subfolders = dirs
        m.applyDateGrouping(.day)
        #expect(m.gridEntries.groups.map(\.range) == [0..<2, 2..<3])
        #expect(m.gridEntryURLs == [dirs[0].url, dirs[2].url, dirs[1].url])
        m.jumpToDate(dirs[1].url)
        #expect(m.grid.focus == dirs[1].url && m.grid.selection.isEmpty)
        let first = Set(m.gridEntryURLs.prefix(2))
        m.changeVisiblePicks(first)
        #expect(m.grid.selection == first && m.selectedItems.isEmpty)
        m.changeVisiblePicks(Set(m.visiblePickURLs), invert: true)
        #expect(m.grid.selection == [dirs[1].url])
        let menu = try #require(m.gridBlankMenuEntries().first)
        try #require(menu.enabled)
        menu.run?()
        #expect(m.visiblePickCount == 3 && m.pickedVisibleCount == 3)
        #expect(m.gridSelectsOnlyFolders && !m.canStartPresentation && m.selectedItems.isEmpty)
        #expect(m.handleKey(try T5.key(0, "a", [.command, .option])))
        #expect(m.grid.selection.isEmpty)
        #expect(m.handleKey(try T5.key(0, "a", .command)))
        #expect(m.grid.selection == Set(m.gridEntryURLs))
        m.cancelVisibleSelection()
        m.applySort(.init(key: .name, ascending: false))
        #expect(m.gridEntryURLs == [dirs[2].url, dirs[0].url, dirs[1].url])
        m.gridClick(dirs[2].url, command: false, shift: false)
        m.syncSubfolders(Array(dirs.prefix(2)))
        #expect(m.grid.focus == dirs[0].url)
        m.endPicking()
        m.applyDateGrouping(.none)
        m.pickAllVisibleMedia()
        #expect(!m.isPicking && m.grid.selection.isEmpty && m.visiblePickCount == 0)
    }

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
        // VA4-13：已通过 ⇧→ 进入选片，移动焦点不能覆盖四项勾选。
        #expect(m.grid.focus == m.subfolders[0].url)
        #expect(m.grid.selection == Set(m.gridEntryURLs.prefix(4)))
        m.goNext()
        #expect(m.grid.focus == m.subfolders[1].url)
        #expect(m.grid.selection == Set(m.gridEntryURLs.prefix(4)))
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.end, .shift)))
        #expect(m.grid.focus == m.gridEntryURLs.last)
        #expect(m.grid.selection == Set(m.gridEntryURLs))
    }

    @Test("⌘A 只选照片，焦点到第一张照片；只有子文件夹时没有反应；退出选择时连文件夹一起取消（GF-51、GF-52）")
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

@MainActor
@Suite("文件夹格子 · 照片和素面叠册")
struct GridFolderCoverTests {
    @Test("VA4：默认档的文件夹标题完整显示短中文名，两侧图标不占用文字宽度")
    func folderTitleWidth() throws {
        let metrics = GridMetrics(size: .default, width: 1280)
        let cell = GridFolderCellView(frame: NSRect(x: 0, y: 0, width: metrics.cellWidth, height: metrics.cellHeight))
        let folder = Subfolder(url: URL(fileURLWithPath: "/tmp/10 交付", isDirectory: true), fileID: nil)
        cell.configure(folder: folder, metrics: metrics, selected: false, dimmed: false)
        cell.layoutSubtreeIfNeeded()
        let text = try #require(cell.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(text.frame.width >= text.intrinsicContentSize.width)
        #expect(text.stringValue == "10 交付")
    }

    @Test("五档缩略图沿用整格 3:2，素面封皮覆盖前页，背后露出两层纸边")
    func albumGeometry() throws {
        for size in GridSize.allCases {
            let box = GridMetrics(size: size, width: 1280).tileRect
            let stack = FolderTileArt.Stack(in: box)
            #expect(stack.back.minY == box.minY)
            #expect(stack.middle.minY == box.minY + stack.leaf)
            #expect(stack.front.minY == box.minY + 2 * stack.leaf)
            #expect(stack.back.width < stack.middle.width && stack.middle.width < stack.front.width)
            #expect(stack.front.width == box.width && abs(stack.front.maxY - box.maxY) < 0.01)
            let art = try #require(FolderTileArt.image(width: box.width, scale: 2))
            #expect(art.size.width == box.width && abs(art.size.height - stack.front.height) < 1)
            #expect(art === FolderTileArt.image(width: box.width, scale: 2))
        }
    }

    @Test("超出最近打开条数的普通目录复用上次浏览位置，清除位置后恢复素面，拒绝拼接路径")
    func rememberedCover() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = FolderMemory(fileURL: nil)
        let child = Subfolder(url: dir, fileID: nil)
        let cell = GridFolderCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        cell.configure(folder: child, metrics: GridMetrics(size: .default, width: 1280), selected: false, dimmed: false)
        memory.setLastFile("aurora.jpg", for: dir)
        cell.showRecentCover([], memory: memory)
        try #require(await T5.waitFor { cell.displayedCover == dir.appendingPathComponent("aurora.jpg") })
        memory.clearPositions()
        cell.showRecentCover([], memory: memory)
        #expect(cell.displayedCover == nil)
        for name in ["../other.jpg", ".hidden.jpg", "other/image.jpg", "not-a-photo.txt"] {
            memory.setLastFile(name, for: dir)
            #expect(FolderTileArt.coverURL(for: child, from: [], memory: memory) == nil)
        }
    }

    @Test("已有记录也不探查受保护位置或外接盘，不跟进已替换为链接的文件和父目录")
    func protectedAndLinked() async throws {
        for path in [NSHomeDirectory() + "/Desktop/照片", NSHomeDirectory() + "/Library/CloudStorage/照片", "/Volumes/相机/照片"] {
            let child = Subfolder(url: URL(fileURLWithPath: path, isDirectory: true), fileID: nil)
            let recent = RecentFolder(path: path, coverPath: path + "/photo.jpg", itemCount: 1, openedAt: .now)
            #expect(FolderTileArt.coverURL(for: child, from: [recent]) == nil)
        }
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let linkedFile = dir.appendingPathComponent("linked.jpg")
        let linkedFolder = dir.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedFile, withDestinationURL: dir.appendingPathComponent("aurora.jpg"))
        try FileManager.default.createSymbolicLink(at: linkedFolder, withDestinationURL: dir)
        let fileCover = await FolderTileArt.loadCover(linkedFile, store: .shared)
        let folderCover = await FolderTileArt.loadCover(linkedFolder.appendingPathComponent("aurora.jpg"), store: .shared)
        #expect(fileCover == nil && folderCover == nil)
    }

    @Test("只使用该文件夹直接子文件的已有记录，不借用同名目录、后代或隐藏文件")
    func directChildrenOnly() {
        let folder = subfolder("海岸漫游")
        let path = folder.url.path
        func cover(_ dir: String, _ candidate: String?) -> URL? {
            let row = RecentFolder(path: dir, coverPath: candidate, itemCount: 5, openedAt: .now)
            return FolderTileArt.coverURL(for: folder, from: [row])
        }
        #expect(cover(path, path + "/A.jpg")?.path == path + "/A.jpg")
        #expect(cover(path, nil) == nil)
        #expect(cover(path, path + "/2 精修/A.jpg") == nil)
        #expect(cover(path, path + "/.A.jpg") == nil)
        #expect(cover(path, path + "/../A.jpg") == nil)
        #expect(cover("/other/海岸漫游", path + "/A.jpg") == nil)
        #expect(cover(path, "/other/海岸漫游/A.jpg") == nil)
    }

    @Test("真实缩略图缓存命中，跨目录复用、取消、失效封面均不保留上一张")
    func reuse() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let child = Subfolder(url: dir, fileID: nil)
        let cover = dir.appendingPathComponent("aurora.jpg")
        let recent = RecentFolder(path: dir.path, coverPath: cover.path, itemCount: 1, openedAt: .now)
        let cell = GridFolderCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let size = GridMetrics(size: .default, width: 1280)
        cell.configure(folder: child, metrics: size, selected: false, dimmed: false)
        // 其他用例切换文件夹时会清理全局缓存。单独持有真实缓存，覆盖同一格子的缓存命中和失效。
        let store = ThumbnailStore()
        cell.showRecentCover([recent], store: store)
        try #require(await T5.waitFor { cell.displayedCover == cover })
        let target = try MetaFixtures.item(cover)
        let first = try #require(store.cached(target)?.image)
        let hit = await FolderTileArt.loadCover(cover, store: store)
        #expect(hit?.image === first)
        cell.showRecentCover([recent], store: store)
        cell.configure(folder: subfolder("另一目录"), metrics: size, selected: true, dimmed: false)
        await Task.yield()
        #expect(cell.displayedCover == nil && cell.showsSelectionRing)
        cell.configure(folder: child, metrics: size, selected: false, dimmed: false)
        cell.showRecentCover([recent], store: store)
        cell.prepareForReuse()
        await Task.yield()
        #expect(cell.displayedCover == nil && cell.folder == nil)
        try FileManager.default.removeItem(at: cover)
        let missing = await FolderTileArt.loadCover(cover, store: store)
        #expect(missing == nil)
    }
}

extension GridEntriesTests {
    @Test("VA4、VA5：同天加入的旧目录和视频，改选创建时间后跨月年分组，未知日期在最后")
    func mixedFileDates() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let midnight = try #require(CaptureReader.wallClock(exif: "2026:01:01 00:00:00", subsec: nil))
        let today = Date(timeIntervalSince1970: midnight - 8 * 3600)
        let yesterday = today.addingTimeInterval(-1)
        var older = subfolder("1"), newer = subfolder("3"), unknown = subfolder("4")
        older.creationDate = yesterday
        older.addedDate = today
        newer.creationDate = today
        newer.addedDate = today.addingTimeInterval(2)
        unknown.modificationDate = today
        let clip = photo("2.mp4")
        let movie = MediaItem(url: clip.url, format: .video, fileSize: 1, modificationDate: today,
                              creationDate: yesterday.addingTimeInterval(-4), addedDate: today.addingTimeInterval(1))
        func grid(_ group: DateGrouping, _ key: SortKey, ascending: Bool = false) -> GridEntries {
            GridEntries(folders: [older, newer, unknown], items: [movie], rule: GroupRule(unit: group, date: GroupDate(sort: key), newestFirst: !ascending),
                        capture: [movie.url: CaptureRecord(wallClock: 1)],
                        sort: .init(key: key, ascending: ascending), zone: zone)
        }
        for unit in [DateGrouping.day, .month, .year] {
            let added = grid(unit, .added)
            #expect(added.groups.map(\.range) == [0..<3, 3..<4])
            #expect(added.groups.last?.title == String(localized: "日期未知"))
            #expect(added.urls == [newer.url, movie.url, older.url, unknown.url])
            #expect(added.itemIndex(forEntry: 1) == 0 && added.entryIndex(forItem: 0) == 1)
            let created = grid(unit, .created, ascending: true)
            #expect(created.groups.map(\.range) == [0..<2, 2..<3, 3..<4])
            #expect(created.urls == [movie.url, older.url, newer.url, unknown.url])
            #expect(created.groups[1].title == added.groups[0].title)
        }
        let flat = grid(.none, .added)
        #expect(flat.groups.isEmpty && flat.urls == [newer.url, older.url, unknown.url, movie.url])
        #expect(flat.entry(at: 0)?.url == newer.url && flat.index(of: older.url) == 1)
    }
}
