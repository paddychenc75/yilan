import AppKit
import Foundation
import Testing
@testable import Yilan

@Suite("图标视图：信息条、顶部栏、升级提示")
struct GridChromeTests {
    @Test("信息条变窄时让位顺序：尺寸 → 大小和格式；没有星，滑块始终在（v0.8 SP-33）")
    func barGivesWay() {
        func plan(_ width: CGFloat) -> GridBarLayout {
            GridBarLayout.decide(width: width, left: 120, dims: 80, trailing: 90)
        }
        let wide = plan(860)
        #expect(wide.showDims && wide.showTrailing)
        var seen: [String] = []
        for width in stride(from: CGFloat(860), through: 100, by: -10) {
            let p = plan(width)
            let state = "\(p.showDims)\(p.showTrailing)"
            if seen.last != state { seen.append(state) }
            // 尺寸在的时候「大小 · 格式」一定在
            if p.showDims { #expect(p.showTrailing) }
        }
        #expect(seen == ["truetrue", "falsetrue", "falsefalse"])
    }

    @Test("文件名至少留 90（名字比 90 短时按名字本身的宽度），右边放不下才让位（SP-33）")
    func barKeepsName() {
        // 右边一组全显示时宽 fixedRight + 80 + 90 + 16 + 14
        let full = GridBarLayout.fixedRight + 80 + 90 + 16 + GridBarLayout.gap
        #expect(GridBarLayout.decide(width: 90 + GridBarLayout.gap + full, left: 300, dims: 80, trailing: 90).showDims)
        #expect(!GridBarLayout.decide(width: 89 + GridBarLayout.gap + full, left: 300, dims: 80, trailing: 90).showDims)
    }

    @Test("视频、多选（没有尺寸）时只看「大小 · 格式」")
    func barWithoutDims() {
        let p = GridBarLayout.decide(width: 420, left: 120, dims: nil, trailing: 90)
        #expect(p.showTrailing && !p.showDims)
    }

    @Test("顶部栏：有视图切换时标题往右让（spec TB-03）")
    func leftEdge() {
        var w = TopBarWidths()
        #expect(TopBarTier.titleLeft(w) == 132)
        w.viewSwitch = 72
        // 132 + 72 + 12 = 216（SB-195）
        #expect(TopBarTier.titleLeft(w) == 216)
    }

    @Test("计数很长放不下时多一档：只显示数量部分（spec TB-04）")
    func counterShort() {
        var w = TopBarWidths(filterFull: 130, filterCount: 116, filterIcon: 74, zoom: 68, counter: 270, tools: 106, toolsCompact: 68, identity: 120)
        w.viewSwitch = 40
        w.counterShort = 64
        let narrow = TopBarTier.choose(width: 640, widths: w, hasZoom: false)
        #expect(narrow.counterShort)
        #expect(narrow.fits(width: 640, widths: w, hasZoom: false))
        let wide = TopBarTier.choose(width: 1280, widths: w, hasZoom: false)
        #expect(!wide.counterShort)
    }

    @Test("「0.5 的新变化」只在从低于 0.5 的版本升级后出现一次；全新安装不出现（spec T5-01）")
    @MainActor
    func whatsNew() {
        #expect(AppSettings.showsWhatsNew05(previous: "0.3.2", current: "0.5.0", upgradedFromV02: false))
        #expect(AppSettings.showsWhatsNew05(previous: "0.4.9", current: "0.5.1", upgradedFromV02: false))
        #expect(!AppSettings.showsWhatsNew05(previous: "0.5.0", current: "0.5.1", upgradedFromV02: false))
        #expect(!AppSettings.showsWhatsNew05(previous: nil, current: "0.5.0", upgradedFromV02: false))     // 全新安装
        #expect(AppSettings.showsWhatsNew05(previous: nil, current: "0.5.0", upgradedFromV02: true))       // 从 0.2 来
        #expect(!AppSettings.showsWhatsNew05(previous: "0.3.2", current: "0.3.2", upgradedFromV02: false)) // 还没到 0.5
        #expect(AppSettings.showsWhatsNew05(previous: "0.3.2", current: "0.10.0", upgradedFromV02: false))
    }

    @Test("汇总文字：只有一种类型时只写那一种（spec V1-11）")
    func summary() {
        func item(_ name: String, _ format: MediaFormat, _ size: Int64) -> MediaItem {
            MediaItem(url: URL(fileURLWithPath: "/tmp/\(name)"), format: format, fileSize: size, modificationDate: .now)
        }
        let photos = GridSummary([item("a.jpg", .standard, 1000), item("b.arw", .raw, 2000)])
        #expect(photos.count == 2 && photos.images == 2 && photos.videos == 0 && photos.bytes == 3000)
        #expect(!photos.composition.contains("·"))
        let mixed = GridSummary([item("a.jpg", .standard, 1), item("c.mov", .video, 1)])
        #expect(mixed.composition.contains("·"))
    }

    @Test("多选时底栏右边写「合计 X」（UI-T14），不再是「共 X」")
    func totalText() {
        let item = MediaItem(url: URL(fileURLWithPath: "/tmp/a.jpg"), format: .standard, fileSize: 1000, modificationDate: .now)
        let s = GridSummary([item, item])
        #expect(s.totalText == String(localized: "合计 \(s.sizeText)"))
        #expect(s.totalText.hasPrefix("合计") || !Locale.current.identifier.hasPrefix("zh"))
    }

    @Test("VA7：空目录与无可预览文件可区分，只有子目录时仍显示格子")
    @MainActor
    func emptyFolderCardContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("empty-card-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Tool.app"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("notes.txt"))
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        model.apply(try FolderScanner.open(root))
        #expect(model.subfolders.isEmpty && model.showsEmptyFolderCard)
        #expect(model.hasOtherFiles)
        #expect(model.pathMenuContent?.ancestors.first?.name != nil)
        try FileManager.default.removeItem(at: root.appendingPathComponent("notes.txt"))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Tool.app"))
        let refreshed = try FolderScanner.scanFolder(root)
        model.applySync(refreshed.items, subfolders: refreshed.subfolders, hasOtherFiles: refreshed.hasOtherFiles)
        #expect(!model.hasOtherFiles && model.showsEmptyFolderCard)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("02 仪式"), withIntermediateDirectories: true)
        model.apply(try FolderScanner.open(root))
        #expect(model.subfolders.map(\.name) == ["02 仪式"])
        #expect(!model.showsEmptyFolderCard && model.showsOnlySubfolders)
        #expect(NSImage(named: "VacantFolder") != nil)
    }

    @Test("VA4-02：空状态返回父级网格，保留视图偏好，网格里按 ⌘↑ 也只定位原目录", arguments: ViewMode.allCases)
    @MainActor
    func emptyFolderBack(_ mode: ViewMode) async throws {
        let parent = try GridFolderFixture.make(subfolders: ["1 初选"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(parent) }
        let child = parent.appendingPathComponent("2 精修", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        if mode == .grid { try Data("x".utf8).write(to: child.appendingPathComponent("notes.txt")) }
        let settings = T5.settings()
        settings.openFolderView = .last
        settings.lastViewMode = mode
        let model = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
        model.open(child, asFolder: true)
        await model.scanTask?.value
        #expect(model.showsEmptyFolderCard && model.viewMode == mode)
        model.returnFromEmptyFolder()
        model.returnFromEmptyFolder()   // 重复点按仍然只回一层
        await model.scanTask?.value
        let target = try #require(model.subfolders.first { $0.name == "2 精修" })
        #expect(model.isGrid && model.items.count == 1 && model.current == nil)
        #expect(model.grid == GridSelectionState(focus: target.url))
        #expect(model.gridScrollRequest?.url == target.url)
        #expect(settings.viewModeForFolder == mode)

        #expect(model.handleKey(try GridFolderFixture.key(KeyCode.space, [], " ")))
        await model.scanTask?.value
        #expect(model.grid == GridSelectionState(focus: target.url))
        #expect(model.handleKey(try GridFolderFixture.key(KeyCode.returnKey, [], "\r")))
        await model.scanTask?.value
        #expect(model.showsEmptyFolderCard && model.folderURL == target.url)
        model.returnFromEmptyFolder()
        await model.scanTask?.value
        #expect(model.grid == GridSelectionState(focus: target.url))
        #expect(model.handleKey(try GridFolderFixture.key(KeyCode.down, .command)))
        await model.scanTask?.value
        #expect(model.showsEmptyFolderCard && model.folderURL == target.url)
        #expect(model.handleKey(try GridFolderFixture.key(KeyCode.up, .command)))
        await model.scanTask?.value
        #expect(model.grid == GridSelectionState(focus: target.url))
        #expect(model.gridScrollRequest?.url == target.url)
        #expect(model.focusedFolderToEnter?.url == target.url)
    }

    @Test("VA4-02：原目录消失、取消选择或混选中取消该目录后，回车和 ⌘↓ 不误进目录")
    @MainActor
    func emptyFolderReturnFocusExpires() async throws {
        let parent = try GridFolderFixture.make(subfolders: ["2 精修"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(parent) }
        let child = parent.appendingPathComponent("1 初选", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let model = try GridFolderFixture.model(child)
        let keys = [try GridFolderFixture.key(KeyCode.returnKey, [], "\r"),
                    try GridFolderFixture.key(KeyCode.down, .command)]
        @MainActor func checkNoOpen() async {
            let previous = model.grid
            for key in keys {
                #expect(model.handleKey(key))
                await model.scanTask?.value
                #expect(model.isGrid && model.grid == previous)
                #expect(model.folderURL?.standardizedFileURL.path == parent.standardizedFileURL.path)
            }
        }
        model.returnFromEmptyFolder()
        await model.scanTask?.value
        let target = try #require(model.focusedFolderToEnter)
        let photo = try #require(model.items.first?.url)
        model.gridClick(target.url, command: false, shift: false)
        model.deselectAllInGrid()
        #expect(model.grid == GridSelectionState(focus: target.url))
        await checkNoOpen()
        model.gridClick(target.url, command: false, shift: false)
        model.gridClick(photo, command: true, shift: false)
        model.gridClick(target.url, command: true, shift: false)
        #expect(model.grid.selection == [photo] && model.grid.focus == target.url)
        await checkNoOpen()

        model.enterFolder(target)
        await model.scanTask?.value
        model.returnFromEmptyFolder()
        await model.scanTask?.value
        #expect(model.focusedFolderToEnter?.url == target.url)
        let neighbor = try #require(model.subfolders.first { $0.url != target.url })
        model.syncSubfolders([neighbor])
        #expect(model.grid.selection.isEmpty && model.grid.focus == neighbor.url)
        await checkNoOpen()
    }

    @Test("VA4-02：返回时父级不显示原目录，保留空选区")
    @MainActor
    func emptyFolderBackWithoutTile() async throws {
        let parent = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(parent) }
        let hidden = parent.appendingPathComponent(".hidden", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        let model = try GridFolderFixture.model(hidden)
        model.returnFromEmptyFolder()
        await model.scanTask?.value
        #expect(model.isGrid && model.items.count == 1 && model.subfolders.isEmpty)
        #expect(model.grid == .empty && model.current == nil && model.gridScrollRequest == nil)
    }

    @Test("选中的格子只有一圈外框，文件名变亮、中等粗细；格子本身没有底色（UI-70、UI-74）")
    @MainActor
    func selectedTileLook() throws {
        let cell = GridCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let metrics = GridMetrics(size: .default, width: 1280)
        let item = MediaItem(url: URL(fileURLWithPath: "/tmp/g/a.jpg"), format: .standard, fileSize: 1, modificationDate: .now)
        cell.configure(item: item, metrics: metrics, selected: false, rating: 0, dimmed: false)
        #expect(!cell.showsSelectionRing)
        cell.configure(item: item, metrics: metrics, selected: true, rating: 3, dimmed: false)
        #expect(cell.showsSelectionRing)
        let layers = cell.layer?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
        let ring = try #require(layers.first { $0.lineWidth == Look.tileSelected.ringWidth && !$0.isHidden })
        #expect(ring.strokeColor == NSColor(YilanColor.selectionRing).cgColor)
        cell.setThumbnailHidden(true)
        cell.layoutSubtreeIfNeeded()
        #expect(ring.isHidden)
        cell.setThumbnailHidden(false)
        #expect(!ring.isHidden)
        #expect(cell.tileBackgroundIsClear)
        #expect(GridCellView.nameFont(selected: true).pointSize == 12)
        #expect(GridCellView.nameFont(selected: false).pointSize == 12)
        #expect(GridCellView.nameFont(selected: true) != GridCellView.nameFont(selected: false))
    }
}
