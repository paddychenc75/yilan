import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 C7：planUnits 的第 0 步（先做完待处理的同步）和当场验明（技术方案第四部分 3.6，spec PR-19 至 PR-25）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做；移到废纸篓用的是测试进程的假废纸篓。
// 后台读取一律卡住（不出结论），一对就一直是候选，只由当场验来判；当场验的读取器换成按文件名给记录的假读取器

/// 同一台相机、同一秒：一对
let pcCam = CaptureRecord(wallClock: 1_000.4, make: "SONY", model: "ILCE-7M4", displayWidth: 6000, displayHeight: 4000)
/// 另一台相机：不是一对
let pcOther = CaptureRecord(wallClock: 1_000.4, make: "SONY", model: "ILCE-1", displayWidth: 6000, displayHeight: 4000)

/// 当场验用的假读取器：按文件名给记录，可以加延迟；数读了几次
final class PairTestReader: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: CaptureRecord]
    private var delays: [String: Duration]
    private(set) var reads = 0
    init(_ records: [String: CaptureRecord], delays: [String: Duration] = [:]) {
        self.records = records
        self.delays = delays
    }
    func set(_ name: String, _ record: CaptureRecord) { lock.withLock { records[name] = record } }
    var readCount: Int { lock.withLock { reads } }
    var reader: PairVerifier.Reader {
        { [self] item in
            let (record, delay) = lock.withLock { () -> (CaptureRecord, Duration?) in
                reads += 1
                return (records[item.name] ?? CaptureRecord(), delays[item.name])
            }
            if let delay { try? await Task.sleep(for: delay) }
            return record
        }
    }
}

/// /tmp 下的一个新文件夹，里面按名字写好文件（内容各不相同）
func pairTmpFolder(_ label: String, _ names: [String]) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/yilan-pairs-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for name in names { try Data("body of \(name)".utf8).write(to: dir.appendingPathComponent(name)) }
    return dir
}

/// 打开文件夹的模型：合成开关打开；后台读拍摄信息永远卡住（候选一直是候选）；当场验用 reader
@MainActor
func pairModel(_ dir: URL, reader: PairTestReader, settings: AppSettings = pairSettings(), grid: Bool = false) throws -> BrowserModel {
    let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(fileTimeout: .seconds(3600)) { _, _ in
        try? await Task.sleep(for: .seconds(3600))
        return CaptureRecord()
    }
    m.captureMemo = CaptureMemo()
    m.pairCheckReader = reader.reader
    let items = try FolderScanner.scan(folder: dir)
    m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: items.isEmpty ? nil : 0,
                                 sidecars: SidecarIndex.scan(folder: dir, media: items)))
    if grid { m.setViewMode(.grid) }
    return m
}

@Suite("当场验明：纯函数（C7）")
struct PairVerifyNowTests {
    private let group = ItemGroup(kind: .rawPlusJPEG,
                                  shown: MediaItem(url: URL(fileURLWithPath: "/tmp/p/A.JPG"), format: .standard, fileSize: 9, modificationDate: .distantPast),
                                  other: MediaItem(url: URL(fileURLWithPath: "/tmp/p/A.ARW"), format: .raw, fileSize: 9, modificationDate: .distantPast),
                                  state: .candidate)

    @Test("读两个文件、用和后台验明同一个判断：同一张算一对，不同相机不算")
    func verdicts() async {
        #expect(await PairVerifier.verifyNow(group, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]).reader) == true)
        #expect(await PairVerifier.verifyNow(group, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcOther]).reader) == false)
        // 读不出（空记录）：RAW 算打不开，不合（PR-08、PR-285）
        #expect(await PairVerifier.verifyNow(group, reader: PairTestReader(["A.JPG": pcCam]).reader) == false)
    }

    @Test("读超时：按读不出算，不合（不是没有结论）")
    func timeout() async {
        let slow = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam], delays: ["A.ARW": .seconds(30)])
        let started = ContinuousClock.now
        #expect(await PairVerifier.verifyNow(group, reader: slow.reader, timeout: .milliseconds(200)) == false)
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test("被取消：没有结论（nil），也不等读完")
    func cancelled() async {
        let slow = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam], delays: ["A.ARW": .seconds(30)])
        let started = ContinuousClock.now
        let task = Task { await PairVerifier.verifyNow(group, reader: slow.reader) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        #expect(await task.value == nil)
        #expect(ContinuousClock.now - started < .seconds(5))
    }
}

@Suite("当场验明：planUnits（C7）", .serialized)
@MainActor
struct PairCheckModelTests {
    @Test("PR-19、PR-20：没验明的一对先当场验；验得过两个文件一起，分组记成已验明")
    func verifiedOnTheSpot() async throws {
        let dir = try pairTmpFolder("ok", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam])
        let m = try pairModel(dir, reader: reader)
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
        #expect(m.grouping.groups.map(\.state) == [.candidate])
        let a = try #require(m.items.first { $0.name == "A.JPG" })
        #expect(m.planUnitsIfReady(for: [a], action: .trash) == nil)        // 要当场验：同步版本给不出
        let plan = await m.planUnits(for: [a], action: .trash)
        #expect(!plan.cancelled && plan.splitNow.isEmpty)
        #expect(plan.units.count == 1 && plan.units[0].files.map(\.item.name) == ["A.JPG", "A.ARW"])
        #expect(m.grouping.groups.map(\.state) == [.verified])
        #expect(m.pairCheck == nil && !m.pairCheckRunning)
        // 已验明的再要计划：不再读文件，同步就给
        let reads = reader.readCount
        #expect(m.planUnitsIfReady(for: [a], action: .trash)?.units.first?.files.count == 2)
        #expect(reader.readCount == reads)
    }

    @Test("PR-21、PR-25：验不过先拆开，这一次只动显示的那个；当前项不变，另一个文件不在选中里")
    func rejectedSplits() async throws {
        let dir = try pairTmpFolder("split", ["A.ARW", "A.JPG", "B.jpg", "C.HEIC", "C.MOV"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcOther,
                                     "C.HEIC": CaptureRecord(livePhotoID: "X"), "C.MOV": CaptureRecord(livePhotoID: "X")])
        let m = try pairModel(dir, reader: reader, grid: true)
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg", "C.HEIC"])
        m.selectAllInGrid()
        let current = m.current
        let selection = m.grid.selection
        for action in [OpAction.trash, .move, .copy] {
            let plan = await m.planUnits(for: m.selectedItems, action: action)
            #expect(plan.splitNow.map(\.name) == (action == .trash ? ["A.JPG"] : []))
            #expect(plan.units.map { $0.files.map(\.item.name) } == [["A.JPG"], ["B.jpg"], ["C.HEIC", "C.MOV"]])
        }
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.jpg", "C.HEIC"])
        #expect(m.current == current && m.grid.selection == selection)
        #expect(m.pairRejected.count == 1 && m.pairVerified.count == 1)
    }

    @Test("只删一半时验不过：什么都不出，算在 splitNow 里不算「不适用」（PR-189）")
    func splitScope() async throws {
        let dir = try pairTmpFolder("scope", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcOther]))
        let plan = await m.planUnits(for: m.items, action: .trash, scope: .otherOnly)
        #expect(plan.units.isEmpty && plan.notApplicable.isEmpty && plan.splitNow.map(\.name) == ["A.JPG"])
    }

    @Test("PR-24：核对超过 0.5 秒顶部显示「正在核对… n / N」，数字只增不减，核对完收起")
    func banner() async throws {
        let names = (1...6).flatMap { ["P\($0).ARW", "P\($0).JPG"] }
        let dir = try pairTmpFolder("banner", names)
        defer { try? FileManager.default.removeItem(at: dir) }
        var records: [String: CaptureRecord] = [:]
        var delays: [String: Duration] = [:]
        for name in names {
            records[name] = pcCam
            delays[name] = .milliseconds(500)
        }
        let m = try pairModel(dir, reader: PairTestReader(records, delays: delays), grid: true)
        m.selectAllInGrid()
        #expect(m.selectedItems.count == 6)
        let planning = Task { await m.planUnits(for: m.selectedItems, action: .trash) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(m.pairCheckRunning && m.pairCheck == nil)       // 0.5 秒之前不显示，但已经在核对
        #expect(await T5.waitFor { m.pairCheck != nil })
        let check = try #require(m.pairCheck)
        #expect(check.total == 6)
        var seen = [check.done]
        #expect(await T5.waitFor {
            seen.append(check.done)
            return m.pairCheck == nil
        })
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 })
        let plan = await planning.value
        #expect(plan.units.count == 6 && plan.mediaFileCount == 12)
        #expect(!m.pairCheckRunning)
    }

    @Test("PR-24：核对中途按 Esc：不动任何文件、选中不变；取消前出结果的保留，没出结果的仍是候选；0.5 秒内取消同样生效")
    func escCancels() async throws {
        let dir = try pairTmpFolder("esc", ["A.ARW", "A.JPG", "B.ARW", "B.JPG", "C.ARW", "C.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try T5.snapshot(dir)
        // A 很快验完（不是一对），B、C 读很久
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcOther, "B.JPG": pcCam, "B.ARW": pcCam, "C.JPG": pcCam, "C.ARW": pcCam],
                                    delays: ["B.ARW": .seconds(30), "C.ARW": .seconds(30)])
        let m = try pairModel(dir, reader: reader, grid: true)
        m.selectAllInGrid()
        let selection = m.grid.selection
        let current = m.current
        let targets = m.selectedItems
        let request = Task { await m.performBatchDelete(targets) }
        #expect(await T5.waitFor { reader.readCount >= 6 && m.pairRejected.count == 1 })
        #expect(m.pairCheckRunning && m.pairCheck == nil)
        // Esc 走按键分发（0.5 秒之前）
        #expect(m.handleKey(try T5.key(53)))
        await request.value
        #expect(!m.pairCheckRunning && m.pairCheck == nil)
        #expect(m.pendingBatchDelete == nil && m.batchProgress == nil && !m.canUndo)
        #expect(try T5.snapshot(dir) == before)
        // A 已经拆开（拆开只多一项，选中的显示文件地址不变）；B、C 仍是候选
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.JPG", "C.JPG"])
        #expect(m.grid.selection == selection && m.current == current)
        #expect(m.grouping.groups.map(\.state) == [.candidate, .candidate])
    }

    @Test("第 0 步：文件夹的变化还没同步就要动手，先同步；被别的程序换掉内容的那个文件回到候选，按新内容重新验")
    func syncFirst() async throws {
        let dir = try pairTmpFolder("sync", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam])
        let m = try pairModel(dir, reader: reader)
        let a = try #require(m.current)
        _ = await m.planUnits(for: [a], action: .trash)
        #expect(m.grouping.groups.map(\.state) == [.verified])
        // 别的程序把 RAW 换成另一台相机拍的（大小变了）；文件夹监听的 0.3 秒合并还没到，用户就按了删除
        try Data("another camera, another size".utf8).write(to: dir.appendingPathComponent("A.ARW"))
        reader.set("A.ARW", pcOther)
        m.folderDidChange()
        #expect(m.syncPending)
        let plan = await m.planUnits(for: [a], action: .trash)
        #expect(!m.syncPending)
        #expect(plan.splitNow.map(\.name) == ["A.JPG"])
        #expect(plan.units.map { $0.files.map(\.item.name) } == [["A.JPG"]])
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG"])
        // 同步已经做完：那个 0.3 秒后的旧任务不会再来一次
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG"])
    }

    @Test("C7–C12 审查附带：先同步时一览自己正在写文件（导出中）：扫到的不套用（不当成别的程序改的），交给常规同步，做完后再套用")
    func syncWaitsForOwnWork() async throws {
        let dir = try pairTmpFolder("sync-own", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]))
        let a = try #require(m.current)
        _ = await m.planUnits(for: [a], action: .trash)
        #expect(m.grouping.groups.map(\.state) == [.verified])
        let size = try #require(m.allFiles.first { $0.name == "A.ARW" }).fileSize
        // 一览自己正在往文件夹里写（这里用导出模拟），扫到的是写到一半的样子
        try Data("own write in progress, a different size".utf8).write(to: dir.appendingPathComponent("A.ARW"))
        m.exportingURL = dir.appendingPathComponent("A-export.jpg")
        m.folderDidChange()
        let plan = await m.planUnits(for: [a], action: .trash)
        #expect(try #require(m.allFiles.first { $0.name == "A.ARW" }).fileSize == size)
        #expect(m.grouping.groups.map(\.state) == [.verified])
        #expect(plan.units.first?.files.count == 2)
        // 导出做完：常规同步照常套用
        m.exportingURL = nil
        #expect(await T5.waitFor { m.allFiles.first { $0.name == "A.ARW" }?.fileSize != size })
    }
}
