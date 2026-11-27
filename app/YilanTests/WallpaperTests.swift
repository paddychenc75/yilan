import AppKit
import Foundation
import ImageIO
import Testing
@testable import Yilan

// 设为桌面壁纸（v0.6 spec WP1–WP7）。
// 绝不改真正的桌面：测试进程里设壁纸的接口自动是假的（只记下调用），副本目录在临时目录里。
// 原图都是临时目录里的样例副本

@MainActor
private func freshService() -> (WallpaperService, FakeDesktopImage) {
    let fake = FakeDesktopImage()
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-wp-\(UUID().uuidString)", isDirectory: true)
    return (WallpaperService(desktop: fake, store: WallpaperStore(directory: dir)), fake)
}

private func pixelSize(_ data: Data) -> CGSize? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return ImageDecoder.orientedPixelSize(src)
}

private func uti(_ data: Data) -> String? {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceGetType($0) as String? }
}

private func xattrs(_ url: URL) -> [String] {
    let size = listxattr(url.path, nil, 0, 0)
    guard size > 0 else { return [] }
    var buffer = [CChar](repeating: 0, count: size)
    listxattr(url.path, &buffer, size, 0)
    return buffer.split(separator: 0).map { String(cString: Array($0) + [0]) }
}

private func junk(_ count: Int) -> Data { Data((0..<count).map { UInt8($0 % 251) }) }

/// 假 RAW：垃圾字节里夹一张 JPEG，系统解不了 → 相机预览图
private func fakeRaw(into dir: URL, name: String = "DSC_0001.x3f") throws -> URL {
    let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
    let url = dir.appendingPathComponent(name)
    try (junk(4096) + jpeg + junk(8192)).write(to: url)
    return url
}

private let screen = CGSize(width: 2880, height: 1800)

@Suite("设为桌面壁纸：副本")
struct WallpaperRendererTests {
    @Test("JPEG、HEIC、PNG、TIFF 没转过：副本和原文件逐字节相同，原文件不变（WP5-01、WP5-07）")
    func copiesAsIs() throws {
        let names = ["aurora.jpg", "IMG_2035.heic", "harbor_night.png", "scan_003.tif"]
        let dir = try MetaFixtures.copy(names)
        let before = try T5.snapshot(dir)
        for name in names {
            let url = dir.appendingPathComponent(name)
            let out = try WallpaperRenderer.render(try MetaFixtures.item(url), quarterTurns: 0, maxLongSide: 5760,
                                                   screenPixels: screen, cameraPreview: false)
            #expect(out.data == (try Data(contentsOf: url)), "\(name)")
            #expect(out.pathExtension == url.pathExtension.lowercased())
        }
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("GIF 取第一帧、BMP 转 PNG、SVG 按显示器尺寸完整放进屏幕存 PNG（WP5-04、WP5-05）")
    func converted() throws {
        let dir = try MetaFixtures.copy(["gears.gif", "old_scan.bmp", "mountains.svg"])
        let before = try T5.snapshot(dir)
        for name in ["gears.gif", "old_scan.bmp", "mountains.svg"] {
            let out = try WallpaperRenderer.render(try MetaFixtures.item(dir.appendingPathComponent(name)), quarterTurns: 0,
                                                   maxLongSide: 5760, screenPixels: screen, cameraPreview: false)
            #expect(out.pathExtension == "png", "\(name)")
            #expect(uti(out.data) == "public.png", "\(name)")
            #expect(pixelSize(out.data).map { $0.width > 0 && $0.height > 0 } == true)
        }
        // SVG（660 × 659）：放大到正好放进 2880 × 1800 的屏幕
        let svg = try WallpaperRenderer.render(try MetaFixtures.item(dir.appendingPathComponent("mountains.svg")), quarterTurns: 0,
                                               maxLongSide: 5760, screenPixels: screen, cameraPreview: false)
        let s = try #require(pixelSize(svg.data))
        #expect(s.height == 1800 && s.width <= 2880 && s.width > 1700)
        // BMP 不放大（1400 × 854）
        let bmp = try WallpaperRenderer.render(try MetaFixtures.item(dir.appendingPathComponent("old_scan.bmp")), quarterTurns: 0,
                                               maxLongSide: 5760, screenPixels: screen, cameraPreview: false)
        #expect(pixelSize(bmp.data) == CGSize(width: 1400, height: 854))
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("相机预览图状态的 RAW：用内嵌 JPEG，存 JPEG；长边不超过上限（WP5-02、WP5-03）")
    func cameraPreviewRaw() throws {
        let dir = try MetaFixtures.copy([])
        let raw = try fakeRaw(into: dir)
        let before = try T5.snapshot(dir)
        for known in [true, false] {
            let out = try WallpaperRenderer.render(try MetaFixtures.item(raw), quarterTurns: 0, maxLongSide: 1000,
                                                   screenPixels: screen, cameraPreview: known)
            #expect(out.pathExtension == "jpg")
            #expect(uti(out.data) == "public.jpeg")
            let s = try #require(pixelSize(out.data))
            #expect(max(s.width, s.height) <= 1000 && s.width > s.height)
        }
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("按 R 转过的：按转过之后的方向设；JPEG、HEIC 存 JPEG，PNG 存 PNG（WP6-01）")
    func rotated() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2035.heic", "harbor_night.png"])
        for name in ["aurora.jpg", "IMG_2035.heic", "harbor_night.png"] {
            let url = dir.appendingPathComponent(name)
            let item = try MetaFixtures.item(url)
            let original = try #require(pixelSize(try Data(contentsOf: url)))
            for turns in [1, 2, 3, -1] {
                let out = try WallpaperRenderer.render(item, quarterTurns: turns, maxLongSide: 100_000, screenPixels: screen, cameraPreview: false)
                let s = try #require(pixelSize(out.data))
                let swapped = ((turns % 4) + 4) % 2 == 1
                #expect(s == (swapped ? CGSize(width: original.height, height: original.width) : original), "\(name) \(turns)")
                #expect(out.pathExtension == (name.hasSuffix(".png") ? "png" : "jpg"))
            }
        }
    }

    @Test("转方向的方向对：左红右蓝的图顺时针转 1 次后，上红下蓝")
    func rotationDirection() throws {
        let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        let turned = try WallpaperRenderer.rotate(ctx.makeImage()!, clockwiseQuarterTurns: 1)
        #expect(turned.width == 20 && turned.height == 40)
        let rep = NSBitmapImageRep(cgImage: turned)
        let top = try #require(rep.colorAt(x: 10, y: 5)), bottom = try #require(rep.colorAt(x: 10, y: 35))
        #expect(top.redComponent > 0.8 && top.blueComponent < 0.2)
        #expect(bottom.blueComponent > 0.8 && bottom.redComponent < 0.2)
    }

    @Test("视频不支持；文件不在了是「文件已经不在原处」（WP5-06、WP2-05）")
    func failures() throws {
        let dir = try MetaFixtures.copy(["river.mp4", "aurora.jpg"])
        #expect(throws: WallpaperError.unreadable) {
            try WallpaperRenderer.render(try MetaFixtures.item(dir.appendingPathComponent("river.mp4")), quarterTurns: 0,
                                         maxLongSide: 100, screenPixels: screen, cameraPreview: false)
        }
        let item = try MetaFixtures.item(dir.appendingPathComponent("aurora.jpg"))
        try FileManager.default.removeItem(at: item.url)
        #expect(throws: WallpaperError.vanished) {
            try WallpaperRenderer.render(item, quarterTurns: 0, maxLongSide: 100, screenPixels: screen, cameraPreview: false)
        }
        #expect(WallpaperError.vanished.reason == String(localized: "wallpaper.reason.vanished", defaultValue: "文件已经不在原处"))
        #expect(WallpaperError.from(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)) == .diskFull)
        #expect(WallpaperError.from(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))) == .diskFull)
    }
}

@Suite("设为桌面壁纸：副本目录")
struct WallpaperStoreTests {
    @Test("每次新文件名，不覆盖；只留最近 8 份（PRD 第 6 节「开发前实验后的调整」①、WP4-03）")
    func keepsEight() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-wp-\(UUID().uuidString)")
        let store = WallpaperStore(directory: dir)
        var saved: [URL] = []
        let start = Date()
        for i in 0..<12 {
            saved.append(try store.save(WallpaperImage(data: Data([UInt8(i)]), pathExtension: "jpg"), now: start.addingTimeInterval(Double(i))))
        }
        #expect(Set(saved).count == 12)
        store.prune()
        #expect(store.copies() == Array(saved.suffix(8).reversed()))
        #expect(saved.prefix(4).allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        // 同一毫秒存两份也不会重名
        let a = try store.save(WallpaperImage(data: Data([1]), pathExtension: "png"), now: start)
        let b = try store.save(WallpaperImage(data: Data([2]), pathExtension: "png"), now: start)
        #expect(a != b)
    }

    @Test("锁定、带标签的原图：副本没有锁定、没有标签，原图的锁定和标签不变（WP4-05、WP5-07）")
    func noLockNoTags() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let url = dir.appendingPathComponent("aurora.jpg")
        try (url as NSURL).setResourceValue(["红色\n6"], forKey: .tagNamesKey)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        let tagsBefore = xattrs(url)
        #expect(tagsBefore.contains("com.apple.metadata:_kMDItemUserTags"))
        let before = try T5.snapshot(dir)
        let out = try WallpaperRenderer.render(try MetaFixtures.item(url), quarterTurns: 0, maxLongSide: 5760, screenPixels: screen, cameraPreview: false)
        let store = WallpaperStore(directory: dir.appendingPathComponent("store"))
        let copy = try store.save(out)
        // 没有访达标签、没有访达信息（系统可能自己加来源记录 com.apple.provenance，那不是标签）
        let attrs = xattrs(copy)
        #expect(!attrs.contains { $0.contains("UserTags") || $0 == "com.apple.FinderInfo" }, "\(attrs)")
        #expect((try FileManager.default.attributesOfItem(atPath: copy.path)[.immutable] as? Bool) != true)
        try FileManager.default.removeItem(at: copy)   // 没有锁定，删得掉
        #expect((try FileManager.default.attributesOfItem(atPath: url.path)[.immutable] as? Bool) == true)
        #expect(xattrs(url) == tagsBefore)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("store"))
        #expect(try T5.snapshot(dir) == before)
    }
}

@Suite("设为桌面壁纸：流程", .serialized)
struct WallpaperModelTests {
    @Test("测试进程里设壁纸的接口自动是假的，副本目录在临时目录（技术方案 3.4.5）")
    @MainActor
    func fakeByDefault() throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg"]))
        #expect(m.wallpaper.desktop is FakeDesktopImage)
        #expect(m.wallpaper.store.directory.path.hasPrefix(NSTemporaryDirectory()) || m.wallpaper.store.directory.path.hasPrefix("/private" + NSTemporaryDirectory()))
        #expect(WallpaperService.underTests)
    }

    @MainActor
    private func setAndWait(_ m: BrowserModel) async {
        m.setCurrentAsWallpaper()
        _ = await T5.waitFor { m.settingWallpaperURL == nil }
        _ = await T5.waitFor { m.toast != nil }
    }

    @Test("成功：假接口收到这一份副本；提示「已设为桌面壁纸」（多台显示器时另一句）；不进撤销记录；原文件不变（WP2-01、WP2-06、WP3-02）")
    @MainActor
    func success() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        let before = try T5.snapshot(dir)
        let m = try T5.model(dir)
        let (service, fake) = freshService()
        m.wallpaper = service
        #expect(m.canSetWallpaper)
        await setAndWait(m)
        #expect(fake.calls.count == 1)
        let url = try #require(fake.calls.first?.url)
        #expect(try Data(contentsOf: url) == (try Data(contentsOf: dir.appendingPathComponent("aurora.jpg"))))
        #expect(url.deletingLastPathComponent().standardizedFileURL == service.store.directory.standardizedFileURL)
        let expected = NSScreen.screens.count > 1 ? String(localized: "已设为这台显示器的桌面壁纸") : String(localized: "已设为桌面壁纸")
        #expect(m.toast?.text == expected && m.toast?.bottom == true && m.toast?.action == nil)
        #expect(m.undoHistory.entries.isEmpty)
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("连设 10 次：每次新文件，目录里只留最近 8 份，最后一份是正在用的（WP4-02 改为保留 8 份、WP4-03）")
    @MainActor
    func tenTimes() async throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"]))
        let (service, fake) = freshService()
        m.wallpaper = service
        for _ in 0..<10 {
            await setAndWait(m)
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(fake.calls.count == 10)
        #expect(Set(fake.calls.map(\.url)).count == 10)
        let left = service.store.copies()
        #expect(left.count == 8)
        #expect(left.first?.standardizedFileURL == fake.calls.last?.url.standardizedFileURL)
    }

    @Test("系统没采用：删掉这次的新副本，之前的留着；顶部警告条写原因（WP2-04）")
    @MainActor
    func systemRefuses() async throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg"]))
        let (service, fake) = freshService()
        m.wallpaper = service
        await setAndWait(m)
        let kept = service.store.copies()
        #expect(kept.count == 1)
        fake.failure = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "系统拒绝"])
        m.hideToast()
        await setAndWait(m)
        #expect(service.store.copies() == kept)
        #expect(m.toast?.text == String(localized: "无法设为桌面壁纸：\("系统拒绝")", comment: "设为桌面壁纸失败；%@ 是原因"))
        #expect(m.toast?.tone == .warning && m.toast?.bottom == false)
    }

    @Test("文件已经不在原处：不调用系统接口，提示原因（WP2-05）")
    @MainActor
    func vanished() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        let m = try T5.model(dir)
        let (service, fake) = freshService()
        m.wallpaper = service
        try FileManager.default.removeItem(at: dir.appendingPathComponent("aurora.jpg"))
        await setAndWait(m)
        #expect(fake.calls.isEmpty && service.store.copies().isEmpty)
        #expect(m.toast?.text == String(localized: "无法设为桌面壁纸：\(WallpaperError.vanished.reason)", comment: "设为桌面壁纸失败；%@ 是原因"))
    }

    @Test("转过显示方向的：按转过的方向设（WP6-01）")
    @MainActor
    func rotatedInGallery() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(dir)
        let (service, fake) = freshService()
        m.wallpaper = service
        let original = try #require(pixelSize(try Data(contentsOf: dir.appendingPathComponent("aurora.jpg"))))
        m.rotate(1)
        await setAndWait(m)
        let url = try #require(fake.calls.first?.url)
        #expect(url.pathExtension == "jpg")
        let s = try #require(pixelSize(try Data(contentsOf: url)))
        // 长边不超过显示器像素长边的 2 倍，原图更小时不放大；方向转过
        #expect((s.width < s.height) == (original.width > original.height))
    }

    @Test("能不能设：视频、多选、没有选中、出错卡片、正在编辑时不能；简洁模式里可以；菜单项跟着置灰（WP1-02、WP1-03、WP7-01）")
    @MainActor
    func availability() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "river.mp4", "broken.jpg", "IMG_2034.jpg"])
        let m = try T5.model(dir)
        let (service, _) = freshService()
        m.wallpaper = service
        func pick(_ name: String) async {
            m.select(m.items.firstIndex { $0.name == name })
            if name == "broken.jpg" { _ = await T5.waitFor { m.failure != nil } }
            else { _ = await T5.waitFor { m.displayedItem == m.current && m.failure == nil } }
        }
        func menuEnabled() -> Bool? { m.fileMenu(.single).first { $0.action == .setWallpaper }?.enabled }
        await pick("aurora.jpg")
        #expect(m.canSetWallpaper && menuEnabled() == true)
        await pick("river.mp4")
        #expect(!m.canSetWallpaper && menuEnabled() == false)
        await pick("broken.jpg")
        _ = await T5.waitFor { m.failure != nil }
        #expect(!m.canSetWallpaper && menuEnabled() == false)
        await pick("aurora.jpg")
        m.setSimpleMode(true)
        #expect(m.canSetWallpaper && menuEnabled() == true)
        #expect(m.fileMenu(.menuBarFile).contains { $0.action == .setWallpaper })
        m.setSimpleMode(false)
        _ = await T5.waitFor { m.displayed != nil }
        m.enterEdit()
        #expect(m.edit != nil && !m.canSetWallpaper)
        m.cancelEdit()
        m.setViewMode(.grid)
        m.selectAllInGrid()
        #expect(!m.canSetWallpaper)
        #expect(m.fileMenu(.gridItem).first { $0.action == .setWallpaper }?.enabled == false)
        m.deselectAllInGrid()
        #expect(!m.canSetWallpaper)
        m.gridClick(try #require(m.items.first { $0.name == "IMG_2034.jpg" }).url, command: false, shift: false)
        #expect(m.canSetWallpaper)
    }
}
