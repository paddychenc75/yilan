import Foundation
import ImageIO
import Testing
@testable import Yilan

// 原来放在编辑测试里、和编辑无关的几条（v0.8.1 去掉编辑后留下来）

@Suite("缩略图：版本、取消、合用一次生成")
@MainActor
struct ThumbnailStoreTests {
    @Test("缩略图内存缓存按文件版本区分：同一路径、修改时间或大小变了就不算命中（F2-02）")
    func thumbnailStoreVersion() async throws {
        let dir = try MetaFixtures.copy(["IMG_2052.jpg"])
        let url = dir.appendingPathComponent("IMG_2052.jpg")
        let item = try #require(FolderScanner.item(at: url))
        let store = ThumbnailStore()
        #expect(await store.thumbnail(for: item) != nil)
        #expect(store.cached(item) != nil)
        let changed = MediaItem(url: url, format: item.format, fileSize: item.fileSize,
                                modificationDate: item.modificationDate.addingTimeInterval(1), fileID: item.fileID)
        #expect(store.cached(changed) == nil)
        let resized = MediaItem(url: url, format: item.format, fileSize: item.fileSize + 1,
                                modificationDate: item.modificationDate, fileID: item.fileID)
        #expect(store.cached(resized) == nil)
        store.forget([url])
        #expect(store.cached(item) == nil)
    }

    @Test("缩略图：一个格子刚取消（滚出、列表重建）时另一个格子马上要同一张，后者照样拿到图，不会永远空白（0.6.0 回归：图标视图第一张变空框）")
    func thumbnailRequestAfterCancelledOne() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let item = try #require(FolderScanner.item(at: dir.appendingPathComponent("aurora.jpg")))
        let store = ThumbnailStore()
        // 旧格子：开始取，马上被取消（reloadData 时旧格子 didEndDisplaying → cancelLoading）
        let old = Task { await store.thumbnail(for: item) }
        old.cancel()
        // 新格子：同一个文件、同一个版本，紧接着来要
        let fresh = Task { await store.thumbnail(for: item) }
        _ = await old.value
        let got = await fresh.value
        #expect(got?.image != nil)
        #expect(store.cached(item)?.image != nil)
    }

    @Test("缩略图：两个格子合用同一次生成时，先来的那个被取消，后来的照样拿到图")
    func thumbnailSharedRequestOneCancelled() async throws {
        let dir = try MetaFixtures.copy(["IMG_2052.jpg"])
        let item = try #require(FolderScanner.item(at: dir.appendingPathComponent("IMG_2052.jpg")))
        let store = ThumbnailStore()
        let first = Task { await store.thumbnail(for: item) }
        let second = Task { await store.thumbnail(for: item) }
        await Task.yield()
        first.cancel()
        let got = await second.value
        _ = await first.value
        #expect(got?.image != nil)
    }
}

@Suite("0.8.0 及以前的编辑留下的东西")
struct EditLeftoverTests {
    @Test("排序：编辑出的副本照旧紧跟在原图后面")
    func order() {
        for word in ["编辑", "Edited"] {
            let copy = "IMG_2052 \(word).jpg", copy2 = "IMG_2052 \(word) 2.jpg"
            let sorted = ["IMG_2053.jpg", copy2, copy, "IMG_2052.jpg", "IMG_2051.jpg"].sorted(by: FolderScanner.naturalLess)
            #expect(sorted == ["IMG_2051.jpg", "IMG_2052.jpg", copy, copy2, "IMG_2053.jpg"])
        }
    }

    @Test("启动时只删已经不在运行的进程留下的副本")
    func stale() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-backup-\(UUID().uuidString)")
        let mine = root.appendingPathComponent(String(getpid())), dead = root.appendingPathComponent("999999")
        for d in [mine, dead] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        RotationLeftovers.removeStale(root: root)
        #expect(FileManager.default.fileExists(atPath: mine.path))
        #expect(!FileManager.default.fileExists(atPath: dead.path))
    }
}
