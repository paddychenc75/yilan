import AVFoundation
import Foundation
import Testing
@testable import Yilan

// v0.7 A8：倍速（VT1，技术方案第二部分 3.7、第 7 节）

@MainActor
private func sampleVideo(_ name: String = "river.mp4") throws -> MediaItem {
    let url = MetaFixtures.sample.appendingPathComponent(name)
    try #require(FileManager.default.fileExists(atPath: url.path))
    return try MetaFixtures.item(url)
}

@MainActor
private func waitForDuration(_ video: VideoPlayerController) async {
    for _ in 0..<100 where video.duration <= 0 { try? await Task.sleep(for: .milliseconds(50)) }
}

@Suite("倍速：播放器（A8）", .serialized)
@MainActor
struct VideoSpeedTests {
    @Test("VT-07、VT-10：2 倍真的播 1 秒墙上时间走 2 秒媒体时间；不变调用 timeDomain")
    func playsAtDoubleSpeed() async throws {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        defer { video.stop() }
        video.prepare(try sampleVideo())
        await waitForDuration(video)
        try #require(video.duration >= 3.5, "样例视频太短：\(video.duration)")
        #expect(video.player.currentItem?.audioTimePitchAlgorithm == .timeDomain)
        video.setSpeed(2)
        #expect(video.player.defaultRate == 2 && video.player.rate == 0)   // 暂停时不碰 rate，不会自己播起来
        video.play()
        // 等真的开始走
        for _ in 0..<100 where video.player.currentTime().seconds <= 0.05 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(video.player.rate == 2)
        let clock = ContinuousClock()
        let wall0 = clock.now
        let media0 = video.player.currentTime().seconds
        try await Task.sleep(for: .seconds(1))
        let media1 = video.player.currentTime().seconds
        let wall = (clock.now - wall0) / .seconds(1)
        let ratio = (media1 - media0) / wall
        #expect(ratio > 1.8 && ratio < 2.2, "2 倍速下媒体时间和墙上时间之比是 \(ratio)")
        // 暂停后 rate 是 0；再播还是 2 倍（VT-03）
        video.pause()
        #expect(video.player.rate == 0 && !video.isPlaying)
        video.play()
        #expect(video.player.rate == 2)
    }

    @Test("VT-03：暂停中选倍速仍然暂停，下次播放用新速度；播放中选立刻生效；不在五档里的不认")
    func speedWhilePausedAndPlaying() async throws {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        defer { video.stop() }
        video.prepare(try sampleVideo())
        await waitForDuration(video)
        video.setSpeed(1.5)
        #expect(video.speed == 1.5 && !video.isPlaying && video.player.rate == 0 && video.player.defaultRate == 1.5)
        video.play()
        #expect(video.player.rate == 1.5)
        video.setSpeed(0.5)
        #expect(video.player.rate == 0.5 && video.isPlaying)
        video.setSpeed(3)
        #expect(video.speed == 0.5)
    }

    @Test("VT-08：切到下一个视频仍是选定的倍速；新的播放器（退出一览再打开）是 1×")
    func speedPersistsAcrossVideos() async throws {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        defer { video.stop() }
        video.prepare(try sampleVideo())
        video.setSpeed(2)
        video.prepare(try sampleVideo("IMG_2036.mov"))
        #expect(video.speed == 2 && video.player.defaultRate == 2)
        #expect(video.player.currentItem?.audioTimePitchAlgorithm == .timeDomain)
        let fresh = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        #expect(fresh.speed == 1 && fresh.effectiveSpeed == 1)
    }

    @Test("VT-12：幻灯片里生效的倍速是 1、播完不循环并叫一次 onPlayedToEnd；关掉后回到原来选的倍速")
    func slideshowMode() async throws {
        var loop = true
        let video = VideoPlayerController(loopAtEnd: { loop }, autoplay: { false })
        defer { video.stop() }
        video.prepare(try sampleVideo())
        await waitForDuration(video)
        try #require(video.duration > 1)
        video.setSpeed(2)
        video.slideshowMode = true
        #expect(video.effectiveSpeed == 1 && video.player.defaultRate == 1)
        var ended = 0
        video.onPlayedToEnd = { ended += 1 }
        video.seek(to: max(0, video.duration - 0.4), precise: true)
        video.play()
        #expect(video.player.rate == 1)
        #expect(await T5.waitFor { ended == 1 })
        #expect(!video.isPlaying)   // 「播完后循环」开着也不循环
        video.slideshowMode = false
        #expect(video.effectiveSpeed == 2 && video.player.defaultRate == 2)
        // 不在幻灯片里：循环保持选定的倍速（VT-11）
        loop = true
        ended = 0
        video.seek(to: max(0, video.duration - 0.4), precise: true)
        video.play()
        #expect(await T5.waitFor { ended == 1 })
        #expect(video.isPlaying && video.player.rate == 2)
    }
}

@Suite("倍速：菜单（A8）", .serialized)
@MainActor
struct SpeedMenuModelTests {
    private func model() throws -> (BrowserModel, URL) {
        let dir = try MetaFixtures.copy(["river.mp4", "aurora.jpg"])
        let m = try T5.model(dir)
        let index = try #require(m.items.firstIndex { $0.kind == .video })
        m.select(index)
        return (m, dir)
    }

    @Test("VT-02 至 VT-04：点按钮开关菜单，开着时控制条不淡出；选一档生效并关掉；Esc 只关菜单")
    func openChooseClose() throws {
        let (m, dir) = try model()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        #expect(m.currentHasVideoBar && !m.speedMenuOpen)
        m.toggleSpeedMenu()
        #expect(m.speedMenuOpen && m.floatingBarHolds.contains(.speedMenu))
        m.toggleSpeedMenu()   // 再点一次按钮
        #expect(!m.speedMenuOpen && !m.floatingBarHolds.contains(.speedMenu))
        m.toggleSpeedMenu()
        m.chooseSpeed(1.25)
        #expect(m.video.speed == 1.25 && !m.speedMenuOpen && !m.floatingBarHolds.contains(.speedMenu))
        // Esc：菜单开着时只关它，铺满、信息面板等都不动（VX-56）
        m.setInfoVisible(true)
        m.toggleSpeedMenu()
        #expect(m.handleEscapeInGallery())
        #expect(!m.speedMenuOpen && m.infoVisible && m.video.speed == 1.25)
        m.video.setSpeed(1)
    }

    @Test("照片上没有倍速菜单；辅助功能读「播放速度，1.5 倍」")
    func photoAndAccessibility() throws {
        let (m, dir) = try model()
        defer { m.video.stop(); try? FileManager.default.removeItem(at: dir) }
        let photo = try #require(m.items.firstIndex { $0.kind == .image })
        m.select(photo)
        m.toggleSpeedMenu()
        #expect(!m.speedMenuOpen)
        #expect(BrowserModel.speedAccessibilityValue(1.5) == String(localized: "\("1.5") 倍"))
        #expect(BrowserModel.speedAccessibilityValue(0.5).contains("0.5"))
    }
}
