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

/// v0.8 第二轮界面：照片区四周（UI-52）、信息面板让位（UI-60 至 UI-62）、矮窗（UI-53）、翻页键常驻还是靠近才出现
/// （第三轮细节第 48–53 条）、环境光的摆放（UI-50）
@Suite("大图区布局（第二轮界面）")
struct StageLayoutRound2Tests {
    private let window = CGSize(width: 1280, height: 800)

    @Test("照片区：上 64、左右 32、下 132；矮于 550 时下 116；没有缩略图栏时下 24（UI-52）")
    func mediaRect() {
        let l = StageLayout(size: window, mode: .normal, panelOpen: false)
        #expect(l.mediaRect(stripVisible: true, avoidPanel: false) == CGRect(x: 32, y: 64, width: 1216, height: 604))
        #expect(l.mediaRect(stripVisible: false, avoidPanel: false).maxY == CGFloat(800 - 24))
        let short = StageLayout(size: CGSize(width: 640, height: 440), mode: .normal, panelOpen: false)
        #expect(short.short && short.stripBottomInset == 116 && short.dockHeight == 102 && short.dockBottom == 10)
        #expect(short.mediaRect(stripVisible: true, avoidPanel: false).maxY == CGFloat(440 - 116))
        #expect(!l.short && l.dockHeight == 116 && l.dockBottom == 8 && l.dockTop == 124)
        // 解码按不让位的照片区算：开关面板不重新解码
        let open = StageLayout(size: window, mode: .normal, panelOpen: true)
        #expect(open.decodeRect(stripVisible: true) == l.mediaRect(stripVisible: true, avoidPanel: false))
    }

    @Test("让位：平时、适应窗口、照片、面板开着才让；放大、视频、铺满、全屏、图标视图、幻灯片、编辑都不让（UI-60 至 UI-62）")
    func avoidance() {
        func avoid(open: Bool = true, mode: StageMode = .normal, grid: Bool = false, fit: Bool = true, video: Bool = false,
                   slideshow: Bool = false, editing: Bool = false) -> Bool {
            StageLayout.panelAvoidance(panelOpen: open, mode: mode, isGrid: grid, isFit: fit, isVideo: video,
                                       slideshow: slideshow, editing: editing)
        }
        #expect(avoid())
        #expect(!avoid(open: false) && !avoid(mode: .fill) && !avoid(mode: .fullScreen) && !avoid(grid: true))
        #expect(!avoid(fit: false) && !avoid(video: true) && !avoid(slideshow: true) && !avoid(editing: true))
        let l = StageLayout(size: window, mode: .normal, panelOpen: true)
        #expect(l.mediaRect(stripVisible: true, avoidPanel: true) == CGRect(x: 32, y: 64, width: 1280 - 32 - 348, height: 604))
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

    @Test("翻页键：照片外留白 ≥ 68 时常驻，不够时靠近才出现；放大时两边都靠近才出现；面板开着且放大时没有右键（第 48–54 条）")
    func pagerRests() {
        let l = StageLayout(size: window, mode: .normal, panelOpen: false)
        // 3:2 照片在 1216 × 604 里 906 宽：两边各留 187，常驻
        let photo = StageLayout.fittedRect(pixelSize: CGSize(width: 6000, height: 4000), in: l.mediaRect(stripVisible: true, avoidPanel: false),
                                           allowsUpscale: false)
        #expect(l.pagerRests(photo: photo, zoomed: false) == (true, true))
        // 全景照片贴到照片区左右（离边 32）：不够 68，靠近才出现
        let pano = StageLayout.fittedRect(pixelSize: CGSize(width: 12000, height: 2000), in: l.mediaRect(stripVisible: true, avoidPanel: false),
                                          allowsUpscale: false)
        #expect(l.pagerRests(photo: pano, zoomed: false) == (false, false))
        #expect(l.pagerRests(photo: photo, zoomed: true) == (false, false))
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

    @Test("环境光：模糊小图中间那块盖住照片，四周散开的边按比例放大（UI-50）")
    func ambientPlacement() throws {
        // 长边 96、四周各留 30：画布 156 × 124（照片 96 × 64）
        let image = CGSize(width: 156, height: 124)
        let photo = CGRect(x: 187, y: 64, width: 906, height: 604)
        let frame = AmbientRenderer.placement(imageSize: image, photo: photo, turns: 0)
        #expect(abs(frame.width - 156 * 906 / 96) < 0.01 && abs(frame.height - 124 * 604 / 64) < 0.01)
        // 转了 90°：photo 是转过的宽高，摆放按没转的算
        let turned = AmbientRenderer.placement(imageSize: image, photo: CGRect(x: 0, y: 0, width: 604, height: 906), turns: 1)
        #expect(abs(turned.width - frame.width) < 0.01 && abs(turned.height - frame.height) < 0.01)
        // 65 点的模糊按照片显示的大小换成小图的像素
        #expect(abs(AmbientRenderer.blurPixels(sourceSize: CGSize(width: 6000, height: 4000)) - 65 / (906.0 / 96)) < 0.05)
        // 渲染出来的小图：长边 96 加两条一样宽的边
        let ctx = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0.4, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        let out = try #require(AmbientRenderer.render(ctx.makeImage()!))
        let padX = (out.width - 96) / 2, padY = (out.height - 64) / 2
        #expect(padX > 0 && padX == padY)
    }

    @Test("环境光不在照片区边上硬切：只往上在标题栏下半段淡出，28 以上全透明、64 以下全画（UI-50、VP-26）")
    func ambientTopFade() {
        let stops = AmbientGlow.topFadeStops(height: 800)
        let locations = stops.map(\.location)
        #expect(locations == locations.sorted())
        #expect(locations.first == 0 && locations.last == 1)
        // 淡出从 28 / 800 开始，到 64 / 800 结束
        #expect(abs(stops[1].location - 28.0 / 800) < 0.0001)
        #expect(abs(stops[stops.count - 2].location - 64.0 / 800) < 0.0001)
    }
}

/// 翻页键“靠近才出现”在右边不出来（v0.8 第二轮合并后验收）：984 宽停靠边栏、1280 宽开信息面板时，
/// 鼠标进右侧 80 点内右键不淡入。判断区按这一层（从边栏右边开始）算，跟踪区盖住整块
@Suite("翻页键：右边的靠近范围和鼠标跟踪区")
@MainActor
struct PagerPeekTests {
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
