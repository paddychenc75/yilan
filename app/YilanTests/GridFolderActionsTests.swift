import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1）：混选时对照片的操作只作用于照片、文件夹格子的右键菜单（FT26、FT30）。甲

@Suite("混着文件夹选中时，对照片的操作只作用于照片（GF-29、GF-54 至 GF-64）")
@MainActor
struct GridFolderActionsTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

    private func menuItem(_ items: [FileMenuItem], _ action: FileAction) -> FileMenuItem? {
        items.first { if case .action(let a) = $0.kind { return a == action }; return false }
    }

    @Test("2 个文件夹 + 3 张：菜单写“拷贝 3 项”“将 3 项移到废纸篓”，⌫ 的确认只算 3 张（GF-56、GF-59、GF-64）")
    func mixedMenus() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.items[2].url, command: false, shift: true)   // 1、2、照片 0、1、2
        #expect(m.grid.selection.count == 5 && m.selectionCount == 3)
        let menu = m.fileMenu(.gridItem)
        #expect(menuItem(menu, .copy)?.title == String(localized: "拷贝 \(3) 项"))
        #expect(menuItem(menu, .trash)?.title == String(localized: "将 \(3) 项移到废纸篓"))
        m.requestBatchDelete()
        let request = try #require(m.pendingBatchDelete)
        #expect(request.items.map(\.url) == Array(m.itemURLs.prefix(3)))
        #expect(!request.items.contains { m.isFolderEntry($0.url) })
        #expect(request.notes.contains { $0.symbol == "folder" && $0.text == String(localized: "跳过 \(2) 个文件夹") })
        m.cancelBatchDelete()
    }

    @Test("日期分组后全选也只操作媒体，确认框明确跳过目录，选中目标不越界")
    func groupedBulkActions() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.applyDateGrouping(.month)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        #expect(m.moviePicks.urls.isEmpty)
        m.pickAllVisibleMedia()
        #expect(m.grid.selection.count == 6 && m.selectionCount == 4 && m.selectedFolderCount == 2)
        #expect(m.frameTargets == m.items && m.transferTargets == m.items)
        #expect(m.presentationPlan().list == m.items && m.presentationPlan().skipped == 2)
        #expect(m.movieScope.source == m.items && m.movieScope.skippedOthers == 2)
        #expect(m.moviePicks.urls == m.itemURLs)
        #expect(m.skippedFolderNote == String(localized: "跳过 \(2) 个文件夹"))
        m.requestBatchDelete()
        let request = try #require(m.pendingBatchDelete)
        #expect(request.count == photos.count && request.scope == BatchDeleteRequest.Scope.some)
        #expect(request.skippedFolderNote == m.skippedFolderNote && request.items == m.items)
        m.cancelBatchDelete()
        m.cancelVisibleSelection()
        #expect(m.grid.selection.isEmpty && m.skippedFolderNote == nil)
        m.applyDateGrouping(.none)
        m.pickAllVisibleMedia()
        #expect(m.grid.selection == Set(m.itemURLs) && m.selectedFolderCount == 0)
    }

    @Test("只选了文件夹：对文件的菜单项都灰，“在访达中显示”能用；⌫、评星、I 都没有反应（GF-29、GF-61、GF-64、GF-99）")
    func foldersOnly() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.subfolders[1].url, command: true, shift: false)
        let menu = m.fileMenu(.gridItem)
        #expect(menuItem(menu, .reveal)?.enabled == true)
        #expect(menuItem(menu, .copy)?.enabled == false)
        #expect(menuItem(menu, .trash)?.enabled == false)
        let more = m.fileMenu(.more)
        #expect(menuItem(more, .reveal)?.enabled == true && menuItem(more, .copyPath)?.enabled == false)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete, [], "\u{7f}")))
        #expect(m.pendingBatchDelete == nil && m.pendingDelete == nil)
        // 信息：按 I 没反应，开着的面板关掉，重新选中照片后不自己打开（GF-29）
        m.toggleInfo()
        #expect(!m.infoVisible)
        m.gridClick(m.items[0].url, command: false, shift: false)
        m.setInfoVisible(true)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        #expect(!m.infoVisible)
        m.gridClick(m.items[0].url, command: false, shift: false)
        #expect(!m.infoVisible)
        // 没选中时信息照旧能开（GF-31）
        m.deselectAllInGrid()
        m.toggleInfo()
        #expect(m.infoVisible)
    }

    @Test("评星：选 2 个文件夹和 3 张按 3，只有 3 张变 3 星，文件夹仍选中（GF-54）")
    func rating() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        await T5.waitFor { m.ratingsLoaded }
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        m.gridClick(m.items[2].url, command: false, shift: true)
        m.rateSelection(3)
        await T5.waitFor { m.items.prefix(3).allSatisfy { m.ratings[$0.url] == 3 } }
        #expect(m.items.prefix(3).allSatisfy { m.ratings[$0.url] == 3 })
        #expect(m.ratings[m.items[3].url] ?? 0 == 0)
        #expect(m.subfolders.allSatisfy { m.ratings[$0.url] == nil })
        #expect(m.grid.selection.isSuperset(of: Set(m.subfolders.map(\.url))))
        await m.ratingWriter.waitUntilIdle()
    }

    @Test("文件夹格子的右键菜单：打开 ／ 在访达中显示、拷贝路径 ／ 加入个人收藏、设为常用文件夹 › ／ 新建文件夹…；没有删除、改名、移动（GF-90、GF-98）")
    func folderMenu() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1 初选", "2 精修"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let target = m.subfolders[0]
        m.gridClick(m.items[0].url, command: false, shift: false)
        m.prepareFolderContextMenu(target)
        #expect(m.grid.selection == [target.url])   // 不在选中里：先只选中它（GF-91）
        let menu = GridCollection.Coordinator.folderMenu(m, target)
        let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
        #expect(titles == [String(localized: "打开"), "-", String(localized: "在访达中显示"), String(localized: "拷贝路径"), "-",
                           String(localized: "加入个人收藏"), String(localized: "设为常用文件夹"), "-", String(localized: "新建文件夹…")])
        #expect(menu.items[0].keyEquivalent == String(UnicodeScalar(NSDownArrowFunctionKey)!) && menu.items[0].keyEquivalentModifierMask == .command)
        #expect(menu.items.allSatisfy { $0.isSeparatorItem || $0.isEnabled })
        // 在选中里时选中不变（GF-91）
        m.gridClick(m.subfolders[1].url, command: true, shift: false)
        m.prepareFolderContextMenu(target)
        #expect(m.grid.selection == [target.url, m.subfolders[1].url])
    }

    @Test("加入、移出个人收藏：提示条 GF-T10、GF-T11；菜单项跟着变；磁盘上什么都不动（GF-77 至 GF-79）")
    func favorites() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1 初选"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        let target = m.subfolders[0]
        let before = try T5.snapshot(target.url)
        m.performGridFolderMenu(.addFavorite(target.url), folder: target)
        #expect(m.toast?.text == String(localized: "已把“\("1 初选")”加入个人收藏"))
        #expect(m.sidebar.isFavorite(VolumeTable.normalized(target.url.standardizedFileURL.path)))
        let titles = GridCollection.Coordinator.folderMenu(m, target).items.map(\.title)
        #expect(titles.contains(String(localized: "从个人收藏中移除")))
        m.performGridFolderMenu(.removeFavorite(VolumeTable.normalized(target.url.standardizedFileURL.path)), folder: target)
        #expect(m.toast?.text == String(localized: "已把“\("1 初选")”从个人收藏中移除"))
        #expect(!m.sidebar.isFavorite(VolumeTable.normalized(target.url.standardizedFileURL.path)))
        #expect(try T5.snapshot(target.url) == before)
        #expect(FileManager.default.fileExists(atPath: target.url.path))
    }

    @Test("批量进行中：右键菜单的“打开”“新建文件夹…”灰（GF-92、GF-97）")
    func grayWhileBatch() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: photos)
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.batchProgress = BatchProgress(kind: .copy, total: 2)
        defer { m.batchProgress = nil }
        let menu = GridCollection.Coordinator.folderMenu(m, m.subfolders[0])
        #expect(menu.items.first?.isEnabled == false)
        #expect(menu.items.last?.isEnabled == false)
    }
}

@Suite("菜单栏“信息面板”什么时候灰（GF-29、UI-110）")
@MainActor
struct GridFolderInfoMenuTests {
    @Test("图标视图只选了文件夹格子时灰，选了照片、什么都没选时能点；面板开着时能点它关掉")
    func infoMenu() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.deselectAllInGrid()
        #expect(m.canToggleInfoFromMenu)
        m.gridClick(m.subfolders[0].url, command: false, shift: false)
        #expect(!m.canToggleInfoFromMenu)
        m.setInfoVisible(true)
        #expect(!m.infoVisible)
        m.gridClick(m.items[0].url, command: false, shift: false)
        #expect(m.canToggleInfoFromMenu)
        m.mainWindowIsKey = false
        #expect(!m.canToggleInfoFromMenu)
    }

    @Test("画廊视图里打不开的图片上灰；换到能打开的照片能点")
    func infoMenuOnFailure() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "broken.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder, initial: 1)
        #expect(!m.isGrid && m.current?.name == "broken.jpg")
        await T5.waitFor { m.failure != nil }
        #expect(m.failure != nil && !m.canToggleInfoFromMenu)
        m.goPrevious()
        await T5.waitFor { m.failure == nil && m.current?.name == "aurora.jpg" }
        #expect(m.canToggleInfoFromMenu)
    }
}
