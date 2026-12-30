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

    /// 让首个版本停在解码途中，调用者按需放行，不依赖磁盘速度或任务调度先后。
    private func pausedRequest() async -> (store: ThumbnailStore, item: MediaItem,
                                          reader: Task<Thumbnail?, Never>, release: AsyncStream<Void>.Continuation) {
        let started = AsyncStream<Void>.makeStream()
        let gate = AsyncStream<Void>.makeStream()
        let item = MediaItem(url: URL(fileURLWithPath: "/tmp/trim-a/x.jpg"), format: .standard,
                             fileSize: 1, modificationDate: Date(timeIntervalSince1970: 1))
        let store = ThumbnailStore { input, _ in
            if input.fileSize == 1 {
                started.continuation.finish()
                for await _ in gate.stream {}
            }
            let context = CGContext(data: nil, width: Int(input.fileSize), height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            return Thumbnail(image: context?.makeImage(), duration: nil)
        }
        let reader = Task { await store.thumbnail(for: item) }
        for await _ in started.stream {}
        return (store, item, reader, gate.continuation)
    }

    @Test("缩略图：同一路径换了版本，迟到的旧图只交还原调用方，不覆盖新图")
    func lateVersion() async {
        let (store, old, reader, release) = await pausedRequest()
        let new = MediaItem(url: old.url, format: old.format, fileSize: 2, modificationDate: old.modificationDate)
        let fresh = await store.thumbnail(for: new)
        release.finish()
        let earlier = await reader.value
        #expect(earlier?.image?.width == 1)
        #expect(fresh?.image?.width == 2)
        #expect(store.cached(new) === fresh)
        #expect(store.cached(old) == nil)
    }

    @Test("缩略图：释放内存、文件变更或换目录后，迟到的结果不能回填")
    func lateAfterInvalidation() async {
        let actions: [(ThumbnailStore, URL) -> Void] = [
            { store, _ in store.trimMemory() },
            { store, url in store.forget([url]) },
            { store, _ in store.retainOnly(folder: "/tmp/trim-b") }
        ]
        for invalidate in actions {
            let (store, item, reader, release) = await pausedRequest()
            invalidate(store, item.url)
            release.finish()
            let result = await reader.value
            #expect(result?.image?.width == 1)
            #expect(store.cached(item) == nil)
            #expect(store.keyCount == 0)
        }
    }

    @Test("缩略图：只保留当前目录时，保留该目录还在生成的图")
    func pendingCurrentFolder() async {
        let (store, item, reader, release) = await pausedRequest()
        store.retainOnly(folder: item.url.deletingLastPathComponent().standardizedFileURL.path)
        release.finish()
        let result = await reader.value
        #expect(result?.image?.width == 1)
        #expect(store.cached(item) === result)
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
}
