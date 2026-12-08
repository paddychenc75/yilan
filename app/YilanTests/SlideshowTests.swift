import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Yilan

// 幻灯片核心（v0.7 B9；技术方案第三部分 3.4、第 7 节「幻灯片」）

@Suite("幻灯片：计时器（假时间）")
struct SlideshowTimerTests {
    @Test("开始、停住、接着走、从头")
    func timer() {
        var t = SlideshowTimer()
        #expect(t.deadline() == nil)
        t.start(3, at: 10)
        #expect(t.deadline() == 13)
        t.freeze(at: 11)
        #expect(t.deadline() == nil)
        #expect(t.left(at: 50) == 2)
        t.resume(at: 20)
        #expect(t.deadline() == 22)
        t.start(5, at: 21)
        #expect(t.deadline() == 26)
        t.start(5, at: 30, running: false)
        #expect(t.deadline() == nil)
        t.resume(at: 31)
        #expect(t.deadline() == 36)
        t.clear()
        #expect(t.deadline() == nil)
        #expect(t.left(at: 0) == nil)
    }
}

@Suite("幻灯片：会话的状态机（假时间）")
struct SlideshowSessionTests {
    private let url = URL(fileURLWithPath: "/tmp/a.jpg")

    @Test("SL-41、SL-42：RAW 先到的内嵌预览不计时，完整解码出来才计；相机预览图算")
    func rawTimesFromFullDecode() {
        var s = SlideshowSession()
        s.load(url, isVideo: false, now: 0)
        #expect(s.phase == .waitingForImage)
        s.shown(isPreview: true, isCameraPreview: false, animation: 0, interval: 3, now: 1)
        #expect(s.phase == .waitingForImage)
        // 推 7.9 秒（离 8 秒兜底还差一点）：不换
        do { let r = s.fire(now: 7.9, interval: 3); #expect(!r) }
        s.shown(isPreview: false, isCameraPreview: false, animation: 0, interval: 3, now: 4)
        #expect(s.phase == .timing)
        do { let r = s.fire(now: 6.9, interval: 3); #expect(!r) }
        do { let r = s.fire(now: 7, interval: 3); #expect(r) }

        var p = SlideshowSession()
        p.load(url, isVideo: false, now: 0)
        p.shown(isPreview: true, isCameraPreview: true, animation: 0, interval: 3, now: 2)
        #expect(p.phase == .timing)
        #expect(p.timer.deadline() == 5)
    }

    @Test("SL-43：等了 8 秒还没清晰画面，按已经显示的开始计时")
    func waitLimit() {
        var s = SlideshowSession()
        s.load(url, isVideo: false, now: 0)
        do { let r = s.fire(now: 7.99, interval: 3); #expect(!r) }
        do { let r = s.fire(now: 8, interval: 3); #expect(!r) }
        #expect(s.phase == .timing)
        do { let r = s.fire(now: 10.9, interval: 3); #expect(!r) }
        do { let r = s.fire(now: 11, interval: 3); #expect(r) }
        // 清晰的画面晚到了也不再重新计时
        var late = SlideshowSession()
        late.load(url, isVideo: false, now: 0)
        _ = late.fire(now: 8, interval: 3)
        late.shown(isPreview: false, isCameraPreview: false, animation: 0, interval: 3, now: 9)
        #expect(late.timer.deadline() == 11)
    }

    @Test("SL-56：动图至少一遍，不满间隔按间隔；SL-123：出错卡片停 1 秒")
    func gifAndFailure() {
        var s = SlideshowSession()
        s.load(url, isVideo: false, now: 0)
        s.shown(isPreview: false, isCameraPreview: false, animation: 4.5, interval: 3, now: 0)
        #expect(s.timer.deadline() == 4.5)
        var short = SlideshowSession()
        short.load(url, isVideo: false, now: 0)
        short.shown(isPreview: false, isCameraPreview: false, animation: 0.8, interval: 3, now: 0)
        #expect(short.timer.deadline() == 3)
        var f = SlideshowSession()
        f.load(url, isVideo: false, now: 0)
        f.failed(now: 2)
        do { let r = f.fire(now: 2.9, interval: 10); #expect(!r) }
        do { let r = f.fire(now: 3, interval: 10); #expect(r) }
    }

    @Test("SL-44、SL-46、SL-47：菜单、面板开着停住，关掉后接着剩下的时间")
    func holdsKeepRemaining() {
        var s = SlideshowSession()
        s.load(url, isVideo: false, now: 0)
        s.shown(isPreview: false, isCameraPreview: false, animation: 0, interval: 3, now: 0)
        _ = s.setHold(.menu, true, now: 1)
        #expect(!s.isRunning)
        do { let r = s.fire(now: 100, interval: 3); #expect(!r) }
        _ = s.setHold(.filterPanel, true, now: 2)
        _ = s.setHold(.menu, false, now: 50)
        #expect(!s.isRunning)
        _ = s.setHold(.filterPanel, false, now: 60)
        #expect(s.timer.deadline() == 62)
    }

    @Test("SL-60、SL-61、SL-75：暂停、确认框取消后这一张从头计时")
    func pauseRestarts() {
        var s = SlideshowSession()
        s.load(url, isVideo: false, now: 0)
        s.shown(isPreview: false, isCameraPreview: false, animation: 0, interval: 3, now: 0)
        _ = s.setUserPaused(true, now: 2)
        #expect(s.looksPaused)
        #expect(!s.videoShouldPlay)
        do { let r = s.fire(now: 30, interval: 3); #expect(!r) }
        _ = s.setUserPaused(false, now: 40)
        #expect(s.timer.deadline() == 43)
        _ = s.setConfirmPaused(true, now: 41)
        #expect(s.looksPaused)
        _ = s.setConfirmPaused(false, now: 90)
        #expect(s.timer.deadline() == 93)
        // 菜单开着时暂停再继续：菜单还开着，仍然停住
        _ = s.setHold(.menu, true, now: 91)
        _ = s.setUserPaused(true, now: 91)
        _ = s.setUserPaused(false, now: 92)
        #expect(s.timer.deadline() == nil)
    }

    @Test("SL-45：改了间隔，当前这一张按新间隔从头计时")
    func intervalChange() {
        var s = SlideshowSession()
        s.load(url, isVideo: false, now: 0)
        s.shown(isPreview: false, isCameraPreview: false, animation: 0, interval: 3, now: 0)
        s.intervalChanged(10, now: 2)
        #expect(s.timer.deadline() == 12)
    }

    @Test("SL-46、SL-48：视频不计时；播完时菜单开着要等它关")
    func videoEnd() {
        var s = SlideshowSession()
        s.load(url, isVideo: true, now: 0)
        #expect(s.phase == .video)
        #expect(s.timer.deadline() == nil)
        do { let r = s.fire(now: 1000, interval: 3); #expect(!r) }
        do { let r = s.videoEnded(); #expect(r) }
        var held = SlideshowSession()
        held.load(url, isVideo: true, now: 0)
        _ = held.setHold(.filterPanel, true, now: 1)
        #expect(held.videoShouldPlay)   // 面板开着视频照常播
        do { let r = held.videoEnded(); #expect(!r) }
        #expect(held.phase == .videoEnded)
        do { let r = held.setHold(.filterPanel, false, now: 5); #expect(r) }
    }
}

/// 只记次数的不熄屏
@MainActor
final class FakeSleepBlocker: SleepBlocker {
    var begins = 0
    var ends = 0
    var active: Bool { begins > ends }
    func begin() { begins += 1 }
    func end() { ends += 1 }
}

@Suite("幻灯片：开始、换张、暂停、退出（B9）")
@MainActor
struct SlideshowModelTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg", "mountains.svg"]

    private func model(_ names: [String]? = nil, settings: AppSettings? = nil) throws -> (BrowserModel, FakeSleepBlocker) {
        let m = try T5.model(try MetaFixtures.copy(names ?? photos), settings: settings)
        m.slideshowRuntime.clock.manual = 0
        let blocker = FakeSleepBlocker()
        m.slideshowRuntime.sleepBlocker = blocker
        return (m, blocker)
    }

    /// 把假时间往前推，到点的照常处理
    private func advance(_ m: BrowserModel, by seconds: Double) {
        m.slideshowRuntime.clock.manual = (m.slideshowRuntime.clock.manual ?? 0) + seconds
        m.slideshowTick()
    }

    /// 等当前这一张清晰的画面出来、开始计时
    @discardableResult
    private func waitTiming(_ m: BrowserModel) async -> Bool {
        await T5.waitFor { m.slideshow?.phase == .timing || m.slideshow?.phase == .failed || m.slideshow == nil }
    }

    private func index(_ m: BrowserModel, _ name: String) throws -> Int {
        try #require(m.items.firstIndex { $0.name == name })
    }

    @Test("SL1、SL2：从当前这一张开始，按列表顺序放；进入铺满，开关不动")
    func startsFromCurrentAndAdvances() async throws {
        let (m, _) = try model()
        m.select(1)
        m.toggleSlideshow()
        #expect(m.slideshow != nil)
        #expect(m.stageMode == .fill)
        #expect(!m.fillWindow)
        #expect(m.slideshowPosition == 2)
        for expected in 2...4 {
            await waitTiming(m)
            advance(m, by: 2.9)
            #expect(m.currentIndex == expected - 1)
            advance(m, by: 0.1)
            #expect(m.currentIndex == expected)
        }
        #expect(m.slideshowMenuItem().title == String(localized: "退出幻灯片"))
        m.toggleSlideshow()
        #expect(m.slideshow == nil)
        #expect(m.stageMode == .normal)
        #expect(m.currentIndex == 4)   // 停在退出时那一张（SL-35）
        #expect(m.slideshowMenuItem().title == String(localized: "幻灯片播放"))
    }

    @Test("SL-12、SL-13、SL-38：图标视图里开始：单选、多选取焦点、没选取第一项；进大图；退出后空格回图标视图")
    func entryPoints() async throws {
        let (m, _) = try model()
        let urls = m.items.map(\.url)
        // 单选
        m.setViewMode(.grid)
        m.grid = .single(urls[2])
        m.toggleSlideshow()
        #expect(m.viewMode == .gallery)
        #expect(m.current?.url == urls[2])
        m.stopSlideshow()
        #expect(m.cameFromGrid)
        #expect(m.handleKey(try T5.key(49, " ")))   // 空格回图标视图
        #expect(m.viewMode == .grid)
        // 多选：从有焦点的那一项
        m.grid = GridSelectionState(selection: [urls[0], urls[3]], focus: urls[3], anchor: urls[0], lastClicked: urls[3])
        m.toggleSlideshow()
        #expect(m.current?.url == urls[3])
        m.setViewMode(.grid)
        #expect(m.slideshow == nil)   // 切到图标视图自动退出（SL-103）
        // 没选中：第一项
        m.grid = .empty
        m.toggleSlideshow()
        #expect(m.current?.url == urls[0])
        #expect(m.slideshow != nil)
        m.stopSlideshow()
        // 右键点的那一张（SL-05）
        m.toggleSlideshow(from: m.items[4])
        #expect(m.current?.url == urls[4])
        m.stopSlideshow()
    }

    @Test("SL-16：当前列表是空的不开始，出警告提示条")
    func emptyList() throws {
        let (m, _) = try model([])
        m.toggleSlideshow()
        #expect(m.slideshow == nil)
        // v0.7 CW-67 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "这里没有可以放的内容"))
        #expect(m.toast?.tone == .warning)
    }

    @Test("SL1：筛选后只放结果；SL-82：进行中改类型，当前还在就不动、不重新计时")
    func followsFilter() async throws {
        let (m, _) = try model(["aurora.jpg", "river.mp4", "harbor_night.png", "IMG_2034.jpg"])
        m.setFilter(.images)
        #expect(!m.items.contains { $0.kind == .video })
        m.select(0)
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 1)
        let deadline = m.slideshow?.timer.deadline()
        m.setFilter(.all)
        #expect(m.slideshow?.timer.deadline() == deadline)
        m.setFilter(.images)
        #expect(m.slideshow?.timer.deadline() == deadline)
        var seen: [MediaItem] = []
        for _ in 0..<5 {
            guard let c = m.current, m.slideshow != nil else { break }
            seen.append(c)
            await waitTiming(m)
            advance(m, by: 3)
        }
        #expect(seen.allSatisfy { $0.kind == .image })
        #expect(seen.count == 3)
        #expect(m.slideshow == nil)
    }

    @Test("SL-40：间隔全应用记一个；读到不认识的值当 3 秒")
    func intervalPersists() throws {
        let suite = T5.suite()
        let settings = AppSettings(defaults: suite.defaults)
        #expect(settings.slideshowInterval == 3)
        let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
        m.setSlideshowInterval(10)
        #expect(AppSettings(defaults: suite.defaults).slideshowInterval == 10)
        suite.defaults.set(7, forKey: AppSettings.Key.slideshowInterval)
        #expect(AppSettings(defaults: suite.defaults).slideshowInterval == 3)
        m.settings.slideshowLoop = true
        #expect(AppSettings(defaults: suite.defaults).slideshowLoop)
    }

    @Test("SL-45：间隔改了，当前这一张按新间隔从头计时")
    func intervalRestarts() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 2)
        m.setSlideshowInterval(5)
        advance(m, by: 4.9)
        #expect(m.currentIndex == 0)
        advance(m, by: 0.1)
        #expect(m.currentIndex == 1)
    }

    @Test("SL5：视频放完才换；不看循环、自动播放，1 倍速；退出后倍速恢复")
    func videoPlaysToEnd() async throws {
        let settings = T5.settings()
        settings.loopVideo = true
        settings.autoplayVideo = false
        let (m, _) = try model(["river.mp4", "scan_003.tif"], settings: settings)
        let video = try index(m, "river.mp4")
        m.select(video)
        m.video.setSpeed(2)
        m.toggleSlideshow()
        #expect(m.video.slideshowMode)
        #expect(m.video.effectiveSpeed == 1)
        #expect(m.video.isPlaying)   // 不看「自动播放」（SL-49），从头播（SL-55）
        #expect(m.slideshow?.phase == .video)
        advance(m, by: 30)
        #expect(m.currentIndex == video)
        m.slideshowVideoDidEnd()
        #expect(await T5.waitFor { m.currentIndex != video })
        m.stopSlideshow()
        #expect(!m.video.slideshowMode)
        #expect(m.video.effectiveSpeed == 2)
    }

    @Test("SL-46：视频播完时筛选面板开着，等面板关了再换")
    func videoWaitsForPanel() async throws {
        let (m, _) = try model(["river.mp4", "scan_003.tif"])
        m.select(try index(m, "river.mp4"))
        m.toggleSlideshow()
        m.toggleFilterPanel()
        #expect(await T5.waitFor { m.slideshow?.holds.contains(.filterPanel) == true })
        m.slideshowVideoDidEnd()
        #expect(await T5.waitFor { m.slideshow?.phase == .videoEnded })
        #expect(m.current?.name == "river.mp4")
        m.closeFilterPanel()
        #expect(await T5.waitFor { m.current?.name == "scan_003.tif" })
    }

    @Test("SL6：空格暂停 10 秒不换；继续后从头计时；暂停着手动换张仍是暂停")
    func pauseResume() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 1)
        #expect(m.handleKey(try T5.key(49, " ")))
        #expect(m.slideshow?.userPaused == true)
        advance(m, by: 10)
        #expect(m.currentIndex == 0)
        #expect(m.handleKey(try T5.key(49, " ")))
        advance(m, by: 2.9)
        #expect(m.currentIndex == 0)
        advance(m, by: 0.1)
        #expect(m.currentIndex == 1)
        m.toggleSlideshowPause()
        m.next()
        #expect(m.currentIndex == 2)
        #expect(m.slideshow?.userPaused == true)
        await waitTiming(m)
        advance(m, by: 20)
        #expect(m.currentIndex == 2)
    }

    @Test("SL-63：手动换张后新的一张重新计时；SL-65、SL-66：到头按循环，不看设置里的到头循环")
    func manualStep() async throws {
        let settings = T5.settings()
        settings.wrapAround = true
        let (m, _) = try model(settings: settings)
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 2)
        #expect(m.handleKey(try T5.key(124, "\u{F703}")))   // →
        #expect(m.currentIndex == 1)
        await waitTiming(m)
        advance(m, by: 2)
        #expect(m.currentIndex == 1)
        // 第一张按 ←：没勾循环不动
        m.first()
        m.previous()
        #expect(m.currentIndex == 0)
        #expect(m.slideshow != nil)
        m.last()
        m.next()
        #expect(m.currentIndex == m.items.count - 1)
        m.settings.slideshowLoop = true
        m.next()
        #expect(m.currentIndex == 0)
        m.previous()
        #expect(m.currentIndex == m.items.count - 1)
    }

    @Test("SL-34、SL-69：退出后布局回到开始之前；开关全程没被改；铺满 + 信息面板 + 幻灯片连按三次 Esc")
    func stopRestoresStage() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        #expect(m.stageMode == .fill)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(m.slideshow == nil)
        #expect(m.stageMode == .normal)
        #expect(!m.fillWindow)
        // 开始之前就铺满的仍铺满
        m.toggleFillWindow()
        m.setInfoVisible(true)
        m.toggleSlideshow()
        #expect(!m.canToggleFillWindow)   // 幻灯片里铺满是灰的（SL-81）
        #expect(m.handleKey(try T5.key(3, "F", .shift)))
        #expect(m.fillWindow)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(m.slideshow == nil)
        #expect(m.infoVisible)
        #expect(m.stageMode == .fill)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(!m.infoVisible)
        #expect(m.handleKey(try T5.key(53, "\u{1B}")))
        #expect(m.stageMode == .normal)
    }

    @Test("SL-70：按 4 打星不中断、不重新计时")
    func ratingDoesNotInterrupt() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 1)
        let deadline = m.slideshow?.timer.deadline()
        #expect(m.handleKey(try T5.key(21, "4")))
        #expect(m.slideshow?.timer.deadline() == deadline)
        #expect(m.slideshow?.isRunning == true)
        #expect(m.currentIndex == 0)
    }

    @Test("SL-62、SL-09：图标视图里按 ⇧⌘F 开始，空格是暂停；再按 ⇧⌘F 退出；编辑中按没有反应")
    func shortcutFromGrid() async throws {
        let (m, _) = try model()
        m.setViewMode(.grid)
        #expect(m.handleKey(try T5.key(3, "F", [.command, .shift])))
        #expect(m.slideshow != nil)
        #expect(m.viewMode == .gallery)
        #expect(m.handleKey(try T5.key(49, " ")))
        #expect(m.slideshow?.userPaused == true)
        #expect(m.viewMode == .gallery)
        #expect(m.handleKey(try T5.key(3, "F", [.command, .shift])))
        #expect(m.slideshow == nil)
        let item = try #require(m.current)
        m.edit = EditSession(item: item, imageSize: PixelSize(width: 100, height: 80), turns: 0)
        #expect(!m.canToggleSlideshow)
        m.toggleSlideshow()
        #expect(m.slideshow == nil)
    }

    @Test("SL-28、SL-52：幻灯片里缩放、逐帧、⇧F 都没有反应")
    func zoomAndFrameKeysSwallowed() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        let before = m.zoomCommand
        m.zoom(.zoomIn)
        #expect(m.zoomCommand == before)
        for (code, chars, mods) in [(UInt16(6), "z", NSEvent.ModifierFlags()), (24, "=", .command), (27, "-", .command),
                                    (29, "0", .command), (25, "9", .command), (43, ",", []), (47, ".", [])] {
            #expect(m.handleKey(try T5.key(code, chars, mods)))
            #expect(m.zoomCommand == before)
        }
        #expect(m.slideshow != nil)
    }

    @Test("SL8：没勾循环放完最后一张退出并出提示条；勾了回第一张；只有一项时照样")
    func finishAndLoop() async throws {
        let (m, _) = try model(["aurora.jpg", "IMG_2034.jpg"])
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 3)
        #expect(m.currentIndex == 1)
        await waitTiming(m)
        advance(m, by: 3)
        #expect(m.slideshow == nil)
        #expect(m.currentIndex == 1)
        #expect(m.toast?.text == String(localized: "幻灯片放完了"))
        #expect(m.toast?.detail == String(localized: "共 \(2) 张"))
        // 勾了循环
        m.settings.slideshowLoop = true
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 3)
        #expect(m.currentIndex == 0)
        #expect(m.slideshow != nil)
        m.stopSlideshow()

        let (one, _) = try model(["aurora.jpg"])
        one.toggleSlideshow()
        await waitTiming(one)
        advance(one, by: 3)
        #expect(one.slideshow == nil)
        #expect(one.toast?.detail == String(localized: "共 \(1) 张"))
        one.settings.slideshowLoop = true
        one.toggleSlideshow()
        await waitTiming(one)
        advance(one, by: 3)
        #expect(one.slideshow != nil)
        #expect(one.slideshow?.phase == .timing)
        #expect(one.slideshow?.timer.deadline() == (one.slideshowRuntime.clock.manual ?? 0) + 3)
    }

    @Test("SL-100 至 SL-102：进行中不熄屏，暂停 5 分钟后放开，继续再开，退出放开")
    func sleepBlocker() async throws {
        let (m, blocker) = try model()
        m.toggleSlideshow()
        #expect(blocker.begins == 1 && blocker.active)
        m.toggleSlideshowPause()
        advance(m, by: 299)
        #expect(blocker.active)
        advance(m, by: 2)
        #expect(!blocker.active)
        m.toggleSlideshowPause()
        #expect(blocker.begins == 2 && blocker.active)
        m.stopSlideshow()
        #expect(!blocker.active)
    }

    @Test("SL10：G、E、打开别的文件夹、列表变空都自动退出，不出提示条")
    func autoStop() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        m.setViewMode(.grid)
        #expect(m.slideshow == nil)
        m.setViewMode(.gallery)
        m.toggleSlideshow()
        #expect(await T5.waitFor { m.displayed != nil && m.displayedItem == m.current })
        m.enterEdit()
        #expect(m.slideshow == nil)
        #expect(m.edit != nil)
        m.edit = nil
        m.toggleSlideshow()
        m.setRatingCriterion(.stars(5))
        #expect(m.items.isEmpty)
        #expect(m.slideshow == nil)
        m.setRatingCriterion(.any)
        m.toggleSlideshow()
        m.open(try MetaFixtures.copy(["aurora.jpg"]))
        #expect(m.slideshow == nil)
        #expect(m.toast?.text != String(localized: "幻灯片放完了"))
    }

    @Test("SL-44、SL-46：系统菜单、筛选面板开着停住，关掉后接着剩下的时间")
    func holds() async throws {
        let (m, _) = try model()
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 1)
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSMenu())
        #expect(m.slideshow?.holds.contains(.menu) == true)
        advance(m, by: 10)
        #expect(m.currentIndex == 0)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: NSMenu())
        advance(m, by: 1.9)
        #expect(m.currentIndex == 0)
        advance(m, by: 0.1)
        #expect(m.currentIndex == 1)
        await waitTiming(m)
        m.toggleFilterPanel()
        #expect(await T5.waitFor { m.slideshow?.isRunning == false })
        advance(m, by: 10)
        #expect(m.currentIndex == 1)
        m.closeFilterPanel()
        #expect(await T5.waitFor { m.slideshow?.isRunning == true })
        advance(m, by: 3)
        #expect(m.currentIndex == 2)
    }

    @Test("SL-74、SL-75：确认框开着时计时停住，要删的是弹框时那一张；取消后从头计时")
    func deleteWithConfirmTargetsShownItem() async throws {
        let (m, _) = try model()
        m.settings.confirmBeforeDelete = true
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 2)
        let shown = try #require(m.current)
        m.requestDelete()
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(await T5.waitFor { m.slideshow?.confirmPaused == true })
        advance(m, by: 30)
        #expect(m.current == shown)
        m.cancelDelete()
        #expect(await T5.waitFor { m.slideshow?.confirmPaused == false })
        advance(m, by: 2.9)
        #expect(m.current == shown)
        advance(m, by: 0.1)
        #expect(m.current != shown)
        // 确认删除：删的是弹框那一刻的那一张，接着放下一张
        await waitTiming(m)
        let target = try #require(m.current)
        m.requestDelete()
        #expect(await T5.waitFor { m.pendingDelete == target })
        advance(m, by: 30)
        m.confirmDelete()
        #expect(await T5.waitFor { !m.items.contains(target) })
        #expect(!FileManager.default.fileExists(atPath: target.url.path))
        #expect(m.slideshow != nil)
        await m.undoLast()
    }

    @Test("SL-77：幻灯片进行中 ⌘Z 撤销删除，放回来的按排序回到列表里，当前放的这一张不变、不重新计时；退出后撤销照 0.6 显示放回来的那张")
    func undoDeleteKeepsShowing() async throws {
        let (m, _) = try model()
        m.settings.confirmBeforeDelete = false
        m.select(1)
        let order = m.items.map(\.url)
        m.toggleSlideshow()
        await waitTiming(m)
        let doomed = try #require(m.current)
        m.requestDelete()
        #expect(await T5.waitFor { !m.items.contains(doomed) })
        await waitTiming(m)
        let showing = try #require(m.current)
        #expect(showing != doomed)
        advance(m, by: 1)
        await m.undoLast()
        #expect(await T5.waitFor { m.items.contains(doomed) })
        #expect(m.items.map(\.url) == order)   // 按排序回到原来的位置
        #expect(m.current == showing && m.slideshow?.showing == showing.url)
        // 不重新计时：这一张还剩 2 秒
        advance(m, by: 1.9)
        #expect(m.current == showing)
        advance(m, by: 0.1)
        #expect(m.current != showing)
        m.stopSlideshow()
        // 平时：撤销删除照 0.6 跳到放回来的那一张
        let again = try #require(m.current)
        m.requestDelete()
        #expect(await T5.waitFor { !m.items.contains(again) })
        await m.undoLast()
        #expect(await T5.waitFor { m.current == again })
    }

    @Test("SL-77：幻灯片进行中 ⌘Z 撤销之前的批量删除，当前放的这一张也不变")
    func undoBatchDeleteKeepsShowing() async throws {
        let (m, _) = try model()
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.gridClick(m.items[1].url, command: true, shift: false)
        m.gridClick(m.items[2].url, command: true, shift: false)
        m.gridClick(m.items[3].url, command: true, shift: false)
        let doomed = m.selectedItems
        #expect(doomed.count == 2)
        m.requestBatchDelete()
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        m.confirmBatchDelete()
        #expect(await T5.waitFor { m.items.count == photos.count - 2 && !m.batchRunning && m.batchReport == nil })
        m.setViewMode(.gallery)
        m.select(1)
        m.toggleSlideshow()
        await waitTiming(m)
        let showing = try #require(m.current)
        await m.undoLast()
        #expect(await T5.waitFor { m.items.count == photos.count })
        #expect(m.current == showing && m.slideshow?.showing == showing.url && !m.isGrid)
        m.stopSlideshow()
    }

    /// 写文件的测试放在 /tmp 下新建的文件夹里（SL-77 补的几条）
    private func tmpModel(_ names: [String]) throws -> (BrowserModel, URL) {
        let dir = URL(fileURLWithPath: "/tmp/yilan-sl77-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in names { try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(n), to: dir.appendingPathComponent(n)) }
        let m = try T5.model(dir)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        return (m, dir)
    }

    /// 当前这一张还剩 left 秒：推 left - 0.1 秒还在，再推 0.1 秒换走（不重新计时）
    private func expectRemaining(_ m: BrowserModel, _ showing: MediaItem, _ left: Double) {
        advance(m, by: left - 0.1)
        #expect(m.current?.url == showing.url)
        advance(m, by: 0.1)
        #expect(m.current?.url != showing.url)
    }

    @Test("SL-77：幻灯片进行中 ⌘Z 撤销评星，星级照常恢复，当前放的这一张不变、不重新计时；退出后照 0.6 切到那一张")
    func undoRatingKeepsShowing() async throws {
        let (m, dir) = try tmpModel(photos)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await T5.waitFor { m.ratingsLoaded })
        let rated = try #require(m.current)
        m.rateCurrent(4, fromKeyboard: true)
        #expect(await T5.waitFor { m.ratings[rated.url] == 4 })
        await m.flushRatingWrites()
        m.select(2)
        m.toggleSlideshow()
        await waitTiming(m)
        let showing = try #require(m.current)
        advance(m, by: 1)
        await m.undoLast()
        #expect(await T5.waitFor { (m.ratings[rated.url] ?? 0) == 0 })
        #expect(m.current == showing && m.slideshow?.showing == showing.url)
        expectRemaining(m, showing, 2)
        m.stopSlideshow()
        // 平时：撤销评星照 0.6 切到那一张
        m.select(0)
        m.rateCurrent(3, fromKeyboard: true)
        await m.flushRatingWrites()
        m.select(2)
        await m.undoLast()
        #expect(m.current?.url == rated.url)
    }

    @Test("SL-77：幻灯片进行中 ⌘Z 撤销移动到文件夹，移回来的按排序回到列表里，当前放的这一张不变、不重新计时；退出后照 0.6 显示移回来的")
    func undoMoveKeepsShowing() async throws {
        let (m, dir) = try tmpModel(photos)
        let dest = URL(fileURLWithPath: "/tmp/yilan-sl77-dest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        let order = m.items.map(\.url)
        let moved = m.items[0]
        await m.performTransfer(.move, [moved], to: dest)
        #expect(await T5.waitFor { !m.items.contains { $0.url == moved.url } })
        m.select(2)
        // 移动做完的收尾（提示条、批量状态）都结束了才能开始幻灯片
        #expect(await T5.waitFor { m.canToggleSlideshow })
        m.toggleSlideshow()
        try #require(m.slideshow != nil, "batchRunning=\(m.batchRunning) modal=\(m.batchModalOpen) trashBusy=\(m.trashBusy)")
        await waitTiming(m)
        let showing = try #require(m.current)
        advance(m, by: 1)
        await m.undoLast()
        #expect(await T5.waitFor { m.items.contains { $0.url == moved.url } })
        #expect(m.items.map(\.url) == order)
        #expect(m.current == showing && m.slideshow?.showing == showing.url)
        expectRemaining(m, showing, 2)
        m.stopSlideshow()
        // 平时：照 0.6 显示移回来的那一张
        await m.performTransfer(.move, [try #require(m.items.first { $0.url == moved.url })], to: dest)
        #expect(await T5.waitFor { !m.items.contains { $0.url == moved.url } })
        await m.undoLast()
        #expect(await T5.waitFor { m.current?.url == moved.url })
    }

    @Test("SL-123：上一张显示着出错卡片，换到能打开的一张后马上开始幻灯片：这一张不算出错，不会 1 秒就跳过")
    func staleFailureDoesNotSkipFirst() async throws {
        // 坏文件：解不出来，大图显示出错卡片
        let dir = try MetaFixtures.copy(photos)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not an image".utf8).write(to: dir.appendingPathComponent("broken.jpg"))
        let m = try T5.model(dir)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.select(try index(m, "broken.jpg"))
        #expect(await T5.waitFor { m.failure != nil })
        // select 之后同步开始：这时 failure 还是坏文件的（新一轮加载在异步任务里才清掉）
        let good = try index(m, "IMG_2052.jpg")
        m.select(good)
        m.toggleSlideshow()
        #expect(m.slideshow != nil && m.slideshow?.phase != .failed)
        #expect(await waitTiming(m))
        #expect(m.slideshow?.phase == .timing)
        advance(m, by: 1)
        #expect(m.current?.name == "IMG_2052.jpg")
        m.stopSlideshow()
    }

    @Test("SL-77：幻灯片进行中 ⌘Z 撤销打标签，标签照常撤回，当前放的这一张不变")
    func undoTagsKeepsShowing() async throws {
        let (m, dir) = try tmpModel(photos)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await T5.waitFor { m.tagsLoaded })
        let tagged = try #require(m.current)
        m.toggleTag(.color(.red), source: .menu)
        #expect(await T5.waitFor { !m.tagWriteBusy && FinderTags.read(tagged.url)?.map(\.color) == [.red] })
        m.select(2)
        m.toggleSlideshow()
        await waitTiming(m)
        let showing = try #require(m.current)
        advance(m, by: 1)
        await m.undoLast()
        #expect(await T5.waitFor { !m.tagWriteBusy })
        #expect(FinderTags.attribute(tagged.url) == nil)
        #expect(m.current == showing && m.slideshow?.showing == showing.url)
        expectRemaining(m, showing, 2)
        m.stopSlideshow()
    }

    @Test("SL-77：幻灯片中先「只删除 JPEG」（当前换成 RAW）再 ⌘Z，一对重新合上、当前换回 JPEG 那一项：算同一项，不重新计时；随机顺序时第几张也不变",
          arguments: [false, true])
    func undoTrashOnlyJPEGSameItem(_ shuffle: Bool) async throws {
        let dir = try pairTmpFolder("sl77-pair", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, from) in [("A.JPG", "aurora.jpg"), ("A.ARW", "aurora.jpg"), ("B.jpg", "IMG_2034.jpg")] {
            try FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(from), to: dir.appendingPathComponent(name))
        }
        let settings = pairSettings()
        settings.confirmBeforeDelete = false
        settings.slideshowShuffle = shuffle
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings)
        m.slideshowRuntime.random = SlideshowRandom(seed: 42)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
        m.toggleSlideshow()
        await waitTiming(m)
        m.trashOnly(.shownImage)
        #expect(await T5.waitFor { m.current?.name == "A.ARW" && !m.trashBusy })
        await waitTiming(m)
        let phase = m.slideshow?.phase
        advance(m, by: 0.5)
        let deadline = m.slideshow?.timer.deadline()
        await m.undoLast()
        #expect(await T5.waitFor { m.current?.name == "A.JPG" })
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
        #expect(m.slideshow?.showing == m.current?.url)
        try await Task.sleep(for: .milliseconds(300))   // JPEG 的画面出来了也不重新计时
        #expect(m.slideshow?.phase == phase)
        #expect(m.slideshow?.timer.deadline() == deadline)
        #expect(m.slideshowPosition == 1)
        if shuffle { #expect(m.slideshow?.deck?.current == m.current?.url && m.slideshow?.deck?.upcoming?.lastPathComponent == "B.jpg") }
    }

    @Test("幻灯片中「只删除 JPEG」，当前换成留下的 RAW：算同一项，只更新正在放的地址、不重新计时；随机顺序时位置和第几张不变",
          arguments: [false, true])
    func trashOnlyJPEGSameItem(_ shuffle: Bool) async throws {
        let dir = try pairTmpFolder("sl-trashonly", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, from) in [("A.JPG", "aurora.jpg"), ("A.ARW", "aurora.jpg"), ("B.jpg", "IMG_2034.jpg")] {
            try FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(from), to: dir.appendingPathComponent(name))
        }
        let settings = pairSettings()
        settings.confirmBeforeDelete = false
        settings.slideshowShuffle = shuffle
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings)
        m.slideshowRuntime.random = SlideshowRandom(seed: 42)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 0.5)
        let phase = m.slideshow?.phase
        let deadline = m.slideshow?.timer.deadline()
        let upcoming = m.slideshow?.deck?.upcoming
        m.trashOnly(.shownImage)
        #expect(await T5.waitFor { m.current?.name == "A.ARW" && !m.trashBusy })
        #expect(m.items.map(\.name) == ["A.ARW", "B.jpg"])
        #expect(m.slideshow?.showing == m.current?.url)
        try await Task.sleep(for: .milliseconds(300))   // RAW 的画面出来了也不重新计时
        #expect(m.slideshow?.phase == phase)
        #expect(m.slideshow?.timer.deadline() == deadline)
        #expect(m.slideshowPosition == 1)
        if shuffle { #expect(m.slideshow?.deck?.current == m.current?.url && m.slideshow?.deck?.upcoming == upcoming) }
    }

    @Test("SL-123：出错卡片停 1 秒跳过")
    func failureSkips() async throws {
        let (m, _) = try model(["broken.jpg", "aurora.jpg"])
        m.select(try index(m, "broken.jpg"))
        m.toggleSlideshow()
        #expect(await T5.waitFor { m.slideshow?.phase == .failed })
        let broken = m.currentIndex
        advance(m, by: 0.9)
        #expect(m.currentIndex == broken)
        advance(m, by: 0.1)
        #expect(m.currentIndex != broken || m.slideshow == nil)
    }
}
