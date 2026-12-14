import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 用所选项新建文件夹（技术方案第二部分做法 A13、第 6 节；规格 NF-28 至 NF-47、NF-52、NF-53、NF-55；画板 526）。
// 只在 /tmp 下现建的文件夹里做。每种失败都断言原文件逐字节、修改时间不变，一项都没进去时新建的文件夹被删掉

/// 整棵树去掉文件夹自己的修改时间（进出文件会改它，不是用户文件的内容）
private func files(_ root: URL) throws -> [String: String] {
    try FV.tree(root).filter { !$0.value.hasPrefix("dir@") }
}

/// 加锁（访达的“已锁定”）；收拾时 FV.cleanup 会解开
private func lock(_ url: URL) throws {
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
}

@Suite("用所选项新建文件夹", .serialized)
@MainActor
struct NewFolderWithSelectionTests {
    /// 图标视图里点选这几个（第一个单击，其余 ⌘ 点）
    private func select(_ m: BrowserModel, _ names: [String]) throws {
        for (i, name) in names.enumerated() {
            let url = try #require(m.items.first { $0.name == name }).url
            m.gridClick(url, command: i > 0, shift: false)
        }
    }

    @Test("图标视图选 3 项（其中 RAW + JPEG 一项）→ ⌃⌘N：叠放三张、标题和说明的数字来自计划；建立并移入：4 个文件进去、提示条 NF-T26 带撤销、撤销菜单 NF-T28；⌘Z 全部回原处、逐字节和修改时间不变，空的新文件夹删掉（NF-28 至 NF-33、NF-37、NF-38、NF-40 至 NF-44、NF-52、NF-55）")
    func gridMoveAndUndo() async throws {
        let dir = try pairTmpFolder("nfsel", ["A.ARW", "A.JPG", "B.JPG", "C.JPG", "D.JPG"])
        defer { FV.cleanup(dir) }
        let before = try files(dir)
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), grid: true)
        try select(m, ["A.JPG", "B.JPG", "C.JPG"])
        #expect(m.canNewFolderWithSelection)
        #expect(m.handleKey(try NF.ctrlCmdN()))
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        let d = try #require(m.folderDialog)
        #expect(d.title == String(localized: "用所选的 \(3) 项新建文件夹"))
        #expect(d.detail == String(localized: "\(3) 项（\(4) 个文件）会移到新文件夹里。"))
        #expect(d.preview.map(\.name) == ["A.JPG", "B.JPG", "C.JPG"] && d.previewCount == 3)
        #expect(d.protectedNote == nil && d.confirmTitle == String(localized: "建立并移入"))
        #expect(d.placeLine == String(localized: "建在“\(dir.lastPathComponent)”里"))
        m.setFolderDialogName("精修")
        #expect(m.handleKey(try NF.returnKey()))
        #expect(await NF.done(m))
        let jx = dir.appendingPathComponent("精修")
        #expect(FV.listing(jx) == ["A.ARW", "A.JPG", "B.JPG", "C.JPG"])
        #expect(FV.listing(dir) == ["D.JPG", "精修"])
        // 移过去的内容就是原来的
        #expect(try files(jx)["A.ARW"] == before["A.ARW"] && files(jx)["C.JPG"] == before["C.JPG"])
        #expect(m.toast?.text == OpSummary.moved(units: 3, files: 4, folder: "精修", origin: .newFolder))
        #expect(m.toast?.text == String(localized: "已移动 \(3) 项到新文件夹“\("精修")”") + OpSummary.parenthetical(units: 3, files: 4))
        #expect(m.toast?.action == .undo && m.toast?.dotless == true)
        #expect(m.undoMenuTitle == String(localized: "撤销“用所选项新建文件夹”"))
        // 留在当前文件夹；移走的格子没了、选中清空（NF-40、NF-41）
        #expect(FV.same(m.folderURL!, dir) && m.items.map(\.name) == ["D.JPG"] && m.grid.selection.isEmpty)
        await m.undoLast()
        #expect(!FV.exists(jx))
        #expect(try files(dir) == before)
        #expect(Set(m.items.map(\.name)) == ["A.JPG", "B.JPG", "C.JPG", "D.JPG"])
    }

    @Test("大图视图：对象是当前这一张；移走后显示下一张（NF-29、NF-40）；撤销后新文件夹里还有用户放进去的东西就留着（NF-43）")
    func galleryCurrent() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg"), ("IMG_2052.jpg", "IMG_2052.jpg")])
        let m = try FV.model(here, [])
        #expect(m.current?.name == "aurora.jpg")
        m.requestNewFolderWithSelection()
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        #expect(m.folderDialog?.title == String(localized: "用所选的 \(1) 项新建文件夹"))
        #expect(m.folderDialog?.detail == String(localized: "\(1) 项会移到新文件夹里。"))
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await NF.done(m))
        let jx = here.appendingPathComponent("精修")
        #expect(FV.listing(jx) == ["aurora.jpg"] && m.current?.name == "IMG_2034.jpg")
        try Data("用户自己的".utf8).write(to: jx.appendingPathComponent("说明.txt"))
        await m.undoLast()
        #expect(FV.listing(jx) == ["说明.txt"] && FV.exists(here.appendingPathComponent("aurora.jpg")))
    }

    @Test("撤销后只剩 .DS_Store、._.DS_Store：也算空，删掉（NF-43，实验 X18）")
    func undoRemovesWithDSStore() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(here, [])
        m.requestNewFolderWithSelection()
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await NF.done(m))
        let jx = here.appendingPathComponent("精修")
        try Data(count: 6144).write(to: jx.appendingPathComponent(".DS_Store"))
        await m.undoLast()
        #expect(!FV.exists(jx))
    }

    @Test("有受保护的：说明下面带锁的一行 NF-T24，数字是真正会移的；受保护的留在原处，提示条接 NF-T27（NF-34、NF-39）")
    func someProtected() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(3))
        try lock(here.appendingPathComponent("p02.jpg"))
        let m = try FV.model(here, [], grid: true)
        m.protectedURLs = [try #require(m.items.first { $0.name == "p02.jpg" }).url]
        m.selectAllInGrid()
        #expect(m.canNewFolderWithSelection)
        #expect(m.handleKey(try NF.ctrlCmdN()))
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        #expect(m.folderDialog?.title == String(localized: "用所选的 \(2) 项新建文件夹"))
        #expect(m.folderDialog?.protectedNote == String(localized: "选中了 \(3) 项，其中 \(1) 项受保护，不会移动。"))
        let lockedBefore = try FV.tree(here)["p02.jpg"]
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await NF.done(m))
        #expect(FV.listing(here.appendingPathComponent("精修")) == ["p01.jpg", "p03.jpg"])
        #expect(try FV.tree(here)["p02.jpg"] == lockedBefore)
        let skipped = [try #require(m.allItems.first { $0.name == "p02.jpg" })]
        #expect(m.toast?.text == OpSummary.moved(units: 2, files: 2, folder: "精修", origin: .newFolder, skipped: skipped))
        #expect(m.toast?.action == .undo)
    }

    @Test("全是受保护的：菜单项灰、悬停写 NF-T25；⌃⌘N 出带锁的深色警告条，什么都不建（NF-31）")
    func allProtected() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(2))
        let before = try FV.tree(root)
        let m = try FV.model(here, [], grid: true)
        m.protectedURLs = Set(m.items.map(\.url))
        m.selectAllInGrid()
        #expect(!m.canNewFolderWithSelection)
        let row = try #require(m.fileMenu(.menuBarFile).first { $0.action == .newFolderWithSelection })
        #expect(!row.enabled && row.help == BrowserModel.protectedMoveHint)
        #expect(m.handleKey(try NF.ctrlCmdN()))
        #expect(m.folderDialog == nil)
        #expect(m.toast?.text == BrowserModel.protectedMoveHint && m.toast?.symbol == "lock" && m.toast?.tone == .warning)
        #expect(try FV.tree(root) == before)
    }

    @Test("图标视图一张都没选、空文件夹：灰的，⌃⌘N 没有反应（NF-30）")
    func nothingSelected() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(2))
        let m = try FV.model(here, [], grid: true)
        m.deselectAllInGrid()
        #expect(!m.canNewFolderWithSelection && m.canNewFolder)
        #expect(m.handleKey(try NF.ctrlCmdN()))
        #expect(m.folderDialog == nil && m.toast == nil)
        let empty = try FV.model(try FV.folder(root, "空的"), [])
        #expect(!empty.canNewFolderWithSelection && empty.canNewFolder)
    }

    @Test("建文件夹失败（磁盘满）：提示框，一项都不动，什么都没多（NF-51）")
    func createFails() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(3))
        let before = try FV.tree(root)
        let m = try FV.model(here, [], grid: true)
        m.folderCreator = { _, _ in .failure(.failed(.other(FolderIO.posixError(ENOSPC).localizedDescription))) }
        m.selectAllInGrid()
        m.requestNewFolderWithSelection()
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await T5.waitFor { m.folderCreateFailure != nil })
        #expect(m.folderCreateFailure?.message == BrowserModel.otherReason(FolderIO.posixError(ENOSPC).localizedDescription))
        #expect(try FV.tree(root) == before)
        #expect(m.items.count == 3 && !m.undoHistory.canUndo)
    }

    @Test("一项都没移进去（文件锁定、一览不知道）：新文件夹删掉，“有 N 项无法移动”，原文件逐字节不变（NF-45）")
    func allFail() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(2))
        let m = try FV.model(here, [], grid: true)
        m.selectAllInGrid()
        m.requestNewFolderWithSelection()
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        // 打开对话框之后才锁上（一览不知道是受保护的）：移动会被系统拒绝
        for item in m.items { try lock(item.url) }
        let before = try files(root)
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await NF.done(m))
        #expect(await T5.waitFor { !FV.exists(here.appendingPathComponent("精修")) })
        #expect(m.batchReport != nil || m.itemListReport != nil || m.toast?.tone == .warning)
        #expect(try files(root) == before)
        #expect(FV.listing(here) == ["p01.jpg", "p02.jpg"])
        #expect(!m.undoHistory.canUndo)
    }

    @Test("部分失败：移进去的留着、能撤销，失败的留在原处并列出（NF-46）")
    func partialFail() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(3))
        let m = try FV.model(here, [], grid: true)
        m.selectAllInGrid()
        m.requestNewFolderWithSelection()
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        try lock(here.appendingPathComponent("p02.jpg"))
        let before = try files(root)
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await NF.done(m))
        let jx = here.appendingPathComponent("精修")
        #expect(FV.listing(jx) == ["p01.jpg", "p03.jpg"] && FV.listing(here) == ["p02.jpg", "精修"])
        #expect(m.batchReport != nil)
        #expect(m.undoMenuTitle == String(localized: "撤销“用所选项新建文件夹”"))
        m.dismissBatchReport(performAction: false)
        await m.undoLast()
        #expect(!FV.exists(jx))
        #expect(try files(root) == before)
    }

    @Test("进行中点“停止”：已移进去的留着、带撤销，没移的在原处；每个文件只在一处、内容不变（NF-47）")
    func stop() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(40))
        let originals = try files(here)
        let m = try FV.model(here, [], grid: true)
        m.selectAllInGrid()
        m.requestNewFolderWithSelection()
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        m.setFolderDialogName("精修")
        m.submitFolderDialog()
        #expect(await T5.waitFor { m.batchRunning || m.toast != nil })
        m.stopBatch()
        #expect(await NF.done(m))
        let jx = here.appendingPathComponent("精修")
        let moved = FV.exists(jx) ? FV.listing(jx) : []
        let left = FV.listing(here).filter { $0 != "精修" }
        #expect(Set(moved).isDisjoint(with: left) && moved.count + left.count == 40)
        let inside = FV.exists(jx) ? try files(jx) : [:]
        for name in moved { #expect(inside[name] == originals[name]) }
        for name in left { #expect(try files(here)[name] == originals[name]) }
        if moved.isEmpty { #expect(!FV.exists(jx)) } else { #expect(m.toast?.action == .undo) }
    }

    @Test("筛选生效时在大图里：移走后显示筛选结果里的下一张；结果变空显示“没有符合的”（NF-53、0.7 TF-71）")
    func filtered() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("a.jpg", "aurora.jpg"), ("b.jpg", "IMG_2034.jpg"), ("c.jpg", "IMG_2052.jpg")])
        let m = try FV.model(here, [])
        m.ratingLoadTask?.cancel()
        for (name, stars) in [("a.jpg", 4), ("b.jpg", 0), ("c.jpg", 5)] {
            m.ratings[try #require(m.allItems.first { $0.name == name }).url] = stars
        }
        m.ratingsLoaded = true
        m.setRatingCriterion(.stars(4))
        #expect(m.items.map(\.name) == ["a.jpg", "c.jpg"] && m.current?.name == "a.jpg")
        for (index, name) in ["精修", "不要"].enumerated() {
            m.requestNewFolderWithSelection()
            #expect(await T5.waitFor { m.folderDialog?.probe != nil })
            m.setFolderDialogName(name)
            m.submitFolderDialog()
            #expect(await NF.done(m))
            if index == 0 { #expect(m.current?.name == "c.jpg" && m.items.map(\.name) == ["c.jpg"]) }
            m.hideToast()
        }
        #expect(m.items.isEmpty && m.current == nil && m.browseFilter.isActive)
        #expect(m.allItems.map(\.name) == ["b.jpg"])
        #expect(FV.listing(here.appendingPathComponent("精修")) == ["a.jpg"] && FV.listing(here.appendingPathComponent("不要")) == ["c.jpg"])
    }
}
