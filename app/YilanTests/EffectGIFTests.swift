import AppKit
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import Yilan

/// 0.9.1 B16：特效里遇到动图，画框不拆，动图在中央继续动。素材都在测试里现画，不用任何现成文件
@Suite("特效 · 动图留在取景窗里（0.9.1 B16）")
@MainActor
struct EffectGIFTests {
    private static let effects: [ViewingEffect] = [.hall, .paper, .camera, .projector]

    /// 纯色的一帧一帧
    private func gif(_ url: URL, colors: [(CGFloat, CGFloat, CGFloat)], delay: Double) throws {
        let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, colors.count, nil))
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for c in colors {
            CGImageDestinationAddImage(out, try solid(c),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay,
                                                                        kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(out))
    }

    private func solid(_ c: (CGFloat, CGFloat, CGFloat), width: Int = 120, height: Int = 80, hole: Bool = false) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let g = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        g.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        g.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if hole { g.clear(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2)) }
        return try #require(g.makeImage())
    }

    /// 1 绿色照片、2 红蓝动图、3 黄青动图、4 绿色照片，按名字排
    private func folder(delay: Double = 0.4) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-effect-gif-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["1.png", "4.png"] {
            let out = try #require(CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL,
                                                                   UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(out, try solid((0, 1, 0)), nil)
            try #require(CGImageDestinationFinalize(out))
        }
        try gif(dir.appendingPathComponent("2.gif"), colors: [(1, 0, 0), (0, 0, 1)], delay: delay)
        try gif(dir.appendingPathComponent("3.gif"), colors: [(1, 1, 0), (0, 1, 1)], delay: delay)
        return dir
    }

    private func ready(_ m: BrowserModel) async -> Bool {
        await T5.waitFor { m.displayedItem == m.current && m.displayed != nil }
    }

    @Test("放映中照片→动图→动图→照片再往回，每一步特效都不掉，放映不退出，没解码好时也一样", arguments: [false, true])
    func stagePersists(shuffle: Bool) async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        for effect in Self.effects {
            let m = try T5.model(dir)
            m.setViewMode(.gallery)
            m.slideshowRuntime.clock.manual = 0
            m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
            m.settings.slideshowLoop = true
            m.settings.slideshowShuffle = shuffle
            defer { m.stopSlideshow() }
            try #require(await ready(m))
            m.startPresentation()
            m.chooseViewingEffect(effect)
            var animated = 0
            for step in [1, 1, 1, 1, -1, -1, -1] {
                step > 0 ? m.slideshowAdvance() : m.previous()
                // 刚换过去、大图还没解码
                #expect(m.usesPrintStage && m.slideshow != nil && m.presentedViewingEffect == effect)
                try #require(await ready(m))
                #expect(m.usesPrintStage && m.slideshow != nil && m.slideshow?.userPaused == false)
                #expect(m.activeEffectImage === m.displayed?.image)
                if m.displayed?.isAnimated == true { animated += 1 }
            }
            #expect(animated > 1)
        }
    }

    @Test("动图在特效里照样至少放完一遍才换下一张")
    func wholeLoop() async throws {
        let dir = try folder(delay: 2)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir, initial: 1)
        m.setViewMode(.gallery)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.settings.slideshowInterval = 3
        defer { m.stopSlideshow() }
        try #require(await ready(m))
        m.startPresentation()
        m.chooseViewingEffect(.camera)
        let shown = m.current
        m.slideshowRuntime.clock.manual = 3.5
        m.slideshowTick()
        #expect(m.current == shown && m.usesPrintStage)
        m.slideshowRuntime.clock.manual = 4
        m.slideshowTick()
        #expect(m.current != shown && m.slideshow != nil && m.usesPrintStage)
    }

    @Test("不放映时给动图选特效：马上套上，不再提示“不会改变”，选回无特效回到原图")
    func browsing() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir, initial: 1)
        m.setViewMode(.gallery)
        m.chooseViewingEffect(.plain)
        try #require(await ready(m))
        for effect in Self.effects {
            m.chooseViewingEffect(effect)
            #expect(m.usesPrintStage && m.activeEffectImage != nil && m.toast == nil)
            m.chooseViewingEffect(.plain)
            #expect(!m.usesPrintStage && m.activeEffectImage == nil && m.displayed?.isAnimated == true)
        }
    }

    /// 真的把大图区画出来看颜色：离屏窗口，不显示
    @Test("四种特效里中央的动图真的在动，红蓝两帧都画得出来", arguments: [ViewingEffect.hall, .paper, .camera, .projector])
    func rendersMotion(effect: ViewingEffect) async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir, initial: 1)
        m.setViewMode(.gallery)
        m.settings.ambientBackground = false
        m.chooseViewingEffect(effect)
        try #require(await ready(m))
        let size = CGSize(width: 1000, height: 700)
        let layout = StageLayout(size: size, mode: .normal, panelOpen: false)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: RootView(model: m).stage(layout))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let area = layout.effectRect(effect, stripVisible: m.stripVisible)
        let photo = EffectPhoto(image: try #require(m.displayed?.image), rotation: 0)
        let rect = try #require(photo.videoRect(in: area, effect: effect))
        var seen = Set<String>()
        for _ in 0..<30 where seen.count < 2 {
            try await Task.sleep(for: .milliseconds(80))
            guard let bits = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: bits)
            let k = CGFloat(bits.pixelsWide) / size.width
            guard let c = bits.colorAt(x: Int(rect.midX * k), y: Int(rect.midY * k))?.usingColorSpace(.sRGB) else { continue }
            if c.redComponent > 0.7, c.blueComponent < 0.35 { seen.insert("红") }
            if c.blueComponent > 0.7, c.redComponent < 0.35 { seen.insert("蓝") }
        }
        #expect(seen == ["红", "蓝"], "\(effect)：只看到 \(seen)")
    }

    @Test("按每帧自己的时长走，一遍放完接着从头；用的就是解码好的那几帧，没有另存")
    func timing() async throws {
        let frames = try [solid((1, 0, 0)), solid((0, 1, 0)), solid((0, 0, 1))]
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        let m = try #require(EffectMotion(frames: frames, durations: [0.1, 0.5, 0.2], start: start))
        for (t, index, began) in [(-1, 0, 0), (0, 0, 0), (0.09, 0, 0), (0.1, 1, 0.1), (0.59, 1, 0.1), (0.61, 2, 0.6),
                                  (0.8, 0, 0.8), (1.0, 1, 0.9), (800.65, 2, 800.6)] as [(Double, Int, Double)] {
            let p = m.position(at: start.addingTimeInterval(t))
            #expect(p.index == index && abs(p.began.timeIntervalSince(start) - began) < 0.001, "\(t) 秒")
        }
        #expect(EffectMotion(frames: [frames[0]], durations: [0.1], start: start) == nil)

        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir, initial: 1)
        model.setViewMode(.gallery)
        model.chooseViewingEffect(.paper)
        try #require(await ready(model))
        let shown = try #require(model.displayed), url = model.current?.url
        let motion = try #require(model.effectMotion(for: url, in: .paper))
        #expect(zip(motion.frames, shown.frames).allSatisfy { $0 === $1 } && motion.ends.last == BrowserModel.animationLength(shown))
        // 退场中的别的特效、旁边的展位都不动
        #expect(model.effectMotion(for: url, in: .hall) == nil)
        #expect(model.effectMotion(for: model.items[2].url, in: .paper) == nil)
        model.next()
        #expect(model.effectMotion(for: url, in: .paper) == nil)
    }

    @Test("带透明的动图：透明处露出画框底，不叠着第一帧的影子")
    func transparentFrame() throws {
        let first = try solid((1, 0, 0)), second = try solid((0, 0, 1), hole: true)
        let motion = try #require(EffectMotion(frames: [first, second], durations: [1, 10000], start: Date(timeIntervalSinceNow: -5)))
        let host = NSHostingView(rootView: EffectPhoto(image: first, rotation: 0)
            .mounted(CGSize(width: 120, height: 80), ambient: false, motion: motion))
        host.frame = CGRect(x: 0, y: 0, width: 120, height: 80)
        host.layoutSubtreeIfNeeded()
        let bits = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bits)
        let k = bits.pixelsWide / 120
        let center = try #require(bits.colorAt(x: 60 * k, y: 40 * k)?.usingColorSpace(.sRGB))
        let edge = try #require(bits.colorAt(x: 10 * k, y: 10 * k)?.usingColorSpace(.sRGB))
        #expect(center.redComponent < 0.1 && center.blueComponent < 0.1)
        #expect(edge.blueComponent > 0.7)
    }

    @Test("特效盖住时底下那份动图停下，回到无特效从头接着放")
    func coveredStagePauses() throws {
        let frames = try [solid((1, 0, 0)), solid((0, 0, 1))]
        let content = ImageStageView.Content(url: URL(fileURLWithPath: "/tmp/a.gif"), image: frames[0], pixelSize: CGSize(width: 120, height: 80),
                                             frames: frames, frameDurations: [0.1, 0.1], allowsUpscale: true, identity: ObjectIdentifier(frames[0]))
        func playing(_ layer: CALayer?) -> Bool {
            layer?.animation(forKey: "gif") != nil || (layer?.sublayers ?? []).contains { playing($0) }
        }
        let stage = ImageStageView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        stage.pausesAnimation = true
        stage.setContent(content)
        #expect(!playing(stage.layer))
        stage.pausesAnimation = false
        #expect(playing(stage.layer))
        stage.pausesAnimation = true
        #expect(!playing(stage.layer))
    }
}
