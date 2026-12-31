import Darwin
import Foundation
import Testing
@testable import Yilan

// v0.7 C8：合成的一项整项删除、移动、复制（技术方案第四部分 3.8、3.10、5.1 的防线 D1–D6；spec PR-110 至 PR-140、PR-289 至 PR-293）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做；移到废纸篓用的是测试进程的假废纸篓。
// 合成开关由测试自己打开（pairSettings），后台读拍摄信息卡住，一对只由当场验来判（见 PairCheckTests 的 pairModel）

// MARK: - 工具

/// 一个文件的扩展属性（名字 → 内容）
private func xattrs(_ url: URL) -> [String: Data] {
    let path = url.path
    let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
    guard size > 0 else { return [:] }
    var buffer = [CChar](repeating: 0, count: size)
    _ = listxattr(path, &buffer, size, XATTR_NOFOLLOW)
    var result: [String: Data] = [:]
    for raw in buffer.split(separator: 0) {
        let name = String(decoding: raw.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length >= 0 else { continue }
        var data = Data(count: length)
        _ = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, length, 0, XATTR_NOFOLLOW) }
        result[name] = data
    }
    return result
}

private func setXattr(_ url: URL, _ name: String, _ value: String) {
    let data = Data(value.utf8)
    _ = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
}

/// 每个文件的全部「身份」：文件编号、内容、修改时间、扩展属性、锁定（防线 D1、D6）
private func identity(_ folder: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    for name in try listing(folder) {
        let url = folder.appendingPathComponent(name)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let ino = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let locked = attrs[.immutable] as? Bool ?? false
        let ext = xattrs(url).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.base64EncodedString())" }.joined(separator: ",")
        result[name] = "\(ino)|\(try MetaFixtures.sha(url))|\(mtime)|\(locked)|\(ext)"
    }
    return result
}

private func listing(_ folder: URL, hidden: Bool = false) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { hidden || !$0.hasPrefix(".") }.sorted()
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func content(_ url: URL) -> Data? { try? Data(contentsOf: url) }

private func noPermission() -> Error { CocoaError(.fileWriteNoPermission) }

/// 按第几次调用出错的磁盘（防线 D4 的逐步注入）
private final class Faults: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private let failAt: [String: Set<Int>]
    init(_ failAt: [String: Set<Int>]) { self.failAt = failAt }
    func hit(_ op: String) throws {
        let n = lock.withLock { () -> Int in
            let n = counts[op, default: 0]
            counts[op] = n + 1
            return n
        }
        if failAt[op]?.contains(n) == true { throw CocoaError(.fileWriteNoPermission) }
    }

    func disk(sameVolume: Bool) -> BatchTransfer.Disk {
        BatchTransfer.Disk(sameVolume: { _, _ in sameVolume },
                           copy: { try self.hit("copy"); try FileManager.default.copyItem(at: $0, to: $1) },
                           rename: { try self.hit("rename"); try BatchTransfer.renameExclusive($0, to: $1) },
                           remove: { try self.hit("remove"); try FileManager.default.removeItem(at: $0) })
    }
}

private let pairBoth = ["A.JPG": pcCam, "A.ARW": pcCam]
private let pairNot = ["A.JPG": pcCam, "A.ARW": pcOther]

// MARK: - 文字（纯函数）

@Suite("提示文字：项数、文件数、附带文件数、拆开数的组合（OpSummary）")
struct OpSummaryTests {
    @Test("括号：文件数不比项数多、又没有附带文件时没有括号，和 0.6 一样（PR-131、PR-139、PR-140）")
    func parenthetical() {
        #expect(OpSummary.parenthetical(units: 3, files: 3) == "")
        #expect(OpSummary.parenthetical(units: 3, files: 5)
                == String(localized: "（\(String(localized: "\(5) 个文件"))）"))
        #expect(OpSummary.parenthetical(units: 1, files: 1, companions: 1)
                == String(localized: "（\(String(localized: "含 \(String(localized: "\(1) 个附带文件"))"))）"))
        #expect(OpSummary.parenthetical(units: 8, files: 10, companions: 3)
                == String(localized: "（\(String(localized: "\(String(localized: "\(10) 个文件"))，另含 \(String(localized: "\(3) 个附带文件"))"))）"))
    }

    @Test("成功的提示条：一个文件的项和 0.6 一字不差；有两个文件的项时括号接在后面（PR-126、PR-137、PR-138）")
    func successTexts() {
        #expect(OpSummary.trashed(units: 2, files: 2, kept: []) == String(localized: "已将 \(2) 项移到废纸篓"))
        #expect(OpSummary.trashed(units: 3, files: 5, kept: [])
                == String(localized: "已将 \(3) 项移到废纸篓") + OpSummary.parenthetical(units: 3, files: 5))
        #expect(OpSummary.moved(units: 2, files: 2, folder: "待修") == String(localized: "已移动 \(2) 项到“\("待修")”"))
        #expect(OpSummary.moved(units: 1, files: 2, folder: "待修")
                == String(localized: "已移动 \(1) 项到“\("待修")”") + OpSummary.parenthetical(units: 1, files: 2))
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.copied(units: 2, files: 2, folder: "待修", renamed: 1)
                == String(localized: "已复制 \(2) 项到“\("待修")”，其中 \(1) 项重名，已加序号。"))
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.copied(units: 1, files: 2, folder: "待修", renamed: 1)
                == OpSummary.endSentence(String(localized: "已复制 \(1) 项到“\("待修")”") + OpSummary.parenthetical(units: 1, files: 2) + OpSummary.renamedClause(1)))
        // 常用文件夹才说重名（TF-82）；面板移动和 0.6 一样不说
        #expect(OpSummary.moved(units: 1, files: 1, folder: "F", renamed: 1) == String(localized: "已移动 \(1) 项到“\("F")”"))
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.moved(units: 1, files: 1, folder: "F", renamed: 1, origin: .favorite)
                == OpSummary.endSentence(String(localized: "已移动 \(1) 项到“\("F")”") + OpSummary.renamedClause(1)))
        // 批量、没有确认框时拆开的半句（PR-26）
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.moved(units: 3, files: 3, folder: "F", split: 2)
                == OpSummary.endSentence(String(localized: "已移动 \(3) 项到“\("F")”") + String(localized: "，\(2) 项不是同一张照片，已拆成两项")))
    }

    @Test("确认框标题：「个项目」改成「项」，带文件数时括号接在「N 项」后面（PR-129、PR-132）")
    func titles() {
        #expect(OpSummary.batchTitle(scope: .some, units: 3, files: 3) == String(localized: "将 \(3) 项\("")移到废纸篓？"))
        #expect(OpSummary.batchTitle(scope: .wholeFilter, units: 3, files: 5)
                == String(localized: "将筛选出的全部 \(3) 项\(OpSummary.parenthetical(units: 3, files: 5))移到废纸篓？"))
        #expect(OpSummary.batchTitle(scope: .wholeFolder, units: 3, files: 5)
                == String(localized: "将这个文件夹里的全部 \(3) 项\(OpSummary.parenthetical(units: 3, files: 5))移到废纸篓？"))
        #expect(OpSummary.pairsNote(rawPlusJPEG: 0, live: 0) == nil)
        #expect(OpSummary.pairsNote(rawPlusJPEG: 1, live: 0) == String(localized: "其中 1 项有两个文件（\("RAW + JPEG")），两个文件一起移走。"))
        #expect(OpSummary.pairsNote(rawPlusJPEG: 1, live: 1)
                == String(localized: "其中 \(2) 项各有两个文件（\(String(localized: "\(1) 项 RAW + JPEG") + String(localized: "、") + String(localized: "\(1) 项实况照片"))），两个文件一起移走。"))
        #expect(OpSummary.splitNote(0) == nil)
    }

    @Test("一个文件的项没动成：不给新句子（调用方照 0.6 提示）；两个文件的项按原因写明哪个文件（PR-113、PR-117、PR-118、PR-293）")
    func failureTexts() throws {
        let jpg = MediaItem(url: URL(fileURLWithPath: "/tmp/x/DSC.JPG"), format: .standard, fileSize: 1, modificationDate: .distantPast)
        let raw = MediaItem(url: URL(fileURLWithPath: "/tmp/x/DSC.ARW"), format: .raw, fileSize: 1, modificationDate: .distantPast)
        let pair = OpUnit.forTesting([OpFile(item: jpg, sidecars: []), OpFile(item: raw, sidecars: [])], kind: .rawPlusJPEG)
        let single = OpUnit.forTesting([OpFile(item: jpg, sidecars: [])])
        let denied = UnitFailure(shown: jpg, file: raw, reason: "x", kind: .preflight, problem: .noPermission)
        #expect(OpSummary.failure(.trash, denied, unit: single) == nil)
        let about = String(localized: "\("DSC.ARW") 没有权限")
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.failure(.trash, denied, unit: pair) == String(localized: "没有删除：\(about)。两个文件都留在原处。"))
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.failure(.move, denied, unit: pair) == String(localized: "没有移动：\(about)。两个文件都留在原处。"))
        let rolled = UnitFailure(shown: jpg, file: raw, reason: "x", putBack: [jpg.url], kind: .rolledBack, problem: .noPermission)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.failure(.trash, rolled, unit: pair) == String(localized: "无法移到废纸篓：\(about)。\("DSC.JPG") 已放回原处。"))
        let full = UnitFailure(shown: jpg, file: raw, reason: "x", kind: .rolledBack, problem: .diskFull)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.failure(.copy, full, unit: pair)
                == String(localized: "无法复制：\(String(localized: "op.problem.diskFull", defaultValue: "磁盘已满"))。两个文件都没有复制。"))
        let gone = UnitFailure(shown: jpg, file: raw, reason: "x", kind: .missing, problem: .missing)
        #expect(OpSummary.failure(.trash, gone, unit: pair) == String(localized: "没有删除：\(String(localized: "\("DSC.ARW") 已经不在这个文件夹"))"))
        let locked = UnitFailure(shown: jpg, file: raw, reason: "x", kind: .preflight, problem: .locked)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.failure(.trash, locked, unit: pair)
                == String(localized: "这一项受保护（\("DSC.ARW") 已锁定），两个文件都没有删除。先在访达的“显示简介”里取消“已锁定”。"))
    }

    @Test("多项提示框：前 5 行 +「还有 N 个」，N ≥ 1 才有（4、5、6、12 项）")
    func listTruncation() {
        func report(_ n: Int) -> ItemListReport {
            ItemListReport.make(title: "t", message: "m", rows: (0..<n).map { .init(name: "f\($0)", detail: "d") },
                                actionTitle: "a", action: .openTrash)
        }
        #expect(report(4).rows.count == 4 && report(4).more == 0)
        #expect(report(5).rows.count == 5 && report(5).more == 0)
        #expect(report(6).rows.count == 5 && report(6).more == 1)
        #expect(report(12).rows.count == 5 && report(12).more == 7)
    }

    @Test("放不回去的提示框：标题、正文用 RAW / JPEG 称呼，逐个文件写明在哪；删除时按钮是打开废纸篓（PR-119、PR-120）")
    func strandedTexts() {
        let folder = URL(fileURLWithPath: "/tmp/x", isDirectory: true)
        let jpg = MediaItem(url: folder.appendingPathComponent("DSC.JPG"), format: .standard, fileSize: 1, modificationDate: .distantPast)
        let raw = folder.appendingPathComponent("DSC.ARW")
        let trashed = URL(fileURLWithPath: "/tmp/trash/DSC.JPG")
        let unit = StrandedUnit(shown: jpg, failedFile: raw, reason: "x",
                                locations: [.init(file: jpg.url, place: .inTrash(trashed)), .init(file: raw, place: .inPlace)],
                                problem: .noPermission)
        let alert = OpSummary.stranded(.trash, unit, kind: .rawPlusJPEG)
        #expect(alert.title == String(localized: "“\("DSC")”的两个文件现在不在一起"))
        #expect(alert.rows.map(\.name) == ["DSC.JPG", "DSC.ARW"])
        #expect(alert.rows[0].place == String(localized: "在废纸篓里"))
        #expect(alert.rows[1].place == String(localized: "在原处：\("/tmp/x")"))
        #expect(alert.action == .openTrash)
        let moved = StrandedUnit(shown: jpg, failedFile: raw, reason: "x",
                                 locations: [.init(file: jpg.url, place: .inFolder(URL(fileURLWithPath: "/tmp/待修/DSC.JPG"))),
                                             .init(file: raw, place: .inPlace)], problem: .noPermission)
        let moveAlert = OpSummary.stranded(.move, moved, kind: .rawPlusJPEG, folder: URL(fileURLWithPath: "/tmp/待修"))
        #expect(moveAlert.rows[0].place == String(localized: "在“\("待修")”里"))
        #expect(moveAlert.action == .reveal([URL(fileURLWithPath: "/tmp/待修/DSC.JPG")]))
    }
}

// MARK: - 接进浏览模型

@Suite("合成的一项整项删除、移动、复制（C8）", .serialized)
@MainActor
struct PairOpsModelTests {
    @Test("防线 D1：验不过的一对，删除、移动、复制都只动显示的那个；另一个文件编号、内容、修改时间、扩展属性、位置都不变（PR-21）")
    func candidateOnlyShown() async throws {
        for action in [OpAction.trash, .move, .copy] {
            for records in [pairNot, ["A.JPG": pcCam]] {      // 不同相机；RAW 读不出
                let dir = try pairTmpFolder("d1", ["A.ARW", "A.JPG"])
                let dest = try pairTmpFolder("d1-dest", [])
                defer {
                    try? FileManager.default.removeItem(at: dir)
                    try? FileManager.default.removeItem(at: dest)
                }
                setXattr(dir.appendingPathComponent("A.ARW"), "com.yilan.test", "keep me")
                let rawBefore = try #require(try identity(dir)["A.ARW"])
                let m = try pairModel(dir, reader: PairTestReader(records))
                let a = try #require(m.items.first { $0.name == "A.JPG" })
                let op: OpSummary.Op
                switch action {
                case .trash:
                    op = .trash
                    await m.performDelete(a)
                case .move:
                    op = .move
                    await m.performTransfer(.move, [a], to: dest)
                default:
                    op = .copy
                    await m.performTransfer(.copy, [a], to: dest)
                }
                #expect(try identity(dir)["A.ARW"] == rawBefore, "\(action)")
                #expect(try listing(dest) == (action == .trash ? [] : ["A.JPG"]))
                #expect(exists(dir.appendingPathComponent("A.JPG")) == (action == .copy))
                #expect(m.toast?.text == OpSummary.splitOne(op, name: "A.JPG"))
                #expect(m.toast?.tone == .warning)
                // 删除、移动带撤销，复制不带（PR-22）
                #expect((m.toast?.action != nil) == true)
                #expect(m.items.map(\.name).contains("A.ARW"))
            }
        }
    }

    @Test("单项删除：确认框多一行说明另一个文件；确认后两个文件一起进废纸篓，提示带文件数；⌘Z 两个都回来，编号不变（PR-127、PR-126、PR-141）")
    func singleDeleteAndUndo() async throws {
        let dir = try pairTmpFolder("single", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let m = try pairModel(dir, reader: PairTestReader(pairBoth), settings: settings)
        #expect(m.current?.name == "A.JPG")
        m.requestDelete()
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDeleteNote == String(localized: "这一项是 \("RAW + JPEG")，\("A.ARW") 会一起移走（共 \(2) 个文件）。"))
        m.confirmDelete()
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try listing(dir) == ["B.jpg"])
        #expect(m.items.map(\.name) == ["B.jpg"])
        #expect(m.toast?.text == String(localized: "已移到废纸篓") + OpSummary.parenthetical(units: 1, files: 2))
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
    }

    @Test("一个文件的项：确认框没有多出的一行，和 0.6 相同（PR-131）")
    func singleFileNoNote() async throws {
        let dir = try pairTmpFolder("plain", ["B.jpg", "C.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let m = try pairModel(dir, reader: PairTestReader([:]), settings: settings)
        m.requestDelete()
        #expect(m.pendingDelete != nil)          // 没有要验的：当场就弹，和 0.6 一样是同步的
        #expect(m.pendingDeleteNote == nil)
        m.cancelDelete()
    }

    @Test("批量删除：确认框标题是项数加文件数，说明写明几项有两个文件；确认后整项移走；⌘Z 一次全部放回（PR-129、PR-130、PR-137、PR-141）")
    func batchDeleteAndUndo() async throws {
        let dir = try pairTmpFolder("batch", ["A.ARW", "A.JPG", "B.jpg", "C.HEIC", "C.MOV"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam,
                                     "C.HEIC": CaptureRecord(livePhotoID: "X"), "C.MOV": CaptureRecord(livePhotoID: "X")])
        let m = try pairModel(dir, reader: reader, grid: true)
        m.selectAllInGrid()
        m.requestBatchDelete()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        let request = try #require(m.pendingBatchDelete)
        #expect(request.count == 3 && request.plan.mediaFileCount == 5 && request.scope == .wholeFolder)
        #expect(request.title == String(localized: "将这个文件夹里的全部 \(3) 项\(OpSummary.parenthetical(units: 3, files: 5))移到废纸篓？"))
        #expect(request.notes.map(\.text) == [OpSummary.pairsNote(rawPlusJPEG: 1, live: 1)])
        m.confirmBatchDelete()
        #expect(await T5.waitFor { m.items.isEmpty && !m.batchRunning && m.toast != nil })
        #expect(try listing(dir).isEmpty)
        #expect(m.toast?.text == String(localized: "已将 \(3) 项移到废纸篓") + OpSummary.parenthetical(units: 3, files: 5))
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg", "C.HEIC"])
    }

    @Test("批量删除时验不过的拆开：确认框说明写明，只删显示的那个；取消后保持拆开（PR-26、PR-198）")
    func batchSplitNote() async throws {
        let dir = try pairTmpFolder("batch-split", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(pairNot), grid: true)
        m.selectAllInGrid()
        m.requestBatchDelete()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        let request = try #require(m.pendingBatchDelete)
        #expect(request.count == 2 && request.notes.map(\.text) == [OpSummary.splitNote(1)])
        m.cancelBatchDelete()
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.jpg"])
    }

    @Test("防线 D3：列表读完之后 RAW 才被锁定（一览不知道），删除、移动开始前检查拦下，两个文件都不动；复制照常")
    func lockedAfterListing() async throws {
        for mode in ["trash", "move", "copy"] {
            let dir = try pairTmpFolder("d3", ["A.ARW", "A.JPG"])
            let dest = try pairTmpFolder("d3-dest", [])
            let raw = dir.appendingPathComponent("A.ARW")
            defer {
                try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: raw.path)
                try? FileManager.default.removeItem(at: dir)
                try? FileManager.default.removeItem(at: dest)
            }
            let m = try pairModel(dir, reader: PairTestReader(pairBoth))
            try await Task.sleep(for: .milliseconds(300))          // 让打开时的锁定检查先做完
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: raw.path)
            #expect(m.protectedURLs.isEmpty)
            let before = try identity(dir)
            let a = try #require(m.current)
            switch mode {
            case "trash": await m.performDelete(a)
            case "move": await m.performTransfer(.move, [a], to: dest)
            default: await m.performTransfer(.copy, [a], to: dest)
            }
            #expect(try identity(dir) == before, "\(mode)")
            switch mode {
            case "trash":
                // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
                #expect(m.toast?.text == String(localized: "这一项受保护（\("A.ARW") 已锁定），两个文件都没有删除。先在访达的“显示简介”里取消“已锁定”。"))
                #expect(!m.canUndo)
            case "move":
                // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
                #expect(m.toast?.text == String(localized: "这一项受保护（\("A.ARW") 已锁定），先在访达的“显示简介”里取消“已锁定”才能移动。"))
                #expect(try listing(dest).isEmpty)
            default:
                #expect(try listing(dest) == ["A.ARW", "A.JPG"])
                // 副本保持锁定（LK8-03）
                #expect(FileLock.isLocked(dest.appendingPathComponent("A.ARW")))
                try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: dest.appendingPathComponent("A.ARW").path)
            }
        }
    }

    @Test("防线 D3：开始前检查时 RAW 已经不在：两个都不动，按文件夹实际情况更新列表（PR-293）")
    func missingBeforeStart() async throws {
        let dir = try pairTmpFolder("d3-missing", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(pairBoth))
        let a = try #require(m.current)
        let plan = await m.planUnits(for: [a], action: .trash)
        #expect(plan.units.first?.files.count == 2)
        // 计划定好之后（例如确认框开着时）别的程序删掉了 RAW
        try FileManager.default.removeItem(at: dir.appendingPathComponent("A.ARW"))
        await m.performDelete(a, plan: plan)
        #expect(try listing(dir) == ["A.JPG"])
        #expect(m.toast?.text == String(localized: "没有删除：\(String(localized: "\("A.ARW") 已经不在这个文件夹"))"))
        #expect(await T5.waitFor { m.items.map(\.name) == ["A.JPG"] })
    }

    @Test("防线 D4：删到一半第二个失败，第一个放回原处，编号不变；警告条写明（PR-117）")
    func secondTrashFails() async throws {
        let dir = try pairTmpFolder("d4", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(pairBoth))
        let a = try #require(m.current)
        await m.performDelete(a, trash: { url in
            if url.lastPathComponent == "A.ARW" { throw noPermission() }
            return try TrashService.trash(url)
        })
        #expect(try identity(dir) == before)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "无法移到废纸篓：\(String(localized: "\("A.ARW") 没有权限"))。\("A.JPG") 已放回原处。"))
        #expect(!m.canUndo && m.items.map(\.name) == ["A.JPG"])
    }

    @Test("防线 D4：放回也失败：提示框逐个写明每个文件在哪，和磁盘一致；关掉后按文件夹实际情况显示（PR-119、PR-122）")
    func strandedAlert() async throws {
        let dir = try pairTmpFolder("d4-stranded", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(pairBoth))
        let a = try #require(m.current)
        await m.performDelete(a, trash: { url in
            if url.lastPathComponent == "A.ARW" { throw noPermission() }
            return try TrashService.trash(url)
        }, restore: { _ in throw noPermission() })
        let alert = try #require(m.strandedAlert)
        #expect(m.batchModalOpen && !m.canUndo)
        #expect(alert.title == String(localized: "“\("A")”的两个文件现在不在一起"))
        #expect(Set(alert.rows.map(\.name)) == ["A.JPG", "A.ARW"])
        #expect(alert.rows.first { $0.name == "A.JPG" }?.place == String(localized: "在废纸篓里"))
        #expect(alert.rows.first { $0.name == "A.ARW" }?.place.hasSuffix(dir.lastPathComponent) == true)
        #expect(try listing(dir) == ["A.ARW"])
        // 提示框开着：别的键不起作用；回车、Esc 交给提示框（「好」）
        #expect(m.handleKey(try T5.key(49, " ")))
        let enter = try T5.key(36, "\r"), escape = try T5.key(53)
        #expect(!m.handleKey(enter) && !m.handleKey(escape))
        m.dismissStrandedAlert()
        #expect(m.strandedAlert == nil)
        #expect(await T5.waitFor { m.items.map(\.name) == ["A.ARW"] })
    }

    @Test("防线 D5：目标里已有 A.JPG：两个文件用同一个序号，提示写明重名（PR-125）")
    func sameNumberInModel() async throws {
        let dir = try pairTmpFolder("d5", ["A.ARW", "A.JPG"])
        let dest = try pairTmpFolder("d5-dest", ["A.JPG"])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let theirs = try identity(dest)
        let m = try pairModel(dir, reader: PairTestReader(pairBoth))
        await m.performTransfer(.copy, [try #require(m.current)], to: dest)
        #expect(try listing(dest) == ["A 2.ARW", "A 2.JPG", "A.JPG"])
        #expect(try identity(dest)["A.JPG"] == theirs["A.JPG"])
        #expect(m.toast?.text == OpSummary.copied(units: 1, files: 2, folder: dest.lastPathComponent, renamed: 1))
    }

    @Test("回退时没能删掉的副本：单独一个提示框逐个写明在哪，原件都在原处（dev-notes 第 2 条）")
    func leftoverCopies() async throws {
        let dir = try pairTmpFolder("leftover", ["A.ARW", "A.JPG"])
        let dest = try pairTmpFolder("leftover-dest", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(pairBoth))
        let faults = Faults(["copy": [1], "remove": Set(0..<20)])
        await m.performTransfer(.copy, [try #require(m.current)], to: dest, disk: faults.disk(sameVolume: true))
        #expect(try identity(dir) == before)
        let report = try #require(m.itemListReport)
        #expect(report.title == String(localized: "有 \(1) 个副本没能删掉"))
        #expect(report.rows.map(\.name) == ["A.JPG"])
        #expect(try listing(dest, hidden: true) == ["A.JPG"])
        #expect(report.action == .reveal([dest.appendingPathComponent("A.JPG")]))
        m.dismissItemListReport(performAction: false)
        #expect(m.itemListReport == nil && !m.batchModalOpen)
    }

    @Test("防线 D6：只是打开、浏览、筛选、切换视图、开关合成、当场验——文件一个字节、一个属性都不动")
    func readOnly() async throws {
        let dir = try pairTmpFolder("d6", ["A.ARW", "A.JPG", "B.jpg", "C.HEIC", "C.MOV", "A.xmp"])
        defer { try? FileManager.default.removeItem(at: dir) }
        setXattr(dir.appendingPathComponent("A.ARW"), "com.yilan.test", "keep me")
        let before = try identity(dir)
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam,
                                     "C.HEIC": CaptureRecord(livePhotoID: "X"), "C.MOV": CaptureRecord(livePhotoID: "X")])
        let m = try pairModel(dir, reader: reader)
        m.next()
        m.next()
        m.previous()
        m.setFilter(.images)
        m.setFilter(.all)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        for action in [OpAction.trash, .move, .copy, .rate, .tag] {
            _ = await m.planUnits(for: m.selectedItems, action: action)
        }
        m.settings.pairRawJPEG = false
        m.pairingSettingsChanged()
        m.settings.pairRawJPEG = true
        m.pairingSettingsChanged()
        m.setViewMode(.gallery)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try identity(dir) == before)
    }

    @Test("C7–C12 审查第 4 条：单项确认框开着时 RAW 被别的程序用同名文件换掉：确认后按现在的文件重新核对，验不过只删显示的那个")
    func staleSingleConfirm() async throws {
        let dir = try pairTmpFolder("stale-one", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let reader = PairTestReader(pairBoth)
        let m = try pairModel(dir, reader: reader, settings: settings)
        m.requestDelete()
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDeletePlan?.units.first?.files.count == 2)
        // 确认框开着：别的程序把 DSC.ARW 换成另一台相机拍的同名文件（文件夹监听的变化还没到）
        let raw = dir.appendingPathComponent("A.ARW")
        try Data("another camera, another size".utf8).write(to: raw)
        reader.set("A.ARW", pcOther)
        m.confirmDelete()
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try Data(contentsOf: raw) == Data("another camera, another size".utf8))
        #expect(try listing(dir) == ["A.ARW", "B.jpg"])
        #expect(m.toast?.text == OpSummary.splitOne(.trash, name: "A.JPG"))
    }

    @Test("C7–C12 审查第 4 条：批量确认框开着时计划过时，同样重新核对")
    func staleBatchConfirm() async throws {
        let dir = try pairTmpFolder("stale-batch", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = PairTestReader(pairBoth)
        let m = try pairModel(dir, reader: reader, grid: true)
        m.selectAllInGrid()
        m.requestBatchDelete()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        #expect(m.pendingBatchDelete?.plan.mediaFileCount == 3)
        let raw = dir.appendingPathComponent("A.ARW")
        try Data("another camera, another size".utf8).write(to: raw)
        reader.set("A.ARW", pcOther)
        m.confirmBatchDelete()
        #expect(await T5.waitFor { !m.batchRunning && !m.trashBusy && m.toast != nil })
        #expect(try listing(dir) == ["A.ARW"])
        #expect(try Data(contentsOf: raw) == Data("another camera, another size".utf8))
    }

    @Test("C7–C12 审查第 4 条：移动的确认框开着时计划过时，同样重新核对，被换掉的 RAW 留在原处")
    func staleTransferConfirm() async throws {
        let dir = try pairTmpFolder("stale-move", ["A.ARW", "A.JPG"])
        let dest = try pairTmpFolder("stale-move-dest", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let reader = PairTestReader(pairBoth)
        let m = try pairModel(dir, reader: reader)
        let a = try #require(m.current)
        let raw = dir.appendingPathComponent("A.ARW")
        await m.performTransfer(.move, [a], to: dest, confirm: { plan in
            #expect(plan.mediaFileCount == 2)
            try? Data("another camera, another size".utf8).write(to: raw)
            reader.set("A.ARW", pcOther)
            return true
        })
        #expect(try listing(dest) == ["A.JPG"])
        #expect(try listing(dir) == ["A.ARW"])
        #expect(try Data(contentsOf: raw) == Data("another camera, another size".utf8))
    }
}

// MARK: - 防线 D4：逐步注入

@Suite("防线 D4：每一步都可能失败，文件一个不少，报告和磁盘一致")
struct PairFaultSweepTests {
    /// 一对 RAW + JPEG，RAW 带 A.xmp
    private func pair() throws -> (folder: URL, unit: OpUnit, bodies: [String: Data]) {
        let dir = try pairTmpFolder("sweep", [])
        var bodies: [String: Data] = [:]
        for (name, body) in [("A.JPG", "jpeg"), ("A.ARW", "raw body, longer"), ("A.xmp", "<xmp/>")] {
            bodies[name] = Data(body.utf8)
            try bodies[name]!.write(to: dir.appendingPathComponent(name))
        }
        let items = try FolderScanner.scan(folder: dir)
        let jpg = try #require(items.first { $0.name == "A.JPG" })
        let raw = try #require(items.first { $0.name == "A.ARW" })
        let unit = OpUnit.forTesting([OpFile(item: jpg, sidecars: []), OpFile(item: raw, sidecars: [dir.appendingPathComponent("A.xmp")])],
                                     kind: .rawPlusJPEG)
        return (dir, unit, bodies)
    }

    /// 结果和磁盘对得上；每个文件至少有一份，内容不变
    private func check(_ result: BatchTransfer.Result, mode: BatchTransfer.Mode, folder: URL, dest: URL,
                       bodies: [String: Data], label: String) throws {
        let outcomes = result.placed.count + result.failed.count + result.stranded.count
        #expect(outcomes == 1, "\(label)")
        let destNames = Set(try listing(dest, hidden: true))
        if let placed = result.placed.first {
            for file in placed.files {
                #expect(content(file.destination) == bodies[file.item.name], "\(label)")
                #expect(exists(file.item.url) == (mode == .copy), "\(label)")
                if let side = file.sidecar { #expect(content(side.destination) == bodies["A.xmp"], "\(label)") }
            }
        } else if let failed = result.failed.first {
            for (name, body) in bodies { #expect(content(folder.appendingPathComponent(name)) == body, "\(label) \(name)") }
            // 目标里只剩报出来的副本
            #expect(destNames == Set(failed.leftovers.map(\.lastPathComponent)), "\(label) \(destNames)")
            for copy in failed.leftovers { #expect(bodies.values.contains(content(copy) ?? Data()), "\(label)") }
        } else if let stuck = result.stranded.first {
            var accounted = Set<String>()
            for location in stuck.locations {
                let name = location.file.lastPathComponent
                accounted.insert(name)
                switch location.place {
                case .inPlace: #expect(content(location.file) == bodies[name], "\(label) \(name) 原处")
                case .inFolder(let url): #expect(content(url) == bodies[name], "\(label) \(name) 目标")
                case .inTrash: Issue.record("移动不会进废纸篓")
                }
            }
            #expect(accounted == Set(bodies.keys), "\(label) \(accounted)")
            let listed = Set(stuck.locations.compactMap { location -> String? in
                if case .inFolder(let url) = location.place { return url.lastPathComponent }
                return nil
            }).union(stuck.leftovers.map(\.lastPathComponent))
            #expect(destNames.isSubset(of: listed), "\(label) \(destNames)")
        }
        // 每个文件至少有一份
        let inDest = try listing(dest, hidden: true).compactMap { content(dest.appendingPathComponent($0)) }
        for (name, body) in bodies {
            let somewhere = content(folder.appendingPathComponent(name)) == body || inDest.contains(body)
            #expect(somewhere, "\(label) \(name) 丢了")
        }
    }

    @Test("移动（同盘、跨盘）和复制：copy / rename / remove 在第 i 次、再加第 j 次失败的每种组合")
    func transferSweep() throws {
        var runs = 0
        for mode in [BatchTransfer.Mode.move, .copy] {
            for same in [true, false] where !(mode == .copy && !same) {
                for (opA, opB) in [("copy", "copy"), ("rename", "rename"), ("remove", "remove"), ("copy", "remove")] {
                    for i in 0..<7 {
                        for j in [-1] + Array(0..<8) where opA != opB || j > i || j == -1 {
                            var fail: [String: Set<Int>] = [opA: [i]]
                            if j >= 0 { fail[opB, default: []].insert(j) }
                            let (folder, unit, bodies) = try pair()
                            let dest = try pairTmpFolder("sweep-dest", [])
                            defer {
                                try? FileManager.default.removeItem(at: folder)
                                try? FileManager.default.removeItem(at: dest)
                            }
                            let result = BatchTransfer.run([unit], to: dest, mode: mode, stop: .init(),
                                                           disk: Faults(fail).disk(sameVolume: same))
                            try check(result, mode: mode, folder: folder, dest: dest, bodies: bodies,
                                      label: "\(mode) same=\(same) \(fail)")
                            runs += 1
                        }
                    }
                }
            }
        }
        #expect(runs > 200)
    }

    @Test("移到废纸篓：第 i 个文件移不走、放回时第 j 个也失败的每种组合，报告和磁盘一致")
    func trashSweep() throws {
        let trashDir = try pairTmpFolder("sweep-trash", [])
        defer { try? FileManager.default.removeItem(at: trashDir) }
        for i in 0..<3 {
            for j in [-1, 0, 1, 2] {
                let (folder, unit, bodies) = try pair()
                defer { try? FileManager.default.removeItem(at: folder) }
                let trashFaults = Faults(["t": [i]])
                let restoreFaults = Faults(j >= 0 ? ["r": [j]] : [:])
                let result = BatchTrash.run([unit], stop: .init(), trash: { url in
                    try trashFaults.hit("t")
                    return try TrashService.moveToFakeTrash(url, directory: trashDir)
                }, restore: { entry in
                    try restoreFaults.hit("r")
                    try TrashService.restore(entry)
                })
                let label = "i=\(i) j=\(j)"
                if let moved = result.moved.first {
                    // 第 i 次调用没有发生（文件没那么多）：全部进了废纸篓
                    #expect(moved.files.allSatisfy { !exists($0.item.url) }, "\(label)")
                } else if let failed = result.failed.first {
                    #expect(failed.problem == .noPermission, "\(label)")
                    for (name, body) in bodies { #expect(content(folder.appendingPathComponent(name)) == body, "\(label) \(name)") }
                } else if let stuck = result.stranded.first {
                    #expect(Set(stuck.locations.map(\.file.lastPathComponent)) == Set(bodies.keys), "\(label)")
                    for location in stuck.locations {
                        let name = location.file.lastPathComponent
                        switch location.place {
                        case .inPlace: #expect(content(location.file) == bodies[name], "\(label) \(name)")
                        case .inTrash(let url):
                            #expect(content(url) == bodies[name], "\(label) \(name)")
                            try FileManager.default.moveItem(at: url, to: location.file)    // 收拾
                        case .inFolder: Issue.record("删除不会进别的文件夹")
                        }
                    }
                } else {
                    Issue.record("\(label)：应该失败或放不回去")
                }
            }
        }
    }
}

// MARK: - C9 撤销

@Suite("撤销合成的一项（C9）", .serialized)
@MainActor
struct PairUndoTests {
    @Test("撤销一批时只有一项里有一个文件放不回去：其余照常放回，警告条「无法撤销：原因」，放不回的留在废纸篓（PR-142）")
    func onePairBlocked() async throws {
        let dir = try pairTmpFolder("undo1", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(pairBoth), grid: true)
        m.selectAllInGrid()
        await m.performBatchDelete(m.selectedItems)
        #expect(try listing(dir).isEmpty)
        // 别的程序在原位置放了一个同名的 A.ARW
        try Data("someone else".utf8).write(to: dir.appendingPathComponent("A.ARW"))
        await m.undoLast()
        #expect(try listing(dir) == ["A.ARW", "A.JPG", "B.jpg"])
        #expect(content(dir.appendingPathComponent("A.ARW")) == Data("someone else".utf8))
        #expect(m.toast?.text == String(localized: "无法撤销：\(String(localized: "原位置已经有同名文件"))"))
        #expect(m.batchReport == nil && m.itemListReport == nil && !m.canUndo)
    }

    @Test("撤销时不止一项放不回去：只出一个多项提示框，每个放不回去的文件一行（PR-308）")
    func manyBlocked() async throws {
        let dir = try pairTmpFolder("undo2", ["A.ARW", "A.JPG", "C.ARW", "C.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam, "C.JPG": pcCam, "C.ARW": pcCam]), grid: true)
        m.selectAllInGrid()
        await m.performBatchDelete(m.selectedItems)
        for name in ["A.ARW", "C.ARW"] { try Data("theirs".utf8).write(to: dir.appendingPathComponent(name)) }
        await m.undoLast()
        let report = try #require(m.itemListReport)
        #expect(report.title == String(localized: "有 \(2) 项无法放回原位"))
        // 负责人定：「项目」改「项」（阶段 5 设计稿对照，画板 449）；英文不变
        #expect(report.title == "有 2 项无法放回原位" || report.title == "2 items couldn’t be put back")
        #expect(report.rows.map(\.name) == ["A.ARW", "C.ARW"])
        #expect(report.action == .openTrash)
        #expect(try listing(dir) == ["A.ARW", "A.JPG", "B.jpg", "C.ARW", "C.JPG"])
    }

    @Test("撤销移动时小文件移不回去：照片照常回来，不再悄悄跳过，说明原因；小文件留在目标文件夹（PR-259）")
    func sidecarBlocked() async throws {
        let dir = try pairTmpFolder("undo3", ["A.ARW", "A.xmp", "B.jpg"])
        let dest = try pairTmpFolder("undo3-dest", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let m = try pairModel(dir, reader: PairTestReader([:]))
        let raw = try #require(m.items.first { $0.name == "A.ARW" })
        await m.performTransfer(.move, [raw], to: dest)
        #expect(try listing(dest) == ["A.ARW", "A.xmp"])
        try Data("new xmp".utf8).write(to: dir.appendingPathComponent("A.xmp"))
        await m.undoLast()
        #expect(try listing(dir) == ["A.ARW", "A.xmp", "B.jpg"])
        #expect(try listing(dest) == ["A.xmp"])
        #expect(m.toast?.text == String(localized: "无法撤销：\(String(localized: "原位置已经有同名文件"))"))
    }

    @Test("撤销放回时小文件留在废纸篓：结果里报出来，算 0.6 没有的情况")
    func trashSidecarReported() throws {
        let dir = try pairTmpFolder("undo4", ["A.ARW", "A.xmp"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = try FolderScanner.scan(folder: dir)
        let raw = try #require(items.first)
        let unit = OpUnit.forTesting([OpFile(item: raw, sidecars: [dir.appendingPathComponent("A.xmp")])])
        let moved = try #require(BatchTrash.run([unit], stop: .init()).moved.first)
        try Data("new xmp".utf8).write(to: dir.appendingPathComponent("A.xmp"))
        let result = BatchTrash.restore([moved])
        #expect(result.failed.isEmpty && result.restored.count == 1)
        let problem = try #require(result.problems.first)
        #expect(problem.beyond06 && problem.rows.map(\.name) == ["A.xmp"])
        #expect(exists(problem.rows[0].now))
    }
}
