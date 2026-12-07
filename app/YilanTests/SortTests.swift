import Foundation
import Testing
@testable import Yilan

// v0.7 B8：排序全套（技术方案第三部分 3.3、第 7 节「排序」）

private let pureFolder = URL(fileURLWithPath: "/tmp/yilan-sort-pure")

private func item(_ name: String, modified: Double = 1_000, in folder: URL = pureFolder) -> MediaItem {
    let url = folder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                     modificationDate: Date(timeIntervalSince1970: modified))
}

private func taken(_ wall: Double?) -> CaptureRecord { CaptureRecord(wallClock: wall) }

@Suite("排序（B8）：排序器")
struct SortTests {
    @Test("ST1：三种方式、两个方向（名称含 img2 / img10，按名称不比字符串）")
    func threeKeysBothDirections() {
        // 传进来的就是名称升序（allFiles 的顺序）
        let items = [item("b.jpg", modified: 300), item("img2.jpg", modified: 100), item("img10.jpg", modified: 200)]
        let capture = [items[0].url: taken(50), items[1].url: taken(500), items[2].url: taken(10)]
        func names(_ order: ItemSortOrder) -> [String] { ItemSorter.sorted(items, by: order, capture: capture).map(\.name) }
        #expect(names(.init(key: .name, ascending: true)) == ["b.jpg", "img2.jpg", "img10.jpg"])
        #expect(names(.init(key: .name, ascending: false)) == ["img10.jpg", "img2.jpg", "b.jpg"])
        #expect(names(.init(key: .modified, ascending: true)) == ["img2.jpg", "img10.jpg", "b.jpg"])
        #expect(names(.init(key: .modified, ascending: false)) == ["b.jpg", "img10.jpg", "img2.jpg"])
        #expect(names(.init(key: .captureTime, ascending: true)) == ["img10.jpg", "b.jpg", "img2.jpg"])
        #expect(names(.init(key: .captureTime, ascending: false)) == ["img2.jpg", "b.jpg", "img10.jpg"])
    }

    @Test("ST3、ST-06：没有拍摄时间的截图按修改时间插在中间；东八区和西五区都对（先换到同一个刻度）",
          arguments: ["Asia/Shanghai", "America/New_York"])
    func missingCaptureTimeUsesModified(_ zoneID: String) throws {
        let zone = try #require(TimeZone(identifier: zoneID))
        let base = 1_791_799_200.0   // 当地 10:00 当成 GMT 的秒数
        let offset = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: base)))
        // 截图在当地 10:30 存的：修改时间是绝对时刻
        let shot = item("Screenshot.png", modified: base + 1800 - offset)
        let a = item("IMG_1.JPG"), b = item("IMG_2.JPG")
        let items = [a, b, shot]
        let capture = [a.url: taken(base), b.url: taken(base + 3600), shot.url: taken(nil)]
        let sorted = ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: true), capture: capture, zone: zone)
        #expect(sorted.map(\.name) == ["IMG_1.JPG", "Screenshot.png", "IMG_2.JPG"])
        let newest = ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: false), capture: capture, zone: zone)
        #expect(newest.map(\.name) == ["IMG_2.JPG", "Screenshot.png", "IMG_1.JPG"])
    }

    @Test("ST-05：同一秒内连拍 5 张按亚秒排（文件名故意倒着起）")
    func burstWithinOneSecond() throws {
        let names = ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"]
        let subsecs = ["90", "70", "50", "30", "10"]
        let items = names.map { item($0) }
        var capture: [URL: CaptureRecord] = [:]
        for (i, it) in items.enumerated() {
            capture[it.url] = taken(try #require(CaptureReader.wallClock(exif: "2026:10:12 10:00:00", subsec: subsecs[i])))
        }
        #expect(ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: true), capture: capture).map(\.name)
                == ["e.jpg", "d.jpg", "c.jpg", "b.jpg", "a.jpg"])
        #expect(ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: false), capture: capture).map(\.name)
                == names)
    }

    @Test("ST-08、ST-53：时间相同按名称升序，两个方向都是；同名不同扩展名的顺序固定")
    func sameTimeFallsBackToName() {
        let items = [item("a.jpg"), item("IMG_1.ARW"), item("IMG_1.JPG"), item("z.jpg", modified: 2_000)]
        let up = ItemSortOrder(key: .modified, ascending: true), down = ItemSortOrder(key: .modified, ascending: false)
        #expect(ItemSorter.sorted(items, by: up, capture: [:]).map(\.name) == ["a.jpg", "IMG_1.ARW", "IMG_1.JPG", "z.jpg"])
        #expect(ItemSorter.sorted(items, by: down, capture: [:]).map(\.name) == ["z.jpg", "a.jpg", "IMG_1.ARW", "IMG_1.JPG"])
        let capture = Dictionary(uniqueKeysWithValues: items.map { ($0.url, taken(500)) })
        #expect(ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: false), capture: capture).map(\.name)
                == ["a.jpg", "IMG_1.ARW", "IMG_1.JPG", "z.jpg"])
    }

    @Test("ST-04、ST-30：换方式时方向回到起始方向；同一种方式不动；方向的名字随方式变")
    func switchingAndTitles() {
        let nameDown = ItemSortOrder(key: .name, ascending: false)
        #expect(nameDown.switching(to: .captureTime) == ItemSortOrder(key: .captureTime, ascending: true))
        #expect(nameDown.switching(to: .name) == nameDown)
        #expect(BrowserModel.directionTitle(.init(key: .name, ascending: true)) == String(localized: "sort.dir.ascending", defaultValue: "升序"))
        #expect(BrowserModel.directionTitle(.init(key: .modified, ascending: false)) == String(localized: "sort.dir.newest", defaultValue: "最新的在前"))
        #expect(BrowserModel.directionTitle(.init(key: .captureTime, ascending: true))
                == BrowserModel.directionTitle(.init(key: .modified, ascending: true)))
    }

    @Test("默认排序方式存成 JSON 字符串；读不出来、方式不认识当成名称升序")
    @MainActor
    func defaultSortStorage() {
        #expect(AppSettings.decodeSort(nil) == .nameAscending)
        #expect(AppSettings.decodeSort("garbage") == .nameAscending)
        #expect(AppSettings.decodeSort(#"{"key":"rating","ascending":false}"#) == .nameAscending)
        #expect(AppSettings.decodeSort(#"{"key":"modified","ascending":false}"#) == ItemSortOrder(key: .modified, ascending: false))
        let (d, _) = T5.suite()
        let s = AppSettings(defaults: d)
        #expect(s.defaultSort == .nameAscending)
        s.defaultSort = ItemSortOrder(key: .captureTime, ascending: false)
        #expect(AppSettings(defaults: d).defaultSort == ItemSortOrder(key: .captureTime, ascending: false))
    }

    @Test("性能：一万项按拍摄时间排不超过 10 毫秒（第 6 节）")
    func performance() {
        let items = (0..<10_000).map { item(String(format: "IMG_%05d.JPG", $0), modified: Double(($0 * 7919) % 10_000)) }
        var capture: [URL: CaptureRecord] = [:]
        for (i, it) in items.enumerated() where i % 3 != 0 { capture[it.url] = taken(Double((i * 104_729) % 100_000)) }
        _ = ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: true), capture: capture)
        let clock = ContinuousClock()
        var best = Duration.seconds(10)
        for _ in 0..<5 {
            let t = clock.measure { _ = ItemSorter.sorted(items, by: .init(key: .captureTime, ascending: false), capture: capture) }
            best = min(best, t)
        }
        #expect(best < .milliseconds(10), "一万项按拍摄时间排用了 \(best)")
    }
}

/// 读到某个文件时卡住，放开后才回来（模拟拍摄信息还没读完）
private final class GatedReader: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: CaptureRecord]
    private var open = false
    private let blocked: Set<String>
    init(_ records: [String: CaptureRecord], blocking blocked: Set<String>) {
        self.records = records
        self.blocked = blocked
    }
    func release() { lock.withLock { open = true } }
    func set(_ name: String, _ record: CaptureRecord) { lock.withLock { records[name] = record } }
    private var isOpen: Bool { lock.withLock { open } }
    var reader: CaptureScheduler.Reader {
        { [self] item, _ in
            if blocked.contains(item.name) {
                while !isOpen { try? await Task.sleep(for: .milliseconds(10)) }
            }
            return lock.withLock { records[item.name] ?? CaptureRecord() }
        }
    }
}

@Suite("排序（B8）：模型", .serialized)
@MainActor
struct SortModelTests {
    /// 五个文件：名称顺序 a…e，修改时间倒过来，拍摄时间 c 最早
    static let names = ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg"]
    static let records: [String: CaptureRecord] = [
        "a.jpg": taken(400), "b.jpg": taken(200), "c.jpg": taken(100), "d.jpg": taken(300), "e.jpg": taken(500),
    ]

    private func makeModel(_ reader: @escaping CaptureScheduler.Reader, settings: AppSettings = T5.settings()) -> BrowserModel {
        let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(reader: reader)
        m.captureMemo = CaptureMemo()
        return m
    }

    private func items(in dir: URL, _ names: [String] = SortModelTests.names) -> [MediaItem] {
        names.enumerated().map { i, n in item(n, modified: Double(10_000 - i * 100), in: dir) }
    }

    private func open(_ m: BrowserModel, _ dir: URL, _ list: [MediaItem]) {
        m.apply(FolderScanner.Result(folder: dir, items: list, initialIndex: list.isEmpty ? nil : 0))
    }

    @Test("ST5、ST-27、ST-28、ST-31：A 记住自己的排序，B 用默认；改默认后 B 跟着变、A 不变；不写 B 的记录")
    func perFolderAndDefault() async throws {
        let a = try CaptureFixtures.folder(), b = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let reader = NamedCaptureReader(Self.records)
        let m = makeModel(reader.reader)
        open(m, a, items(in: a))
        #expect(await T5.waitFor { m.captureComplete })
        m.applySort(ItemSortOrder(key: .modified, ascending: false))
        #expect(m.folderMemory.record(for: a)?.sort == ItemSortOrder(key: .modified, ascending: false))
        #expect(m.folderHasOwnSort && m.items.map(\.name) == Self.names)   // 修改时间倒序 = 名称顺序
        open(m, b, items(in: b))
        #expect(m.sortOrder == .nameAscending && !m.folderHasOwnSort)
        #expect(m.items.map(\.name) == Self.names)
        open(m, a, items(in: a))
        #expect(m.sortOrder == ItemSortOrder(key: .modified, ascending: false) && m.folderHasOwnSort)
        // 在 A 里改默认：A 不变，只是标记看新的默认
        m.settings.defaultSort = ItemSortOrder(key: .modified, ascending: false)
        m.defaultSortChanged()
        #expect(m.sortOrder == ItemSortOrder(key: .modified, ascending: false) && !m.sortIsCustom)
        // 在 B 里改默认：B 立刻按新的默认重排，当前文件不变，不写记录
        open(m, b, items(in: b))
        #expect(await T5.waitFor { m.captureComplete })
        m.select(1)
        m.settings.defaultSort = ItemSortOrder(key: .captureTime, ascending: true)
        m.defaultSortChanged()
        #expect(m.sortOrder == ItemSortOrder(key: .captureTime, ascending: true))
        #expect(m.items.map(\.name) == ["c.jpg", "b.jpg", "d.jpg", "a.jpg", "e.jpg"])
        #expect(m.current?.name == "b.jpg")
        #expect(m.folderMemory.record(for: b)?.sort == nil && !m.sortIsCustom)
        // A 记的是修改时间倒序，和新默认不同：有标记
        open(m, a, items(in: a))
        #expect(m.sortIsCustom && m.sortMark != nil)
    }

    @Test("ST-43、ST-44：选成和默认一样、点标记改回默认，都删掉这个文件夹的记录，标记消失")
    func customMarkAndReset() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        open(m, dir, items(in: dir))
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.sortMark == nil)   // ST-39
        m.applySort(ItemSortOrder(key: .name, ascending: false))
        #expect(m.sortMark != nil && m.folderMemory.record(for: dir)?.sort != nil)
        #expect(m.toast?.text == BrowserModel.sortedToastText(.name) && m.toast?.detail == BrowserModel.directionToastText(.init(key: .name, ascending: false)))
        m.applySort(.nameAscending)   // ST-44：和默认一样
        #expect(m.sortMark == nil && m.folderMemory.record(for: dir)?.sort == nil && !m.folderHasOwnSort)
        #expect(m.toast?.text == BrowserModel.sortedToastText(.name))
        m.applySort(ItemSortOrder(key: .captureTime, ascending: false))
        #expect(m.items.map(\.name) == ["e.jpg", "a.jpg", "d.jpg", "b.jpg", "c.jpg"])
        m.perform(.resetSort)   // ST-42
        #expect(m.sortOrder == .nameAscending && m.sortMark == nil && m.folderMemory.record(for: dir)?.sort == nil)
        #expect(m.items.map(\.name) == Self.names)
        #expect(m.toast?.text == String(localized: "已改回默认排序") && m.toast?.detail == SortKey.name.title)
    }

    @Test("ST-40、ST-41：提示写当前的排序；只有方向不同时括号里带默认的方向")
    func markHelp() {
        let down = ItemSortOrder(key: .captureTime, ascending: false), up = ItemSortOrder(key: .captureTime, ascending: true)
        let differentKey = BrowserModel.sortMarkHelp(current: up, defaultSort: .nameAscending)
        let sameKey = BrowserModel.sortMarkHelp(current: up, defaultSort: down)
        #expect(differentKey.contains(SortKey.captureTime.title) && differentKey.contains(SortKey.name.title))
        #expect(!differentKey.contains(BrowserModel.directionTitle(.nameAscending)))
        #expect(sameKey.contains(BrowserModel.directionTitle(down)) && sameKey.contains(BrowserModel.directionTitle(up)))
    }

    @Test("ST2、ST-17、ST-18：菜单清单跟着 sortOrder 打勾；方向的名字随方式变；没打开文件夹时是灰的")
    func menuItemsFollowState() async throws {
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        #expect(!m.canChangeSort && m.sortMenuItems().filter { !$0.isSeparator }.allSatisfy { !$0.enabled })
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        open(m, dir, items(in: dir))
        #expect(await T5.waitFor { m.captureComplete })
        var menu = m.sortMenuItems()
        #expect(menu.count == 6 && menu[3].isSeparator)
        #expect(menu.map(\.title) == [SortKey.name.title, SortKey.captureTime.title, SortKey.modified.title, "",
                                       BrowserModel.directionTitle(.init(key: .name, ascending: true)),
                                       BrowserModel.directionTitle(.init(key: .name, ascending: false))])
        #expect(menu.map(\.mark) == [.all, nil, nil, nil, .all, nil])
        // 从菜单选「修改时间」（方向回到起始方向），再选「最新的在前」
        m.perform(try #require(menu[2].action))
        #expect(m.sortOrder == ItemSortOrder(key: .modified, ascending: true))
        menu = m.sortMenuItems()
        #expect(menu.map(\.mark) == [nil, nil, .all, nil, .all, nil])
        #expect(menu[5].title == BrowserModel.directionTitle(.init(key: .modified, ascending: false)))
        m.perform(try #require(menu[5].action))
        #expect(m.sortOrder == ItemSortOrder(key: .modified, ascending: false))
        #expect(m.sortMenuItems().map(\.mark) == [nil, nil, .all, nil, nil, .all])
    }

    @Test("ST4、ST-21、ST-22：读取中选了拍摄时间，列表保持现在的顺序、批次回来不重排；读完一次排好，当前和多选不变")
    func sortsOnceAfterIndexCompletes() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gate = GatedReader(Self.records, blocking: ["e.jpg"])
        let m = makeModel(gate.reader)
        open(m, dir, items(in: dir))
        m.applySort(ItemSortOrder(key: .name, ascending: false))
        m.select(1)   // d.jpg
        #expect(m.current?.name == "d.jpg")
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        #expect(m.sortOrder.key == .captureTime && m.sortHeldOrder == ItemSortOrder(key: .name, ascending: false))
        #expect(m.toast?.text == String(localized: "正在读取拍摄信息，读完后按拍摄时间排序…"))
        // 读了一会儿（e 卡着没回来）：仍然一点都不排
        try await Task.sleep(for: .milliseconds(600))
        #expect(!m.captureComplete)
        #expect(m.items.map(\.name) == Self.names.reversed() && m.current?.name == "d.jpg")
        let versionBefore = m.itemsVersion
        gate.release()
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.sortHeldOrder == nil)
        #expect(m.items.map(\.name) == ["c.jpg", "b.jpg", "d.jpg", "a.jpg", "e.jpg"])
        #expect(m.current?.name == "d.jpg" && m.currentIndex == 2)
        #expect(m.itemsVersion == versionBefore + 1)   // 只重排一次
        #expect(m.toast?.text == BrowserModel.sortedToastText(.captureTime))
    }

    @Test("ST-23：等待期间改成别的方式，立即按新方式排，「正在读取…」换掉")
    func changeWhileWaiting() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gate = GatedReader(Self.records, blocking: ["e.jpg"])
        let m = makeModel(gate.reader)
        open(m, dir, items(in: dir))
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        #expect(m.sortHeldOrder == .nameAscending)
        m.applySort(ItemSortOrder(key: .modified, ascending: true))
        #expect(m.sortHeldOrder == nil && m.items.map(\.name) == Self.names.reversed())
        #expect(m.toast?.text == BrowserModel.sortedToastText(.modified))
        gate.release()
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.items.map(\.name) == Self.names.reversed() && m.toast?.text == BrowserModel.sortedToastText(.modified))
    }

    @Test("ST-24、ST-48：记成拍摄时间的文件夹打开时先按名称，标记已按拍摄时间判断；进度出来才出提示条，读完收起、不出 ST-20")
    func openFolderWaitsForCapture() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gate = GatedReader(Self.records, blocking: ["e.jpg"])
        let m = makeModel(gate.reader)
        m.folderMemory.setSort(ItemSortOrder(key: .captureTime, ascending: true), for: dir)
        open(m, dir, items(in: dir))
        #expect(m.sortOrder == ItemSortOrder(key: .captureTime, ascending: true) && m.sortHeldOrder == .nameAscending)
        #expect(m.items.map(\.name) == Self.names && m.sortIsCustom)
        #expect(m.toast == nil)
        #expect(await T5.waitFor { m.captureProgress != nil })
        #expect(m.toast?.text == String(localized: "正在读取拍摄信息，读完后按拍摄时间排序…"))
        gate.release()
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.items.map(\.name) == ["c.jpg", "b.jpg", "d.jpg", "a.jpg", "e.jpg"] && m.toast == nil)
    }

    @Test("ST-24：回到读过的文件夹（全在 CaptureMemo 里）不等，打开就按拍摄时间排好")
    func revisitNeedsNoWait() async throws {
        let dir = try CaptureFixtures.folder(), other = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: other) }
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        m.folderMemory.setSort(ItemSortOrder(key: .captureTime, ascending: false), for: dir)
        let list = items(in: dir)
        open(m, dir, list)
        #expect(await T5.waitFor { m.captureComplete })
        open(m, other, items(in: other))
        open(m, dir, list)
        #expect(m.sortHeldOrder == nil && m.items.map(\.name) == ["e.jpg", "a.jpg", "d.jpg", "b.jpg", "c.jpg"])
    }

    @Test("ST-26：按拍摄时间排着时来了新文件：先按修改时间插进去，读出拍摄时间后挪到正确位置，当前文件不变")
    func newFileMovesAfterRead() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = NamedCaptureReader(Self.records)
        let m = makeModel(reader.reader)
        open(m, dir, items(in: dir))
        #expect(await T5.waitFor { m.captureComplete })
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        m.select(0)   // c.jpg
        reader.set("f.jpg", taken(150))
        // 修改时间换到刻度上远远大于 500：先排在最后
        let fresh = item("f.jpg", modified: 100_000, in: dir)
        m.replaceFiles(m.filesInserting([fresh]), showing: m.current)
        #expect(m.items.last?.name == "f.jpg")
        #expect(await T5.waitFor { m.items.map(\.name) == ["c.jpg", "f.jpg", "b.jpg", "d.jpg", "a.jpg", "e.jpg"] })
        #expect(m.current?.name == "c.jpg")
    }

    @Test("ST-11、ST-19：改排序后方向键、图标视图 ⇧ 点按都按新的顺序；图标视图里选中不变")
    func consistencyAfterSort() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        let list = items(in: dir)
        open(m, dir, list)
        #expect(await T5.waitFor { m.captureComplete })
        m.applySort(ItemSortOrder(key: .captureTime, ascending: false))   // e a d b c
        m.select(0)
        m.step(1)
        #expect(m.current?.name == "a.jpg")
        m.setViewMode(.grid)
        let url = { (n: String) in dir.appendingPathComponent(n) }
        m.gridClick(url("a.jpg"), command: false, shift: false)
        m.gridClick(url("b.jpg"), command: false, shift: true)
        #expect(m.grid.selection == Set(["a.jpg", "d.jpg", "b.jpg"].map(url)))
        m.applySort(.nameAscending)
        #expect(m.grid.selection == Set(["a.jpg", "d.jpg", "b.jpg"].map(url)))
        #expect(m.gridScrollRequest?.url == m.grid.focus)
    }

    @Test("ST-32、ST-50：在两个文件夹里改排序，文件夹里的文件清单不变；空文件夹、一个文件的也记住")
    func sortLeavesFolderUntouched() async throws {
        let a = try CaptureFixtures.folder(), b = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        try Data("x".utf8).write(to: a.appendingPathComponent("only.jpg"))
        func listing(_ dir: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() }
        let beforeA = try listing(a), beforeB = try listing(b)
        let m = makeModel(NamedCaptureReader([:]).reader)
        open(m, a, [item("only.jpg", in: a)])
        m.applySort(ItemSortOrder(key: .modified, ascending: false))
        #expect(m.toast?.text == BrowserModel.sortedToastText(.modified))
        open(m, b, [])
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        m.folderMemory.flush()
        #expect(m.folderMemory.record(for: a)?.sort == ItemSortOrder(key: .modified, ascending: false))
        #expect(m.folderMemory.record(for: b)?.sort == ItemSortOrder(key: .captureTime, ascending: true))
        #expect(try listing(a) == beforeA && listing(b) == beforeB)
    }
}
