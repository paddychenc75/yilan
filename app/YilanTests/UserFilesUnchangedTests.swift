import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1）：只进出文件夹、加入 / 移出个人收藏，前后比较每个文件的大小、修改时间、扩展属性都不变（技术方案第 5 节最后一段，FT25 至 FT31）。甲
// 负责人的硬要求：任何删除、移动、改名的入口都不能作用到文件夹——选中混着文件夹按 ⌫、拖动、送到常用文件夹之后，文件夹和里面的东西原样。

/// 一个文件夹（连同里面）每一项的大小、修改时间、扩展属性名单
private func deepSnapshot(_ folder: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    let fm = FileManager.default
    let base = folder.standardizedFileURL.path
    var paths = [folder.standardizedFileURL]
    if let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil) { paths += e.compactMap { ($0 as? URL)?.standardizedFileURL } }
    for url in paths {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let n = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
        result[String(url.path.dropFirst(base.count))] = "\(size)@\(mtime)#xattr\(n)"
    }
    return result
}

@Suite("文件夹格子：删除、移动、改名的入口都不作用到文件夹（GF-140、GF-141）")
@MainActor
struct UserFilesUnchangedTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

    @Test("混着文件夹选中按 ⌫ 移到废纸篓：只扔照片，文件夹原样、仍然选中（GF-56）")
    func trashSkipsFolders() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let snaps = try m.subfolders.map { try deepSnapshot($0.url) }
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.items[1].url, command: false, shift: true)   // 2 个文件夹 + 2 张
        let folderPaths = Set(m.subfolders.map(\.url.standardizedFileURL.path))
        let photoCount = m.selectedItems.count
        #expect(photoCount == 2)
        await m.performBatchDelete(m.selectedItems, trash: { url in
            if folderPaths.contains(url.standardizedFileURL.path) { throw CocoaError(.fileWriteNoPermission) }
            return try TrashService.trash(url)
        })
        #expect(m.batchReport == nil)
        #expect(try m.subfolders.map { try deepSnapshot($0.url) } == snaps)
        #expect(m.grid.selection == Set(m.subfolders.map(\.url)))
        #expect(m.items.count == 2)
    }

    @Test("只选了文件夹：⌫、⌘⌫、单张删除、移到常用文件夹、用所选项新建文件夹都不动文件夹")
    func folderOnlyEntries() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let parentBefore = try deepSnapshot(folder)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        _ = m.handleKey(try GridFolderFixture.key(KeyCode.delete, [], "\u{7f}"))
        _ = m.handleKey(try GridFolderFixture.key(KeyCode.delete, .command, "\u{7f}"))
        m.requestDelete()
        m.requestBatchDelete()
        #expect(m.pendingDelete == nil && m.pendingBatchDelete == nil)
        m.sendToFavorite(0, source: .key)
        m.perform(.newFolderWithSelection)
        m.perform(.trash)
        await T5.waitFor { !m.batchRunning }
        #expect(m.folderDialog == nil)
        #expect(try deepSnapshot(folder) == parentBefore)
    }

    @Test("照片拖到文件夹格子上移走：别的文件夹格子、被拖到的文件夹原有的东西都不动（GF-143）")
    func dropKeepsFolders() async throws {
        guard BuildFeature.dragToSidebar.isBuilt else { return }
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let one = try deepSnapshot(m.subfolders[0].url)
        let insideTwo = try deepSnapshot(m.subfolders[1].url.appendingPathComponent("inside.jpg"))
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.items[0].url, command: true, shift: false)
        m.dropPhotosOnFolderTile([m.items[0].url.path], folder: m.subfolders[1], modifiers: [])
        await T5.waitFor { m.items.count == 3 && !m.batchRunning }
        #expect(try deepSnapshot(m.subfolders[0].url) == one)
        #expect(try deepSnapshot(m.subfolders[1].url.appendingPathComponent("inside.jpg")) == insideTwo)
    }

    @Test("进出文件夹、加入移出收藏、在访达中显示以外的只读动作：一个文件都不改（GF-140）")
    func browsingChangesNothing() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let before = try deepSnapshot(folder)
        let m = try GridFolderFixture.model(folder)
        m.enterFolder(m.subfolders[0])
        await m.scanTask?.value
        m.goEnclosingFolder()
        await m.scanTask?.value
        let target = m.subfolders[1]
        m.performGridFolderMenu(.addFavorite(target.url), folder: target)
        m.performGridFolderMenu(.removeFavorite(VolumeTable.normalized(target.url.standardizedFileURL.path)), folder: target)
        m.performGridFolderMenu(.copyPath(target.url.path), folder: target)
        let source = FolderDragSource {}
        source.finish(.delete)
        await m.ratingWriter.waitUntilIdle()
        #expect(try deepSnapshot(folder) == before)
    }
}
