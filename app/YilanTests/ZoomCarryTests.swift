import AppKit
import Foundation
import Testing
@testable import Yilan

// 换图保持放大（ZM）：v0.7 做的，v0.8 ZM3 去掉过，v0.8.2 按用户反馈恢复（设置里可关，默认开）。
// 前两组测位置换算和大图区（临时查看 RAW 的 JPEG ↔ RAW 也用，PR-233），第三组测换图的各条路径，第四组测开关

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

@Suite("带过去的比例和位置：位置换算")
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

@Suite("带过去的比例和位置：大图区", .serialized)
@MainActor
struct ZoomCarryStageTests {
    @Test("带着比例和位置连换 10 次都不变，换的时候从不出现适应窗口；⌘9 之后是适应窗口")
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
        view.pan(dx: 0, dy: 0)   // 算用户动过：读的是画面实际的位置，不是带进来的
        let corner = try #require(carry(view.zoomSnapshot))
        // 贴边后画面区中心对着离右边 (1000 - 500) 点、离下边 (800 - 366) 点的地方
        #expect(abs(corner.anchor.x - (4000 - 500.0) / 4000) < 0.001)
        #expect(abs(corner.anchor.y - (3000 - 434.0) / 3000) < 0.001)
        // 窄长图：横向在 100% 下比窗口还窄 → 横向居中
        view.setContent(content("strip.jpg", 600, 5000), carry: ZoomCarry(scale: 1, anchor: CGPoint(x: 0.1, y: 0.5)))
        view.pan(dx: 0, dy: 0)
        let strip = try #require(carry(view.zoomSnapshot))
        #expect(abs(strip.anchor.x - 0.5) < 0.01)
    }

    @Test("横图贴着左上角放大，中间夹竖图、窄长图、小图再到横图：位置一点不偏；在竖图上拖过就用拖过的")
    func noDriftThroughOtherShapes() throws {
        let view = stage()
        view.setContent(content("a.jpg", 4000, 3000))
        view.apply(.actualSize)
        view.pan(dx: 100_000, dy: 100_000)   // 贴着左上角
        let first = try #require(carry(view.zoomSnapshot))
        for (name, w, h) in [("tall.jpg", 3000, 4000), ("strip.jpg", 600, 5000), ("small.png", 400, 300), ("b.jpg", 4000, 3000)] {
            view.setContent(content(name, w, h), carry: carry(view.zoomSnapshot))
            #expect(carry(view.zoomSnapshot) == first, "\(name)")
        }
        view.pan(dx: 0, dy: 0)
        let last = try #require(carry(view.zoomSnapshot))   // 画面真正停的位置
        #expect(abs(last.anchor.x - first.anchor.x) < 0.001 && abs(last.anchor.y - first.anchor.y) < 0.001)
        view.setContent(content("tall2.jpg", 3000, 4000), carry: last)
        view.pan(dx: -400, dy: -400)
        let moved = try #require(carry(view.zoomSnapshot))
        #expect(moved.anchor.x > first.anchor.x + 0.05 && moved.anchor.y > first.anchor.y + 0.05)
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

/// 打开一个含 5 张小 JPEG 和一个视频的文件夹，大图区换成一个不上屏的 ImageStageView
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

/// 大图区最近一次报上来的缩放状态（顶部的百分比、缩放菜单的勾按它显示）
@MainActor
private final class ZoomReport {
    var state: ZoomState?
}

/// 像 RootView 那样换上 current 这一张：照片当 6000 × 4000，视频不放大；带的是 m.stageCarry
@MainActor
private func show(_ m: BrowserModel, _ view: ImageStageView) throws {
    let item = try #require(m.current)
    let video = item.kind == .video
    view.setContent(content(item.name, 6000, 4000, keepsZoom: !video), carry: m.stageCarry)
}

/// 1000 × 800 的大图区里 6000 × 4000 适应窗口的比例：min(936 / 6000, 604 / 4000) ≈ 15%
private let fitPercent = 15

@Suite("切换图片时保持放大（v0.8.2 恢复）", .serialized)
@MainActor
struct ZoomKeepOnSwitchTests {
    /// 放大到 200%、拖一下，再换一张：新的一张是同样的比例和位置，顶部百分比不变
    private func zoomThenSwitch(_ m: BrowserModel, _ view: ImageStageView, _ report: ZoomReport,
                                _ label: String, _ switching: () throws -> Void) throws {
        let before = m.current
        view.apply(.fit)
        view.apply(.percent200)
        view.pan(dx: 300, dy: -200)
        let zoomed = try #require(carry(view.zoomSnapshot), "\(label)：没放大上")
        try switching()
        #expect(m.current != before, "\(label)：没换图")
        view.layoutLog = []
        try show(m, view)
        let now = try #require(carry(view.zoomSnapshot), "\(label)：放大丢了")
        #expect(now.scale == 2 && abs(now.anchor.x - zoomed.anchor.x) < 0.001 && abs(now.anchor.y - zoomed.anchor.y) < 0.001, "\(label)")
        #expect(report.state?.isFit == false && report.state?.percent == 200, "\(label)：\(String(describing: report.state))")
        #expect(view.layoutLog?.contains(true) == false, "\(label)：中间出现过适应窗口")
    }

    @Test("ZM-02 至 ZM-04：← →、滚轮、点缩略图、点翻页键、Home、End、“前往”菜单换图，都保持比例和位置")
    func everyWay() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let report = ZoomReport()
        view.onZoomChanged = { report.state = $0 }
        try show(m, view)
        try zoomThenSwitch(m, view, report, "→") { m.next() }
        try zoomThenSwitch(m, view, report, "←") { m.previous() }
        try zoomThenSwitch(m, view, report, "滚轮") { m.step(1) }
        try zoomThenSwitch(m, view, report, "点缩略图") { m.select(3) }
        try zoomThenSwitch(m, view, report, "End") { m.last() }
        try zoomThenSwitch(m, view, report, "Home") { m.first() }
        let right = try T5.key(124, "\u{F703}", .function)
        try zoomThenSwitch(m, view, report, "按键 →") { #expect(m.handleKey(right)) }
    }

    @Test("ZM-05、ZM-06：没放大时换图是适应窗口；放大着换过图，回到适应窗口后再换，后面都是适应窗口")
    func fitStaysFit() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, view)
        m.next()
        try show(m, view)
        #expect(view.zoomSnapshot == .fit)
        view.apply(.actualSize)
        m.next()
        try show(m, view)
        #expect(carry(view.zoomSnapshot)?.scale == 1)
        view.apply(.fit)
        for _ in 0..<2 {
            m.previous()
            try show(m, view)
            #expect(view.zoomSnapshot == .fit && m.stageCarry == nil)
        }
    }

    @Test("ZM-10、ZM-11、ZM-27：视频、动图、打不开的文件不放大，隔着它们回到照片恢复原来的比例和位置")
    func throughVideo() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.select(3)
        try show(m, view)
        view.apply(.percent200)
        view.pan(dx: 200, dy: 100)
        let zoomed = try #require(carry(view.zoomSnapshot))
        m.select(4)   // p5.mov
        try show(m, view)
        #expect(view.zoomSnapshot == .notApplicable)
        view.setContent(nil, carry: m.stageCarry)   // 打不开：没有画面
        m.select(5)
        #expect(m.stageCarry == zoomed)
        view.setContent(content("anim.gif", 6000, 4000, keepsZoom: false, frames: 3), carry: m.stageCarry)
        m.select(0)
        try show(m, view)
        #expect(carry(view.zoomSnapshot)?.scale == 2)
    }

    @Test("RV-14：看视频时用菜单或快捷键放大了，标题栏的缩放照 UI-112 仍是灰的，但写实际的比例（200%），不是适应窗口的比例")
    func videoZoomedTitleShowsActualPercent() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        // 像 RootView 那样：大图区报上来的缩放状态写进 model.zoomState，标题栏按它算
        view.onZoomChanged = { m.zoomState = $0 }
        func title() -> TitleZoom? {
            TitleZoom.make(grid: m.isGrid, hasCurrent: m.current != nil, failed: m.failure != nil,
                           video: m.current?.kind == .video, showsActive: true, state: m.zoomState)
        }
        m.select(4)
        #expect(m.current?.kind == .video)
        try show(m, view)
        #expect(title() == .disabled(percent: fitPercent))
        // “显示 › 放大”、⌘+ 走 model.zoom → zoomCommand → 大图区（ImageStage 把命令交给 apply）
        view.apply(.percent200)
        #expect(m.zoomState?.isFit == false)
        #expect(title() == .disabled(percent: 200))
        #expect(title()?.isEnabled == false)
        view.apply(.actualSize)
        #expect(title() == .disabled(percent: 100))
        view.apply(.fit)
        #expect(title() == .disabled(percent: fitPercent))
    }

    @Test("ZM-03：评星后自动跳到下一张、按住 ⇧ 评星跳下一张，都保持放大")
    func ratingAdvance() async throws {
        let settings = T5.settings()
        settings.autoAdvanceAfterRating = true
        let (m, view, dir) = try zoomModel(settings)
        defer { try? FileManager.default.removeItem(at: dir) }
        m.keymapStore = KeymapStore(keymap: .standard, layout: try #require(KeyLayout.load(id: "com.apple.keylayout.ABC")))
        _ = await T5.waitFor { m.ratingsLoaded }
        let report = ZoomReport()
        view.onZoomChanged = { report.state = $0 }
        try show(m, view)
        try zoomThenSwitch(m, view, report, "评星自动跳") { m.rateCurrent(3, fromKeyboard: true) }
        settings.autoAdvanceAfterRating = false
        let shift3 = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0,
                                                   context: nil, characters: "#", charactersIgnoringModifiers: "#", isARepeat: false,
                                                   keyCode: T5.digitKeyCodes[3]!))
        try zoomThenSwitch(m, view, report, "⇧ 评星跳") { #expect(m.handleKey(shift3)) }
        await m.ratingWriter.waitUntilIdle()
        _ = await T5.waitFor { m.pendingRatingWrites == 0 }
    }

    @Test("ZM-03：放大着删除当前这一张，自动显示的下一张保持放大")
    func afterDelete() async throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, view)
        let victim = try #require(m.current)
        view.apply(.percent200)
        m.requestDelete()
        if m.pendingDelete != nil { m.confirmDelete() }
        #expect(await T5.waitFor { m.current != nil && m.current != victim && !m.trashBusy })
        try show(m, view)
        #expect(carry(view.zoomSnapshot)?.scale == 2)
    }

    @Test("不切图时放大照旧；同一个文件换成更清晰的版本、开关信息面板，比例和位置不变")
    func sameImageKeeps() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, view)
        view.apply(.percent200)
        view.pan(dx: 120, dy: 80)
        let zoomed = try #require(carry(view.zoomSnapshot))
        #expect(zoomed.scale == 2)
        // 同一个文件、新的 identity（屏幕尺寸 → 原始分辨率）
        let name = try #require(m.current?.name)
        view.setContent(content(name, 6000, 4000), carry: m.stageCarry)
        #expect(view.zoomSnapshot == .zoomed(zoomed))
        // 开关信息面板：照片区不变（UI-52、UI-138），模型不发缩放命令
        let command = m.zoomCommand
        m.setInfoVisible(true)
        m.setInfoVisible(false)
        #expect(m.zoomCommand == command)
        #expect(view.zoomSnapshot == .zoomed(zoomed))
    }

    @Test("ZM-15、ZM-16：换文件夹、进图标视图、回欢迎页之后是适应窗口")
    func clearedOnFolderAndGrid() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        func zoomAndSwitch(to index: Int) throws {
            try show(m, view)
            view.apply(.actualSize)
            m.select(index)
            #expect(m.zoomCarry != nil)
        }
        try zoomAndSwitch(to: 1)
        m.setViewMode(.grid)
        #expect(m.zoomCarry == nil)
        m.setViewMode(.gallery)
        view.setContent(nil)
        try zoomAndSwitch(to: 2)
        // 大图区还放大着上一个文件夹的照片时换文件夹
        try show(m, view)
        let other = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-zm-other-\(UUID().uuidString)")
        let item = MediaItem(url: other.appendingPathComponent("x.jpg"), format: .standard, fileSize: 1, modificationDate: .distantPast)
        m.apply(FolderScanner.Result(folder: other, items: [item], initialIndex: 0))
        #expect(m.zoomCarry == nil)
        m.zoomCarryState = ZoomCarryState(carry: ZoomCarry(scale: 2, anchor: CGPoint(x: 0.5, y: 0.5)), epoch: m.settings.keepZoomOffCount)
        m.closeFolder()
        #expect(m.zoomCarry == nil)
    }

    @Test("ZM-18：放大着开始幻灯片，幻灯片里和退出之后都是适应窗口")
    func slideshowFits() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, view)
        view.apply(.actualSize)
        m.select(1)
        #expect(m.stageCarry != nil)
        m.toggleSlideshow()
        #expect(m.slideshow != nil && m.stageCarry == nil && m.zoomCommand?.action == .fit)
        m.stopSlideshow(.auto)
        #expect(m.slideshow == nil && m.stageCarry == nil)
    }

    @Test("回到适应窗口后筛选到一张都没有，再清除筛选：还是适应窗口，不会捡回更早的放大")
    func emptyResultDoesNotRevive() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, view)
        view.apply(.actualSize)
        m.next()
        try show(m, view)
        view.apply(.fit)
        m.select(nil)
        #expect(m.stageCarry == nil)
    }

    @Test("ZM-08：放大着换到还没解码的照片，占位图要原图尺寸；没放大、视频不要")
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

@Suite("切换图片时保持放大：开关", .serialized)
@MainActor
struct ZoomKeepSettingTests {
    @Test("ZM-22：默认打开；0.7 存过“关”的，升级后仍是关；存过“开”的是开")
    func defaultsAndOldChoice() {
        #expect(AppSettings(defaults: T5.suite().defaults).keepZoom)
        for old in [true, false] {
            let suite = T5.suite()
            suite.defaults.set(old, forKey: "keepZoom")
            #expect(AppSettings(defaults: suite.defaults).keepZoom == old)
        }
        #expect(!AppSettings.retiredKeys.contains("keepZoom"))
    }

    @Test("ZM-23：关掉后换图回到适应窗口，立即生效；再打开不会把关之前的捡回来；不写文件")
    func switchOff() throws {
        let (m, view, dir) = try zoomModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = try T5.snapshot(dir)
        try show(m, view)
        view.apply(.actualSize)
        m.next()
        #expect(m.stageCarry != nil)
        m.settings.keepZoom = false
        #expect(m.stageCarry == nil)
        try show(m, view)
        #expect(view.zoomSnapshot == .fit)
        view.apply(.percent200)
        m.next()
        try show(m, view)
        #expect(view.zoomSnapshot == .fit)
        m.settings.keepZoom = true
        #expect(m.stageCarry == nil)
        #expect(try T5.snapshot(dir) == before)
    }
}
