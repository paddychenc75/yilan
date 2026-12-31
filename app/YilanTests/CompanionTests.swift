import Foundation
import Testing
@testable import Yilan

// v0.7 C18：相机附带文件（.LRF / .LRV / .THM）跟着视频走（spec PR-243 至 PR-261；技术方案第四部分 3.15、第 6 节 CompanionTests）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做；移到废纸篓用的是测试进程的假废纸篓。
// 文件名按两家相机的真实命名造（空壳内容，不入库）

// MARK: - 工具

/// 每个文件的「身份」：内容哈希和修改时间（逐字节不变）
private func identity(_ folder: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    for name in try names(folder) {
        let url = folder.appendingPathComponent(name)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        result[name] = "\(try MetaFixtures.sha(url))|\(mtime)"
    }
    return result
}

private func names(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.sorted()
}

private func content(_ url: URL) -> Data? { try? Data(contentsOf: url) }

private func noPermission() -> Error { CocoaError(.fileWriteNoPermission) }

/// 在第几次调用时失败（op 名 → 第几次，从 0 数）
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

/// 打开文件夹的模型：和 pairModel 一样，只是扫描结果带上附带文件名（FolderScanner.open 同一趟记下的）
@MainActor
private func companionModel(_ dir: URL, settings: AppSettings = pairSettings(), grid: Bool = false,
                            reader: PairTestReader = PairTestReader([:])) throws -> BrowserModel {
    let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(fileTimeout: .seconds(3600)) { _, _ in
        try? await Task.sleep(for: .seconds(3600))
        return CaptureRecord()
    }
    m.captureMemo = CaptureMemo()
    m.pairCheckReader = reader.reader
    let result = try FolderScanner.open(dir)
    m.apply(FolderScanner.Result(folder: dir, items: result.items, initialIndex: result.items.isEmpty ? nil : 0,
                                 sidecars: result.sidecars, companions: result.companions))
    if grid { m.setViewMode(.grid) }
    return m
}

@MainActor
private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem {
    try #require(m.allFiles.first { $0.name == name })
}

private func unlock(_ url: URL) { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }

// MARK: - 认法、计划（planUnits 第 5 步）

@Suite("附带文件：哪些跟着哪段视频走（C18，PR-243 至 PR-247、PR-299）", .serialized)
@MainActor
struct CompanionPlanTests {
    @Test("DJI_0042.MP4：.LRF 跟着走，.SRT 不带（PR16 验收、PR-243）；只在删除、移动时带，复制不带（PR-250）")
    func dji() async throws {
        let dir = try pairTmpFolder("comp-dji", ["DJI_0042.MP4", "DJI_0042.LRF", "DJI_0042.SRT"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try companionModel(dir)
        let video = try item(m, "DJI_0042.MP4")
        // 路径可能是 /private/tmp 开头（列目录给的），按文件名比
        #expect(await m.planUnits(for: [video], action: .trash).units.first?.companions.map(\.lastPathComponent) == ["DJI_0042.LRF"])
        #expect(await m.planUnits(for: [video], action: .move).units.first?.companions.map(\.lastPathComponent) == ["DJI_0042.LRF"])
        #expect(await m.planUnits(for: [video], action: .copy).units.first?.companions == [])
        #expect(await m.planUnits(for: [video], action: .rate).units.first?.companions == [])
        #expect(await m.planUnits(for: [video], action: .tag).units.first?.companions == [])
        // 附带文件不算进文件数（PR-140）
        let plan = await m.planUnits(for: [video], action: .trash)
        #expect(plan.mediaFileCount == 1 && plan.companionCount == 1)
    }

    @Test("GoPro：GH010123.MP4 带走 GL010123.LRV 和 GH010123.THM，GX010124 的不动（PR-245、PR-246）")
    func goPro() async throws {
        let dir = try pairTmpFolder("comp-gopro", ["GH010123.MP4", "GL010123.LRV", "GH010123.THM",
                                                    "GX010124.MP4", "GL010124.LRV", "GX010124.THM"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try companionModel(dir)
        let plan = await m.planUnits(for: [try item(m, "GH010123.MP4")], action: .move)
        #expect(Set(plan.units[0].companions.map(\.lastPathComponent)) == ["GL010123.LRV", "GH010123.THM"])
    }

    @Test("GH 和 GX 同号 → LRV 谁都不带；同名 MP4 + MOV → 共用的都不带（PR-247、PR-299）")
    func ambiguous() async throws {
        let dir = try pairTmpFolder("comp-amb", ["GH010125.MP4", "GX010125.MP4", "GL010125.LRV",
                                                 "C0001.MP4", "C0001.MOV", "C0001.THM"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try companionModel(dir)
        let plan = await m.planUnits(for: m.allFiles, action: .trash)
        #expect(plan.companionCount == 0)
    }

    @Test("实况照片的小视频旁边的 .THM 不跟照片走，只删视频部分也不带（PR-244，b4）")
    func liveVideo() async throws {
        let dir = try pairTmpFolder("comp-live", ["IMG_1.HEIC", "IMG_1.MOV", "IMG_1.THM"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = CaptureRecord(livePhotoID: "L1")
        let m = try companionModel(dir, reader: PairTestReader(["IMG_1.HEIC": live, "IMG_1.MOV": live]))
        let photo = try item(m, "IMG_1.HEIC")
        #expect(await m.planUnits(for: [photo], action: .trash).companionCount == 0)
        #expect(await m.planUnits(for: [photo], action: .trash, scope: .otherOnly).companionCount == 0)
    }

    @Test("关掉「相机的附带文件跟着视频走」：只动视频（PR-47、PR-261）")
    func settingOff() async throws {
        let dir = try pairTmpFolder("comp-off", ["DJI_0042.MP4", "DJI_0042.LRF"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try companionModel(dir, settings: pairSettings(companions: false))
        #expect(await m.planUnits(for: m.allFiles, action: .trash).companionCount == 0)
        // 开关全关：和 0.6 一样
        let m2 = try companionModel(dir, settings: pairSettings(raw: false, live: false, companions: false))
        #expect(await m2.planUnits(for: m2.allFiles, action: .trash).companionCount == 0)
    }

    @Test("附带文件锁定不算视频受保护（PR-254）")
    func lockedCompanionNotProtected() async throws {
        let dir = try pairTmpFolder("comp-lockplan", ["DJI_0042.MP4", "DJI_0042.LRF"])
        let lrf = dir.appendingPathComponent("DJI_0042.LRF")
        defer { unlock(lrf); try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: lrf.path)
        let m = try companionModel(dir)
        try await Task.sleep(for: .milliseconds(300))
        let video = try item(m, "DJI_0042.MP4")
        #expect(!m.isProtected(video))
        let plan = await m.planUnits(for: [video], action: .trash)
        #expect(plan.protected.isEmpty && plan.units.count == 1)
    }
}

// MARK: - 删除、移动、撤销（经过模型）

@Suite("附带文件：删除、移动、撤销（C18，PR-248 至 PR-259）", .serialized)
@MainActor
struct CompanionOpsTests {
    @Test("删除带 .LRF 的视频：一起进废纸篓、.SRT 不动；提示条「已移到废纸篓（含 1 个附带文件）」；⌘Z 一起回来、逐字节不变（PR16 验收、PR-255、PR-259）")
    func trashAndUndo() async throws {
        let dir = try pairTmpFolder("comp-trash", ["DJI_0042.MP4", "DJI_0042.LRF", "DJI_0042.SRT", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try companionModel(dir)
        await m.performDelete(try item(m, "DJI_0042.MP4"))
        #expect(try names(dir) == ["B.jpg", "DJI_0042.SRT"])
        #expect(m.toast?.text == String(localized: "已移到废纸篓") + OpSummary.parenthetical(units: 1, files: 1, companions: 1))
        #expect(m.toast?.action == .undoDelete)
        guard case .trash(let unit)? = m.undoHistory.last else { Issue.record("没有撤销记录"); return }
        #expect(unit.extras.map(\.original.lastPathComponent) == ["DJI_0042.LRF"])
        #expect(content(unit.extras[0].current) == Data("body of DJI_0042.LRF".utf8))
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.toast == nil || m.toast?.tone != .warning)
    }

    @Test("「删除前确认」开着：单张确认框多一行写附带文件（PR-256）")
    func singleConfirmLine() async throws {
        let dir = try pairTmpFolder("comp-confirm", ["DJI_0042.MP4", "DJI_0042.LRF"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let m = try companionModel(dir, settings: settings)
        m.requestDelete()
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDeleteNote == OpSummary.companionNote(count: 1, extensions: ["LRF"], batch: false))
        m.cancelDelete()
        #expect(try names(dir) == ["DJI_0042.LRF", "DJI_0042.MP4"])
    }

    @Test("关掉开关：删除只动视频，提示条和 0.6 一样（PR-47）")
    func trashSettingOff() async throws {
        let dir = try pairTmpFolder("comp-trash-off", ["DJI_0042.MP4", "DJI_0042.LRF"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try companionModel(dir, settings: pairSettings(companions: false))
        await m.performDelete(try item(m, "DJI_0042.MP4"))
        #expect(try names(dir) == ["DJI_0042.LRF"])
        #expect(m.toast?.text == String(localized: "已移到废纸篓"))
    }

    @Test("附带文件锁定：视频照常进废纸篓，附带文件留在原处，提示条写明、带撤销（PR-253、PR-254）")
    func lockedCompanion() async throws {
        let dir = try pairTmpFolder("comp-locked", ["DJI_0042.MP4", "DJI_0042.LRF"])
        let lrf = dir.appendingPathComponent("DJI_0042.LRF")
        defer { unlock(lrf); try? FileManager.default.removeItem(at: dir) }
        let lrfBefore = try identity(dir)["DJI_0042.LRF"]
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: lrf.path)
        let m = try companionModel(dir)
        await m.performDelete(try item(m, "DJI_0042.MP4"))
        #expect(try names(dir) == ["DJI_0042.LRF"])
        #expect(try identity(dir)["DJI_0042.LRF"] == lrfBefore)
        #expect(m.toast?.text == OpSummary.withCompanionIssues(String(localized: "已移到废纸篓"),
                                                                [CompanionIssue(file: lrf, reason: "", problem: .locked)]))
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == OpSummary.endSentence(String(localized: "\(String(localized: "已移到废纸篓"))。\(String(localized: "附带文件 \("DJI_0042.LRF") 已锁定，留在原处"))")))
        #expect(m.toast?.action == .undoDelete)
        await m.undoLast()
        #expect(try names(dir) == ["DJI_0042.LRF", "DJI_0042.MP4"])
    }

    @Test("附带文件移不进废纸篓（没有权限）：视频照常，附带文件逐字节留在原处，提示条写明（PR-253）")
    func companionTrashFails() async throws {
        let dir = try pairTmpFolder("comp-noperm", ["DJI_0042.MP4", "DJI_0042.LRF"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try companionModel(dir)
        await m.performDelete(try item(m, "DJI_0042.MP4"), trash: { url in
            if url.pathExtension == "LRF" { throw noPermission() }
            return try TrashService.trash(url)
        })
        #expect(try names(dir) == ["DJI_0042.LRF"])
        #expect(try identity(dir)["DJI_0042.LRF"] == before["DJI_0042.LRF"])
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == OpSummary.endSentence(String(localized: "\(String(localized: "已移到废纸篓"))。\(String(localized: "附带文件 \("DJI_0042.LRF") 没有权限，留在原处"))")))
        await m.undoLast()
        #expect(try identity(dir) == before)
    }

    @Test("视频没动成：附带文件不动（PR-249）")
    func videoFails() async throws {
        let dir = try pairTmpFolder("comp-videofail", ["DJI_0042.MP4", "DJI_0042.LRF"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try companionModel(dir)
        await m.performDelete(try item(m, "DJI_0042.MP4"), trash: { url in
            if url.pathExtension == "MP4" { throw noPermission() }
            return try TrashService.trash(url)
        })
        #expect(try identity(dir) == before)
        #expect(!m.canUndo)
    }

    @Test("视频受保护（锁定）：按 0.6 拒绝，附带文件不动（PR-249）")
    func videoLocked() async throws {
        let dir = try pairTmpFolder("comp-videolock", ["DJI_0042.MP4", "DJI_0042.LRF"])
        let mp4 = dir.appendingPathComponent("DJI_0042.MP4")
        defer { unlock(mp4); try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: mp4.path)
        let before = try identity(dir)
        let m = try companionModel(dir)
        #expect(await T5.waitFor { !m.protectedURLs.isEmpty })
        await m.performDelete(try item(m, "DJI_0042.MP4"))
        #expect(try identity(dir) == before)
    }

    @Test("GoPro 视频移动：.LRV 和 .THM 跟着走，别的视频的不动；提示条「（含 2 个附带文件）」；⌘Z 一起回来（PR16 验收、PR-255、TF-46）")
    func goProMove() async throws {
        let dir = try pairTmpFolder("comp-move", ["GH010123.MP4", "GL010123.LRV", "GH010123.THM",
                                                  "GX010124.MP4", "GL010124.LRV", "GX010124.THM"])
        let dest = try pairTmpFolder("comp-move-dest", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let before = try identity(dir)
        let m = try companionModel(dir)
        await m.performTransfer(.move, [try item(m, "GH010123.MP4")], to: dest)
        #expect(try names(dest) == ["GH010123.MP4", "GH010123.THM", "GL010123.LRV"])
        #expect(try names(dir) == ["GL010124.LRV", "GX010124.MP4", "GX010124.THM"])
        for name in try names(dest) { #expect(content(dest.appendingPathComponent(name)) == Data("body of \(name)".utf8)) }
        #expect(m.toast?.text == OpSummary.moved(units: 1, files: 1, companions: 2, folder: dest.lastPathComponent))
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(try names(dest).isEmpty)
    }

    @Test("复制不带附带文件，提示条不提（PR-250、TF-48）")
    func copyLeaves() async throws {
        let dir = try pairTmpFolder("comp-copy", ["DJI_0042.MP4", "DJI_0042.LRF"])
        let dest = try pairTmpFolder("comp-copy-dest", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let m = try companionModel(dir)
        await m.performTransfer(.copy, [try item(m, "DJI_0042.MP4")], to: dest)
        #expect(try names(dest) == ["DJI_0042.MP4"])
        #expect(try names(dir) == ["DJI_0042.LRF", "DJI_0042.MP4"])
        #expect(m.toast?.text == OpSummary.copied(units: 1, files: 1, folder: dest.lastPathComponent, renamed: 0))
    }

    @Test("移动时重名：附带文件和视频加同一个序号；目标里已有同名的附带文件也加序号，绝不覆盖（PR-252）")
    func sameNumber() async throws {
        for (label, existing) in [("video", ["DJI_0042.MP4"]), ("companion", ["DJI_0042.LRF"])] {
            let dir = try pairTmpFolder("comp-num-\(label)", ["DJI_0042.MP4", "DJI_0042.LRF"])
            let dest = try pairTmpFolder("comp-num-dest-\(label)", existing)
            defer {
                try? FileManager.default.removeItem(at: dir)
                try? FileManager.default.removeItem(at: dest)
            }
            let theirs = try identity(dest)
            let m = try companionModel(dir)
            await m.performTransfer(.move, [try item(m, "DJI_0042.MP4")], to: dest)
            #expect(try names(dest) == (existing + ["DJI_0042 2.LRF", "DJI_0042 2.MP4"]).sorted(), "\(label)")
            for (name, id) in theirs { #expect(try identity(dest)[name] == id, "\(label)") }
            #expect(try names(dir).isEmpty)
            await m.undoLast()
            #expect(try names(dir) == ["DJI_0042.LRF", "DJI_0042.MP4"])
            #expect(try identity(dest) == theirs)
        }
    }

    @Test("批量删除：确认框说明块多一行附带文件（列出扩展名），标题不算附带文件；提示条「（N 个文件，另含 M 个附带文件）」（PR-257、PR-258）")
    func batch() async throws {
        let dir = try pairTmpFolder("comp-batch", ["A.ARW", "A.JPG", "DJI_0042.MP4", "DJI_0042.LRF",
                                                   "GH010123.MP4", "GL010123.LRV", "GH010123.THM", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try companionModel(dir, grid: true, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]))
        m.selectAllInGrid()
        m.requestBatchDelete()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        let request = try #require(m.pendingBatchDelete)
        #expect(request.count == 4 && request.plan.mediaFileCount == 5 && request.plan.companionCount == 3)
        #expect(request.notes.last?.symbol == "video")
        #expect(request.notes.last?.text == OpSummary.companionNote(count: 3, extensions: ["LRF", "LRV", "THM"], batch: true))
        m.confirmBatchDelete()
        #expect(await T5.waitFor { !m.batchRunning && !m.trashBusy && m.toast != nil })
        #expect(try names(dir).isEmpty)
        #expect(m.toast?.text == String(localized: "已将 \(4) 项移到废纸篓") + OpSummary.parenthetical(units: 4, files: 5, companions: 3))
        await m.undoLast()
        #expect(try identity(dir) == before)
    }

    @Test("撤销时附带文件放不回去（原位置已有同名文件）：视频照常放回，「无法撤销：原因」，附带文件留在废纸篓（PR-259）")
    func undoBlocked() async throws {
        let dir = try pairTmpFolder("comp-undo", ["DJI_0042.MP4", "DJI_0042.LRF"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try companionModel(dir)
        await m.performDelete(try item(m, "DJI_0042.MP4"))
        guard case .trash(let unit)? = m.undoHistory.last else { Issue.record("没有撤销记录"); return }
        try Data("someone else".utf8).write(to: dir.appendingPathComponent("DJI_0042.LRF"))
        await m.undoLast()
        #expect(try names(dir) == ["DJI_0042.LRF", "DJI_0042.MP4"])
        #expect(content(dir.appendingPathComponent("DJI_0042.LRF")) == Data("someone else".utf8))
        #expect(content(unit.extras[0].current) == Data("body of DJI_0042.LRF".utf8))
        #expect(m.toast?.text == String(localized: "无法撤销：\(String(localized: "原位置已经有同名文件"))"))
    }

    @Test("撤销移动时附带文件移不回去：视频照常移回，说明原因，附带文件留在目标文件夹（PR-259）")
    func undoMoveBlocked() async throws {
        let dir = try pairTmpFolder("comp-undo-move", ["DJI_0042.MP4", "DJI_0042.LRF"])
        let dest = try pairTmpFolder("comp-undo-move-dest", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let m = try companionModel(dir)
        await m.performTransfer(.move, [try item(m, "DJI_0042.MP4")], to: dest)
        try Data("someone else".utf8).write(to: dir.appendingPathComponent("DJI_0042.LRF"))
        await m.undoLast()
        #expect(try names(dir) == ["DJI_0042.LRF", "DJI_0042.MP4"])
        #expect(try names(dest) == ["DJI_0042.LRF"])
        #expect(content(dest.appendingPathComponent("DJI_0042.LRF")) == Data("body of DJI_0042.LRF".utf8))
        #expect(m.toast?.text == String(localized: "无法撤销：\(String(localized: "原位置已经有同名文件"))"))
    }
}

// MARK: - 磁盘那一层：逐步注入

@Suite("附带文件：每一步都可能失败，文件一个不少，报告和磁盘一致（C18）")
struct CompanionFaultTests {
    /// 一段视频带两个附带文件和一个 .xmp
    private func video() throws -> (folder: URL, unit: OpUnit, bodies: [String: Data]) {
        let dir = try pairTmpFolder("comp-sweep", [])
        var bodies: [String: Data] = [:]
        for (name, body) in [("GH010123.MP4", "video body"), ("GH010123.MP4.xmp", "<xmp/>"),
                             ("GL010123.LRV", "low res"), ("GH010123.THM", "thumb")] {
            bodies[name] = Data(body.utf8)
            try bodies[name]!.write(to: dir.appendingPathComponent(name))
        }
        let items = try FolderScanner.scan(folder: dir)
        let mp4 = try #require(items.first { $0.name == "GH010123.MP4" })
        let unit = OpUnit.forTesting([OpFile(item: mp4, sidecars: [dir.appendingPathComponent("GH010123.MP4.xmp")])],
                                     companions: [dir.appendingPathComponent("GL010123.LRV"), dir.appendingPathComponent("GH010123.THM")])
        return (dir, unit, bodies)
    }

    /// 每个文件至少有一份、内容不变
    private func everyFileSomewhere(_ bodies: [String: Data], places: [URL], label: String) throws {
        var found: [Data] = []
        for place in places {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? [] {
                if let data = content(place.appendingPathComponent(name)) { found.append(data) }
            }
        }
        for (name, body) in bodies { #expect(found.contains(body), "\(label) \(name) 丢了") }
    }

    @Test("移动（同盘、跨盘）：rename / copy / remove 在第 i 次失败的每种情况：视频要么整个到、要么整个不动；附带文件的问题逐个报出、在哪和磁盘一致")
    func moveSweep() throws {
        var runs = 0
        for same in [true, false] {
            for op in ["rename", "copy", "remove"] {
                for i in 0..<8 {
                    let (folder, unit, bodies) = try video()
                    let dest = try pairTmpFolder("comp-sweep-dest", [])
                    defer {
                        try? FileManager.default.removeItem(at: folder)
                        try? FileManager.default.removeItem(at: dest)
                    }
                    let label = "same=\(same) \(op)#\(i)"
                    let result = BatchTransfer.run([unit], to: dest, mode: .move, stop: .init(),
                                                   disk: Faults([op: [i]]).disk(sameVolume: same))
                    try everyFileSomewhere(bodies, places: [folder, dest], label: label)
                    #expect(result.placed.count + result.failed.count + result.stranded.count == 1, "\(label)")
                    if let placed = result.placed.first {
                        // 视频和 .xmp 在目标里
                        #expect(content(placed.files[0].destination) == bodies["GH010123.MP4"], "\(label)")
                        // 每个附带文件：要么在 extras 里（目标里有、原处没有），要么在问题里（原处还在）
                        let moved = Set(placed.extras.map(\.original))
                        let issues = Set(result.companionIssues.map(\.file))
                        #expect(moved.union(issues) == Set(unit.companions) && moved.isDisjoint(with: issues), "\(label)")
                        for extra in placed.extras {
                            #expect(content(extra.current) == bodies[extra.original.lastPathComponent], "\(label)")
                            #expect(!FileManager.default.fileExists(atPath: extra.original.path), "\(label)")
                        }
                        for issue in result.companionIssues {
                            #expect(content(issue.file) == bodies[issue.file.lastPathComponent], "\(label) 留在原处")
                        }
                        // 目标里没有多出来的东西（临时文件、半个副本）
                        let expected = Set(placed.files.flatMap { [$0.destination.lastPathComponent] + [$0.sidecar?.destination.lastPathComponent].compactMap { $0 } }
                                           + placed.extras.map(\.current.lastPathComponent))
                        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dest.path)) == expected, "\(label)")
                    } else {
                        // 视频没动成：附带文件一个都没动（PR-249）
                        for companion in unit.companions {
                            #expect(content(companion) == bodies[companion.lastPathComponent], "\(label)")
                        }
                        #expect(result.companionIssues.isEmpty, "\(label)")
                    }
                    runs += 1
                }
            }
        }
        #expect(runs == 48)
    }

    @Test("移到废纸篓：第 i 次 trash 失败、放回时第 j 次失败的每种组合；附带文件只在视频成功之后动")
    func trashSweep() throws {
        let trashDir = try pairTmpFolder("comp-sweep-trash", [])
        defer { try? FileManager.default.removeItem(at: trashDir) }
        for i in 0..<5 {
            let (folder, unit, bodies) = try video()
            defer { try? FileManager.default.removeItem(at: folder) }
            let faults = Faults(["t": [i]])
            let result = BatchTrash.run([unit], stop: .init(), trash: { url in
                try faults.hit("t")
                return try TrashService.moveToFakeTrash(url, directory: trashDir)
            })
            let label = "i=\(i)"
            try everyFileSomewhere(bodies, places: [folder, trashDir], label: label)
            if let moved = result.moved.first {
                let gone = Set(moved.extras.map(\.original)), issues = Set(result.companionIssues.map(\.file))
                #expect(gone.union(issues) == Set(unit.companions) && gone.isDisjoint(with: issues), "\(label)")
                for issue in result.companionIssues { #expect(content(issue.file) == bodies[issue.file.lastPathComponent], "\(label)") }
                // 放回：视频和进了废纸篓的附带文件全部回到原处，逐字节不变
                let back = BatchTrash.restore([moved])
                #expect(back.failed.isEmpty && back.problems.isEmpty, "\(label)")
                for (name, body) in bodies { #expect(content(folder.appendingPathComponent(name)) == body, "\(label) \(name) 放回") }
            } else {
                // 视频没进废纸篓：附带文件一个没动
                for (name, body) in bodies { #expect(content(folder.appendingPathComponent(name)) == body, "\(label) \(name)") }
                #expect(result.companionIssues.isEmpty, "\(label)")
            }
        }
        // 清掉假废纸篓里残留的
        for name in (try? FileManager.default.contentsOfDirectory(atPath: trashDir.path)) ?? [] {
            try? FileManager.default.removeItem(at: trashDir.appendingPathComponent(name))
        }
    }

    @Test("放回附带文件失败（废纸篓里已经没有）：视频照常放回，问题里写明，其余附带文件照常回来")
    func restoreExtraMissing() throws {
        let (folder, unit, bodies) = try video()
        defer { try? FileManager.default.removeItem(at: folder) }
        let moved = try #require(BatchTrash.run([unit], stop: .init()).moved.first)
        #expect(moved.extras.count == 2)
        let lost = moved.extras[0]
        let saved = try Data(contentsOf: lost.current)
        try FileManager.default.removeItem(at: lost.current)       // 别的程序把它从废纸篓里清掉了
        let back = BatchTrash.restore([moved])
        #expect(back.restored.count == 1 && back.failed.isEmpty)
        let problem = try #require(back.problems.first)
        #expect(problem.beyond06 && problem.rows.map(\.name) == [lost.original.lastPathComponent])
        #expect(problem.rows[0].reason == String(localized: "废纸篓里已经没有这个文件"))
        #expect(content(folder.appendingPathComponent("GH010123.MP4")) == bodies["GH010123.MP4"])
        #expect(content(moved.extras[1].original) == bodies[moved.extras[1].original.lastPathComponent])
        #expect(saved == bodies[lost.original.lastPathComponent])
    }

    @Test("撤销移动时第 j 步失败：视频移回，附带文件要么回到原处、要么留在目标里并报出来")
    func moveBackSweep() throws {
        for same in [true, false] {
            for op in ["rename", "copy", "remove"] {
                for j in 0..<6 {
                    let (folder, unit, bodies) = try video()
                    let dest = try pairTmpFolder("comp-back-dest", [])
                    defer {
                        try? FileManager.default.removeItem(at: folder)
                        try? FileManager.default.removeItem(at: dest)
                    }
                    let label = "same=\(same) \(op)#\(j)"
                    let placed = try #require(BatchTransfer.run([unit], to: dest, mode: .move, stop: .init(),
                                                                disk: Faults([:]).disk(sameVolume: same)).placed.first)
                    #expect(placed.extras.count == 2)
                    let back = BatchTransfer.moveBack([placed], disk: Faults([op: [j]]).disk(sameVolume: same))
                    try everyFileSomewhere(bodies, places: [folder, dest], label: label)
                    let rows = back.problems.flatMap(\.rows)
                    for extra in placed.extras {
                        let name = extra.original.lastPathComponent
                        if let row = rows.first(where: { $0.name == name }) {
                            #expect(content(row.now) == bodies[name], "\(label) \(name) 报的位置")
                        } else {
                            #expect(content(extra.original) == bodies[name], "\(label) \(name) 回到原处")
                            #expect(!FileManager.default.fileExists(atPath: extra.current.path), "\(label) \(name)")
                        }
                    }
                }
            }
        }
    }
}

@Suite("附带文件的文字（C18）")
struct CompanionTextTests {
    @Test("确认框的一行：单张、批量，扩展名去重按字母排（PR-256、PR-257）")
    func notes() {
        #expect(OpSummary.companionNote(count: 0, extensions: [], batch: true) == nil)
        #expect(OpSummary.companionNote(count: 3, extensions: ["THM", "LRV", "LRV"], batch: true)
                == String(localized: "另有 \(3) 个相机附带文件（\(".LRV" + String(localized: "、") + ".THM")）会跟着视频一起移走。"))
    }

    @Test("附带文件没跟上：一个时写名字和原因，不止一个时写个数（PR-253）")
    func issues() {
        let a = URL(fileURLWithPath: "/tmp/x/DJI_0042.LRF"), b = URL(fileURLWithPath: "/tmp/x/DJI_0043.LRF")
        #expect(OpSummary.withCompanionIssues("X", []) == "X")
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.withCompanionIssues("X", [CompanionIssue(file: a, reason: "", problem: .noPermission)])
                == OpSummary.endSentence(String(localized: "\("X")。\(String(localized: "附带文件 \("DJI_0042.LRF") 没有权限，留在原处"))")))
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.withCompanionIssues("X", [CompanionIssue(file: a, reason: "", problem: .locked),
                                                   CompanionIssue(file: b, reason: "", problem: .noPermission)])
                == OpSummary.endSentence(String(localized: "\("X")。\(String(localized: "有 \(2) 个附带文件没能移走，留在原处"))")))
    }
}
