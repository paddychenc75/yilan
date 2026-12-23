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
