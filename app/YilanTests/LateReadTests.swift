import Foundation
import Testing
@testable import Yilan

// 后台读到的旧值晚到：不能盖掉用户刚改的（0.9.1 B1、B2）。
// 用能卡住的读取函数，读完不交、由测试放行，不靠时间

/// 读完先拿着，放行才交回去
private actor Gate {
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var arrivals = 0

    func pass() async {
        arrivals += 1
        if !open { await withCheckedContinuation { waiters.append($0) } }
    }
    func arrived() -> Int { arrivals }
    func release() {
        open = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
    /// 等到有 n 次读完、卡在这里
    func waitArrivals(_ n: Int = 1) async -> Bool {
        for _ in 0..<500 where arrivals < n { try? await Task.sleep(for: .milliseconds(10)) }
        return arrivals >= n
    }
}

@Suite("后台读到的旧值晚到", .serialized)
@MainActor
struct LateReadTests {
    private let names = ["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"]

    private func make(_ gate: Gate?, tags: Gate? = nil, grid: Bool = false) throws -> (BrowserModel, URL) {
        let dir = try MetaFixtures.copy(names)
        let d = T5.suite().defaults
        let model = BrowserModel(settings: AppSettings(defaults: d), recents: RecentFolders(defaults: T5.suite().defaults))
        if let gate { model.ratingReader = { items, index in
            let read = BrowserModel.readChunk(items, sidecars: index)
            await gate.pass()
            return read
        } }
        if let tags { model.tagReader = { urls in
            let read = FinderTags.readChunk(urls)
            await tags.pass()
            return read
        } }
        try open(model, dir)
        if grid { model.setViewMode(.grid) }
        return (model, dir)
    }

    private func open(_ model: BrowserModel, _ dir: URL) throws {
        let items = try FolderScanner.scan(folder: dir)
        model.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0,
                                         sidecars: SidecarIndex.scan(folder: dir, media: items)))
    }

    private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem { try #require(m.allItems.first { $0.name == name }) }
    private func disk(_ dir: URL, _ name: String) -> Int? {
        let side = dir.appendingPathComponent(name).deletingPathExtension().appendingPathExtension("xmp")
        return (try? Data(contentsOf: side)).flatMap { try? XMPPacket(data: $0).rating }
    }

    @Test("刚打开就评星：写完以后旧值才到，界面仍是新星级；再评一次又撤销，回到第一次评的")
    func ratingSurvivesLateRead() async throws {
        let gate = Gate()
        let (m, dir) = try make(gate)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #require(await gate.waitArrivals())
        let target = try item(m, "aurora.jpg")
        m.setRating(4, for: target, old: 0, recordUndo: true)
        await m.flushRatingWrites()
        try #require(await T5.waitFor { m.pendingRatingWrites == 0 })
        await gate.release()
        try #require(await T5.waitFor { m.ratingsLoaded })
        #expect(m.displayRating(for: target) == 4 && disk(dir, "aurora.jpg") == 4)
        m.setRating(2, for: target, old: 4, recordUndo: true)
        await m.undoLast()
        try #require(await T5.waitFor { m.pendingRatingWrites == 0 })
        #expect(m.displayRating(for: target) == 4 && disk(dir, "aurora.jpg") == 4)
    }

    @Test("评星新建了 .xmp 以后才读到这一批：按新的小文件读，不当成没有")
    func readsNewSidecar() async throws {
        let gate = Gate()
        let (m, dir) = try make(nil)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #require(await T5.waitFor { m.ratingsLoaded })
        // 当前这一张先单独读，接着等首张图，最后才读一批：在这之间评星写完
        m.resetRatings()
        let seen = LockedBox<SidecarIndex?>(nil)
        m.ratingReader = { items, index in
            seen.set(index)
            await gate.pass()
            return BrowserModel.readChunk(items, sidecars: index)
        }
        await gate.release()
        m.loadRatings()
        m.sidecars.noteWritten(dir.appendingPathComponent("aurora.xmp"))
        try #require(await T5.waitFor { m.ratingsLoaded })
        let index = try #require(seen.get())
        let rated = try item(m, "aurora.jpg")
        #expect(index.readURL(for: rated) != nil)
    }

    @Test("别的软件改了星级：先开始的读取后到，不盖掉重新读到的")
    func laterReadWins() async throws {
        let gate = Gate()
        let (m, dir) = try make(gate)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #require(await gate.waitArrivals())
        let target = try item(m, "aurora.jpg")
        m.ratingReader = { items, _ in items.map { ($0.url, RatingInfo(value: 5)) } }
        m.rereadRatings([target])
        try #require(await T5.waitFor { m.displayRating(for: target) == 5 })
        await gate.release()
        try #require(await T5.waitFor { m.ratingsLoaded })
        #expect(m.displayRating(for: target) == 5)
    }

    @Test("批量评星时星级还没读完：放行后选中的都写进文件")
    func batchWaitsThenWrites() async throws {
        let gate = Gate()
        let (m, dir) = try make(gate, grid: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #require(await gate.waitArrivals())
        try rateTwo(m)
        try #require(await gate.waitArrivals(2))
        let flush = Task { await m.flushRatingWrites() }
        await gate.release()
        await flush.value
        #expect(disk(dir, "IMG_2052.jpg") == 3 && disk(dir, "aurora.jpg") == 3 && disk(dir, "IMG_2034.jpg") == nil)
        let rated = [try item(m, "IMG_2052.jpg"), try item(m, "aurora.jpg")]
        #expect(rated.allSatisfy { m.displayRating(for: $0) == 3 })
    }

    @Test("批量评星还在补读星级就换了文件夹：仍写进原来的文件，不混进新文件夹")
    func batchSurvivesFolderChange() async throws {
        let gate = Gate()
        let (m, dir) = try make(gate, grid: true)
        let elsewhere = try MetaFixtures.copy(["harbor_night.png"])
        defer { for d in [dir, elsewhere] { try? FileManager.default.removeItem(at: d) } }
        try #require(await gate.waitArrivals())
        try rateTwo(m)
        try #require(await gate.waitArrivals(2))
        try open(m, elsewhere)
        await gate.release()
        await m.flushRatingWrites()
        #expect(disk(dir, "IMG_2052.jpg") == 3 && disk(dir, "aurora.jpg") == 3)
        #expect(m.ratings.keys.allSatisfy { $0.lastPathComponent == "harbor_night.png" })
    }

    @Test("批量评星还在补读星级就移动这些文件：先写完星级再动")
    func moveWaitsForPendingBatch() async throws {
        let gate = Gate()
        let (m, dir) = try make(gate, grid: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #require(await gate.waitArrivals())
        let picked = [try item(m, "IMG_2052.jpg"), try item(m, "aurora.jpg")]
        try rateTwo(m)
        let plan = Task { await m.planUnits(for: picked, action: .move) }
        try #require(await gate.waitArrivals(2))
        await gate.release()
        let planned = await plan.value
        #expect(planned.units.count == 2 && disk(dir, "IMG_2052.jpg") == 3 && disk(dir, "aurora.jpg") == 3)
    }

    @Test("星级还在写就离开又回来：写完后界面显示新星级")
    func returnsWhileWriting() async throws {
        let (m, dir) = try make(nil)
        let elsewhere = try MetaFixtures.copy(["harbor_night.png"])
        defer { for d in [dir, elsewhere] { try? FileManager.default.removeItem(at: d) } }
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(400))
        m.setRating(4, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        try open(m, elsewhere)
        try open(m, dir)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.flushRatingWrites()
        let back = try item(m, "aurora.jpg")
        #expect(m.displayRating(for: back) == 4)
    }

    @Test("打标签以后旧的标签才读到：界面仍是新标签")
    func tagSurvivesLateRead() async throws {
        let gate = Gate()
        let (m, dir) = try make(nil, tags: gate)
        defer { try? FileManager.default.removeItem(at: dir) }
        try #require(await gate.waitArrivals())
        let target = try #require(m.current)
        m.toggleTag(.color(.red), source: .menu)
        try #require(await T5.waitFor { !m.tagWriteBusy && !m.displayedTags(for: target).isEmpty })
        await gate.release()
        try #require(await T5.waitFor { m.tagsLoaded })
        #expect(m.displayedTags(for: target).map(\.key) == [.color(.red)])
        // 撤销以后，写之前开始的重读也不能把标签带回来
        let second = Gate()
        m.tagReader = { urls in
            let read = FinderTags.readChunk(urls)
            await second.pass()
            return read
        }
        m.rereadTags([target.url])
        try #require(await second.waitArrivals())
        await m.undoLast()
        #expect(m.displayedTags(for: target).isEmpty)
        await second.release()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(m.displayedTags(for: target).isEmpty && FinderTags.read(target.url)?.isEmpty == true)
    }

    @Test("锁定状态：先开始读的后到，不盖掉更新的")
    func protectionOrder() throws {
        let (m, dir) = try make(nil)
        defer { try? FileManager.default.removeItem(at: dir) }
        m.resetProtection()
        let url = try item(m, "aurora.jpg").url
        let early = m.protectionOrder.begin(), late = m.protectionOrder.begin()
        m.applyProtection(checked: [url], locked: [url], from: late)
        m.applyProtection(checked: [url], locked: [], from: early)
        #expect(m.isFileLocked(url))
    }

    private func rateTwo(_ m: BrowserModel) throws {
        var state = GridSelectionState()
        state.selection = Set(try ["IMG_2052.jpg", "aurora.jpg"].map { try item(m, $0).url })
        m.setGridSelection(state, scrollToFocus: false)
        try #require(m.isMultiSelection)
        m.rateSelection(3)
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func set(_ v: T) { lock.withLock { value = v } }
    func get() -> T { lock.withLock { value } }
}
