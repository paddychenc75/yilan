import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 换文件夹后放开内存（实验 X12 的退路，技术方案第二部分第 5 节）：
// 缩略图内存缓存只留当前文件夹的（磁盘缓存不动），拍摄信息只留当前和上一个文件夹的

@Suite("换文件夹后放开内存", .serialized)
@MainActor
struct MemoryTrimTests {
    private func item(_ url: URL) throws -> MediaItem {
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return MediaItem(url: url, format: try #require(SupportedFormats.format(forExtension: url.pathExtension)),
                         fileSize: Int64(v.fileSize ?? 0), modificationDate: v.contentModificationDate ?? .distantPast)
    }

    @Test("缩略图：只留当前文件夹的，别的文件夹的从内存里清掉")
    func thumbnails() async throws {
        let a = try MetaFixtures.copy(["aurora.jpg"])
        let b = try MetaFixtures.copy(["IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let store = ThumbnailStore(maxPixel: 64)
        let ia = try item(a.appendingPathComponent("aurora.jpg"))
        let ib = try item(b.appendingPathComponent("IMG_2034.jpg"))
        _ = await store.thumbnail(for: ia)
        _ = await store.thumbnail(for: ib)
        #expect(store.cached(ia) != nil && store.cached(ib) != nil)
        store.retainOnly(folder: b.standardizedFileURL.path)
        #expect(store.cached(ia) == nil)
        #expect(store.cached(ib) != nil)
        #expect(store.keyCount == 1)
    }

    @Test("环境光小图：只留当前文件夹的，别的文件夹的从内存里清掉")
    func ambient() throws {
        let cache = AmbientCache()
        let image = try #require(CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let a = URL(fileURLWithPath: "/tmp/trim-a/x.jpg")
        let b1 = URL(fileURLWithPath: "/tmp/trim-b/y.jpg")
        let b2 = URL(fileURLWithPath: "/tmp/trim-b/z.jpg")
        for url in [a, b1, b2] { cache.store(image, for: url) }
        #expect(cache.keyCount == 3)
        cache.retainOnly(folder: "/tmp/trim-b")
        #expect(cache.image(for: a) == nil)
        #expect(cache.image(for: b1) != nil && cache.image(for: b2) != nil)
        #expect(cache.keyCount == 2)
        cache.forget([b1])
        #expect(cache.image(for: b1) == nil && cache.keyCount == 1)
    }

    @Test("换文件夹后清内存：缩略图、环境光只留当前文件夹，拍摄信息留当前和上一个")
    func trimAll() throws {
        let memo = CaptureMemo()
        let ambient = AmbientCache()
        let image = try #require(CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let folders = ["/tmp/trim-a", "/tmp/trim-b", "/tmp/trim-c"]
        for f in folders {
            let url = URL(fileURLWithPath: f).appendingPathComponent("x.jpg")
            ambient.store(image, for: url)
            memo.store(CaptureRecord(camera: "X"), for: MediaItem(url: url, format: SupportedFormats.format(forExtension: "jpg")!,
                                                                 fileSize: 1, modificationDate: Date(timeIntervalSince1970: 1)))
        }
        BrowserModel.trimMemory(keepingFolder: "/tmp/trim-c", previous: "/tmp/trim-b", memo: memo, ambient: ambient)
        #expect(ambient.keyCount == 1)
        #expect(ambient.image(for: URL(fileURLWithPath: "/tmp/trim-c/x.jpg")) != nil)
        #expect(memo.count == 2)
    }

    @Test("拍摄信息：只留当前和上一个文件夹的")
    func captureMemo() {
        let memo = CaptureMemo()
        let folders = ["/tmp/trim-a", "/tmp/trim-b", "/tmp/trim-c"].map { URL(fileURLWithPath: $0) }
        let items = folders.map { f in
            MediaItem(url: f.appendingPathComponent("x.jpg"), format: SupportedFormats.format(forExtension: "jpg")!, fileSize: 1,
                      modificationDate: Date(timeIntervalSince1970: 1))
        }
        for i in items { memo.store(CaptureRecord(camera: "X"), for: i) }
        #expect(memo.count == 3)
        memo.retain(folders: ["/tmp/trim-c", "/tmp/trim-b/"])
        #expect(memo.count == 2)
        #expect(memo.lookup(items[0]) == nil)
        #expect(memo.lookup(items[1]) != nil && memo.lookup(items[2]) != nil)
    }

    // MARK: - 边栏的展开三角按钮

    /// 一条 8 层的链，每次重载换一批新的项（像换文件夹后边栏只展开到当前文件夹的那一串）
    @MainActor private final class Chain: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        final class Node: NSObject, @unchecked Sendable {
            var kids: [Node] = []
        }
        var top: [Node] = []
        func rebuild() {
            var parent = Node()
            top = [parent]
            for _ in 0..<8 {
                let n = Node()
                parent.kids = [n]
                parent = n
            }
        }
        func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Node)?.kids.count ?? top.count }
        func outlineView(_ o: NSOutlineView, child i: Int, ofItem item: Any?) -> Any { (item as? Node)?.kids[i] ?? top[i] }
        func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? Node)?.kids.isEmpty ?? true) }
        func outlineView(_ o: NSOutlineView, viewFor c: NSTableColumn?, item: Any) -> NSView? { NSTextField(labelWithString: "x") }
        func expandAll(_ o: NSOutlineView, _ items: [Node]) {
            for n in items where !n.kids.isEmpty {
                o.expandItem(n)
                expandAll(o, n.kids)
            }
        }
    }

    @Test("边栏整个重载 30 次：展开三角按钮拿旧的复用，不越积越多；复用的按钮照样跟着展开状态、点了能收起")
    func sidebarDisclosureButtonsReused() throws {
        let outline = SidebarOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.style = .sourceList
        let source = Chain()
        outline.dataSource = source
        outline.delegate = source
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 260, height: 600))
        scroll.documentView = outline
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        defer { window.close() }

        for _ in 0..<30 {
            // 每次重载在自己的自动释放池里（真实运行时每一轮事件循环都会清池）：换下来的旧行在这里才真正放掉，
            // 旧三角按钮这时才从行上摘下来
            autoreleasepool {
                source.rebuild()
                outline.reloadData()
                source.expandAll(outline, source.top)
                outline.layoutSubtreeIfNeeded()
            }
        }
        // 8 行有三角。不复用时这里是 8 × 31 = 248 个
        #expect(outline.disclosureButtonCount <= 3 * 8, "要过 \(outline.disclosureButtonCount) 个按钮")

        var buttons: [NSButton] = []
        for row in 0..<8 {
            let rowView = try #require(outline.rowView(atRow: row, makeIfNecessary: false))
            let button = try #require(rowView.subviews.compactMap { $0 as? NSButton }.first, "第 \(row) 行没有三角")
            #expect(button.state == .on)
            buttons.append(button)
        }
        #expect(Set(buttons.map(ObjectIdentifier.init)).count == 8, "每行一个自己的按钮，不能两行共用")
        buttons[2].performClick(nil)
        #expect(!outline.isItemExpanded(outline.item(atRow: 2)))
        #expect(outline.numberOfRows == 3)

        // 再整个重载、只展开前两层：拿回来的旧按钮（上一轮是展开的样子）在收起的那一行上要是收起的样子
        autoreleasepool {
            source.rebuild()
            outline.reloadData()
            outline.expandItem(source.top[0])
            outline.expandItem(source.top[0].kids[0])
            outline.layoutSubtreeIfNeeded()
        }
        #expect(outline.numberOfRows == 3)
        let states = try (0..<3).map { row -> NSControl.StateValue in
            let rowView = try #require(outline.rowView(atRow: row, makeIfNecessary: false))
            return try #require(rowView.subviews.compactMap { $0 as? NSButton }.first).state
        }
        #expect(states == [.on, .on, .off])
    }
}
