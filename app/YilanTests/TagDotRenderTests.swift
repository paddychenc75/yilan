import AppKit
import Testing
@testable import Yilan

/// 右键菜单色点上的勾：画出来必须是正的（低点在下方偏左），不能上下颠倒
@Suite("色点上的勾的方向")
@MainActor
struct TagDotRenderTests {
    @Test("已有的色点：勾的最低点在圆心下方、偏左")
    func checkmarkIsUpright() throws {
        let button = TagDotButton(state: TagDotState(color: .green, mark: .all, enabled: true, name: "绿色"), onHover: { _ in })
        button.frame = NSRect(x: 0, y: 0, width: 20, height: 20)
        let rep = try #require(button.bitmapImageRepForCachingDisplay(in: button.bounds))
        button.cacheDisplay(in: button.bounds, to: rep)
        // 找出深色（勾）的像素；位图的第 0 行在最上面
        var dark: [(x: Int, y: Int)] = []
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.alphaComponent > 0.5, c.redComponent + c.greenComponent + c.blueComponent < 1.0 { dark.append((x, y)) }
            }
        }
        #expect(dark.count > 8)
        let midX = Double(rep.pixelsWide) / 2, midY = Double(rep.pixelsHigh) / 2
        // 勾的顶点（最低的深色像素）在下半部、偏左
        let lowest = try #require(dark.max { $0.y < $1.y })
        #expect(Double(lowest.y) > midY)
        #expect(Double(lowest.x) < midX)
        // 最高的深色像素是右边那一长划的末端：在上半部、偏右
        let highest = try #require(dark.min { $0.y < $1.y })
        #expect(Double(highest.y) < midY)
        #expect(Double(highest.x) > midX)
    }
}
