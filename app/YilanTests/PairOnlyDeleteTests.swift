import Foundation
import Testing
@testable import Yilan

// v0.7 C16：只删一半（PR11）、批量只删 RAW（PR15）（spec PR-179 至 PR-204、PR-307；技术方案第四部分 3.11、5.2）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做；移到废纸篓用的是测试进程的假废纸篓。
// 合成开关由测试自己打开；后台读拍摄信息卡住，一对只由当场验来判（见 PairCheckTests 的 pairModel）

// MARK: - 工具

/// 每个文件的「身份」：文件编号、内容哈希、修改时间（逐字节不变、没被换掉）
private func identity(_ folder: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    for name in try names(folder) {
        let url = folder.appendingPathComponent(name)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let ino = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        result[name] = "\(ino)|\(try MetaFixtures.sha(url))|\(mtime)"
    }
    return result
}

private func names(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.sorted()
}

private func noPermission() -> Error { CocoaError(.fileWriteNoPermission) }

private let cam = pcCam

/// 「删除前确认」关着（默认是开的）：「只删除 …」直接删
@MainActor
private func direct() -> AppSettings {
    let s = pairSettings()
    s.confirmBeforeDelete = false
    return s
}
private let live = CaptureRecord(livePhotoID: "L1")

@MainActor
private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem {
    try #require(m.items.first { $0.name == name })
}

/// 最近一次删除进了废纸篓的文件（撤销记录里记的）：名字 → 废纸篓里的位置
@MainActor
private func lastTrashed(_ m: BrowserModel) -> [String: URL] {
    var result: [String: URL] = [:]
    func add(_ units: [TrashedUnit]) {
        for entry in units.flatMap(\.files) {
            result[entry.item.name] = entry.trashedURL
            if let side = entry.sidecar { result[side.original.lastPathComponent] = side.trashed }
        }
    }
    switch m.undoHistory.last {
    case .trash(let unit)?: add([unit])
    case .trashBatch(let units)?: add(units)
    default: break
    }
    return result
}

// MARK: - 单项：只删一半（PR11）

@Suite("只删一半：只删除 RAW / JPEG / 视频部分（C16，PR11）", .serialized)
@MainActor
struct PairOnlyDeleteTests {
    @Test("只删 RAW：废纸篓只多 RAW 和它的 .xmp，JPEG 逐字节不变；当前仍停在这一张，计数不变；⌘Z 回来重新合成一项（PR-181、PR-182、PR-185、PR-186）")
    func onlyRaw() async throws {
        let dir = try pairTmpFolder("only-raw", ["A.ARW", "A.JPG", "A.xmp", "A.JPG.xmp", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]), settings: direct())
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
        m.trashOnly(.raw)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try names(dir) == ["A.JPG", "A.JPG.xmp", "B.jpg"])
        for name in ["A.JPG", "A.JPG.xmp", "B.jpg"] { #expect(try identity(dir)[name] == before[name], "\(name)") }
        // 废纸篓里是 RAW 和它自己的小文件，内容不变
        let trashed = lastTrashed(m)
        #expect(Set(trashed.keys) == ["A.ARW", "A.xmp"])
        #expect(try MetaFixtures.sha(try #require(trashed["A.ARW"])) == before["A.ARW"]?.split(separator: "|")[1].description)
        #expect(m.current?.name == "A.JPG" && m.items.map(\.name) == ["A.JPG", "B.jpg"])
        #expect(m.grouping.group(for: m.current!) == nil)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已把 RAW 移到废纸篓，留下 \("A.JPG")。"))
        #expect(m.toast?.action == .undoDelete)
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
        #expect(m.current?.name == "A.JPG")
        #expect(m.grouping.group(for: m.current!)?.kind == .rawPlusJPEG)
    }

    @Test("只删 JPEG：「删除前确认」开着时先确认，标题是 JPEG 的名字；之后当前换成 RAW；⌘Z 回来重新合成（PR-180、PR-183、PR-186）")
    func onlyJpegConfirmed() async throws {
        let dir = try pairTmpFolder("only-jpg", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]), settings: settings)
        m.trashOnly(.shownImage)
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDelete?.name == "A.JPG")
        #expect(m.pendingDeleteNote == nil)
        #expect(try names(dir) == ["A.ARW", "A.JPG", "B.jpg"])
        m.confirmDelete()
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try names(dir) == ["A.ARW", "B.jpg"])
        #expect(try identity(dir)["A.ARW"] == before["A.ARW"])
        #expect(m.current?.name == "A.ARW" && m.items.map(\.name) == ["A.ARW", "B.jpg"])
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已把 JPEG 移到废纸篓，留下 \("A.ARW")。"))
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.current?.name == "A.JPG" && m.items.map(\.name) == ["A.JPG", "B.jpg"])
    }

    @Test("只删 RAW 时确认框标题是 RAW 的名字；取消什么都不动（PR-180）")
    func onlyRawConfirmCancel() async throws {
        let dir = try pairTmpFolder("only-raw-cancel", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]), settings: settings)
        m.trashOnly(.raw)
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDelete?.name == "A.ARW")
        m.cancelDelete()
        try await Task.sleep(for: .milliseconds(100))
        #expect(try identity(dir) == before && !m.canUndo)
    }

    @Test("只删 HEIF：提示条写 HEIF（PR-183）")
    func onlyHeif() async throws {
        let dir = try pairTmpFolder("only-heif", ["C.ARW", "C.HEIC"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["C.HEIC": cam, "C.ARW": cam]), settings: direct())
        m.trashOnly(.shownImage)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try names(dir) == ["C.ARW"])
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已把 HEIF 移到废纸篓，留下 \("C.ARW")。"))
    }

    @Test("只删视频部分：小视频和它旁边的 IMG_1.MOV.xmp 一起进废纸篓，照片不变，提示条不提小文件；⌘Z 一起回来（PR-184、PR-307）")
    func onlyVideo() async throws {
        let dir = try pairTmpFolder("only-video", ["B.HEIC", "B.MOV", "B.MOV.xmp", "C.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["B.HEIC": live, "B.MOV": live]), settings: direct())
        #expect(m.items.map(\.name) == ["B.HEIC", "C.jpg"])
        m.trashOnly(.video)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try names(dir) == ["B.HEIC", "C.jpg"])
        #expect(try identity(dir)["B.HEIC"] == before["B.HEIC"])
        #expect(Set(lastTrashed(m).keys) == ["B.MOV", "B.MOV.xmp"])
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "已把视频部分移到废纸篓，留下照片 \("B.HEIC")。"))
        #expect(m.current?.name == "B.HEIC" && m.grouping.group(for: m.current!) == nil)
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.grouping.group(for: m.current!)?.kind == .livePhoto)
    }

    @Test("部件和种类对不上、单独的项：什么都不做（RAW + JPEG 上没有「只删除视频部分」，PR-178）")
    func wrongPart() async throws {
        let dir = try pairTmpFolder("only-wrong", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]))
        m.trashOnly(.video)
        m.select(m.items.firstIndex { $0.name == "B.jpg" })
        m.trashOnly(.raw)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try identity(dir) == before && !m.canUndo && m.toast == nil)
    }

    @Test("还没验明的项：先当场验；验不过拆成两项、什么都不删，警告条（PR-189），两个文件逐字节不变")
    func splitNothingDeleted() async throws {
        for part in [PairPart.raw, .shownImage] {
            let dir = try pairTmpFolder("only-split", ["A.ARW", "A.JPG"])
            defer { try? FileManager.default.removeItem(at: dir) }
            let before = try identity(dir)
            let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": pcOther]))
            m.trashOnly(part)
            #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
            #expect(try identity(dir) == before)
            #expect(m.toast?.text == OpSummary.splitNothingDeleted && m.toast?.tone == .warning)
            #expect(m.items.map(\.name) == ["A.ARW", "A.JPG"])
            #expect(!m.canUndo)
        }
    }

    @Test("受保护（内存里已知）：什么都不删，警告条写明哪个文件锁定（PR-188、PR-216）")
    func protectedInMemory() async throws {
        let dir = try pairTmpFolder("only-prot", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]))
        try await Task.sleep(for: .milliseconds(300))      // 让打开时的锁定检查先做完，免得把下面设的盖掉
        m.protectedURLs = [try #require(m.allFiles.first { $0.name == "A.JPG" }).url]
        m.trashOnly(.raw)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try identity(dir) == before)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "这一项受保护（\("A.JPG") 已锁定），先在访达的“显示简介”里取消“已锁定”。"))
    }

    @Test("防线 D3：列表读完之后 JPEG 才被锁定（一览不知道）：只删 RAW 动手前重新看一眼，RAW 不动（PR-197）")
    func partnerLockedAfterListing() async throws {
        let dir = try pairTmpFolder("only-lock", ["A.ARW", "A.JPG"])
        let jpg = dir.appendingPathComponent("A.JPG")
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: jpg.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]), settings: direct())
        try await Task.sleep(for: .milliseconds(300))      // 让打开时的锁定检查先做完
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: jpg.path)
        #expect(m.protectedURLs.isEmpty)
        let before = try identity(dir)
        m.trashOnly(.raw)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try identity(dir) == before)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "这一项受保护（\("A.JPG") 已锁定），先在访达的“显示简介”里取消“已锁定”。"))
        #expect(!m.canUndo)
    }

    @Test("移不动（没有权限）：两个文件都不动，0.6 的「无法移到废纸篓：原因」，不进撤销记录（PR-187）")
    func trashFails() async throws {
        let dir = try pairTmpFolder("only-fail", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]))
        let a = try item(m, "A.JPG")
        let plan = await m.planUnits(for: [a], action: .trash, scope: .otherOnly)
        #expect(plan.units.map { $0.files.map(\.item.name) } == [["A.ARW"]])
        await m.performDelete(plan.units[0].files[0].item, plan: plan, trash: { _ in throw noPermission() })
        #expect(try identity(dir) == before)
        #expect(m.toast?.text == String(localized: "无法移到废纸篓：\(String(localized: "没有权限"))"))
        #expect(!m.canUndo && m.items.map(\.name) == ["A.JPG"])
    }

    @Test("确认框开着时 RAW 被别的程序换成另一张：重新计划仍是只删一半（不会变成整项删除），验不过什么都不删")
    func staleKeepsScope() async throws {
        let dir = try pairTmpFolder("only-stale", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let reader = PairTestReader(["A.JPG": cam, "A.ARW": cam])
        let m = try pairModel(dir, reader: reader, settings: settings)
        let jpgBefore = try identity(dir)["A.JPG"]
        m.trashOnly(.raw)
        #expect(await T5.waitFor { m.pendingDelete != nil })
        let raw = dir.appendingPathComponent("A.ARW")
        try Data("another camera, another size".utf8).write(to: raw)
        reader.set("A.ARW", pcOther)
        m.confirmDelete()
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try names(dir) == ["A.ARW", "A.JPG"])
        #expect(try identity(dir)["A.JPG"] == jpgBefore)
        #expect(try Data(contentsOf: raw) == Data("another camera, another size".utf8))
        #expect(m.toast?.text == OpSummary.splitNothingDeleted)
    }

    @Test("图标视图单选只删 JPEG：选中跟到留下的 RAW 上")
    func gridSelectionFollows() async throws {
        let dir = try pairTmpFolder("only-grid", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]), settings: direct(), grid: true)
        m.gridClick(try item(m, "A.JPG").url, command: false, shift: false)
        m.trashOnly(.shownImage)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(m.items.map(\.name) == ["A.ARW", "B.jpg"])
        #expect(m.selectedItems.map(\.name) == ["A.ARW"])
    }
}

// MARK: - 批量只删 RAW（PR15）

@Suite("批量只删除 RAW（C16，PR15）", .serialized)
@MainActor
struct PairRawOnlyBatchTests {
    /// 6 对 RAW + JPEG、4 张单独的 JPEG（PR15 的验收）；P0.ARW 带小文件
    private func tenItems(_ label: String) throws -> URL {
        var files: [String] = []
        for i in 0..<6 { files += ["P\(i).ARW", "P\(i).JPG"] }
        for i in 0..<4 { files.append("S\(i).jpg") }
        files.append("P0.xmp")
        return try pairTmpFolder(label, files)
    }

    private var cams: [String: CaptureRecord] {
        var r: [String: CaptureRecord] = [:]
        for i in 0..<6 { r["P\(i).ARW"] = cam; r["P\(i).JPG"] = cam }
        return r
    }

    @Test("10 项里 6 对：确认框始终弹，标题、正文、说明块的数字来自计划；确认后废纸篓多 6 个 RAW，10 张 JPEG 不变、仍然选中；⌘Z 一次全回来（PR-191 至 PR-195、PR-201、PR-202、PR-204）")
    func sixPairs() async throws {
        let dir = try tenItems("raw-batch")
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(cams), grid: true)
        m.selectAllInGrid()
        let selected = m.grid.selection
        #expect(m.items.count == 10)
        m.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        let request = try #require(m.pendingBatchDelete)
        #expect(request.rawOnly && request.count == 6)
        #expect(request.title == String(localized: "将 \(6) 个 RAW 文件移到废纸篓？"))
        #expect(request.message == String(localized: "对应的 \(6) 个 JPEG 留下。") + "\n" + String(localized: "可以在废纸篓里恢复，删除后按 ⌘Z 可以一次全部撤销。"))
        #expect(request.notes.map(\.text) == [String(localized: "选中的另外 \(4) 项不是 RAW + JPEG，不会动。")])
        #expect(request.confirmTitle == String(localized: "只删除 RAW") && request.width == 320)
        #expect(try identity(dir) == before)
        m.confirmBatchDelete()
        #expect(await T5.waitFor { !m.batchRunning && !m.trashBusy && m.toast != nil })
        let after = try identity(dir)
        #expect(Set(after.keys) == Set(before.keys).subtracting((0..<6).map { "P\($0).ARW" } + ["P0.xmp"]))
        for (name, id) in after { #expect(before[name] == id, "\(name)") }
        #expect(Set(lastTrashed(m).keys) == Set((0..<6).map { "P\($0).ARW" } + ["P0.xmp"]))
        #expect(m.items.count == 10 && m.grid.selection == selected)
        #expect(m.toast?.text == OpSummary.rawOnlyDone(raws: 6, kept: 6, heif: false, skipped: 0))
        await m.undoLast()
        #expect(try identity(dir) == before)
        #expect(m.items.count == 10)
        #expect(m.items.filter { m.grouping.group(for: $0)?.kind == .rawPlusJPEG }.count == 6)
        #expect(m.grid.selection.count == 6)
    }

    @Test("一项的 JPEG 锁定：它的 RAW 还在，确认框和提示条写跳过 1 项（PR-196、PR-197、PR-202）")
    func oneProtected() async throws {
        let dir = try tenItems("raw-batch-lock")
        let jpg = dir.appendingPathComponent("P2.JPG")
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: jpg.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: jpg.path)
        let m = try pairModel(dir, reader: PairTestReader(cams), grid: true)
        #expect(await T5.waitFor { !m.protectedURLs.isEmpty })
        m.selectAllInGrid()
        #expect(m.trashOnlyMenuItems(.gridItem).first?.title == String(localized: "只删除 RAW（\(6) 个）"))
        m.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        let request = try #require(m.pendingBatchDelete)
        #expect(request.count == 5)
        #expect(request.notes.map(\.text) == [String(localized: "跳过 1 项：它受保护（有文件已锁定）。"),
                                              String(localized: "选中的另外 \(4) 项不是 RAW + JPEG，不会动。")])
        m.confirmBatchDelete()
        #expect(await T5.waitFor { !m.batchRunning && !m.trashBusy && m.toast != nil })
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("P2.ARW").path))
        #expect(m.toast?.text == OpSummary.rawOnlyDone(raws: 5, kept: 5, heif: false, skipped: 1))
    }

    @Test("验不过的跳过并拆开；全都受保护、一个可删的都没有：不弹框，各自的警告条（PR-196、PR-199、PR-200）")
    func nothingToDelete() async throws {
        // 一对验不过、一对可删：说明块写跳过 1 项
        let dir = try pairTmpFolder("raw-batch-split", ["A.ARW", "A.JPG", "B.ARW", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": pcOther, "B.JPG": cam, "B.ARW": cam]), grid: true)
        m.selectAllInGrid()
        m.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        #expect(m.pendingBatchDelete?.notes.map(\.text) == [String(localized: "跳过 \(1) 项：两个文件不是同一张照片。")])
        #expect(m.pendingBatchDelete?.count == 1)
        m.cancelBatchDelete()
        // 取消：不删任何文件；拆开的保持拆开（PR-198）
        #expect(try names(dir) == ["A.ARW", "A.JPG", "B.ARW", "B.JPG"])
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.JPG"])

        // 全都验不过：PR-200
        let dir2 = try pairTmpFolder("raw-batch-none", ["A.ARW", "A.JPG", "B.ARW", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: dir2) }
        let before2 = try identity(dir2)
        let m2 = try pairModel(dir2, reader: PairTestReader(["A.JPG": cam, "A.ARW": pcOther, "B.JPG": cam, "B.ARW": pcOther]), grid: true)
        m2.selectAllInGrid()
        m2.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m2.toast != nil && !m2.trashBusy })
        #expect(m2.pendingBatchDelete == nil && m2.toast?.text == OpSummary.rawOnlyNone)
        #expect(try identity(dir2) == before2)

        // 全都受保护：PR-199
        let dir3 = try pairTmpFolder("raw-batch-prot", ["A.ARW", "A.JPG", "B.ARW", "B.JPG", "C.jpg"])
        defer { try? FileManager.default.removeItem(at: dir3) }
        let m3 = try pairModel(dir3, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam, "B.JPG": cam, "B.ARW": cam]), grid: true)
        m3.selectAllInGrid()
        try await Task.sleep(for: .milliseconds(300))
        m3.protectedURLs = Set(m3.allFiles.filter { $0.name.hasSuffix(".ARW") }.map(\.url))
        m3.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m3.toast != nil && !m3.trashBusy })
        #expect(m3.pendingBatchDelete == nil && m3.toast?.text == OpSummary.rawOnlyAllProtected)
    }

    @Test("选中里没有 RAW + JPEG、只有一项、实况照片：不做任何事（PR-192）")
    func notApplicable() async throws {
        let dir = try pairTmpFolder("raw-batch-na", ["B.HEIC", "B.MOV", "C.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["B.HEIC": live, "B.MOV": live]), grid: true)
        m.selectAllInGrid()
        m.trashOnlyRAWBatch()
        try await Task.sleep(for: .milliseconds(150))
        #expect(m.pendingBatchDelete == nil && m.toast == nil)
        #expect(try identity(dir) == before)
    }

    @Test("某个 RAW 移不动：那一项保持合成、JPEG 不动，其他项照常；0.6 的「有 N 个项目无法移到废纸篓」（PR-203）")
    func oneFails() async throws {
        let dir = try pairTmpFolder("raw-batch-fail", ["A.ARW", "A.JPG", "B.ARW", "B.JPG", "C.ARW", "C.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam, "B.JPG": cam, "B.ARW": cam, "C.JPG": cam, "C.ARW": cam]), grid: true)
        m.selectAllInGrid()
        m.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        let plan = try #require(m.pendingBatchDelete?.plan)
        m.cancelBatchDelete()
        await m.performBatchDelete(plan: plan, trash: { url in
            if url.lastPathComponent == "B.ARW" { throw noPermission() }
            return try TrashService.trash(url)
        })
        #expect(try names(dir) == ["A.JPG", "B.ARW", "B.JPG", "C.JPG"])
        for name in ["A.JPG", "B.ARW", "B.JPG", "C.JPG"] { #expect(try identity(dir)[name] == before[name]) }
        // v0.7 CW-43 文案统一，负责人 2026-12-08 同意
        #expect(m.batchReport?.title == String(localized: "有 \(1) 项无法移到废纸篓"))
        #expect(m.grouping.group(for: try item(m, "B.JPG"))?.kind == .rawPlusJPEG)
        m.dismissBatchReport(performAction: false)
        await m.undoLast()
        #expect(try identity(dir) == before)
    }

    @Test("开关全关：没有「只删除 …」，调用也不动任何文件")
    func pairingOff() async throws {
        let dir = try pairTmpFolder("raw-batch-off", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try identity(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam]),
                              settings: pairSettings(raw: false, live: false, companions: false), grid: true)
        m.selectAllInGrid()
        #expect(m.trashOnlyMenuItems(.gridItem).isEmpty)
        m.trashOnlyRAWBatch()
        m.setViewMode(.gallery)
        m.trashOnly(.raw)
        try await Task.sleep(for: .milliseconds(150))
        #expect(try identity(dir) == before && !m.canUndo)
    }
}

// MARK: - C16 审查修正：留下的那个、合成种类

@Suite("只删一半：确认前核对留下的那个文件和合成种类（C16 审查修正）", .serialized)
@MainActor
struct PairOnlyDeleteRecheckTests {
    /// 确认框开着时对留下的那个文件做的事
    enum Change: CaseIterable { case deleted, movedAway, overwritten }

    @Test("确认框开着时留下的那个被删、被移走、被同名不同内容覆盖：要删的那个不动；被删 / 移走写「已经不是原来的两个文件」，被换了内容当场重验、验不过拆开",
          arguments: Change.allCases, [PairPart.raw, .shownImage])
    func keptChanged(_ change: Change, _ part: PairPart) async throws {
        let dir = try pairTmpFolder("only-kept-\(change)-\(part)", ["A.ARW", "A.JPG", "B.jpg"])
        let away = try pairTmpFolder("only-kept-away", [])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: away)
        }
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let reader = PairTestReader(["A.JPG": cam, "A.ARW": cam])
        let m = try pairModel(dir, reader: reader, settings: settings)
        let (doomedName, keptName) = part == .raw ? ("A.ARW", "A.JPG") : ("A.JPG", "A.ARW")
        let doomed = dir.appendingPathComponent(doomedName), kept = dir.appendingPathComponent(keptName)
        let doomedBefore = try identity(dir)[doomedName]
        m.trashOnly(part)
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDelete?.name == doomedName)
        switch change {
        case .deleted: try FileManager.default.removeItem(at: kept)
        case .movedAway: try FileManager.default.moveItem(at: kept, to: away.appendingPathComponent(keptName))
        case .overwritten:
            try Data("another camera, another size".utf8).write(to: kept)
            reader.set(keptName, pcOther)
        }
        m.confirmDelete()
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(FileManager.default.fileExists(atPath: doomed.path))
        #expect(try identity(dir)[doomedName] == doomedBefore)
        #expect(m.toast?.text == (change == .overwritten ? OpSummary.splitNothingDeleted : OpSummary.pairChangedNothingDeleted))
        #expect(m.toast?.tone == .warning)
        #expect(!m.canUndo)
    }

    @Test("批量只删 RAW：确认框开着时一项的 JPEG 被删，那一项的 RAW 不动、算跳过；其他项照删")
    func batchKeptDeleted() async throws {
        let dir = try pairTmpFolder("raw-batch-kept", ["A.ARW", "A.JPG", "B.ARW", "B.JPG", "C.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam, "B.JPG": cam, "B.ARW": cam]), grid: true)
        m.selectAllInGrid()
        m.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        #expect(m.pendingBatchDelete?.count == 2)
        let rawBefore = try identity(dir)["A.ARW"]
        try FileManager.default.removeItem(at: dir.appendingPathComponent("A.JPG"))
        m.confirmBatchDelete()
        #expect(await T5.waitFor { !m.batchRunning && !m.trashBusy && m.toast != nil })
        #expect(try names(dir) == ["A.ARW", "B.JPG", "C.jpg"])
        #expect(try identity(dir)["A.ARW"] == rawBefore)
        #expect(Set(lastTrashed(m).keys) == ["B.ARW"])
        #expect(m.toast?.text == OpSummary.rawOnlyDone(raws: 1, kept: 1, heif: false, skipped: 1))

        // 全部项的 JPEG 都被删：一个都不删，「没有可以只删 RAW 的」
        let dir2 = try pairTmpFolder("raw-batch-kept-all", ["A.ARW", "A.JPG", "B.ARW", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: dir2) }
        let m2 = try pairModel(dir2, reader: PairTestReader(["A.JPG": cam, "A.ARW": cam, "B.JPG": cam, "B.ARW": cam]), grid: true)
        m2.selectAllInGrid()
        m2.trashOnlyRAWBatch()
        #expect(await T5.waitFor { m2.pendingBatchDelete != nil })
        for name in ["A.JPG", "B.JPG"] { try FileManager.default.removeItem(at: dir2.appendingPathComponent(name)) }
        m2.confirmBatchDelete()
        #expect(await T5.waitFor { !m2.batchRunning && !m2.trashBusy && m2.toast != nil })
        #expect(try names(dir2) == ["A.ARW", "B.ARW"])
        #expect(m2.toast?.text == OpSummary.rawOnlyNone && !m2.canUndo)
    }

    @Test("「只删除 RAW」点下后同步，分组从 JPG + RAW 变成 JPG + MOV（实况）：不删视频，「已经不是原来的两个文件」")
    func kindChangedBySync() async throws {
        let dir = try pairTmpFolder("only-kind", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = PairTestReader(["A.JPG": cam, "A.ARW": cam])
        let m = try pairModel(dir, reader: reader, settings: direct())
        let a = try #require(m.current)
        _ = await m.planUnits(for: [a], action: .trash)
        #expect(m.grouping.group(for: a)?.kind == .rawPlusJPEG && m.grouping.group(for: a)?.state == .verified)
        // 别的程序删了 RAW、放进同名的实况视频；文件夹监听还没合并，用户就点了「只删除 RAW」
        try FileManager.default.removeItem(at: dir.appendingPathComponent("A.ARW"))
        try Data("live video".utf8).write(to: dir.appendingPathComponent("A.MOV"))
        reader.set("A.JPG", live)
        reader.set("A.MOV", live)
        m.folderDidChange()
        #expect(m.syncPending)
        let before = try identity(dir)
        m.trashOnly(.raw)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(try identity(dir) == before)
        #expect(m.toast?.text == OpSummary.pairChangedNothingDeleted)
        #expect(!m.canUndo)
    }

    @Test("FileOps.expand：只删一半要求的种类和分组对不上，归不适用；对得上照常，并记下留下的那个")
    func expandChecksKind() {
        let dir = URL(fileURLWithPath: "/tmp/yilan-expand-kind", isDirectory: true)
        func file(_ name: String, _ format: MediaFormat) -> MediaItem {
            MediaItem(url: dir.appendingPathComponent(name), format: format, fileSize: 10, modificationDate: Date(timeIntervalSince1970: 1))
        }
        let jpg = file("A.JPG", .standard), mov = file("A.MOV", .video)
        let key = PairKey(shown: jpg, other: mov)
        let grouping = FileGrouping.make(files: [jpg, mov], companionNames: [], settings: PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: false),
                                         verified: [key], rejected: [])
        #expect(grouping.group(for: jpg)?.kind == .livePhoto)
        let wrong = FileOps.expand([jpg], action: .trash, scope: .otherOnly, requiredKind: .rawPlusJPEG,
                                   grouping: grouping, sidecars: .empty, protected: [])
        #expect(wrong.units.isEmpty && wrong.notApplicable.map(\.name) == ["A.JPG"])
        let right = FileOps.expand([jpg], action: .trash, scope: .otherOnly, requiredKind: .livePhoto,
                                   grouping: grouping, sidecars: .empty, protected: [])
        #expect(right.units.map { $0.files.map(\.item.name) } == [["A.MOV"]])
        #expect(right.units.first?.kept.map(\.name) == ["A.JPG"])
    }
}

@Suite("只删一半的文字（C16）")
struct PairOnlyDeleteTextTests {
    @Test("结束提示条按段拼，跳过数在有时才写（PR-202）")
    func doneText() {
        #expect(OpSummary.rawOnlyDone(raws: 6, kept: 6, heif: false, skipped: 0)
                == String(localized: "已将 \(6) 个 RAW 移到废纸篓") + String(localized: "，留下 \(6) 个 JPEG") + String(localized: "op.rawOnly.end", defaultValue: ""))
        #expect(OpSummary.rawOnlyDone(raws: 5, kept: 5, heif: true, skipped: 1)
                == String(localized: "已将 \(5) 个 RAW 移到废纸篓") + String(localized: "，留下 \(5) 个 JPEG / HEIF")
                + String(localized: "，跳过 \(1) 项") + String(localized: "op.rawOnly.end", defaultValue: ""))
    }

    @Test("说明块的顺序：受保护 → 验不过 → 其他项；都没有时没有说明块（PR-196）")
    func notes() {
        #expect(OpSummary.rawOnlyNotes(protected: 0, split: 0, others: 0).isEmpty)
        #expect(OpSummary.rawOnlyNotes(protected: 2, split: 1, others: 3).map(\.symbol) == ["lock", "rectangle.split.2x1", "photo"])
        #expect(OpSummary.rawOnlyNotes(protected: 2, split: 0, others: 0).first?.text == String(localized: "跳过 \(2) 项：它们受保护（有文件已锁定）。"))
    }
}
