import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor
@Suite("MO2-04 叠片入场")
struct WelcomeMotionTests {
    @Test("光束沿中间折线按弧长行进，不沿封口折回")
    func light() {
        #expect(WelcomeSheets.light(at: 0) == CGPoint(x: -10, y: 683))
        #expect(WelcomeSheets.light(at: 1) == CGPoint(x: 1010, y: 344))
        let frame = WelcomeMotion(time: 0.67)
        let point = WelcomeSheets.light(at: frame.travel)
        #expect(abs(point.x - 516.5) < 3)
        #expect(abs(point.y - 612.8) < 3)
        #expect(frame.intensity == 1)
    }

    @Test("首帧两片错开，尾帧只有系统图标，光束和位移归零")
    func timing() {
        let start = WelcomeMotion(time: 0)
        #expect(start.drawingOpacity == 1 && start.iconOpacity == 0 && start.intensity == 0)
        #expect(start.shear(front: false) > start.shear(front: true))
        #expect(start.lift(0) > start.lift(1) && start.lift(1) > start.lift(2))
        for time in [1.25, 4.0] {
            let end = WelcomeMotion(time: time)
            #expect(end.drawingOpacity == 0 && end.iconOpacity == 1 && end.intensity == 0)
            #expect((0...2).allSatisfy { end.lift($0) == 0 })
        }
    }

    @Test("展开与落定的可见轮廓保持在相同尺寸", arguments: [72, 102])
    func icon(size: Int) throws {
        for time in [0.0, 0.35, 1.25] {
            let renderer = ImageRenderer(content: WelcomeMark(time: time, size: CGFloat(size)))
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            #expect(image.width == size * 2 && image.height == size * 2)
            let pixels = NSBitmapImageRep(cgImage: image)
            for x in [5, size, 2 * size - 6] {
                let color = try #require(pixels.colorAt(x: x, y: size))
                #expect(color.alphaComponent > 0.9)
            }
        }
    }
}
