import CoreGraphics
import Foundation
import Testing
@testable import Yilan

@Suite("相机 · 共用机身与换片机构")
struct CameraMechanismTests {
    @Test("相机和放映机跨照片、视频和动图连续换片，舞台都不拆")
    @MainActor
    func retainedSurface() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "river.mp4", "gears.gif"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try T5.model(folder)
        defer { m.video.stop() }
        m.setViewMode(.gallery)
        let stills = m.items.indices.filter { m.items[$0].format == .standard }
        let first: Int = try #require(stills.first)
        let last: Int = try #require(stills.last)
        let video: Int = try #require(m.items.firstIndex { $0.format == .video })
        let animation: Int = try #require(m.items.firstIndex { $0.format == .gif })
        for effect in [ViewingEffect.camera, .projector] {
            m.select(first)
            m.chooseViewingEffect(effect)
            m.select(last)
            #expect(m.usesPrintStage)
            m.select(video)
            #expect(m.usesPrintStage && m.presentedViewingEffect == effect)
            m.select(animation)
            #expect(m.usesPrintStage && m.presentedViewingEffect == effect)
        }
    }

    @Test("取景窗对准机身开口，小窗与 4K 画布保持同比例")
    func layout() {
        let screen = CameraMechanism.screen
        let body = CameraMechanism.body
        #expect(screen.midX == 680 && screen.midY == 507)
        #expect(body.contains(screen) && body.contains(CameraMechanism.keys))
        #expect(CameraMechanism.dial.x == CameraMechanism.keys.midX)
        #expect(CameraMechanism.dial.x == CameraMechanism.shutter.midX)
        for size in [CGSize(width: 370, height: 840), CGSize(width: 3840, height: 2160)] {
            let k = CameraMechanism.scale(in: size)
            #expect(k > 0 && body.width * k <= size.width && body.height * k <= size.height)
        }
    }

    @Test("翻页时表盘、数字与柔光快门同时工作，终点无残余暗帘")
    func movement() throws {
        let still = CameraMechanism(previous: 99, next: 100, turn: 0, origin: 0, target: 15, reduced: false)
        let moving = CameraMechanism(previous: 99, next: 100, turn: 0.5, origin: 0, target: 15, reduced: false)
        let end = CameraMechanism(previous: 99, next: 100, turn: 1, origin: 0, target: 15, reduced: false)
        #expect(still.angle == 0 && still.exposure == 0)
        #expect(moving.angle > 0 && moving.angle < 15 && moving.exposure == 1)
        #expect(end.angle == 15 && end.exposure == 0)
        let wheel = CGRect(x: 1318, y: 262, width: 300, height: 300)
        let counter = CGRect(x: 1388, y: 743, width: 160, height: 58)
        for region in [wheel, counter, CameraMechanism.screen] {
            let first = try pixels(still, in: region)
            let middle = try pixels(moving, in: region)
            let last = try pixels(end, in: region)
            #expect(first != middle && middle != last)
            #expect((first == last) == (region == CameraMechanism.screen))
        }
    }

    @Test("减弱动态时数字直接更新，长目录位数不越界")
    func reduced() throws {
        let shot = CameraMechanism(previous: 10_000, next: 9_999, turn: 0.5, origin: 15, target: 0, reduced: true)
        let next = CameraMechanism(previous: 9_999, next: 9_999, turn: 1, origin: 0, target: 0, reduced: true)
        #expect(shot.direction == -1 && shot.exposure == 0 && shot.angle == 0)
        let section = CGRect(x: 1300, y: 0, width: 350, height: 840)
        let first = try pixels(shot, in: section)
        let last = try pixels(next, in: section)
        #expect(first == last)
    }

    private func pixels(_ shot: CameraMechanism, in region: CGRect) throws -> Data {
        let width = Int(region.width), height = Int(region.height)
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: -region.minX, y: -region.minY)
        shot.draw(in: c)
        c.flush()
        let base = try #require(c.data)
        return Data(bytes: base, count: c.bytesPerRow * c.height)
    }
}
