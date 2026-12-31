import AppKit
import Testing
@testable import Yilan

// 小图适应窗口（v0.8.2 FT1）：图片比照片区小时也放大到占满；还能缩回 100%。视频平时不变

@MainActor
@Suite("小图适应窗口：放大到占满")
struct SmallImageFitTests {
    private final class Report { var frame: CGRect?; var zoom: ZoomState? }

    /// 1000 × 800 的大图区（不上屏），画面区 936 × 604
    private func stage() -> (ImageStageView, Report) {
        let view = ImageStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        view.layout()
        let report = Report()
        view.onImageFrame = { report.frame = $0 }
        view.onZoomChanged = { report.zoom = $0 }
        return (view, report)
    }

    private func content(_ name: String, _ w: Int, _ h: Int, upscale: Bool = true) -> ImageStageView.Content {
        let ctx = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        return ImageStageView.Content(url: URL(fileURLWithPath: "/tmp/yilan-ft/\(name)"), image: image,
                                      pixelSize: CGSize(width: w, height: h), frames: [], frameDurations: [],
                                      allowsUpscale: upscale, identity: ObjectIdentifier(image), keepsZoom: true)
    }

    @Test("图片在哪种布局里都能放大到占满；视频只在铺满、全屏时")
    func rule() {
        for mode in [StageMode.normal, .fill, .fullScreen] { #expect(BrowserModel.fitsUpscaled(mode: mode, kind: .image)) }
        #expect(!BrowserModel.fitsUpscaled(mode: .normal, kind: .video))
        #expect(BrowserModel.fitsUpscaled(mode: .fill, kind: .video) && BrowserModel.fitsUpscaled(mode: .fullScreen, kind: .video))
    }

    @Test("400 × 300 的图占满画面区的高（201%）；实际大小回到 100%，再按适应窗口又占满")
    func fitAndActual() {
        let (view, r) = stage()
        view.setContent(content("small.png", 400, 300))
        #expect(r.zoom?.percent == 201 && r.zoom?.isFit == true && r.zoom?.canZoomOut == true)
        #expect(abs((r.frame?.height ?? 0) - 604) <= 2)
        view.apply(.actualSize)
        #expect(r.zoom == ZoomState(percent: 100, isFit: false, canZoomIn: true, canZoomOut: false))
        #expect(r.frame?.size == CGSize(width: 400, height: 300))
        view.apply(.zoomOut)
        #expect(r.zoom?.percent == 100)
        view.apply(.fit)
        #expect(r.zoom?.percent == 201 && r.zoom?.isFit == true)
    }

    @Test("双击：占满 ↔ 100%；适应窗口正好是 100% 的图换到 200%")
    func toggle() {
        let (view, r) = stage()
        view.setContent(content("small.png", 400, 300))
        view.apply(.toggle)
        #expect(r.zoom?.percent == 100 && r.zoom?.isFit == false)
        view.apply(.toggle)
        #expect(r.zoom?.isFit == true)
        view.setContent(content("exact.png", 936, 604))
        view.apply(.toggle)
        #expect(r.zoom?.percent == 200)
    }

    @Test("大图不变：缩到适应窗口为止")
    func bigUnchanged() {
        let (view, r) = stage()
        view.setContent(content("big.jpg", 6000, 4000))
        #expect(r.zoom?.percent == 15 && r.zoom?.isFit == true && r.zoom?.canZoomOut == false)
        view.apply(.actualSize)
        for _ in 0..<20 { view.apply(.zoomOut) }
        #expect(r.zoom?.isFit == true && r.zoom?.percent == 15)
    }

    @Test("平时的视频不变：小视频最多 100%")
    func videoUnchanged() {
        let (view, r) = stage()
        view.setContent(content("clip.mp4", 400, 300, upscale: false))
        #expect(r.zoom?.percent == 100 && r.zoom?.isFit == true && r.zoom?.canZoomOut == false)
    }

    @Test("保持放大：100% 的大图切到小图也是 100%，再到大图比例和位置不变；比 100% 小的比例到小图上按适应窗口")
    func carried() {
        let (view, r) = stage()
        let one = ZoomCarry(scale: 1, anchor: CGPoint(x: 0.2, y: 0.2))
        view.setContent(content("small.png", 400, 300), carry: one)
        #expect(r.zoom?.percent == 100 && r.zoom?.isFit == false)
        #expect(view.zoomSnapshot == .zoomed(one))
        let half = ZoomCarry(scale: 0.5, anchor: CGPoint(x: 0.2, y: 0.2))
        view.setContent(content("small2.png", 400, 300), carry: half)
        #expect(r.zoom?.isFit == true)
        #expect(view.zoomSnapshot == .zoomed(half))
    }
}

extension SmallImageFitTests {
    @Test("VA5-24 至 VA5-26：窗口内按屏幕像素计，侧栏开合保留 200% 与左右锚点")
    func devicePixelZoom() throws {
        let size = NSSize(width: 1000, height: 800)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let (view, report) = stage()
        window.contentView = view
        view.setContent(content("landscape.jpg", 1920, 1080))
        let fit = try #require(report.zoom?.percent)
        view.apply(.actualSize)
        #expect(report.zoom?.percent == 100)
        #expect(report.zoom?.fitPercent == fit)
        view.apply(.percent200)
        view.pan(dx: -200, dy: -80)
        let before = try #require(report.frame)
        #expect(report.zoom?.percent == 200)
        #expect(before.width * window.backingScaleFactor == 3840)
        let inset = view.fitInsets
        view.fitInsets = NSEdgeInsets(top: inset.top, left: inset.left + 232, bottom: inset.bottom, right: inset.right)
        let moved = try #require(report.frame)
        #expect(abs(moved.midX - before.midX - 116) <= 1)
        view.fitInsets = inset
        #expect(report.frame == before)
        #expect(report.zoom?.percent == 200)
    }

    @Test("VA5-28、VA5-29：常用档和固定步长可逆，跨过适应位置时停在适应")
    func zoomLadder() {
        var scale: CGFloat = 1
        for percent in [125, 150, 175, 200] {
            scale = PhotoZoomStep.presets.target(scale: scale, fit: 0.42, increasing: true)
            #expect(scale == CGFloat(percent) / 100)
        }
        for percent in [175, 150, 125, 100] {
            scale = PhotoZoomStep.presets.target(scale: scale, fit: 0.42, increasing: false)
            #expect(scale == CGFloat(percent) / 100)
        }
        for step in [PhotoZoomStep.ten, .quarter, .half] {
            let next = step.target(scale: 1, fit: 0.42, increasing: true)
            #expect(next == CGFloat(100 + step.rawValue) / 100)
            #expect(step.target(scale: next, fit: 0.42, increasing: false) == 1)
        }
        #expect(PhotoZoomStep.half.target(scale: 1, fit: 0.64, increasing: false) == 0.64)
        #expect(PhotoZoomStep.presets.target(scale: 3, fit: 3.5, increasing: true) == 3.5)
        #expect(PhotoZoomStep.presets.target(scale: 32, fit: 0.42, increasing: true) == 32)
    }

    @Test("VA5-30：缩放步长单独保存，无法识别的值沿用常用档位")
    func zoomStepPersistence() throws {
        let name = "zoom-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.photoZoomStep == .presets)
        let oldSize = settings.gridSize
        settings.photoZoomStep = .quarter
        let restored = AppSettings(defaults: defaults)
        #expect(restored.photoZoomStep == .quarter)
        #expect(restored.gridSize == oldSize)
        defaults.set(44, forKey: AppSettings.Key.photoZoomStep)
        #expect(AppSettings(defaults: defaults).photoZoomStep == .presets)
    }
}
