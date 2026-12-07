import Foundation
import Testing
@testable import Yilan

// 幻灯片随机顺序（v0.7 B12，SL11；技术方案第三部分 3.4.6、第 7 节「SL11」）

@Suite("幻灯片：随机顺序的一轮（固定种子）")
struct ShuffleDeckTests {
    private let urls = (1...20).map { URL(fileURLWithPath: "/tmp/shuffle/\($0).jpg") }

    /// 一直往后走到这一轮放完，按放的先后
    private func drain(_ deck: inout ShuffleDeck) -> [URL] {
        var seen = [deck.current!]
        while case .show(let url) = deck.forward() { seen.append(url) }
        return seen
    }

    @Test("SL-108、SL-109：从当前这一张开始，一轮不重不漏，顺序是打乱的；种子不同顺序不同")
    func oneRound() {
        var rng = SlideshowRandom(seed: 1)
        var deck = ShuffleDeck(items: urls, current: urls[5], using: &rng)
        #expect(deck.position == 1)
        let seen = drain(&deck)
        #expect(seen.first == urls[5])
        #expect(seen.count == 20)
        #expect(Set(seen) == Set(urls))
        #expect(seen != [urls[5]] + urls.filter { $0 != urls[5] })
        #expect(deck.forward() == .roundEnded)
        #expect(deck.position == 20)

        var rng2 = SlideshowRandom(seed: 2)
        var other = ShuffleDeck(items: urls, current: urls[5], using: &rng2)
        #expect(drain(&other) != seen)
        // 同一个种子每次一样
        var rng3 = SlideshowRandom(seed: 1)
        var again = ShuffleDeck(items: urls, current: urls[5], using: &rng3)
        #expect(drain(&again) == seen)
    }

    @Test("SL-110、SL-111：往前回到刚放过的，第 1 张再往前没有；往后先沿放过的，再放没放过的")
    func backAndForward() {
        var rng = SlideshowRandom(seed: 7)
        var deck = ShuffleDeck(items: urls, current: urls[0], using: &rng)
        var played = [urls[0]]
        for _ in 0..<3 {
            guard case .show(let url) = deck.forward() else { Issue.record("没有下一张"); return }
            played.append(url)
        }
        #expect(deck.position == 4)
        #expect(deck.back() == .show(played[2]))
        #expect(deck.back() == .show(played[1]))
        #expect(deck.position == 2)
        #expect(deck.upcoming == played[2])
        #expect(deck.back() == .show(played[0]))
        #expect(deck.back() == .none)
        #expect(deck.current == played[0])
        #expect(deck.forward() == .show(played[1]))
        #expect(deck.forward() == .show(played[2]))
        #expect(deck.forward() == .show(played[3]))
        let fresh = deck.upcoming
        guard case .show(let next) = deck.forward() else { Issue.record("没有下一张"); return }
        #expect(next == fresh)
        #expect(!played.contains(next))
        #expect(deck.position == 5)
    }

    @Test("SL-109：新的一轮重新打乱、全部都在；第一张不取上一轮最后那张；只有一项时还是它")
    func newRound() {
        for seed in UInt64(0)..<30 {
            var rng = SlideshowRandom(seed: seed)
            var deck = ShuffleDeck(items: Array(urls.prefix(3)), current: urls[0], using: &rng)
            let last = drain(&deck).last
            let first = deck.newRound(items: Array(urls.prefix(3)), using: &rng)
            #expect(first != last)
            #expect(deck.position == 1)
            #expect(Set(drain(&deck)) == Set(urls.prefix(3)))
        }
        var rng = SlideshowRandom(seed: 3)
        var one = ShuffleDeck(items: [urls[0]], current: urls[0], using: &rng)
        #expect(one.forward() == .roundEnded)
        #expect(one.newRound(items: [urls[0]], using: &rng) == urls[0])
    }

    @Test("SL-115、SL-116：列表少了的从这一轮去掉（放过的也去掉，第几张跟着减）；新来的插进没放的部分")
    func reconcile() {
        var rng = SlideshowRandom(seed: 11)
        var deck = ShuffleDeck(items: urls, current: urls[0], using: &rng)
        var played = [urls[0]]
        for _ in 0..<4 { if case .show(let u) = deck.forward() { played.append(u) } }
        #expect(deck.position == 5)
        let goneRemaining = deck.remaining[3]
        // 去掉一张放过的、一张没放过的
        var list = urls.filter { $0 != played[1] && $0 != goneRemaining }
        deck.reconcile(with: list, using: &rng)
        #expect(deck.position == 4)
        #expect(deck.current == played[4])
        #expect(!deck.played.contains(played[1]))
        #expect(!deck.remaining.contains(goneRemaining))
        // 新来的两个
        let added = [URL(fileURLWithPath: "/tmp/shuffle/new1.jpg"), URL(fileURLWithPath: "/tmp/shuffle/new2.jpg")]
        list += added
        deck.reconcile(with: list, using: &rng)
        #expect(added.allSatisfy { deck.remaining.contains($0) })
        #expect(deck.played.count + deck.remaining.count == list.count)
        let rest = drain(&deck)
        #expect(Set(deck.played) == Set(list))
        #expect(rest.count == list.count - 3)
        // 去掉现在放的这一张：退到前一张放过的（随后由跳转把相邻那一张算进来）
        var rng2 = SlideshowRandom(seed: 12)
        var d2 = ShuffleDeck(items: urls, current: urls[0], using: &rng2)
        guard case .show(let second) = d2.forward() else { Issue.record("没有下一张"); return }
        d2.reconcile(with: urls.filter { $0 != second }, using: &rng2)
        #expect(d2.current == urls[0])
        #expect(d2.position == 1)
        // 第 1 张就被去掉：没有当前，跳转进来的算第 1 张
        var d3 = ShuffleDeck(items: urls, current: urls[0], using: &rng2)
        d3.reconcile(with: Array(urls.dropFirst()), using: &rng2)
        #expect(d3.current == nil)
        d3.jump(to: urls[1])
        #expect(d3.current == urls[1])
        #expect(d3.position == 1)
        #expect(!d3.remaining.contains(urls[1]))
    }

    @Test("SL-117：点缩略图跳到没放过的一张：算作已经放过，接着放剩下的；跳到放过的：回到它那里")
    func jump() {
        var rng = SlideshowRandom(seed: 5)
        var deck = ShuffleDeck(items: urls, current: urls[0], using: &rng)
        let target = deck.remaining[10]
        deck.jump(to: target)
        #expect(deck.current == target)
        #expect(deck.position == 2)
        #expect(!deck.remaining.contains(target))
        #expect(deck.remaining.count == 18)
        let next = deck.remaining.first
        #expect(deck.forward() == .show(next!))
        deck.jump(to: urls[0])
        #expect(deck.position == 1)
        #expect(deck.forward() == .show(target))
    }
}

@Suite("幻灯片：随机顺序（模型）")
@MainActor
struct ShuffleModelTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg", "mountains.svg"]

    private func model(_ names: [String]? = nil, shuffle: Bool = true, settings: AppSettings? = nil) throws -> BrowserModel {
        let settings = settings ?? T5.settings()
        settings.slideshowShuffle = shuffle
        let m = try T5.model(try MetaFixtures.copy(names ?? photos), settings: settings)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.slideshowRuntime.random = SlideshowRandom(seed: 42)
        return m
    }

    private func advance(_ m: BrowserModel, by seconds: Double) {
        m.slideshowRuntime.clock.manual = (m.slideshowRuntime.clock.manual ?? 0) + seconds
        m.slideshowTick()
    }

    @discardableResult
    private func waitTiming(_ m: BrowserModel) async -> Bool {
        await T5.waitFor { m.slideshow?.phase == .timing || m.slideshow?.phase == .failed || m.slideshow == nil }
    }

    @Test("SL-108、SL-109、SL-113、SL-114、SL-121：每张各放一次、顺序打乱；列表顺序不变；放完停在最后放的那一张")
    func shuffleKeepsListOrder() async throws {
        let m = try model()
        let order = m.items.map(\.url)
        m.select(0)
        m.toggleSlideshow()
        #expect(m.slideshowShuffling)
        #expect(m.slideshowPosition == 1)
        var seen: [URL] = []
        var positions: [Int] = []
        for _ in 0..<6 {
            guard let c = m.current, m.slideshow != nil else { break }
            seen.append(c.url)
            positions.append(m.slideshowPosition)
            await waitTiming(m)
            advance(m, by: 3)
        }
        #expect(seen.count == 5)
        #expect(Set(seen) == Set(order))
        #expect(seen.first == order[0])
        #expect(seen != order)
        #expect(positions == [1, 2, 3, 4, 5])
        #expect(m.items.map(\.url) == order)   // 缩略图栏、列表的顺序不变
        #expect(m.slideshow == nil)
        #expect(m.current?.url == seen.last)
        #expect(m.toast?.detail == String(localized: "共 \(5) 张"))
    }

    @Test("SL-109：勾了循环，一轮放完重新打乱接着放")
    func loopsIntoNewRound() async throws {
        let settings = T5.settings()
        settings.slideshowLoop = true
        let m = try model(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"], settings: settings)
        m.toggleSlideshow()
        var seen: [URL] = []
        for _ in 0..<3 {
            seen.append(try #require(m.current?.url))
            await waitTiming(m)
            advance(m, by: 3)
        }
        #expect(Set(seen).count == 3)
        #expect(m.slideshow != nil)
        #expect(m.slideshowPosition == 1)
        #expect(m.current?.url != seen.last)
        m.stopSlideshow()
    }

    @Test("SL-110 至 SL-112：← 回到刚放过的，第 1 张再按没反应；→ 先沿放过的；一轮最后一张按 → 没勾循环不动")
    func manualKeys() async throws {
        let m = try model()
        m.toggleSlideshow()
        var played = [try #require(m.current?.url)]
        for _ in 0..<2 {
            await waitTiming(m)
            advance(m, by: 3)
            played.append(try #require(m.current?.url))
        }
        m.previous()
        #expect(m.current?.url == played[1])
        #expect(m.slideshowPosition == 2)
        m.previous()
        #expect(m.current?.url == played[0])
        m.previous()
        #expect(m.current?.url == played[0])
        #expect(m.slideshow != nil)
        m.next()
        m.next()
        #expect(m.current?.url == played[2])
        m.next()
        m.next()
        #expect(m.slideshowPosition == 5)
        let last = m.current
        m.next()   // 一轮最后一张、没勾循环：停在这一张，幻灯片不退出（SL-112）
        #expect(m.current == last)
        #expect(m.slideshow != nil)
        m.settings.slideshowLoop = true
        m.next()
        #expect(m.slideshowPosition == 1)
        #expect(m.current != last)
        m.stopSlideshow()
    }

    @Test("SL-118、SL-119、SL-120：中途勾上从这一张起打乱、重新计时；取消后按列表顺序往后；选择记住")
    func toggleMidway() async throws {
        let suite = T5.suite()
        let m = try model(shuffle: false, settings: AppSettings(defaults: suite.defaults))
        m.select(1)
        m.toggleSlideshow()
        #expect(!m.slideshowShuffling)
        #expect(m.slideshowPosition == 2)
        await waitTiming(m)
        advance(m, by: 2)
        m.toggleSlideshowShuffle()
        #expect(AppSettings(defaults: suite.defaults).slideshowShuffle)
        #expect(m.slideshowShuffling)
        #expect(m.slideshowPosition == 1)
        #expect(m.slideshow?.deck?.current == m.items[1].url)
        #expect(m.slideshow?.timer.deadline() == (m.slideshowRuntime.clock.manual ?? 0) + 3)
        advance(m, by: 3)
        #expect(m.slideshowPosition == 2)
        let here = try #require(m.currentIndex)
        m.toggleSlideshowShuffle()
        #expect(!AppSettings(defaults: suite.defaults).slideshowShuffle)
        #expect(!m.slideshowShuffling)
        #expect(m.slideshowPosition == here + 1)
        if here + 1 < m.items.count {
            await waitTiming(m)
            advance(m, by: 3)
            #expect(m.currentIndex == here + 1)
        }
        m.stopSlideshow()
    }

    @Test("SL-115、SL-116、SL-117、SL-77：删掉的从这一轮去掉、共几张跟着减；撤销回来的排进没放的、当前这一张不变；点缩略图算放过")
    func listChanges() async throws {
        let m = try model()
        m.settings.confirmBeforeDelete = false
        m.toggleSlideshow()
        await waitTiming(m)
        advance(m, by: 3)
        #expect(m.slideshowPosition == 2)
        let doomed = try #require(m.current)
        m.requestDelete()
        #expect(await T5.waitFor { !m.items.contains(doomed) })
        let deck = try #require(m.slideshow?.deck)
        #expect(!deck.played.contains(doomed.url) && !deck.remaining.contains(doomed.url))
        #expect(deck.played.count + deck.remaining.count == 4)
        #expect(deck.current == m.current?.url)   // 跳到的相邻那一张算放过
        let showing = try #require(m.current)
        let position = m.slideshowPosition
        await m.undoLast()
        #expect(await T5.waitFor { m.items.contains { $0.url == doomed.url } })
        // 撤销删除：当前放的这一张不变（SL-77），放回来的没放过，排进还没放的部分（SL-116）
        #expect(m.current == showing && m.slideshow?.showing == showing.url)
        let back = try #require(m.slideshow?.deck)
        #expect(back.current == showing.url && m.slideshowPosition == position)
        #expect(back.played.count + back.remaining.count == 5)
        #expect(back.remaining.contains(doomed.url) && !back.played.contains(doomed.url))
        // 点缩略图跳到还没放的一张
        let target = try #require(m.slideshow?.deck?.remaining.first { $0 != doomed.url })
        let before = m.slideshowPosition
        m.select(try #require(m.items.firstIndex { $0.url == target }))
        #expect(m.slideshow?.deck?.current == target)
        #expect(m.slideshowPosition == before + 1)
        #expect(m.slideshow?.deck?.remaining.contains(target) == false)
        m.stopSlideshow()
    }

    @Test("技术方案 3.4.6：随机时往后那一张不挨着也预加载、不被取消")
    func preloadsUpcoming() async throws {
        let m = try model()
        m.toggleSlideshow()
        let upcoming = try #require(m.slideshow?.deck?.upcoming)
        #expect(m.slideshowPreloadExtra.map(\.url) == (upcoming == m.current?.url ? [] : [upcoming]))
        m.stopSlideshow()
        #expect(m.slideshowPreloadExtra.isEmpty)
    }
}
