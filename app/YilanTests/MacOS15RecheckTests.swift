import AppKit
import Foundation
import Testing
@testable import Yilan

// 0.7.0 正式包在 macOS 15.6.1 上复查出的 5 处（2026-12-08）：
// 1. 图标视图点到留着复用的旧格子，选中了不在列表里的文件，按 G 进画廊一片空白、方向键无效
// 2. 图标视图空白处右键弹出全灰的单项菜单（同一个原因：旧格子接了右键）
// 3. 临时看着 RAW 时「只删除 RAW」，信息行少了像素尺寸
// 4. 图标视图撤销单张删除后选中没回到放回的那张（PR-311）
// 5. 点缩略图后缩略图栏重新居中，悬停提示还是原来那格的文件名

// MARK: - 工具

@MainActor
private func fakeItems(_ count: Int, folder: String) -> [MediaItem] {
    (0..<count).map { i in
        MediaItem(url: URL(fileURLWithPath: "/tmp/yilan-recheck-\(folder)/IMG_\(1000 + i).jpg"), format: .standard,
                  fileSize: 1000, modificationDate: Date(timeIntervalSince1970: 0))
    }
}

/// 和 GridCollection.Coordinator 一样：用 GridLayout 和 GridItem 的集合视图，数据可以换
@MainActor
private final class GridSource: NSObject, NSCollectionViewDataSource {
    var items: [MediaItem] = []
    let layout = GridLayout()

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let made = collectionView.makeItem(withIdentifier: GridItem.identifier, for: indexPath)
        if let item = made as? GridItem {
            item.cell.configure(item: items[indexPath.item], metrics: layout.metrics, selected: false, rating: 0, dimmed: false)
        }
        return made
    }
}

/// 格子里缩略图正中的点（格子父视图的坐标）
@MainActor
private func thumbCenter(of cell: GridCellView) -> NSPoint {
    let t = cell.thumbnailFrame
    return cell.convert(NSPoint(x: t.midX, y: t.midY), to: cell.superview)
}

// MARK: - 第 1、2 条

@Suite("macOS 15 复查：图标视图里留着复用的旧格子（第 1、2 条）", .serialized)
@MainActor
struct GridStaleCellTests {
    @Test("回网格等视口真正排好才定位，更新的请求或焦点能取消旧定位", arguments: ["current", "request", "focus"])
    func restoreAfterLayout(_ change: String) async {
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        let items = fakeItems(90, folder: "late-viewport")
        let target = items[60].url
        model.viewMode = .grid
        model.grid = .single(target)
        model.requestGridScroll(to: target)
        let grid = GridCollection(model: model, entries: GridEntries(folders: [], items: items), selection: [target],
                                  focus: target, ratings: [:], size: .default, viewport: CGSize(width: 1280, height: 800),
                                  scrollRequest: model.gridScrollRequest)
        let coordinator = grid.makeCoordinator()
        let view = GridCollectionNSView()
        view.collectionViewLayout = coordinator.layout
        view.register(GridItem.self, forItemWithIdentifier: GridItem.identifier)
        view.dataSource = coordinator
        let scroll = GridScrollView()
        scroll.documentView = view
        coordinator.attach(view, scroll: scroll)
        coordinator.update(grid)
        // 旧实现在下一个主队列回合重试一次，此时网格仍未挂进窗口。
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        if change == "request" { model.requestGridScroll(to: items[0].url) }
        if change == "focus" { model.grid = .single(items[1].url) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { coordinator.detach(); window.close() }
        window.contentView = scroll
        scroll.layoutSubtreeIfNeeded()
        let visible = scroll.contentView.bounds
        #expect(visible.height > 0)
        if change == "current" {
            let frame = coordinator.layout.frame(at: 60)
            #expect(visible.minY <= frame.minY && visible.maxY >= frame.maxY)
        } else {
            #expect(visible.minY == 0)
        }
    }

    @Test("藏起来的格子不接鼠标：hitTest 返回 nil；显示着的照常接")
    func hiddenCellIgnoresHits() throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let cell = GridCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        host.addSubview(cell)
        let metrics = GridMetrics(size: .default, width: 1280)
        cell.configure(item: fakeItems(1, folder: "one")[0], metrics: metrics, selected: false, rating: 0, dimmed: false)
        cell.frame.size = NSSize(width: metrics.cellWidth, height: 300)
        let p = thumbCenter(of: cell)
        #expect(cell.hitTest(p) === cell)
        cell.isHidden = true
        #expect(cell.hitTest(p) == nil)
    }

    @Test("真的集合视图：从 30 项换到 4 项后，在藏起来的旧格子原来的位置上点不到它们（以前点到的是上一个文件夹的文件）")
    func collectionViewStaleCells() throws {
        let source = GridSource()
        let view = GridCollectionNSView()
        view.collectionViewLayout = source.layout
        view.isSelectable = false
        view.register(GridItem.self, forItemWithIdentifier: GridItem.identifier)
        view.dataSource = source
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900))
        scroll.documentView = view
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 900), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        defer { window.close() }
        source.layout.metrics = GridMetrics(size: .default, width: 1280)

        let big = fakeItems(30, folder: "big")
        source.items = big
        source.layout.count = big.count
        view.reloadData()
        view.setFrameSize(source.layout.collectionViewContentSize)
        view.layoutSubtreeIfNeeded()
        let tenth = try #require((view.item(at: IndexPath(item: 9, section: 0)) as? GridItem)?.cell)
        let p = thumbCenter(of: tenth)
        #expect((view.hitTest(p) as? GridCellView)?.item == big[9])

        let small = fakeItems(4, folder: "small")
        source.items = small
        source.layout.count = small.count
        view.reloadData()
        view.setFrameSize(NSSize(width: 1280, height: 900))
        view.layoutSubtreeIfNeeded()
        // 集合视图把用不着的格子藏起来留着复用，旧文件还挂在上面（这就是出问题的前提，记下来作证据）
        let stale = view.subviews.compactMap { $0 as? GridCellView }.filter { $0.isHidden && $0.item.map { big.contains($0) } == true }
        print("旧格子：藏起来、还挂着上一个文件夹的文件的 \(stale.count) 个")
        #expect(!stale.isEmpty)
        // 在旧格子原来的位置上点，从集合视图往下找（和窗口分发鼠标事件同一条路）：要么落在空白上，
        // 要么（旧格子正好在第一行、和新的 4 格重叠）落在显示着的新格子上，绝不能落到上一个文件夹的文件
        for cell in stale {
            let at = view.convert(thumbCenter(of: cell), to: view.superview)
            let hit = view.hitTest(at) as? GridCellView
            #expect(hit.map { !$0.isHidden && $0.item.map(small.contains) == true } ?? true, "\(cell.item?.name ?? "")")
        }
    }

    @Test("点到不在列表里的文件：选中不变；选中里混进了不在列表里的文件时按 G，画廊显示第一张（SEL-04）")
    func foreignURLNeverBlanksGallery() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        model.setViewMode(.grid)
        model.deselectAllInGrid()
        let foreign = URL(fileURLWithPath: "/tmp/yilan-recheck-big/IMG_1009.jpg")
        model.gridClick(foreign, command: false, shift: false)
        #expect(model.grid.selection.isEmpty)
        // 万一已经混进来了（别的路径）：G 仍然有当前项，方向键能用
        let urls = model.itemURLs
        #expect(GridSelection.representative(.single(foreign), items: urls) == urls.first)
        model.setViewMode(.gallery)
        #expect(model.current == model.items.first)
        model.next()
        #expect(model.current == model.items[1])
    }
}

// MARK: - 第 3 条

@Suite("macOS 15 复查：看着 RAW 时只删除 RAW（第 3 条）", .serialized)
@MainActor
struct PeekTrashOnlyTests {
    @Test("看着 RAW 时只删除 RAW：大图换回 JPEG 的画面，信息行有 JPEG 的像素尺寸，不再是「正在看 RAW」")
    func trashRAWWhilePeeking() async throws {
        let dir = try pairTmpFolder("peek-trash-raw", [])
        defer { try? FileManager.default.removeItem(at: dir) }
        let sample = MetaFixtures.sample
        try FileManager.default.copyItem(at: sample.appendingPathComponent("IMG_2034.jpg"), to: dir.appendingPathComponent("A.JPG"))
        try FileManager.default.copyItem(at: sample.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent("A.ARW"))
        try FileManager.default.copyItem(at: sample.appendingPathComponent("IMG_2052.jpg"), to: dir.appendingPathComponent("B.jpg"))
        let settings = pairSettings()
        settings.confirmBeforeDelete = false
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings)
        #expect(await T5.waitFor { m.displayedItem?.name == "A.JPG" && m.displayed != nil })
        let jpeg = try #require(m.current)
        m.togglePeekOther()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        m.trashOnly(.raw)
        #expect(await T5.waitFor { m.toast != nil && !m.trashBusy })
        #expect(m.current == jpeg && m.grouping.group(for: jpeg) == nil)
        #expect(!m.peekingOther && m.stageItem == jpeg)
        // 信息行的像素尺寸、缩放控件看的都是「大图显示的就是这一张」
        #expect(m.displayedItem == jpeg && m.displayed != nil)
        #expect(m.displayedPixelSize == CGSize(width: 2400, height: 1800))
    }
}

// MARK: - 第 4 条

@Suite("macOS 15 复查：图标视图撤销单张删除（第 4 条，PR-311）", .serialized)
@MainActor
struct GridUndoSelectionTests {
    @Test("图标视图删掉一张、选中跳到下一张；⌘Z 后只选中放回的那张（和画廊视图一致）")
    func undoSelectsRestored() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        model.setViewMode(.grid)
        let victim = model.items[1]
        model.gridClick(victim.url, command: false, shift: false)
        await model.performDelete(victim)
        #expect(model.selectedItems.map(\.name) == ["IMG_2034.jpg"])   // V4-06：选中后面一张
        await model.undoDelete()
        #expect(model.items.count == 4)
        #expect(model.grid.selection == [victim.url] && model.grid.focus == victim.url)
        #expect(model.current?.url == victim.url)
    }
}

// MARK: - 第 5 条

@Suite("macOS 15 复查：缩略图栏重新居中后的悬停提示（第 5 条）")
struct StripTipGateTests {
    @Test("重新居中后先收起；鼠标原地（重新排版报的同一个位置）不恢复；真的移动了、或离开缩略图栏再回来才恢复")
    func gate() {
        var g = StripTipGate()
        g.mouseMoved(to: CGPoint(x: 300, y: 30))
        #expect(!g.hidden)
        g.stripRecentred()
        #expect(g.hidden)
        g.mouseMoved(to: CGPoint(x: 300, y: 30))
        #expect(g.hidden)
        g.mouseMoved(to: CGPoint(x: 302, y: 30))
        #expect(!g.hidden)
        // 鼠标不在缩略图栏上时居中（按方向键）：进来就恢复
        g.mouseMoved(to: nil)
        g.stripRecentred()
        #expect(g.hidden)
        g.mouseMoved(to: CGPoint(x: 10, y: 10))
        #expect(!g.hidden)
        // 离开缩略图栏：恢复（下次进来系统照常判断）
        g.stripRecentred()
        g.mouseMoved(to: nil)
        #expect(!g.hidden)
    }
}
