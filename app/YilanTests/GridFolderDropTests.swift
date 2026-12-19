import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1）：照片拖到文件夹格子上、文件夹格子拖到个人收藏、FileDropDelegate 拒绝 .yilanFolderDrag、拖动结束收到 .delete 什么都不做（FT29、FT31、决定 ⑤、实验 E1）。甲

@Suite("文件夹格子的拖动、照片放到文件夹格子上（GF-80 至 GF-85、GF-110 至 GF-119）")
@MainActor
struct GridFolderDropTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

    @Test("拖文件夹格子：拖动板上只有 .yilanFolderDrag，没有文件 URL；一览外面的掩码是空的（GF-84，实验 E1）")
    func folderDragTypes() throws {
        let url = URL(fileURLWithPath: "/tmp/gf/1 初选", isDirectory: true)
        let writer = FolderDragWriter(url)
        #expect(writer.writableTypes(for: .general) == [.yilanFolderDrag])
        #expect(writer.pasteboardPropertyList(forType: .fileURL) == nil)
        #expect(FolderDragSource.mask(for: .outsideApplication) == [])
        #expect(FolderDragSource.mask(for: .withinApplication).contains(.link))
        #expect(!FolderDragSource.mask(for: .withinApplication).contains(.delete))
        #expect(!FolderDragSource.mask(for: .withinApplication).contains(.move))
    }

    @Test("拖动结束时回报“删除”（程序坞的废纸篓）：只恢复格子，文件夹和里面的东西原样（GF-84、GF-140）")
    func dragEndDeleteDoesNothing() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: [])
        defer { GridFolderFixture.cleanup(folder) }
        let sub = folder.appendingPathComponent("1", isDirectory: true)
        let before = try T5.snapshot(sub)
        var ended = 0
        let source = FolderDragSource { ended += 1 }
        source.finish(.delete)
        source.finish(.move)
        #expect(ended == 2)
        #expect(FileManager.default.fileExists(atPath: sub.path))
        #expect(try T5.snapshot(sub) == before)
    }

    @Test("放到哪一格：拖动开始时就选中的文件夹格子不算；没选中的算（GF-112、GF-114）")
    func acceptsDrop() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.items[0].url, command: true, shift: false)
        #expect(!m.gridFolderAcceptsPhotoDrop(m.subfolders[0], dragged: m.grid.selection))
        #expect(m.gridFolderAcceptsPhotoDrop(m.subfolders[1], dragged: m.grid.selection) == BuildFeature.dragToSidebar.isBuilt)
        // 同一个盘：直接拖是移动，按 ⌥ 是拷贝（GF-113）
        let paths = [m.items[0].url.path]
        #expect(m.gridFolderDropMode(paths, to: m.subfolders[1], modifiers: []) == .move)
        #expect(m.gridFolderDropMode(paths, to: m.subfolders[1], modifiers: .option) == .copy)
    }

    @Test("照片放到文件夹格子上移动：照片进了那个文件夹、格子消失、什么都不选；⌘Z 放回来（GF-113、GF-115、GF-116）")
    func moveIntoTile() async throws {
        guard BuildFeature.dragToSidebar.isBuilt else { return }
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let moving = Array(m.items.prefix(2))
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        for item in moving { m.gridClick(item.url, command: true, shift: false) }
        m.dropPhotosOnFolderTile(moving.map(\.url.path), folder: m.subfolders[1], modifiers: [])
        await T5.waitFor { m.items.count == 2 && !m.batchRunning }
        #expect(m.items.count == 2)
        #expect(m.grid.selection.isEmpty)
        let target = folder.appendingPathComponent("2")
        for item in moving { #expect(FileManager.default.fileExists(atPath: target.appendingPathComponent(item.name).path)) }
        #expect(m.subfolders.count == 2)
        await m.undoLast()
        await T5.waitFor { m.items.count == 4 && !m.batchRunning }
        #expect(m.items.count == 4)
        #expect(Set(moving.map(\.url)).isSubset(of: m.grid.selection))
    }
}
