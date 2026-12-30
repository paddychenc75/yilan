import Foundation
import Testing
@testable import Yilan

@MainActor
@Suite("VA4 网格选片与操作范围")
struct PickingTests {
    private func grid(_ count: Int) -> BrowserModel {
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        model.viewMode = .grid
        model.allItems = (0..<count).map {
            MediaItem(url: URL(fileURLWithPath: "/tmp/item-\($0).jpg"), format: .standard, fileSize: 12, modificationDate: .now)
        }
        model.items = model.allItems
        model.beginPicking()
        return model
    }

    @Test("VA4-16～19 反选两次可还原原有 12 项，组选择不越界，重复全选仍全选")
    func reverseTwice() {
        let m = grid(240)
        let all = Set(m.itemURLs)
        let first = Set(m.itemURLs.prefix(12))
        m.changeVisiblePicks(first)
        m.changeVisiblePicks(all, invert: true)
        #expect(m.grid.selection == all.subtracting(first))
        #expect(m.selectionCount == 228)
        m.changeVisiblePicks(all, invert: true)
        #expect(m.grid.selection == first)
        m.selectAllInGrid()
        m.selectAllInGrid()
        #expect(m.selectionCount == 240)
        m.changeVisiblePicks(first)
        #expect(m.selectionCount == 228)
        m.changeVisiblePicks(first)
        m.changeVisiblePicks(all)
        #expect(m.selectionCount == 0 && m.isPicking)
    }

    @Test("VA4-16 仅一张照片时空白处右键全选也进入选片，重复执行仍只勾选媒体")
    func blankMenuSelectsOne() throws {
        let root = try GridFolderFixture.make(subfolders: ["1 初选"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try GridFolderFixture.model(root)
        m.endPicking()
        let select = try #require(m.gridBlankMenuEntries().first?.run)
        select()
        #expect(m.isPicking && m.grid.selection == Set(m.itemURLs))
        select()
        #expect(m.isPicking && m.grid.selection.count == 1)
    }

    @Test("VA4-13 空选时连续移动焦点不会卡在第一格或自动勾选")
    func emptyFocus() throws {
        let m = grid(6)
        m.moveGridFocus(.single(m.itemURLs[0]))
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right)))
        #expect(m.grid.focus == m.itemURLs[1] && m.grid.selection.isEmpty)
        m.goNext()
        #expect(m.grid.focus == m.itemURLs[2] && m.grid.selection.isEmpty)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right, .shift)))
        #expect(m.grid.selection == Set(m.itemURLs[2...3]))
    }

    @Test("VA4-20、VA7-26 混选时右键另一张，取消、共享、打开、取消删除均不替换已选和放映范围")
    func temporaryGridCommands() throws {
        let root = try GridFolderFixture.make(subfolders: ["交付"], photos: ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try GridFolderFixture.model(root)
        m.beginPicking()
        let fake = FakeFileHandOff()
        m.handOff = fake
        let target = try #require(m.items.first { $0.name == "IMG_2034.jpg" })
        let folder = try #require(m.subfolders.first)
        let others = m.items.filter { $0 != target }
        m.changeVisiblePicks(Set(others.map(\.url)))
        m.gridClick(folder.url, command: true, shift: false)
        let original = m.grid
        let menu = try #require(m.withGridMenuTarget(target) { m.fileMenu(.gridItem) })
        #expect(menu.contains { $0.action == .share && $0.enabled })
        #expect(m.grid == original && m.current == nil && m.presentationPlan().list == others)
        let apps = try #require(m.withGridMenuTarget(target) { m.openWithItems() })
        #expect(apps.contains { $0.action == .openWithApp(FakeFileHandOff.viewer) })
        var requestedCount = 0
        m.transferFolderChooser = { _, count in requestedCount = count; return nil }
        m.settings.confirmBeforeDelete = true
        m.sidebar.keyboardFocus = true
        for action: FileAction in [.openWithOther, .openWithApp(FakeFileHandOff.viewer), .share, .reveal, .copyTo, .trash] {
            m.performGridContextAction(action, target: target, selection: original.selection)
            #expect(m.grid == original && m.current == nil && m.presentationPlan().list == others)
        }
        #expect(fake.panelMessages.count == 1 && fake.opened.count == 1)
        #expect(fake.opened.first?.urls == [target.url] && fake.shared.first?.urls == [target.url])
        #expect(fake.revealed == [[target.url]] && requestedCount == 1)
        #expect(m.pendingDelete == target && m.pendingBatchDelete == nil)
        m.cancelDelete()
        m.performGridContextAction(.share, target: others[0], selection: original.selection)
        #expect(fake.shared.last?.urls == others.map(\.url))
        #expect(m.grid == original)
    }

    @Test("VA4-15、20 临时文件操作期间发生重排、筛选和同名替换，不把旧下标或旧动作送给新文件")
    func temporaryGridChanges() throws {
        let m = grid(4)
        let kept = m.items[0], target = m.items[1]
        m.changeVisiblePicks([kept.url])
        let prior = m.grid
        m.withGridMenuTarget(target) {
            m.items.reverse()
        }
        #expect(m.current == kept && m.grid == prior && m.currentIndex == 3)
        m.withGridMenuTarget(target) {
            m.items.removeAll { $0 == kept }
        }
        #expect(m.current == nil && m.grid.selection.isEmpty)
        #expect(m.hiddenPicks == [kept.url] && m.presentationPlan().list.isEmpty)
        let replacement = MediaItem(url: target.url, format: target.format, fileSize: target.fileSize + 1,
                                    modificationDate: target.modificationDate)
        m.items = [replacement]
        let fake = FakeFileHandOff()
        m.handOff = fake
        m.performGridContextAction(.reveal, target: target, selection: [])
        #expect(fake.revealed.isEmpty && m.grid.selection.isEmpty)
    }

    @Test("VA4-20、VA6-18 普通网格右键从指定项开播，选片时只放命中项，退出恢复真实快照")
    func temporaryGridSlideshow() throws {
        let root = try GridFolderFixture.make(subfolders: ["交付"], photos: ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try GridFolderFixture.model(root)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.choosePresentationOrder(.sequential)
        defer { m.stopSlideshow() }
        let target = try #require(m.items.dropFirst().first { $0.kind == .image })
        for phase in 0...2 {
            if phase == 0 { m.endPicking() }
            if phase == 1 { m.beginPicking() }
            if phase == 2 {
                m.changeVisiblePicks(Set(m.itemURLs).subtracting([target.url]))
                let folder = try #require(m.subfolders.first)
                m.gridClick(folder.url, command: true, shift: false)
            }
            let original = m.grid
            let scope = m.presentationPlan().list
            let menu = try #require(m.withGridMenuTarget(target) { m.fileMenu(.gridItem) })
            #expect(menu.contains { $0.action == .toggleSlideshow && $0.enabled })
            #expect(m.grid == original && m.presentationPlan().list == scope)
            m.performGridContextAction(.toggleSlideshow, target: target, selection: original.selection)
            let queue = try #require(m.slideshow?.queue)
            #expect(m.current == target && queue.first == target.url)
            #expect(queue == (phase == 0 ? Array(m.itemURLs.drop { $0 != target.url }) : [target.url]))
            m.stopSlideshow()
            #expect(m.isGrid && m.grid == original && m.isPicking == (phase > 0))
            #expect(m.presentationPlan().list == scope)
        }
    }

    @Test("VA4-20 临时标签面板按命中项读写，改选后过期回调不影响其他照片")
    func temporaryTagsPanel() async throws {
        let root = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try GridFolderFixture.model(root)
        await m.tagLoadTask?.value
        let target = try #require(m.items.last)
        m.beginPicking()
        m.changeVisiblePicks(Set(m.itemURLs.dropLast()))
        let original = m.grid
        m.performGridContextAction(.tagsPanel, target: target, selection: original.selection)
        try #require(m.tagsPanelOpen && m.tagsPanelTargets == [target.url])
        m.tagsPanelToggle(.color(.red))
        try #require(await T5.waitFor { !m.tagWriteBusy })
        #expect(m.tagsPanelRows.first { $0.key == .color(.red) }?.mark == TagDotState.Mark.all)
        #expect(m.tagsPanelAppliedCount == 1 && m.grid == original)
        #expect(m.selectedItems.allSatisfy { m.displayedTags(for: $0).isEmpty })
        m.tagShortcut(0)
        try #require(await T5.waitFor { !m.tagWriteBusy })
        #expect(m.displayedTags(for: target).isEmpty && m.grid == original)
        m.cancelVisibleSelection()
        #expect(!m.tagsPanelOpen && m.tagsPanelTargets == nil)
        m.tagsPanelToggle(.color(.blue))
        #expect(!m.tagWriteBusy && m.displayedTags(for: target).isEmpty)
    }

    @Test("VA5-17 右键信息菜单只为当前显示项写「隐藏」，切回已选或切到另一项不改勾选")
    func contextInfoLabel() throws {
        let root = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try GridFolderFixture.model(root)
        m.beginPicking()
        let first = m.items[0], second = m.items[1], third = m.items[2]
        m.changeVisiblePicks([first.url])
        let original = m.grid
        m.setInfoVisible(true)
        for item in [second, third, first, second, second] {
            let showing = m.infoVisible && m.infoItem == item
            let menu = try #require(m.withGridMenuTarget(item) { m.fileMenu(.gridItem) })
            let label = try #require(menu.first { $0.action == .toggleInfo }?.title)
            #expect(label == (showing ? String(localized: "隐藏信息") : String(localized: "显示信息")))
            m.performGridContextAction(.toggleInfo, target: item, selection: original.selection)
            #expect(m.infoVisible == !showing)
            if m.infoVisible { #expect(m.infoItem == item) }
            #expect(m.grid == original && m.current == first)
        }
    }

    @Test("VA4-10～17 隐藏项不参与放映和反选，已移除项不复活，退出选择清空隐藏项")
    func hiddenSelection() {
        let m = grid(6)
        let all = m.itemURLs
        m.changeVisiblePicks(Set(all.prefix(3)))
        m.items = Array(m.allItems.dropFirst(2))
        #expect(m.grid.selection == [all[2]])
        #expect(m.hiddenPicks == Set(all.prefix(2)))
        #expect(m.presentationPlan().list.map(\.url) == [all[2]])
        m.changeVisiblePicks(Set(m.itemURLs), invert: true)
        #expect(m.selectionCount == 3)
        m.allItems.removeFirst()
        m.items = m.allItems
        #expect(m.grid.selection == Set([all[1]] + all.suffix(3)))
        m.items = Array(m.allItems.suffix(1))
        #expect(m.hiddenPicks.count == 3)
        #expect(m.handleEscapeInGrid())
        m.items = m.allItems
        #expect(!m.isPicking && m.hiddenPicks.isEmpty && m.grid.selection.isEmpty)
    }

    @Test("VA4-13、14、22 临时预览和放映结束恢复目录、照片勾选及焦点，相框只取得媒体")
    func previewSelection() async throws {
        let root = try GridFolderFixture.make(subfolders: ["1 初选"], photos: ["aurora.jpg", "IMG_2034.jpg"])
        defer { GridFolderFixture.cleanup(root) }
        let m = grid(0)
        m.open(root, asFolder: true)
        await m.scanTask?.value
        m.setViewMode(.grid, remember: false)
        m.beginPicking()
        let folder = try #require(m.subfolders.first?.url)
        m.gridClick(folder, command: true, shift: false)
        #expect(!m.canStartPresentation && m.selectedItems.isEmpty)
        m.selectAllInGrid()
        #expect(m.grid.selection.contains(folder))
        #expect(m.selectedItems.count == 2)
        let preview = try #require(m.items.last)
        m.moveGridFocus(.single(preview.url))
        let old = m.grid
        m.openFromGrid(preview.url)
        #expect(!m.isGrid && m.previewSelection == old)
        m.backToOverview()
        #expect(m.grid == old && m.isPicking && m.previewSelection == nil)
        m.cancelVisibleSelection()
        #expect(m.grid.selection == [folder])
        m.endPicking()
        #expect(m.grid.selection.isEmpty && !m.isPicking)
    }
}
