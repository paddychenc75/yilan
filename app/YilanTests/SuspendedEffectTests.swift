import Foundation
import Testing
@testable import Yilan

@Suite("悬影 · 挂片、镜头轨迹和中断")
@MainActor
struct SuspendedEffectTests {
    @Test("VA2-06 原散页偏好原位接入悬影，中心画幅和吊夹与 1072 一致")
    func layout() {
        #expect(ViewingEffect(rawValue: 1) == .paper)
        #expect(ViewingEffect.paper.title == String(localized: "悬影"))
        let layout = SuspendedLayout(size: CGSize(width: 1152, height: 720))
        let front = layout.pose(0)
        #expect(front.offset == .zero && front.scale == 1 && front.angle == 0 && front.roll == 0)
        #expect(front.blur == 0 && front.shade == 0)
        #expect(abs(layout.frame.width - 656.64) < 0.01)
        #expect(abs(layout.frame.height - 452.85) < 0.01)
        #expect(abs(layout.photoRect.width - 635.6) < 0.1)
        #expect(abs(layout.clipWidth - 10.37) < 0.01)
        #expect(layout.pose(-1).offset.x < 0 && layout.pose(1).offset.x > 0)
        #expect(layout.pose(-1).scale > layout.pose(-2).scale)
        #expect(layout.pose(1).scale > layout.pose(2).scale)
        #expect(layout.pose(-0.5).scale > 1 && layout.pose(0.5).scale < 1)
        for size in [CGSize(width: 360, height: 720), CGSize(width: 1920, height: 540)] {
            let mount = SuspendedLayout(size: size)
            #expect(mount.frame.width < size.width && mount.frame.height < size.height)
            #expect(CGRect(origin: .zero, size: mount.frame).contains(mount.photoRect))
        }
    }

    @Test("VA6-20 自动穿行 1.2 秒，手动中断从当前位置返回，减弱动态直接落位")
    func interrupt() throws {
        let start = ContinuousClock.now
        let first = try #require(SuspendedFlight(from: 0, to: 1, automatic: true, reduced: false, now: start))
        let halfway = start.advanced(by: .milliseconds(600))
        #expect(first.position(at: start) == 0)
        #expect(abs(first.position(at: halfway) - 0.5) < 0.0001)
        #expect(first.position(at: start.advanced(by: .milliseconds(1200))) == 1)
        let reverse = try #require(SuspendedFlight(from: first.position(at: halfway), to: 0,
                                                   automatic: false, reduced: false, now: halfway))
        #expect(reverse.position(at: halfway) == first.position(at: halfway))
        #expect(reverse.position(at: halfway.advanced(by: .milliseconds(500))) == 0)
        #expect(SuspendedFlight(from: 0, to: 1, automatic: true, reduced: true) == nil)
    }

    @Test("VA2-18 单张、双张与短循环按当前队列挂片，不镜像复制自己", arguments: [1, 2, 3, 4, 5])
    func shortRoll(count: Int) throws {
        let names = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg", "river.mp4"]
        let folder = try MetaFixtures.copy(Array(names.prefix(count)))
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder)
        m.setViewMode(.gallery)
        m.settings.wrapAround = true
        m.chooseViewingEffect(.paper)
        m.select(0)
        defer { m.video.stop() }
        for step in [1, 1, -1, 1, -1, -1] {
            let cards = m.suspendedPrints
            #expect(cards.count == count && Set(cards.map(\.item)).count == count)
            #expect(cards.first { $0.side == 0 }?.item == m.current)
            #expect(cards.allSatisfy { abs($0.side) <= 2 })
            let target = m.effectNeighbor(step) ?? m.current
            m.step(step)
            #expect(m.current == target)
        }
    }
}
