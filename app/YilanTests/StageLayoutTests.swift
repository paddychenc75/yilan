import AppKit
import Foundation
import Testing
@testable import Yilan

/// 大图区的布局数字（v0.7 VX-01 至 VX-04、VX-22、VX-67、VX-69、VX-89 至 VX-92；技术方案第二部分 3.2）
@Suite("大图区布局：画面区、控制条位置和宽度、信息面板让位")
struct StageLayoutTests {
    private let window = CGSize(width: 1200, height: 800)
    private let video16x9 = CGSize(width: 3840, height: 2160)

    private func pictureRect(_ layout: StageLayout, strip: Bool = true, pixel: CGSize) -> CGRect {
        let area = ViewSwitchGeometry.galleryArea(size: layout.size, insets: layout.stageInsets(stripVisible: strip, hasCurrent: true))
        return ViewSwitchGeometry.galleryRect(area: area, pixelSize: pixel, aspect: pixel.width / pixel.height, allowsUpscale: false)
    }

    @Test("VX-01：1200 × 800 里 16:9 视频平时是 1074 × 604（宽不小于 1070），不变形")
    func normalVideoSize() {
        let layout = StageLayout(size: window, mode: .normal, panelOpen: false)
        let r = pictureRect(layout, pixel: video16x9)
        #expect(r.width >= 1070)
        #expect(abs(r.width - 1074) <= 1 && r.height == 604)
        #expect(abs(r.width / r.height - 16.0 / 9.0) < 0.01)
    }

    @Test("VX-01：平时上 64、左右 32、下 132（缩略图栏）或 24（T 收起），没有当前文件时也是 24")
    func normalInsets() {
        let layout = StageLayout(size: window, mode: .normal, panelOpen: false)
        let withStrip = layout.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(withStrip.top == 64 && withStrip.left == 32 && withStrip.right == 32 && withStrip.bottom == 132)
        #expect(layout.stageInsets(stripVisible: false, hasCurrent: true).bottom == 24)
        #expect(layout.stageInsets(stripVisible: true, hasCurrent: false).bottom == 24)
    }

    @Test("VX-08：画面区的参数里没有「是不是视频」「在不在播」，照片和视频的画面区相同")
    func sameForPhotoAndVideo() {
        // stageInsets 只有 stripVisible、hasCurrent 两个参数：签名本身就保证了这一条；这里再核对开关面板不影响平时的画面区（VX-92）
        for mode in [StageMode.normal, .fullScreen] {
            let a = StageLayout(size: window, mode: mode, panelOpen: false).stageInsets(stripVisible: true, hasCurrent: true)
            let b = StageLayout(size: window, mode: mode, panelOpen: true).stageInsets(stripVisible: true, hasCurrent: true)
            #expect(NSEdgeInsetsEqual(a, b))
        }
    }

    @Test("VX-22：铺满时四边为 0，16:9 视频是 1200 × 675，上下各留 62；按 T 收起与否都一样（VX-31）")
    func fillSize() {
        let layout = StageLayout(size: window, mode: .fill, panelOpen: false)
        for strip in [true, false] {
            let i = layout.stageInsets(stripVisible: strip, hasCurrent: true)
            #expect(i.top == 0 && i.left == 0 && i.bottom == 0 && i.right == 0)
            let r = pictureRect(layout, strip: strip, pixel: video16x9)
            // galleryRect 取整到整点：62.5 → 62，高 675 → 676
            #expect(r.width == 1200 && abs(r.height - 675) <= 1)
            #expect(abs(r.minY - 62) <= 0.5)
        }
        // 3:2 照片在 1280 × 800 里上下贴边（设计稿 430）
        let photo = pictureRect(StageLayout(size: CGSize(width: 1280, height: 800), mode: .fill, panelOpen: false),
                                pixel: CGSize(width: 6000, height: 4000))
        #expect(photo.height == 800 && photo.width == 1200)
    }

    @Test("全屏四边为 0")
    func fullScreenInsets() {
        let i = StageLayout(size: window, mode: .fullScreen, panelOpen: true).stageInsets(stripVisible: true, hasCurrent: true)
        #expect(i.top == 0 && i.left == 0 && i.bottom == 0 && i.right == 0)
    }

    @Test("VX-03：控制条底边距 平时 144 / 36，铺满和全屏 16，浮出缩略图栏时 144")
    func barBottom() {
        #expect(StageLayout.floatingBarBottom(mode: .normal, stripShown: true) == 144)
        #expect(StageLayout.floatingBarBottom(mode: .normal, stripShown: false) == 36)
        #expect(StageLayout.floatingBarBottom(mode: .fill, stripShown: false) == 16)
        #expect(StageLayout.floatingBarBottom(mode: .fill, stripShown: true) == 144)
        #expect(StageLayout.floatingBarBottom(mode: .fullScreen, stripShown: false) == 16)
        #expect(StageLayout.floatingBarBottom(mode: .fullScreen, stripShown: true) == 144)
    }

    @Test("VX-04：控制条宽最多 640，窗口窄于 704 时是窗口宽 − 64；按窗口居中（VX-02）")
    func barWidth() {
        #expect(StageLayout(size: window, mode: .normal, panelOpen: false).floatingBarWidth == 640)
        #expect(StageLayout(size: CGSize(width: 704, height: 600), mode: .normal, panelOpen: false).floatingBarWidth == 640)
        #expect(StageLayout(size: CGSize(width: 680, height: 600), mode: .normal, panelOpen: false).floatingBarWidth == 616)
        #expect(StageLayout(size: CGSize(width: 640, height: 440), mode: .fill, panelOpen: false).floatingBarWidth == 576)
        for mode in [StageMode.normal, .fill, .fullScreen] {
            #expect(StageLayout(size: window, mode: mode, panelOpen: false).floatingBarCenterX == 600)
        }
        // 平时信息面板浮在上面，控制条仍按整个窗口居中（VX-92）
        #expect(StageLayout(size: window, mode: .normal, panelOpen: true).floatingBarCenterX == 600)
    }

    @Test("VX-89：铺满 + 信息面板、宽 1200 时右边让 332，画面和控制条在左边那块里居中，宽度按这块算")
    func fillAvoidsPanel() {
        let layout = StageLayout(size: window, mode: .fill, panelOpen: true)
        #expect(StageLayout.fillPanelAvoid == 332)
        #expect(layout.avoidsPanel)
        let i = layout.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(i.right == 332 && i.left == 0 && i.top == 0 && i.bottom == 0)
        #expect(layout.barRegion.minX == 0 && layout.barRegion.width == 868)
        #expect(layout.floatingBarWidth == 640)
        #expect(layout.floatingBarCenterX == 434)
        let r = pictureRect(layout, pixel: video16x9)
        #expect(abs(r.midX - 434) <= 1 && r.width == 868)
        // 窄一点：区域 668 → 控制条 604
        let narrow = StageLayout(size: CGSize(width: 1000, height: 700), mode: .fill, panelOpen: true)
        #expect(narrow.floatingBarWidth == 604)
    }

    @Test("VX-91：面板左边不足 320（宽 640 剩 308）时不让，面板盖在画面上，控制条按整个窗口")
    func fillTooNarrowToAvoid() {
        let layout = StageLayout(size: CGSize(width: 640, height: 600), mode: .fill, panelOpen: true)
        #expect(!layout.avoidsPanel)
        #expect(layout.stageInsets(stripVisible: true, hasCurrent: true).right == 0)
        #expect(layout.barRegion.width == 640)
        // 正好 320 时让
        #expect(StageLayout(size: CGSize(width: 652, height: 600), mode: .fill, panelOpen: true).avoidsPanel)
    }

    @Test("VX-97：全屏时面板开着也不让")
    func fullScreenDoesNotAvoid() {
        let layout = StageLayout(size: window, mode: .fullScreen, panelOpen: true)
        #expect(!layout.avoidsPanel)
        #expect(layout.barRegion.width == 1200)
    }

    @Test("大播放钮在画面区的中心")
    func stageCenter() {
        #expect(StageLayout(size: window, mode: .normal, panelOpen: false).stageCenter(stripVisible: true, hasCurrent: true)
            == CGPoint(x: 600, y: 64 + (800 - 64 - 132) / 2))
        #expect(StageLayout(size: window, mode: .fill, panelOpen: false).stageCenter(stripVisible: true, hasCurrent: true)
            == CGPoint(x: 600, y: 400))
        #expect(StageLayout(size: window, mode: .fill, panelOpen: true).stageCenter(stripVisible: true, hasCurrent: true)
            == CGPoint(x: 434, y: 400))
    }

    @Test("信息面板：铺满且让位时不算控制条，按缩略图栏在不在算")
    func panelBottomWhenAvoiding() {
        let layout = StageLayout(size: window, mode: .fill, panelOpen: true)
        #expect(layout.bottomChromeTop(isVideo: true, stripShown: false, barBottom: 16) == 0)
        #expect(layout.bottomChromeTop(isVideo: true, stripShown: true, barBottom: 144) == 132)
        let full = StageLayout(size: window, mode: .fullScreen, panelOpen: true)
        #expect(full.bottomChromeTop(isVideo: true, stripShown: false, barBottom: 16) == 62)
    }

    @Test("VX-88：铺满时按 G，过渡图从铺满的画面区起飞（开关那一刻已经关了，布局已是平时的）")
    func viewSwitchFromFill() {
        // 按 G 之后图标视图那一侧的布局是平时的
        let grid = StageLayout(size: window, mode: .normal, panelOpen: false)
        let fromFill = grid.viewSwitchGalleryInsets(toGrid: true, fromFill: true, stripVisible: true)
        #expect(NSEdgeInsetsEqual(fromFill, NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)))
        #expect(pictureRectFrom(fromFill) == CGRect(x: 0, y: 62, width: 1200, height: 676))   // 取整到整点，同 fillSize
        // 没铺满时照旧按平时的画面区
        let plain = grid.viewSwitchGalleryInsets(toGrid: true, fromFill: false, stripVisible: true)
        #expect(NSEdgeInsetsEqual(plain, NSEdgeInsets(top: 64, left: 32, bottom: 132, right: 32)))
        // 去画廊不看 fromFill
        let toGallery = grid.viewSwitchGalleryInsets(toGrid: false, fromFill: true, stripVisible: false)
        #expect(NSEdgeInsetsEqual(toGallery, NSEdgeInsets(top: 64, left: 32, bottom: 24, right: 32)))
        // 铺满 + 信息面板开着：起点是面板左边那块
        let withPanel = StageLayout(size: window, mode: .normal, panelOpen: true)
            .viewSwitchGalleryInsets(toGrid: true, fromFill: true, stripVisible: true)
        #expect(withPanel.right == 332)
    }

    private func pictureRectFrom(_ insets: NSEdgeInsets) -> CGRect {
        let area = ViewSwitchGeometry.galleryArea(size: window, insets: insets)
        return ViewSwitchGeometry.galleryRect(area: area, pixelSize: video16x9, aspect: 16.0 / 9, allowsUpscale: false)
    }

    // 阶段 5 设计稿对照（画板 405、407）：VX-22 铺满时画面一边贴边，小于窗口的视频也放大上去
    @Test("VX-22、VX-23、VX-94：铺满时照片、视频都放大到一边贴边；全屏时视频同样、照片照 0.6；平时照 0.6 不放大超过 100%")
    func upscaleRule() {
        #expect(BrowserModel.upscalesToEdge(mode: .fill, kind: .video))
        #expect(BrowserModel.upscalesToEdge(mode: .fill, kind: .image))
        #expect(BrowserModel.upscalesToEdge(mode: .fullScreen, kind: .video))
        #expect(!BrowserModel.upscalesToEdge(mode: .fullScreen, kind: .image))
        #expect(!BrowserModel.upscalesToEdge(mode: .normal, kind: .video))
        #expect(!BrowserModel.upscalesToEdge(mode: .normal, kind: .image))
    }

    @MainActor
    @Test("VX-22：1800 × 1100 的窗口里 720p 视频铺满时是 1800 × 1013（141%），平时仍是 100%（1280 × 720）")
    func stageUpscalesSmallVideo() {
        let ctx = CGContext(data: nil, width: 16, height: 9, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        let content = ImageStageView.Content(url: URL(fileURLWithPath: "/tmp/yilan-vx22/river.mp4"), image: image,
                                             pixelSize: CGSize(width: 1280, height: 720), frames: [], frameDurations: [],
                                             allowsUpscale: false, identity: ObjectIdentifier(image))
        let view = ImageStageView(frame: NSRect(x: 0, y: 0, width: 1800, height: 1100))
        view.layout()
        var frame: CGRect?
        var zoom: ZoomState?
        view.onImageFrame = { frame = $0 }
        view.onZoomChanged = { zoom = $0 }
        view.setContent(content)
        // 平时的布局：四边留白，不放大超过 100%
        #expect(frame?.size == CGSize(width: 1280, height: 720) && zoom?.percent == 100)
        // 铺满：四边为 0，一边贴边（和 ImageStage.updateNSView 一样先设开关、再改留白）
        view.upscalesToEdge = true
        view.fitInsets = NSEdgeInsetsZero
        view.flushFitRelayout()
        // 取整到整点（integral 向外扩）：1012.5 高、上下各 43.75 → 1014
        #expect(frame?.width == 1800 && abs((frame?.height ?? 0) - 1012.5) <= 2)
        #expect(zoom?.percent == 141 && zoom?.isFit == true)
        // 留白不变、只换开关（全屏里换到视频）也会重排
        view.upscalesToEdge = false
        view.flushFitRelayout()
        #expect(frame?.size == CGSize(width: 1280, height: 720))
    }
}
