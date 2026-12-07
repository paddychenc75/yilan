import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// 幻灯片控制条（v0.7 B10；SL-84 至 SL-97、SL-130、TW-25；技术方案第三部分 3.4.5、3.4.9）

@Suite("幻灯片控制条：样子、间隔菜单、显隐、淡入淡出、滚轮")
@MainActor
struct SlideshowBarTests {
    private func bar(isVideo: Bool, total: Int = 40, interval: Int = 3, shuffle: Bool = false) -> SlideshowBar {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        return SlideshowBar(video: video, isVideo: isVideo, paused: false, position: 12, total: total, interval: interval, loop: false,
                            shuffle: shuffle)
    }

    /// 控制条的理想宽（视频的进度条按 190 算）
    private func width(_ view: some View) -> CGFloat {
        NSHostingView(rootView: view).fittingSize.width
    }

    private func model(_ names: [String]) throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(names))
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        return m
    }

    private func advance(_ m: BrowserModel, by seconds: Double) {
        m.slideshowRuntime.clock.manual = (m.slideshowRuntime.clock.manual ?? 0) + seconds
        m.slideshowTick()
    }

    @Test("SL-85、SL-86：照片上没有进度条，比视频窄；按钮文字「每张 3 秒」")
    func layout() {
        let photo = width(bar(isVideo: false))
        let video = width(bar(isVideo: true))
        #expect(photo > 200)
        #expect(video > photo + SlideshowBar.minTrackWidth)
        #expect(SlideshowBar.intervalTitle(3) == String(localized: "每张 \(3) 秒"))
        #expect(SlideshowBar.intervalTitle(10) == String(localized: "每张 \(10) 秒"))
    }

    @Test("SL-130：最小窗口（640）里视频的控制条放得下，左右各留 32，进度条不短于 80")
    func minimumWindow() {
        let region = StageLayout(size: CGSize(width: 640, height: 440), mode: .fill, panelOpen: false).barRegion.width
        let room = region - 64
        // 进度条按最短 80 算时整条要多宽
        let fixed = width(bar(isVideo: true)) - SlideshowBar.trackWidth + SlideshowBar.minTrackWidth
        #expect(fixed <= room)
    }

    @Test("SL-97：间隔菜单是小标题、四个间隔（当前的打勾）、分隔线、循环播放、随机顺序（SL11）")
    func intervalMenu() {
        let menu = SlideshowIntervalMenu.make(interval: 5, loop: true, shuffle: false, onInterval: { _ in },
                                              onToggleLoop: {}, onToggleShuffle: {})
        let titles = menu.items.map(\.title)
        #expect(titles.first == String(localized: "每张停留"))
        #expect(menu.items.first?.isSectionHeader == true)
        #expect(menu.items.count == 8)
        #expect(menu.items[5].isSeparatorItem)
        #expect(titles[6] == String(localized: "循环播放"))
        #expect(menu.items[6].state == .on)
        #expect(titles[7] == String(localized: "随机顺序"))
        #expect(menu.items[7].state == .off)
        let checked = menu.items[1...4].filter { $0.state == .on }.map(\.title)
        #expect(checked == [String(localized: "slideshow.interval.seconds \(5)")])
        let on = SlideshowIntervalMenu.make(interval: 3, loop: false, shuffle: true, onInterval: { _ in },
                                            onToggleLoop: {}, onToggleShuffle: {})
        #expect(on.items[6].state == .off)
        #expect(on.items[7].state == .on)
    }

    @Test("SL-113：随机时计数前多一个小标记，控制条变宽；最小窗口里照样放得下")
    func shuffleMark() {
        let plain = width(bar(isVideo: false))
        let marked = width(bar(isVideo: false, shuffle: true))
        #expect(marked >= plain + 20)
        let region = StageLayout(size: CGSize(width: 640, height: 440), mode: .fill, panelOpen: false).barRegion.width
        let fixed = width(bar(isVideo: true, interval: 10, shuffle: true)) - SlideshowBar.trackWidth + SlideshowBar.minTrackWidth
        #expect(fixed <= region - 64)
    }

    @Test("SL-45、SL-96：菜单里点间隔、循环：改了设置，当前这一张按新间隔计时")
    func intervalMenuActions() async throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        m.toggleSlideshow()
        let menu = SlideshowIntervalMenu.make(interval: 3, loop: false, shuffle: false, onInterval: { m.setSlideshowInterval($0) },
                                              onToggleLoop: { m.toggleSlideshowLoop() },
                                              onToggleShuffle: { m.toggleSlideshowShuffle() })
        let ten = try #require(menu.items[4].target as? NSObject)
        _ = ten.perform(menu.items[4].action, with: menu.items[4])
        #expect(m.settings.slideshowInterval == 10)
        _ = (menu.items[6].target as? NSObject)?.perform(menu.items[6].action, with: menu.items[6])
        #expect(m.settings.slideshowLoop)
        _ = (menu.items[7].target as? NSObject)?.perform(menu.items[7].action, with: menu.items[7])
        #expect(m.settings.slideshowShuffle)
        #expect(m.slideshowShuffling)
        m.stopSlideshow()
    }

    @Test("SL-91：暂停时控制条一直显示（挂住浮动控制条）；继续、退出后放开")
    func pausedHoldsBar() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        m.toggleSlideshow()
        #expect(!m.floatingBarHolds.contains(.slideshowPaused))
        m.toggleSlideshowPause()
        #expect(m.floatingBarHolds.contains(.slideshowPaused))
        #expect(m.floatingBarVisible)
        m.toggleSlideshowPause()
        #expect(!m.floatingBarHolds.contains(.slideshowPaused))
        m.toggleSlideshowPause()
        m.stopSlideshow()
        #expect(!m.floatingBarHolds.contains(.slideshowPaused))
    }

    @Test("SL-24、SL-25：自动换张给 0.3 秒淡入淡出，手动换张不给")
    func fade() async throws {
        let m = try model(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        m.toggleSlideshow()
        #expect(m.slideshowFade(for: m.current?.url) == nil)
        #expect(await T5.waitFor { m.slideshow?.phase == .timing })
        advance(m, by: 3)
        #expect(m.currentIndex == 1)
        #expect(m.slideshowFade(for: m.current?.url) == 0.3)
        m.next()
        #expect(m.currentIndex == 2)
        #expect(m.slideshowFade(for: m.current?.url) == nil)
        m.stopSlideshow()
        #expect(m.slideshowFade(for: m.current?.url) == nil)
    }

    @Test("TW-25：轮到视频时整条幻灯片控制条（按它自己的宽）都算控制条；轮到照片时算画面")
    func wheelGeometry() {
        let size = CGSize(width: 1200, height: 800)
        let layout = StageLayout(size: size, mode: .fill, panelOpen: false)
        func target(_ x: CGFloat, barShown: Bool, width: CGFloat?) -> WheelTarget {
            StageZones.wheelTarget(x: x, yFromTop: size.height - 30, layout: layout, dockShown: false,
                                   stripVisible: true, barShown: barShown, barWidth: width)
        }
        // 幻灯片控制条宽 620：两端的退出、上一张都算
        #expect(target(600 + 305, barShown: true, width: 620) == .floatingBar)
        #expect(target(600 - 305, barShown: true, width: 620) == .floatingBar)
        // 超出它自己的宽（但在视频控制条的宽以内）算画面
        #expect(target(600 + 315, barShown: true, width: 620) == .stage)
        #expect(target(600 + 315, barShown: true, width: nil) == .floatingBar)
        // 照片：没有进度条，滚轮照样换张
        #expect(target(600, barShown: false, width: 300) == .stage)
    }

    @Test("TW-25：幻灯片里轮到视频时幻灯片控制条接进滚轮分流（按它报上来的宽）；轮到照片、控制条淡出后不算；退出后回到视频控制条的宽")
    func wheelWiring() async throws {
        let m = try model(["aurora.jpg", "river.mp4"])
        defer { m.stopSlideshow(); m.video.stop() }
        m.toggleSlideshow()
        try #require(m.slideshow != nil)
        m.slideshowRuntime.barWidth = 620
        #expect(m.current?.name == "aurora.jpg")
        #expect(!m.wheelBarShown)   // 照片：滚轮照样换张（SL-63）
        #expect(m.wheelBarWidth == 620)
        m.next()
        #expect(m.current?.name == "river.mp4")
        #expect(m.wheelBarShown)
        #expect(m.wheelBarWidth == 620)
        m.floatingBarVisible = false
        #expect(!m.wheelBarShown)   // 淡出后那里算画面（TW-23）
        m.floatingBarVisible = true
        m.stopSlideshow()
        #expect(m.wheelBarWidth == nil)
        #expect(m.wheelBarShown)   // 平时的视频控制条（TW-14）
    }

    @Test("TW-16、TW-25、SL-54：幻灯片里在控制条上把视频滚到结尾当作播完，换下一张（幻灯片中例外，负责人 2026-12-07 定）；平时看视频停在结尾不换")
    func wheelToEndInSlideshow() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        // 20 秒的视频（一格 1 秒），前后各一张照片
        let spec = FrameVideo.Spec(codec: .h264, fileType: .mov, ext: "mov", frameValue: 1, timescale: 30, frames: 600)
        let clip = try await FrameVideo.make(spec, in: dir)
        for name in ["aurora.jpg", "zz.jpg"] {
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent(name))
        }
        let m = try T5.model(dir)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        defer { m.stopSlideshow(); m.video.stop() }
        let videoIndex = try #require(m.items.firstIndex { $0.name == clip.lastPathComponent })

        // 平时：播放中滚到结尾停住，不换文件（TW-16）
        m.select(videoIndex)
        try #require(await T5.waitFor { m.video.isReady })
        m.video.play()
        for _ in 0..<25 { m.video.wheelStep(1) }
        #expect(await T5.waitFor { !m.video.isPlaying })
        try await Task.sleep(for: .milliseconds(400))
        #expect(m.current?.name == clip.lastPathComponent)
        m.video.endWheelScrub()

        // 幻灯片：从这段视频开始（从头播，SL-55），滚到结尾就换下一张，不等 20 秒放完
        m.toggleSlideshow()
        try #require(m.slideshow != nil)
        try #require(await T5.waitFor { m.video.isReady && m.video.isPlaying && m.video.currentTime < 5 })
        for _ in 0..<25 { m.video.wheelStep(1) }
        #expect(await T5.waitFor { m.current?.name == "zz.jpg" })
        #expect(m.slideshow != nil)
    }
}
