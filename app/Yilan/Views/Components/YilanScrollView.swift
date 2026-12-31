import AppKit
import SwiftUI

/// 只裁剪系统绘制的纵向滑块和槽，贴着外侧画。原来的布局、命中范围、指针跟踪和覆盖式淡出都由 AppKit 管理。
final class YilanVerticalScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    private static let normalWidth: CGFloat = 3
    private static let activeWidth: CGFloat = 5
    private var hovering = false
    private var dragging = false
    private lazy var hoverArea = NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect, .enabledDuringMouseDrag],
        owner: self
    )

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hovering = false
        let center = NSWorkspace.shared.notificationCenter
        let change = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
        center.removeObserver(self, name: change, object: nil)
        guard window != nil else { return }
        if !trackingAreas.contains(hoverArea) { addTrackingArea(hoverArea) }
        center.addObserver(self, selector: #selector(contrastChanged), name: change, object: nil)
    }

    @objc private func contrastChanged() { needsDisplay = true }

    override func mouseEntered(with event: NSEvent) {
        guard event.trackingArea === hoverArea else { return super.mouseEntered(with: event) }
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard event.trackingArea === hoverArea else { return super.mouseExited(with: event) }
        hovering = false
        needsDisplay = true
    }

    override func trackKnob(with event: NSEvent) {
        dragging = true
        needsDisplay = true
        defer {
            dragging = false
            needsDisplay = true
        }
        super.trackKnob(with: event)
    }

    override func drawKnob() {
        drawClipped(rect(for: .knob), endInset: 1) { super.drawKnob() }
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        drawClipped(slotRect, endInset: 0) { super.drawKnobSlot(in: slotRect, highlight: flag) }
    }

    private func drawClipped(_ rect: NSRect, endInset: CGFloat, draw: () -> Void) {
        let width = hovering || dragging ? Self.activeWidth : Self.normalWidth
        guard rect.width > width, rect.height > width + 2 * endInset,
              !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
              let context = NSGraphicsContext.current?.cgContext else { return draw() }
        context.saveGState()
        defer { context.restoreGState() }
        // 细滑块靠系统滑块的外侧，离滚动区边缘约 3 点。悬停变粗时外侧不动，只向内长。
        let leading = userInterfaceLayoutDirection == .rightToLeft
        let strip = NSRect(x: leading ? rect.minX : rect.maxX - width, y: rect.minY + endInset, width: width, height: rect.height - 2 * endInset)
        NSBezierPath(roundedRect: strip, xRadius: width / 2, yRadius: width / 2).addClip()
        context.translateBy(x: strip.midX - rect.midX, y: 0)
        draw()
    }
}

/// AppKit 和 SwiftUI 共用同一宽度策略。接入鼠标时，系统在自动模式下也可能返回 legacy。
@MainActor enum YilanScroller {
    static func configure(_ scroll: NSScrollView,
                          preference: String? = UserDefaults.standard.string(forKey: "AppleShowScrollBars")) {
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        compact(scroll, preference: preference)
        scroll.scrollerKnobStyle = .light
    }

    /// 滚动区比内容多出右侧 edge 宽：内容留在边距以内，滚动条贴着外沿。
    static func extend(_ scroll: NSScrollView, edge: CGFloat) {
        guard scroll.contentInsets.right != edge || scroll.scrollerInsets.right != -edge else { return }
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: scroll.contentInsets.bottom, right: edge)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: -edge)
    }

    /// 只调整已有滑块。SwiftUI 仍决定是否创建滚动条，隐藏时不会重新打开。
    static func compact(_ scroll: NSScrollView, preference: String?, systemVisibility: Bool = false) {
        guard scroll.hasVerticalScroller else { return }
        let style: NSScroller.Style
        switch preference {
        case "Always": style = .legacy
        case "WhenScrolling": style = .overlay
        case nil, "Automatic": style = systemVisibility ? NSScroller.preferredScrollerStyle : .overlay
        default: style = NSScroller.preferredScrollerStyle
        }
        if scroll.scrollerStyle != style { scroll.scrollerStyle = style }
        // 切换样式后重新取滑块。重复赋值会让系统再次布局。
        guard let scroller = scroll.verticalScroller else { return }
        if !(scroller is YilanVerticalScroller) {
            let replacement = YilanVerticalScroller(frame: scroller.frame)
            replacement.controlSize = .small
            scroll.verticalScroller = replacement
            // 已经排版的长列表换上新滑块后，AppKit 不一定再次布局。立即同步可拖动状态、比例和当前位置。
            scroll.reflectScrolledClipView(scroll.contentView)
        } else if scroller.controlSize != .small {
            scroller.controlSize = .small
        }
    }
}

/// 部分系统上 ScrollView 的 controlSize 没有传给底层 NSScroller。
/// 在内容内部定位最近的滚动区，无需遍历其他窗口。
private struct CompactVerticalScroller: NSViewRepresentable {
    let visibility: ScrollIndicatorVisibility
    // 仅读取并跟随系统偏好。插入鼠标后，从「始终」改回「自动」时系统样式可能不变。
    @AppStorage("AppleShowScrollBars") private var preference: String?

    final class Anchor: NSView {
        var visibility: ScrollIndicatorVisibility = .never
        var preference: String?
        private var scheduled = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // 首次连接鼠标时，AppKit 可能在 SwiftUI 完成布局之后才改为常驻滚动条。
            let change = NSScroller.preferredScrollerStyleDidChangeNotification
            NotificationCenter.default.removeObserver(self, name: change, object: nil)
            guard window != nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(styleChanged), name: change, object: nil)
            scheduleUpdate()
        }

        @objc private func styleChanged(_ notification: Notification) { scheduleUpdate() }

        func scheduleUpdate() {
            guard !scheduled else { return }
            scheduled = true
            // SwiftUI 可能在本轮更新末尾重建滑块。只按最后一次可见性和偏好处理。
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                scheduled = false
                guard window != nil, visibility != .never, visibility != .hidden,
                      let scroll = enclosingScrollView else { return }
                let style = scroll.scrollerStyle
                YilanScroller.compact(scroll, preference: preference, systemVisibility: visibility == .visible)
                // 内容已按常驻滚动条的宽度排好时，改成悬浮样式不会让 SwiftUI 重新排版，右侧会空出一条。
                // 标记重排都无效，只有滚动区的尺寸变化能触发，改 1 点再还原。
                if scroll.scrollerStyle != style {
                    let size = scroll.frame.size
                    scroll.setFrameSize(NSSize(width: size.width + 1, height: size.height))
                    scroll.setFrameSize(size)
                }
            }
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor(frame: .zero) }

    func updateNSView(_ view: Anchor, context: Context) {
        view.visibility = visibility
        view.preference = preference
        view.scheduleUpdate()
    }
}

/// 纵向滚动交给系统。外层可继续设置滚动条可见性、禁用滚动、读取滚动几何。
/// 仅在传入绑定时接管位置，未绑定的列表直接响应外层 ScrollViewReader。
/// 列表外面有边距时传 edge，滚动区向右伸进这段边距，滑块贴着面板的边，内容宽度和位置不变。
struct YilanScrollView<Content: View>: View {
    private let content: Content
    private let position: Binding<ScrollPosition>?
    private let edge: CGFloat
    @Environment(\.controlSize) private var contentControlSize
    @Environment(\.isScrollEnabled) private var scrollEnabled
    @Environment(\.verticalScrollIndicatorVisibility) private var visibility

    init(position: Binding<ScrollPosition>? = nil, edge: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.position = position
        self.edge = edge
        self.content = content()
    }

    var body: some View {
        let scroll = ScrollView(.vertical) {
            // 紧凑尺寸仅给滚动区，列表里的开关、按钮仍按调用方的尺寸显示。
            // ScrollView 会消费禁滚环境值，向后代显式传递，避免嵌套列表继续响应。
            content.controlSize(contentControlSize).scrollDisabled(!scrollEnabled)
                .padding(.trailing, edge)
                .background {
                    CompactVerticalScroller(visibility: visibility)
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
        .controlSize(.small)
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)

        if let position {
            scroll.scrollPosition(position).padding(.trailing, -edge)
        } else {
            scroll.padding(.trailing, -edge)
        }
    }
}

#Preview("纵向滚动 · 溢出与短列表") {
    HStack(spacing: 16) {
        ForEach([64, 3], id: \.self) { count in
            YilanScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(1...count, id: \.self) { n in
                        Text(verbatim: "相册 \(n)").padding(10)
                    }
                }
            }
            .frame(width: 190, height: 216)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        }
    }
    .padding()
    .preferredColorScheme(.dark)
}
