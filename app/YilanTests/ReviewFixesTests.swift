import AppKit
import AVFoundation
import Testing
@testable import Yilan

/// 0.9 发版前审核报告第 6、8、10 至 12、14、15、18、19 条和存疑几条
@MainActor
@Suite("0.9 发版前审核：其余各条", .serialized)
struct ReviewFixesTests {
    private func model(_ names: [String]) throws -> (BrowserModel, URL) {
        let folder = try MetaFixtures.copy(names)
        let m = try T5.model(folder)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        return (m, folder)
    }

    private func bad(_ folder: URL, _ name: String) throws {
        try Data("不是图片".utf8).write(to: folder.appendingPathComponent(name))
    }

    private func movie(_ folder: URL) throws -> (BrowserModel, MovieSession) {
        let m = try T5.model(folder)
        m.setViewMode(.grid, remember: false)
        m.openMovie()
        let session = try #require(m.movieRequest)
        session.muted = true
        session.height = 720
        session.interval = 2
        return (m, session)
    }

    // MARK: 6

    @Test("VX1-02：坏图不拖垮整部短片，跳过几张写在完成提示里；预览同样跳过")
    func movieSkipsBad() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        try bad(folder, "000.jpg")
        try bad(folder, "zzz.png")
        let (m, session) = try movie(folder)
        defer { m.closeMovie(session) }
        #expect(session.photos.count == 4 && session.exportNote == nil)
        // 第一张就是坏的：预览直接给下一张
        session.seek(to: 0)
        try #require(await T5.waitFor { session.image != nil })
        #expect(session.notice == nil && session.photos.count == 3)
        let url = folder.appendingPathComponent("out.mp4")
        session.write(to: url)
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .saved(url))
        #expect(session.photos.map(\.item.name).sorted() == ["IMG_2034.jpg", "aurora.jpg"])
        #expect(session.duration == 4 && session.exportNote == String(localized: "跳过 \(2) 张打不开的照片。"))
        #expect(session.summary.contains(String(localized: "跳过 \(2) 张打不开的")))
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        #expect(abs(seconds - 4) < 0.1)
    }

    @Test("VX1-02：有打不开的照片，预览放完再点播放，从第一张放起")
    func movieReplay() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        try bad(folder, "zzz.png")
        let (m, session) = try movie(folder)
        defer { m.closeMovie(session) }
        // 放到坏图那里才发现，跳过它，剩下两张 4 秒
        session.seek(to: 5)
        try #require(await T5.waitFor { session.photos.count == 2 && session.image != nil })
        try #require(session.duration == 4)
        session.seek(to: session.duration, play: true)
        #expect(session.seconds == 0 && session.playing)
        try #require(await T5.waitFor { session.playing && session.seconds > 0 })
        #expect(session.seconds < 2)
    }

    @Test("VX1-02：全部都打不开才报失败，不留半成品，照片清单不变")
    func movieAllBad() async throws {
        for names in [["a.jpg"], ["a.jpg", "b.jpg"]] {
            let folder = try MetaFixtures.copy([])
            defer { try? FileManager.default.removeItem(at: folder) }
            for name in names { try bad(folder, name) }
            let (m, session) = try movie(folder)
            defer { m.closeMovie(session) }
            let url = folder.appendingPathComponent("out.mp4")
            session.write(to: url)
            try #require(await T5.waitFor { !session.writing })
            let message = names.count == 1 ? String(localized: "无法打开“\("a.jpg")”") : String(localized: "\(2) 张照片都打不开")
            #expect(session.phase == .failed(message))
            #expect(session.photos.count == names.count && !FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: 8、存疑三

    private func playingVideo() async throws -> (BrowserModel, URL) {
        let (m, folder) = try model(["river.mp4", "zebra.jpg"].map { $0 == "zebra.jpg" ? "aurora.jpg" : $0 })
        try FileManager.default.moveItem(at: folder.appendingPathComponent("aurora.jpg"), to: folder.appendingPathComponent("zebra.jpg"))
        m.applySync(try FolderScanner.scan(folder: folder))
        m.setViewMode(.gallery)
        m.select(0)
        m.choosePresentationOrder(.sequential)
        m.startPresentation()
        try #require(m.slideshow != nil && m.current?.kind == .video)
        try #require(await T5.waitFor { m.video.isReady && m.video.isPlaying && m.slideshow?.phase == .video })
        return (m, folder)
    }

    @Test("SL-54：放映中触控板滑到结尾、把进度点拖到最右都当播完，换下一张", arguments: [true, false])
    func scrubToEnd(_ swipe: Bool) async throws {
        let (m, folder) = try await playingVideo()
        defer { m.stopSlideshow(); m.video.stop(); try? FileManager.default.removeItem(at: folder) }
        if swipe {
            m.video.wheelSwipe(.began, fingerDX: 0, barWidth: 600)
            m.video.wheelSwipe(.changed, fingerDX: 700, barWidth: 600)
            m.video.wheelSwipe(.ended, fingerDX: 0, barWidth: 600)
        } else {
            m.video.beginScrub()
            m.video.scrub(toFraction: 1)
            m.video.endScrub(atFraction: 1)
        }
        #expect(await T5.waitFor { m.current?.name == "zebra.jpg" })
        #expect(m.slideshow != nil && !m.video.wheelGlow && m.video.readout == nil)
    }

    @Test("SL-54：放映已暂停时滑到结尾只停在结尾，不换片")
    func scrubPaused() async throws {
        let (m, folder) = try await playingVideo()
        defer { m.stopSlideshow(); m.video.stop(); try? FileManager.default.removeItem(at: folder) }
        m.setSlideshowPaused(true)
        m.video.wheelSwipe(.began, fingerDX: 700, barWidth: 600)
        m.video.wheelSwipe(.ended, fingerDX: 0, barWidth: 600)
        try await Task.sleep(for: .milliseconds(200))
        #expect(m.current?.kind == .video && m.video.currentTime == m.video.duration && !m.video.isPlaying)
    }

    @Test("SL-60：视频被系统暂停（摘下耳机、媒体键），放映条也显示暂停，再点继续接着放")
    func pausedOutside() async throws {
        let (m, folder) = try await playingVideo()
        defer { m.stopSlideshow(); m.video.stop(); try? FileManager.default.removeItem(at: folder) }
        // 直接停播放器，不经过一览的暂停，和系统停它时一样
        m.video.player.pause()
        #expect(await T5.waitFor { m.slideshow?.userPaused == true })
        #expect(!m.video.isPlaying)
        m.toggleSlideshowPause()
        #expect(m.video.isPlaying && m.slideshow?.looksPaused == false)
    }

    // MARK: 10、18

    private func bitmap(_ side: Int, bits: Int = 16) throws -> CGImage {
        try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: bits, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.displayP3)!,
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
    }

    @Test("VA2-25：只有小缩略图时特效先用它，不直接用原始大图")
    func smallThumbnail() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try MetaFixtures.item(folder.appendingPathComponent("aurora.jpg"))
        // 缩略图是全程序共用的：并行跑的别的测试一打开文件夹就会清掉，取完当场看，被清了再取
        func matches(_ store: ThumbnailStore) async -> Bool {
            for _ in 0..<20 {
                guard let image = await store.thumbnail(for: item)?.image, store.cached(item)?.image === image else { continue }
                return EffectBitmapStore.thumbnail(item) === image
            }
            return false
        }
        #expect(await matches(.shared))
        #expect(await matches(.large))
    }

    @Test("特效画面的缓存按大小限：全屏那么大的只留两张，小的留四张；内存紧张时只留正在看的")
    func effectCache() async throws {
        let store = EffectBitmapStore()
        func request(_ n: Int, _ image: CGImage, _ limit: Int) -> EffectBitmapStore.Request {
            .init(url: URL(fileURLWithPath: "/\(n).raw"), image: image, limit: limit)
        }
        func kept(_ image: CGImage, _ limit: Int, _ count: Int) -> [Int] {
            (0..<count).filter { store.image(for: request($0, image, limit), thumbnail: { nil }) !== image }
        }
        let big = try bitmap(4200)
        for n in 0..<4 { await store.prepare(request(n, big, 4096)) }
        #expect(kept(big, 4096, 4) == [2, 3])
        let small = try bitmap(1500)
        for n in 0..<5 { await store.prepare(request(n, small, 1024)) }
        #expect(kept(small, 1024, 5) == [1, 2, 3, 4])
        // 翻回第 2 张再清：留下的是它，不是最后画好的那张
        await store.prepare(request(2, small, 1024))
        MemoryPressureMonitor.trim()
        #expect(kept(small, 1024, 5) == [2])
    }

    // MARK: 11

    @Test("星级写进文件内部：自己改的不当成别人改的，再扫几次也一样；随后在访达改名仍认得，勾选不丢")
    func ownRating() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = T5.settings()
        settings.ratingStorage = .embedded
        let m = try T5.model(folder, settings: settings)
        m.setViewMode(.grid, remember: false)
        try #require(await T5.waitFor { m.ratingsLoaded })
        let url = try #require(m.items.first { $0.name == "aurora.jpg" }?.url)
        m.beginPicking()
        m.gridClick(url, command: true, shift: false)
        for stars in [3, 5] {
            let before = m.allFiles
            m.rateSelection(stars)
            m.rateCurrent(stars, fromKeyboard: false)
            await m.ratingWriter.waitUntilIdle()
            try #require(await T5.waitFor { m.pendingRatingWrites == 0 && m.ratingBatches.isEmpty })
            let scanned = try FolderScanner.scan(folder: folder)
            #expect(scanned.first { $0.url == url }?.fileID != before.first { $0.url == url }?.fileID)
            for _ in 0..<3 { m.applySync(scanned) }
            #expect(m.allFiles == before, "\(stars) 星")
        }
        let renamed = folder.appendingPathComponent("海边.jpg")
        try FileManager.default.moveItem(at: url, to: renamed)
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.grid.selection.map(\.lastPathComponent) == ["海边.jpg"])
        // 一览写过、别的软件又存过、再改名：认的是现在的编号
        m.rateSelection(4)
        m.rateCurrent(4, fromKeyboard: false)
        await m.ratingWriter.waitUntilIdle()
        try #require(await T5.waitFor { m.pendingRatingWrites == 0 && m.ratingBatches.isEmpty })
        m.applySync(try FolderScanner.scan(folder: folder))
        func number(_ items: [MediaItem]) throws -> UInt64 { try #require(items.first { $0.name == "海边.jpg" }?.fileID) }
        let own = try number(FolderScanner.scan(folder: folder))
        try Data(contentsOf: folder.appendingPathComponent("IMG_2034.jpg")).write(to: renamed, options: .atomic)
        let saved = try FolderScanner.scan(folder: folder)
        try #require(try number(saved) != own)
        m.applySync(saved)
        #expect(m.grid.selection.map(\.lastPathComponent) == ["海边.jpg"])
        try FileManager.default.moveItem(at: renamed, to: folder.appendingPathComponent("海边2.jpg"))
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.grid.selection.map(\.lastPathComponent) == ["海边2.jpg"])
        try FileManager.default.moveItem(at: folder.appendingPathComponent("海边2.jpg"), to: renamed)
        m.applySync(try FolderScanner.scan(folder: folder))
        // 别的程序改了内容，照旧要重新加载
        let old = m.allFiles
        try Data(contentsOf: folder.appendingPathComponent("IMG_2034.jpg")).write(to: renamed)
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.allFiles != old)
    }

    // MARK: 12

    @Test("慢盘没读完就打开短片窗口：那次打开作废，关掉后不跳走")
    func movieCancelsOpen() async throws {
        let (m, folder) = try model(["aurora.jpg", "IMG_2034.jpg"])
        let other = try MetaFixtures.copy(["IMG_2052.jpg"])
        defer { for one in [folder, other] { try? FileManager.default.removeItem(at: one) } }
        m.setViewMode(.grid, remember: false)
        m.open(other, asFolder: true, via: .sidebar)
        m.openMovie()
        let session = try #require(m.movieRequest)
        try await Task.sleep(for: .milliseconds(300))
        m.closeMovie(session)
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.folderURL?.lastPathComponent == folder.lastPathComponent)
        #expect(m.openingFolder == nil)
    }

    // MARK: 14

    @Test("拍摄信息读到一半时换类型、改筛选：日期标题不碎，同一天只有一段")
    func partialDates() throws {
        let (m, folder) = try model(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "harbor_night.png", "river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.resetCapture()
        m.setViewMode(.grid, remember: false)
        m.applyDateGrouping(.day, date: .captureTime)
        #expect(m.gridEntries.groups.count == 1)
        // 隔一张读到一张
        for (i, item) in m.items.enumerated() where i.isMultiple(of: 2) {
            m.captureRecords[item.url] = CaptureRecord(wallClock: 1_700_000_000)
        }
        m.setFilter(.images)
        let titles = m.gridEntries.groups.map(\.title)
        #expect(Set(titles).count == titles.count)
    }

    // MARK: 15

    @Test("SB-117：⌘R 重读侧栏里已展开的文件夹，改名、新建、删掉的都跟着变，没展开的不碰，读不出来时留着原样")
    func sidebarReload() async throws {
        let folder = try MetaFixtures.copy([])
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = FileManager.default
        for name in ["甲", "乙", "丙"] { try files.createDirectory(at: folder.appendingPathComponent(name + "/里层"), withIntermediateDirectories: true) }
        let explorer = SidebarExplorer()
        explorer.expand(folder, using: .live)
        try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        let root = try #require(explorer.levels.first?.id.root)
        guard case .listed(let first)? = explorer.levels.first?.content else { Issue.record("没列出来"); return }
        explorer.expand(try #require(first.first { $0.url.lastPathComponent == "乙" }).url, root: root, using: .live)
        try #require(await T5.waitFor { explorer.levels.count == 2 && explorer.levels.last?.content != nil })
        func names() -> [String] {
            guard case .listed(let list)? = explorer.levels.first?.content else { return [] }
            return list.map(\.url.lastPathComponent).sorted()
        }
        try files.moveItem(at: folder.appendingPathComponent("甲"), to: folder.appendingPathComponent("丁"))
        try files.removeItem(at: folder.appendingPathComponent("丙"))
        explorer.reload(using: .live)
        #expect(await T5.waitFor { names() == ["丁", "乙"] })
        #expect(explorer.levels.count == 2)
        explorer.reload(using: FolderNavIO(listSubfolders: { _ in .failed(.unreachable) }))
        try await Task.sleep(for: .milliseconds(150))
        #expect(names() == ["丁", "乙"] && explorer.levels.count == 2)
    }

    // MARK: 19

    @Test("放映中关掉日期，放几张再打开：环幕上直接是这一张的日期，不闪旧的")
    func dateOff() throws {
        let (m, folder) = try model(["aurora.jpg", "IMG_2034.jpg"])
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        let urls = m.itemURLs
        let days = [PhotoDate(clock: 1_600_000_000, style: .day), PhotoDate(clock: 1_700_000_000, style: .day)]
        m.presentationOptions.date = .day
        m.choosePresentationOrder(.sequential)
        m.startPresentation()
        try #require(m.slideshow != nil)
        let first = PresentationDateKey(url: urls[0], date: days[0], scene: .hall)
        let second = PresentationDateKey(url: urls[1], date: days[1], scene: .hall)
        m.turnPresentationDate(from: .init(), to: first, reduced: false)
        m.presentationOptions.date = .none
        m.turnPresentationDate(from: first, to: .init(), reduced: false)
        m.presentationOptions.date = .day
        m.turnPresentationDate(from: .init(), to: second, reduced: false)
        let wall = m.presentationOptions.cue.wall(at: ProcessInfo.processInfo.systemUptime)
        #expect(wall.map(\.date) == [days[1]].compactMap { $0 } && wall.first?.alpha == 1)
    }

    // MARK: 存疑二、四

    @Test("没有声音设备：不改用户选的音乐，提示一次放映只出一回；有设备时照旧换回自带的")
    func noAudioDevice() async throws {
        let (m, folder) = try model(["aurora.jpg", "IMG_2034.jpg"])
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        let music = folder.appendingPathComponent("我的.m4a")
        try Data("x".utf8).write(to: music)
        let options = m.presentationOptions
        options.music = music
        options.sound = .music
        options.hasOutput = { false }
        m.startPresentation()
        try #require(m.slideshow != nil)
        m.presentationAudioFailed(music)
        #expect(options.sound == .music && m.toast?.text == String(localized: "暂时无法播放背景音乐"))
        m.hideToast()
        m.presentationAudioFailed(music)
        #expect(options.sound == .music && m.toast == nil)
        options.hasOutput = { true }
        m.presentationAudioFailed(music)
        #expect(await T5.waitFor { options.sound == .follow })
    }

    @Test("删除前还在核对、正在动文件时点“加相框”没有反应，核对完就能点")
    func frameWaits() throws {
        let (m, folder) = try model(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.trashBusy = true
        m.requestFrames(m.items)
        #expect(m.frameRequest == nil)
        m.trashBusy = false
        m.requestFrames(m.items)
        #expect(m.frameRequest != nil)
        m.frameRequest = nil
    }
}
