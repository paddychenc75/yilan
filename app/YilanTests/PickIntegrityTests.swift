import AppKit
import Foundation
import Testing
@testable import Yilan

/// 0.9 发版前审核第 2、3、9、16、17 条：信息卡指着谁就删谁；没勾过的不会变成已勾，勾过的不会悄悄丢掉或回来。
/// 都一直走到“删除时会删哪几张”
@MainActor
@Suite("VA4、VA5-17：勾选不乱、删除对象和看到的一致", .serialized)
struct PickIntegrityTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"]

    private func make(folders: [String] = []) throws -> (BrowserModel, URL) {
        let root = try GridFolderFixture.make(subfolders: folders, photos: photos)
        let m = try GridFolderFixture.model(root)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        return (m, root)
    }

    private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem {
        try #require(m.allItems.first { $0.name == name })
    }

    /// 像用户那样逐张点选
    private func pick(_ m: BrowserModel, _ names: [String]) throws {
        m.beginPicking()
        for name in names { m.gridClick(try item(m, name).url, command: true, shift: false) }
    }

    /// 按 ⌫ 会移走哪几张（多张时停在确认框，不真删）
    private func wouldDelete(_ m: BrowserModel) async throws -> Set<String> {
        m.settings.confirmBeforeDelete = true
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete)))
        _ = await T5.waitFor { m.pendingDelete != nil || m.pendingBatchDelete != nil }
        defer { if m.pendingDelete != nil { m.cancelDelete() } else { m.cancelBatchDelete() } }
        if let one = m.pendingDelete { return [one.name] }
        return Set(try #require(m.pendingBatchDelete).plan.units.map(\.shown.name))
    }

    private func rename(_ m: BrowserModel, _ root: URL, _ from: String, _ to: String) throws {
        try FileManager.default.moveItem(at: root.appendingPathComponent(from), to: root.appendingPathComponent(to))
        m.applySync(try FolderScanner.open(root).items)
    }

    // MARK: 第 2 条

    @Test("选中甲、卡片显示乙：⌫ 确认框写乙，删掉乙，甲还在、仍选中", arguments: [true, false])
    func deletesInspected(confirm: Bool) async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        m.settings.confirmBeforeDelete = confirm
        let first = try item(m, "aurora.jpg"), second = try item(m, "IMG_2034.jpg")
        m.setGridSelection(.single(first.url))
        m.performGridContextAction(.toggleInfo, target: second, selection: [first.url])
        try #require(m.infoItem == second && m.current == first)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete)))
        if confirm {
            #expect(m.pendingDelete == second && m.current == first)
            m.confirmDelete()
        }
        try #require(await T5.waitFor { !m.allItems.contains(second) && !m.trashBusy })
        #expect(!FileManager.default.fileExists(atPath: second.url.path))
        #expect(FileManager.default.fileExists(atPath: first.url.path))
        #expect(m.current == first && m.grid.selection == [first.url] && m.infoItem == first)
        // 卡片回到甲以后，⌫ 又是甲
        #expect(try await wouldDelete(m) == ["aurora.jpg"])
    }

    @Test("勾着多张、卡片显示另一张：⌫ 只删卡片上那张，勾选一张不少；关掉卡片后 ⌫ 才是整批")
    func deletesInspectedWhilePicking() async throws {
        let (m, root) = try make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        let picked = ["aurora.jpg", "IMG_2052.jpg"]
        try pick(m, picked)
        m.gridClick(try #require(m.subfolders.first).url, command: true, shift: false)
        let before = m.grid
        let other = try item(m, "IMG_2034.jpg")
        m.performGridContextAction(.toggleInfo, target: other, selection: before.selection)
        m.settings.confirmBeforeDelete = true
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete)))
        #expect(m.pendingDelete == other && m.pendingBatchDelete == nil && m.grid == before)
        // 第 16 条：勾着的文件夹和这一次删除无关，不写“跳过”
        #expect(m.pendingDeleteNote == nil)
        m.confirmDelete()
        try #require(await T5.waitFor { !m.allItems.contains(other) && !m.trashBusy })
        #expect(m.grid.selection == before.selection && m.isPicking)
        #expect(try await wouldDelete(m) == Set(picked))
        m.performGridContextAction(.toggleInfo, target: try item(m, "harbor_night.png"), selection: before.selection)
        m.setInfoVisible(false)
        #expect(try await wouldDelete(m) == Set(picked))
    }

    @Test("⌘C、⌥1 和菜单栏的拷贝、移到废纸篓也作用在卡片那张；右键已选的照片仍是整批")
    func otherKeysFollowCard() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        let target = root.deletingLastPathComponent().appendingPathComponent("精选", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var favorite = FavoriteFolder(path: target.path)
        favorite.mode = .copy
        m.settings.favoriteFolders = [favorite]
        let picked = ["aurora.jpg", "IMG_2052.jpg"]
        try pick(m, picked)
        let before = m.grid
        let other = try item(m, "IMG_2034.jpg")
        m.performGridContextAction(.toggleInfo, target: other, selection: before.selection)
        let copied = { AppPasteboard.shared.pasteboardItems?.compactMap { $0.string(forType: .string) } ?? [] }
        #expect(m.handleKey(try GridFolderFixture.key(8, .command, "c")))
        #expect(copied() == [other.url.path])
        AppPasteboard.shared.clearContents()
        #expect(m.copyMenuTitle == String(localized: "拷贝", comment: "菜单：把文件拷贝到剪贴板") && m.canCopyFromMenu)
        m.copyFromMenu()
        #expect(copied() == [other.url.path])
        #expect(m.fileMenu(.menuBarFile).first { $0.action == .trash }?.title == String(localized: "移到废纸篓"))
        m.settings.confirmBeforeDelete = true
        m.performFromMenuBar(.trash)
        #expect(m.pendingDelete == other && m.pendingBatchDelete == nil)
        m.cancelDelete()
        #expect(m.handleKey(try GridFolderFixture.key(18, .option, "1")))
        try #require(await T5.waitFor { !m.favoriteSending && !m.batchRunning && !m.trashBusy
            && ((try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []).isEmpty == false })
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path) == ["IMG_2034.jpg"])
        #expect(m.grid == before)
        m.performGridContextAction(.trash, target: try item(m, "aurora.jpg"), selection: before.selection)
        try #require(await T5.waitFor { m.pendingBatchDelete != nil })
        #expect(Set(try #require(m.pendingBatchDelete).plan.units.map(\.shown.name)) == Set(picked))
        m.cancelBatchDelete()
    }

    @Test("菜单栏的评星、标签、拷贝文件路径也作用在卡片那张；勾选不动，关掉卡片后仍是整批", arguments: [["aurora.jpg"], ["aurora.jpg", "IMG_2052.jpg"]])
    func menuBarFollowsCard(_ picked: [String]) async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        let other = try item(m, "IMG_2034.jpg")
        if picked.count > 1 { try pick(m, picked) } else { m.gridClick(try item(m, picked[0]).url, command: false, shift: false) }
        let before = m.grid
        let chosen = try picked.map { try item(m, $0) }
        // 选中的先打上红色：菜单里的勾要看卡片那张，不看它们
        m.performFromMenuBar(.tag(.color(.red)))
        try #require(await T5.waitFor { !m.tagWriteBusy && chosen.allSatisfy { !m.displayedTags(for: $0).isEmpty } })
        m.performGridContextAction(.toggleInfo, target: other, selection: before.selection)
        try #require(m.inspectedItem == other)
        func row(_ action: FileAction) -> FileMenuItem? {
            m.fileMenu(.menuBarFile).lazy.flatMap { entry -> [FileMenuItem] in
                if case .submenu(let rows) = entry.kind { return rows }
                return [entry]
            }.first { $0.action == action }
        }
        #expect(row(.tag(.color(.red)))?.mark == TagDotState.Mark.none && row(.tag(.color(.red)))?.enabled == true)
        #expect(row(.copyPath)?.title == String(localized: "拷贝文件路径") && row(.copyPath)?.enabled == true)

        m.performFromMenuBar(.rate(4))
        await m.flushRatingWrites()
        #expect(m.displayRating(for: other) == 4 && chosen.allSatisfy { (m.displayRating(for: $0) ?? 0) == 0 })
        m.performFromMenuBar(.tag(.color(.blue)))
        try #require(await T5.waitFor { !m.tagWriteBusy && !m.displayedTags(for: other).isEmpty })
        #expect(chosen.allSatisfy { m.displayedTags(for: $0).map(\.key) == [.color(.red)] })
        m.performFromMenuBar(.tagsPanel)
        #expect(m.tagsPanelOpen && m.gridTagsPanel?.target == other)
        m.closeTagsPanel()
        m.performFromMenuBar(.clearTags)
        try #require(await T5.waitFor { !m.tagWriteBusy && m.displayedTags(for: other).isEmpty })
        #expect(chosen.allSatisfy { !m.displayedTags(for: $0).isEmpty })
        AppPasteboard.shared.clearContents()
        m.performFromMenuBar(.copyPath)
        #expect(AppPasteboard.shared.string(forType: .string) == other.url.path)
        AppPasteboard.shared.clearContents()
        #expect(m.handleKey(try GridFolderFixture.key(8, [.command, .option], "c")))
        #expect(AppPasteboard.shared.string(forType: .string) == other.url.path)
        #expect(m.grid == before && m.inspectedItem == other)

        m.setInfoVisible(false)
        AppPasteboard.shared.clearContents()
        m.performFromMenuBar(.copyPath)
        #expect(Set(AppPasteboard.shared.string(forType: .string)?.components(separatedBy: "\n") ?? []) == Set(chosen.map(\.url.path)))
        m.performFromMenuBar(.rate(2))
        await m.flushRatingWrites()
        #expect(chosen.allSatisfy { m.displayRating(for: $0) == 2 } && m.displayRating(for: other) == 4)
    }

    @Test("移动、复制、访达、打开方式、共享、壁纸、拷贝文件名也看卡片那张；“用所选项新建文件夹”仍是所选的", arguments: [["aurora.jpg"], ["aurora.jpg", "IMG_2052.jpg"]])
    func menuBarHandsOffCard(_ picked: [String]) async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        let hand = try #require(m.handOff as? FakeFileHandOff)
        hand.chosen = FakeFileHandOff.editor
        try pick(m, picked)
        let before = m.grid
        // 菜单栏的“打开方式”会记住上次的结果，先按整批问一遍
        _ = m.menuBarOpenWithItems()
        let other = try item(m, "IMG_2034.jpg")
        m.performGridContextAction(.toggleInfo, target: other, selection: before.selection)
        try #require(m.inspectedItem == other)
        let menu = m.fileMenu(.menuBarFile)
        for action in [FileAction.reveal, .share, .setWallpaper, .moveTo, .copyTo, .copyFileNames, .trash] {
            #expect(menu.first { $0.action == action }?.enabled == true, "\(action)")
        }
        #expect(m.grid == before && m.inspectedItem == other && m.selectionCount == picked.count)

        m.performFromMenuBar(.reveal)
        #expect(hand.revealed == [[other.url]])
        m.performFromMenuBar(.share)
        #expect(hand.shared.map(\.urls) == [[other.url]])
        let app = try #require(m.menuBarOpenWithItems().first { $0.action != nil }?.action)
        m.performFromMenuBar(app)
        m.performFromMenuBar(.openWithOther)
        #expect(hand.opened.map(\.urls) == [[other.url], [other.url]])
        AppPasteboard.shared.clearContents()
        m.performFromMenuBar(.copyFileNames)
        #expect(AppPasteboard.shared.string(forType: .string) == "IMG_2034")
        m.performFromMenuBar(.setWallpaper)
        #expect(m.settingWallpaperURL == other.url)
        try #require(await T5.waitFor { m.settingWallpaperURL == nil })

        let dest = root.deletingLastPathComponent().appendingPathComponent("\(root.lastPathComponent)-别处", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dest) }
        var counts: [Int] = []
        m.transferFolderChooser = { _, count in counts.append(count); return dest }
        m.performFromMenuBar(.copyTo)
        try #require(await T5.waitFor { !m.batchRunning && !m.trashBusy && FileManager.default.fileExists(atPath: dest.appendingPathComponent(other.name).path) })
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path) == [other.name])
        try FileManager.default.removeItem(at: dest.appendingPathComponent(other.name))
        #expect(m.grid == before && m.inspectedItem == other)
        m.performFromMenuBar(.newFolderWithSelection)
        try #require(await T5.waitFor { m.folderDialog != nil })
        guard case .withSelection(_, let count, let targets) = try #require(m.folderDialog).kind else { Issue.record("应是用所选项新建"); return }
        #expect(count == picked.count && Set(targets.map(\.name)) == Set(picked))
        m.folderDialog = nil
        m.performFromMenuBar(.moveTo)
        try #require(await T5.waitFor { !m.batchRunning && !m.allItems.contains(other) })
        #expect(counts == [1, 1] && m.grid.selection == before.selection)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path) == [other.name])
    }

    @Test("只勾了甲（RAW + JPEG）、卡片显示乙：“只删除 RAW / JPEG”写的、删的都是乙，撤销后甲仍勾着", arguments: [PairPart.raw, .shownImage])
    func trashOnlyFollowsCard(_ part: PairPart) async throws {
        let dir = try pairTmpFolder("card-only", ["A.ARW", "A.JPG", "B.ARW", "B.JPG", "C.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = pairSettings()
        settings.confirmBeforeDelete = true
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam, "B.JPG": pcCam, "B.ARW": pcCam]), settings: settings, grid: true)
        try pick(m, ["A.JPG"])
        let before = m.grid
        // 卡片显示没有配对的那张时没有这一项，不能拿甲的来顶
        m.performGridContextAction(.toggleInfo, target: try item(m, "C.jpg"), selection: before.selection)
        #expect(!m.fileMenu(.menuBarFile).contains { $0.action == .trashOnly(part) })
        m.performFromMenuBar(.trashOnly(part))
        try await Task.sleep(for: .milliseconds(100))
        #expect(m.pendingDelete == nil && !m.trashBusy)
        m.performGridContextAction(.toggleInfo, target: try item(m, "B.JPG"), selection: before.selection)
        #expect(m.fileMenu(.menuBarFile).first { $0.action == .trashOnly(part) }?.enabled == true)
        m.performFromMenuBar(.trashOnly(part))
        try #require(await T5.waitFor { m.pendingDelete != nil })
        let gone = part == .raw ? "B.ARW" : "B.JPG"
        #expect(m.pendingDelete?.name == gone && m.grid == before)
        m.confirmDelete()
        try #require(await T5.waitFor { !m.trashBusy && m.toast != nil })
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: dir.path)) == Set(["A.ARW", "A.JPG", "B.ARW", "B.JPG", "C.jpg"]).subtracting([gone]))
        #expect(m.grid.selection == before.selection)
        await m.undoLast()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 5)
        #expect(m.isPicking && m.grid.selection == before.selection && m.grid.focus?.lastPathComponent == "B.JPG")
    }

    @Test("卡片显示一张 RAW：导出为 JPEG 可用并导出它，勾着的 JPEG 不挡；⇧⌘E 一样")
    func exportFollowsCard() async throws {
        let dir = try pairTmpFolder("card-export", ["A.jpg", "B.ARW"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader([:]), grid: true)
        try pick(m, ["A.jpg"])
        #expect(m.fileMenu(.menuBarFile).first { $0.action == .exportJPEG }?.enabled == false)
        let raw = try item(m, "B.ARW")
        for key in [false, true] {
            if m.infoVisible { m.setInfoVisible(false) }
            m.performGridContextAction(.toggleInfo, target: raw, selection: m.grid.selection)
            #expect(m.fileMenu(.menuBarFile).first { $0.action == .exportJPEG }?.enabled == true)
            if key { #expect(m.handleKey(try GridFolderFixture.key(14, [.command, .shift], "e"))) } else { m.performFromMenuBar(.exportJPEG) }
            #expect(m.exportingURL == raw.url)
            // 假的 RAW 解不开，只看导的是哪一张
            try #require(await T5.waitFor { m.exportingURL == nil })
        }
        #expect(m.grid.selection.map(\.lastPathComponent) == ["A.jpg"])
    }

    // MARK: 撤销后的勾选（PR-311）

    enum Way: CaseIterable { case delete, favorite, drag }

    private func remove(_ m: BrowserModel, _ item: MediaItem, _ way: Way, _ root: URL) async throws {
        let dest = root.appendingPathComponent("交付", isDirectory: true)
        switch way {
        case .delete:
            m.settings.confirmBeforeDelete = false
            #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete)))
        case .favorite:
            var favorite = FavoriteFolder(path: dest.path)
            favorite.mode = .move
            m.settings.favoriteFolders = [favorite]
            #expect(m.handleKey(try GridFolderFixture.key(18, .option, "1")))
        case .drag:
            m.dropPhotos(m.gridDragItems(for: item).map(\.url.path), to: dest, mode: .move)
        }
        try #require(await T5.waitFor { !m.batchRunning && !m.trashBusy && !m.favoriteSending && !m.allItems.contains(item) })
    }

    @Test("选片时删掉、移走、拖走没勾的那张再撤销：原来的勾选一张不少，它不被勾上，只是焦点", arguments: Way.allCases, [["aurora.jpg"], ["aurora.jpg", "harbor_night.png", "IMG_2052.jpg"]])
    func undoKeepsPicks(_ way: Way, _ picked: [String]) async throws {
        let (m, root) = try make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        try pick(m, picked)
        let before = m.grid.selection
        let other = try item(m, "IMG_2034.jpg")
        m.performGridContextAction(.toggleInfo, target: other, selection: before)
        try await remove(m, other, way, root)
        #expect(m.grid.selection == before)
        await m.undoLast()
        try #require(m.allItems.contains { $0.url == other.url })
        #expect(m.isPicking && m.grid.selection == before && m.grid.focus == other.url)
        #expect(try await wouldDelete(m) == Set(picked))
    }

    @Test("勾着的删掉、移走再撤销，照旧勾回来；不在选片时撤销仍只选中放回的那张", arguments: Way.allCases)
    func undoRestoresPicks(_ way: Way) async throws {
        let (m, root) = try make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        let one = try item(m, "aurora.jpg")
        try pick(m, ["aurora.jpg"])
        try await remove(m, one, way, root)
        await m.undoLast()
        #expect(m.isPicking && m.grid.selection == [one.url])
        m.endPicking()
        m.gridClick(one.url, command: false, shift: false)
        try await remove(m, one, way, root)
        await m.undoLast()
        #expect(!m.isPicking && m.grid.selection == [one.url])
    }

    @Test("进大图删掉、移走一张勾着的，回网格再撤销：它勾回来，别的勾选不变；没勾的仍不勾", arguments: [Way.delete, .favorite], [["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"], ["IMG_2034.jpg"], ["aurora.jpg", "IMG_2052.jpg"]])
    func undoAfterPreview(_ way: Way, _ picked: [String]) async throws {
        let (m, root) = try make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        try pick(m, picked)
        let before = m.grid.selection
        let one = try item(m, "IMG_2034.jpg")
        m.openFromGrid(one.url)
        try #require(!m.isGrid && m.current == one)
        try await remove(m, one, way, root)
        m.setViewMode(.grid, remember: false)
        #expect(m.isPicking && m.grid.selection == before.subtracting([one.url]))
        await m.undoLast()
        #expect(m.isPicking && m.grid.selection == before && m.grid.focus == one.url)
        #expect(try await wouldDelete(m) == Set(picked))
    }

    @Test("批量删掉勾着的再撤销，照旧全部勾回来")
    func undoBatch() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        try pick(m, ["aurora.jpg", "IMG_2034.jpg"])
        let before = m.grid.selection
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete)))
        try #require(await T5.waitFor { m.pendingBatchDelete != nil })
        m.confirmBatchDelete()
        try #require(await T5.waitFor { !m.batchRunning && !m.trashBusy && m.allItems.count == 3 })
        await m.undoLast()
        #expect(m.isPicking && m.grid.selection == before)
    }

    // MARK: 选片时拖动（X8-01）

    @Test("选片时拖没勾的只拖它，移走以后勾选一张不少；拖已勾的仍是整批", arguments: [["aurora.jpg"], ["aurora.jpg", "IMG_2052.jpg"]])
    func dragUnpicked(_ picked: [String]) async throws {
        let (m, root) = try make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        try pick(m, picked)
        let before = m.grid
        let other = try item(m, "IMG_2034.jpg")
        #expect(m.gridDragItems(for: other) == [other] && m.grid == before)
        #expect(Set(m.gridDragItems(for: try item(m, "aurora.jpg")).map(\.name)) == Set(picked) && m.grid == before)
        let dest = root.appendingPathComponent("交付", isDirectory: true)
        m.dropPhotos([other.url.path], to: dest, mode: .copy)
        try #require(await T5.waitFor { !m.batchRunning && FileManager.default.fileExists(atPath: dest.appendingPathComponent(other.name).path) })
        try #require(await T5.waitFor { m.toast != nil })
        #expect(m.grid.selection == before.selection)
        try FileManager.default.removeItem(at: dest.appendingPathComponent(other.name))
        m.dropPhotos([other.url.path], to: dest, mode: .move)
        try #require(await T5.waitFor { !m.batchRunning && !m.allItems.contains(other) })
        #expect(m.isPicking && m.grid.selection == before.selection)
        #expect(try await wouldDelete(m) == Set(picked))
        // 拖走已勾的：照旧什么都不选（GF-115）
        m.dropPhotos(try picked.map { try item(m, $0).url.path }, to: dest, mode: .move)
        try #require(await T5.waitFor { !m.batchRunning && !m.allItems.contains { picked.contains($0.name) } })
        #expect(m.grid.selection.isEmpty)
    }

    @Test("不在选片时拖没选中的，仍先改为只选中它")
    func dragOutsidePicking() throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        m.gridClick(try item(m, "aurora.jpg").url, command: false, shift: false)
        try #require(!m.isPicking)
        let other = try item(m, "IMG_2034.jpg")
        #expect(m.gridDragItems(for: other) == [other] && m.grid.selection == [other.url])
    }

    // MARK: 第 3 条

    @Test("勾三张后从访达打开同一文件夹的另一张，回网格仍是那三张；再勾一张后删四张，不含只看过的那张")
    func openFromFinder() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        let picked = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"]
        try pick(m, picked)
        m.open(try item(m, "IMG_2052.jpg").url)
        await m.scanTask?.value
        #expect(!m.isGrid && m.current?.name == "IMG_2052.jpg")
        m.toggleViewMode()
        #expect(m.isPicking && Set(m.selectedItems.map(\.name)) == Set(picked))
        #expect(try await wouldDelete(m) == Set(picked))
        m.gridClick(try item(m, "river.mp4").url, command: true, shift: false)
        #expect(try await wouldDelete(m) == Set(picked + ["river.mp4"]))
    }

    @Test("选片时在网格里重新打开同一个文件夹：勾选不变，不多出打开的那一张")
    func reopenFolderInGrid() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        m.settings.lastViewMode = .grid
        let picked = ["harbor_night.png", "IMG_2034.jpg"]
        for viewing in [false, true] {
            try pick(m, picked)
            if viewing { m.openFromGrid(try item(m, "IMG_2052.jpg").url) }
            m.open(root, asFolder: true)
            await m.scanTask?.value
            #expect(m.isGrid && m.isPicking && Set(m.selectedItems.map(\.name)) == Set(picked))
            #expect(m.previewSelection == nil)
            #expect(try await wouldDelete(m) == Set(picked))
        }
    }

    @Test("筛选藏起一张已勾的，进大图清除筛选再回来：当场就显示已勾，之后列表变化也不增减")
    func clearFilterWhileViewing() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        let picked = ["aurora.jpg", "IMG_2034.jpg", "river.mp4"]
        try pick(m, picked)
        m.setFilter(.images)
        #expect(m.hiddenPicks.count == 1 && m.selectionCount == 2)
        m.openFromGrid(try item(m, "IMG_2052.jpg").url)
        m.setFilter(.all)
        m.backToOverview()
        #expect(Set(m.selectedItems.map(\.name)) == Set(picked) && m.hiddenPicks.isEmpty)
        #expect(try await wouldDelete(m) == Set(picked))
        // 反过来：在大图里把已勾的筛掉，回来写成隐藏，不丢也不删到它；放开后照样在
        m.openFromGrid(try item(m, "IMG_2052.jpg").url)
        m.setFilter(.images)
        m.backToOverview()
        #expect(m.hiddenPicks == [try item(m, "river.mp4").url])
        #expect(try await wouldDelete(m) == ["aurora.jpg", "IMG_2034.jpg"])
        m.setFilter(.all)
        #expect(try await wouldDelete(m) == Set(picked))
        // 取消勾选以后，来回切换也不会自己回来
        m.gridClick(try item(m, "river.mp4").url, command: true, shift: false)
        m.openFromGrid(try item(m, "IMG_2052.jpg").url)
        m.setFilter(.images)
        m.setFilter(.all)
        m.backToOverview()
        #expect(try await wouldDelete(m) == ["aurora.jpg", "IMG_2034.jpg"])
    }

    @Test("不在选片时看一张再回来，开始选片后它不算已勾")
    func viewingIsNotPicking() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        m.openFromGrid(try item(m, "IMG_2052.jpg").url)
        m.backToOverview()
        try pick(m, ["aurora.jpg", "IMG_2034.jpg"])
        #expect(try await wouldDelete(m) == ["aurora.jpg", "IMG_2034.jpg"])
    }

    // MARK: 第 9 条

    @Test("勾三张照片放映，切到只看视频自动退出：回网格、放开筛选后三张都还勾着")
    func autoStopKeepsPicks() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        let picked = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"]
        try pick(m, picked)
        m.startPresentation()
        try #require(m.slideshow != nil && !m.isGrid)
        m.setFilter(.videos)
        #expect(m.slideshow == nil)
        m.backToOverview()
        #expect(m.isPicking && m.selectedItems.isEmpty && m.hiddenPicks.count == 3)
        m.setFilter(.all)
        #expect(try await wouldDelete(m) == Set(picked))
        // 放映中按 G 回网格走的也是自动退出
        m.startPresentation()
        m.toggleViewMode()
        #expect(m.slideshow == nil && Set(m.selectedItems.map(\.name)) == Set(picked))
    }

    // MARK: 第 17 条

    @Test("已勾的在访达里改名：藏着时、看大图时、放映时都还算已勾")
    func renamedPicksStay() async throws {
        let (m, root) = try make()
        defer { GridFolderFixture.cleanup(root) }
        try pick(m, ["aurora.jpg", "river.mp4"])
        m.setFilter(.images)
        try rename(m, root, "river.mp4", "a-river.mp4")
        #expect(m.hiddenPicks.map(\.lastPathComponent) == ["a-river.mp4"])
        m.setFilter(.all)
        #expect(try await wouldDelete(m) == ["aurora.jpg", "a-river.mp4"])
        m.openFromGrid(try item(m, "IMG_2052.jpg").url)
        try rename(m, root, "aurora.jpg", "b-aurora.jpg")
        m.backToOverview()
        #expect(try await wouldDelete(m) == ["b-aurora.jpg", "a-river.mp4"])
        m.startPresentation()
        try #require(m.slideshow != nil)
        try rename(m, root, "b-aurora.jpg", "c-aurora.jpg")
        m.stopSlideshow()
        #expect(try await wouldDelete(m) == ["c-aurora.jpg", "a-river.mp4"])
    }
}
