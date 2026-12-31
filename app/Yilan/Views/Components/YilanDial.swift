import AppKit
import SwiftUI

/// 整数百分比旋钮。外沿刻度可点选，盘面可转，中心可直线微调。
struct YilanDial: View {
    private let label: String
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    init(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>) {
        self.label = label
        _value = value
        self.range = range
    }

    var body: some View {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? (range.clamp(value) - range.lowerBound) / span : 0
        let percent = "\(Int(range.clamp(value).rounded()))%"
        VStack(spacing: 2) {
            ZStack {
                ForEach(0...50, id: \.self) { i in
                    Capsule().fill(i <= Int(fraction * 50) ? YilanColor.control : Color.white.opacity(0.38))
                        .frame(width: 1.2, height: i % 5 == 0 ? 8 : 4)
                        .offset(y: -54).rotationEffect(.degrees(Double(i) * 5 - DialDrag.sweep / 2))
                }
                Circle().fill(.linearGradient(colors: [Color(white: 0.32), Color(white: 0.105)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1.5) }
                    .frame(width: 91, height: 91).shadow(color: .black.opacity(0.86), radius: 5, y: 4)
                Capsule().fill(YilanColor.control).frame(width: 2, height: 8)
                    .offset(y: -36).rotationEffect(.degrees((fraction - 0.5) * DialDrag.sweep))
                Text(verbatim: percent).font(.system(size: 14)).monospacedDigit()
            }
            .frame(width: 116, height: 110)
            .overlay { DialPointer(value: $value, range: range) { focused = true } }
            .contentShape(Circle())
            .focusable()
            .focused($focused)
            .onKeyPress(.leftArrow) { adjust(-1) }
            .onKeyPress(.rightArrow) { adjust(1) }
            .onKeyPress(.upArrow) { adjust(1) }
            .onKeyPress(.downArrow) { adjust(-1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(verbatim: percent))
            .accessibilityAdjustableAction { direction in
                _ = adjust(direction == .increment ? 1 : -1)
            }
            Text(verbatim: label).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }

    private func adjust(_ step: Double) -> KeyPress.Result {
        guard enabled else { return .ignored }
        let next = range.clamp(value.rounded() + step)
        if next != value { value = next }
        return .handled
    }
}

private extension ClosedRange where Bound == Double {
    func clamp(_ value: Double) -> Double { Swift.min(upperBound, Swift.max(lowerBound, value)) }
}

/// 以盘心为原点，向下为正。按下时确定是直线还是转动，穿过中心不会切换模式。
struct DialDrag {
    static let sweep = 250.0
    private let range: ClosedRange<Double>
    private let linear: Bool
    private var previous: CGPoint
    private var position: Double

    var value: Double { range.clamp(position.rounded()) }

    init(start: CGPoint, value: Double, range: ClosedRange<Double>) {
        self.range = range
        previous = start
        let radius = hypot(start.x, start.y)
        linear = radius < 20
        let angle = atan2(start.x, -start.y) * 180 / .pi
        // 点刻度可直接定位。底部没有刻度，不在缺口两边跳到相反的极值。
        if radius >= 38, abs(angle) <= Self.sweep / 2 {
            position = range.lowerBound + (range.upperBound - range.lowerBound) * (0.5 + angle / Self.sweep)
        } else {
            position = range.clamp(value)
        }
    }

    mutating func move(to point: CGPoint) {
        let p = previous
        previous = point
        let dx = point.x - p.x, dy = point.y - p.y
        let delta: Double
        if linear {
            delta = dx - dy
        } else {
            // 取相邻向量间的有符号短弧，越过 ±180° 仍连续。略过盘心及穿心的一步。
            let cross = p.x * point.y - p.y * point.x
            let dot = p.x * point.x + p.y * point.y
            guard hypot(p.x, p.y) >= 12, hypot(point.x, point.y) >= 12,
                  dot >= 0 || abs(cross) >= 12 * hypot(dx, dy) else { return }
            let degrees = atan2(cross, dot) * 180 / .pi
            delta = degrees / Self.sweep * (range.upperBound - range.lowerBound)
        }
        // 只累加可用行程，碰到边界后回转立刻生效。写回时才取整。
        position = range.clamp(position + delta)
    }
}

struct DialWheel {
    private var remainder = 0.0
    private var lastTime = 0.0

    /// 机械滚轮一格 1%，触控板及平滑滚轮每 6 点 1%，忽略离手后的惯性。
    mutating func step(delta: Double, precise: Bool, phase: NSEvent.Phase,
                       momentum: NSEvent.Phase, time: TimeInterval) -> Double {
        defer { lastTime = time }
        if !momentum.isEmpty || !phase.intersection([.ended, .cancelled]).isEmpty {
            remainder = 0
            return 0
        }
        if !precise || phase.contains(.began) || time - lastTime > 0.4 || remainder * delta < 0 {
            remainder = 0
        }
        guard delta != 0 else { return 0 }
        guard precise else { return delta > 0 ? 1 : -1 }
        remainder += delta
        let amount = (remainder / 6).rounded(.towardZero)
        remainder -= amount * 6
        return amount
    }
}

/// 仅处理 AppKit 送到本旋钮的事件，不注册窗口监听，不改变外围滚动区的位置。
private struct DialPointer: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let focus: () -> Void

    func makeNSView(context: Context) -> Input { Input() }

    func updateNSView(_ view: Input, context: Context) {
        view.control = context.environment.isEnabled ? self : nil
    }

    final class Input: NSView {
        var control: DialPointer? {
            didSet {
                if control?.range != oldValue?.range {
                    drag = nil
                    wheel = DialWheel()
                }
            }
        }
        private var drag: DialDrag?
        private var wheel = DialWheel()
        override var isFlipped: Bool { true }

        private func offset(_ point: NSPoint) -> CGPoint {
            CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY)
        }

        private func contains(_ point: NSPoint) -> Bool {
            let p = offset(point)
            return visibleRect.contains(point) && hypot(p.x, p.y) <= min(bounds.width, bounds.height) / 2
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard control != nil, let superview, !isHiddenOrHasHiddenAncestor,
                  contains(convert(point, from: superview)) else { return nil }
            return self
        }

        private func active(_ event: NSEvent) -> DialPointer? {
            guard let window, event.window === window, window.isKeyWindow, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor else { return nil }
            return control
        }

        override func mouseDown(with event: NSEvent) {
            guard let control = active(event) else { return }
            control.focus()
            wheel = DialWheel()
            if event.clickCount == 2 {
                drag = nil
                control.value = control.range.clamp(100)
                return
            }
            let start = offset(convert(event.locationInWindow, from: nil))
            let turn = DialDrag(start: start, value: control.value, range: control.range)
            drag = turn
            if turn.value != control.value { control.value = turn.value }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let control = active(event), var turn = drag else { drag = nil; return }
            turn.move(to: offset(convert(event.locationInWindow, from: nil)))
            drag = turn
            if turn.value != control.value { control.value = turn.value }
        }

        override func mouseUp(with event: NSEvent) { drag = nil }

        override func scrollWheel(with event: NSEvent) {
            guard let control = active(event), contains(convert(event.locationInWindow, from: nil)),
                  abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) else {
                wheel = DialWheel()
                super.scrollWheel(with: event)
                return
            }
            guard drag == nil else { return }
            let step = wheel.step(delta: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas,
                                  phase: event.phase, momentum: event.momentumPhase, time: event.timestamp)
            guard step != 0 else { return }
            let next = control.range.clamp(control.value.rounded() + step)
            if next != control.value { control.value = next }
        }
    }
}
