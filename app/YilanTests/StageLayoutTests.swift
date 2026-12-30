import AppKit
import Foundation
import Testing
@testable import Yilan

/// 大图区的布局数字（v0.7 VX-01 至 VX-04、VX-22、VX-67、VX-69、VX-89 至 VX-92；技术方案第二部分 3.2）
@Suite("大图区布局：画面区、控制条位置和宽度、信息面板让位")
struct StageLayoutTests {
    @Test("VA2-24：放映时各特效的画框都不碰放映条，平时的位置不变")
    func effectsClearSlideshowBar() {
        for size in [CGSize(width: 640, height: 440), CGSize(width: 972, height: 686), CGSize(width: 1280, height: 800),
                     CGSize(width: 1000, height: 1200), CGSize(width: 2560, height: 1080)] {
            for mode in [StageMode.fill, .fullScreen] {
                let layout = StageLayout(size: size, mode: mode, panelOpen: false, slideshowCount: 82)
                let bar = layout.presentationBar(width: 600).minY
                func bottom(_ effect: ViewingEffect, _ height: (CGSize) -> CGFloat) -> CGFloat {
                    let area = layout.effectRect(effect, stripVisible: false)
                    return area.midY + height(area.size) / 2
                }
                #expect(bottom(.projector) { let l = ProjectorLayout(size: $0); return l.gate.height + 2 * l.lip } <= bar - 16)
                #expect(bottom(.camera) { CameraMechanism.body.height * CameraMechanism.scale(in: $0) } <= bar - 16)
                #expect(bottom(.hall) { HallLayout(size: $0).frame.height } <= bar - 16)
                #expect(bottom(.paper) { SuspendedLayout(size: $0).frame.height } < bar)
                #expect(layout.effectRect(.plain, stripVisible: false) == layout.mediaRect(stripVisible: false))
            }
            let normal = StageLayout(size: size, mode: .normal, panelOpen: false)
            #expect(normal.effectRect(.projector, stripVisible: true) == normal.mediaRect(stripVisible: true))
        }
    }

    @Test("1077：放映信息浮层不缩小画面，不移动放映条和底片。普通铺满仍让位")
    func slideshowPanel() {
        for mode: StageMode in [.fill, .fullScreen] {
            for width: CGFloat in [640, 652, 720, 971, 972, 1280, 1920] {
                let size = CGSize(width: width, height: 800)
                let open = StageLayout(size: size, mode: mode, panelOpen: true, slideshowCount: 48)
                let closed = StageLayout(size: size, mode: mode, panelOpen: false, slideshowCount: 48)
                #expect(!open.avoidsPanel)
                #expect(open.mediaRect(stripVisible: true) == CGRect(origin: .zero, size: size))
                #expect(pictureRect(open, pixel: video16x9) == pictureRect(closed, pixel: video16x9))
                #expect(open.stageCenter(stripVisible: false, hasCurrent: true) == CGPoint(x: width / 2, y: 400))
                #expect(open.barRegion.width == width && open.slideshowWidth == closed.slideshowWidth)
                #expect(open.presentationStrip == closed.presentationStrip)
                #expect(open.presentationBar(width: 600).midX == width / 2)
                #expect(!open.showsRightPager(zoomed: false) && closed.showsRightPager(zoomed: false))
                #expect(open.viewSwitchGalleryInsets(toGrid: true, fromFill: true, stripVisible: false).right == 0)
            }
        }
        let narrow = StageLayout(size: CGSize(width: 640, height: 440), mode: .fill, panelOpen: true, slideshowCount: 1)
        #expect(narrow.slideshowWidth == 608)
        let ordinary = StageLayout(size: window, mode: .fill, panelOpen: true)
        #expect(ordinary.avoidsPanel && ordinary.floatingBarCenterX == 434)
    }

    private let window = CGSize(width: 1200, height: 800)
    private let video16x9 = CGSize(width: 3840, height: 2160)

    private func pictureRect(_ layout: StageLayout, strip: Bool = true, pixel: CGSize) -> CGRect {
        let area = ViewSwitchGeometry.galleryArea(size: layout.size, insets: layout.stageInsets(stripVisible: strip, hasCurrent: true))
        return ViewSwitchGeometry.galleryRect(area: area, pixelSize: pixel, aspect: pixel.width / pixel.height, allowsUpscale: false)
    }

    @Test("VX-01（UI-138 改）：1280 × 800 里 16:9 视频平时是 1074 × 604，不变形；1200 × 800 因为左右 68 是 1064 宽")
    func normalVideoSize() {
        let layout = StageLayout(size: CGSize(width: 1280, height: 800), mode: .normal, panelOpen: false)
        let r = pictureRect(layout, pixel: video16x9)
        #expect(abs(r.width - 1074) <= 1 && r.height == 604)
        #expect(abs(r.width / r.height - 16.0 / 9.0) < 0.01)
        let narrower = pictureRect(StageLayout(size: window, mode: .normal, panelOpen: false), pixel: video16x9)
        #expect(narrower.width == 1064)
    }

    @Test("VX-01（UI-138 改）：平时上 64、左右 68（窗口 ≥ 900）、下 132（缩略图栏）或 24（T 收起），没有当前文件时也是 24")
    func normalInsets() {
        let layout = StageLayout(size: window, mode: .normal, panelOpen: false)
        let withStrip = layout.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(withStrip.top == 64 && withStrip.left == 68 && withStrip.right == 68 && withStrip.bottom == 132)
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

    @Test("UI-89（改 VX-03）：控制条离照片区下边 16：平时 148 / 40（矮窗 132），铺满和全屏 16，浮出缩略图栏时 148")
    func barBottom() {
        #expect(StageLayout.floatingBarBottom(mode: .normal, stripShown: true) == 148)
        #expect(StageLayout.floatingBarBottom(mode: .normal, stripShown: true, short: true) == 132)
        #expect(StageLayout.floatingBarBottom(mode: .normal, stripShown: false) == 40)
        #expect(StageLayout.floatingBarBottom(mode: .fill, stripShown: false) == 16)
        #expect(StageLayout.floatingBarBottom(mode: .fill, stripShown: true) == 148)
        #expect(StageLayout.floatingBarBottom(mode: .fullScreen, stripShown: false) == 16)
        #expect(StageLayout.floatingBarBottom(mode: .fullScreen, stripShown: true) == 148)
    }

    @Test("UI-89（改 VX-04）：控制条宽取 640 和“看图区宽 − 40”中小的那个；停靠时看图区两边各少 16；按窗口居中（VX-02）")
    func barWidth() {
        #expect(StageLayout(size: window, mode: .normal, panelOpen: false).floatingBarWidth == 640)
        #expect(StageLayout(size: CGSize(width: 680, height: 600), mode: .normal, panelOpen: false).floatingBarWidth == 640)
        #expect(StageLayout(size: CGSize(width: 660, height: 600), mode: .normal, panelOpen: false).floatingBarWidth == 620)
        #expect(StageLayout(size: CGSize(width: 660, height: 600), mode: .normal, panelOpen: false, stageInset: 16).floatingBarWidth == 588)
        #expect(StageLayout(size: CGSize(width: 640, height: 440), mode: .fill, panelOpen: false).floatingBarWidth == 600)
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
        // 窄一点：区域 668 → 控制条 628
        let narrow = StageLayout(size: CGSize(width: 1000, height: 700), mode: .fill, panelOpen: true)
        #expect(narrow.floatingBarWidth == 628)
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
        // 没铺满时照旧按平时的画面区（1200 ≥ 900，左右 68，UI-138）
        let plain = grid.viewSwitchGalleryInsets(toGrid: true, fromFill: false, stripVisible: true)
        #expect(NSEdgeInsetsEqual(plain, NSEdgeInsets(top: 64, left: 68, bottom: 132, right: 68)))
        // 去画廊不看 fromFill
        let toGallery = grid.viewSwitchGalleryInsets(toGrid: false, fromFill: true, stripVisible: false)
        #expect(NSEdgeInsetsEqual(toGallery, NSEdgeInsets(top: 64, left: 68, bottom: 24, right: 68)))
        // 铺满 + 信息面板开着：起点是面板左边那块
        let withPanel = StageLayout(size: window, mode: .normal, panelOpen: true)
            .viewSwitchGalleryInsets(toGrid: true, fromFill: true, stripVisible: true)
        #expect(withPanel.right == 332)
        let docked = StageLayout(size: CGSize(width: 968, height: 800), mode: .normal, panelOpen: false,
                                 stageInset: 16, windowWidth: 1200)
        #expect(docked.viewSwitchGalleryArea(toGrid: true, fromFill: true, stripVisible: true)
                == CGRect(x: -232, y: 0, width: 1200, height: 800))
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

/// v0.8 第二轮界面：照片区四周（UI-52）、信息面板浮在照片上（SB-21）、矮窗（UI-53）、翻页键常驻还是靠近才出现
/// （第三轮细节第 48–53 条）、环境光的摆放（UI-50）
@Suite("大图区布局（第二轮界面）")
struct StageLayoutRound2Tests {
    @Test("1077：信息浮层仅遮住右侧面板范围，面板在放映条或底片上方留 12 点")
    func slideshowPanelBounds() {
        for mode: StageMode in [.fill, .fullScreen] {
            for size in [CGSize(width: 640, height: 440), window] {
                let layout = StageLayout(size: size, mode: mode, panelOpen: true, slideshowCount: 2)
                let top = layout.panelTop(showsTopBar: false, menuBarHeight: 0)
                #expect(top == (mode == .fullScreen ? 16 : (size.height < 550 ? 56 : 64)))
                for strip in [false, true] {
                    let chrome = layout.bottomChromeTop(isVideo: false, stripShown: strip, barBottom: 16)
                    #expect(chrome == (strip ? 146 : 67))
                    #expect(layout.bottomToastOffset(isVideo: true, stripVisible: strip, barBottom: 16) == chrome + 12)
                    let panel = layout.panelBounds(top: top, chromeTop: chrome)
                    #expect(panel.maxY == size.height - chrome - 12)
                    #expect(panel.maxX == size.width - 16 && panel.width == 300)
                    #expect(!panel.intersects(layout.presentationBar(width: 600)))
                    if strip { #expect(!panel.intersects(layout.presentationStrip)) }
                    func isStage(_ x: CGFloat, _ y: CGFloat) -> Bool {
                        StageZones.isStage(x: x, yFromTop: y, size: size, mode: mode, stripShown: strip,
                                           topShown: false, infoVisible: true, slideshowCount: 2, slideshowBarWidth: 600)
                    }
                    #expect(!isStage(panel.midX, panel.minY + 1))
                    #expect(!isStage(panel.midX, panel.maxY - 1))
                    #expect(isStage(panel.midX, panel.maxY + 1))
                    #expect(isStage(panel.minX - 1, panel.midY))
                    #expect(!isStage(size.width / 2 + 299, size.height - 30))
                    #expect(isStage(size.width / 2 - 301, size.height - 30))
                }
            }
        }
    }

    private let window = CGSize(width: 1280, height: 800)

    @Test("照片区：上 64、左右 68（窗口 ≥ 900，UI-138）、下 132；矮于 550 时下 116；没有缩略图栏时下 24（UI-52）")
    func mediaRect() {
        let l = StageLayout(size: window, mode: .normal, panelOpen: false)
        #expect(l.mediaRect(stripVisible: true) == CGRect(x: 68, y: 64, width: 1144, height: 604))
        #expect(l.mediaRect(stripVisible: false).maxY == CGFloat(800 - 24))
        let short = StageLayout(size: CGSize(width: 640, height: 440), mode: .normal, panelOpen: false)
        #expect(short.short && short.stripBottomInset == 116 && short.dockHeight == 102 && short.dockBottom == 10)
        #expect(short.mediaRect(stripVisible: true).maxY == CGFloat(440 - 116))
        #expect(!l.short && l.dockHeight == 116 && l.dockBottom == 8 && l.dockTop == 124)
    }

    @Test("信息面板浮在照片上：开着和关着时照片区、照片大小位置都一样（SB-21；UI-60 的让位 2026-12-19 取消）")
    func panelFloats() {
        let closed = StageLayout(size: window, mode: .normal, panelOpen: false)
        let open = StageLayout(size: window, mode: .normal, panelOpen: true)
        #expect(open.mediaRect(stripVisible: true) == closed.mediaRect(stripVisible: true))
        #expect(open.mediaRect(stripVisible: true) == CGRect(x: 68, y: 64, width: 1144, height: 604))
        let docked = StageLayout(size: CGSize(width: 1280 - 232, height: 800), mode: .normal, panelOpen: true, stageInset: 16,
                                 windowWidth: 1280)
        #expect(docked.mediaRect(stripVisible: true).maxX == CGFloat(1280 - 232 - 68))
        let px = CGSize(width: 6000, height: 4000)
        #expect(StageLayout.fittedRect(pixelSize: px, in: open.mediaRect(stripVisible: true), allowsUpscale: false)
                == StageLayout.fittedRect(pixelSize: px, in: closed.mediaRect(stripVisible: true), allowsUpscale: false))
        // 右翻页键仍然靠在面板左边 16，不被面板盖住
        #expect(open.rightArrowX + StageLayout.arrowSize / 2 == open.panelLeft - 16)
    }

    @Test("适应窗口的照片：按比例最大、不放大超过 100%、居中")
    func fitted() {
        let area = CGRect(x: 32, y: 64, width: 1216, height: 604)
        let big = StageLayout.fittedRect(pixelSize: CGSize(width: 6000, height: 4000), in: area, allowsUpscale: false)
        #expect(abs(big.height - 604) < 0.01 && abs(big.width - 906) < 0.01 && abs(big.midX - area.midX) < 0.01)
        let small = StageLayout.fittedRect(pixelSize: CGSize(width: 400, height: 300), in: area, allowsUpscale: false)
        #expect(small.size == CGSize(width: 400, height: 300))
        #expect(StageLayout.fittedRect(pixelSize: .zero, in: area, allowsUpscale: false) == .zero)
    }

    @Test("翻页键：照片外留白 ≥ 68 时常驻，不够时靠近才出现；放大时 ≥ 900 两边常驻、< 900 两边都靠近才出现；面板开着且放大时没有右键（第 48–54 条、UI-143、UI-144）")
    func pagerRests() {
        let l = StageLayout(size: window, mode: .normal, panelOpen: false)
        // 3:2 照片在 1216 × 604 里 906 宽：两边各留 187，常驻
        let photo = StageLayout.fittedRect(pixelSize: CGSize(width: 6000, height: 4000), in: l.mediaRect(stripVisible: true),
                                           allowsUpscale: false)
        #expect(l.pagerRests(photo: photo, zoomed: false) == (true, true))
        // 窄窗（< 900，照片区左右 32）里全景照片贴到照片区左右：不够 68，靠近才出现
        let narrow = StageLayout(size: CGSize(width: 720, height: 800), mode: .normal, panelOpen: false)
        let pano = StageLayout.fittedRect(pixelSize: CGSize(width: 12000, height: 2000), in: narrow.mediaRect(stripVisible: true),
                                          allowsUpscale: false)
        #expect(narrow.pagerRests(photo: pano, zoomed: false) == (false, false))
        // ≥ 900 时照片区本身离边 68，全景照片也常驻
        let widePano = StageLayout.fittedRect(pixelSize: CGSize(width: 12000, height: 2000), in: l.mediaRect(stripVisible: true),
                                              allowsUpscale: false)
        #expect(l.pagerRests(photo: widePano, zoomed: false) == (true, true))
        #expect(l.pagerRests(photo: photo, zoomed: true) == (true, true))
        #expect(narrow.pagerRests(photo: pano, zoomed: true) == (false, false))
        // 打不开、还没出画面：常驻
        #expect(l.pagerRests(photo: nil, zoomed: false) == (true, true))
        // 信息面板开着：右边按面板左边算
        let open = StageLayout(size: window, mode: .normal, panelOpen: true)
        #expect(open.pagerRightEdge == 1280 - 316 && open.showsRightPager(zoomed: false) && !open.showsRightPager(zoomed: true))
        #expect(l.showsRightPager(zoomed: true))
        // 正好 68 算够
        let edge = CGRect(x: 68, y: 100, width: 1280 - 136, height: 300)
        #expect(l.pagerRests(photo: edge, zoomed: false) == (true, true))
    }

    @Test("翻页键靠近的范围：离左边或右边（面板左边）80 以内，标题栏和缩略图栏不算")
    func peekZone() {
        let zone = StagePagers.Zone(top: 52, bottom: 800 - 124, right: 1280)
        #expect(zone.side(of: CGPoint(x: 79, y: 300)) == .left)
        #expect(zone.side(of: CGPoint(x: 1280 - 79, y: 300)) == .right)
        #expect(zone.side(of: CGPoint(x: 640, y: 300)) == nil)
        #expect(zone.side(of: CGPoint(x: 20, y: 30)) == nil)
        #expect(zone.side(of: CGPoint(x: 20, y: 760)) == nil)
        let withPanel = StagePagers.Zone(top: 52, bottom: 676, right: 964)
        #expect(withPanel.side(of: CGPoint(x: 900, y: 300)) == .right && withPanel.side(of: CGPoint(x: 1000, y: 300)) == nil)
    }
}

/// 翻页键“靠近才出现”在右边不出来（v0.8 第二轮合并后验收）：984 宽停靠边栏、1280 宽开信息面板时，
/// 鼠标进右侧 80 点内右键不淡入。判断区按这一层（从边栏右边开始）算，跟踪区盖住整块
@Suite("翻页键：右边的靠近范围和鼠标跟踪区")
@MainActor
struct PagerPeekTests {
    @Test("缩略图栏展开时重新核对静止指针是否仍在翻页区")
    func stripChangesPagerZone() {
        let layout = StageLayout(size: CGSize(width: 752, height: 700), mode: .normal, panelOpen: false, stageInset: 16)
        let left = StagePagers.Pager(x: 38, mode: .peek, enabled: true)
        var inputs = StagePagers.PointerInputs(zone: layout.pagerZone(stripShown: false), left: left, right: nil, y: 350)
        let point = CGPoint(x: 40, y: 660)
        #expect(inputs.zone.side(of: point) == .left)
        let previous = inputs
        inputs.zone = layout.pagerZone(stripShown: true)
        #expect(inputs != previous)
        #expect(inputs.zone.side(of: point) == nil)
    }

    @Test("984 宽停靠边栏：这一层 752 宽，右边 80 点内落在右侧，左边照旧")
    func dockedNarrow() {
        let l = StageLayout(size: CGSize(width: 984 - 232, height: 700), mode: .normal, panelOpen: false, stageInset: 16)
        let zone = l.pagerZone(stripShown: true)
        #expect(zone.right == 752 && zone.top == Theme.titleBarHeight && zone.bottom == 700 - 124)
        #expect(zone.side(of: CGPoint(x: 752 - 1, y: 300)) == .right)
        #expect(zone.side(of: CGPoint(x: 752 - 79, y: 300)) == .right)
        #expect(zone.side(of: CGPoint(x: 752 - 81, y: 300)) == nil)
        #expect(zone.side(of: CGPoint(x: 76, y: 300)) == .left)
        #expect(zone.side(of: CGPoint(x: 84, y: 300)) == nil)
        // 缩略图栏收起：一直到底
        #expect(l.pagerZone(stripShown: false).bottom == 700)
    }

    @Test("1280 宽停靠边栏开信息面板：右边那条线是面板左边（这一层 1048 − 316 = 732），面板上面不算")
    func dockedWithPanel() {
        let l = StageLayout(size: CGSize(width: 1280 - 232, height: 800), mode: .normal, panelOpen: true, stageInset: 16)
        let zone = l.pagerZone(stripShown: true)
        #expect(zone.right == 732)
        #expect(zone.side(of: CGPoint(x: 700, y: 400)) == .right)
        #expect(zone.side(of: CGPoint(x: 731, y: 400)) == .right)
        #expect(zone.side(of: CGPoint(x: 740, y: 400)) == nil)
        #expect(zone.side(of: CGPoint(x: 40, y: 400)) == .left)
        // 不停靠、开面板：1280 − 316 = 964
        let free = StageLayout(size: CGSize(width: 1280, height: 800), mode: .normal, panelOpen: true)
        #expect(free.pagerZone(stripShown: true).side(of: CGPoint(x: 930, y: 400)) == .right)
        // 铺满时面板不让位，右边是窗口右边
        let fill = StageLayout(size: CGSize(width: 1280, height: 800), mode: .fill, panelOpen: true)
        #expect(fill.pagerZone(stripShown: false).right == 1280 && fill.pagerZone(stripShown: false).top == Theme.titleBarHeight)
        #expect(StageLayout(size: CGSize(width: 1280, height: 800), mode: .fullScreen, panelOpen: false).pagerZone(stripShown: false).top == 0)
    }

    @Test("跟踪区按整块的 bounds 建，不靠 visibleRect；改大小、系统要求更新后仍只有一个，盖到最右边")
    func trackerAreaCoversBounds() throws {
        let view = PointerTracker.TrackerView(frame: .zero)
        #expect(view.trackingAreas.isEmpty)
        view.setFrameSize(NSSize(width: 752, height: 700))
        var area = try #require(view.trackingAreas.first)
        #expect(view.trackingAreas.count == 1 && area.rect == NSRect(x: 0, y: 0, width: 752, height: 700))
        #expect(!area.options.contains(.inVisibleRect) && area.options.contains(.mouseMoved) && area.options.contains(.mouseEnteredAndExited))
        view.setFrameSize(NSSize(width: 1048, height: 800))
        view.updateTrackingAreas()
        area = try #require(view.trackingAreas.first)
        #expect(view.trackingAreas.count == 1 && area.rect.maxX == 1048 && area.rect.maxY == 800)
    }

    @Test("放进窗口、这一层从 232 开始：鼠标在窗口右侧时报的是这一层的坐标，落在右侧")
    func trackerReportsRightSide() throws {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 984, height: 700),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = PointerTracker.TrackerView(frame: NSRect(x: 232, y: 0, width: 752, height: 700))
        window.contentView?.addSubview(view)
        // 进了窗口就有跟踪区，不用等系统调 updateTrackingAreas
        #expect(view.trackingAreas.count == 1 && view.trackingAreas.first?.rect.width == 752)
        var reported: [CGPoint?] = []
        view.onMove = { reported.append($0) }
        let zone = StageLayout(size: CGSize(width: 752, height: 700), mode: .normal, panelOpen: false, stageInset: 16).pagerZone(stripShown: true)
        for x in [944.0, 260.0] {
            let event = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: x, y: 350), modifierFlags: [],
                                                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                        eventNumber: 0, clickCount: 0, pressure: 0))
            view.mouseMoved(with: event)
        }
        let right = try #require(reported.first ?? nil), left = try #require(reported.last ?? nil)
        #expect(right.x == 712 && zone.side(of: right) == .right)
        #expect(left.x == 28 && zone.side(of: left) == .left)
        view.mouseExited(with: try #require(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
                                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                              clickCount: 0, pressure: 0)))
        #expect(reported.count == 3 && reported[2] == nil)
        window.close()
    }
}

/// 氛围铺满窗口（v0.8 8.27，UI-126 至 UI-137，画板 565）：0.7 的小图算法、铺法、暗角，标题栏和缩略图栏后面压暗的两层
@Suite("氛围：0.7 的小图、铺满看图那一层、压暗的两层")
struct AmbientBackdropTests {
    /// 一张纯色的图（sRGB）
    private func solid(_ w: Int, _ h: Int, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// 读出 sRGB 里某个像素的 RGB（0–255）
    private func pixel(_ image: CGImage, x: Int, y: Int) -> [Int] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let o = (y * image.width + x) * 4
        return [Int(data[o]), Int(data[o + 1]), Int(data[o + 2])]
    }

    @Test("小图参数照 0.7：96 像素宽、模糊 4.5、饱和 1.7、RGB × 0.5（UI-127）")
    func parameters() {
        #expect(AmbientRenderer.width == 96)
        #expect(AmbientRenderer.blurRadius == 4.5)
        #expect(AmbientRenderer.saturation == 1.7)
        #expect(AmbientRenderer.dim == 0.5)
    }

    @Test("缩略图 320 × 240 → 96 × 72；纯白在线性光里减半，屏幕上约 188；边上不发黑（UI-127）")
    func renderSizeAndBrightness() throws {
        let white = try #require(AmbientRenderer.render(solid(320, 240, r: 1, g: 1, b: 1)))
        #expect(white.width == 96 && white.height == 72)
        for (x, y) in [(48, 36), (0, 0), (95, 71)] {
            let p = pixel(white, x: x, y: y)
            #expect(p.allSatisfy { abs($0 - 188) <= 2 }, "\(x),\(y): \(p)")
        }
        // 竖图：宽 96，高按比例
        let tall = try #require(AmbientRenderer.render(solid(240, 320, r: 0.2, g: 0.5, b: 0.8)))
        #expect(tall.width == 96 && tall.height == 128)
        // 彩色：角上和中间一样（clampedToExtent 后模糊，边上不掺进透明）
        let red = try #require(AmbientRenderer.render(solid(320, 240, r: 0.9, g: 0.2, b: 0.1)))
        let center = pixel(red, x: 48, y: 36), corner = pixel(red, x: 0, y: 0)
        #expect(zip(center, corner).allSatisfy { abs($0 - $1) <= 1 })
        // 亮度减半：比原色暗（红通道 0.9 在屏幕上是 230；饱和拉高后再减半，仍比原色暗）
        #expect(center[0] < 230 && center[2] < 20)
    }

    @Test("铺法：框是这一层的 1.36 倍、居中；暗角横半径 = 宽 × 1.2、纵半径 = 高 × 0.9，中心在 50%、45%（UI-128）")
    func placement() {
        let size = CGSize(width: 1280, height: 800)
        let frame = AmbientBackdrop.imageFrame(size)
        #expect(abs(frame.width - 1740.8) < 0.01 && abs(frame.height - 1088) < 0.01)
        #expect(abs(frame.midX - 640) < 0.01 && abs(frame.midY - 400) < 0.01)
        #expect(abs(frame.minX + 230.4) < 0.01 && abs(frame.minY + 144) < 0.01)
        let v = AmbientBackdrop.vignetteFrame(size)
        #expect(v.width == 1280 * 2.4 && v.height == 800 * 1.8)
        #expect(v.midX == 640 && v.midY == 360)
        #expect(Look.ambientVignetteClearUntil == 0.4 && Look.ambientVignetteEdge == 0.5)
        // 停靠边栏（232）：只铺边栏右边那一层，框按这一层算
        let docked = AmbientBackdrop.imageFrame(CGSize(width: 1048, height: 800))
        #expect(abs(docked.midX - 524) < 0.01 && abs(docked.width - 1048 * 1.36) < 0.01)
        #expect(Look.ambientFade == 0.5 && Look.ambientFadeReduced == 0.15)
    }

    @Test("压暗的两层：#0E0F10，上面离顶 0·78%、44·76%、64·56%、96·24%、136·0；下面离底 0·74%、112·70%、132·60%、164·30%、196·0（UI-130）")
    func scrims() {
        #expect(Look.topScrim.map(\.offset) == [0, 44, 64, 96, 136])
        #expect(Look.topScrim.map(\.opacity) == [0.78, 0.76, 0.56, 0.24, 0])
        #expect(Look.bottomScrim.map(\.offset) == [0, 112, 132, 164, 196])
        #expect(Look.bottomScrim.map(\.opacity) == [0.74, 0.70, 0.60, 0.30, 0])
        // 中间按相邻两档线性插值
        #expect(abs(Look.scrimOpacity(Look.topScrim, at: 80) - 0.40) < 1e-9)
        #expect(abs(Look.scrimOpacity(Look.topScrim, at: 22) - 0.77) < 1e-9)
        #expect(Look.scrimOpacity(Look.topScrim, at: 136) == 0 && Look.scrimOpacity(Look.topScrim, at: 300) == 0)
        #expect(abs(Look.scrimOpacity(Look.bottomScrim, at: 148) - 0.45) < 1e-9)
        // 换成渐变点：上面那层从上往下，下面那层反过来（离底 196 在渐变的 0 处）
        let top = AmbientScrims.gradientStops(Look.topScrim, fromTop: true)
        let topExpected: [CGFloat] = [0, 44.0 / 136, 64.0 / 136, 96.0 / 136, 1]
        #expect(top.map(\.location) == topExpected)
        let bottom = AmbientScrims.gradientStops(Look.bottomScrim, fromTop: false)
        let bottomExpected: [CGFloat] = [0, 1 - 164.0 / 196, 1 - 132.0 / 196, 1 - 112.0 / 196, 1]
        #expect(bottom.map(\.location) == bottomExpected)
    }

    /// WCAG 相对亮度（sRGB 0–255）
    private func luminance(_ c: [Double]) -> Double {
        let l = c.map { v -> Double in
            let s = v / 255
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }

    private func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    @Test("VA5 网格滚过白色缩略图时，目录菜单展开仍有 4.5∶1 对比度；减少透明度时整个顶栏不透底")
    func gridTitleContrast() {
        let stops = Look.gridTopScrim(solid: false)
        let solid = Look.gridTopScrim(solid: true)
        // 白色缩略图上叠 #0E0F10 顶带，再叠菜单打开时的白色 14% 底。不依赖文字阴影。
        for y: CGFloat in [10, 28, 46] {
            let shade = Look.scrimOpacity(stops, at: y)
            let behind = [14.0, 15, 16].map { ($0 * shade + 255 * (1 - shade)) * 0.86 + 255 * 0.14 }
            #expect(contrast([255, 255, 255], behind) >= 4.5)
            #expect(shade <= 0.75)
            #expect(Look.scrimOpacity(solid, at: y) == 1)
        }
        #expect(Look.scrimOpacity(solid, at: Theme.titleBarHeight) == 1)
        #expect(Look.scrimOpacity(stops, at: 74) == 0 && Look.scrimOpacity(solid, at: 74) == 0)
    }

    @Test("理论最差（纯白照片，氛围是线性 0.5 的灰）：标题栏字、信息行字后面仍 ≥ 4.5∶1（UI-136）")
    func worstCaseContrast() {
        let ambient = 188.0, scrim = [14.0, 15, 16]
        func behind(_ opacity: Double) -> [Double] { scrim.map { $0 * opacity + ambient * (1 - opacity) } }
        // 标题栏的字都在离顶 44 以内：至少压 76%
        let title = behind(Look.scrimOpacity(Look.topScrim, at: 44))
        #expect(contrast([0xF4, 0xF4, 0xF5], title) >= 4.5)      // 文件夹名
        #expect(contrast([0xE1, 0xE2, 0xE3], title) >= 4.5)      // 筛选
        // 信息行离底 96–112：至少压 70%
        let info = behind(Look.scrimOpacity(Look.bottomScrim, at: 112))
        #expect(contrast([0xF3, 0xF4, 0xF5], info) >= 4.5)       // 文件名
        #expect(contrast([0xBC, 0xBE, 0xC1], info) >= 4.5)       // 尺寸、大小、格式
    }
}

/// 翻页键不压画面（v0.8 8.28，UI-138 至 UI-142，画板 566 推荐做法；数字对照 566-compare-sizes）
@Suite("翻页键不压画面：照片区左右留白和翻页键显示方式")
struct PagerGutterTests {
    private struct Case {
        let window: CGSize
        let docked: Bool
        let pixel: CGSize
        let shown: CGSize
        let mode: PagerMode
    }

    private let r3x2 = CGSize(width: 6000, height: 4000), r4x3 = CGSize(width: 4032, height: 3024)
    private let r16x9 = CGSize(width: 3840, height: 2160), r2x3 = CGSize(width: 4000, height: 6000)

    private func layout(_ window: CGSize, docked: Bool, panelOpen: Bool = false) -> StageLayout {
        let sidebar: CGFloat = docked ? 232 : 0
        return StageLayout(size: CGSize(width: window.width - sidebar, height: window.height), mode: .normal, panelOpen: panelOpen,
                           stageInset: docked ? 16 : 0, windowWidth: window.width)
    }

    @Test("各窗口下画面大小、两侧翻页键常驻还是靠近才出现（566-compare-sizes 推荐那一列）")
    func sizes() {
        let w1280 = CGSize(width: 1280, height: 800), w984 = CGSize(width: 984, height: 700)
        let w900 = CGSize(width: 900, height: 660), w899 = CGSize(width: 899, height: 660)
        let w720 = CGSize(width: 720, height: 800), w640 = CGSize(width: 640, height: 472)
        let cases: [Case] = [
            .init(window: w1280, docked: false, pixel: r3x2, shown: CGSize(width: 906, height: 604), mode: .always),
            .init(window: w1280, docked: false, pixel: r4x3, shown: CGSize(width: 805, height: 604), mode: .always),
            .init(window: w1280, docked: false, pixel: r16x9, shown: CGSize(width: 1074, height: 604), mode: .always),
            .init(window: w1280, docked: false, pixel: r2x3, shown: CGSize(width: 403, height: 604), mode: .always),
            .init(window: w1280, docked: true, pixel: r3x2, shown: CGSize(width: 906, height: 604), mode: .always),
            .init(window: w1280, docked: true, pixel: r16x9, shown: CGSize(width: 912, height: 513), mode: .always),
            .init(window: w984, docked: true, pixel: r3x2, shown: CGSize(width: 616, height: 411), mode: .always),
            .init(window: w984, docked: true, pixel: r4x3, shown: CGSize(width: 616, height: 462), mode: .always),
            .init(window: w984, docked: true, pixel: r16x9, shown: CGSize(width: 616, height: 347), mode: .always),
            .init(window: w984, docked: true, pixel: r2x3, shown: CGSize(width: 336, height: 504), mode: .always),
            .init(window: w900, docked: false, pixel: r3x2, shown: CGSize(width: 696, height: 464), mode: .always),
            .init(window: w900, docked: false, pixel: r16x9, shown: CGSize(width: 764, height: 430), mode: .always),
            .init(window: w899, docked: false, pixel: r16x9, shown: CGSize(width: 825, height: 464), mode: .peek),
            .init(window: w899, docked: false, pixel: r3x2, shown: CGSize(width: 696, height: 464), mode: .always),
            .init(window: w720, docked: false, pixel: r3x2, shown: CGSize(width: 656, height: 437), mode: .peek),
            .init(window: w720, docked: false, pixel: r4x3, shown: CGSize(width: 656, height: 492), mode: .peek),
            .init(window: w720, docked: false, pixel: r16x9, shown: CGSize(width: 656, height: 369), mode: .peek),
            .init(window: w720, docked: false, pixel: r2x3, shown: CGSize(width: 403, height: 604), mode: .always),
            .init(window: w640, docked: false, pixel: r3x2, shown: CGSize(width: 438, height: 292), mode: .always),
            .init(window: w640, docked: false, pixel: r16x9, shown: CGSize(width: 519, height: 292), mode: .peek),
            .init(window: w640, docked: false, pixel: r2x3, shown: CGSize(width: 195, height: 292), mode: .always),
        ]
        for c in cases {
            let l = layout(c.window, docked: c.docked)
            let rect = StageLayout.fittedRect(pixelSize: c.pixel, in: l.mediaRect(stripVisible: true), allowsUpscale: false)
            let label = "\(c.window) docked=\(c.docked) \(c.pixel)"
            #expect(abs(rect.width.rounded() - c.shown.width) <= 1 && abs(rect.height.rounded() - c.shown.height) <= 1, "\(label): \(rect.size)")
            // 照片和视频一样（UI-140）
            for video in [false, true] {
                let modes = l.pagerModes(photo: rect, zoomed: false, video: video)
                #expect(modes.left == c.mode && modes.right == c.mode, "\(label) video=\(video): \(modes)")
            }
        }
    }

    @Test("窗口 ≥ 900 左右各 68（停靠时从边栏右边算），键离画面至少 8；< 900 照旧 32 / 48；铺满、全屏 0（UI-138、UI-142）")
    func gutters() {
        for (width, docked) in [(1280.0, false), (1280, true), (984, true), (900, false)] {
            let l = layout(CGSize(width: width, height: 800), docked: docked)
            #expect(l.wideGutters && l.imageSideInset == 68)
            let area = l.mediaRect(stripVisible: true)
            #expect(area.minX == 68 && l.size.width - area.maxX == 68)
            // 左键 16–60，离照片区 8
            #expect(area.minX - (l.leftArrowX + StageLayout.arrowSize / 2) == 8)
            #expect((l.rightArrowX - StageLayout.arrowSize / 2) - area.maxX == 8)
        }
        let narrow = layout(CGSize(width: 899, height: 800), docked: false)
        #expect(!narrow.wideGutters && narrow.imageSideInset == 32)
        // 停靠时窗口宽按整个窗口算（这一层 899 − 232 宽不算）
        let dockedNarrow = StageLayout(size: CGSize(width: 899 - 232, height: 800), mode: .normal, panelOpen: false, stageInset: 16, windowWidth: 899)
        #expect(dockedNarrow.imageSideInset == 48)
        #expect(StageLayout(size: CGSize(width: 1048, height: 800), mode: .normal, panelOpen: false, stageInset: 16, windowWidth: 1280).imageSideInset == 68)
        for mode in [StageMode.fill, .fullScreen] {
            let l = StageLayout(size: CGSize(width: 1280, height: 800), mode: mode, panelOpen: false, windowWidth: 1280)
            #expect(l.imageSideInset == 0 && !l.wideGutters)
        }
        // 上 64、下 132 / 116 / 24 不变
        let l = layout(CGSize(width: 1280, height: 800), docked: false)
        let i = l.stageInsets(stripVisible: true, hasCurrent: true)
        #expect(i.top == 64 && i.bottom == 132 && l.stageInsets(stripVisible: false, hasCurrent: true).bottom == 24)
        #expect(layout(CGSize(width: 640, height: 472), docked: false).stageInsets(stripVisible: true, hasCurrent: true).bottom == 116)
    }

    @Test("开关信息面板：照片区不变，右键在面板左边 16；1280 不停靠 3∶2 横图右键 904–948（UI-141）")
    func panel() {
        let closed = layout(CGSize(width: 1280, height: 800), docked: false)
        let open = layout(CGSize(width: 1280, height: 800), docked: false, panelOpen: true)
        #expect(open.mediaRect(stripVisible: true) == closed.mediaRect(stripVisible: true))
        #expect(closed.rightArrowX + 22 == 1264 && open.rightArrowX - 22 == 904 && open.rightArrowX + 22 == 948)
        #expect(open.leftArrowX == closed.leftArrowX)
        // 984 停靠时按 I 边栏先收起（SB-39）：照片区按不停靠算，左右各 68
        let free984 = layout(CGSize(width: 984, height: 700), docked: false, panelOpen: true)
        #expect(free984.mediaRect(stripVisible: true).minX == 68)
        let photo = StageLayout.fittedRect(pixelSize: CGSize(width: 6000, height: 4000), in: free984.mediaRect(stripVisible: true),
                                           allowsUpscale: false)
        #expect(free984.pagerModes(photo: photo, zoomed: false, video: false) == (.always, .always))
        #expect(free984.rightArrowX - 22 == CGFloat(608))   // 984 − 316 − 16 − 44
    }

    @Test("放大着：窗口 ≥ 900 两个键常驻、在 68 的留白里，放大的画面只画在照片区里不压键；< 900、铺满、全屏照旧靠近才出现（UI-143、UI-144）")
    func zoomed() {
        let photo = CGSize(width: 900, height: 600)
        // 1280 × 800 不停靠，200% 看 900 × 600 的照片：左键 16–60、右键 1220–1264 一直显示（UI-143 的例子）
        let l = layout(CGSize(width: 1280, height: 800), docked: false)
        let fitted = StageLayout.fittedRect(pixelSize: photo, in: l.mediaRect(stripVisible: true), allowsUpscale: false)
        #expect(l.pagerModes(photo: fitted, zoomed: true, video: false) == (.always, .always))
        #expect(l.leftArrowX - 22 == 16 && l.leftArrowX + 22 == 60 && l.rightArrowX - 22 == 1220 && l.rightArrowX + 22 == 1264)
        #expect(l.showsRightPager(zoomed: true))
        // 放大的画面裁在照片区里：左右各 68，键离画面 8，压不到
        for strip in [true, false] {
            let clip = l.zoomedClip(stripVisible: strip, hasCurrent: true)
            #expect(clip == l.mediaRect(stripVisible: strip))
            #expect(clip.minX == 68 && clip.maxX == 1280 - 68)
            #expect(clip.minX - (l.leftArrowX + 22) == 8 && (l.rightArrowX - 22) - clip.maxX == 8)
        }
        // 停靠、984 停靠、正好 900：一样常驻，裁切框从边栏右边算 68
        for (width, docked) in [(1280.0, true), (984, true), (900, false)] {
            let d = layout(CGSize(width: width, height: 800), docked: docked)
            let rect = StageLayout.fittedRect(pixelSize: photo, in: d.mediaRect(stripVisible: true), allowsUpscale: false)
            #expect(d.pagerModes(photo: rect, zoomed: true, video: false) == (.always, .always), "\(width) docked=\(docked)")
            #expect(d.zoomedClip(stripVisible: true, hasCurrent: true).minX == 68)
            #expect(d.zoomedClip(stripVisible: true, hasCurrent: true).minX - (d.leftArrowX + 22) == 8)
        }
        // 窗口 < 900：两边都靠近才出现（停靠时窗口宽按整个窗口算）
        for (width, docked) in [(899.0, false), (720, false), (640, false), (899, true)] {
            let n = layout(CGSize(width: width, height: 800), docked: docked)
            let rect = StageLayout.fittedRect(pixelSize: photo, in: n.mediaRect(stripVisible: true), allowsUpscale: false)
            #expect(n.pagerModes(photo: rect, zoomed: true, video: false) == (.peek, .peek), "\(width) docked=\(docked)")
            // 适应窗口时照旧按留白算（竖图左右够 68 就常驻），只有放大着变成靠近才出现
            let tall = StageLayout.fittedRect(pixelSize: CGSize(width: 400, height: 600), in: n.mediaRect(stripVisible: true), allowsUpscale: false)
            #expect(n.pagerModes(photo: tall, zoomed: false, video: false) == (.always, .always))
        }
        // 铺满、全屏：照旧靠近才出现（UI-142）
        for mode in [StageMode.fill, .fullScreen] {
            let e = StageLayout(size: CGSize(width: 1280, height: 800), mode: mode, panelOpen: false, windowWidth: 1280)
            #expect(e.pagerModes(photo: fitted, zoomed: true, video: false) == (.peek, .peek))
        }
        // 放大着开着信息面板：不画右键，左键照 UI-143 / UI-144
        let open = layout(CGSize(width: 1280, height: 800), docked: false, panelOpen: true)
        #expect(!open.showsRightPager(zoomed: true))
        #expect(open.pagerModes(photo: fitted, zoomed: true, video: false).left == .always)
        let openNarrow = layout(CGSize(width: 720, height: 800), docked: false, panelOpen: true)
        #expect(!openNarrow.showsRightPager(zoomed: true))
        #expect(openNarrow.pagerModes(photo: fitted, zoomed: true, video: false).left == .peek)
    }

    @Test("放大着拉窗口跨过 900：键的显示方式跟着窗口宽度换，鼠标不动、离开键时显不显示只看新的方式（UI-145）")
    func zoomedAcross900() {
        let photo = CGSize(width: 900, height: 600)
        var modes: [PagerMode] = []
        for width in [1280.0, 900, 899, 720, 899, 900, 1280] {
            let l = layout(CGSize(width: width, height: 800), docked: false)
            let rect = StageLayout.fittedRect(pixelSize: photo, in: l.mediaRect(stripVisible: true), allowsUpscale: false)
            let m = l.pagerModes(photo: rect, zoomed: true, video: false)
            #expect(m.left == m.right)
            modes.append(m.left)
        }
        #expect(modes == [.always, .always, .peek, .peek, .peek, .always, .always])
        // 鼠标没靠近：常驻时跟着平时的控件显示，换成靠近才出现就藏起来；鼠标在键旁边时一直显示，换的那一下不闪
        typealias A = NavArrow
        #expect(A.isShown(mode: .always, near: false, barVisible: true, focused: false, chromeVisible: true))
        #expect(!A.isShown(mode: .peek, near: false, barVisible: true, focused: false, chromeVisible: true))
        #expect(A.isShown(mode: .always, near: true, barVisible: true, focused: false, chromeVisible: true))
        #expect(A.isShown(mode: .peek, near: true, barVisible: true, focused: false, chromeVisible: true))
    }
}
