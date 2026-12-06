import Foundation
import Testing
@testable import Yilan

// v0.7 B4：拍摄信息索引的驱动（技术方案第三部分 3.1.3 至 3.1.6、第 7 节）。
// 用假的读取器控制时间、数读取次数；文件只在内存里造（不碰磁盘），文件夹是真的临时目录（内置盘，4 路）

/// 假的读取器：记下每次读的文件和是不是内嵌预览那一遍；可以让某些文件慢、卡住
private final class FakeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(url: URL, fallback: Bool)] = []
    var delay: Duration = .zero
    /// 这些文件名卡住（睡很久，模拟网络盘断开）
    var hang: Set<String> = []
    /// 这些文件第一遍读不出宽高（系统读不出属性的 RAW）
    var noProperties: Set<String> = []

    var reader: CaptureScheduler.Reader {
        { [self] item, fallback in
            lock.withLock { calls.append((item.url, fallback)) }
            if hang.contains(item.name) { try? await Task.sleep(for: .seconds(30)) }
            if delay > .zero { try? await Task.sleep(for: delay) }
            if noProperties.contains(item.name), !fallback { return CaptureRecord() }
            return CaptureRecord(camera: "Cam \(item.name)", displayWidth: 30, displayHeight: 20)
        }
    }

    func count(_ name: String) -> Int { lock.withLock { calls.filter { $0.url.lastPathComponent == name }.count } }
    var total: Int { lock.withLock { calls.count } }
    var order: [(name: String, fallback: Bool)] { lock.withLock { calls.map { ($0.url.lastPathComponent, $0.fallback) } } }
}

private func memItem(_ folder: URL, _ name: String, size: Int64 = 100, modified: Double = 1_000_000, id: UInt64? = nil) -> MediaItem {
    let url = folder.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: size,
                     modificationDate: Date(timeIntervalSince1970: modified), fileID: id)
}

/// 收集 deliver 交上来的东西
private final class Sink: @unchecked Sendable {
    private let lock = NSLock()
    private var batches: [[(MediaItem, CaptureRecord)]] = []
    func add(_ b: [(MediaItem, CaptureRecord)]) { lock.withLock { batches.append(b) } }
    var all: [(MediaItem, CaptureRecord)] { lock.withLock { batches.flatMap { $0 } } }
    var sizes: [Int] { lock.withLock { batches.map(\.count) } }
}

private let schedulerFolder = URL(fileURLWithPath: "/tmp/yilan-capture-scheduler")

@Suite("拍摄信息索引：调度（B4）")
struct CaptureSchedulerTests {
    @Test("全部读到、每个只读一次；攒够一批才交；第一遍读不出属性的 RAW 排在最后走内嵌预览")
    func readsAllAndFallbackLast() async {
        let fake = FakeReader()
        fake.noProperties = ["x3.X3F", "y.ARW"]
        let items = (0..<50).map { memItem(schedulerFolder, "f\($0).jpg") } + [memItem(schedulerFolder, "x3.X3F"), memItem(schedulerFolder, "y.ARW")]
        let sink = Sink()
        let scheduler = CaptureScheduler(reader: fake.reader)
        let outcome = await scheduler.run(items.shuffled(), lanes: 4, fallbackLanes: 2, flushEvery: 20, flushInterval: .seconds(60)) { sink.add($0) }
        #expect(outcome == CaptureScheduler.Outcome(read: 52, timedOut: 0, diskGone: false, cancelled: false))
        #expect(Set(sink.all.map(\.0.url)) == Set(items.map(\.url)) && sink.all.count == 52)
        #expect(sink.sizes.dropLast().allSatisfy { $0 >= 20 })
        #expect(items.allSatisfy { fake.count($0.name) == (fake.noProperties.contains($0.name) ? 2 : 1) })
        // 内嵌预览那一遍在全部普通文件之后
        let order = fake.order
        let firstFallback = order.firstIndex { $0.fallback }!
        #expect(order[..<firstFallback].count == 52 && order[firstFallback...].allSatisfy(\.fallback))
        #expect(sink.all.first { $0.0.name == "x3.X3F" }?.1.displayWidth == 30)
    }

    @Test("翻图时让位：在忙期间同时在读的只有 1 路；不忙时 4 路")
    func yieldsToBrowsing() async {
        let fake = FakeReader()
        fake.delay = .milliseconds(15)
        let scheduler = CaptureScheduler(yieldWindow: .milliseconds(300), reader: fake.reader)
        let items = (0..<120).map { memItem(schedulerFolder, "f\($0).jpg") }
        let run = Task { await scheduler.run(items, lanes: 4, fallbackLanes: 1) { _ in } }
        try? await Task.sleep(for: .milliseconds(80))
        #expect(scheduler.takePeakReads() == 4)
        // 一直在翻图：每 0.1 秒一张
        scheduler.noteUserActivity()
        try? await Task.sleep(for: .milliseconds(60))   // 已经开始的几次读完
        _ = scheduler.takePeakReads()
        for _ in 0..<5 {
            scheduler.noteUserActivity()
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(scheduler.isBusy)
        #expect(scheduler.takePeakReads() == 1)
        let outcome = await run.value
        #expect(outcome.read == 120 && fake.total == 120)
    }

    @Test("单个文件超时放弃、记空记录、接着读；连续 2 个超时认为盘不在了：剩下的全部记成空记录")
    func timeouts() async {
        let fake = FakeReader()
        fake.hang = ["b.jpg"]
        let one = (["a", "b", "c", "d"]).map { memItem(schedulerFolder, "\($0).jpg") }
        let sink = Sink()
        let scheduler = CaptureScheduler(fileTimeout: .milliseconds(150), reader: fake.reader)
        let start = ContinuousClock.now
        var outcome = await scheduler.run(one, lanes: 1, fallbackLanes: 1, flushEvery: 1) { sink.add($0) }
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(outcome.timedOut == 1 && !outcome.diskGone && outcome.read == 3)
        #expect(sink.all.first { $0.0.name == "b.jpg" }?.1 == CaptureRecord())
        #expect(sink.all.first { $0.0.name == "c.jpg" }?.1.camera == "Cam c.jpg")

        fake.hang = ["p.jpg", "q.jpg"]
        let gone = ["o", "p", "q", "r", "s", "t"].map { memItem(schedulerFolder, "\($0).jpg") }
        let sink2 = Sink()
        outcome = await scheduler.run(gone, lanes: 1, fallbackLanes: 1, flushEvery: 1) { sink2.add($0) }
        #expect(outcome.diskGone && outcome.timedOut == 2)
        #expect(Set(sink2.all.map(\.0.name)) == Set(gone.map(\.name)) && sink2.all.count == 6)
        #expect(fake.count("r.jpg") == 0 && fake.count("s.jpg") == 0)   // 没再去读
        #expect(sink2.all.filter { ["r.jpg", "s.jpg", "t.jpg"].contains($0.0.name) }.allSatisfy { $0.1 == CaptureRecord() })
    }

    @Test("取消：不等卡住的那次读完，马上结束，不再交结果")
    func cancel() async {
        let fake = FakeReader()
        fake.hang = Set((0..<10).map { "f\($0).jpg" })
        let sink = Sink()
        let scheduler = CaptureScheduler(fileTimeout: .seconds(20), reader: fake.reader)
        let items = (0..<10).map { memItem(schedulerFolder, "f\($0).jpg") }
        let task = Task { await scheduler.run(items, lanes: 4, fallbackLanes: 1) { sink.add($0) } }
        try? await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        task.cancel()
        let outcome = await task.value
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(outcome.cancelled && sink.all.isEmpty && fake.total == 4)
    }
}

@Suite("拍摄信息索引：CaptureMemo（B4）")
struct CaptureMemoTests {
    @Test("按路径 + 大小 + 修改时间记：文件一变就对不上；超过上限按整个文件夹丢最久没用的")
    func memo() {
        let memo = CaptureMemo(limit: 5)
        let a = URL(fileURLWithPath: "/tmp/memo-a"), b = URL(fileURLWithPath: "/tmp/memo-b"), c = URL(fileURLWithPath: "/tmp/memo-c")
        let record = CaptureRecord(camera: "X")
        let x = memItem(a, "x.jpg")
        memo.store(record, for: x)
        #expect(memo.lookup(x) == record)
        #expect(memo.lookup(memItem(a, "x.jpg", size: 101)) == nil)
        #expect(memo.lookup(memItem(a, "x.jpg", modified: 2)) == nil)
        #expect(memo.lookup(memItem(b, "x.jpg")) == nil)
        for i in 0..<2 { memo.store(record, for: memItem(b, "\(i).jpg")) }
        for i in 0..<2 { memo.store(record, for: memItem(c, "\(i).jpg")) }
        #expect(memo.count == 5)
        _ = memo.lookup(x)                                   // a 刚用过，最久没用的是 b
        memo.store(record, for: memItem(c, "2.jpg"))
        #expect(memo.count == 4 && memo.lookup(memItem(b, "0.jpg")) == nil && memo.lookup(x) == record)
        #expect(memo.lookup(memItem(c, "2.jpg")) == record)
        // 只剩一个文件夹也满了：不再记
        let solo = CaptureMemo(limit: 2)
        for i in 0..<3 { solo.store(record, for: memItem(a, "\(i).jpg")) }
        #expect(solo.count == 2 && solo.lookup(memItem(a, "2.jpg")) == nil)
        #expect(CaptureMemo.limit == 20_000)
    }
}

@Suite("拍摄信息索引：模型（B4）", .serialized)
@MainActor
struct CaptureIndexModelTests {
    private func folder() throws -> URL { try CaptureFixtures.folder() }

    private func model(_ fake: FakeReader, memo: CaptureMemo = CaptureMemo(), timeout: Duration = .seconds(10)) -> BrowserModel {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(fileTimeout: timeout, reader: fake.reader)
        m.captureMemo = memo
        return m
    }

    private func open(_ m: BrowserModel, _ folder: URL, _ items: [MediaItem]) {
        m.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: items.isEmpty ? nil : 0))
    }

    @Test("打开文件夹：全部文件读进表（含视频），每个一次；factsRevision 跟着变，事实表里有拍摄信息")
    func readsFolder() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = FakeReader()
        let m = model(fake)
        let items = ["a.jpg", "b.heic", "c.mov", "d.ARW"].map { memItem(dir, $0) }
        open(m, dir, items)
        let before = m.factsRevision
        #expect(await T5.waitFor { m.captureComplete })
        #expect(Set(m.captureRecords.keys) == Set(items.map(\.url)) && m.capturePending.isEmpty)
        #expect(items.allSatisfy { fake.count($0.name) == 1 })
        #expect(m.factsRevision > before)
        #expect(m.factsTable().facts.map { $0.capture?.camera } == items.map { "Cam \($0.name)" })
        #expect(m.captureProgress == nil && m.captureLoadTask == nil)
    }

    @Test("0.3 秒内读完的不出进度（5 个、1,000 个都是）；超过的才出，读完收起")
    func progressOnlyWhenSlow() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        for count in [5, 1000] {
            let m = model(FakeReader())
            open(m, dir, (0..<count).map { memItem(dir, String(format: "f%04d.jpg", $0)) })
            var everShown = false
            for _ in 0..<1000 where !m.captureComplete {
                everShown = everShown || m.captureProgress != nil
                try? await Task.sleep(for: .milliseconds(2))
            }
            #expect(m.captureComplete && !everShown, "\(count) 个")
        }
        let slow = FakeReader()
        slow.delay = .milliseconds(120)
        let m = model(slow)
        open(m, dir, (0..<16).map { memItem(dir, "s\($0).jpg") })
        #expect(await T5.waitFor { m.captureProgress != nil })
        #expect(m.captureProgress?.total == 16 && !m.captureComplete)
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.captureProgress == nil)
    }

    @Test("回到看过的文件夹不重读（CaptureMemo）：apply 返回时表里就有了")
    func memoHit() async throws {
        let dirA = try folder(), dirB = try folder()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let fake = FakeReader()
        let m = model(fake)
        let a = ["1.jpg", "2.jpg", "3.mov"].map { memItem(dirA, $0) }
        open(m, dirA, a)
        #expect(await T5.waitFor { m.captureComplete })
        open(m, dirB, [memItem(dirB, "x.jpg")])
        #expect(m.captureRecords.keys.allSatisfy { $0.deletingLastPathComponent().path == dirB.path })
        #expect(await T5.waitFor { m.captureComplete })
        let reads = fake.total
        open(m, dirA, a)
        #expect(Set(m.captureRecords.keys) == Set(a.map(\.url)))   // 同步就有
        #expect(await T5.waitFor { m.captureComplete })
        #expect(fake.total == reads)
    }

    @Test("换文件夹：上一个的读取被取消，结果不串进新文件夹")
    func cancelOnFolderChange() async throws {
        let dirA = try folder(), dirB = try folder()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let fake = FakeReader()
        fake.delay = .milliseconds(80)
        let m = model(fake)
        open(m, dirA, (0..<40).map { memItem(dirA, "a\($0).jpg") })
        #expect(await T5.waitFor { fake.total > 0 })
        let b = (0..<3).map { memItem(dirB, "b\($0).jpg") }
        open(m, dirB, b)
        #expect(await T5.waitFor { m.captureComplete })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(Set(m.captureRecords.keys) == Set(b.map(\.url)))
        #expect(fake.total < 40 + 3)
    }

    @Test("增量：新来的读一次；改写的返回前就删了旧记录再重读；删掉的记录消失；改名不重读")
    func incremental() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = FakeReader()
        fake.delay = .milliseconds(30)
        let m = model(fake)
        let a = memItem(dir, "a.jpg", id: 1), b = memItem(dir, "b.jpg", id: 2), c = memItem(dir, "c.jpg", id: 3), d = memItem(dir, "d.mov", id: 4)
        open(m, dir, [a, b, c, d])
        #expect(await T5.waitFor { m.captureComplete })
        #expect(fake.total == 4)

        // b 被改写，c 被删，d 改名成 e，新来 f
        let b2 = memItem(dir, "b.jpg", size: 200, modified: 2_000_000, id: 2)
        let e = memItem(dir, "e.mov", id: 4)
        let f = memItem(dir, "f.jpg", id: 6)
        let revision = m.factsRevision
        m.applySync([a, b2, e, f])
        // 同步：返回前旧记录已经删掉，不在了的也删了，改名的已经搬过去
        #expect(m.captureRecords[b.url] == nil && m.captureStamps[b.url] == nil)
        #expect(m.captureRecords[c.url] == nil && m.captureRecords[d.url] == nil)
        #expect(m.captureRecords[e.url]?.camera == "Cam d.mov")
        #expect(m.factsRevision > revision)
        #expect(await T5.waitFor { m.capturePending.isEmpty && m.captureLoadTask == nil })
        #expect(m.captureRecords[b2.url] != nil && m.captureStamps[b2.url] == CaptureStamp(b2))
        #expect(m.captureRecords[f.url]?.camera == "Cam f.jpg")
        #expect(fake.count("b.jpg") == 2 && fake.count("f.jpg") == 1 && fake.count("e.mov") == 0 && fake.count("d.mov") == 1)
        #expect(Set(m.captureRecords.keys) == Set([a, b2, e, f].map(\.url)))

        // 读的期间又改了：读回来的旧版本丢掉，只认新版本
        fake.delay = .milliseconds(150)
        let b3 = memItem(dir, "b.jpg", size: 300, modified: 3_000_000, id: 2)
        m.applySync([a, b3, e, f])
        try? await Task.sleep(for: .milliseconds(40))
        let b4 = memItem(dir, "b.jpg", size: 400, modified: 4_000_000, id: 2)
        m.applySync([a, b4, e, f])
        #expect(m.captureRecords[b.url] == nil)
        #expect(await T5.waitFor { m.capturePending.isEmpty && m.captureLoadTask == nil })
        #expect(m.captureStamps[b.url] == CaptureStamp(b4))
    }

    @Test("盘断开：连续 2 个超时后剩下的按无记录，读取结束；之后新来的也不再读")
    func diskGone() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = FakeReader()
        let names = (0..<12).map { "g\($0).jpg" }
        fake.hang = Set(names)
        let m = model(fake, timeout: .milliseconds(150))
        let items = names.map { memItem(dir, $0) }
        open(m, dir, items)
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.captureDiskGone && Set(m.captureRecords.keys) == Set(items.map(\.url)))
        #expect(m.captureRecords.values.allSatisfy { $0 == CaptureRecord() })
        #expect(fake.total <= 8)   // 4 路各卡住一个、再各取一个就停了
        let fresh = memItem(dir, "new.jpg")
        m.applySync(items + [fresh])
        #expect(await T5.waitFor { m.captureRecords[fresh.url] != nil })
        #expect(fake.count("new.jpg") == 0)
    }

    @Test("翻图（select）时调度器进入让位")
    func selectNotesActivity() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = model(FakeReader())
        open(m, dir, ["a.jpg", "b.jpg"].map { memItem(dir, $0) })
        m.select(1)
        #expect(m.captureScheduler.isBusy)
    }
}
