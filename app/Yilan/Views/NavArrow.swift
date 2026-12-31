import AppKit
import SwiftUI

/// 大图两侧的翻页键（第三轮细节第 48–53 条，参数表 pagerSize 至 pagerPeek、pagerWithVideoBar；规格 UI-100 至 UI-109）。
/// 这一层铺满看图那一层，自己不接点击；只有两个键能点。鼠标位置由一块不拦点击的跟踪区报上来。
/// 鼠标在不在键上也按这个位置、按键的圆自己算（技术方案第六部分 7.1 实验 E5）：键先隐藏、再出现以后，
/// SwiftUI 的 onHover 不再来，悬停变亮和“停在键上控制条不淡出”都出不来
struct StagePagers: View {
    struct Pager: Equatable {
        /// 键中心的 x（这一层的坐标）
        var x: CGFloat
        /// 常驻、靠近才出现、跟着视频控制条（StageLayout.pagerModes）
        var mode: PagerMode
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
    /// 视频控制条此刻显示着（跟着控制条的键用它，UI-106）
    var barVisible = true
    /// 平时的控件显示着（RootView.arrowsVisible：自动隐藏控件、全屏时鼠标在动）。跟着控制条的键不看它
    var chromeVisible = true
    /// 鼠标停在跟着控制条的键上 / 离开（BrowserModel.setFloatingBarHold(.pager, _)）
    var onHoldBar: (Bool) -> Void = { _ in }
    let onPrevious: () -> Void
    let onNext: () -> Void

    /// 鼠标靠近哪一侧（淡入立即、淡出等 0.4 秒）
    @State private var hotLeft = false
    @State private var hotRight = false
    /// 鼠标在哪个键的圆里
    @State private var hovered: Zone.Side?
    /// 最近一次鼠标位置（键的显示方式变了、鼠标没动时重新算 hold）
    @State private var lastPoint: CGPoint?
    /// 已经替控制条按住了（.pager）
    @State private var holding = false
    @State private var hideTasks = HideTasks()

    final class HideTasks {
        var left: Task<Void, Never>?
        var right: Task<Void, Never>?
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PointerTracker { point in track(point) }
                .frame(width: size.width, height: size.height)
            NavArrow(isNext: false, enabled: left.enabled, mode: left.mode, near: hotLeft, barVisible: barVisible,
                     chromeVisible: chromeVisible, hovered: hovered == .left, action: onPrevious)
                .position(x: left.x, y: y)
            if let right {
                NavArrow(isNext: true, enabled: right.enabled, mode: right.mode, near: hotRight, barVisible: barVisible,
                         chromeVisible: chromeVisible, hovered: hovered == .right, action: onNext)
                    .position(x: right.x, y: y)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onChange(of: PointerInputs(zone: zone, left: left, right: right, y: y)) { track(lastPoint) }
        .onDisappear { setHolding(false) }
    }

    /// 缩略图栏显隐也会改变有效范围，即使鼠标不动也要重算靠近、悬停和控制条保持。
    struct PointerInputs: Equatable {
        var zone: Zone
        var left: Pager
        var right: Pager?
        var y: CGFloat
    }

    private func track(_ point: CGPoint?) {
        lastPoint = point
        let side = point.flatMap { zone.side(of: $0) }
        set(.left, near: side == .left)
        set(.right, near: side == .right)
        updateHover()
    }

    private func updateHover() {
        let side = lastPoint.flatMap { Self.hoveredSide($0, y: y, left: left, right: right, zone: zone) }
        if side != hovered { hovered = side }
        setHolding(Self.holdsBar(hovered: side, left: left, right: right))
    }

    private func setHolding(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        onHoldBar(on)
    }

    /// 鼠标在哪个键的圆里（直径 44，参数表 pagerSize；圆就是点击范围）。在“靠近”范围外（标题栏、缩略图栏、信息面板上）不算
    nonisolated static func hoveredSide(_ p: CGPoint, y: CGFloat, left: Pager, right: Pager?, zone: Zone) -> Zone.Side? {
        guard p.y >= zone.top, p.y <= zone.bottom, p.x >= 0, p.x <= zone.right else { return nil }
        let r = Look.pagerSize / 2
        if hypot(p.x - left.x, p.y - y) <= r { return .left }
        if let right, hypot(p.x - right.x, p.y - y) <= r { return .right }
        return nil
    }

    /// 鼠标停在跟着控制条的那个键上：控制条和键都不淡出（UI-106“鼠标停在翻页键上也不淡出”）。常驻、靠近才出现的键不管控制条
    nonisolated static func holdsBar(hovered: Zone.Side?, left: Pager, right: Pager?) -> Bool {
        switch hovered {
        case .left: left.mode == .followsBar
        case .right: right?.mode == .followsBar
        case nil: false
        }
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
/// 到头时整键 40% 透明、箭头白 55%、没有阴影、不能点。显不显示看 mode（isShown）；隐藏时不能点，键盘聚焦时照样显示
struct NavArrow: View {
    let isNext: Bool
    let enabled: Bool
    var mode: PagerMode = .always
    var near = false
    var barVisible = true
    var chromeVisible = true
    /// 鼠标在键的圆里（StagePagers 按跟踪区的位置算，不用 onHover，实验 E5）
    var hovered = false
    let action: () -> Void
    @FocusState private var focused: Bool

    /// 显不显示（UI-103、UI-104、UI-106）：常驻的跟平时的控件；靠近才出现的还要鼠标靠近或键盘聚焦；
    /// 跟着视频控制条的只看控制条（同一个动画，floatingBarFade），键盘聚焦时也显示
    nonisolated static func isShown(mode: PagerMode, near: Bool, barVisible: Bool, focused: Bool, chromeVisible: Bool) -> Bool {
        switch mode {
        case .always: chromeVisible
        case .peek: chromeVisible && (near || focused)
        case .followsBar: barVisible || focused
        }
    }

    var body: some View {
        let shown = Self.isShown(mode: mode, near: near, barVisible: barVisible, focused: focused, chromeVisible: chromeVisible)
        Button(action: action) {
            Image(systemName: isNext ? "chevron.right" : "chevron.left")
                .font(.system(size: Look.pagerSymbolPointSize, weight: .medium))
                .frame(width: Look.pagerArrowSize, height: Look.pagerArrowSize)
                .offset(x: isNext ? Look.pagerArrowNudge : -Look.pagerArrowNudge)
                .frame(width: Look.pagerSize, height: Look.pagerSize)
                .contentShape(Circle())
        }
        .buttonStyle(PagerButtonStyle(hovered: hovered && shown))
        .disabled(!enabled)
        .focused($focused)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown && enabled)
        .animation(.easeOut(duration: Look.pagerFadeIn), value: focused)
        // 括号里写“上一个 / 下一个”现在的键（KC-165、v0.8 8.37 KO-17），默认 ← →；附带的 ↑ ↓ 不写
        .help(isNext ? Shortcuts.help(String(localized: "下一个"), .goNext) : Shortcuts.help(String(localized: "上一个"), .goPrevious))
        .accessibilityLabel(isNext ? String(localized: "下一个") : String(localized: "上一个"))
    }
}

/// 翻页键的外形（参数表 pagerGlass、pagerHover、pagerPress、pagerDisabled）
struct PagerButtonStyle: ButtonStyle {
    let hovered: Bool
    @Environment(\.isEnabled) private var enabled
    @ViewerReduceMotion private var reduced

    static func scale(for state: YilanControlState, reduced: Bool) -> CGFloat {
        state == .pressed && !reduced ? Look.pagerPressScale : 1
    }

    func makeBody(configuration: Configuration) -> some View {
        let state = YilanControlState(enabled: enabled, pressed: configuration.isPressed,
                                      selected: false, hovering: hovered)
        let fill = state == .pressed ? Look.pagerPress : state == .hovered ? Look.pagerHover : Look.pagerGlass
        let arrow = state == .disabled ? Look.pagerArrowDisabled : state == .idle ? Look.pagerArrow : Look.pagerArrowHover
        return configuration.label
            .foregroundStyle(arrow)
            .background(Circle().fill(fill.gradient).background(Circle().fill(fill.base)))
            .regularGlass(Circle())
            .lookGlassRim(Circle())
            .modifier(PagerShadow(on: enabled))
            .opacity(enabled ? 1 : Look.pagerDisabledOpacity)
            .scaleEffect(Self.scale(for: state, reduced: reduced))
            .animation(reduced || !enabled ? nil : Look.pagerPressCurve, value: state == .pressed)
            .animation(reduced || !enabled ? nil : .easeOut(duration: Look.pagerFadeIn), value: hovered)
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

    /// 跟踪区按自己的 bounds 明确给出，不用 .inVisibleRect：放在 SwiftUI 里、这一层从边栏右边开始时，
    /// 这块视图的 visibleRect 实测是 (-232, 0, 984, 700) 这种不落在自己 bounds 里的值（这一层的 bounds 是 0–752），
    /// 交给系统按“可见部分”算跟踪区靠不住；而且 SwiftUI 建好、改大小以后系统不一定调 updateTrackingAreas
    /// （实测改窗口大小后这块视图一个跟踪区都没有）。所以进窗口、改大小、系统要求更新时都按 bounds 重建一次
    final class TrackerView: NSView {
        var onMove: ((CGPoint?) -> Void)?

        /// 跟踪鼠标进出和移动；只在一览是当前程序时
        nonisolated static let trackingOptions: NSTrackingArea.Options = [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp]

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            rebuildTrackingArea()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            rebuildTrackingArea()
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            rebuildTrackingArea()
        }

        /// 只留一个跟踪区，正好盖住整块（左上角为原点，0 到宽、0 到高）
        func rebuildTrackingArea() {
            for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
            guard bounds.width > 0, bounds.height > 0 else { return }
            addTrackingArea(NSTrackingArea(rect: bounds, options: Self.trackingOptions, owner: self, userInfo: nil))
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
