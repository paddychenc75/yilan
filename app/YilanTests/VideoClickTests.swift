import AppKit
import Foundation
import Testing
@testable import Yilan

/// 单击视频画面播放 / 暂停（v0.8 VX16，规格 UI-117 至 UI-125）
@Suite("单击视频画面播放 / 暂停（VX16）")
@MainActor
struct VideoClickTests {
    private let frame = CGRect(x: 260, y: 190, width: 1280, height: 720)
    private let video = StageClick.Context(isVideo: true)

    // MARK: - 判定纯函数

    @Test("UI-117、UI-119：视频画面里单击，中间和靠边的地方都切换")
    func clickInsideToggles() {
        for point in [CGPoint(x: frame.midX, y: frame.midY), CGPoint(x: frame.minX + 1, y: frame.maxY - 1),
                      CGPoint(x: frame.maxX - 1, y: frame.minY + 1)] {
            #expect(StageClick.togglesVideo(at: point, pictureFrame: frame, moved: 0, clickCount: 1,
                                            context: video), "\(point)")
        }
    }

    @Test("UI-120：移动不超过 4 点算点按，超过就是拖，不切换")
    func movedThreshold() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        #expect(StageClick.slop == 4)
        #expect(StageClick.togglesVideo(at: center, pictureFrame: frame, moved: 4, clickCount: 1, context: video))
        #expect(!StageClick.togglesVideo(at: center, pictureFrame: frame, moved: 4.01, clickCount: 1, context: video))
        #expect(!StageClick.togglesVideo(at: center, pictureFrame: frame, moved: 40, clickCount: 1, context: video))
    }

    @Test("UI-121：双击的第二下、三连击的第三下不切换")
    func onlyFirstClick() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        for count in [0, 2, 3] {
            #expect(!StageClick.togglesVideo(at: center, pictureFrame: frame, moved: 0, clickCount: count,
                                             context: video), "clickCount \(count)")
        }
    }

    @Test("UI-122：画面外的留白处、还没有画面时不切换")
    func outsideDoesNotToggle() {
        for point in [CGPoint(x: frame.minX - 1, y: frame.midY), CGPoint(x: frame.midX, y: frame.maxY + 1),
                      CGPoint(x: 10, y: 10)] {
            #expect(!StageClick.togglesVideo(at: point, pictureFrame: frame, moved: 0, clickCount: 1,
                                             context: video), "\(point)")
        }
        #expect(!StageClick.togglesVideo(at: CGPoint(x: frame.midX, y: frame.midY), pictureFrame: nil, moved: 0,
                                         clickCount: 1, context: video))
    }

    @Test("UI-123：照片、实况照片、幻灯片里不切换")
    func otherStatesDoNotToggle() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let cases: [(String, StageClick.Context)] = [
            ("照片", .init()),
            ("实况照片", .init(livePhoto: true)),
            ("视频、幻灯片里", .init(isVideo: true, slideshow: true)),
        ]
        for (name, context) in cases {
            #expect(!StageClick.togglesVideo(at: center, pictureFrame: frame, moved: 0, clickCount: 1,
                                             context: context), "\(name)")
        }
    }

    // MARK: - 大图区收到鼠标事件

    /// 1800 × 1100 的大图区里摆一段 1280 × 720 的视频静帧（不放大超过 100%，居中在留白里）
    private func stage(context: StageClick.Context) -> (ImageStageView, () -> CGRect?, () -> Int, () -> Int, () -> ZoomState?) {
        let ctx = CGContext(data: nil, width: 16, height: 9, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        let content = ImageStageView.Content(url: URL(fileURLWithPath: "/tmp/yilan-vx16/river.mp4"), image: image,
                                             pixelSize: CGSize(width: 1280, height: 720), frames: [], frameDurations: [],
                                             allowsUpscale: false, identity: ObjectIdentifier(image))
        let view = ImageStageView(frame: NSRect(x: 0, y: 0, width: 1800, height: 1100))
        view.layout()
        var picture: CGRect?
        var zoom: ZoomState?
        var toggles = 0
        var drags = 0
        view.onImageFrame = { picture = $0 }
        view.onZoomChanged = { zoom = $0 }
        view.onVideoClick = { toggles += 1 }
        view.onDragOut = { _, _ in drags += 1 }
        view.clickContext = context
        view.setContent(content, fade: false)
        return (view, { picture }, { toggles }, { drags }, { zoom })
    }

    private func event(_ type: NSEvent.EventType, _ view: ImageStageView, at point: CGPoint, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func click(_ view: ImageStageView, at point: CGPoint, clicks: Int = 1) {
        view.mouseDown(with: event(.leftMouseDown, view, at: point, clicks: clicks))
        view.mouseUp(with: event(.leftMouseUp, view, at: point, clicks: clicks))
    }

    @Test("UI-117、UI-122：单击画面切换一次，单击留白处不切换")
    func viewClick() throws {
        let (view, picture, toggles, drags, _) = stage(context: video)
        let rect = try #require(picture())
        click(view, at: CGPoint(x: rect.midX, y: rect.midY))
        #expect(toggles() == 1)
        click(view, at: CGPoint(x: rect.minX + 3, y: rect.maxY - 3))
        #expect(toggles() == 2)
        click(view, at: CGPoint(x: rect.minX - 20, y: rect.midY))
        #expect(toggles() == 2 && drags() == 0)
    }

    @Test("UI-120：按下后拖超过 4 点是拖出去，松开不切换；不超过 4 点照样切换")
    func viewDrag() throws {
        let (view, picture, toggles, drags, _) = stage(context: video)
        let rect = try #require(picture())
        let start = CGPoint(x: rect.midX, y: rect.midY)
        view.mouseDown(with: event(.leftMouseDown, view, at: start))
        view.mouseDragged(with: event(.leftMouseDragged, view, at: CGPoint(x: start.x + 10, y: start.y)))
        // 拖完回到原处再松开也不算点按
        view.mouseUp(with: event(.leftMouseUp, view, at: start))
        #expect(drags() == 1 && toggles() == 0)

        view.mouseDown(with: event(.leftMouseDown, view, at: start))
        view.mouseDragged(with: event(.leftMouseDragged, view, at: CGPoint(x: start.x + 3, y: start.y)))
        view.mouseUp(with: event(.leftMouseUp, view, at: CGPoint(x: start.x + 3, y: start.y)))
        #expect(drags() == 1 && toggles() == 1)
    }

    @Test("UI-121：双击画面只切换一次，也不缩放")
    func viewDoubleClick() throws {
        let (view, picture, toggles, _, zoom) = stage(context: video)
        let rect = try #require(picture())
        let center = CGPoint(x: rect.midX, y: rect.midY)
        click(view, at: center, clicks: 1)
        click(view, at: center, clicks: 2)
        #expect(toggles() == 1)
        #expect(zoom()?.isFit == true)
        #expect(picture() == rect)
    }

    @Test("VA4-08：网格打开后连击落在视频留白，不放大也不吞掉下一次播放")
    func gridClickContinuesOnVideoMargin() throws {
        let (view, picture, toggles, _, zoom) = stage(context: video)
        let rect = try #require(picture())
        let margin = CGPoint(x: rect.minX - 20, y: rect.midY)
        click(view, at: margin, clicks: 2)
        click(view, at: margin, clicks: 3)
        #expect(zoom()?.isFit == true && picture() == rect)
        #expect(toggles() == 0)
        click(view, at: CGPoint(x: rect.midX, y: rect.midY))
        #expect(toggles() == 1)
        click(view, at: margin)
        click(view, at: margin, clicks: 2)
        #expect(zoom()?.isFit == false)
    }

    @Test("VA4-08：只有第一下同样落在当前照片上，第二下才可缩放")
    func gridClickContinuesOnPhoto() throws {
        let (view, picture, _, _, zoom) = stage(context: .init())
        let rect = try #require(picture())
        let center = CGPoint(x: rect.midX, y: rect.midY)
        click(view, at: center, clicks: 2)
        #expect(zoom()?.isFit == true && picture() == rect)
        click(view, at: center)
        view.setContent(nil)
        click(view, at: center, clicks: 2)
        #expect(zoom() == nil)
    }

    @Test("UI-123：看照片时单击画面不切换，双击照旧缩放")
    func viewPhotoUnchanged() throws {
        let (view, picture, toggles, _, zoom) = stage(context: StageClick.Context())
        let rect = try #require(picture())
        let center = CGPoint(x: rect.midX, y: rect.midY)
        click(view, at: center, clicks: 1)
        click(view, at: center, clicks: 2)
        #expect(toggles() == 0)
        #expect(zoom()?.isFit == false)
    }

    // MARK: - 模型

    private func model() throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "river.mp4"]))
        m.select(try #require(m.items.firstIndex { $0.name == "river.mp4" }))
        return m
    }

    @Test("UI-117、UI-118：点一下播放状态翻转，淡出的控制条出现；再点一下翻回来")
    func modelToggles() async throws {
        let m = try model()
        #expect(await T5.waitFor { m.video.isActive })
        let before = m.video.isPlaying
        #expect(await T5.waitFor { !m.floatingBarVisible })
        m.toggleVideoByClick()
        #expect(m.video.isPlaying == !before)
        #expect(m.floatingBarVisible)
        m.toggleVideoByClick()
        #expect(m.video.isPlaying == before)
        m.video.pause()
    }

    @Test("放映中点击中央播放键同步底栏，弹窗暂停不能被穿透")
    func posterResumesPresentation() async throws {
        let m = try model()
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        defer { m.stopSlideshow(); m.video.stop() }
        try #require(await T5.waitFor { m.video.isReady })
        m.startPresentation()
        try #require(await T5.waitFor { m.video.isPlaying })
        m.setSlideshowPaused(true)
        #expect(m.canResumeVideoFromPoster)
        m.setSlideshowHold(.movie, true)
        m.resumeVideoFromPoster()
        #expect(m.slideshow?.userPaused == true && !m.video.isPlaying)
        m.setSlideshowHold(.movie, false)
        m.resumeVideoFromPoster()
        #expect(m.slideshow?.looksPaused == false && m.video.isPlaying)
    }

    @Test("UI-123：切到照片后调用不播放（幻灯片、实况、编辑由上面的判定挡住）")
    func modelIgnoresPhoto() async throws {
        let m = try model()
        #expect(await T5.waitFor { m.video.isActive })
        m.select(try #require(m.items.firstIndex { $0.name == "aurora.jpg" }))
        m.toggleVideoByClick()
        #expect(!m.video.isPlaying)
    }
}
