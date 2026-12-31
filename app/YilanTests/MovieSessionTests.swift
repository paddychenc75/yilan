import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor
@Suite("短片编辑与原生放映衔接", .serialized)
struct MovieSessionTests {
    private func model(_ folder: URL) throws -> BrowserModel {
        let m = try T5.model(folder)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.choosePresentationOrder(.sequential)
        m.setSlideshowInterval(3)
        m.setViewMode(.grid, remember: false)
        return m
    }

    @Test("详情一键放映，照片和视频共用稳定特效入口，不重复放映设置")
    func detailToolbar() {
        for width: CGFloat in [640, 800, 1024, 1440] {
            for frameWidth: CGFloat in [39, 52] {
                let layout = ViewingToolbarLayout(width: width, inset: 0, grid: false, media: true,
                                                  clear: true, name: 150, labels: .init(frame: frameWidth))
                #expect(layout.effectWidth >= 32)
                #expect(layout.frameWidth >= 32)
                #expect(layout.playWidth >= 32)
                let gap = ViewingToolbarLayout.innerGap
                let content = layout.playWidth + gap + layout.frameWidth + gap + layout.effectWidth
                #expect(layout.actionWidth == content + ViewingToolbarLayout.groupInset * 2)
                #expect(layout.requiredWidth <= width)
            }
        }
    }

    @Test("VX1 混选只用所选照片，勾选顺序、日期、静音与手选配乐互不覆盖")
    func selection() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model(folder)
        let video = try #require(m.items.first { $0.kind == .video })
        let photos = m.items.filter { $0.kind == .image }
        try #require(photos.count == 3)
        m.beginPicking()
        m.gridClick(video.url, command: true, shift: false)
        m.openMovie()
        #expect(m.movieRequest == nil)
        for i in [2, 0] { m.gridClick(photos[i].url, command: true, shift: false) }
        m.openMovie()
        let session = try #require(m.movieRequest)
        defer { m.closeMovie(session) }
        #expect(!m.canOpenFromOutside && m.menuViewChangeBlocked)
        #expect(session.scope.skippedVideos == 1 && session.duration == 6)
        #expect(session.photos.map(\.item) == [photos[0], photos[2]])
        session.order = .picked
        session.dateStyle = .month
        #expect(m.presentationOptions.date == .month)
        await session.updateOrder()
        #expect(session.photos.map(\.item) == [photos[2], photos[0]])
        #expect(session.photos.allSatisfy { $0.date?.parts.count == 2 })
        session.effect = .paper
        session.score = nil
        session.muted = false
        #expect(session.plan().score == .paper)
        session.score = .hall
        session.effect = .camera
        #expect(session.plan().score == .hall)
        session.muted = true
        #expect(session.plan().score == nil)
        session.seek(to: 100)
        #expect(session.seconds == 6 && session.plan().frame(at: session.seconds) == 179)
        try #require(await T5.waitFor { session.image != nil })
        #expect(session.image?.width == 960)
        #expect(m.grid.selection == [video.url, photos[2].url, photos[0].url])
    }

    @Test("VX1 放映中从当前张回绕，关闭编辑器保持剩余秒数、用户暂停和原来选区")
    func resume() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model(folder)
        defer { m.stopSlideshow() }
        let items = m.items
        try #require(items.count == 3)
        m.beginPicking()
        for i in [0, 2] { m.gridClick(items[i].url, command: true, shift: false) }
        m.startPresentation()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing })
        m.slideshowAdvance()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing && m.current == items[2] })
        m.slideshowRuntime.clock.manual = 1
        let left = try #require(m.slideshow?.timer.left(at: 1))
        m.openMovie()
        let session = try #require(m.movieRequest)
        #expect(m.slideshow?.holds.contains(.movie) == true)
        #expect(session.scope.source == [items[2], items[0]])
        #expect(session.scope.wrappedPhotos == 1)
        m.slideshowRuntime.clock.manual = 61
        m.slideshowTick()
        #expect(m.current == items[2])
        m.closeMovie(session)
        #expect(m.slideshow?.timer.left(at: 61) == left)
        #expect(m.slideshow?.looksPaused == false)
        m.toggleSlideshowPause()
        m.openMovie()
        let second = try #require(m.movieRequest)
        m.closeMovie(session)
        #expect(m.movieRequest === second)
        m.closeMovie(second)
        #expect(m.slideshow?.userPaused == true && m.slideshow?.holds.contains(.movie) == false)
        m.stopSlideshow()
        #expect(m.grid.selection == [items[0].url, items[2].url])
    }

    @Test("VX1 不混入后加照片、已跳过坏图或筛选外内容，随机从当前张起回绕")
    func boundaries() throws {
        let items = try ["IMG_2034.jpg", "aurora.jpg", "broken.jpg", "IMG_2052.jpg", "river.mp4"].map {
            try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent($0))
        }
        let plan = PresentationPlan(source: Array(items.prefix(4)), selection: nil, start: items[1].url,
                                    photosOnly: false, unavailable: items[2].url)
        #expect(plan.list == [items[1], items[3]])
        let range = MovieRange(urls: Set(plan.movieItems.map(\.url)), picked: plan.picked, skipped: plan.skipped)
        let scope = MovieScope(items: items, range: range, pickOrder: [], start: items[1].url,
                               shuffle: [items[0].url, items[1].url, items[3].url], unavailable: [items[3].url])
        #expect(scope.skippedVideos == 0 && scope.skippedOthers == 2)
        #expect(scope.source == [items[1], items[0]])
        #expect(!scope.picked && scope.shuffled && scope.wrappedPhotos == 1)
        var show = SlideshowSession(showing: items[2].url)
        show.failed(now: 0)
        show.load(items[0].url, isVideo: false, now: 1)
        #expect(show.movieFailures.contains(items[2].url))
        show.load(items[2].url, isVideo: false, now: 2)
        show.shown(isPreview: false, isCameraPreview: false, animation: 0, interval: 3, now: 3)
        #expect(show.movieFailures.isEmpty)
    }

    @Test("VX3 取消、重试与另存，存储面板改文件名不改相纸题注")
    func retry() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model(folder)
        m.openMovie()
        let session = try #require(m.movieRequest)
        defer { m.closeMovie(session) }
        session.name = "远岸"
        session.effect = .paper
        session.showCaption = true
        session.muted = true
        session.height = 720
        session.interval = 2
        let url = folder.appendingPathComponent("output.mp4")
        let handOff = FakeFileHandOff()
        m.handOff = handOff
        session.write(to: url)
        m.revealSavedMovie(session)
        m.open(url)
        #expect(handOff.revealed.isEmpty && m.movieRequest === session && !m.openRequested)
        session.cancelWriting()
        m.closeMovie(session)
        #expect(m.movieRequest === session)
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .editing && !FileManager.default.fileExists(atPath: url.path))
        let original = Data("keep".utf8)
        try original.write(to: url)
        session.write(to: url)
        try #require(await T5.waitFor { !session.writing })
        guard case .failed = session.phase else { Issue.record("应报告文件名冲突"); return }
        m.revealSavedMovie(session)
        #expect(handOff.revealed.isEmpty && m.movieRequest === session)
        #expect(try Data(contentsOf: url) == original)
        session.backToEditing()
        let newURL = folder.appendingPathComponent("new.mp4")
        session.write(to: newURL)
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .saved(newURL) && session.progress == 1)
        #expect(session.outputName == "new.mp4" && session.plan().caption == "远岸")
        m.revealSavedMovie(session)
        #expect(m.movieRequest == nil && m.canOpenFromOutside && handOff.revealed == [[newURL]])
        m.revealSavedMovie(session)
        #expect(handOff.revealed.count == 1)
        m.open(newURL)
        await m.scanTask?.value
        defer { m.video.stop() }
        #expect(!m.isGrid)
        #expect(m.current?.url.resolvingSymlinksInPath().path == newURL.resolvingSymlinksInPath().path)
        #expect(m.current?.kind == .video)
        #expect(await T5.waitFor { m.video.isReady && m.video.duration > 0 })
    }

    @Test("从访达直接打开刚写好的短片只关闭匹配的成功页，当前目录的筛选仍有效")
    func openSavedMovie() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model(folder)
        defer { m.video.stop() }
        let image = try #require(m.items.first)
        // 先等文件里的星级读完，否则迟到的 0 星会盖掉这里设的 5 星
        try #require(await T5.waitFor { m.ratingsLoaded })
        m.ratings[image.url] = 5
        m.setRatingCriterion(.stars(4))
        m.openMovie()
        let session = try #require(m.movieRequest)
        let saved = folder.appendingPathComponent("导出影片.mp4")
        session.muted = true
        session.interval = 2
        session.height = 720
        session.write(to: saved)
        try #require(await T5.waitFor { session.phase == .saved(saved) })
        m.open(image.url)
        #expect(m.movieRequest === session && !m.openRequested)
        m.open(saved)
        await m.scanTask?.value
        #expect(m.movieRequest == nil && !m.isGrid)
        #expect(m.current?.url.resolvingSymlinksInPath().path == saved.resolvingSymlinksInPath().path)
        #expect(m.browseFilter.isActive)
        #expect(m.stickyURL?.resolvingSymlinksInPath().path == saved.resolvingSymlinksInPath().path)
        let index = try #require(m.items.firstIndex { $0.name == image.name })
        m.select(index)
        #expect(m.stickyURL == nil && m.itemURLs == [image.url])
    }

    @Test("VX2-09：导出窗口开着时换日期，五种放映的预览都跟着出现和消失；没有拍摄时间的首张不写字")
    func previewDate() async throws {
        for (name, dated) in [("aurora.jpg", true), ("IMG_2034.jpg", false)] {
            let folder = try MetaFixtures.copy([name])
            defer { try? FileManager.default.removeItem(at: folder) }
            let m = try model(folder)
            m.presentationOptions.date = .none
            m.openMovie()
            let session = try #require(m.movieRequest)
            defer { m.closeMovie(session) }
            let size = CGSize(width: 1200, height: 720)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let host = NSHostingView(rootView: MovieEditor(model: m, session: session, available: size, reveal: {}) {})
            window.contentView = host
            // 换完选项预览停在开头，用户看到的就是这一帧
            func settled() async throws -> Data {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(200))
                try #require(await T5.waitFor { session.image != nil && !session.loadingDates })
                #expect(session.seconds == 0)
                return try #require(session.image?.dataProvider?.data) as Data
            }
            for effect in ViewingEffect.allCases {
                session.effect = effect
                session.dateStyle = .none
                let plain = try await settled()
                session.dateStyle = .month
                let month = try await settled()
                session.dateStyle = .day
                let day = try await settled()
                #expect((plain != month) == dated, "\(effect) \(name) 选了年月")
                #expect((month != day) == dated, "\(effect) \(name) 选了年月日")
                session.dateStyle = .none
                #expect(try await settled() == plain, "\(effect) \(name) 关掉日期")
            }
        }
    }

    @Test("短片编辑器在最小窗口、矮宽窗口与常规窗口都能看到底部导出按钮")
    func editor() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2052.jpg", "river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model(folder)
        m.openMovie()
        let session = try #require(m.movieRequest)
        defer { m.closeMovie(session) }
        session.name = "海岸漫游"
        session.effect = .hall
        session.seek(to: 0)
        try #require(await T5.waitFor { session.image != nil })
        for (width, height) in [(640, 440), (850, 440), (1200, 600), (1280, 800)] {
            let size = CGSize(width: width, height: height)
            let host = NSHostingView(rootView: MovieEditor(model: m, session: session, available: size, reveal: {}) {})
            let fitted = host.fittingSize
            #expect(fitted.width <= size.width)
            #expect(fitted.height <= size.height)
            guard let path = ProcessInfo.processInfo.environment["YILAN_MOVIE_SAMPLES"] else { continue }
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: fitted),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(240))
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("editor-\(width).png"))
        }
    }
}
