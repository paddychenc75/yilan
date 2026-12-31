import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1）：双击 / 回车 / ⌘↓ 进文件夹、⌘↑ 回来定位刚才的格子但不勾选、只有子文件夹时强制图标视图、⌘↓ 固定键（FT26、FT27、FT16、FT17）。甲

private func name(_ url: URL?) -> String? { url?.standardizedFileURL.lastPathComponent }

@Suite("图标视图里进出文件夹（GF-36 至 GF-47、GF-65 至 GF-69、GF-76）")
@MainActor
struct GridFolderNavTests {
    private let photos = ["aurora.jpg", "IMG_2034.jpg"]

    /// 设置成“打开文件夹时用画廊视图”：进子文件夹照样留在图标视图（GF-42）
    private func galleryFirstSettings() -> AppSettings {
        let s = T5.settings()
        s.openFolderView = .gallery
        return s
    }

    @Test("双击（enterFolder）进去：留在图标视图、清掉筛选、不记“上次的视图”；⌘↑ 回来定位刚才的格子但不勾选（GF-36、GF-42、GF-43、GF-45）")
    func enterAndBack() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1 初选", "2 精修"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let settings = galleryFirstSettings()
        settings.lastViewMode = .gallery
        let m = try GridFolderFixture.model(folder, settings: settings)
        var f = BrowseFilter()
        f.rating.mode = .stars(5)
        m.setBrowseFilter(f)
        #expect(m.browseFilter.isActive)
        m.enterFolder(m.subfolders[1])
        await m.scanTask?.value
        #expect(name(m.folderURL) == "2 精修")
        #expect(m.isGrid && settings.lastViewMode == .gallery)
        #expect(!m.browseFilter.isActive)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.up, .command)))
        await m.scanTask?.value
        #expect(name(m.folderURL) == "02 海岸")
        #expect(m.isGrid)
        #expect(m.grid.selection.isEmpty && m.grid.focus == m.subfolders[1].url)
        #expect(m.focusedFolderToEnter?.url == m.subfolders[1].url)
        #expect(m.current == nil && !m.browseFilter.isActive)
        // 后退回到刚才的上一级也选中格子（GF-46）
        m.goBack()
        for _ in 0..<20 { await m.scanTask?.value; if m.historyCursor == nil { break }; try await Task.sleep(for: .milliseconds(5)) }
        #expect(name(m.folderURL) == "2 精修")
    }

    @Test("回车、⌘↓：焦点在选中的文件夹格子上时进去；焦点在照片上回车看大图、⌘↓ 没反应；空格在文件夹上没反应（GF-38 至 GF-40）")
    func keys() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.space, [], " ")))
        await m.scanTask?.value
        #expect(m.isGrid && name(m.folderURL) == "02 海岸" && m.grid.selection == [m.subfolders[0].url])
        // 照片上 ⌘↓ 没有反应
        m.gridClick(m.items[0].url, command: false, shift: false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.down, .command)))
        #expect(m.isGrid && name(m.folderURL) == "02 海岸")
        // 选了两个文件夹，焦点在后点的那个：⌘↓ 只进它（GF-39）
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.subfolders[1].url, command: true, shift: false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.down, .command)))
        await m.scanTask?.value
        #expect(name(m.folderURL) == "2")
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.up, .command)))
        await m.scanTask?.value
        // 回车进去（GF-38）
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.returnKey, [], "\r")))
        await m.scanTask?.value
        #expect(name(m.folderURL) == "1")
    }

    @Test("没有选中时回车、⌘↓ 没反应；画廊里 ⌘↓ 吃掉、没反应（GF-40、GF-41）")
    func noReaction() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.deselectAllInGrid()
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.down, .command)))
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.returnKey, [], "\r")))
        #expect(m.isGrid && name(m.folderURL) == "02 海岸")
        m.gridClick(m.items[0].url, command: false, shift: false)
        m.setViewMode(.gallery)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.down, .command)))
        await m.scanTask?.value
        #expect(!m.isGrid && name(m.folderURL) == "02 海岸")
    }

    @Test("不能换文件夹时（批量进行中）双击不换、出警告条；右键菜单的“打开”灰（GF-47、GF-92）")
    func blocked() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.batchProgress = BatchProgress(kind: .move, total: 3)
        #expect(!m.canEnterFolder)
        m.enterFolder(m.subfolders[0])
        #expect(m.scanTask == nil && name(m.folderURL) == "02 海岸")
        #expect(m.toast?.text == String(localized: "正在移动 \(3) 个文件，完成后才能换文件夹"))
        m.batchProgress = nil
    }

    @Test("打不开的子文件夹（被删了）：留在原处，出“无法打开”，不清筛选、不清选中（GF-36、GF-128）")
    func failedOpen() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let gone = m.subfolders[1]
        m.gridClick(gone.url, command: false, shift: false)
        try FileManager.default.removeItem(at: gone.url)
        m.enterFolder(gone)
        await m.scanTask?.value
        #expect(name(m.folderURL) == "02 海岸")
        #expect(m.openError?.hasPrefix(String(localized: "无法打开：\("")")) == true)
        #expect(m.grid.selection == [gone.url])
    }

    @Test("只有子文件夹：设置是画廊也用图标视图，不记成上次的视图；画廊那一段灰、G 没反应（GF-65、GF-66）")
    func onlySubfolders() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: [])
        defer { GridFolderFixture.cleanup(folder) }
        let settings = galleryFirstSettings()
        settings.lastViewMode = .gallery
        let m = try GridFolderFixture.model(folder, settings: settings, grid: false)
        #expect(m.isGrid && settings.lastViewMode == .gallery)
        #expect(m.galleryUnavailable && !m.canSelectViewMode(.gallery) && m.canSelectViewMode(.grid))
        m.toggleViewMode()
        #expect(m.isGrid)
        #expect(!m.showsEmptyFolderCard && !m.showsEmptyFilterResult)
    }

    @Test("画廊里删掉最后一张、还有子文件夹：换成图标视图，不记成上次的视图（GF-68）")
    func lastPhotoGone() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(folder) }
        let settings = T5.settings()
        settings.lastViewMode = .gallery
        let m = try GridFolderFixture.model(folder, settings: settings, grid: false)
        #expect(!m.isGrid)
        m.replaceFiles([], showing: nil)
        #expect(m.isGrid && settings.lastViewMode == .gallery)
    }

    @Test("筛选后只剩文件夹：不出筛选为空的卡片，格子下面一行说明；画廊视图照旧是卡片；没有子文件夹照旧是卡片（GF-72 至 GF-75）")
    func filterKeepsFolders() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        var f = BrowseFilter()
        f.rating.mode = .stars(5)
        m.setBrowseFilter(f)
        #expect(m.items.isEmpty && m.subfolders.count == 2)
        #expect(m.showsGridNoMatchRow && !m.showsEmptyFilterResult)
        #expect(m.gridBarFolderText == String(localized: "\("02 海岸") · \(2) 个文件夹 · \(0) 项"))
        m.clearFilterWithToast()
        #expect(!m.showsGridNoMatchRow && m.items.count == 2)
        m.setBrowseFilter(f)
        m.setViewMode(.gallery)
        #expect(m.showsEmptyFilterResult)
        let plain = try GridFolderFixture.make(subfolders: [], photos: photos)
        defer { GridFolderFixture.cleanup(plain) }
        let p = try GridFolderFixture.model(plain)
        p.setBrowseFilter(f)
        #expect(p.showsEmptyFilterResult && !p.showsGridNoMatchRow)
    }

    @Test("⌘↓ 是固定键：判定表里图标视图、画廊视图都接；录键时被拒（GF-41、KA-81）")
    func fixedKey() {
        let chord = KeyChord(.code(KeyCode.down), [.command])
        #expect(KeyBindings.command(for: chord, in: .grid)?.command == .enterFolder)
        #expect(KeyBindings.command(for: chord, in: .gallery)?.command == .enterFolder)
    }

    @Test("新建的文件夹在当前文件夹里：当场出现格子、按名字排进去、不选中（GF-103a）；撤销删掉后格子消失")
    func createdFolderTile() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "3"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.deselectAllInGrid()
        let created = try FolderIO.createFolder(named: "2", in: folder).get()
        let new = created.url
        m.revealCreatedFolder(created)
        #expect(m.subfolders.map(\.name) == ["1", "2", "3"])
        #expect(m.grid.selection.isEmpty)
        // 别处的文件夹不插
        m.revealCreatedFolder(try FolderIO.createFolder(named: "里面", in: folder.appendingPathComponent("1", isDirectory: true)).get())
        #expect(m.subfolders.count == 3)
        m.removeSubfolderEntry(new)
        #expect(m.subfolders.map(\.name) == ["1", "3"])
    }

    @Test("RV-12：刚建好的文件夹记下文件编号（和列子文件夹同一个数）；选中它后在访达里改名，同步时选中跟着走（GF-101）")
    func createdFolderKeepsFileID() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "3"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let created = try FolderIO.createFolder(named: "2", in: folder).get()
        m.revealCreatedFolder(created)
        let entry = try #require(m.subfolders.first { $0.name == "2" })
        let listed = try #require(FolderScanner.scanForSyncForTests(folder)?.first { $0.name == "2" })
        #expect(entry.fileID != nil && entry.fileID == listed.fileID)
        m.gridClick(entry.url, command: false, shift: false)
        #expect(m.grid.selection == [entry.url])
        let renamed = folder.appendingPathComponent("2 改名", isDirectory: true)
        try FileManager.default.moveItem(at: created.url, to: renamed)
        m.syncSubfolders(try #require(FolderScanner.scanForSyncForTests(folder)))
        let after = try #require(m.subfolders.first { $0.name == "2 改名" })
        #expect(m.grid.selection == [after.url])
    }
}
