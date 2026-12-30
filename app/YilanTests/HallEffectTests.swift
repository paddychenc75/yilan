import CoreGraphics
import Foundation
import Testing
@testable import Yilan

@Suite("环幕 · 连翻、异步解码与展墙适配")
@MainActor
struct HallEffectTests {
    private func bitmap(width: Int = 48, height: Int = 32) throws -> CGImage {
        try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                               bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    }

    @Test("VA2-05 换片先接上邻片，后台解码替换时不重建展位、不丢退到侧面的旧图")
    func deferredDecode() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder)
        m.setViewMode(.gallery)
        m.settings.wrapAround = false
        m.chooseViewingEffect(.hall)
        m.select(0)
        let first = try bitmap()
        let second = try bitmap(width: 16, height: 36)
        let decoded = try bitmap(width: 64, height: 144)
        var roll = PrintRoll().updating(slots: m.effectPrints, direction: 1, image: first, rotation: 0) { _ in nil }
        let target = try #require(roll.cards.first { $0.side == 1 })
        m.next()
        #expect(m.usesPrintStage)
        // 当前目标尚无任何像素时，整面展墙保持，不能切回铺满的底图。
        let waiting = roll.updating(slots: m.effectPrints, direction: 1, image: nil, rotation: 0) { _ in nil }
        #expect(waiting == roll)
        roll.install(second, for: target.item)
        let moving = roll.updating(slots: m.effectPrints, direction: 1, image: nil, rotation: 0) { _ in nil }
        #expect(moving.front?.id == target.id)
        #expect(moving.front?.image === second)
        let outgoing = try #require(moving.cards.first { $0.side == -1 })
        #expect(outgoing.id == roll.front?.id && outgoing.image === first)
        var clear = moving.updating(slots: m.effectPrints, direction: 1, image: decoded, rotation: 1) { _ in nil }
        clear.install(second, for: target.item)
        #expect(clear.front?.id == moving.front?.id)
        #expect(clear.front?.image === decoded && clear.front?.rotation == 1)
    }

    @Test("VA2-18 两张、三张循环连翻和反向时命中正确展位，另一侧不穿过中央", arguments: [2, 3])
    func wrappedRail(count: Int) throws {
        let files = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"]
        let folder = try MetaFixtures.copy(Array(files.prefix(count)))
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder)
        m.setViewMode(.gallery)
        m.settings.wrapAround = true
        m.select(0)
        let preview = try bitmap()
        var roll = PrintRoll().updating(slots: m.effectPrints, direction: 1, image: preview, rotation: 0) { _ in preview }
        for direction in [1, 1, 1, -1, 1, -1, -1, -1] {
            let entering = try #require(roll.cards.first { $0.side == direction })
            let leaving = try #require(roll.cards.first { $0.side == -direction })
            m.step(direction)
            let next = roll.updating(slots: m.effectPrints, direction: m.browseDirection,
                                     image: nil, rotation: 0) { _ in preview }
            #expect(next.front?.item == m.current && next.front?.id == entering.id)
            #expect(next.cards.first { $0.side == -direction }?.id == roll.front?.id)
            #expect(!next.cards.contains { $0.id == leaving.id })
            #expect(Set(next.cards.map(\.id)).count == 3)
            roll = next
        }
    }

    @Test("只有一张不复制两翼，切到动图和原图及时释放环幕，视频继续使用环幕")
    func mediaGates() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "gears.gif", "river.mp4"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder)
        defer { m.video.stop() }
        m.setViewMode(.gallery)
        let still: Int = try #require(m.items.firstIndex { $0.format == .standard })
        let animation: Int = try #require(m.items.firstIndex { $0.format == .gif })
        let video: Int = try #require(m.items.firstIndex { $0.format == .video })
        m.select(still)
        m.chooseViewingEffect(.hall)
        #expect(m.usesPrintStage)
        let only = m.effectPrints.filter { $0.side == 0 }
        let roll = PrintRoll().updating(slots: only, direction: 1, image: try bitmap(), rotation: 0) { _ in nil }
        #expect(roll.cards.count == 1 && roll.front?.item == m.current)
        m.chooseViewingEffect(.plain)
        #expect(!m.usesPrintStage)
        m.chooseViewingEffect(.hall)
        m.select(animation)
        #expect(!m.usesPrintStage)
        m.select(video)
        #expect(m.usesPrintStage && m.presentedViewingEffect == .hall)
    }

    @Test("宽窗、窄窗和放映比例下，纵横混排的原图不裁切，侧面相框留在墙内")
    func geometry() throws {
        let frames = [CGSize(width: 420, height: 600), CGSize(width: 900, height: 600),
                      CGSize(width: 1920, height: 1080), CGSize(width: 2400, height: 500)]
        for size in frames {
            let wall = HallLayout(size: size)
            let front = wall.pose(0)
            #expect(front.offset == .zero && front.angle == 0 && front.scale == 1 && front.shade == 0)
            let right = wall.pose(1)
            let left = wall.pose(-1)
            #expect(right.offset.x == -left.offset.x && right.angle == -left.angle)
            let radians = abs(right.angle) * .pi / 180
            let half = wall.frame.width * right.scale / 2
            let denominator = 1 - half * sin(radians) / right.depth
            let near = half * cos(radians) / denominator
            #expect(right.offset.x + near <= size.width / 2)
            #expect(right.offset.y + wall.frame.height * right.scale / denominator / 2 <= size.height / 2)
            for turns in 0...3 {
                let photo = EffectPhoto(image: try bitmap(width: 16, height: 48), rotation: turns)
                let fit = photo.printSize(wall.frame)
                #expect(fit.width <= wall.frame.width + 0.001 && fit.height <= wall.frame.height + 0.001)
                let ratio: CGFloat = turns.isMultiple(of: 2) ? 1 / 3 : 3
                #expect(abs(fit.width / fit.height - ratio) < 0.001)
            }
        }
    }
}
