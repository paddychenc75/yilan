import AppKit
import Foundation
import Testing
@testable import Yilan

// 相机预览图的提示（v0.6 spec PV1–PV3）。界面的样子由设计师对着真实运行效果把关，这里核对模型层的判断。
// 「假 RAW」：垃圾字节里夹一张 JPEG，扩展名是 RAW 的，系统解不了 → 相机预览图状态。都在临时目录里

private func junk(_ count: Int) -> Data { Data((0..<count).map { UInt8($0 % 251) }) }

private func folderWithFakeRaw(_ samples: [String] = ["aurora.jpg"], raws: [String] = ["DSC_0001.x3f"]) throws -> URL {
    let dir = try MetaFixtures.copy(samples)
    let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
    for name in raws { try (junk(4096) + jpeg + junk(8192)).write(to: dir.appendingPathComponent(name)) }
    return dir
}

@MainActor
private func model(_ dir: URL, first: String, settings: AppSettings? = nil) async throws -> BrowserModel {
    let m = try T5.model(dir, settings: settings)
    await go(m, first)
    return m
}

/// 切到某个文件，等它显示出来
@MainActor
private func go(_ m: BrowserModel, _ name: String) async {
    m.select(m.items.firstIndex { $0.name == name })
    _ = await T5.waitFor { m.displayedItem == m.current && m.displayed != nil && !m.isDecodingRaw && m.failure == nil }
    if name.hasSuffix(".x3f") { _ = await T5.waitFor { m.showingCameraPreview } }
}

@Suite("相机预览图：黄色「预览」角标（PV1）")
struct PreviewBadgeTests {
    @Test("角标规则：缩略图还没生成时不画；RAW ① 显示过预览图或 ② 缩略图取自内嵌 JPEG 时是黄色，否则灰色（PV1-01、PV1-02）")
    func rules() throws {
        let dir = try folderWithFakeRaw(["aurora.jpg", "gears.gif", "river.mp4"])
        let raw = try MetaFixtures.item(dir.appendingPathComponent("DSC_0001.x3f"))
        let image = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let plain = Thumbnail(image: image, duration: nil)
        let fromPreview = Thumbnail(image: image, duration: nil, isCameraPreview: true)
        #expect(TypeBadge.make(for: raw, thumbnail: nil, previewSeen: true) == nil)
        #expect(TypeBadge.make(for: raw, thumbnail: Thumbnail(image: nil, duration: nil), previewSeen: true) == nil)
        #expect(TypeBadge.make(for: raw, thumbnail: plain, previewSeen: false) == .raw)
        #expect(TypeBadge.make(for: raw, thumbnail: plain, previewSeen: true) == .cameraPreview)
        #expect(TypeBadge.make(for: raw, thumbnail: fromPreview, previewSeen: false) == .cameraPreview)
        #expect(TypeBadge.make(for: try MetaFixtures.item(dir.appendingPathComponent("gears.gif")), thumbnail: plain, previewSeen: false) == .gif)
        #expect(TypeBadge.make(for: try MetaFixtures.item(dir.appendingPathComponent("aurora.jpg")), thumbnail: plain, previewSeen: true) == nil)
        #expect(TypeBadge.make(for: try MetaFixtures.item(dir.appendingPathComponent("river.mp4")),
                               thumbnail: Thumbnail(image: image, duration: 10.5), previewSeen: false) == .duration(10.5))
    }

    @Test("判断②：系统生成不了缩略图的 RAW 取内嵌 JPEG，标记为预览；普通图片不标；写进磁盘缓存再读回来还在")
    func thumbnailFlag() async throws {
        let dir = try folderWithFakeRaw()
        let raw = await ThumbnailGenerator.generate(try MetaFixtures.item(dir.appendingPathComponent("DSC_0001.x3f")))
        #expect(raw.image != nil && raw.isCameraPreview)
        let jpeg = await ThumbnailGenerator.generate(try MetaFixtures.item(dir.appendingPathComponent("aurora.jpg")))
        #expect(jpeg.image != nil && !jpeg.isCameraPreview)
        let cache = dir.appendingPathComponent("cache.jpg")
        ThumbnailGenerator.writeCache(cache, image: try #require(raw.image), duration: nil, cameraPreview: true)
        #expect(ThumbnailGenerator.readCache(cache)?.isCameraPreview == true)
        let plain = dir.appendingPathComponent("plain.jpg")
        ThumbnailGenerator.writeCache(plain, image: try #require(jpeg.image), duration: nil)
        #expect(ThumbnailGenerator.readCache(plain)?.isCameraPreview == false)
        // 视频时长照旧
        let video = dir.appendingPathComponent("video.jpg")
        ThumbnailGenerator.writeCache(video, image: try #require(jpeg.image), duration: 4.25)
        #expect(ThumbnailGenerator.readCache(video)?.duration == 4.25)
    }

    @Test("判断①：大图显示过相机预览图后变黄，切走后这次运行期间不变回灰；简洁模式里照样（PV1-02、PV1-05）")
    @MainActor
    func sticky() async throws {
        let dir = try folderWithFakeRaw()
        let m = try await model(dir, first: "aurora.jpg")
        let raw = try #require(m.items.first { $0.name == "DSC_0001.x3f" })
        let image = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let systemThumb = Thumbnail(image: image, duration: nil)   // 假设系统给了缩略图（判断②不成立）
        #expect(m.typeBadge(for: raw, thumbnail: systemThumb) == .raw)
        await go(m, "DSC_0001.x3f")
        #expect(m.typeBadge(for: raw, thumbnail: systemThumb) == .cameraPreview)
        await go(m, "aurora.jpg")
        #expect(m.typeBadge(for: raw, thumbnail: systemThumb) == .cameraPreview)
        m.setSimpleMode(true)
        #expect(m.typeBadge(for: raw, thumbnail: systemThumb) == .cameraPreview)
    }
}

@Suite("相机预览图：可点的黄标和气泡（PV2）", .serialized)
struct PreviewPopoverTests {
    @Test("点黄标打开；再点关；点外面系统关掉后紧接着那一下点按不重新打开（PV2-01、PV2-04）")
    @MainActor
    func toggle() async throws {
        let m = try await model(try folderWithFakeRaw(), first: "DSC_0001.x3f")
        let t0 = Date()
        m.toggleCameraPreviewPopover(now: t0)
        #expect(m.cameraPreviewPopoverOpen)
        m.toggleCameraPreviewPopover(now: t0.addingTimeInterval(1))
        #expect(!m.cameraPreviewPopoverOpen)
        m.toggleCameraPreviewPopover(now: t0.addingTimeInterval(2))
        #expect(m.cameraPreviewPopoverOpen)
        // 气泡开着时点黄标：系统先因为「点了外面」关掉它，随后黄标的点按到达
        m.closeCameraPreviewPopover(now: t0.addingTimeInterval(3))
        m.toggleCameraPreviewPopover(now: t0.addingTimeInterval(3.1))
        #expect(!m.cameraPreviewPopoverOpen)
        m.toggleCameraPreviewPopover(now: t0.addingTimeInterval(4))
        #expect(m.cameraPreviewPopoverOpen)
    }

    @Test("按 Esc、切到别的图片都会关；切回来不会自己再打开（PV2-04）")
    @MainActor
    func closes() async throws {
        let m = try await model(try folderWithFakeRaw(["aurora.jpg"], raws: ["DSC_0001.x3f", "DSC_0002.x3f"]), first: "DSC_0001.x3f")
        m.toggleCameraPreviewPopover(now: .distantPast)
        #expect(m.cameraPreviewPopoverOpen)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.cameraPreviewPopoverOpen)
        m.toggleCameraPreviewPopover(now: .distantFuture)
        #expect(m.cameraPreviewPopoverOpen)
        await go(m, "DSC_0002.x3f")
        #expect(!m.cameraPreviewPopoverOpen && m.cameraPreviewPopoverURL == nil)
        await go(m, "DSC_0001.x3f")
        #expect(!m.cameraPreviewPopoverOpen)
        // 图标视图：选中的换了也关
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "DSC_0001.x3f" }).url, command: false, shift: false)
        m.toggleCameraPreviewPopover(now: .distantFuture)
        #expect(m.cameraPreviewPopoverOpen)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.cameraPreviewPopoverOpen)
        m.toggleCameraPreviewPopover(now: .distantFuture.addingTimeInterval(1))
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        #expect(!m.cameraPreviewPopoverOpen && m.cameraPreviewPopoverURL == nil)
    }

    @Test("气泡内容：完整模式有「导出为 JPEG」按钮和 TX-P03；简洁模式没有按钮、正文是 TX-P04（PV2-02、PV2-05）")
    @MainActor
    func content() async throws {
        let m = try await model(try folderWithFakeRaw(), first: "DSC_0001.x3f")
        let full = m.cameraPreviewPopoverContent
        #expect(full.showsExport && full.canExport)
        #expect(full.body.contains(String(localized: "导出为 JPEG")) || full.body.contains("JPEG"))
        m.setSimpleMode(true)
        let simple = m.cameraPreviewPopoverContent
        #expect(!simple.showsExport && !simple.canExport)
        #expect(simple.body != full.body)
        #expect(simple.body == String(localized: "macOS 暂时还不支持这台相机的 RAW，一览改为显示相机存在文件里的 JPEG 预览图。可以照常翻看、放大和删除。macOS 支持这台相机后会自动换成完整解码。"))
    }

    @Test("点气泡里的「导出为 JPEG」：和 ⇧⌘E 一样开始导出，同时关掉气泡；导出期间按钮置灰（PV2-03）")
    @MainActor
    func export() async throws {
        let dir = try folderWithFakeRaw()
        let m = try await model(dir, first: "DSC_0001.x3f")
        m.toggleCameraPreviewPopover(now: .distantPast)
        m.exportFromCameraPreviewPopover()
        #expect(!m.cameraPreviewPopoverOpen)
        #expect(m.exportingURL != nil)
        #expect(!m.cameraPreviewPopoverContent.canExport)
        #expect(await T5.waitFor { m.exportingURL == nil })
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasSuffix(".jpg") && $0 != "aurora.jpg" })
    }
}

@Suite("相机预览图：说明卡（PV3）", .serialized)
struct PreviewHintTests {
    @Test("切到不是相机预览图的文件时收起，不算看过；切回来再出现；点了「知道了」或叉才算看过（PV3-01 至 PV3-03）")
    @MainActor
    func collapses() async throws {
        let settings = T5.settings()
        let dir = try folderWithFakeRaw(["aurora.jpg", "river.mp4"], raws: ["DSC_0001.x3f", "DSC_0002.x3f"])
        let m = try await model(dir, first: "DSC_0001.x3f", settings: settings)
        #expect(m.hint == .cameraPreview)
        #expect(!settings.didShowCameraPreviewHint)
        // 普通图片
        await go(m, "aurora.jpg")
        #expect(m.hint == nil && !m.hintQueue.contains(.cameraPreview))
        #expect(!settings.didShowCameraPreviewHint)
        // 再看到相机预览图（缓存里的）：又出现
        await go(m, "DSC_0001.x3f")
        _ = await T5.waitFor { m.hint == .cameraPreview }
        #expect(m.hint == .cameraPreview)
        // 另一张也是相机预览图：不收起
        await go(m, "DSC_0002.x3f")
        #expect(m.hint == .cameraPreview)
        // 视频
        m.select(m.items.firstIndex { $0.name == "river.mp4" })
        #expect(m.hint == nil)
        _ = await T5.waitFor { m.displayedItem?.name == "river.mp4" }
        await go(m, "DSC_0002.x3f")
        _ = await T5.waitFor { m.hint == .cameraPreview }
        #expect(m.hint == .cameraPreview)
        // 切到图标视图也收起
        m.setViewMode(.grid)
        #expect(m.hint == nil)
        m.setViewMode(.gallery)
        _ = await T5.waitFor { m.hint == .cameraPreview }
        #expect(m.hint == .cameraPreview)
        // 用户点了：记成看过，以后不再出现
        m.dismissHintByUser()
        #expect(m.hint == nil && settings.didShowCameraPreviewHint)
        await go(m, "aurora.jpg")
        await go(m, "DSC_0001.x3f")
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.hint == nil)
    }

    @Test("说明卡和气泡不同时出现：点黄标时说明卡收起、不算看过；在这张图上不再回来；切到别的预览图照常出现（设计师修改意见 1）")
    @MainActor
    func popoverHidesCard() async throws {
        let settings = T5.settings()
        let dir = try folderWithFakeRaw(["aurora.jpg"], raws: ["DSC_0001.x3f", "DSC_0002.x3f"])
        let m = try await model(dir, first: "DSC_0001.x3f", settings: settings)
        #expect(m.hint == .cameraPreview)
        m.toggleCameraPreviewPopover(now: .distantFuture)
        #expect(m.cameraPreviewPopoverOpen && m.hint == nil && !m.hintQueue.contains(.cameraPreview))
        #expect(!settings.didShowCameraPreviewHint)
        m.closeCameraPreviewPopover()
        #expect(m.hint == nil)
        // 这张图重新显示（例如从图标视图回来）也不再出
        m.setViewMode(.grid)
        m.setViewMode(.gallery)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.hint == nil)
        // 切到另一张预览图：照常出现
        await go(m, "DSC_0002.x3f")
        _ = await T5.waitFor { m.hint == .cameraPreview }
        #expect(m.hint == .cameraPreview)
        // 再回到第一张：限制已经解除，按 PV3 照常出现
        await go(m, "aurora.jpg")
        await go(m, "DSC_0001.x3f")
        _ = await T5.waitFor { m.hint == .cameraPreview }
        #expect(m.hint == .cameraPreview)
    }

    @Test("别的提示卡用户点掉不影响相机预览图卡片看没看过")
    @MainActor
    func otherCards() async throws {
        let settings = T5.settings()
        let m = try await model(try folderWithFakeRaw(), first: "aurora.jpg", settings: settings)
        m.enqueueHint(.shortcutsChanged)
        m.dismissHintByUser()
        #expect(!settings.didShowCameraPreviewHint)
    }
}
