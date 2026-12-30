import AppKit
import Foundation
import SwiftUI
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

    @Test("ST-08：时间交错重复，拍摄时间与修改时间回退相同，两个方向都保持同组名称顺序")
    func interleavedTies() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        let times = [-0.25, 0.0, 0.25, 0.5]
        let items = (0..<257).map { item("img\($0).jpg", modified: times[($0 * 3) % times.count]) }
        var capture: [URL: CaptureRecord] = [:]
        for (index, file) in items.enumerated() where index % 3 == 0 {
            capture[file.url] = taken(file.modificationDate.timeIntervalSince1970)
        }
        for key in [SortKey.modified, .captureTime] {
            for ascending in [true, false] {
                let order = ItemSortOrder(key: key, ascending: ascending)
                let orderedTimes: [Double] = ascending ? times : times.reversed()
                let expected = orderedTimes.flatMap { time in
                    items.filter { $0.modificationDate.timeIntervalSince1970 == time }
                }
                #expect(ItemSorter.sorted([], by: order, capture: [:], zone: zone).isEmpty)
                #expect(ItemSorter.sorted([items[0]], by: order, capture: [:], zone: zone) == [items[0]])
                #expect(ItemSorter.sorted(items, by: order, capture: capture, zone: zone) == expected)
            }
        }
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
        #expect(AppSettings.decodeSort(#"{"key":"unknown","ascending":false}"#) == .nameAscending)
        #expect(AppSettings.decodeSort(#"{"key":"rating","ascending":false}"#) == ItemSortOrder(key: .rating, ascending: false))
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
        m.folderMemory = FolderMemory(fileURL: nil)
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

    @Test("VA5-60：A 和 B 共用排序，忽略但保留旧记录，覆盖期间修改默认值不重排")
    func sharedSortAndDefault() async throws {
        let a = try CaptureFixtures.folder(), b = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        let legacy = ItemSortOrder(key: .name, ascending: false)
        m.folderMemory.setSort(legacy, for: a)
        open(m, a, items(in: a))
        #expect(m.sortOrder == .nameAscending && m.settings.sortOverride == nil)
        let custom = ItemSortOrder(key: .modified, ascending: true)
        m.applySort(custom)
        open(m, b, items(in: b))
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.sortOrder == custom && m.settings.sortOverride == custom && m.sortIsCustom)
        #expect(m.items.map(\.name) == Self.names.reversed())
        m.settings.defaultSort = ItemSortOrder(key: .captureTime, ascending: true)
        m.defaultSortChanged()
        #expect(m.sortOrder == custom && m.sortMark != nil)
        m.resetSortToDefault()
        #expect(m.items.map(\.name) == ["c.jpg", "b.jpg", "d.jpg", "a.jpg", "e.jpg"])
        #expect(m.settings.sortOverride == nil && !m.sortIsCustom)
        m.select(1)
        m.settings.defaultSort = .nameAscending
        m.defaultSortChanged()
        #expect(m.current?.name == "b.jpg" && m.items.map(\.name) == Self.names)
        open(m, a, items(in: a))
        #expect(m.sortOrder == .nameAscending && m.sortMark == nil)
        #expect(m.folderMemory.record(for: a)?.sort == legacy && m.folderMemory.record(for: b)?.sort == nil)
    }

    @Test("VA5-60–62：重启、换目录沿用排序和分组，排序方向不影响组的先后，恢复默认只清除排序")
    func sharedSortAndGroupingPersist() async throws {
        let a = try CaptureFixtures.folder(), b = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let (defaults, domain) = T5.suite()
        defer { defaults.removePersistentDomain(forName: domain) }
        let reader = NamedCaptureReader(Self.records)
        let first = makeModel(reader.reader, settings: AppSettings(defaults: defaults))
        open(first, a, items(in: a))
        first.applyDateGrouping(.month, newestFirst: false)
        let custom = ItemSortOrder(key: .captureTime, ascending: false)
        first.applySort(custom)
        #expect(await T5.waitFor { first.captureComplete })
        let second = makeModel(reader.reader, settings: AppSettings(defaults: defaults))
        open(second, b, items(in: b))
        #expect(await T5.waitFor { second.captureComplete })
        #expect(second.sortOrder == custom && second.dateGrouping == .month)
        #expect(!second.groupsNewestFirst)
        second.resetSortToDefault()
        #expect(defaults.object(forKey: AppSettings.Key.sortOverride) == nil)
        #expect(second.dateGrouping == .month && !second.groupsNewestFirst)
        second.applyDateGrouping(.none)
        let third = makeModel(reader.reader, settings: AppSettings(defaults: defaults))
        open(third, a, items(in: a))
        #expect(third.sortOrder == .nameAscending && third.dateGrouping == .none && !third.groupsNewestFirst)
        third.applyDateGrouping(.year, newestFirst: true)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.dateGrouping == .year && restored.groupsNewestFirst)
        #expect(T5.settings().dateGrouping == .none)
    }

    @Test("VA5-61：回到欢迎页修改默认值后重开同一路径，采用新默认值并保留分组方向")
    func reopenSameFolderFromWelcome() throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        open(m, dir, items(in: dir))
        m.applyDateGrouping(.day, newestFirst: false)
        m.closeFolder()
        m.settings.defaultSort = ItemSortOrder(key: .modified, ascending: true)
        m.defaultSortChanged()
        open(m, dir, items(in: dir))
        #expect(m.sortOrder == m.settings.defaultSort && m.settings.sortOverride == nil)
        #expect(m.dateGrouping == .day && !m.groupsNewestFirst)
    }

    @Test("VA5-62：无效覆盖和分组各自回退，不改变有效的默认排序")
    func invalidSharedSortAndGrouping() {
        let (defaults, domain) = T5.suite()
        defer { defaults.removePersistentDomain(forName: domain) }
        let saved = AppSettings(defaults: defaults)
        saved.defaultSort = ItemSortOrder(key: .modified, ascending: false)
        defaults.set(#"{"key":"unknown","ascending":true}"#, forKey: AppSettings.Key.sortOverride)
        defaults.set("unknown", forKey: AppSettings.Key.dateGrouping)
        defaults.set("unknown", forKey: AppSettings.Key.groupsNewestFirst)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.defaultSort == saved.defaultSort && restored.sortOverride == nil)
        #expect(restored.dateGrouping == .none && restored.groupsNewestFirst)
    }

    @Test("ST-43、ST-44：选成和默认一样、点标记改回默认，都清除共用排序覆盖，标记消失")
    func customMarkAndReset() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = makeModel(NamedCaptureReader(Self.records).reader)
        open(m, dir, items(in: dir))
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.sortMark == nil)   // ST-39
        m.applySort(ItemSortOrder(key: .name, ascending: false))
        #expect(m.sortMark != nil && m.settings.sortOverride == m.sortOrder)
        #expect(m.toast?.text == BrowserModel.sortedToastText(.name) && m.toast?.detail == BrowserModel.directionToastText(.init(key: .name, ascending: false)))
        m.applySort(.nameAscending)   // ST-44：和默认一样
        #expect(m.sortMark == nil && m.folderMemory.record(for: dir)?.sort == nil && m.settings.sortOverride == nil)
        #expect(m.toast?.text == BrowserModel.sortedToastText(.name))
        m.applySort(ItemSortOrder(key: .captureTime, ascending: false))
        #expect(m.items.map(\.name) == ["e.jpg", "a.jpg", "d.jpg", "b.jpg", "c.jpg"])
        m.perform(.resetSort)   // ST-42
        #expect(m.sortOrder == .nameAscending && m.sortMark == nil && m.settings.sortOverride == nil)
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
        let keys = SortKey.allCases
        #expect(menu.count == keys.count + 3 && menu[keys.count].isSeparator)
        #expect(menu.map(\.title) == keys.map(\.title) + ["",
            BrowserModel.directionTitle(.init(key: .name, ascending: true)),
            BrowserModel.directionTitle(.init(key: .name, ascending: false))])
        #expect(menu.filter { $0.mark == .all }.map(\.title) == [SortKey.name.title, BrowserModel.directionTitle(.nameAscending)])
        for key in [SortKey.added, .created, .modified] {
            m.perform(try #require(menu.first { $0.title == key.title }?.action))
            let initial = ItemSortOrder(key: key, ascending: key != .added)
            #expect(m.sortOrder == initial)
            menu = m.sortMenuItems()
            #expect(menu.filter { $0.mark == .all }.map(\.title) == [key.title, BrowserModel.directionTitle(initial)])
            let reversed = ItemSortOrder(key: key, ascending: !initial.ascending)
            let direction = BrowserModel.directionTitle(reversed)
            m.perform(try #require(menu.first { $0.title == direction }?.action))
            #expect(m.sortOrder == reversed)
            menu = m.sortMenuItems()
            #expect(menu.filter { $0.mark == .all }.map(\.title) == [key.title, direction])
        }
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

    @Test("ST-24、ST-48：共用拍摄时间排序时打开文件夹先按名称，标记已按拍摄时间判断；进度出来才出提示条，读完收起、不出 ST-20")
    func openFolderWaitsForCapture() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gate = GatedReader(Self.records, blocking: ["e.jpg"])
        let m = makeModel(gate.reader)
        m.settings.sortOverride = ItemSortOrder(key: .captureTime, ascending: true)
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
        m.settings.sortOverride = ItemSortOrder(key: .captureTime, ascending: false)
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
        #expect(m.sortOrder == ItemSortOrder(key: .modified, ascending: false))
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        m.folderMemory.flush()
        #expect(m.folderMemory.record(for: a)?.sort == nil)
        #expect(m.folderMemory.record(for: b)?.sort == nil)
        #expect(m.settings.sortOverride == ItemSortOrder(key: .captureTime, ascending: true))
        #expect(try listing(a) == beforeA && listing(b) == beforeB)
    }
}

@Suite("VA5：日期分组、星级排序")
struct MediaDateGroupingTests {
    @Test("只取真实拍摄日期，方向改变不反转组内顺序，未知日期始终在最后")
    func stableCalendarGroups() throws {
        let list = ["a.jpg", "b.mp4", "c.jpg", "d.jpg", "e.jpg", "f.jpg"].map { item($0) }
        let dates = ["2025:12:31 23:59:59", "2026:01:01 00:00:01", "2025:12:31 09:00:00",
                     "2026:02:02 10:00:00", "2026:01:02 11:00:00"]
        var records = [URL: CaptureRecord]()
        for (i, exif) in dates.enumerated() {
            records[list[i].url] = taken(try #require(CaptureReader.wallClock(exif: exif, subsec: nil)))
        }
        let day = GroupRule(unit: .day, newestFirst: false).arrange(list, capture: records)
        #expect(day == [0, 2, 1, 4, 3, 5].map { list[$0] })
        let reverse = GroupRule(unit: .day).arrange(list, capture: records)
        #expect(reverse == [3, 4, 1, 0, 2, 5].map { list[$0] })
        let groups = GroupRule(unit: .day).sections(reverse, capture: records)
        #expect(groups.map(\.range) == [0..<1, 1..<2, 2..<3, 3..<5, 5..<6])
        #expect(groups.last?.title == String(localized: "日期未知"))
        let month = GroupRule(unit: .month).arrange(list, capture: records)
        #expect(month == [3, 1, 4, 0, 2, 5].map { list[$0] })
        let year = GroupRule(unit: .year).arrange(list, capture: records)
        #expect(year == [1, 3, 4, 0, 2, 5].map { list[$0] })
        #expect(GroupRule().sections(list, capture: records).isEmpty)
    }

    @Test("日期区间从第一格开始，混排和纯媒体均不额外插入目录标题，截取可见格不含标题")
    func layout() {
        let sections = [MediaDateSection(title: "1", range: 0..<20), MediaDateSection(title: "2", range: 20..<23),
                        MediaDateSection(title: "3", range: 23..<28)]
        let metrics = GridMetrics(size: .default, width: 1000)
        let layout = GridDateLayout(metrics: metrics, groups: sections)
        #expect(layout.cells.count == 28 && layout.headings.count == 3)
        #expect(layout.groups == sections)
        #expect(layout.heading(at: 0) == sections[0])
        #expect(layout.heading(at: 1) == sections[1])
        #expect(layout.heading(at: 2) == sections[2])
        #expect(layout.headings[0].minY == GridMetrics.topInset)
        #expect(layout.cells[0].minY == layout.headings[0].maxY)
        #expect(layout.cells[19].maxY < layout.headings[1].minY)
        #expect(layout.cells[20].minY == layout.headings[1].maxY)
        #expect(layout.cells[23].minY == layout.headings[2].maxY)
        #expect(layout.cells[23].minX == metrics.sideMargin)
        for header in layout.headings {
            #expect(GridDateLayout.visible(layout.cells, in: header).isEmpty)
        }
        #expect(GridDateLayout.visible(layout.cells, in: layout.cells[23]).lowerBound == 23)
        #expect(layout.height > layout.cells[27].maxY)

        let mediaOnly = GridDateLayout(metrics: metrics, groups: [sections[0], sections[1]])
        #expect(mediaOnly.headings.count == 2)
        #expect(mediaOnly.heading(at: 0) == sections[0])
        #expect(mediaOnly.cells[0].minY == mediaOnly.headings[0].maxY)
    }

    @Test("筛选后仅剩文件夹仍显示标题，清除筛选行跟随最后一格，不分组时恢复原位置")
    @MainActor
    func folderOnlyLayout() {
        let grid = GridLayout()
        grid.count = 20
        grid.noMatchRow = true
        let plainHeight = grid.collectionViewContentSize.height
        let plainRow = grid.noMatchFrame
        let directories = (0..<grid.count).map { Subfolder(url: URL(fileURLWithPath: "/tmp/test-\($0)"), fileID: nil) }
        let entries = GridEntries(folders: directories, items: [], rule: GroupRule(unit: .day))
        let layout = GridDateLayout(metrics: grid.metrics, groups: entries.groups)
        grid.dated = layout
        #expect(layout.headings.count == 1)
        #expect(layout.heading(at: 0) == MediaDateSection(title: String(localized: "日期未知"), detail: GroupDateKind.added.missing, range: 0..<20))
        #expect(layout.heading(at: 1) == nil)
        #expect(grid.indexes(in: layout.headings[0]).isEmpty)
        #expect(grid.noMatchFrame.minY == grid.frame(at: 19).maxY + GridMetrics.rowGap)
        #expect(grid.collectionViewContentSize.height == plainHeight + layout.headings[0].height)
        grid.dated = nil
        #expect(grid.frame(at: 0) == grid.metrics.cellFrame(at: 0))
        #expect(grid.noMatchFrame == plainRow)
    }

    @Test("星级默认高星在前，同星级保留自然顺序")
    func rating() {
        let files = ["1.jpg", "2.jpg", "10.jpg", "20.jpg"].map { item($0) }
        let ratings = [files[0].url: 2, files[1].url: 5, files[2].url: 5]
        let descending = ItemSortOrder.nameAscending.switching(to: .rating)
        #expect(!descending.ascending)
        let ranked = ItemSorter.sorted(files, by: descending, capture: [:], ratings: ratings)
        #expect(ranked == [1, 2, 0, 3].map { files[$0] })
        let reversed = ItemSorter.sorted(files, by: .init(key: .rating, ascending: true), capture: [:], ratings: ratings)
        #expect(reversed == [3, 0, 1, 2].map { files[$0] })
    }
}

extension SortModelTests {
    @Test("排序弹层按选项适高，六组出现日期跳转，短窗尊重可用高度")
    func arrangementMenuSize() {
        let model = makeModel(NamedCaptureReader([:]).reader)
        model.viewMode = .grid
        model.subfolders = (1...6).map { day in
            Subfolder(url: pureFolder.appendingPathComponent(String(day)), fileID: nil,
                      addedDate: Date(timeIntervalSince1970: Double(day) * 86_400))
        }
        func height(_ grouping: DateGrouping, sort: SortKey = .name) -> CGFloat {
            model.dateGrouping = grouping
            model.sortOrder = .init(key: sort, ascending: true)
            let menu = ArrangementMenu(model: model)
            let size = NSHostingView(rootView: menu).fittingSize
            #expect(size.width == 320)
            #expect(NSHostingView(rootView: menu.frame(maxHeight: 230)).fittingSize == CGSize(width: 320, height: 230))
            return size.height
        }
        let basic = height(.none)
        let grouped = height(.month)
        #expect(ArrangementMenu(model: model).dateJumpEntries == nil)
        let jump = height(.day)
        #expect(ArrangementMenu(model: model).dateJumpEntries?.groups.count == 6)
        model.viewMode = .gallery
        #expect(ArrangementMenu(model: model).dateJumpEntries == nil)
        model.viewMode = .grid
        // 1154：日期跳转与恢复默认排序共用页脚。排序方式不影响分组那几行。
        #expect(basic < grouped && grouped == jump)
        #expect(height(.day, sort: .rating) == jump)
        for sort in [SortKey.captureTime, .added, .created, .modified] {
            #expect(height(.day, sort: sort) == jump)
        }
        #expect(height(.none) == basic)
    }

    @Test("所有目录共用分组，换排序只改组内先后，跳组不改变已选，恢复默认顺序后仍分组")
    func folderGrouping() async throws {
        let dir = try CaptureFixtures.folder(), other = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: other) }
        let records = ["a.jpg": taken(86_410), "b.jpg": taken(4), "c.jpg": taken(2), "d.jpg": taken(86_420)]
        let model = makeModel(NamedCaptureReader(records).reader)
        open(model, dir, items(in: dir))
        #expect(await T5.waitFor { model.captureComplete })
        model.setViewMode(.grid)
        let first = model.items[0].url
        model.setGridSelection(.single(first))
        model.applyDateGrouping(.day, newestFirst: false)
        #expect(model.items.map(\.name) == ["b.jpg", "c.jpg", "a.jpg", "d.jpg", "e.jpg"])
        model.jumpToDate(model.items[4].url)
        #expect(model.grid.focus == model.items[4].url && model.grid.selection == [first])
        model.applySort(.init(key: .captureTime, ascending: false))
        #expect(model.items.map(\.name) == ["b.jpg", "c.jpg", "d.jpg", "a.jpg", "e.jpg"])
        model.resetSortToDefault()
        #expect(!model.groupsNewestFirst && model.dateGrouping == .day)
        open(model, other, items(in: other))
        #expect(model.dateGrouping == .day && !model.groupsNewestFirst)
        open(model, dir, items(in: dir))
        #expect(model.dateGrouping == .day && !model.groupsNewestFirst)
    }

    @Test("按星级看图，降星下一张仍为原第二项，回网格重排")
    func deferredRatings() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = makeModel(NamedCaptureReader(Self.records).reader)
        let files = items(in: dir)
        open(model, dir, files)
        #expect(await T5.waitFor { model.captureComplete && model.ratingsLoaded })
        model.setViewMode(.gallery)
        model.ratings = [files[0].url: 5, files[1].url: 4]
        model.applySort(.init(key: .rating, ascending: false))
        model.select(0)
        model.ratings[files[0].url] = 1
        model.ratingsDidChange()
        #expect(model.items[0] == files[0])
        model.next()
        #expect(model.current == files[1])
        model.backToOverview()
        #expect(model.isGrid && model.items[0] == files[1] && model.grid.focus == files[1].url)
    }
}

extension SortTests {
    @Test("VA5-64：添加、创建互不替代，同一秒按自然名称，缺失两向置末，不借用拍摄时间")
    func independentFileDates() throws {
        let epoch = Date(timeIntervalSince1970: 0)
        let later = epoch.addingTimeInterval(86_400)
        let dates: [(Date?, Date?)] = [(later, nil), (epoch, later), (epoch, later), (nil, epoch.addingTimeInterval(1)), (nil, nil)]
        let files = zip(["1.jpg", "2.jpg", "10.jpg", "11.mp4", "20.jpg"], dates).map { name, date in
            let base = item(name)
            return MediaItem(url: base.url, format: base.format, fileSize: 1, modificationDate: later,
                             creationDate: date.0, addedDate: date.1)
        }
        let capture = [files[4].url: taken(500)]
        for (key, ascending, expected) in [(SortKey.created, true, [1, 2, 0, 3, 4]),
                                           (.created, false, [0, 1, 2, 3, 4]),
                                           (.added, true, [3, 1, 2, 0, 4]),
                                           (.added, false, [1, 2, 3, 0, 4])] {
            let order = ItemSortOrder(key: key, ascending: ascending)
            let sorted = ItemSorter.sorted(files, by: order, capture: capture)
            #expect(sorted == expected.map { files[$0] })
            let rule = GroupRule(unit: .day, date: GroupDate(sort: key), newestFirst: !ascending)
            let grid = GridEntries(folders: [], items: rule.arrange(sorted, capture: capture), rule: rule, capture: capture, sort: order)
            #expect(grid.groups.last == MediaDateSection(title: String(localized: "日期未知"), detail: rule.date == .added ? GroupDateKind.added.missing : GroupDateKind.created.missing, range: 3..<5))
            let decoded = try JSONDecoder().decode(ItemSortOrder.self, from: JSONEncoder().encode(order))
            #expect(decoded == order)
        }
    }
}

extension SortModelTests {
    @Test("VA5-64～67：换分组日期改变分组，换排序不改变，保留勾选和焦点，重新加载偏好")
    func sharedFileDateGrouping() async throws {
        let dir = try CaptureFixtures.folder(), other = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: other) }
        let defaults = T5.suite().defaults
        let model = makeModel(NamedCaptureReader(Self.records).reader, settings: AppSettings(defaults: defaults))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let files = items(in: dir, ["a.jpg", "b.jpg", "c.jpg"]).enumerated().map { i, f in
            MediaItem(url: f.url, format: f.format, fileSize: 1, modificationDate: now,
                      creationDate: now.addingTimeInterval(Double(2 - i) * 86_400),
                      addedDate: now.addingTimeInterval(Double(i) * 86_400))
        }
        open(model, dir, files)
        model.setViewMode(.grid)
        model.setGridSelection(.single(files[1].url))
        model.applyDateGrouping(.day, date: .added, newestFirst: true)
        model.applySort(.init(key: .added, ascending: false))
        #expect(model.gridEntryURLs == files.reversed().map(\.url))
        #expect(model.gridEntries.groups.count == 3)
        #expect(await T5.waitFor { model.captureComplete })
        #expect(model.gridEntryURLs == files.reversed().map(\.url))
        model.applySort(.init(key: .created, ascending: false))
        #expect(model.gridEntryURLs == files.reversed().map(\.url))
        model.applyDateGrouping(.day, date: .created)
        #expect(model.gridEntryURLs == files.map(\.url))
        #expect(model.grid.focus == files[1].url && model.grid.selection == [files[1].url])
        model.applyDateGrouping(.day, date: .modified)
        #expect(model.gridEntries.groups.map(\.range) == [0..<3])
        model.applySort(.init(key: .added, ascending: false))
        let next = makeModel(NamedCaptureReader([:]).reader, settings: AppSettings(defaults: defaults))
        open(next, other, items(in: other))
        #expect(next.sortOrder == model.sortOrder && next.dateGrouping == .day && next.groupDate == .modified && next.groupsNewestFirst)
        next.resetSortToDefault()
        #expect(next.sortOrder == .nameAscending && next.groupDate == .modified && next.dateGrouping == .day)
    }
}
