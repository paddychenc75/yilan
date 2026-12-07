import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 D2-2：换图保持放大（ZM；技术方案第五部分 3.4、第 7 节）

/// 纯色图（代码现场生成，不需要素材）
private func solid(_ w: Int, _ h: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

/// 一张内容。pixelSize 是原图尺寸；解码出的图小一些（像屏幕尺寸版），不影响比例
private func content(_ name: String, _ w: Int, _ h: Int, keepsZoom: Bool = true, frames: Int = 0) -> ImageStageView.Content {
    let image = solid(max(1, w / 8), max(1, h / 8))
    return ImageStageView.Content(url: URL(fileURLWithPath: "/tmp/yilan-zm/\(name)"), image: image,
                                  pixelSize: CGSize(width: w, height: h),
                                  frames: frames > 1 ? Array(repeating: image, count: frames) : [],
                                  frameDurations: frames > 1 ? Array(repeating: 0.1, count: frames) : [],
                                  allowsUpscale: false, identity: ObjectIdentifier(image), keepsZoom: keepsZoom)
}

/// 1000 × 800 的大图区（不上屏）。画面区是去掉四边留白后的 936 × 604，中心 (500, 366)
@MainActor
private func stage() -> ImageStageView {
    let view = ImageStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
    view.layout()
    return view
}

private func carry(_ s: ImageStageView.ZoomSnapshot) -> ZoomCarry? {
    if case .zoomed(let c) = s { return c }
    return nil
}

@Suite("保持放大：位置换算（D2-2）")
struct ZoomGeometryTests {
    private let area = CGRect(x: 32, y: 64, width: 936, height: 604)

    @Test("anchor 和 center 互逆")
    func inverse() {
        for anchor in [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.2, y: 0.8), CGPoint(x: 1, y: 0), CGPoint(x: 0.33, y: 0.1)] {
            let size = CGSize(width: 4000, height: 3000)
            let c = ZoomGeometry.center(anchor: anchor, imageSize: size, in: area)
            let frame = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
            let back = ZoomGeometry.anchor(frame: frame, in: area)
            #expect(abs(back.x - anchor.x) < 1e-9 && abs(back.y - anchor.y) < 1e-9)
        }
    }

    @Test("anchor 夹在 0…1：画面区中心在照片外面时取边")
    func clamped() {
        let a = ZoomGeometry.anchor(frame: CGRect(x: 600, y: -2000, width: 100, height: 100), in: area)
        #expect(a == CGPoint(x: 0, y: 1))
    }
}

@Suite("保持放大：大图区（D2-2）", .serialized)
@MainActor
struct ZoomCarryStageTests {
    @Test("ZM1 第一条：100% 拖到左上角，连换 10 张都保持比例和位置，换图期间从不出现适应窗口；⌘9 之后是适应窗口")
    func carriesTenTimes() throws {
        let view = stage()
        view.setContent(content("0.jpg", 6000, 4000))
        view.apply(.actualSize)
        view.pan(dx: 100_000, dy: 100_000)   // 拖到左上角（夹在边缘上）
        let first = try #require(carry(view.zoomSnapshot))
        #expect(first.scale == 1)
        #expect(first.anchor.x < 0.1 && first.anchor.y < 0.1)
        view.layoutLog = []
        var last = first
        for i in 1...10 {
            view.setContent(content("\(i).jpg", 6000, 4000), carry: last)
            let now = try #require(carry(view.zoomSnapshot))
            #expect(now.scale == 1)
            // 位置相差不超过 1 个像素对应的比例
            #expect(abs(now.anchor.x - first.anchor.x) <= 1.0 / 6000 + 1e-9)
            #expect(abs(now.anchor.y - first.anchor.y) <= 1.0 / 4000 + 1e-9)
            last = now
        }
        #expect(view.layoutLog?.contains(true) == false)   // ZM-08：没有先缩成适应窗口
        view.apply(.fit)
        #expect(view.zoomSnapshot == .fit)
    }

    @Test("ZM-12、ZM-13、ZM-14：横图切竖图比例照旧、按相对位置；贴边不露空白；比窗口小的方向居中")
    func differentShapes() throws {
        let view = stage()
        view.setContent(content("wide.jpg", 6000, 4000))
        view.apply(.percent200)
        let c = try #require(carry(view.zoomSnapshot))
        #expect(c.scale == 2)
        // 竖图：比例照旧
        view.setContent(content("tall.jpg", 3000, 5000), carry: ZoomCarry(scale: 2, anchor: CGPoint(x: 0.3, y: 0.4)))
        let tall = try #require(carry(view.zoomSnapshot))
        #expect(tall.scale == 2)
        #expect(abs(tall.anchor.x - 0.3) < 0.001 && abs(tall.anchor.y - 0.4) < 0.001)
        // 锚在最右下角：会露空白，拉回贴边（右下角贴着视图右下边）
        view.setContent(content("corner.jpg", 4000, 3000), carry: ZoomCarry(scale: 1, anchor: CGPoint(x: 1, y: 1)))
        let corner = try #require(carry(view.zoomSnapshot))
        // 贴边后画面区中心对着离右边 (1000 - 500) 点、离下边 (800 - 366) 点的地方
        #expect(abs(corner.anchor.x - (4000 - 500.0) / 4000) < 0.001)
        #expect(abs(corner.anchor.y - (3000 - 434.0) / 3000) < 0.001)
        // 窄长图：横向在 100% 下比窗口还窄 → 横向居中
        view.setContent(content("strip.jpg", 600, 5000), carry: ZoomCarry(scale: 1, anchor: CGPoint(x: 0.1, y: 0.5)))
        let strip = try #require(carry(view.zoomSnapshot))
        #expect(abs(strip.anchor.x - 0.5) < 0.01)
    }

    @Test("ZM-32：放大着切到一张在这个比例下只能适应窗口的小图，下一张仍保持；用户在小图上回到适应窗口才结束")
    func smallImageIsPassive() throws {
        let view = stage()
        let c = ZoomCarry(scale: 1, anchor: CGPoint(x: 0.2, y: 0.2))
        view.setContent(content("small.png", 400, 300), carry: c)
        #expect(view.zoomSnapshot == .zoomed(c))
        view.setContent(content("big.jpg", 6000, 4000), carry: c)
        #expect(carry(view.zoomSnapshot)?.scale == 1)
        // 用户在小图上按 ⌘9：结束
        view.setContent(content("small2.png", 400, 300), carry: c)
        view.apply(.fit)
        #expect(view.zoomSnapshot == .fit)
        // 用户在小图上改了比例：沿用改过的（ZM-07）
        view.setContent(content("small3.png", 400, 300), carry: c)
        view.apply(.percent200)
        #expect(carry(view.zoomSnapshot)?.scale == 2)
    }

    @Test("ZM-06：Z（适应 / 实际切换）、双击、R 都算回到适应窗口")
    func userResets() throws {
        let view = stage()
        view.setContent(content("a.jpg", 6000, 4000))
        view.apply(.actualSize)
        view.apply(.toggle)
        #expect(view.zoomSnapshot == .fit)
        view.apply(.actualSize)
        view.rotation = 1
        #expect(view.zoomSnapshot == .fit)
        // 带进来的保持放大在小图上，按 R 也结束
        view.rotation = 0
        view.setContent(content("s.png", 300, 200), carry: ZoomCarry(scale: 1, anchor: CGPoint(x: 0.5, y: 0.5)))
        view.rotation = 1
        #expect(view.zoomSnapshot == .fit)
    }

    @Test("ZM-10、ZM-11、ZM-27：视频静帧、动图、出错（没有内容）不套用比例，回答「不适用」")
    func notApplicable() {
        let view = stage()
        let c = ZoomCarry(scale: 1, anchor: CGPoint(x: 0.5, y: 0.5))
        view.setContent(content("clip.mov", 6000, 4000, keepsZoom: false), carry: c)
        #expect(view.zoomSnapshot == .notApplicable)
        view.setContent(content("anim.gif", 6000, 4000, keepsZoom: false, frames: 3), carry: c)
        #expect(view.zoomSnapshot == .notApplicable)
        view.setContent(nil, carry: c)
        #expect(view.zoomSnapshot == .notApplicable)
        view.setContent(content("back.jpg", 6000, 4000), carry: c)
        #expect(view.zoomSnapshot == .zoomed(c))
    }

    @Test("ZM-08：同一个文件换成更清晰的版本，比例和位置不动")
    func sharperVersionKeeps() throws {
        let view = stage()
        view.setContent(content("a.jpg", 6000, 4000))
        view.layoutLog = []
        view.setContent(content("b.jpg", 6000, 4000), carry: ZoomCarry(scale: 1.5, anchor: CGPoint(x: 0.7, y: 0.3)))
        let before = try #require(carry(view.zoomSnapshot))
        view.setContent(content("b.jpg", 6000, 4000))   // 同一个文件、新的 identity
        let after = try #require(carry(view.zoomSnapshot))
        #expect(before == after)
        #expect(view.layoutLog?.contains(true) == false)
    }
}

/// 打开一个含 n 张小 JPEG 和一个视频的文件夹，大图区换成一个不上屏的 ImageStageView
@MainActor
private func zoomModel(_ settings: AppSettings = T5.settings()) throws -> (BrowserModel, ImageStageView, URL) {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-zm-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for i in 1...4 { try CaptureFixtures.jpeg(at: dir.appendingPathComponent("p\(i).jpg"), width: 64, height: 48) }
    try Data(count: 64).write(to: dir.appendingPathComponent("p5.mov"))
    try CaptureFixtures.jpeg(at: dir.appendingPathComponent("p6.jpg"), width: 64, height: 48)
    let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
    m.folderMemory = FolderMemory(fileURL: nil)
    let items = try FolderScanner.scan(folder: dir)
    m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
    let view = stage()
    m.stageView = view
    return (m, view, dir)
}

@Suite("保持放大：模型（D2-2）", .serialized)
@MainActor
struct ZoomCarryModelTests {
    @Test("ZM-22：默认打开；select 之前记下放大的比例和位置，适应窗口时清掉（ZM-05）")
    func selectCaptures() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.settings.keepZoom)
        view.setContent(content("p1.jpg", 6000, 4000))
        view.apply(.percent200)
        m.select(1)
        let c = try #require(m.zoomCarry)
        #expect(c.scale == 2)
        view.setContent(content("p2.jpg", 6000, 4000), carry: m.zoomCarry)
        view.apply(.fit)   // ⌘9
        m.select(2)
        #expect(m.zoomCarry == nil)
    }

    @Test("ZM-10、ZM-11：视频、出错卡片不改记着的，隔着视频回到照片恢复")
    func videoKeeps() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        view.setContent(content("p4.jpg", 6000, 4000))
        view.apply(.actualSize)
        m.select(4)   // p5.mov
        let c = try #require(m.zoomCarry)
        view.setContent(content("p5.mov", 1920, 1080, keepsZoom: false), carry: m.zoomCarry)
        m.select(5)
        #expect(m.zoomCarry == c)
        view.setContent(nil)
        m.select(0)
        #expect(m.zoomCarry == c)
    }

    @Test("ZM-23：关掉开关后立即作废、换图是适应窗口；再打开也不会把关之前的捡回来")
    func switchOff() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        view.setContent(content("p1.jpg", 6000, 4000))
        view.apply(.actualSize)
        m.select(1)
        #expect(m.zoomCarry != nil)
        m.settings.keepZoom = false
        #expect(m.zoomCarry == nil)
        m.select(2)
        #expect(m.zoomCarry == nil)
        m.settings.keepZoom = true
        #expect(m.zoomCarry == nil)
    }

    @Test("ZM-15、ZM-16：换文件夹、进图标视图之后清掉")
    func clearedOnFolderAndGrid() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        view.setContent(content("p1.jpg", 6000, 4000))
        view.apply(.actualSize)
        m.select(1)
        #expect(m.zoomCarry != nil)
        m.setViewMode(.grid)
        #expect(m.zoomCarry == nil)
        m.setViewMode(.gallery)
        view.setContent(content("p2.jpg", 6000, 4000))
        view.apply(.actualSize)
        m.select(2)
        #expect(m.zoomCarry != nil)
        let other = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-zm-other-\(UUID().uuidString)")
        let item = MediaItem(url: other.appendingPathComponent("x.jpg"), format: .standard, fileSize: 1, modificationDate: .distantPast)
        m.apply(FolderScanner.Result(folder: other, items: [item], initialIndex: 0))
        #expect(m.zoomCarry == nil)
    }

    @Test("ZM-17：进编辑清掉，取消编辑后发出回到适应窗口")
    func clearedOnEdit() async throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await T5.waitFor { m.displayed != nil })
        m.zoomCarryState = ZoomCarryState(carry: ZoomCarry(scale: 2, anchor: CGPoint(x: 0.5, y: 0.5)), epoch: m.settings.keepZoomOffCount)
        #expect(m.zoomCarry != nil)
        m.enterEdit()
        #expect(m.edit != nil)
        #expect(m.zoomCarry == nil)
        _ = view
        m.cancelEdit()
        #expect(m.zoomCommand?.action == .fit)
    }

    @Test("ZM-18：幻灯片进行中不保持（carry 恒为 nil、不记）；编辑中也不记")
    func notInEditOrSlideshow() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        view.setContent(content("p1.jpg", 6000, 4000))
        view.apply(.actualSize)
        m.edit = EditSession(item: m.current!, imageSize: PixelSize(CGSize(width: 64, height: 48)), turns: 0)
        m.captureZoomCarry()
        #expect(m.zoomCarry == nil)
        m.edit = nil
        m.captureZoomCarry()
        #expect(m.zoomCarry != nil)
    }

    @Test("ZM-08 ②：放大着换到还没解码的照片，占位图要原图尺寸（先看拍摄信息索引，没有就读文件头）；视频、动图不要")
    func placeholderSize() async throws {
        let (m, _, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = try #require(m.items.first { $0.name == "p2.jpg" })
        let video = try #require(m.items.first { $0.name == "p5.mov" })
        #expect(await m.carriedPixelSize(for: photo) == nil)   // 没放大：不读
        m.zoomCarryState = ZoomCarryState(carry: ZoomCarry(scale: 1, anchor: CGPoint(x: 0.5, y: 0.5)), epoch: m.settings.keepZoomOffCount)
        m.captureRecords[photo.url] = nil
        #expect(await m.carriedPixelSize(for: photo) == CGSize(width: 64, height: 48))
        var record = CaptureRecord()
        record.displayWidth = 6000
        record.displayHeight = 4000
        m.captureRecords[photo.url] = record
        #expect(await m.carriedPixelSize(for: photo) == CGSize(width: 6000, height: 4000))
        #expect(await m.carriedPixelSize(for: video) == nil)
        #expect(!m.carriesZoom(to: video))
    }
}
