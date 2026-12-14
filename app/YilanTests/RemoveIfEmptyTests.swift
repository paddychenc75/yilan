import Foundation
import Testing
@testable import Yilan

// v0.8 删空文件夹（第四部分第 1 条决定，NF-43、NF-45、FV-62、FV-68）：只删这一步自己建的、确实空了的文件夹。
// 技术方案第二部分第 4 节风险表的五种情况；performTransfer(…, prepare:) 带 createdFolder 时一项都没放进去就删、部分成功不删

private func tempDir(_ label: String = "rm") throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func write(_ url: URL, _ text: String = "x") throws { try Data(text.utf8).write(to: url) }

/// 建一个“一览自己建的”文件夹
private func created(in parent: URL, _ name: String = "精修") throws -> CreatedFolder {
    try FolderIO.createFolder(named: name, in: parent).get()
}

@Suite("删空文件夹")
struct RemoveIfEmptyTests {
    @Test("空的 → 删")
    func empty() throws {
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let c = try created(in: parent)
        #expect(FolderIO.removeIfEmpty(c) == .removed)
        #expect(!exists(c.url))
    }

    @Test("只剩访达生成的 .DS_Store → 删")
    func onlyDSStore() throws {
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let c = try created(in: parent)
        try write(c.url.appendingPathComponent(".DS_Store"), String(repeating: "\0", count: 6144))
        #expect(FolderIO.removeIfEmpty(c) == .removed)
        #expect(!exists(c.url))
    }

    @Test("有隐藏文件、子文件夹、用户放进去的照片、照片的 ._ 文件、名叫 .DS_Store 的文件夹 → 留，东西都在")
    func notEmpty() throws {
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let cases: [(String, (URL) throws -> Void)] = [
            ("隐藏文件", { try write($0.appendingPathComponent(".hidden")) }),
            ("子文件夹", { try FileManager.default.createDirectory(at: $0.appendingPathComponent("子"), withIntermediateDirectories: false) }),
            ("照片", { try write($0.appendingPathComponent("IMG_0001.JPG")); try write($0.appendingPathComponent(".DS_Store")) }),
            ("照片的 ._ 文件", { try write($0.appendingPathComponent("._IMG_0001.JPG")) }),
            ("名叫 .DS_Store 的文件夹", { try FileManager.default.createDirectory(at: $0.appendingPathComponent(".DS_Store"), withIntermediateDirectories: false) }),
        ]
        for (i, (label, fill)) in cases.enumerated() {
            let c = try created(in: parent, "精修 \(i)")
            try fill(c.url)
            let before = try FileManager.default.contentsOfDirectory(atPath: c.url.path).sorted()
            #expect(FolderIO.removeIfEmpty(c) == .keptNotEmpty, "\(label)")
            #expect(try FileManager.default.contentsOfDirectory(atPath: c.url.path).sorted() == before, "\(label)")
        }
    }

    @Test("exFAT、FAT32 上撤销后多出的 ._.DS_Store 也算空，删掉（实验 X18，负责人 2026-12-14 定）；别的 ._ 文件不算空")
    func appleDoubleDSStore() throws {
        #expect(FolderIO.leftoversCountedAsEmpty == [".DS_Store", "._.DS_Store"])
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let c = try created(in: parent)
        try write(c.url.appendingPathComponent(".DS_Store"))
        try write(c.url.appendingPathComponent("._.DS_Store"))
        #expect(FolderIO.removeIfEmpty(c) == .removed)
        #expect(!exists(c.url))
        // 只剩 ._.DS_Store 也删
        let c2 = try created(in: parent)
        try write(c2.url.appendingPathComponent("._.DS_Store"))
        #expect(FolderIO.removeIfEmpty(c2) == .removed)
        #expect(!exists(c2.url))
        // 还有别的 ._ 文件：留着
        let c3 = try created(in: parent)
        try write(c3.url.appendingPathComponent(".DS_Store"))
        try write(c3.url.appendingPathComponent("._.DS_Store"))
        try write(c3.url.appendingPathComponent("._IMG_0001.JPG"))
        #expect(FolderIO.removeIfEmpty(c3) == .keptNotEmpty)
        #expect(exists(c3.url.appendingPathComponent("._IMG_0001.JPG")))
    }

    @Test("原文件夹被删、同名新建了一个 → 留（已经不是当初那个）；已经不在了 → 不动")
    func replaced() throws {
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let c = try created(in: parent)
        try FileManager.default.removeItem(at: c.url)
        #expect(FolderIO.removeIfEmpty(c) == .keptReplaced)
        try FileManager.default.createDirectory(at: c.url, withIntermediateDirectories: false)
        #expect(FolderIO.removeIfEmpty(c) == .keptReplaced)
        #expect(exists(c.url))
        // 被换成了同名文件
        try FileManager.default.removeItem(at: c.url)
        try write(c.url)
        #expect(FolderIO.removeIfEmpty(c) == .keptReplaced)
        #expect(exists(c.url))
    }

    @Test(".DS_Store 删掉后、rmdir 之前有人放进一个文件 → 留，文件在")
    func raceBeforeRmdir() throws {
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let c = try created(in: parent)
        try write(c.url.appendingPathComponent(".DS_Store"))
        var disk = FolderIO.Disk.live
        disk.removeDirectory = { path in
            try? Data("刚放进来".utf8).write(to: URL(fileURLWithPath: path).appendingPathComponent("IMG_9.jpg"))
            return Darwin.rmdir(path) == 0 ? 0 : errno
        }
        #expect(FolderIO.removeIfEmpty(c, disk: disk) == .keptNotEmpty)
        #expect(try String(contentsOf: c.url.appendingPathComponent("IMG_9.jpg"), encoding: .utf8) == "刚放进来")
    }

    @Test("删的时候出错：写系统的原因，文件夹留着")
    func failure() throws {
        let parent = try tempDir()
        defer { try? FileManager.default.removeItem(at: parent) }
        let c = try created(in: parent)
        var disk = FolderIO.Disk.live
        disk.removeDirectory = { _ in EBUSY }
        if case .failed(let reason) = FolderIO.removeIfEmpty(c, disk: disk) { #expect(!reason.isEmpty) } else { Issue.record("应该是失败") }
        #expect(exists(c.url))
    }
}

// MARK: - performTransfer(…, prepare:)

private struct DiskFull: Error {}

@MainActor
private func grid(_ files: [String]) throws -> (BrowserModel, URL) {
    let folder = try MetaFixtures.copy(files)
    let model = try T5.model(folder)
    model.setViewMode(.grid)
    model.selectAllInGrid()
    return (model, folder)
}

@Suite("删空文件夹：移动 / 复制")
struct CreatedFolderTransferTests {
    @Test("一项都没移进去（全部失败）：删掉这一步建的文件夹，磁盘上什么都没多（NF-45、FV-62）")
    @MainActor
    func allFailedRemoves() async throws {
        let (model, source) = try grid(["aurora.jpg", "IMG_2034.jpg"])
        let before = try T5.snapshot(source)
        let parent = try tempDir()
        let c = try created(in: parent)
        let disk = BatchTransfer.Disk(sameVolume: { _, _ in false }, copy: { _, _ in throw DiskFull() })
        await model.performTransfer(.move, model.selectedItems, to: c.url, origin: .newFolder,
                                    prepare: TransferPrepare(createdFolder: c), disk: disk)
        #expect(!exists(c.url))
        #expect(try T5.snapshot(source) == before)
        #expect(!model.canUndo)
        model.dismissBatchReport(performAction: false)
    }

    @Test("复制也算：一项都没放进去就删；放进去了就留着")
    @MainActor
    func copy() async throws {
        let (model, _) = try grid(["aurora.jpg"])
        let parent = try tempDir()
        let c = try created(in: parent, "交付")
        let failing = BatchTransfer.Disk(copy: { _, _ in throw DiskFull() })
        await model.performTransfer(.copy, model.selectedItems, to: c.url, prepare: TransferPrepare(createdFolder: c), disk: failing)
        #expect(!exists(c.url))
        model.dismissBatchReport(performAction: false)
        let c2 = try created(in: parent, "交付")
        await model.performTransfer(.copy, model.selectedItems, to: c2.url, prepare: TransferPrepare(createdFolder: c2))
        #expect(exists(c2.url.appendingPathComponent("aurora.jpg")))
    }

    @Test("计划为空（没有可移的项）：一项都没放进去，删")
    @MainActor
    func nothingPlanned() async throws {
        let (model, _) = try grid(["aurora.jpg"])
        let parent = try tempDir()
        let c = try created(in: parent)
        await model.performTransfer(.move, [], to: c.url, prepare: TransferPrepare(createdFolder: c))
        #expect(!exists(c.url))
    }

    @Test("部分成功：移进去的留着、文件夹留着、能撤销；撤销后空了 → 删（NF-43、NF-46）；撤销菜单写 NF-T28（NF-44）")
    @MainActor
    func partialThenUndo() async throws {
        let (model, source) = try grid(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        let before = try T5.snapshot(source)
        let parent = try tempDir()
        let c = try created(in: parent)
        let disk = BatchTransfer.Disk(sameVolume: { _, _ in false }, copy: { from, to in
            if from.lastPathComponent == "IMG_2052.jpg" { throw DiskFull() }
            try FileManager.default.copyItem(at: from, to: to)
        })
        await model.performTransfer(.move, model.selectedItems, to: c.url, origin: .newFolder,
                                    prepare: TransferPrepare(createdFolder: c), disk: disk)
        model.dismissBatchReport(performAction: false)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: c.url.path)) == ["aurora.jpg", "IMG_2034.jpg"])
        #expect(model.undoMenuTitle == String(localized: "撤销“用所选项新建文件夹”"))
        if case .moveBatch(_, let info)? = model.undoHistory.last { #expect(info.createdFolder == c) } else { Issue.record("没有移动的撤销记录") }
        // 访达看了一眼：留下 .DS_Store
        try write(c.url.appendingPathComponent(".DS_Store"))
        await model.undoLast()
        #expect(try T5.snapshot(source) == before)
        #expect(!exists(c.url))
    }

    @Test("撤销后里面还有用户放进去的东西 → 文件夹留着")
    @MainActor
    func undoKeepsUserFiles() async throws {
        let (model, source) = try grid(["aurora.jpg"])
        let before = try T5.snapshot(source)
        let parent = try tempDir()
        let c = try created(in: parent)
        await model.performTransfer(.move, model.selectedItems, to: c.url, prepare: TransferPrepare(createdFolder: c))
        #expect(model.undoMenuTitle == String(localized: "撤销“移动到文件夹”"))
        try write(c.url.appendingPathComponent("用户的.txt"))
        await model.undoLast()
        #expect(try T5.snapshot(source) == before)
        #expect(exists(c.url.appendingPathComponent("用户的.txt")))
    }

    @Test("没有自己建的文件夹（0.7 的移动）：撤销后目标文件夹照旧留着")
    @MainActor
    func noCreatedFolder() async throws {
        let (model, _) = try grid(["aurora.jpg"])
        let dest = try tempDir("dest")
        await model.performTransfer(.move, model.selectedItems, to: dest)
        await model.undoLast()
        #expect(exists(dest))
    }
}
