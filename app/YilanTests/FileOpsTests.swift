import Foundation
import Testing
@testable import Yilan

// v0.7 C3：用户文件操作的统一入口（技术方案第四部分 3.6–3.9、5.1 的 D1、D3–D5）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做，不碰仓库素材；移到废纸篓用的是测试进程的假废纸篓。
// 界面上现在还合不了一项（开关写死全关），「两个文件一项」用 OpUnit.forTesting 人造

extension T5 {
    /// 0.6 测试的构造方式：一批文件按「开关全关」展开成项（每项一个文件 + 它的小文件），同 0.6 的 BatchTrash.jobs
    static func units(for items: [MediaItem], sidecars: SidecarIndex) -> [OpUnit] {
        FileOps.expand(items, action: .trash, grouping: .empty, sidecars: sidecars, protected: []).units
    }
}

private func item(_ path: String, size: Int64 = 1) -> MediaItem {
    let url = URL(fileURLWithPath: path)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!,
                     fileSize: size, modificationDate: Date(timeIntervalSince1970: 1_000))
}

/// /tmp 下的一个新文件夹
private func tmpFolder(_ label: String) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/yilan-fileops-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func listing(_ folder: URL, hidden: Bool = false) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { hidden || !$0.hasPrefix(".") }.sorted()
}

/// 每个文件的「身份」：文件编号、内容哈希、修改时间。放回原处后三样都不变才算原样（防线 D3、D4）
private func fingerprint(_ folder: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    for name in try listing(folder) {
        let url = folder.appendingPathComponent(name)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let ino = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        result[name] = "\(ino)|\(try MetaFixtures.sha(url))|\(mtime)"
    }
    return result
}

/// 一对 RAW + JPEG（内容不同），RAW 带一个 DSC.xmp 小文件，另有一张不相干的 other.jpg
private struct Pair {
    let folder: URL
    let jpg: MediaItem
    let raw: MediaItem
    let xmp: URL
    let unit: OpUnit
    let single: OpUnit

    init(_ label: String = "pair") throws {
        folder = try tmpFolder(label)
        for (name, body) in [("DSC.JPG", "jpeg body"), ("DSC.ARW", "raw body, longer"), ("DSC.xmp", "<xmp rating=2/>"), ("other.jpg", "other")] {
            try Data(body.utf8).write(to: folder.appendingPathComponent(name))
        }
        let items = try FolderScanner.scan(folder: folder)
        jpg = try #require(items.first { $0.name == "DSC.JPG" })
        raw = try #require(items.first { $0.name == "DSC.ARW" })
        let other = try #require(items.first { $0.name == "other.jpg" })
        xmp = folder.appendingPathComponent("DSC.xmp")
        unit = OpUnit.forTesting([OpFile(item: jpg, sidecars: []), OpFile(item: raw, sidecars: [xmp])], kind: .rawPlusJPEG)
        single = OpUnit.forTesting([OpFile(item: other, sidecars: [])])
    }
}

private struct Refused: Error {}

/// 只在第一次满足条件时出手
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire() -> Bool { lock.lock(); defer { lock.unlock() }; if fired { return false }; fired = true; return true }
}

// MARK: - 展开

@Suite("统一入口：展开成项（FileOps.expand、planUnits）")
struct FileOpsPlanTests {
    private let jpg = item("/tmp/p/DSC.JPG")
    private let raw = item("/tmp/p/DSC.ARW")
    private let heic = item("/tmp/p/IMG_1.HEIC")
    private let mov = item("/tmp/p/IMG_1.MOV")
    private let lone = item("/tmp/p/lone.jpg")
    private var files: [MediaItem] { [raw, jpg, heic, mov, lone] }

    private func grouping(verified: Bool) -> FileGrouping {
        let keys: Set<PairKey> = verified ? [PairKey(shown: jpg, other: raw), PairKey(shown: heic, other: mov)] : []
        return FileGrouping.make(files: files, companionNames: [],
                                 settings: PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true),
                                 verified: keys, rejected: [])
    }

    @Test("开关全关：每项就是一个文件 + 它的小文件，看起来像一对的也各是各的（U1、U2、G4）")
    func allOff() {
        let empty = FileGrouping.make(files: files, companionNames: [], settings: .off, verified: [], rejected: [])
        #expect(empty == .empty)
        for action in [OpAction.trash, .move, .copy, .rate, .tag] {
            let plan = FileOps.expand(files, action: action, grouping: empty, sidecars: .empty, protected: [])
            #expect(plan.units.count == files.count)
            #expect(plan.units.allSatisfy { $0.files.count == 1 && $0.files[0].item == $0.shown && $0.kind == nil })
            #expect(plan.units.map(\.shown) == files)
            #expect(plan.mediaFileCount == files.count && plan.companionCount == 0)
        }
    }

    @Test("同一个文件只出现一次（U7）")
    func noDuplicates() {
        let plan = FileOps.expand([jpg, jpg, lone], action: .trash, grouping: .empty, sidecars: .empty, protected: [])
        #expect(plan.units.map(\.shown) == [jpg, lone])
        let paired = FileOps.expand([jpg, raw], action: .trash, grouping: grouping(verified: true), sidecars: .empty, protected: [])
        #expect(paired.units.count == 1 && paired.units[0].files.map(\.item) == [jpg, raw])
    }

    @Test("受保护：删除、移动、标签排除整项；复制、打星照常（PR-115、PR-214）")
    func protectedItems() {
        for action in [OpAction.trash, .move, .tag] {
            let plan = FileOps.expand([jpg, lone], action: action, grouping: .empty, sidecars: .empty, protected: [lone.url])
            #expect(plan.units.map(\.shown) == [jpg] && plan.protected == [lone])
        }
        for action in [OpAction.copy, .rate] {
            let plan = FileOps.expand([jpg, lone], action: action, grouping: .empty, sidecars: .empty, protected: [lone.url])
            #expect(plan.units.count == 2 && plan.protected.isEmpty)
        }
        // 合成的一项：另一个文件锁定也整项不动
        let plan = FileOps.expand([jpg], action: .trash, grouping: grouping(verified: true), sidecars: .empty, protected: [raw.url])
        #expect(plan.units.isEmpty && plan.protected == [jpg])
    }

    @Test("验明了的一对：整项两个文件，显示的在前；实况打星只有照片；只删一半各一个（U1、U2、U4）")
    func verifiedPair() {
        let g = grouping(verified: true)
        let trash = FileOps.expand([jpg, heic], action: .trash, grouping: g, sidecars: .empty, protected: [])
        #expect(trash.units.map { $0.files.map(\.item) } == [[jpg, raw], [heic, mov]])
        #expect(trash.units.map(\.kind) == [.rawPlusJPEG, .livePhoto] && trash.mediaFileCount == 4)
        let rate = FileOps.expand([jpg, heic], action: .rate, grouping: g, sidecars: .empty, protected: [])
        #expect(rate.units.map { $0.files.map(\.item) } == [[jpg, raw], [heic]])
        let other = FileOps.expand([jpg, lone], action: .trash, scope: .otherOnly, grouping: g, sidecars: .empty, protected: [])
        #expect(other.units.map { $0.files.map(\.item) } == [[raw]] && other.notApplicable == [lone])
        let shown = FileOps.expand([jpg], action: .trash, scope: .shownOnly, grouping: g, sidecars: .empty, protected: [])
        #expect(shown.units.map { $0.files.map(\.item) } == [[jpg]])
    }

    @Test("还没验明的一对：绝不带上另一个文件；只删一半什么都不出（U3、防线 D1）")
    func candidateNeverBoth() {
        let g = grouping(verified: false)
        #expect(g.candidates.count == 2)
        for action in [OpAction.trash, .move, .copy, .rate, .tag] {
            let plan = FileOps.expand([jpg, heic], action: action, grouping: g, sidecars: .empty, protected: [])
            #expect(plan.units.map { $0.files.map(\.item) } == [[jpg], [heic]], "\(action)")
            #expect(!plan.units.flatMap(\.files).contains { $0.item == raw || $0.item == mov })
        }
        let partial = FileOps.expand([jpg], action: .trash, scope: .otherOnly, grouping: g, sidecars: .empty, protected: [])
        #expect(partial.units.isEmpty && partial.notApplicable == [jpg])
    }

    @Test("还没验明的一对，传进来的是藏起来的那个：只动它自己，不换成显示的那个（C3 审查修正）")
    func candidateHiddenOnlyItself() {
        let g = grouping(verified: false)
        for action in [OpAction.trash, .move, .copy, .rate, .tag] {
            let plan = FileOps.expand([raw, mov], action: action, grouping: g, sidecars: .empty, protected: [])
            #expect(plan.units.map { $0.files.map(\.item) } == [[raw], [mov]], "\(action)")
            #expect(plan.units.map(\.shown) == [raw, mov] && plan.units.allSatisfy { $0.kind == nil })
            #expect(!plan.units.flatMap(\.files).contains { $0.item == jpg || $0.item == heic })
        }
        // 两个都传进来：各动各的，谁也不吞掉谁
        let both = FileOps.expand([raw, jpg], action: .trash, grouping: g, sidecars: .empty, protected: [])
        #expect(both.units.map { $0.files.map(\.item) } == [[raw], [jpg]])
        // 锁定的只看它自己
        let guarded = FileOps.expand([raw], action: .trash, grouping: g, sidecars: .empty, protected: [jpg.url])
        #expect(guarded.units.map { $0.files.map(\.item) } == [[raw]] && guarded.protected.isEmpty)
    }

    @Test("planUnits：开关全关时同步就能给出，和 async 的结果一样，每项一个文件")
    @MainActor
    func modelEntry() async throws {
        let folder = try tmpFolder("plan")
        for name in ["DSC.ARW", "DSC.JPG", "DSC.xmp", "IMG_1.HEIC", "IMG_1.MOV"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
        let model = try T5.model(folder)
        #expect(model.items.count == 4 && model.grouping == .empty)   // DSC.xmp 是小文件，不在列表里
        let ready = try #require(model.planUnitsIfReady(for: model.items, action: .trash))
        let plan = await model.planUnits(for: model.items, action: .trash)
        #expect(ready.units == plan.units)
        #expect(plan.units.count == 4 && plan.units.allSatisfy { $0.files.count == 1 })
        // RAW 的小文件跟着 RAW；同名的 JPG 不带它
        let sidecars = Dictionary(uniqueKeysWithValues: plan.units.map { ($0.shown.name, $0.files[0].sidecar?.lastPathComponent) })
        #expect(sidecars["DSC.ARW"] == "DSC.xmp" && sidecars["DSC.JPG"] == .some(nil))
    }
}

// MARK: - 移到废纸篓

@Suite("磁盘那一层：移到废纸篓，一项要么都动要么都不动")
struct FileOpsTrashTests {
    @Test("两个文件一项：都进废纸篓，小文件跟着；放回后编号、内容、修改时间都不变")
    func bothAndBack() throws {
        let pair = try Pair()
        let before = try fingerprint(pair.folder)
        let result = BatchTrash.run([pair.unit], stop: .init())
        #expect(result.failed.isEmpty && result.stranded.isEmpty)
        let moved = try #require(result.moved.first)
        #expect(moved.files.map(\.item) == [pair.jpg, pair.raw])
        #expect(moved.files[1].sidecar?.original == pair.xmp)
        #expect(try listing(pair.folder) == ["other.jpg"])
        let back = BatchTrash.restore(result.moved)
        #expect(back.failed.isEmpty && back.restored.first?.files.count == 2)
        #expect(try fingerprint(pair.folder) == before)
    }

    @Test("第二个文件移不走：第一个从废纸篓放回原处，编号和内容不变；记为已放回（PR-117、防线 D4）")
    func secondFailsRollsBack() throws {
        let pair = try Pair()
        let before = try fingerprint(pair.folder)
        let result = BatchTrash.run([pair.unit, pair.single], stop: .init(), trash: { url in
            if url.lastPathComponent == "DSC.ARW" { throw Refused() }
            return try TrashService.trash(url)
        })
        let failure = try #require(result.failed.first)
        #expect(failure.kind == .rolledBack && failure.file == pair.raw && failure.shown == pair.jpg)
        #expect(failure.putBack == [pair.jpg.url])
        #expect(result.moved.map(\.shown.name) == ["other.jpg"])   // 一项失败不影响下一项
        var after = try fingerprint(pair.folder)
        after["other.jpg"] = before["other.jpg"]
        #expect(after == before)
    }

    @Test("放回也失败：逐个文件记下现在在哪，和磁盘上一致，一个不少（PR-119、防线 D4）")
    func stranded() throws {
        let pair = try Pair()
        let shaJPG = try MetaFixtures.sha(pair.jpg.url)
        let result = BatchTrash.run([pair.unit], stop: .init(), trash: { url in
            if url.lastPathComponent == "DSC.ARW" { throw Refused() }
            return try TrashService.trash(url)
        }, restore: { _ in throw Refused() })
        #expect(result.moved.isEmpty && result.failed.isEmpty)
        let stuck = try #require(result.stranded.first)
        #expect(stuck.failedFile == pair.raw.url)
        let places = Dictionary(uniqueKeysWithValues: stuck.locations.map { ($0.file.lastPathComponent, $0.place) })
        #expect(places["DSC.ARW"] == .inPlace && exists(pair.raw.url) && exists(pair.xmp))
        guard case .inTrash(let trashed)? = places["DSC.JPG"] else {
            Issue.record("JPG 应该记在废纸篓里")
            return
        }
        #expect(!exists(pair.jpg.url) && exists(trashed))
        #expect(try MetaFixtures.sha(trashed) == shaJPG)
        try FileManager.default.moveItem(at: trashed, to: pair.jpg.url)   // 收拾
    }

    @Test("开始前检查：第二个文件锁定 / 不在 / 所在文件夹只读，第一个文件一动不动（防线 D3、PR-112、PR-293）")
    func preflight() throws {
        // 锁定
        var pair = try Pair("locked")
        var before = try fingerprint(pair.folder)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: pair.raw.url.path)
        var result = BatchTrash.run([pair.unit], stop: .init())
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: pair.raw.url.path)
        #expect(result.failed.first?.kind == .preflight && result.failed.first?.file == pair.raw)
        #expect(result.failed.first?.reason == String(localized: "文件已锁定"))
        #expect(try fingerprint(pair.folder) == before)
        // 不在了
        pair = try Pair("missing")
        try FileManager.default.removeItem(at: pair.raw.url)
        before = try fingerprint(pair.folder)
        result = BatchTrash.run([pair.unit], stop: .init())
        #expect(result.failed.first?.kind == .missing && result.failed.first?.reason == String(localized: "文件已经不在原处"))
        #expect(try fingerprint(pair.folder) == before)
        // 文件夹只读
        pair = try Pair("readonly")
        before = try fingerprint(pair.folder)
        chmod(pair.folder.path, 0o555)
        defer { chmod(pair.folder.path, 0o755) }
        result = BatchTrash.run([pair.unit], stop: .init())
        #expect(result.failed.first?.kind == .preflight && result.failed.first?.reason == String(localized: "没有权限"))
        #expect(try fingerprint(pair.folder) == before)
    }

    @Test("停止只在两项之间生效：第一项的第一个文件之后按停止，这一项两个文件都做完（PR-136）")
    func stopBetweenUnits() throws {
        let pair = try Pair()
        let flag = BatchTrash.StopFlag()
        let result = BatchTrash.run([pair.unit, pair.single], stop: flag, trash: { url in
            flag.stop()
            return try TrashService.trash(url)
        })
        #expect(result.moved.count == 1 && result.moved[0].files.count == 2)
        #expect(result.untouched.map(\.name) == ["other.jpg"])
        #expect(!exists(pair.jpg.url) && !exists(pair.raw.url))
        _ = BatchTrash.restore(result.moved)
        #expect(exists(pair.jpg.url) && exists(pair.raw.url) && exists(pair.xmp))
    }

    @Test("撤销放回一项：原位置有了同名文件的那一个不覆盖，另一个照常回来")
    func restorePartly() throws {
        let pair = try Pair()
        let result = BatchTrash.run([pair.unit], stop: .init())
        try Data("squatter".utf8).write(to: pair.raw.url)
        let back = BatchTrash.restore(result.moved)
        #expect(back.restored.first?.files.map(\.item) == [pair.jpg])
        #expect(back.failed.map(\.item) == [pair.raw] && back.failed[0].reason == String(localized: "原位置已经有同名文件"))
        #expect(try Data(contentsOf: pair.raw.url) == Data("squatter".utf8))
        #expect(exists(pair.jpg.url))
    }
}

// MARK: - 移动、复制

@Suite("磁盘那一层：移动和复制，一项要么都动要么都不动")
struct FileOpsTransferTests {
    /// 跨盘：不能直接改名。本机测试里只有一个可写的卷，用 sameVolume 返回 false 模拟（另一个卷的真机步骤见技术方案 7.4 第 6 条）
    private func cross(copy: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                       remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) -> BatchTransfer.Disk {
        BatchTransfer.Disk(sameVolume: { _, _ in false }, copy: copy, remove: remove)
    }

    @Test("一项用同一个序号：目标里只有 DSC.JPG 重名，两个文件和小文件都成了「DSC 2」，已有的不变（PR-125、防线 D5）")
    func sameNumber() throws {
        for mode in [BatchTransfer.Mode.move, .copy] {
            let pair = try Pair()
            let dest = try tmpFolder("dest")
            try Data("theirs".utf8).write(to: dest.appendingPathComponent("DSC.JPG"))
            let theirs = try fingerprint(dest)
            let result = BatchTransfer.run([pair.unit], to: dest, mode: mode, stop: .init())
            let placed = try #require(result.placed.first)
            #expect(placed.renamed)
            #expect(placed.files.map(\.destination.lastPathComponent) == ["DSC 2.JPG", "DSC 2.ARW"])
            #expect(placed.files[1].sidecar?.destination.lastPathComponent == "DSC 2.xmp")
            #expect(try listing(dest) == ["DSC 2.ARW", "DSC 2.JPG", "DSC 2.xmp", "DSC.JPG"])
            #expect(try fingerprint(dest)["DSC.JPG"] == theirs["DSC.JPG"])
        }
        // 只有小文件重名也一样
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        try Data("their xmp".utf8).write(to: dest.appendingPathComponent("DSC.xmp"))
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init())
        #expect(result.placed.first?.files.map(\.destination.lastPathComponent) == ["DSC 2.JPG", "DSC 2.ARW"])
        #expect(try Data(contentsOf: dest.appendingPathComponent("DSC.xmp")) == Data("their xmp".utf8))
    }

    @Test("同盘移动：第二个改名失败，第一个改回原处，编号不变；目标里什么都没留下（防线 D4）")
    func sameVolumeRollBack() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let before = try fingerprint(pair.folder)
        var disk = BatchTransfer.Disk.live
        disk.rename = { from, to in
            if from.lastPathComponent == "DSC.ARW" { throw Refused() }
            try BatchTransfer.renameExclusive(from, to: to)
        }
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        #expect(result.failed.first?.kind == .rolledBack && result.failed.first?.file == pair.raw)
        #expect(result.failed.first?.putBack == [pair.jpg.url])
        #expect(try fingerprint(pair.folder) == before)
        #expect(try listing(dest, hidden: true).isEmpty)
    }

    @Test("名字在定好序号之后被别人抢了：已放的撤回，整项换下一个序号重来，仍是同一个序号")
    func raceTakesNextNumber() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let once = Once()
        var disk = BatchTransfer.Disk.live
        disk.rename = { from, to in
            if to.lastPathComponent == "DSC.ARW", once.fire() {
                try Data("sneaky".utf8).write(to: to)
            }
            try BatchTransfer.renameExclusive(from, to: to)
        }
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        #expect(result.placed.first?.files.map(\.destination.lastPathComponent) == ["DSC 2.JPG", "DSC 2.ARW"])
        #expect(try listing(dest) == ["DSC 2.ARW", "DSC 2.JPG", "DSC 2.xmp", "DSC.ARW"])
        #expect(try Data(contentsOf: dest.appendingPathComponent("DSC.ARW")) == Data("sneaky".utf8))
        #expect(try listing(pair.folder) == ["other.jpg"])
    }

    @Test("复制：第二个复制失败，删掉刚复制的第一个副本，原件内容和修改时间不变（PR-118）")
    func copyRollBack() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let before = try fingerprint(pair.folder)
        var disk = BatchTransfer.Disk.live
        disk.copy = { from, to in
            if from.lastPathComponent == "DSC.ARW" { throw Refused() }
            try FileManager.default.copyItem(at: from, to: to)
        }
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .copy, stop: .init(), disk: disk)
        // 复制时原件一个都没动过：记成「没动成」，不是「放回原处」（C7–C12 审查第 5 条）
        #expect(result.failed.first?.kind == .failed && result.failed.first?.putBack == [] && result.placed.isEmpty)
        #expect(try listing(dest, hidden: true).isEmpty)
        #expect(try fingerprint(pair.folder) == before)
    }

    @Test("跨盘移动 A 段：第二个复制到一半磁盘满，两个原件都在，目标里没有任何残留（含 .yilan-*.tmp）")
    func crossVolumeCopyFails() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let before = try fingerprint(pair.folder)
        let disk = cross(copy: { from, to in
            if from.lastPathComponent == "DSC.ARW" {
                try Data("half".utf8).write(to: to)
                throw Refused()
            }
            try FileManager.default.copyItem(at: from, to: to)
        })
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        #expect(result.failed.count == 1 && result.placed.isEmpty && result.stranded.isEmpty)
        #expect(try fingerprint(pair.folder) == before)
        #expect(try listing(dest, hidden: true).isEmpty)
    }

    @Test("C7–C12 审查第 5 条：跨盘移动 A 段第二个复制时磁盘满：记成「没动成」，警告条写全文件名和「两个文件都留在原处」")
    func crossVolumeCopyFailsText() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let disk = cross(copy: { from, to in
            if from.lastPathComponent == "DSC.ARW" { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.copyItem(at: from, to: to)
        })
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        let failure = try #require(result.failed.first)
        #expect(failure.kind == .failed && failure.putBack.isEmpty && failure.file == pair.raw && failure.problem == .diskFull)
        let text = try #require(OpSummary.failure(.move, failure, unit: pair.unit))
        let full = String(localized: "op.problem.diskFull", defaultValue: "磁盘已满")
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(text == String(localized: "没有移动：\(full)。两个文件都留在原处。"))
        // 兜底：就算有人记成了「放回原处」却没放回任何文件，也不出残缺的半句
        var odd = failure
        odd.kind = .rolledBack
        #expect(OpSummary.failure(.move, odd, unit: pair.unit) == text)
        #expect(try listing(dest, hidden: true).isEmpty)
    }

    @Test("跨盘移动 B 段：删第二个原件失败，已删的第一个从副本复制回原处，目标里的副本都删掉，文件一个不少")
    func crossVolumeRemoveFails() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let before = try T5.snapshot(pair.folder)
        let raw = pair.raw.url
        let disk = cross(remove: { url in
            if url == raw { throw Refused() }
            try FileManager.default.removeItem(at: url)
        })
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        #expect(result.failed.first?.kind == .rolledBack && result.failed.first?.file == pair.raw)
        #expect(try T5.snapshot(pair.folder) == before)          // 内容和修改时间都和原来一样
        #expect(try listing(dest, hidden: true).isEmpty)
    }

    @Test("跨盘移动 B 段回退也失败：每个文件在哪如实记下，和磁盘上一致，内容不变")
    func crossVolumeStranded() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let shaJPG = try MetaFixtures.sha(pair.jpg.url)
        let raw = pair.raw.url
        let folder = pair.folder.standardizedFileURL.resolvingSymlinksInPath().path
        let disk = cross(copy: { from, to in
            // 往原文件夹复制回去的都失败
            if to.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path == folder { throw Refused() }
            try FileManager.default.copyItem(at: from, to: to)
        }, remove: { url in
            if url == raw { throw Refused() }
            try FileManager.default.removeItem(at: url)
        })
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        let stuck = try #require(result.stranded.first)
        let places = Dictionary(uniqueKeysWithValues: stuck.locations.map { ($0.file.lastPathComponent, $0.place) })
        #expect(places["DSC.ARW"] == .inPlace && places["DSC.xmp"] == .inPlace)
        #expect(exists(raw) && exists(pair.xmp) && !exists(pair.jpg.url))
        guard case .inFolder(let there)? = places["DSC.JPG"] else {
            Issue.record("JPG 应该记在目标文件夹里")
            return
        }
        #expect(try MetaFixtures.sha(there) == shaJPG)
        #expect(try listing(dest) == ["DSC.JPG"])
    }

    @Test("跨盘移动 B 段：原件在删除前被别的程序删掉，目标里核对过的副本保留，报告写明在目标文件夹（C3 审查修正）")
    func crossVolumeOriginalVanished() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let shaRAW = try MetaFixtures.sha(pair.raw.url)
        let raw = pair.raw.url
        // 删 DSC.ARW 之前它已经被别的程序直接删了（不是进废纸篓）：这一步报「不存在」
        let disk = cross(remove: { url in
            if url == raw { try? FileManager.default.removeItem(at: url) }
            try FileManager.default.removeItem(at: url)
        })
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: disk)
        let stuck = try #require(result.stranded.first)
        #expect(result.placed.isEmpty && result.failed.isEmpty && stuck.failedFile == raw)
        let places = Dictionary(uniqueKeysWithValues: stuck.locations.map { ($0.file.lastPathComponent, $0.place) })
        // 已删原件的 JPG 复制回了原处；原件还在的 xmp 原处不动
        #expect(places["DSC.JPG"] == .inPlace && places["DSC.xmp"] == .inPlace)
        #expect(exists(pair.jpg.url) && exists(pair.xmp))
        guard case .inFolder(let there)? = places["DSC.ARW"] else {
            Issue.record("RAW 应该记在目标文件夹里")
            return
        }
        #expect(there == dest.appendingPathComponent("DSC.ARW"))
        #expect(try MetaFixtures.sha(there) == shaRAW)
        #expect(try listing(dest, hidden: true) == ["DSC.ARW"])
    }

    @Test("单个文件跨盘移动（撤销移回）：原件在删除前消失，复制过去的那份保留，不算失败（C3 审查修正）")
    func singleMoveOriginalVanished() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let other = pair.single.files[0].item
        let sha = try MetaFixtures.sha(other.url)
        let result = BatchTransfer.run([pair.single], to: dest, mode: .move, stop: .init(), disk: cross())
        let placed = try #require(result.placed.first)
        let there = placed.files[0].destination
        let vanish: @Sendable (URL) throws -> Void = { url in
            if url == there { try? FileManager.default.removeItem(at: url) }
            try FileManager.default.removeItem(at: url)
        }
        // place 本身：原件没了，抛 OriginalGone，副本留在 kept
        let copyBack = pair.folder.appendingPathComponent("again.jpg")
        let source2 = dest.appendingPathComponent("second.jpg")
        try FileManager.default.copyItem(at: there, to: source2)
        let vanish2: @Sendable (URL) throws -> Void = { url in
            if url == source2 { try? FileManager.default.removeItem(at: url) }
            try FileManager.default.removeItem(at: url)
        }
        do {
            try BatchTransfer.place(source2, at: copyBack, mode: .move, disk: cross(remove: vanish2))
            Issue.record("应该报原件已经不在")
        } catch let gone as BatchTransfer.OriginalGone {
            #expect(gone.kept == copyBack)
        }
        #expect(try MetaFixtures.sha(copyBack) == sha)
        // 撤销移回：目标里那份在删除前消失，原位置复制回来的那份保留，算移回了
        let back = BatchTransfer.moveBack(result.placed, disk: cross(remove: vanish))
        #expect(back.failed.isEmpty && back.restored.first?.files.count == 1)
        #expect(try MetaFixtures.sha(other.url) == sha)
        #expect(!exists(there))
    }

    @Test("跨盘移动成功后撤销：两个文件和小文件都回到原处，内容和修改时间不变")
    func crossVolumeUndo() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        let before = try T5.snapshot(pair.folder)
        let result = BatchTransfer.run([pair.unit], to: dest, mode: .move, stop: .init(), disk: cross())
        #expect(result.placed.first?.files.count == 2)
        #expect(try listing(pair.folder) == ["other.jpg"])
        let back = BatchTransfer.moveBack(result.placed, disk: cross())
        #expect(back.failed.isEmpty && back.restored.first?.files.count == 2)
        #expect(try T5.snapshot(pair.folder) == before)
        #expect(try listing(dest, hidden: true).isEmpty)
    }

    @Test("锁定的原件复制出来的副本保持锁定；回退时副本先解锁再删，不留删不掉的文件（PR-215）")
    func lockedCopyRollBack() throws {
        let pair = try Pair()
        let dest = try tmpFolder("dest")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: pair.jpg.url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: pair.jpg.url.path) }
        var disk = BatchTransfer.Disk.live
        disk.copy = { from, to in
            if from.lastPathComponent == "DSC.ARW" { throw Refused() }
            try FileManager.default.copyItem(at: from, to: to)
        }
        let failed = BatchTransfer.run([pair.unit], to: dest, mode: .copy, stop: .init(), disk: disk)
        #expect(failed.failed.count == 1)
        #expect(try listing(dest, hidden: true).isEmpty)
        let ok = BatchTransfer.run([pair.unit], to: dest, mode: .copy, stop: .init())
        #expect(ok.placed.count == 1)
        #expect(FileLock.isLocked(dest.appendingPathComponent("DSC.JPG")) && !FileLock.isLocked(dest.appendingPathComponent("DSC.ARW")))
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: dest.appendingPathComponent("DSC.JPG").path)
    }
}

// MARK: - 开关全关时和 0.6 一样（接进浏览模型）

@Suite("开关全关：删除、移动、复制、撤销只动被点的那一个文件和它的小文件", .serialized)
@MainActor
struct FileOpsOffEquivalenceTests {
    /// 刻意「看起来到处是一对」的文件夹
    private func model() throws -> (BrowserModel, URL) {
        let folder = try tmpFolder("off")
        for name in ["DSC.ARW", "DSC.JPG", "DSC.xmp", "IMG_1.HEIC", "IMG_1.MOV"] { try Data("body of \(name)".utf8).write(to: folder.appendingPathComponent(name)) }
        let model = try T5.model(folder)
        model.setViewMode(.grid)
        return (model, folder)
    }

    private func named(_ model: BrowserModel, _ name: String) throws -> MediaItem {
        try #require(model.items.first { $0.name == name })
    }

    @Test("单项删除和撤销")
    func single() async throws {
        let (model, folder) = try model()
        let before = try fingerprint(folder)
        await model.performDelete(try named(model, "DSC.JPG"))
        #expect(try listing(folder) == ["DSC.ARW", "DSC.xmp", "IMG_1.HEIC", "IMG_1.MOV"])
        #expect(model.items.count == 3)
        guard case .trash(let unit)? = model.undoHistory.last else {
            Issue.record("应该有一条删除记录")
            return
        }
        #expect(unit.files.count == 1)
        await model.undoLast()
        #expect(try fingerprint(folder) == before)
        #expect(model.items.count == 4)
    }

    @Test("批量删除、移动、复制和撤销：项数等于文件数，提示条没有括号")
    func batch() async throws {
        let (model, folder) = try model()
        let before = try fingerprint(folder)
        let picked = [try named(model, "DSC.ARW"), try named(model, "IMG_1.HEIC")]
        await model.performBatchDelete(picked)
        #expect(try listing(folder) == ["DSC.JPG", "IMG_1.MOV"])     // RAW 带走了它的小文件
        #expect(model.toast?.text == String(localized: "已将 \(2) 项移到废纸篓"))
        await model.undoLast()
        #expect(try fingerprint(folder) == before)

        let dest = try tmpFolder("off-dest")
        await model.performTransfer(.move, [try named(model, "DSC.JPG"), try named(model, "IMG_1.MOV")], to: dest)
        #expect(try listing(dest) == ["DSC.JPG", "IMG_1.MOV"])
        #expect(model.toast?.text == String(localized: "已移动 \(2) 项到“\(dest.lastPathComponent)”"))
        await model.undoLast()
        #expect(try fingerprint(folder) == before)
        #expect(try listing(dest).isEmpty)

        await model.performTransfer(.copy, [try named(model, "DSC.ARW")], to: dest)
        #expect(try listing(dest) == ["DSC.ARW", "DSC.xmp"])
        #expect(try fingerprint(folder) == before)
    }
}
