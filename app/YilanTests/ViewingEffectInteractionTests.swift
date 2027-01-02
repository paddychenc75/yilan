import AVFoundation
import Foundation
import Testing
@testable import Yilan

@Suite("看图特效 · 专注、缩放和混播放映")
@MainActor
struct ViewingEffectInteractionTests {
    @Test("VA2-03、04、09：普通、铺满和全屏中主动选特效都能生效，快门回到当前原图")
    func explicitChoiceInFocus() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        let initial = model.current
        let originalFiles = try T5.snapshot(folder)
        try #require(await T5.waitFor { model.displayedItem == initial && model.displayed != nil })
        for mode in [StageMode.normal, .fill, .fullScreen] {
            model.fillWindow = mode == .fill
            model.isFullScreen = mode == .fullScreen
            if mode != .normal { #expect(model.activeEffectImage == nil) }
            for effect in [ViewingEffect.hall, .paper, .camera, .projector, .plain, .camera] {
                model.chooseViewingEffect(effect)
                #expect(model.current == initial && model.slideshow == nil)
                #expect(model.stageMode == mode && model.presentedViewingEffect == effect)
                #expect((model.activeEffectImage == nil) == (effect == .plain))
            }
            model.focusCameraPhoto()
            #expect(model.activeEffectImage == nil)
            #expect(model.presentedViewingEffect == .plain)
            #expect(model.stageMode == (mode == .fullScreen ? .fullScreen : .fill))
            if mode == .fullScreen { model.isFullScreen = false }
            else { #expect(model.handleEscapeInGallery()) }
            #expect(model.current == initial && model.stageMode == .normal)
            #expect(model.presentedViewingEffect == .camera)
            #expect(model.activeEffectImage === model.displayed?.image)
        }
        #expect(try T5.snapshot(folder) == originalFiles)
    }

    @Test("切出专注后不残留上次临时效果，放大时看原图，重选特效请求适应窗口")
    func focusResetAndZoom() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        try #require(await T5.waitFor { model.displayed != nil })
        model.fillWindow = true
        model.chooseViewingEffect(.hall)
        #expect(model.activeEffectImage != nil)
        model.fillWindow = false
        model.fillWindow = true
        #expect(model.activeEffectImage == nil)
        model.fillWindow = false
        model.isFullScreen = true
        model.chooseViewingEffect(.projector)
        #expect(model.activeEffectImage != nil)
        model.isFullScreen = false
        model.isFullScreen = true
        #expect(model.activeEffectImage == nil)
        model.zoomState = ZoomState(percent: 200, isFit: false, canZoomIn: true, canZoomOut: true)
        let before = model.zoomCommand
        model.chooseViewingEffect(.paper)
        #expect(model.zoomCommand != before && model.zoomCommand?.action == .fit)
        #expect(model.activeEffectImage == nil)
        model.zoomState = ZoomState(percent: 50, isFit: true, canZoomIn: true, canZoomOut: false)
        #expect(model.activeEffectImage != nil && model.presentedViewingEffect == .paper)
    }

    @Test("VA6-12：视频暂停时切四种效果和原片，保留进度、音量、静音、倍速和播放器身份")
    func videoKeepsPlayback() async throws {
        let folder = try MetaFixtures.copy(["river.mp4", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        defer { model.video.stop() }
        let movie: Int = try #require(model.items.firstIndex { $0.kind == .video })
        let photo: Int = try #require(model.items.firstIndex { $0.kind == .image })
        model.select(movie)
        try #require(await T5.waitFor { model.video.isReady && model.displayedItem == model.current && model.displayed != nil })
        model.video.pause()
        model.video.volume = 0.34
        model.video.setMuted(true)
        model.video.setSpeed(1.5)
        model.video.seek(to: 1.25, precise: true)
        let video = model.current
        let zoom = model.zoomCommand
        let original = try #require(model.video.player.currentItem)
        for effect in [ViewingEffect.hall, .paper, .camera, .projector, .plain, .camera] {
            model.chooseViewingEffect(effect)
            #expect(model.current == video && model.presentedViewingEffect == effect)
            #expect((model.activeEffectImage != nil) == (effect != .plain))
            #expect((model.effectVideoLayer(for: video?.url) === model.video.layer) == (effect != .plain))
            #expect(model.video.player.currentItem === original && model.video.volume == 0.34)
            #expect(!model.video.isPlaying && model.video.isMuted && model.video.effectiveSpeed == 1.5)
            #expect(model.video.currentTime == 1.25 && model.zoomCommand == zoom)
        }
        model.select(photo)
        try #require(await T5.waitFor { model.activeEffectImage != nil })
        #expect(model.effectVideoLayer(for: video?.url) == nil)
        #expect(model.presentedViewingEffect == .camera)
    }

    @Test("播放 GIF 不切成静帧，放映菜单切效果马上套上并保持队列")
    func animatedSource() async throws {
        let folder = try MetaFixtures.copy(["gears.gif", "harbor_night.png"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        model.slideshowRuntime.clock.manual = 0
        model.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        defer { model.stopSlideshow() }
        let animation: Int = try #require(model.items.firstIndex { $0.format == .gif })
        model.select(animation)
        try #require(await T5.waitFor { model.displayed?.isAnimated == true })
        model.startPresentation()
        let before = try #require(model.slideshow)
        let choice = PresentationChoice(model: model, kind: .effect)
        choice.apply(try #require(ViewingEffect.menuOrder.firstIndex(of: .projector)))
        #expect(model.toast == nil)
        #expect(model.slideshow == before && model.activeEffectImage === model.displayed?.image)
        #expect(model.effectMotion(for: model.current?.url, in: .projector)?.frames.count == model.displayed?.frames.count)
        #expect(model.displayed?.isAnimated == true && model.viewingEffect == .projector)
    }
}
