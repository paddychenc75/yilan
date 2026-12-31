import Foundation
import Testing
@testable import Yilan

/// 0.9 发版前审核第 5 条：都从产品里真的入口 startPresentation 开播（旧测试走 toggleSlideshow，不带队列，发现不了）
@MainActor
@Suite("VA6-18：放映队列会变短，也会恢复", .serialized)
struct PresentationQueueTests {
    private func make(_ names: [String]) throws -> (BrowserModel, URL) {
        let folder = try MetaFixtures.copy([])
        for name in names {
            let source = name.hasSuffix(".mp4") ? "river.mp4" : "aurora.jpg"
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(source), to: folder.appendingPathComponent(name))
        }
        let m = try T5.model(folder)
        m.setViewMode(.gallery)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.slideshowRuntime.random = SlideshowRandom(seed: 7)
        m.settings.confirmBeforeDelete = false
        return (m, folder)
    }

    private func start(_ m: BrowserModel, at index: Int, _ order: PresentationOrder) throws {
        m.choosePresentationOrder(order)
        m.select(index)
        m.startPresentation()
        try #require(m.slideshow?.queue != nil && m.currentIndex == index)
    }

    /// 从现在这张起自动往下放，直到放完或满 limit 张
    private func play(_ m: BrowserModel, limit: Int = 40) -> [String] {
        var shown = [m.current?.name ?? ""]
        while shown.count < limit {
            m.slideshowAdvance()
            guard m.slideshow != nil, let name = m.current?.name else { break }
            shown.append(name)
        }
        return shown
    }

    private func names(_ numbers: ClosedRange<Int>) -> [String] { numbers.map { String(format: "%02d.jpg", $0) } }

    @Test("放映中删一张再撤销：回到原来的位置，往回翻、循环、随机都还能放到", arguments: PresentationOrder.allCases)
    func undoDelete(_ order: PresentationOrder) async throws {
        let (m, folder) = try make(names(1...6))
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 0, order)
        let before = try #require(m.slideshow?.queue)
        m.slideshowAdvance()
        let gone = try #require(m.current)
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.delete)))
        try #require(await T5.waitFor { !m.items.contains(gone) && !m.trashBusy })
        #expect(m.slideshowTotal == 5 && m.slideshow != nil && m.current != gone)
        let staying = m.current
        await m.undoDelete()
        #expect(m.slideshow?.queue == before && m.slideshowTotal == 6 && m.current == staying)
        if order == .sequential {
            #expect(play(m) == names(3...6))
        } else if order == .random {
            // 01 开头放过了，其余五张（含撤销回来的）各放一次
            let shown = play(m)
            #expect(shown.count == 5 && Set(shown) == Set(names(2...6)))
        } else {
            #expect(Set(play(m, limit: 12)).count == 6)
        }
        if m.slideshow == nil { return }
        #expect(m.visibleStripItems.count == 6)
    }

    @Test("删掉的在后面没放到的地方，撤销后照原顺序放到")
    func undoAhead() async throws {
        let (m, folder) = try make(names(1...5))
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 0, .sequential)
        await m.performDelete(m.items[3])
        #expect(m.slideshow?.queue?.count == 4 && m.current?.name == "01.jpg")
        await m.undoDelete()
        #expect(play(m) == names(1...5))
    }

    @Test("只看图片再切回全部：视频回到队列原来的位置", arguments: [PresentationOrder.sequential, .random])
    func filterRoundTrip(_ order: PresentationOrder) throws {
        let all = ["01.jpg", "02.mp4", "03.jpg", "04.mp4", "05.jpg"]
        let (m, folder) = try make(all)
        defer { m.stopSlideshow(); m.video.stop(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 0, order)
        m.setFilter(.images)
        #expect(m.slideshowTotal == 3 && m.current?.name == "01.jpg")
        m.setFilter(.all)
        #expect(m.slideshowTotal == 5 && m.current?.name == "01.jpg")
        let shown = play(m)
        #expect(order == .sequential ? shown == all : Set(shown) == Set(all) && shown.count == 5)
    }

    @Test("正在放的被筛掉：换到后面第一张还在的，放开后仍完整")
    func filterCurrentAway() throws {
        let (m, folder) = try make(["01.jpg", "02.mp4", "03.jpg", "04.jpg"])
        defer { m.stopSlideshow(); m.video.stop(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 1, .sequential)
        m.setFilter(.images)
        #expect(m.current?.name == "03.jpg" && m.slideshow?.queue?.count == 2)
        m.setFilter(.all)
        #expect(m.slideshow?.queue?.map(\.lastPathComponent) == ["02.mp4", "03.jpg", "04.jpg"])
        #expect(play(m) == ["03.jpg", "04.jpg"])
    }

    @Test("不循环从最后一张开播，中途改成循环或随机：前面九张都放得到；改回来只放到末尾")
    func widen() throws {
        let (m, folder) = try make(names(1...10))
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 9, .sequential)
        #expect(m.slideshowTotal == 1)
        m.choosePresentationOrder(.repeatAll)
        #expect(m.slideshowTotal == 10 && m.slideshowPosition == 1 && m.visibleStripItems.count == 10)
        #expect(play(m, limit: 11) == ["10.jpg"] + names(1...10))
        m.choosePresentationOrder(.sequential)
        #expect(m.slideshowTotal == 1)
        m.stopSlideshow()

        try start(m, at: 9, .sequential)
        m.choosePresentationOrder(.random)
        #expect(m.slideshowTotal == 10 && Set(play(m)).count == 10)

        try start(m, at: 6, .sequential)
        m.choosePresentationOrder(.repeatAll)
        for _ in 0..<5 { m.slideshowAdvance() }
        #expect(m.current?.name == "02.jpg")
        // 已经绕回前面再关掉循环：接着往后放完这一圈，不突然结束
        m.choosePresentationOrder(.sequential)
        #expect(play(m) == names(2...6))
    }

    @Test("放映中在访达里整批改名：接着放，不退出、不从头计时、不重复", arguments: [PresentationOrder.sequential, .random])
    func renameAll(_ order: PresentationOrder) async throws {
        let (m, folder) = try make(names(1...5))
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 0, order)
        m.slideshowAdvance()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing })
        m.slideshowRuntime.clock.manual = 1
        let timer = m.slideshow?.timer, index = m.currentIndex, position = m.slideshowPosition
        for name in names(1...5) {
            try FileManager.default.moveItem(at: folder.appendingPathComponent(name), to: folder.appendingPathComponent("旅行-" + name))
        }
        m.applySync(try FolderScanner.scan(folder: folder))
        try #require(m.slideshow != nil)
        #expect(m.currentIndex == index && m.slideshowTotal == 5 && m.slideshowPosition == position)
        #expect(m.slideshow?.timer == timer)
        #expect(m.slideshow?.movieRange?.urls == Set(m.itemURLs))
        #expect(play(m).count == 4 && m.slideshow == nil)
    }

    @Test("放映中新加的文件照旧不进这一轮")
    func newFilesStayOut() throws {
        let (m, folder) = try make(names(1...3))
        defer { m.stopSlideshow(); try? FileManager.default.removeItem(at: folder) }
        try start(m, at: 0, .sequential)
        try FileManager.default.copyItem(at: folder.appendingPathComponent("01.jpg"), to: folder.appendingPathComponent("02b.jpg"))
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.items.count == 4 && m.slideshowTotal == 3)
        m.choosePresentationOrder(.repeatAll)
        #expect(m.slideshowTotal == 3)
    }
}
