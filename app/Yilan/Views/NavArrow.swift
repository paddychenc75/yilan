import AppKit
import SwiftUI

/// 大图两侧的翻页键（第三轮细节第 48–53 条，参数表 pagerSize 至 pagerPeek；取代规格 UI-57 的“平时没有底”）。
/// 这一层铺满看图那一层，自己不接点击；只有两个键能点。鼠标位置由一块不拦点击的跟踪区报上来
struct StagePagers: View {
    struct Pager: Equatable {
        /// 键中心的 x（这一层的坐标）
        var x: CGFloat
        /// 照片外留白够，常驻；否则靠近才出现
        var rests: Bool
        /// 能翻（到头时为假：40% 透明、不能点）
        var enabled: Bool
    }

    /// 算“靠近”的范围：标题栏下面、缩略图栏上面；右边那条线是信息面板左边或窗口右边
    struct Zone: Equatable {
        var top: CGFloat
        var bottom: CGFloat
        var right: CGFloat

        enum Side { case left, right }

        /// 鼠标在这一层的位置（左上角为原点）落在哪一侧 80 点内
        func side(of p: CGPoint) -> Side? {
            guard p.y >= top, p.y <= bottom, p.x >= 0, p.x <= right else { return nil }
            if p.x < Look.pagerPeekZone { return .left }
            if right - p.x < Look.pagerPeekZone { return .right }
            return nil
        }
    }

    let size: CGSize
    let y: CGFloat
    let left: Pager
    let right: Pager?
    let zone: Zone
    let onPrevious: () -> Void
    let onNext: () -> Void

    /// 鼠标靠近哪一侧（淡入立即、淡出等 0.4 秒）
    @State private var hotLeft = false
    @State private var hotRight = false
    @State private var hideTasks = HideTasks()

    final class HideTasks {
        var left: Task<Void, Never>?
        var right: Task<Void, Never>?
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PointerTracker { point in track(point) }
                .frame(width: size.width, height: size.height)
            NavArrow(isNext: false, enabled: left.enabled, rests: left.rests, near: hotLeft, action: onPrevious)
                .position(x: left.x, y: y)
            if let right {
                NavArrow(isNext: true, enabled: right.enabled, rests: right.rests, near: hotRight, action: onNext)
                    .position(x: right.x, y: y)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func track(_ point: CGPoint?) {
        let side = point.flatMap { zone.side(of: $0) }
        set(.left, near: side == .left)
        set(.right, near: side == .right)
    }

    private func set(_ side: Zone.Side, near: Bool) {
        let isHot = side == .left ? hotLeft : hotRight
        if near {
            if side == .left { hideTasks.left?.cancel(); hideTasks.left = nil } else { hideTasks.right?.cancel(); hideTasks.right = nil }
            guard !isHot else { return }
            withAnimation(.easeOut(duration: Look.pagerFadeIn)) {
                if side == .left { hotLeft = true } else { hotRight = true }
            }
            return
        }
        guard isHot, (side == .left ? hideTasks.left : hideTasks.right) == nil else { return }
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Look.pagerFadeOutDelay))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: Look.pagerFadeOut)) {
                if side == .left { hotLeft = false } else { hotRight = false }
            }
            if side == .left { hideTasks.left = nil } else { hideTasks.right = nil }
        }
        if side == .left { hideTasks.left = task } else { hideTasks.right = task }
    }
}

/// 一个翻页键：直径 44 的圆形液态玻璃，箭头 20 点白 90%。悬停底变亮、箭头白 100%；按下缩到 0.92 再回弹；
/// 到头时整键 40% 透明、箭头白 55%、没有阴影、不能点。rests 为假时平时完全隐藏（不能点），near 或键盘聚焦时淡入
struct NavArrow: View {
    let isNext: Bool
    let enabled: Bool
    var rests = true
    var near = false
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let shown = rests || near || focused
        Button(action: action) {
            Image(systemName: isNext ? "chevron.right" : "chevron.left")
                .font(.system(size: 17, weight: .medium))
                .offset(x: isNext ? Look.pagerArrowNudge : -Look.pagerArrowNudge)
                .frame(width: Look.pagerSize, height: Look.pagerSize)
                .contentShape(Circle())
        }
        .buttonStyle(PagerButtonStyle(enabled: enabled))
        .focused($focused)
        .opacity(shown ? (enabled ? 1 : Look.pagerDisabledOpacity) : 0)
        .allowsHitTesting(shown && enabled)
        .animation(.easeOut(duration: Look.pagerFadeIn), value: focused)
        .help(isNext ? String(localized: "下一个（→ ↓）") : String(localized: "上一个（← ↑）"))
        .accessibilityLabel(isNext ? String(localized: "下一个") : String(localized: "上一个"))
    }
}

/// 翻页键的外形（参数表 pagerGlass、pagerHover、pagerPress、pagerDisabled）
private struct PagerButtonStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        PagerFace(label: configuration.label, pressed: configuration.isPressed, enabled: enabled)
    }
}

private struct PagerFace<Label: View>: View {
    let label: Label
    let pressed: Bool
    let enabled: Bool
    @State private var hovering = false

    var body: some View {
        let fill = !enabled ? Look.pagerGlass : pressed ? Look.pagerPress : hovering ? Look.pagerHover : Look.pagerGlass
        label
            .foregroundStyle(!enabled ? Look.pagerArrowDisabled : hovering || pressed ? Look.pagerArrowHover : Look.pagerArrow)
            .background(Circle().fill(fill.gradient).background(Circle().fill(fill.base)))
            .regularGlass(Circle())
            .lookGlassRim(Circle())
            .modifier(PagerShadow(on: enabled))
            .scaleEffect(pressed && enabled ? Look.pagerPressScale : 1)
            .animation(Look.pagerPressCurve, value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// 到头时没有阴影
private struct PagerShadow: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.lookShadow(Look.shadowBar, in: Circle()) } else { content }
    }
}

/// 报鼠标在这块里的位置（左上角为原点，离开时 nil）。自己不接点击（hitTest 返回 nil），点击照常落到下面的大图
struct PointerTracker: NSViewRepresentable {
    let onMove: (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackerView {
        let view = TrackerView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ view: TrackerView, context: Context) {
        view.onMove = onMove
    }

    final class TrackerView: NSView {
        var onMove: ((CGPoint?) -> Void)?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseMoved(with event: NSEvent) { report(event) }
        override func mouseEntered(with event: NSEvent) { report(event) }
        override func mouseDragged(with event: NSEvent) { report(event) }
        override func mouseExited(with event: NSEvent) { onMove?(nil) }

        private func report(_ event: NSEvent) {
            onMove?(convert(event.locationInWindow, from: nil))
        }
    }
}
