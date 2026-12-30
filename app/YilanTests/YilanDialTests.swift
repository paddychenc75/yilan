import AppKit
import Testing
@testable import Yilan

@Suite("相框边宽与署名大小 · YilanDial")
struct YilanDialTests {
    private func point(_ angle: Double, radius: CGFloat = 50) -> CGPoint {
        let radians = angle * .pi / 180
        return CGPoint(x: sin(radians) * radius, y: -cos(radians) * radius)
    }

    @Test("FR3、SG4：逐小步顺、逆时针转完整行程，经过右下象限方向不反转", arguments: [200.0, 150.0])
    func wholeArc(maximum: Double) {
        let range = 40...maximum
        var turn = DialDrag(start: point(-125), value: 100, range: range)
        #expect(turn.value == 40)
        for sign in [1.0, -1.0] {
            for i in 1...1000 {
                let angle = sign * (Double(i) / 4 - 125)
                let previous = turn.value
                turn.move(to: point(angle))
                #expect((turn.value - previous) * sign >= 0)
                #expect(abs(turn.value - (40 + (maximum - 40) * (angle + 125) / 250)) <= 0.50001)
            }
        }
        #expect(turn.value == 40)
    }

    @Test("直接点外圈刻度，空白缺口不跳变；双侧越界后回转无需补行程")
    func rim() {
        var turn = DialDrag(start: point(0), value: 100, range: 40...200)
        #expect(turn.value == 120)
        turn.move(to: point(80))
        turn.move(to: point(153))
        #expect(turn.value == 200)
        turn.move(to: point(148))
        #expect(turn.value == 197)
        var reverse = DialDrag(start: point(0), value: 100, range: 40...150)
        #expect(reverse.value == 95)
        reverse.move(to: point(-80))
        reverse.move(to: point(-160))
        #expect(reverse.value == 40)
        reverse.move(to: point(-155))
        #expect(reverse.value == 42)
        #expect(DialDrag(start: point(175), value: 100, range: 40...150).value == 100)
    }

    @Test("跨过正下方的 ±180° 只走两度；松手再次按住内圈不跳值")
    func seam() {
        var turn = DialDrag(start: point(179), value: 100, range: 40...200)
        turn.move(to: point(-179))
        #expect(turn.value == 101)
        turn.move(to: point(179))
        #expect(turn.value == 100)
        turn = DialDrag(start: point(0, radius: 30), value: turn.value, range: 40...200)
        #expect(turn.value == 100)
        turn.move(to: point(-45, radius: 25))
        #expect(turn.value == 71)
    }

    @Test("盘心附近不跳值，穿心后从新方向重新计量")
    func centerNoise() {
        var turn = DialDrag(start: point(0), value: 100, range: 40...200)
        for p in [CGPoint.zero, point(-130, radius: 3), point(180), point(0)] {
            turn.move(to: p)
            #expect(turn.value == 120)
        }
        turn.move(to: point(25))
        #expect(turn.value == 136)
    }

    @Test("中心起拖向上或右增、向下或左减，超出盘面仍然是直线微调")
    func linear() {
        var turn = DialDrag(start: .zero, value: 100, range: 40...150)
        turn.move(to: CGPoint(x: 5, y: -9))
        #expect(turn.value == 114)
        turn.move(to: CGPoint(x: -10, y: 3))
        #expect(turn.value == 87)
        turn.move(to: CGPoint(x: 90, y: 0))
        #expect(turn.value == 150)
        turn.move(to: CGPoint(x: 90, y: 1))
        #expect(turn.value == 149)
    }

    @Test("机械滚轮按格，连续小增量积满 6 点进一格，保留余量，反向不抵消")
    func wheel() {
        var wheel = DialWheel()
        for delta in [1.0, -1.0, 3.0, -3.0] {
            #expect(wheel.step(delta: delta, precise: false, phase: [], momentum: [], time: 0) == (delta > 0 ? 1 : -1))
        }
        for i in 1...24 {
            let amount = wheel.step(delta: 0.5, precise: true, phase: .changed, momentum: [], time: Double(i) / 60)
            #expect(amount == (i % 12 == 0 ? 1 : 0))
        }
        #expect(wheel.step(delta: 17, precise: true, phase: [], momentum: [], time: 0.5) == 2)
        #expect(wheel.step(delta: 1, precise: true, phase: [], momentum: [], time: 0.6) == 1)
        #expect(wheel.step(delta: 4, precise: true, phase: [], momentum: [], time: 0.7) == 0)
        #expect(wheel.step(delta: -6, precise: true, phase: [], momentum: [], time: 0.8) == -1)
    }

    @Test("触控板离手不续调，惯性、取消、下一手势及停止后均清空余量")
    func wheelEnd() {
        for phase: NSEvent.Phase in [.ended, .cancelled, .began, []] {
            var wheel = DialWheel()
            let t = phase.isEmpty ? 1.0 : 0.1
            #expect(wheel.step(delta: 5, precise: true, phase: .began, momentum: [], time: 0) == 0)
            #expect(wheel.step(delta: 0, precise: true, phase: phase, momentum: [], time: t) == 0)
            #expect(wheel.step(delta: 2, precise: true, phase: .changed, momentum: [], time: t + 0.1) == 0)
            #expect(wheel.step(delta: 30, precise: true, phase: [], momentum: .changed, time: t + 0.2) == 0)
            #expect(wheel.step(delta: 4, precise: true, phase: [], momentum: [], time: t + 0.3) == 0)
        }
    }
}
