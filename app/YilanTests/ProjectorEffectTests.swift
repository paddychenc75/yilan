import CoreGraphics
import Foundation
import Testing
@testable import Yilan

@Suite("放映机 · 片门与过片")
struct ProjectorEffectTests {
    @Test("先收光再牵引，停片后重新合焦，整段只前进一次")
    func shutterAndFocus() {
        let start = ProjectorPass(elapsed: 0)
        #expect(start.pull == 0 && start.shutter == 0)
        let dim = ProjectorPass(elapsed: 0.08)
        #expect(dim.pull == 0 && dim.shutter > 0.3)
        let peak = ProjectorPass(elapsed: 0.648 * 0.32)
        #expect(abs(peak.shutter - 0.68) < 0.001)
        #expect(peak.pull > 0 && peak.pull < 1)
        let stop = ProjectorPass(elapsed: 0.365)
        #expect(stop.pull == 1 && stop.blur > 0 && stop.exposure < 1)
        let end = ProjectorPass(elapsed: ProjectorPass.duration)
        #expect(end.pull == 1 && end.shutter == 0)
        #expect(end.blur < 0.001 && end.exposure > 0.999)
        var previous = start
        for i in 1...100 {
            let pass = ProjectorPass(elapsed: Double(i) * 0.01)
            #expect(pass.pull >= previous.pull && pass.pull <= 1)
            #expect(pass.blur <= previous.blur && pass.blur >= 0)
            #expect(pass.exposure >= previous.exposure && pass.exposure <= 1)
            previous = pass
        }
    }

    @Test("片门固定 3:2，不随照片比例变，窄窗保留齿孔")
    func filmBounds() {
        for size in [CGSize(width: 1280, height: 720), CGSize(width: 296, height: 720),
                     CGSize(width: 710, height: 126), CGSize(width: 3840, height: 2160)] {
            let layout = ProjectorLayout(size: size)
            let gate = layout.gate
            #expect(gate.width + 2 * layout.rim <= size.width)
            #expect(gate.height + 2 * layout.lip <= size.height)
            #expect(abs(gate.width / gate.height - 3 / 2) < 0.0001)
        }
    }

    @Test("余边从画面边缘镜像接出，铺满画框，交界处不压暗，极窄画面也不留空")
    func haze() {
        let frame = CGSize(width: 1500, height: 1000)
        let full = CGRect(x: 0, y: 0, width: EffectHaze.side, height: EffectHaze.side)
            .insetBy(dx: -EffectHaze.margin, dy: -EffectHaze.margin)
        for fit in [CGSize(width: 667, height: 1000), CGSize(width: 10, height: 1000), CGSize(width: 1500, height: 600)] {
            let tiles = EffectHaze.tiles(fit, in: frame)
            let cover = tiles.reduce(CGRect.null) { $0.union($1.rect) }
            #expect(tiles.count == 9 && cover.contains(full))
            let across = EffectHaze.isHorizontal(fit, in: frame)
            #expect(across == (fit.width < frame.width))
            // 中间一块是原画面，紧邻的一块以交界为轴翻转。
            let center = tiles[4], beside = across ? tiles[3] : tiles[1]
            #expect(!center.flipX && !center.flipY)
            #expect(beside.flipX == across && beside.flipY == !across)
            #expect(abs(across ? beside.rect.maxX - center.rect.minX : beside.rect.maxY - center.rect.minY) < 0.51)
            for stops in [EffectHaze.seam(fit, in: frame), EffectHaze.shade(fit, in: frame)] {
                #expect(zip(stops, stops.dropFirst()).allSatisfy { $0.at <= $1.at })
                #expect(stops.allSatisfy { (0...1).contains($0.at) && (0...1).contains($0.alpha) })
            }
            #expect(EffectHaze.seam(fit, in: frame)[1].alpha == 1 && EffectHaze.shade(fit, in: frame)[1].alpha == 0)
        }
    }

    @Test("VX2-02：短片过片后继续回焦，减弱动态无机械过片，倒拖帧不变")
    func movieSequence() throws {
        let photos = try ["aurora.jpg", "IMG_2052.jpg"].map { name in
            MoviePhoto(item: try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent(name)),
                       month: "", rotation: 0)
        }
        func renderer(reduced: Bool) -> MovieRenderer {
            MovieRenderer(plan: MoviePlan(photos: photos, interval: 2, width: 640, height: 360,
                                           effect: .projector, reduceMotion: reduced, caption: "",
                                           showMonth: false, score: nil, volume: 0))
        }
        func frame(_ renderer: MovieRenderer, at i: Int) throws -> Data {
            let image = try renderer.image(frame: i)
            let pixels = try #require(image.dataProvider?.data)
            return pixels as Data
        }
        let normal = renderer(reduced: false)
        let pull = try frame(normal, at: 66)
        let focus = try frame(normal, at: 72)
        let still = try frame(normal, at: 83)
        #expect(pull != focus && focus != still)
        let seek = try frame(normal, at: 66)
        #expect(pull == seek)
        let reduced = try frame(renderer(reduced: true), at: 72)
        #expect(reduced == still)
    }
}
