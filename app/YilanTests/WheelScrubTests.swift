import AVFoundation
import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 A12：控制条上滚轮调进度（WS1，spec TW-14 至 TW-24、TW-30；技术方案第二部分 3.9、第 7 节 WS1 一行）

@Suite("滚轮调进度：纯计算（A12）")
struct WheelScrubMathTests {
    @Test("TW-14、TW-30：一步 59 秒的视频 1 秒、正好 1 分钟 5 秒")
    func steps() {
        #expect(VideoTransport.wheelStep(duration: 2) == 1)
        #expect(VideoTransport.wheelStep(duration: 59) == 1)
        #expect(VideoTransport.wheelStep(duration: 60) == 5)
        #expect(VideoTransport.wheelStep(duration: 600) == 5)
        // 10 分钟的视频向下滚 3 格：前进 15 秒
        var t = 100.0
        for _ in 0..<3 { t = VideoTransport.seekTarget(from: t, by: VideoTransport.wheelStep(duration: 600), duration: 600) }
        #expect(t == 115)
    }

    @Test("TW-20：平滑滚动鼠标累计够 30 算一步，余下的留着，方向和 delta 同号")
    func smoothAccumulation() {
        var acc: CGFloat = 0
        #expect(VideoTransport.smoothWheelSteps(&acc, adding: -12) == 0)
        #expect(VideoTransport.smoothWheelSteps(&acc, adding: -12) == 0)
        #expect(VideoTransport.smoothWheelSteps(&acc, adding: -12) == -1)
        #expect(acc == -6)
        #expect(VideoTransport.smoothWheelSteps(&acc, adding: -70) == -2)
        #expect(VideoTransport.smoothWheelSteps(&acc, adding: 50) == 1)
    }

    @Test("TW-17：提示是新时间加累计秒数，后退用「−」（U+2212）")
    func readoutText() {
        let forward = VideoPlayerController.wheelReadout(time: 22, moved: 5)
        #expect(forward.hasPrefix("0:22 · +5"))
        let back = VideoPlayerController.wheelReadout(time: 65, moved: -15)
        #expect(back.hasPrefix("1:05 · \u{2212}15"))
        #expect(!back.contains("-"))
        #expect(VideoPlayerController.wheelReadout(time: 0, moved: 0).hasPrefix("0:00 · +0"))
    }
}

@Suite("滚轮调进度：播放器（A12）", .serialized)
@MainActor
struct WheelScrubPlayerTests {
    /// 两秒长的视频（60 帧）
    static let twoSeconds = FrameVideo.Spec(codec: .h264, fileType: .mov, ext: "mov", frameValue: 1, timescale: 30, frames: 60)

    private func player(_ url: URL, loop: Bool = false) async throws -> VideoPlayerController {
        let video = VideoPlayerController(loopAtEnd: { loop }, autoplay: { false })
        video.prepare(try MetaFixtures.item(url))
        for _ in 0..<200 where !video.isReady { try await Task.sleep(for: .milliseconds(20)) }
        try #require(video.isReady)
        return video
    }

    @Test("TW-14、TW-15、TW-17、TW-18：暂停中滚三格前进三步、提示累计、亮边；往回一格累计减一；停了以后提示和亮边消失")
    func notchesWhilePaused() async throws {
        let video = try await player(MetaFixtures.sample.appendingPathComponent("river.mp4"))
        defer { video.stop() }
        video.seek(to: 2, precise: true)
        for _ in 0..<3 { video.wheelStep(1) }
        #expect(video.currentTime == 5)
        #expect(video.readout == .wheel(VideoPlayerController.wheelReadout(time: 5, moved: 3)))
        #expect(video.wheelGlow)
        #expect(!video.isPlaying)
        video.wheelStep(-1)
        #expect(video.currentTime == 4)
        #expect(video.readout == .wheel(VideoPlayerController.wheelReadout(time: 4, moved: 2)))
        video.endWheelScrub()
        #expect(video.readout == nil)
        #expect(!video.wheelGlow)
        // 下一次滚动重新累计
        video.wheelStep(-1)
        #expect(video.readout == .wheel(VideoPlayerController.wheelReadout(time: 3, moved: -1)))
        // 开头停住
        for _ in 0..<5 { video.wheelStep(-1) }
        #expect(video.currentTime == 0)
    }

    @Test("TW-30、TW-16：2 秒的视频一格 1 秒，两格到尾停住；播放中滚到结尾不循环")
    func stopsAtEnd() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await FrameVideo.make(Self.twoSeconds, in: dir)
        let video = try await player(url, loop: true)
        defer { video.stop() }
        video.wheelStep(1)
        #expect(abs(video.currentTime - 1) < 0.001)
        video.wheelStep(1)
        #expect(abs(video.currentTime - video.duration) < 0.001)
        video.wheelStep(1)
        #expect(abs(video.currentTime - video.duration) < 0.001)
        #expect(video.readout == .wheel(VideoPlayerController.wheelReadout(time: video.duration, moved: video.duration)))
        video.endWheelScrub()
        // 播放中滚到结尾：停在结尾，不从头再播（「播完后循环」开着）
        video.seek(to: 0, precise: true)
        video.play()
        try await Task.sleep(for: .milliseconds(200))
        video.wheelStep(1)
        video.wheelStep(1)
        #expect(await T5.waitFor { !video.isPlaying })
        try await Task.sleep(for: .milliseconds(300))
        #expect(!video.isPlaying)
        #expect(video.currentTime == video.duration)
    }

    @Test("TW-19：触控板向右滑控制条宽度的 10%，进度前进总时长的 10%；松手后结束拖动")
    func swipe() async throws {
        let video = try await player(MetaFixtures.sample.appendingPathComponent("river.mp4"))
        defer { video.stop() }
        video.wheelSwipe(.began, fingerDX: 0, barWidth: 640)
        #expect(video.isScrubbing)
        video.wheelSwipe(.changed, fingerDX: 32, barWidth: 640)
        video.wheelSwipe(.changed, fingerDX: 32, barWidth: 640)
        video.wheelSwipe(.ended, fingerDX: 0, barWidth: 640)
        #expect(!video.isScrubbing)
        #expect(abs(video.currentTime - video.duration * 0.1) < 0.001)
        guard case .wheel = video.readout else { Issue.record("没有提示"); return }
        // 往左滑超过开头：停在 0
        video.wheelSwipe(.began, fingerDX: -640, barWidth: 640)
        video.wheelSwipe(.ended, fingerDX: 0, barWidth: 640)
        #expect(video.currentTime == 0)
    }

    @Test("TW-24：没准备好时没有反应")
    func notReady() {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        video.wheelStep(1)
        video.wheelSwipe(.began, fingerDX: 10, barWidth: 640)
        #expect(video.readout == nil)
        #expect(!video.wheelGlow)
        #expect(!video.isScrubbing)
    }
}

@Suite("滚轮调进度：控制条（A12）", .serialized)
@MainActor
struct WheelScrubModelTests {
    @Test("TW-17、VX-13：滚的时候控制条不淡出；停止 0.8 秒后提示、亮边、hold 一起放掉")
    func lingerClears() async throws {
        let dir = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        defer { m.video.stop() }
        try #require(await T5.waitFor { m.video.isReady })
        m.noteWheelOnFloatingBar()
        m.video.wheelStep(1)
        #expect(m.floatingBarHolds.contains(.wheel))
        #expect(m.video.wheelGlow)
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.video.readout != nil)
        #expect(await T5.waitFor { !m.floatingBarHolds.contains(.wheel) })
        #expect(m.video.readout == nil)
        #expect(!m.video.wheelGlow)
    }
}
