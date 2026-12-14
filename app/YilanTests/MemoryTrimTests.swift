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
}
