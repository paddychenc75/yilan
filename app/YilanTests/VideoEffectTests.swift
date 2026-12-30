import AVFoundation
import AppKit
import SwiftUI
import Testing
@testable import Yilan

@Suite("视频特效 · 1078–1080")
@MainActor
struct VideoEffectTests {
    @Test("VA5-68：只更改视频的添加日期时，跨组重排保留播放流和播放进度")
    func dateRefreshKeepsStream() async throws {
        let folder = try MetaFixtures.copy(["river.mp4", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        defer { model.video.stop() }
        model.applySort(.init(key: .added, ascending: false))
        model.applyDateGrouping(.day)
        model.select(try #require(model.items.firstIndex { $0.kind == .video }))
        let video = model.video
        video.setMuted(true)
        video.play()
        try #require(await T5.waitFor { video.currentTime > 0 && model.displayedItem == model.current })
        let stream = try #require(video.player.currentItem)
        let before = video.currentTime
        let file = try #require(model.current)
        let changed = MediaItem(url: file.url, format: file.format, fileSize: file.fileSize,
                                modificationDate: file.modificationDate, fileID: file.fileID,
                                creationDate: file.creationDate, addedDate: Date(timeIntervalSince1970: 86_400))
        model.applySync(model.allFiles.map { $0.url == file.url ? changed : $0 })
        #expect(model.current == changed && model.items.last == changed)
        #expect(model.displayedItem == changed && video.item == changed)
        #expect(video.player.currentItem === stream && video.currentTime >= before && video.isPlaying)
    }

    private func bitmap() throws -> CGImage {
        try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    }

    @Test("播放中切换与拖动后继续使用同一条流，视频切出后不把活动层交给侧片")
    func playback() async throws {
        let folder = try MetaFixtures.copy(["river.mp4", "IMG_2036.mov", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        defer { model.video.stop() }
        let first: Int = try #require(model.items.firstIndex { $0.name == "river.mp4" })
        model.select(first)
        let video = model.video
        try #require(await T5.waitFor { video.isReady && video.duration > 0 && model.displayedItem == model.current })
        let url = try #require(model.current?.url)
        let item = try #require(video.player.currentItem)
        video.setMuted(true)
        video.setSpeed(1.5)
        video.play()
        try #require(await T5.waitFor { video.currentTime > 0 })
        let before = video.currentTime
        model.rotate(1)
        for effect in [ViewingEffect.hall, .paper, .projector, .camera] {
            model.chooseViewingEffect(effect)
            #expect(model.effectVideoLayer(for: url) === video.layer)
            #expect(model.canGrabFrame && model.frameTime != nil)
            #expect(video.player.currentItem === item && video.isPlaying && video.isMuted)
            #expect(video.currentTime == before && video.effectiveSpeed == 1.5 && model.stageRotation == 1)
        }
        video.beginScrub()
        video.scrub(toFraction: 0.61)
        model.chooseViewingEffect(.paper)
        #expect(video.isScrubbing && abs(video.currentTime - video.duration * 0.61) < 0.01)
        video.endScrub(atFraction: 0.39)
        #expect(!video.isScrubbing && video.isPlaying && video.player.currentItem === item)
        let next: Int = try #require(model.items.firstIndex { $0.name == "IMG_2036.mov" })
        model.select(next)
        #expect(model.effectVideoLayer(for: url) == nil)
        try #require(await T5.waitFor { model.effectVideoLayer(for: model.current?.url) != nil })
        #expect(model.effectVideoLayer(for: url) == nil && model.video.player.currentItem !== item)
    }

    @Test("导出的特效短片按原片播放，不再套一层，翻回来当场认出，普通视频照常用特效")
    func finishedMovie() async throws {
        let folder = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = MoviePhoto(item: try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent("aurora.jpg")),
                               month: "", rotation: 0)
        let plan = MoviePlan(photos: [photo], interval: 2, width: 320, height: 180, effect: .projector,
                             reduceMotion: true, caption: "", showMonth: false, score: nil, volume: 0)
        try await MovieExporter.write(plan, to: folder.appendingPathComponent("film.mp4")) { _ in }
        let model = try T5.model(folder)
        defer { model.video.stop() }
        let film = try #require(model.items.firstIndex { $0.name == "film.mp4" })
        let river = try #require(model.items.firstIndex { $0.name == "river.mp4" })
        model.select(film)
        model.chooseViewingEffect(.projector)
        try #require(await T5.waitFor { model.showsFinishedMovie })
        #expect(model.presentedViewingEffect == .plain && !model.usesPrintStage)
        model.chooseViewingEffect(.camera)
        #expect(model.presentedViewingEffect == .plain && model.viewingEffect == .camera)
        model.select(river)
        #expect(!model.showsFinishedMovie && model.presentedViewingEffect == .camera && model.usesPrintStage)
        model.select(film)
        #expect(model.showsFinishedMovie && model.presentedViewingEffect == .plain)
    }

    @Test("放映暂停、切换效果、继续时保留播单和时间，退出回到视频原来倍速")
    func presentation() async throws {
        let folder = try MetaFixtures.copy(["river.mp4", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        model.slideshowRuntime.clock.manual = 0
        model.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        defer { model.stopSlideshow(); model.video.stop() }
        let index: Int = try #require(model.items.firstIndex { $0.kind == .video })
        model.select(index)
        try #require(await T5.waitFor { model.video.isReady && model.displayedItem == model.current })
        model.video.setMuted(true)
        model.video.setSpeed(1.5)
        model.startPresentation()
        try #require(await T5.waitFor { model.video.isPlaying })
        model.setSlideshowPaused(true)
        model.video.seek(to: 2.38, precise: true)
        let show = try #require(model.slideshow)
        let original = try #require(model.video.player.currentItem)
        let selection = PresentationChoice(model: model, kind: .effect)
        for (index, effect) in ViewingEffect.menuOrder.enumerated() {
            selection.apply(index)
            #expect(model.presentedViewingEffect == effect)
            #expect(model.video.currentTime == 2.38 && model.video.player.currentItem === original)
            #expect(!model.video.isPlaying && model.slideshow == show && model.video.effectiveSpeed == 1)
        }
        model.resumeVideoFromPoster()
        #expect(model.video.isPlaying)
        model.stopSlideshow()
        #expect(model.video.effectiveSpeed == 1.5)
    }

    @Test("放映中从悬影切环幕和相机，旧展位拆除后活动画面仍挂在当前取景窗")
    func switchWhilePlaying() async throws {
        let folder = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        model.setViewMode(.gallery)
        model.video.setMuted(true)
        try #require(await T5.waitFor { model.video.isReady && model.displayed != nil })
        let size = CGSize(width: 1280, height: 800)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { model.stopSlideshow(); model.video.stop(); window.close() }
        // 让 SwiftUI 自己更新和回收旧视图，手动替换 rootView 会掩盖旧视图抢回画面的问题。
        let host = NSHostingView(rootView: RootView(model: model).frame(width: size.width, height: size.height))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        model.startPresentation()
        let player = model.video.player
        let item = try #require(player.currentItem)
        let choice = PresentationChoice(model: model, kind: .effect)
        let menu = PresentationMenu()
        for effect in [ViewingEffect.projector, .camera, .paper, .hall, .paper, .camera, .plain] {
            let index = try #require(ViewingEffect.menuOrder.firstIndex(of: effect))
            menu.toggle(.effect, model: model)
            let opening = try #require(menu.current)
            menu.dismiss(opening, model: model) { choice.apply(index) }
            try await Task.sleep(for: .milliseconds(320))
            let layer = model.video.layer
            #expect(player.currentItem === item && model.video.isPlaying)
            #expect(layer.superlayer?.superlayer != nil, "切到 \(effect) 后播放器空转")
            if effect != .plain {
                let rect = try #require(model.stageView?.effectVideoRect)
                #expect(abs(rect.width - layer.bounds.width) < 2 && abs(rect.height - layer.bounds.height) < 2)
                #expect((model.effectVideoOwner(for: model.current?.url, in: .paper) != nil) == (effect == .paper))
            }
        }
    }

    /// 仅离屏布局，不调用 orderFront，不接管用户桌面。校验真实 SwiftUI 结构而非仅测模型的选项值。
    @Test("原生舞台在原片与四个取景窗间迁移唯一的视频层，停稳后层尺寸和点击区一致")
    func hostedStage() async throws {
        let folder = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = try T5.model(folder)
        defer { model.video.stop() }
        model.setViewMode(.gallery)
        model.video.setMuted(true)
        model.chooseViewingEffect(.plain)
        try #require(await T5.waitFor { model.video.isReady && model.displayed != nil })
        model.video.pause()
        let size = CGSize(width: 1120, height: 780)
        let layout = StageLayout(size: size, mode: .normal, panelOpen: false)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = RootView(model: model)
        let host = NSHostingView(rootView: root.stage(layout))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let layer = model.video.layer
        let stage = try #require(model.stageView)
        let original = try #require(layer.superlayer)
        let item = try #require(model.video.player.currentItem)
        for effect in [ViewingEffect.camera, .projector, .hall, .paper] {
            let previous = layer.superlayer
            let oldOwner = EffectVideoOwner(model)
            model.chooseViewingEffect(effect)
            #expect(!oldOwner.accepts(layer))
            #expect(EffectVideoOwner(model).accepts(layer))
            host.rootView = root.stage(layout)
            let ready = await T5.waitFor {
                host.layoutSubtreeIfNeeded()
                guard let frame = model.stageView?.effectVideoRect,
                      let parent = layer.superlayer, parent !== original, parent !== previous else { return false }
                return abs(frame.width - layer.bounds.width) < 2 && abs(frame.height - layer.bounds.height) < 2
            }
            #expect(ready, "取景窗 \(effect) 未挂载视频或与点按区域不匹配")
            #expect(model.stageView === stage && model.video.player.currentItem === item)
            #expect(!window.isVisible && !model.video.isPlaying && model.canGrabFrame)
        }
        let lastOwner = EffectVideoOwner(model)
        model.chooseViewingEffect(.plain)
        #expect(!lastOwner.accepts(layer))
        #expect(root.showsVideoLayer && !model.usesPrintStage)
        host.rootView = root.stage(layout)
        // NSHostingView 的 rootView 赋值并不保证当轮已调用 updateNSView。
        // 和去程一样等真实回挂，分开断言舞台身份、层所有权和命中范围。
        await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return layer.superlayer === original && stage.effectVideoRect == nil
        }
        #expect(model.stageView === stage)
        #expect(layer.superlayer === original)
        #expect(stage.effectVideoRect == nil)
        #expect(model.video.player.currentItem === item && !model.video.isPlaying && !window.isVisible)
    }

    @Test("机身和展位按真实视频比例命中，转屏后不将余白当成可播放区域")
    func aperture() throws {
        let image = try bitmap()
        for turns in 0...3 {
            let photo = EffectPhoto(image: image, rotation: turns)
            let ratio: CGFloat = turns.isMultiple(of: 2) ? 16 / 9 : 9 / 16
            for area in [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 38, y: 56, width: 294, height: 700)] {
                for effect in [ViewingEffect.hall, .paper, .camera, .projector] {
                    let frame = try #require(photo.videoRect(in: area, effect: effect))
                    #expect(area.contains(frame) && abs(frame.width / frame.height - ratio) < 0.001)
                    #expect(effect == .camera ? frame.midX < area.midX : abs(frame.midX - area.midX) < 0.001)
                    let stage = ImageStageView(frame: area)
                    stage.effectVideoRect = frame
                    let center = CGPoint(x: frame.midX, y: frame.midY)
                    let outside = CGPoint(x: frame.maxX + 2, y: frame.midY)
                    let context = StageClick.Context(isVideo: true)
                    #expect(StageClick.isOnVideoPicture(center, pictureFrame: stage.pictureFrame, context: context))
                    #expect(!StageClick.isOnVideoPicture(outside, pictureFrame: stage.pictureFrame, context: context))
                }
            }
        }
    }

    @Test("快速原片→特效→特效→原片，过期宿主回收或布局不能拿走画面或带回旋转")
    func layerHandoff() throws {
        let stage = ImageStageView(frame: CGRect(x: 0, y: 0, width: 920, height: 720))
        let image = try bitmap()
        stage.setContent(.init(url: URL(fileURLWithPath: "/tmp/river.mp4"), image: image,
                               pixelSize: CGSize(width: 1280, height: 720), frames: [], frameDurations: [],
                               allowsUpscale: false, identity: ObjectIdentifier(image)))
        let player = AVPlayer()
        let layer = AVPlayerLayer(player: player)
        stage.setVideoLayer(layer)
        let original = try #require(layer.superlayer)
        let first = EffectVideoHost(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let second = EffectVideoHost(frame: CGRect(x: 0, y: 0, width: 90, height: 160))
        first.mount(layer, rotation: 0)
        stage.setVideoLayer(nil)
        #expect(layer.superlayer === first.layer && layer.bounds.size == first.bounds.size)
        second.mount(layer, rotation: 1)
        first.layout()
        first.detach()
        #expect(layer.superlayer === second.layer && layer.bounds.size == CGSize(width: 160, height: 90))
        #expect(abs(layer.affineTransform().b - 1) < 0.001)
        stage.setVideoLayer(layer)
        second.detach()
        #expect(layer.superlayer === original && layer.affineTransform().isIdentity && layer.player === player)
    }
}
