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

private extension LockedBox where T == Set<String> {
    func insert(_ s: String) { lock.withLock { _ = value.insert(s) } }
}

/// 打星和移动、删除、换文件夹撞在一起（0.9.1 B2，代码审核的重现测试）
@Suite("打星还没写完就做别的", .serialized)
@MainActor
struct RatingQueueTests {
    private func open(_ m: BrowserModel, _ dir: URL) throws {
        let items = try FolderScanner.scan(folder: dir)
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0, sidecars: SidecarIndex.scan(folder: dir, media: items)))
    }
    private func gated(_ gate: Gate) -> @Sendable ([MediaItem], SidecarIndex) async -> [(URL, RatingInfo)] {
        { items, index in let r = BrowserModel.readChunk(items, sidecars: index); await gate.pass(); return r }
    }
    private func make(_ dir: URL, _ gate: Gate?) throws -> BrowserModel {
        let m = BrowserModel(settings: AppSettings(defaults: T5.suite().defaults), recents: RecentFolders(defaults: T5.suite().defaults))
        if let gate { m.ratingReader = gated(gate) }
        try open(m, dir)
        m.setViewMode(.grid)
        return m
    }
    private func item(_ m: BrowserModel, _ n: String) throws -> MediaItem { try #require(m.allFiles.first { $0.name == n }) }
    private func disk(_ dir: URL, _ n: String) throws -> Int {
        let items = try FolderScanner.scan(folder: dir)
        return RatingFileIO.read(try #require(items.first { $0.name == n }), sidecars: SidecarIndex.scan(folder: dir, media: items)).value
    }
    private func pre(_ dir: URL, _ n: String, _ v: Int) throws {
        let items = try FolderScanner.scan(folder: dir)
        _ = try RatingFileIO.write(v, for: try #require(items.first { $0.name == n }), mode: .sidecar, sidecars: SidecarIndex.scan(folder: dir, media: items))
    }
    private func rate(_ m: BrowserModel, _ names: [String], _ v: Int) throws {
        var s = GridSelectionState()
        s.selection = Set(try names.map { try item(m, $0).url })
        m.setGridSelection(s, scrollToFocus: false)
        m.rateSelection(v)
    }
    private func idle(_ m: BrowserModel) async { _ = await T5.waitFor { m.pendingRatingWrites == 0 }; await m.ratingWriter.waitUntilIdle() }
    private let names = ["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"]
    private func trashTo(_ bin: URL) -> @Sendable (URL) throws -> URL {
        { u in let t = bin.appendingPathComponent(u.lastPathComponent); try FileManager.default.moveItem(at: u, to: t); return t }
    }

    @Test("批量评星还在补读就批量删除：星级跟着进废纸篓，原处不留 .xmp")
    func batchDeleteWaits() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), bin = try pairTmpFolder("bin", [])
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        let picked = [try item(m, "IMG_2052.jpg"), try item(m, "aurora.jpg")]
        let plan = m.planUnitsIfReady(for: picked, action: .trash)   // requestBatchDelete 走的就是这一句
        #expect(plan == nil, "还有没排上的评星，不该当场给出删除计划")
        // 当场没有计划时，走会等的那条
        let del = Task {
            if let plan { await m.performBatchDelete(plan: plan, trash: trashTo(bin)) } else { await m.performBatchDelete(picked, trash: trashTo(bin)) }
        }
        try? await Task.sleep(for: .milliseconds(300))
        await gate.release()
        await del.value
        await idle(m)
        #expect(FileManager.default.fileExists(atPath: bin.appendingPathComponent("aurora.xmp").path))
    }

    @Test("单张评星后马上按删除，写完在确认框开着的时候：不留没主的 .xmp")
    func deleteTakesNewSidecar() async throws {
        let dir = try MetaFixtures.copy(names), bin = try pairTmpFolder("bin", [])
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(200))
        let a = try item(m, "aurora.jpg")
        m.setRating(4, for: a, old: 0, recordUndo: true)
        let ready = m.planUnitsIfReady(for: [a], action: .trash)
        let plan = if let ready { ready } else { await m.planUnits(for: [a], action: .trash) }
        await idle(m)
        await m.performDelete(a, plan: plan, trash: trashTo(bin))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("aurora.xmp").path))
        #expect(FileManager.default.fileExists(atPath: bin.appendingPathComponent("aurora.xmp").path))
    }

    @Test("换走又换回，补读才回来：撤销回到原来的 5 星", arguments: [3, 0])
    func leftAndBack(value: Int) async throws {
        let gate = Gate(), second = Gate(), dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png"])
        try pre(dir, "aurora.jpg", 5); try pre(dir, "IMG_2052.jpg", 5)
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], value)
        try #require(await gate.waitArrivals(2))
        m.ratingReader = gated(second)
        try open(m, other)
        try open(m, dir)
        await gate.release()
        try? await Task.sleep(for: .milliseconds(500))   // 这时回来后的读取还没交回
        await second.release()
        await idle(m)
        let after = try disk(dir, "aurora.jpg")
        #expect(after == value)
        // 按“已经离开”处理时没有撤销记录，也算对；有记录就必须回到 5 星
        if value != 0, m.canUndo {
            _ = await T5.waitFor { m.ratingsLoaded }
            await m.undoLast()
            await idle(m)
            #expect(try disk(dir, "aurora.jpg") == 5)
        }
    }

    private func pairs(_ names: [String], delay: Duration) throws -> (BrowserModel, URL, PairTestReader) {
        let files = names.flatMap { ["\($0).JPG", "\($0).ARW"] }
        let dir = try pairTmpFolder("rev", files)
        let r = PairTestReader(Dictionary(uniqueKeysWithValues: files.map { ($0, pcCam) }), delays: Dictionary(uniqueKeysWithValues: files.map { ($0, delay) }))
        return (try pairModel(dir, reader: r, grid: true), dir, r)
    }

    @Test("两个评星都没排上就换文件夹：后按的 5 星算数")
    func laterStarWinsAfterLeaving() async throws {
        let (m, dir, _) = try pairs(["A", "B", "C"], delay: .milliseconds(400))
        let other = try MetaFixtures.copy(["harbor_night.png"])
        try #require(await T5.waitFor { m.ratingsLoaded })
        try rate(m, ["A.JPG", "B.JPG", "C.JPG"], 3)
        m.setRating(5, for: try item(m, "C.JPG"), old: 3, recordUndo: true)
        try open(m, other)
        await idle(m)
        #expect(try disk(dir, "C.JPG") == 5 && disk(dir, "C.ARW") == 5)
    }

    @Test("换走又换回，旧文件夹那批还在核对：界面和文件一致；回来后新打的不被盖掉")
    func backWhileQueued() async throws {
        let (m, dir, _) = try pairs(["A", "B", "C", "D"], delay: .milliseconds(500))
        let other = try MetaFixtures.copy(["harbor_night.png"])
        try #require(await T5.waitFor { m.ratingsLoaded })
        try rate(m, ["A.JPG", "B.JPG", "C.JPG", "D.JPG"], 3)
        try open(m, other)
        _ = await T5.waitFor { m.ratingPlansPending == 0 }
        try open(m, dir)
        _ = await T5.waitFor { m.ratingsLoaded }
        let waiting = m.pendingRatingWrites
        m.setRating(5, for: try item(m, "D.JPG"), old: 0, recordUndo: true)
        await idle(m)
        #expect(try disk(dir, "D.JPG") == 5)
        #expect(try m.displayRating(for: item(m, "C.JPG")) == disk(dir, "C.JPG"))
    }

    @Test("同一文件夹：批量 3 星还在补读，接着单张打 5 星，5 星算数")
    func singleAfterBatch() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names)
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        m.setRating(5, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 5)
    }

    @Test("补读超过 3 秒时移动：一直等到写完再动，星级不丢")
    func moveWaitsPastThreeSeconds() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), dest = try pairTmpFolder("dest", [])
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        let picked = [try item(m, "IMG_2052.jpg"), try item(m, "aurora.jpg")]
        let move = Task { await m.performTransfer(.move, picked, to: dest) }
        try? await Task.sleep(for: .milliseconds(3500))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("aurora.jpg").path), "星级没写完就动了文件")
        await gate.release()
        await move.value
        await idle(m)
        _ = await T5.waitFor { m.ratingBatches.isEmpty }
        #expect(try disk(dest, "aurora.jpg") == 3)
    }

    @Test("换走以后写失败：有提示；本来就是 3 星的不重写")
    func failureAfterLeaving() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png"])
        try pre(dir, "aurora.jpg", 3)
        let side = dir.appendingPathComponent("aurora.xmp"), before = FileStamp(url: side)
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        try open(m, other)
        await gate.release()
        await idle(m)
        #expect(FileStamp(url: side) == before, "没变的星级被重写")
        // 再来一次，这次写不进去
        let g2 = Gate()
        m.ratingReader = gated(g2)
        try open(m, dir)
        try #require(await g2.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 1)
        try #require(await g2.waitArrivals(2))
        try open(m, other)
        m.hideToast()
        chmod(dir.path, 0o555)
        defer { chmod(dir.path, 0o755) }
        await g2.release()
        await idle(m)
        #expect(m.toast != nil)
    }

    @Test("写的时候离开又回来、写失败：显示磁盘上的 5 星，不显示 0")
    func failureShowsDisk() async throws {
        let dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png"])
        try pre(dir, "aurora.jpg", 5)
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(400))
        m.setRating(2, for: try item(m, "aurora.jpg"), old: 5, recordUndo: true)
        try open(m, other)
        try open(m, dir)
        chmod(dir.path, 0o555)
        defer { chmod(dir.path, 0o755) }
        await idle(m)
        let a = try item(m, "aurora.jpg")
        _ = await T5.waitFor { m.displayRating(for: a) != nil }
        #expect(m.displayRating(for: a) == 5)
    }

    @Test("等星级写完时按 Esc：文件不动，星级照样写")
    func escapeKeepsFiles() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), dest = try pairTmpFolder("dest", [])
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        let move = Task { await m.performTransfer(.move, [try item(m, "aurora.jpg")], to: dest) }
        try #require(await T5.waitFor { m.ratingWait?.kind == .saveRatings })
        #expect(m.handleEscapeInGrid())
        _ = try await move.value
        #expect(m.ratingWait == nil && m.ratingPlansPending == 1)
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 3 && FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
    }

    @Test("批量 3 星还没排上，接着单张 5 星：⌘Z 一次回到 3 星，再一次回到原来的 1 星")
    func undoOrder() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names)
        try pre(dir, "aurora.jpg", 1)
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        m.setRating(5, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 5)
        await m.undoLast()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 3 && m.displayRating(for: item(m, "aurora.jpg")) == 3)
        await m.undoLast()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 1 && disk(dir, "IMG_2052.jpg") == 0)
    }

    @Test("星级已经在写才离开，写失败：回到别的文件夹也有提示")
    func singleFailureAfterLeaving() async throws {
        let dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png"])
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(200))
        m.setRating(2, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        try open(m, other)
        chmod(dir.path, 0o555)
        defer { chmod(dir.path, 0o755) }
        await idle(m)
        #expect(m.toast?.tone == .warning)
    }

    @Test("写的时候别的软件改了星级、一览又写失败：重新读，显示别的软件写的 4 星")
    func failureRereads() async throws {
        let dir = try MetaFixtures.copy(names)
        try pre(dir, "aurora.jpg", 1)
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(200))
        let target = try item(m, "aurora.jpg")
        m.setRating(2, for: target, old: 1, recordUndo: true)
        try pre(dir, "aurora.jpg", 4)
        chmod(dir.path, 0o555)
        defer { chmod(dir.path, 0o755) }
        await idle(m)
        #expect(await T5.waitFor { m.displayRating(for: target) == 4 })
    }

    @Test("一个文件夹的读取卡住：别的文件夹里评星、移动、退出等待都照常")
    func stuckFolderDoesNotBlockOthers() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png", "IMG_2034.jpg"])
        let dest = try pairTmpFolder("dest", [])
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        m.ratingReader = { BrowserModel.readChunk($0, sidecars: $1) }
        try open(m, other)
        try #require(await T5.waitFor { m.ratingsLoaded })
        try rate(m, ["harbor_night.png", "IMG_2034.jpg"], 4)
        #expect(await T5.waitFor { m.inFlightRatingWrites.values.allSatisfy { $0 == 0 } && m.ratingBatches.isEmpty })
        let start = ContinuousClock.now
        await m.performTransfer(.move, [try item(m, "IMG_2034.jpg")], to: dest)
        #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("IMG_2034.jpg").path))
        #expect(m.pendingRatingWrites == 1)
        // 一直卡着：3 秒左右一定放行退出
        await m.flushRatingWrites()
        #expect(ContinuousClock.now - start < .seconds(10))
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 3)
    }

    @Test("批量移动中途要求退出：另一张的星级写完才放行")
    func quitAfterBatchWaits() async throws {
        let dir = try MetaFixtures.copy(names), dest = try pairTmpFolder("dest", [])
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        var starsAtQuit: Int?
        m.replyToTerminate = { starsAtQuit = (try? self.disk(dir, "aurora.jpg")) ?? -1 }
        await m.ratingWriter.setDelayForTesting(.milliseconds(600))
        m.setRating(4, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        m.terminateAfterBatch = true
        await m.performTransfer(.move, [try item(m, "IMG_2052.jpg")], to: dest)
        #expect(await T5.waitFor { starsAtQuit != nil })
        #expect(starsAtQuit == 4)
    }

    @Test("离开以后在别的文件夹按 Esc 取消核对：先前打的星照样写")
    func escapeElsewhereKeepsStars() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png"])
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        try open(m, other)
        m.pairCheckCancels += 1
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 3)
    }
}

/// 等星级写完时的退出、取消、再打星（0.9.1 B2，代码审核复审的重现测试）
@Suite("等星级写完的时候", .serialized)
@MainActor
struct RatingWaitTests {
    private let names = ["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"]
    private func result(_ dir: URL) throws -> FolderScanner.Result {
        let items = try FolderScanner.scan(folder: dir)
        return FolderScanner.Result(folder: dir, items: items, initialIndex: 0, sidecars: SidecarIndex.scan(folder: dir, media: items))
    }
    private func make(_ dir: URL, _ gate: Gate?) throws -> BrowserModel {
        let m = BrowserModel(settings: AppSettings(defaults: T5.suite().defaults), recents: RecentFolders(defaults: T5.suite().defaults))
        if let gate { m.ratingReader = { i, x in let r = BrowserModel.readChunk(i, sidecars: x); await gate.pass(); return r } }
        m.apply(try result(dir))
        m.setViewMode(.grid)
        return m
    }
    private func item(_ m: BrowserModel, _ n: String) throws -> MediaItem { try #require(m.allFiles.first { $0.name == n }) }
    private func disk(_ dir: URL, _ n: String) throws -> Int {
        let r = try result(dir)
        return RatingFileIO.read(try #require(r.items.first { $0.name == n }), sidecars: r.sidecars).value
    }
    private func rate(_ m: BrowserModel, _ names: [String], _ v: Int) throws {
        var s = GridSelectionState()
        s.selection = Set(try names.map { try item(m, $0).url })
        m.setGridSelection(s, scrollToFocus: false)
        m.rateSelection(v)
    }
    private func idle(_ m: BrowserModel) async { _ = await T5.waitFor { m.pendingRatingWrites == 0 }; await m.ratingWriter.waitUntilIdle() }

    @Test("等的时候又给另一张要移动的打星（鼠标、菜单）：两张的星级都跟着走")
    func starsDuringWaitMoveToo() async throws {
        let dir = try MetaFixtures.copy(names), dest = try pairTmpFolder("dest", [])
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(1000))
        let a = try item(m, "aurora.jpg"), b = try item(m, "IMG_2052.jpg")
        m.setRating(3, for: a, old: 0, recordUndo: true)
        let move = Task { await m.performTransfer(.move, [a, b], to: dest) }
        try? await Task.sleep(for: .milliseconds(500))
        #expect(m.ratingWaits == 1)
        m.setRating(4, for: b, old: 0, recordUndo: true)
        await move.value
        await idle(m)
        #expect(try disk(dest, "aurora.jpg") == 3 && disk(dest, "IMG_2052.jpg") == 4)
    }

    @Test("同一个文件夹，地址末尾有没有“/”：后按的算数")
    func sameFolderTrailingSlash() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names)
        let slash = URL(fileURLWithPath: dir.path, isDirectory: true), bare = URL(fileURLWithPath: dir.path, isDirectory: false)
        let m = try make(slash, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        m.apply(try result(bare))
        m.setRating(5, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        try? await Task.sleep(for: .milliseconds(300))
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 5)
    }

    @Test("同一个文件夹，先后从符号链接、真实路径打开（两个方向）：后按的算数", arguments: [true, false])
    func sameFolderThroughLink(linkFirst: Bool) async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names)
        let link = dir.deletingLastPathComponent().appendingPathComponent("link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: link) }
        let linked = link.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
        let m = try make(linkFirst ? linked : dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        m.apply(try result(linkFirst ? dir : linked))
        #expect(m.ratingPlansHere == 1, "认得出是同一个文件夹")
        m.setRating(5, for: try item(m, "aurora.jpg"), old: 0, recordUndo: true)
        try? await Task.sleep(for: .milliseconds(300))
        await gate.release()
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 5 && disk(dir, "IMG_2052.jpg") == 3)
        #expect(m.ratingPlansHere == 0 && m.ratingPlansByFolder.isEmpty && m.ratingPlanChains.isEmpty)
    }

    @Test("补读期间连着打了好几次星：最后一次算数，每次都有结果")
    func everyBatchSettles() async throws {
        var wrong = 0, leaked = 0
        for _ in 0..<15 {
            let gate = Gate(), dir = try MetaFixtures.copy(names)
            let m = try make(dir, gate)
            try #require(await gate.waitArrivals())
            await m.ratingWriter.setDelayForTesting(.milliseconds(100))
            try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 1)
            try #require(await gate.waitArrivals(2))
            for v in [2, 3, 4, 5, 1, 2, 3, 4, 5] { try rate(m, ["IMG_2052.jpg", "aurora.jpg"], v) }
            await gate.release()
            await idle(m)
            if try disk(dir, "aurora.jpg") != 5 || disk(dir, "IMG_2052.jpg") != 5 { wrong += 1 }
            if !m.ratingBatches.isEmpty { leaked += 1 }
            try? FileManager.default.removeItem(at: dir)
        }
        #expect(wrong == 0 && leaked == 0)
    }

    @Test("一个文件夹的读取卡住，换到别的文件夹：那里新来的文件照常出现")
    func stuckFolderKeepsSyncElsewhere() async throws {
        let gate = Gate(), dir = try MetaFixtures.copy(names), other = try MetaFixtures.copy(["harbor_night.png"])
        let m = try make(dir, gate)
        try #require(await gate.waitArrivals())
        try rate(m, ["IMG_2052.jpg", "aurora.jpg"], 3)
        try #require(await gate.waitArrivals(2))
        m.ratingReader = { BrowserModel.readChunk($0, sidecars: $1) }
        m.apply(try result(other))
        try FileManager.default.copyItem(at: dir.appendingPathComponent("IMG_2034.jpg"), to: other.appendingPathComponent("new.jpg"))
        m.folderDidChange()
        let seen = await T5.waitFor { m.allFiles.contains { $0.name == "new.jpg" } }
        await gate.release()
        await idle(m)
        _ = await T5.waitFor { m.allFiles.contains { $0.name == "new.jpg" } }
        #expect(seen)
    }

    @Test("一批星级都写不动（写入一直不返回）：3 秒能退出，Esc 能取消，别的文件夹还能打星", arguments: [2, 0])
    func stuckWritesStillQuit(over: Int) async throws {
        // 计时到第 8 秒：要求退出 5 秒后。over = 0：只有 2 个文件卡住，作对照；否则比处理器核数多 2 个
        let count = over == 0 ? 2 : ProcessInfo.processInfo.activeProcessorCount + over
        let src = try MetaFixtures.copy(["aurora.jpg"]), dir = try pairTmpFolder("stuck", []), dest = try pairTmpFolder("dest", [])
        let other = try MetaFixtures.copy(["harbor_night.png"])
        let all = (0..<count).map { "p\($0).jpg" }
        for n in all { try FileManager.default.copyItem(at: src.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent(n)) }
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        // 写入卡在这里不返回；卡住的文件夹当成另一个盘
        let stuck = LockedBox(true), root = dir.standardizedFileURL.path
        let started = LockedBox<Set<String>>([])
        m.ratingWriter = RatingWriter(queues: DiskQueues(width: RatingWriter.width, mountPoints: { ["/", root] })) { url in
            if stuck.get(), url.standardizedFileURL.path.hasPrefix(root) { started.insert(url.lastPathComponent) }
            while stuck.get(), url.standardizedFileURL.path.hasPrefix(root) { usleep(20_000) }
        }
        let quit = LockedBox(false), esc = LockedBox(false), star = LockedBox(-1), writing = LockedBox(0)
        let one = try item(m, "p0.jpg")
        let here = try result(other)
        let night = try #require(here.items.first)
        // 从这里起不用 Swift 的计时：全部由系统的定时器推着走
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated {
            Task { await m.performTransfer(.move, [one], to: dest); esc.set(true) }
        } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { _ = m.handleEscapeInGrid() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated {
            m.apply(here)
            m.writeRating(4, file: night)
            Task { await m.flushRatingWrites(); quit.set(true) }
        } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated {
            writing.set(started.get().count)
            star.set(RatingFileIO.read(night, sidecars: SidecarIndex.scan(folder: other, media: [night])).value)
            stuck.set(false)
        } }
        try rate(m, all, 3)
        while star.get() < 0 { try? await Task.sleep(for: .milliseconds(100)) }
        await idle(m)
        #expect(quit.get() && esc.get() && star.get() == 4)
        #expect(writing.get() == min(count, RatingWriter.width), "同时写的个数")
    }

    @Test("等星级写完的时候按 ⌘Q：交给菜单，能退出")
    func quitKeyDuringWait() async throws {
        let dir = try MetaFixtures.copy(names), dest = try pairTmpFolder("dest", [])
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        let q = try T5.key(12, "q", [.command])
        #expect(!m.handleKey(q), "平时 ⌘Q 应该放行")
        await m.ratingWriter.setDelayForTesting(.milliseconds(800))
        let a = try item(m, "aurora.jpg")
        m.setRating(3, for: a, old: 0, recordUndo: true)
        let move = Task { await m.performTransfer(.move, [a], to: dest) }
        try? await Task.sleep(for: .milliseconds(300))
        try #require(m.ratingWaits == 1)
        #expect(!m.handleKey(q), "等星级时 ⌘Q 被吞掉")
        await move.value
        await idle(m)
    }

    @Test("推出硬盘等星级时：按键照常，Esc 取消推出")
    func ejectWaitKeepsKeys() async throws {
        let dir = try MetaFixtures.copy(names), m = try make(dir, nil)
        let file = try item(m, "aurora.jpg").url
        m.inFlightRatingWrites[file] = 1
        let wait = Task { await m.waitForRatingWrites { m.unwrittenRatingFiles.map { [$0] } } }
        try #require(await T5.waitFor { m.ratingWaits == 1 })
        #expect(m.ratingWaitsForFiles == 0)
        m.setGridSelection(GridSelectionState(), scrollToFocus: false)
        _ = m.handleKey(try T5.key(0, "a", [.command]))
        #expect(m.grid.selection.count == 3, "⌘A 照常全选")
        #expect(m.handleKey(try T5.key(53, "\u{1b}", [])))
        #expect(await wait.value == false)
        m.inFlightRatingWrites = [:]
    }
    @Test("上级文件夹是符号链接：认得出正在写的是眼前的；别的文件夹的不算")
    func linkedFolderKnowsOwnWrites() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let link = dir.deletingLastPathComponent().appendingPathComponent("link-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: link) }
        let m = try make(link.appendingPathComponent(dir.lastPathComponent, isDirectory: true), nil)
        let f = try #require(m.allFiles.first)
        m.inFlightRatingWrites = [f.url: 1]
        #expect(m.ratingsWritingHere)
        m.inFlightRatingWrites = [f.url: 0, URL(fileURLWithPath: "/Volumes/别的盘/aurora.jpg"): 1]
        #expect(!m.ratingsWritingHere)
        m.inFlightRatingWrites = [:]
    }

    /// 第二次核对：不再核对、还是验不过、这次验过了
    enum Recheck { case none, rejected, verified }

    @Test("核对一对文件时给别的照片打了星，那一对又被别的程序改过：拆开的只算一次，以最后一次核对为准",
          arguments: [Recheck.none, .rejected, .verified])
    func splitCountsOnce(_ again: Recheck) async throws {
        let dir = try pairTmpFolder("split", ["A.ARW"])
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["A.JPG", "B.JPG"] {
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent(n))
        }
        let slow: [String: Duration] = ["A.JPG": .milliseconds(400), "A.ARW": .milliseconds(400)]
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": CaptureRecord()], delays: slow)
        let m = try pairModel(dir, reader: reader, settings: pairSettings(), grid: true)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(1500))
        let all = m.items
        #expect(all.count == 2)
        let t = Task { await m.planUnits(for: all, action: .move) }
        #expect(await T5.waitFor { m.pairCheckRunning })
        let a = try #require(m.allFiles.first { $0.name == "A.JPG" }), b = try #require(m.allFiles.first { $0.name == "B.JPG" })
        m.setRating(4, for: b, old: 0, recordUndo: true)
        if again != .none {
            _ = await T5.waitFor { !m.pairCheckRunning }
            if again == .verified {
                m.pairCheckReader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam], delays: slow).reader
            }
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: a.url.path)
            m.folderDidChange()
        }
        let plan = await t.value
        #expect(plan.splitNow.map(\.name) == (again == .verified ? [] : ["A.JPG"]))
        #expect(plan.units.first { $0.shown.name == "A.JPG" }?.files.count == (again == .verified ? 2 : 1))
        await idle(m)
    }

    /// 把这个盘的读盘队占住，当成很慢的盘，直到放行
    private func holdDisk(_ url: URL, while held: LockedBox<Bool>) async {
        let started = LockedBox<Set<String>>([])
        for i in 0..<DiskQueues.width {
            Task.detached {
                _ = await DiskQueues.shared.run(for: url) {
                    started.insert("\(i)")
                    while held.get() { usleep(10_000) }
                    return 0
                }
            }
        }
        _ = await T5.waitFor { started.get().count == DiskQueues.width }
    }

    @Test("移动到还没建好的常用文件夹，建文件夹很慢，这时打星（建好前写完、没写完）：星级跟着走", arguments: [0, 2000])
    func starsDuringCreateMoveToo(writeDelay: Int) async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "aurora.jpg"]), parent = try pairTmpFolder("dest", [])
        let dest = parent.appendingPathComponent("new", isDirectory: true)
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        if writeDelay > 0 { await m.ratingWriter.setDelayForTesting(.milliseconds(writeDelay)) }
        let all = m.allFiles, asked = LockedBox(false), slow = LockedBox(true)
        let t = Task { await m.performTransfer(.move, all, to: dest, confirm: { _ in
            await holdDisk(dest, while: slow)
            asked.set(true)
            return true
        }, prepare: TransferPrepare(createIfMissing: true)) }
        try #require(await T5.waitFor { asked.get() })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!FileManager.default.fileExists(atPath: dest.path), "还在建文件夹")
        m.selectAllInGrid()
        m.rateSelection(4)
        // 写得快的：建好之前就写完；写得慢的：建好时还没写完
        if writeDelay == 0 { await idle(m) }
        slow.set(false)
        await t.value
        await idle(m)
        let r = try result(dest)
        #expect(r.items.map { RatingFileIO.read($0, sidecars: r.sidecars).value } == [4, 4])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".xmp") }.isEmpty)
    }

    @Test("移动到还没建好的常用文件夹，等星级时取消：照片不动，新建的空文件夹删掉")
    func cancelAfterCreateLeavesNothing() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"]), parent = try pairTmpFolder("dest", [])
        let dest = parent.appendingPathComponent("new", isDirectory: true)
        let m = try make(dir, nil)
        try #require(await T5.waitFor { m.ratingsLoaded })
        await m.ratingWriter.setDelayForTesting(.milliseconds(1500))
        let photo = try item(m, "aurora.jpg"), asked = LockedBox(false), slow = LockedBox(true)
        let t = Task { await m.performTransfer(.move, [photo], to: dest, confirm: { _ in
            await holdDisk(dest, while: slow)
            asked.set(true)
            return true
        }, prepare: TransferPrepare(createIfMissing: true)) }
        try #require(await T5.waitFor { asked.get() })
        try? await Task.sleep(for: .milliseconds(200))
        m.setRating(4, for: photo, old: 0, recordUndo: true)
        slow.set(false)
        #expect(await T5.waitFor { m.ratingWaits == 1 })
        #expect(m.cancelRatingWait())
        await t.value
        #expect(FileManager.default.fileExists(atPath: photo.url.path) && !FileManager.default.fileExists(atPath: dest.path))
        #expect(!m.trashBusy)
        await idle(m)
        #expect(try disk(dir, "aurora.jpg") == 4)
    }
}
