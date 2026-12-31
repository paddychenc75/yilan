import AVFoundation
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// 幻灯片控制条（v0.7 B10；SL-84 至 SL-97、SL-130、TW-25；技术方案第三部分 3.4.5、3.4.9）

@Suite("幻灯片控制条：样子、间隔菜单、显隐、淡入淡出、滚轮")
@MainActor
struct SlideshowBarTests {
    private actor DelayedAudio: PresentationAudio.Output {
        private(set) var received: [PresentationAudio.Command] = []
        private var started: CheckedContinuation<Void, Never>?
        private var pending: CheckedContinuation<Bool, Never>?

        func apply(_ command: PresentationAudio.Command) async -> Bool {
            received.append(command)
            guard received.count == 1 else { return true }
            return await withCheckedContinuation { completion in
                pending = completion
                started?.resume()
                started = nil
            }
        }

        func waitForStart() async {
            if pending == nil { await withCheckedContinuation { started = $0 } }
        }

        func fail() {
            pending?.resume(returning: false)
            pending = nil
        }
    }

    @Test("配声设备启动未返回时可切到视频、退出再放映，过期的播放与错误不会迟到")
    func audioSuperseded() async {
        let output = DelayedAudio(), audio = PresentationAudio(output: output)
        var failures = 0
        let first = PresentationAudio.Command.play(.camera, volume: 1, image: nil)
        let last = PresentationAudio.Command.play(.hall, volume: 0.6, image: nil)
        audio.send(first) { failures += 1 }
        await output.waitForStart()
        audio.pause()
        audio.send(.play(.paper, volume: 1, image: nil))
        audio.stop()
        let end = audio.send(last) { failures += 1 }
        await output.fail()
        await end.value
        #expect(await output.received == [first, .pause, .stop, last])
        #expect(failures == 0)
    }

    @Test("只有仍在请求中的配声启动失败才提示一次")
    func audioFailure() async {
        let output = DelayedAudio(), audio = PresentationAudio(output: output)
        var failures = 0
        let task = audio.send(.play(.single, volume: 1, image: nil)) { failures += 1 }
        await output.waitForStart()
        await output.fail()
        await task.value
        #expect(failures == 1)
    }

    @Test("配声和普通菜单按整行限高，只有超出行数才滚动")
    func menuViewport() {
        func rows(_ count: Int, detail: Bool) -> [YilanOption] { (0..<count).map { YilanOption(title: "\($0)", detail: detail ? "说明" : nil) } }
        #expect(YilanOptionLayout.scrolling([]) == 0)
        #expect(YilanOptionLayout.scrolling(rows(1, detail: true)) == 48)
        #expect(YilanOptionLayout.scrolling(rows(1 + PresentationScore.allCases.count, detail: true)) == 298)
        #expect(YilanOptionLayout.scrolling(rows(7, detail: true)) == 298)
        #expect(YilanOptionLayout.scrolling(rows(3, detail: false)) == 106)
        #expect(YilanOptionLayout.scrolling(rows(8, detail: false)) == 286)
        #expect(YilanOptionLayout.scrolling(rows(9, detail: false)) == 286)
    }

    private func bar(isVideo: Bool, total: Int = 40, interval: Int = 3, shuffle: Bool = false) -> SlideshowBar {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        return SlideshowBar(video: video, isVideo: isVideo, paused: false, position: 12, total: total, interval: interval, loop: false,
                            shuffle: shuffle)
    }

    /// 控制条的理想宽（视频的进度条按 190 算）
    private func width(_ view: some View) -> CGFloat {
        NSHostingView(rootView: view).fittingSize.width
    }

    @Test("VA6 文字动作和菜单共用图标槽，狭窄视频优先保留进度与播放顺序")
    func playbackSizing() {
        for name in ["film", "square.and.arrow.up", "waveform", "list.number", "timer", "chevron.right", "speaker.wave.2.fill"] {
            let fitted = NSHostingView(rootView: PlaybackSymbol(name: name)).fittingSize
            #expect(fitted == CGSize(width: 16, height: 16))
        }
        #expect(YilanMetrics.playbackHeight == 36)
        var photo = bar(isVideo: false)
        var video = bar(isVideo: true)
        photo.availableWidth = 1056
        video.availableWidth = 1056
        #expect(photo.showActionTitles && !video.showActionTitles)
        video.availableWidth = 1152
        #expect(video.showActionTitles)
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

    @Test("VA8-04 选项内容超高时限制可见区，能放下时按内容高度显示")
    func optionHeight() {
        #expect(SlideshowOptionsView.panelHeight(content: 438, window: 440) == 360)
        #expect(SlideshowOptionsView.panelHeight(content: 438, window: 800) == 438)
        #expect(SlideshowOptionsView.panelHeight(content: 235, window: 440) == 235)
    }

    @Test("VA6-18 普通网格没有焦点时退出放映和按 G 均还原滚动位置")
    func restoreGridAnchor() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        let url = try #require(m.items.last?.url)
        for backWithG in [false, true] {
            m.setViewMode(.grid, remember: false)
            m.endPicking()
            m.grid = .empty
            m.gridReturnAnchor = nil
            m.startPresentation()
            try #require(m.slideshow != nil)
            // 无窗口的模型测试从可见格快照开始，验证两条退出路径都会交还给网格。
            m.slideshowRuntime.origin = PresentationOrigin(grid: .empty, gridAnchor: (url, 520, 460),
                                                          picking: false, preview: nil, effect: .plain,
                                                          pausedVideo: nil, time: 0, fill: false)
            if backWithG { m.setViewMode(.grid) } else { m.stopSlideshow() }
            #expect(m.isGrid && !m.isPicking)
            let anchor = try #require(m.gridReturnAnchor)
            #expect(anchor.url == url && anchor.minY == 520 && anchor.scrollY == 460)
        }
    }

    @Test("画板 43、46：放映条高 51，窄窗保留顺序与秒数，混合放映视频仍能拖进度")
    func presentationBarLayout() throws {
        let model = try model(["aurora.jpg", "IMG_2034.jpg"])
        model.choosePresentationOrder(.repeatRandom)
        model.setSlideshowInterval(10)
        model.viewingEffect = .camera
        model.presentationOptions.score = .paper
        let wide = SlideshowBar.Arrangement(width: 1048, video: false)
        #expect(!wide.compactScore && !wide.compactEffect && !wide.compactOrder)
        let narrow = SlideshowBar.Arrangement(width: 608, video: false)
        #expect(narrow.compactScore && narrow.compactEffect && !narrow.compactOrder)
        let video = SlideshowBar.Arrangement(width: 608, video: true)
        #expect(video.compactOrder && video.trackWidth >= SlideshowBar.minTrackWidth)
        #expect(video.trackInset == 10 && video.trackWidth + 2 * video.trackInset == 100)
        for isVideo in [false, true] {
            let bar = SlideshowBar(video: model.video, isVideo: isVideo, paused: true, position: 156, total: 240,
                                   interval: 10, loop: true, shuffle: true, model: model, availableWidth: 608)
            let size = NSHostingView(rootView: bar).fittingSize
            #expect(size.height == 51)
            #expect(size.width <= 600)
        }
    }

    @Test("VA5：宽窄网格的选择和取消保持同宽，玻璃均为 36 点高")
    func selectionButtonSize() {
        for width: CGFloat in [640, 1280] {
            let plan = ViewingToolbarLayout(width: width, inset: 0, grid: true, media: true,
                                            clear: false, name: 68, labels: .localized)
            for selecting in [false, true] {
                let button = RootView.selectionButton(selecting: selecting, width: plan.selectionWidth, enabled: true) {}
                let size = NSHostingView(rootView: button).fittingSize
                #expect(size == CGSize(width: plan.selectionWidth, height: 36))
                let tools = HStack(spacing: plan.gap) {
                    Color.clear.frame(width: 80, height: 36).modifier(ViewingGlass())
                    button
                }
                .toolbarGlassContainer()
                .environment(\.viewerReduceMotion, selecting)
                let group = NSHostingView(rootView: tools).fittingSize
                #expect(group == CGSize(width: 80 + plan.gap + plan.selectionWidth, height: 36))
            }
        }
    }

    /// 用布局读出内容实际收到的交互模式，不依赖本机是否打开了辅助功能。
    private struct GlassFeedbackProbe: View {
        @Environment(\.usesInteractiveGlass) private var interactive
        var body: some View { Color.clear.frame(width: interactive ? 40 : 32, height: 32) }
    }

    @Test("VA5、VA8：组合按钮、禁用、减弱动态和实色模式都保留单项平面反馈")
    func glassFeedback() {
        let probe = GlassFeedbackProbe()
        #expect(width(probe.modifier(ViewingGlass())) == 32)
        let button = probe.modifier(ViewingGlass()).environment(\.usesInteractiveGlass, true)
        #expect(width(button.disabled(true)) == 32)
        #expect(width(button.environment(\.viewerReduceMotion, true)) == 32)
        #expect(width(probe.systemGlass(Capsule(), interactive: true, enabled: false)) == 32)
        let regular = width(probe.regularGlass(Capsule(), interactive: true))
        if #available(macOS 26.0, *) {
            #expect(regular == 40)
        } else {
            #expect(regular == 32)
        }
    }

    @Test("VA5-58：同一张退出再开播，旧菜单不能改新一轮顺序或提前解冻")
    func menuAcrossPresentations() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        m.choosePresentationOrder(.sequential)
        m.startPresentation()
        try #require(m.slideshow != nil)
        let oldMenu = PresentationMenu()
        oldMenu.toggle(.order, model: m)
        let old = try #require(oldMenu.current)
        m.stopSlideshow()
        #expect(!m.floatingBarHolds.contains(.menu))

        m.startPresentation()
        let nextMenu = PresentationMenu()
        nextMenu.toggle(.order, model: m)
        let fresh = try #require(nextMenu.current)
        try #require(fresh.playing && fresh.source == old.source && fresh.folder == old.folder)
        let accepted = oldMenu.dismiss(old, model: m) { m.choosePresentationOrder(.random) }
        #expect(!accepted && m.presentationOrder == .sequential)
        #expect(m.slideshow?.holds.contains(.intervalMenu) == true && m.floatingBarHolds.contains(.menu))
        nextMenu.dismiss(fresh, model: m) { m.choosePresentationOrder(.repeatAll) }
        #expect(m.presentationOrder == .repeatAll)
        #expect(m.slideshow?.holds.contains(.intervalMenu) == false && !m.floatingBarHolds.contains(.menu))

        // 同一个控制条实例跨过结束和重新开播，第一次点同一按钮仍应展开。
        nextMenu.toggle(.interval, model: m)
        let previous = try #require(nextMenu.current)
        m.stopSlideshow()
        m.startPresentation()
        nextMenu.toggle(.interval, model: m)
        let reopened = try #require(nextMenu.current)
        #expect(reopened.id != previous.id && reopened.kind == .interval)
        #expect(m.slideshow?.holds.contains(.intervalMenu) == true && m.floatingBarHolds.contains(.menu))
        nextMenu.dismiss(reopened, model: m)
    }

    @Test("VA5-54～58：菜单切换只保留当前入口，过期回调不提交、不解冻计时，重复确认只生效一次")
    func exclusiveMenus() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        let menu = PresentationMenu()
        var commits = 0
        menu.toggle(.score, model: m)
        let draft = try #require(menu.current)
        #expect(!m.floatingBarHolds.contains(.menu))
        m.select(1)
        let stale = menu.dismiss(draft, model: m) { commits += 1 }
        #expect(!stale && commits == 0)
        m.select(0)
        m.startPresentation()
        try #require(m.slideshow != nil)
        menu.toggle(.order, model: m)
        let old = try #require(menu.current)
        menu.toggle(.interval, model: m)
        let latest = try #require(menu.current)
        #expect(latest.kind == .interval)
        menu.dismiss(old, model: m) { commits += 1 }
        #expect(menu.current == latest && commits == 0)
        #expect(m.slideshow?.holds.contains(.intervalMenu) == true)
        #expect(m.floatingBarHolds.contains(.menu))
        for _ in 0..<2 { menu.dismiss(latest, model: m) { commits += 1 } }
        #expect(commits == 1 && menu.current == nil)
        #expect(m.slideshow?.holds.contains(.intervalMenu) == false)
        #expect(!m.floatingBarHolds.contains(.menu))
        menu.toggle(.effect, model: m)
        menu.toggle(.effect, model: m)
        #expect(menu.current == nil && !m.floatingBarHolds.contains(.menu))
    }

    @Test("VA5-56：指针移出恢复键盘落点，迟到的离开事件不清掉新行，上下停在边界")
    func menuCursor() {
        var cursor = YilanOptionCursor()
        #expect(cursor.highlighted(selection: 2) == 2)
        cursor.move(to: -1, count: 4)
        #expect(cursor.keyboard == 0)
        cursor.hover(1, inside: true)
        cursor.hover(3, inside: true)
        cursor.hover(1, inside: false)
        #expect(cursor.highlighted(selection: 2) == 3 && cursor.keyboard == 0)
        cursor.hover(3, inside: false)
        #expect(cursor.highlighted(selection: 2) == 0)
        cursor.hover(1, inside: true)
        cursor.move(to: 4, count: 4)
        #expect(cursor.pointer == nil && cursor.keyboard == 3)
    }

    @Test("试听时重选同一行或只换特效，手选配声不中断，试听结束只恢复一次视频")
    func unchangedScoreKeepsAudition() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        let options = m.presentationOptions
        var resumes = 0
        options.effect = .plain
        options.score = .paper
        options.auditioning = true
        options.resumeVideo = { resumes += 1 }
        let effect = PresentationChoice(model: m, kind: .effect)
        let index = try #require(ViewingEffect.menuOrder.firstIndex(of: .camera))
        effect.apply(index)
        effect.apply(index)
        let score = PresentationChoice(model: m, kind: .score)
        score.apply(1 + (try #require(PresentationScore.allCases.firstIndex(of: .paper))))
        #expect(options.effect == .camera && options.score == .paper)
        #expect(options.auditioning && resumes == 0 && options.auditionTask == nil)
        options.endAudition()
        options.endAudition()
        #expect(resumes == 1)
    }

    @Test("VA6-28～30：放映菜单在启动前写入草稿，途中切换效果和配声不改变当前项，退出还原")
    func presentationChoiceActions() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        m.viewingEffect = .plain
        let effect = PresentationChoice(model: m, kind: .effect)
        effect.apply(try #require(ViewingEffect.menuOrder.firstIndex(of: .hall)))
        #expect(m.viewingEffect == .plain && m.presentationOptions.effect == .hall)
        m.startPresentation()
        try #require(m.slideshow != nil)
        let current = m.current
        let muted = m.video.isMuted
        #expect(m.viewingEffect == .hall && m.presentationScore == .hall)
        PresentationChoice(model: m, kind: .order).apply(PresentationOrder.repeatAll.rawValue)
        PresentationChoice(model: m, kind: .interval).apply(try #require(SlideshowSession.intervals.firstIndex(of: 10)))
        let score = PresentationChoice(model: m, kind: .score)
        score.apply(1 + (try #require(PresentationScore.allCases.firstIndex(of: .paper))))
        effect.apply(try #require(ViewingEffect.menuOrder.firstIndex(of: .camera)))
        #expect(m.viewingEffect == .camera && m.presentationScore == .paper)
        #expect(m.current == current && m.video.isMuted == muted)
        #expect(m.presentationOrder == .repeatAll && m.settings.slideshowInterval == 10)
        score.apply(0)
        #expect(m.presentationScore == .camera)
        m.stopSlideshow()
        #expect(m.viewingEffect == .plain)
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

    @Test("1077：放映底片不改变进度条位置，滚轮和右键只命中实际显示区域")
    func presentationStripGeometry() {
        for mode: StageMode in [.fill, .fullScreen] {
            for width: CGFloat in [640, 1280] {
                let size = CGSize(width: width, height: 440)
                let layout = StageLayout(size: size, mode: mode, panelOpen: true, slideshowCount: 2)
                let rail = layout.presentationStrip
                #expect(rail.width == CGFloat(2 * 67 + 7 + 22))
                #expect(rail.minY == 440 - 146 && rail.maxY == 440 - 79)
                #expect(rail.midX == width / 2)
                let long = StageLayout(size: size, mode: mode, panelOpen: true, slideshowCount: 600)
                #expect(long.presentationStrip.width == width - 32)
                #expect(layout.bottomChromeTop(isVideo: true, stripShown: true, barBottom: 16) == 146)
                func target(_ x: CGFloat, _ bottom: CGFloat, open: Bool, video: Bool = true) -> WheelTarget {
                    StageZones.wheelTarget(x: x, yFromTop: size.height - bottom, layout: layout, dockShown: false,
                                           stripVisible: open, barShown: video, barWidth: 500)
                }
                for open in [false, true] {
                    #expect(target(rail.midX, 35, open: open) == .floatingBar)
                    #expect(target(width / 2 + 249, 35, open: open) == .floatingBar)
                    #expect(target(width / 2 - 251, 35, open: open) == .stage)
                    #expect(target(rail.midX, 35, open: open, video: false) == .stage)
                    #expect(target(rail.midX, 73, open: open) == .stage)
                    #expect(target(rail.midX, 100, open: open) == (open ? .strip : .stage))
                    #expect(target(rail.minX - 1, 100, open: open) == .stage)
                    #expect(target(rail.midX, 166, open: open) == .stage)
                    #expect(StageZones.isStage(x: rail.midX, yFromTop: rail.midY, size: size, mode: mode,
                                               stripShown: open, topShown: false, infoVisible: true, slideshowCount: 2) == !open)
                }
            }
        }
    }

    @Test("1077：纯视频可换特效，迟到的照片间隔、配声菜单操作不能写回")
    func videoPresentationChoices() throws {
        let m = try model(["river.mp4"])
        defer { m.stopSlideshow(); m.video.stop() }
        m.startPresentation()
        try #require(m.slideshow?.hasPhotos == false)
        let original = m.current
        let interval = m.settings.slideshowInterval
        m.presentationOptions.score = nil
        for effect in ViewingEffect.menuOrder {
            let index = try #require(ViewingEffect.menuOrder.firstIndex(of: effect))
            PresentationChoice(model: m, kind: .effect).apply(index)
            #expect(m.viewingEffect == effect && m.current == original)
        }
        PresentationChoice(model: m, kind: .interval).apply(interval == 2 ? 1 : 0)
        PresentationChoice(model: m, kind: .score).apply(1)
        #expect(m.settings.slideshowInterval == interval && m.presentationOptions.score == nil)
        #expect(m.movieScope.source.isEmpty)
    }

    @Test("1077：底片跟随本轮顺序，展开后切换照片和视频不会暂停放映或移动控制条")
    func presentationStripNavigation() throws {
        let m = try model(["aurora.jpg", "river.mp4"])
        defer { m.stopSlideshow(); m.video.stop() }
        m.toggleSlideshow()
        try #require(m.slideshow != nil)
        m.effectiveStripVisible = true
        let strip = m.visibleStripItems
        #expect(strip.count == 2)
        m.next()
        #expect(m.current?.name == "river.mp4")
        #expect(m.effectiveStripVisible && m.wheelBarShown)
        #expect(m.slideshow?.looksPaused == false)
        m.previous()
        #expect(m.current?.name == "aurora.jpg")
        #expect(m.effectiveStripVisible && !m.wheelBarShown)
        #expect(m.visibleStripItems == strip)
    }

    @Test("TW-25：轮到视频时整条幻灯片控制条（按它自己的宽）都算控制条；轮到照片时算画面")
    func wheelGeometry() {
        let size = CGSize(width: 1200, height: 800)
        let layout = StageLayout(size: size, mode: .fill, panelOpen: false, slideshowCount: 2)
        func target(_ x: CGFloat, barShown: Bool, width: CGFloat?) -> WheelTarget {
            StageZones.wheelTarget(x: x, yFromTop: size.height - 30, layout: layout, dockShown: false,
                                   stripVisible: true, barShown: barShown, barWidth: width)
        }
        // 幻灯片控制条宽 620：两端的退出、上一张都算
        #expect(target(600 + 305, barShown: true, width: 620) == .floatingBar)
        #expect(target(600 - 305, barShown: true, width: 620) == .floatingBar)
        // 超出它自己的宽（但在视频控制条的宽以内）算画面
        #expect(target(600 + 315, barShown: true, width: 620) == .stage)
        // 未回报宽度时不借用普通视频条的命中范围。
        #expect(target(600, barShown: true, width: nil) == .stage)
        let ordinary = StageLayout(size: size, mode: .fill, panelOpen: false)
        #expect(StageZones.wheelTarget(x: 600 + 315, yFromTop: size.height - 30, layout: ordinary,
                                       dockShown: false, stripVisible: true, barShown: true) == .floatingBar)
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

extension SlideshowBarTests {
    @Test("VA6-03、VA6-04：预告和放映共用起点，先取范围再排除视频")
    func presentationScope() throws {
        var source = (0..<12).map {
            MediaItem(url: URL(fileURLWithPath: "/tmp/\($0).jpg"), format: .standard,
                      fileSize: 1, modificationDate: .distantPast)
        }
        let clip = MediaItem(url: URL(fileURLWithPath: "/tmp/clip.mp4"), format: .video,
                             fileSize: 1, modificationDate: .distantPast)
        source.append(clip)
        let mixed = PresentationPlan(source: source, selection: nil, start: source[5].url, photosOnly: false)
        #expect(mixed.list.count == 8)
        #expect(mixed.previews.first == source[5])
        #expect(mixed.previews.last == clip)
        #expect(mixed.duration(interval: 3, videoDurations: [:]) == nil)
        #expect(mixed.duration(interval: 3, videoDurations: [clip.url: 10]) == 31)
        let photos = PresentationPlan(source: source, selection: nil, start: source[5].url, photosOnly: true)
        #expect(photos.list == Array(source[5..<12]))
        #expect(photos.duration(interval: 3, videoDurations: [:]) == 21)
        let aroundClip = [source[0], clip, source[1]]
        let afterClip = PresentationPlan(source: aroundClip, selection: nil, start: clip.url, photosOnly: true)
        #expect(afterClip.list == [source[1]])
        #expect(afterClip.duration(interval: 3, videoDurations: [:]) == 3)
        let around = PresentationPlan(source: aroundClip, selection: nil, start: clip.url, photosOnly: true, wraps: true)
        #expect(around.list == [source[1], source[0]])
        let tail = PresentationPlan(source: source, selection: nil, start: clip.url, photosOnly: true)
        #expect(tail.list.isEmpty)
        let picked = PresentationPlan(source: source,
                                      selection: [clip.url, source[7].url, URL(fileURLWithPath: "/tmp/folder")],
                                      start: nil, photosOnly: false)
        #expect(picked.list == [source[7], clip])
        #expect(picked.skipped == 1)
        let loop = PresentationPlan(source: source, selection: nil, start: source[5].url, photosOnly: false, wraps: true)
        #expect(loop.list.count == source.count)
        #expect(loop.list.first == source[5])
        #expect(loop.list.last == source[4])
        #expect(Set(loop.list) == Set(source))
        let failed = PresentationPlan(source: source, selection: [clip.url], start: nil, photosOnly: false,
                                      unavailable: clip.url)
        #expect(failed.list.isEmpty && failed.skipped == 1)
    }

    @Test("VA6-19、VX4-06：暂停视频临览进入只放照片，退出恢复原暂停时间、倍速、勾选")
    func restorePausedPreview() async throws {
        let m = try model(["aurora.jpg", "river.mp4", "harbor_night.png"])
        defer { m.stopSlideshow(); m.video.stop() }
        let video = try #require(m.items.first { $0.kind == .video })
        let urls = Set(m.itemURLs)
        m.setViewMode(.grid)
        m.pickingMode = true
        m.grid = GridSelectionState(selection: urls, focus: video.url)
        m.openFromGrid(video.url)
        try #require(await T5.waitFor { m.video.isReady })
        m.video.pause()
        m.video.seek(to: 0.25, precise: true)
        m.video.setSpeed(1.5)
        m.video.setMuted(true)
        m.startPresentation(photosOnly: true)
        try #require(m.slideshow != nil)
        #expect(m.slideshowTotal == 2)
        #expect(m.current?.kind == .image)
        m.next()
        #expect(m.current?.kind == .image)
        m.stopSlideshow()
        #expect(m.current == video)
        #expect(!m.video.isPlaying)
        #expect(m.video.currentTime == 0.25)
        #expect(m.video.effectiveSpeed == 1.5)
        #expect(m.video.isMuted)
        m.setViewMode(.grid)
        #expect(m.grid.selection == urls)
    }

    @Test("VA6-02、VA6-07、VA6-18：网格只放指定范围，菜单、快捷键、暂停跳首尾和退出保留勾选")
    func playPicked() throws {
        let m = try model(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        m.setViewMode(.grid)
        m.pickingMode = true
        m.grid = .empty
        #expect(!m.canStartPresentation)
        #expect(!m.isShortcutEnabled(.slideshow))
        #expect(!m.slideshowMenuItem().enabled)
        let urls = m.items.map(\.url)
        let saved = GridSelectionState(selection: [urls[0], urls[2]], focus: urls[2])
        m.grid = saved
        #expect(m.canStartPresentation)
        #expect(m.isShortcutEnabled(.slideshow))
        #expect(m.slideshowMenuItem().enabled)
        m.perform(.toggleSlideshow)
        try #require(m.slideshow != nil)
        #expect(m.slideshowTotal == 2)
        #expect(m.current?.url == urls[0])
        m.setSlideshowPaused(true)
        m.next()
        #expect(m.current?.url == urls[2])
        #expect(m.slideshowPosition == 2)
        for order in PresentationOrder.allCases {
            let current = m.current
            m.choosePresentationOrder(order)
            #expect(m.presentationOrder == order)
            #expect(m.current == current)
        }
        m.jumpInPresentation(toLast: true)
        #expect(m.slideshowPosition == 2)
        m.jumpInPresentation(toLast: false)
        #expect(m.slideshowPosition == 1)
        #expect(m.slideshow?.looksPaused == true)
        m.stopSlideshow()
        #expect(m.isGrid)
        #expect(m.isPicking)
        #expect(m.grid.selection == saved.selection)
        #expect(m.grid.focus == saved.focus)
    }

    @Test("MO3-01、VA2-06 连按十次右键后主图、序号、三张散页、底片和氛围一致，倒退不会重播旧结果")
    func rapidPrintNavigation() async throws {
        let folder = try MetaFixtures.copy([])
        defer { try? FileManager.default.removeItem(at: folder) }
        for i in 0..<12 {
            let name = i.isMultiple(of: 2) ? "aurora.jpg" : "IMG_2034.jpg"
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(name),
                to: folder.appendingPathComponent(String(format: "%02d.jpg", i)))
        }
        let m = try T5.model(folder)
        m.setViewMode(.gallery)
        m.viewingEffect = .paper
        m.select(0)
        let files = m.items
        try #require(files.count == 12)
        try #require(await T5.waitFor { m.effectImage != nil && m.displayed != nil })
        for i in 1...10 {
            let nextID = try #require(m.effectPrints.first { $0.side == 1 }?.id)
            let front = m.current
            #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right)))
            #expect(m.effectPrints.first { $0.side == 0 }?.id == nextID)
            #expect(m.effectPrints.first { $0.side == -1 }?.item == front)
            #expect(m.current == files[i])
        }
        try #require(await T5.waitFor {
            m.displayedItem == files[10] && m.displayed != nil && m.ambientItemURL == files[10].url
        })
        #expect(m.effectImage === m.displayed?.image)
        #expect(m.slideshowPosition == 11)
        #expect(m.visibleStripItems[10] == m.current)
        #expect(m.effectPrints.map(\.item) == Array(files[9...11]))
        try await Task.sleep(for: .milliseconds(510))
        #expect(m.ambientItemURL == files[10].url && m.ambient != nil)
        // 前面用例的临时目录也排入了延迟清理。清理期间已经开始的请求可以拿到图，
        // 但按约定不能写回共享缓存。等本目录这一轮清理结束，再预热并立即按键。
        await m.memoryTrimTask?.value
        let store = ThumbnailStore.large
        let target = files[9]
        let preview = try #require(await store.thumbnail(for: target)?.image)
        try #require(store.cached(target)?.image === preview)
        let leftID = try #require(m.effectPrints.first { $0.side == -1 }?.id)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.left)))
        #expect(m.effectImage === preview)
        #expect(m.effectPrints.first { $0.side == 0 }?.id == leftID)
        #expect(m.effectPrints.first { $0.side == 1 }?.item == files[10])
        try #require(await T5.waitFor {
            m.displayedItem == files[9] && m.displayed != nil && m.ambientItemURL == files[9].url
        })
        #expect(m.effectImage === m.displayed?.image)
    }

    @Test("VA2-06 两张照片循环时左右相纸分别命中，身份不重叠")
    func twoPrintLoop() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder)
        m.setViewMode(.gallery)
        m.settings.wrapAround = true
        for step in [1, 1, -1, -1] {
            let slots = m.effectPrints
            #expect(Set(slots.map(\.id)).count == 3)
            let hit = try #require(slots.first { $0.side == step }?.item)
            if step > 0 { m.next() } else { m.previous() }
            #expect(m.current == hit)
            #expect(m.effectPrints.first { $0.side == 0 }?.item == hit)
        }
    }

    @Test("VA6-07：从中间启动循环，侧片、底片和进度用同一顺序，切随机和跳片仍一致")
    func presentationStripOrder() throws {
        let m = try model(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        m.setViewMode(.gallery)
        let files = m.items
        m.select(1)
        m.choosePresentationOrder(.repeatAll)
        m.startPresentation()
        try #require(m.slideshow != nil)
        #expect(m.slideshowPosition == 1)
        #expect(m.visibleStripItems == [files[1], files[2], files[0]])
        #expect(m.effectNeighbor(-1) == files[0])
        m.previous()
        #expect(m.slideshowPosition == 3)
        #expect(m.effectNeighbor(1) == files[1])
        m.slideshowRuntime.random = SlideshowRandom(seed: 42)
        m.choosePresentationOrder(.random)
        let deck = try #require(m.slideshow?.deck)
        #expect(m.visibleStripItems.map(\.url) == deck.played + deck.remaining)
        let next = m.effectNeighbor(1)
        m.next()
        #expect(m.current == next)
        #expect(m.visibleStripItems[m.slideshowPosition - 1] == next)
        m.choosePresentationOrder(.sequential)
        #expect(m.visibleStripItems == [files[1], files[2], files[0]])
        m.jumpInPresentation(toLast: true)
        #expect(m.effectNeighbor(1) == nil)
    }

    @Test("VA6-03、VA6-18：关闭面板丢弃临时起点与特效，G 回网格恢复原选择、焦点和浏览特效")
    func presentationExitToGrid() throws {
        let m = try model(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        defer { m.stopSlideshow() }
        m.setViewMode(.grid)
        let urls = m.itemURLs
        let saved = GridSelectionState(selection: [urls[0], urls[2]], focus: urls[2], anchor: urls[0])
        m.pickingMode = true
        m.grid = saved
        m.viewingEffect = .plain
        let options = m.presentationOptions
        options.fromBeginning = true
        options.effect = .paper
        options.score = .camera
        options.endDraft()
        #expect(!options.fromBeginning && options.effect == nil)
        #expect(options.score == .camera)
        options.effect = .hall
        m.startPresentation()
        try #require(m.slideshow != nil)
        #expect(m.viewingEffect == .hall)
        #expect(m.visibleStripItems.map(\.url) == [urls[0], urls[2]])
        m.setViewMode(.grid)
        #expect(m.slideshow == nil && m.isPicking)
        #expect(m.viewingEffect == .plain)
        #expect(m.grid == saved)
    }

    @Test("VA6-27 至 VA6-31：五首配乐与翻片声可解码，手选、静音和跟随特效互不重置")
    func presentationScores() throws {
        let m = try model(["aurora.jpg", "IMG_2034.jpg"])
        let effects: [ViewingEffect] = [.plain, .hall, .paper, .camera, .projector]
        #expect(effects.map { PresentationScore(effect: $0) } == PresentationScore.allCases)
        // 曲名改过，内部编号不能跟着变：声音文件和已经选的曲子都靠它认
        #expect(PresentationScore.allCases.map(\.rawValue) == ["single", "hall", "paper", "camera", "projector"])
        for score in PresentationScore.allCases {
            for name in [score.rawValue] + score.cues {
                let url = try #require(PresentationScore.resource(name))
                let player = try AVAudioPlayer(contentsOf: url)
                #expect(player.duration > 0)
            }
        }
        m.presentationOptions.score = .camera
        m.video.toggleMute()
        for effect in effects {
            m.viewingEffect = effect
            #expect(m.presentationScore == .camera)
        }
        m.video.toggleMute()
        #expect(m.presentationScore == .camera)
        m.presentationOptions.score = nil
        #expect(m.presentationScore == .projector)
    }
}
