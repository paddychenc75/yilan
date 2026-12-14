import AppKit
import SwiftUI

// 访达标签的显示（v0.6 TG1，设计稿 314、316、317、318、324）。只读，写标签还没做

/// 色点的样子
struct TagDotStyle: Equatable {
    /// 色点直径（不含描边）
    var diameter: CGFloat
    /// 外面一圈深色描边
    var stroke: CGFloat
    var strokeColor: Color
    /// 每多一个色点加宽多少（后一个压住前一个的部分 = 直径 + 描边 × 2 − step）
    var step: CGFloat

    /// 缩略图右上角（设计稿 314）：直径 8，外面一圈 1.5 的 #0A0A0C 85% 描边（整体 11），每多一个加宽 5
    static let thumbnail = TagDotStyle(diameter: 8, stroke: 1.5, strokeColor: Color(red: 10 / 255, green: 10 / 255, blue: 12 / 255).opacity(0.85), step: 5)
    /// 信息行、信息条（设计稿 316）：直径 10，1pt #000 40% 描边，每个压住前一个 4
    static let infoRow = TagDotStyle(diameter: 10, stroke: 1, strokeColor: .black.opacity(0.4), step: 8)

    var outer: CGFloat { diameter + stroke * 2 }

    func width(_ count: Int) -> CGFloat { count == 0 ? 0 : outer + step * CGFloat(count - 1) }

    /// 放得下几个（spec TG1-04：按 3 → 2 → 1 → 不显示 依次减少）
    func fitting(_ wanted: Int, in available: CGFloat) -> Int {
        var n = min(wanted, 3)
        while n > 0, width(n) > available { n -= 1 }
        return n
    }
}

/// 叠放的色点：colors 从左到右，左边的压在上面（和访达一样，最后一个标签在最左，实验 T1）
struct TagDots: View {
    let colors: [TagColor]
    var style: TagDotStyle = .thumbnail
    var shadow = false

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(colors.enumerated()), id: \.offset) { i, color in
                Circle()
                    .fill(color.color)
                    .frame(width: style.diameter, height: style.diameter)
                    .padding(style.stroke)
                    .background(Circle().fill(style.strokeColor))
                    .offset(x: style.step * CGFloat(i))
                    .zIndex(Double(colors.count - i))
            }
        }
        .frame(width: style.width(colors.count), height: style.outer, alignment: .leading)
        .shadow(color: shadow ? .black.opacity(0.35) : .clear, radius: 1, y: 0.5)
        .accessibilityHidden(true)
    }
}

/// 信息面板「标签」一组里的一个胶囊（设计稿 317、318）：高 22，白 9% 底；色点 9 或空心圆圈 + 名字 11.5pt。
/// 能去掉时鼠标停在上面出现 ×，点 × 去掉这个标签（TG9-07）
struct TagCapsule: View {
    let tag: FinderTag
    var onRemove: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            TagMark(color: tag.color, size: 9)
            Text(verbatim: tag.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white).lineLimit(1)
            if hovering, let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 13, height: 13)
                        .background(Circle().fill(Color.white.opacity(0.22)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(Text("移除标签“\(tag.name)”", comment: "右键菜单：悬停在已有的色点上（TX-M07）"))
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, hovering && onRemove != nil ? 4 : 8)
        .frame(height: 22)
        .background(Capsule().fill(Color.white.opacity(hovering && onRemove != nil ? 0.16 : 0.09)))
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

// MARK: - 「标签…」小面板（TG9、设计稿 322 的 A）

/// 面板的开关、内容和点按（模型给）
struct TagsPanelHook {
    var isOpen: Binding<Bool>
    var rows: [BrowserModel.TagsPanelRow]
    var applied: Int?
    var onToggle: (TagKey) -> Void
}

/// 挂在信息行、信息条的文件名上：面板从文件名上方弹出（TG9-01）
struct TagsPanelAnchor: ViewModifier {
    let hook: TagsPanelHook?

    func body(content: Content) -> some View {
        if let hook {
            content.popover(isPresented: hook.isOpen, arrowEdge: .top) { TagsPanelView(hook: hook) }
        } else {
            content
        }
    }
}

/// 面板：标题「标签」、右边「已有 N 个」；七种颜色各一行（勾选框 + 色点 + 名字 + ⌃n）；分隔线下是当前文件夹里的其余标签；
/// 最下面一句「新建标签、改名字和颜色，请在访达里做。」。点一行打上或去掉，面板不关，可以连着点（TG9-02 至 TG9-04）
struct TagsPanelView: View {
    let hook: TagsPanelHook

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("标签").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text3)
                Spacer()
                if let n = hook.applied {
                    Text("已有 \(n) 个", comment: "「标签…」面板标题右边（TX-G28）").font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
            }
            .padding(.horizontal, 8)
            let colors = hook.rows.filter { $0.color != nil && $0.shortcut != nil }
            let others = hook.rows.filter { $0.shortcut == nil }
            VStack(spacing: 0) { ForEach(colors) { row($0) } }
            if !others.isEmpty {
                Divider().padding(.vertical, 3)
                VStack(spacing: 0) { ForEach(others) { row($0) } }
            }
            Divider().padding(.vertical, 3)
            Text("新建标签、改名字和颜色，请在访达里做。", comment: "「标签…」面板底部（TX-G29）")
                .font(.system(size: 11)).foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
        }
        .padding(EdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8))
        .frame(width: 244, alignment: .leading)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ r: BrowserModel.TagsPanelRow) -> some View {
        Button { hook.onToggle(r.key) } label: {
            HStack(spacing: 8) {
                Image(systemName: r.mark == .all ? "checkmark.square.fill" : r.mark == .some ? "minus.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(r.mark == .none ? Color.white.opacity(0.5) : Theme.accent)
                TagMark(color: r.color, size: 9)
                Text(verbatim: r.name).font(.system(size: 13)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 8)
                if let n = r.shortcut {
                    Text(verbatim: "⌃\(n)").font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(TagsPanelRowStyle())
        .accessibilityAddTraits(r.mark == .all ? [.isButton, .isSelected] : .isButton)
    }
}

/// 面板里的一行：悬停时浅底
private struct TagsPanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowHover { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
    }

    private struct RowHover<Content: View>: View {
        @ViewBuilder let content: Content
        @State private var hovering = false
        var body: some View {
            content
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(hovering ? 0.1 : 0)))
                .onHover { hovering = $0 }
        }
    }
}

/// 有颜色的是实心色点，没颜色的是空心圆圈
struct TagMark: View {
    enum Style: Equatable {
        case tag
        /// 筛选面板的「没有颜色标签」（v0.8 SP-01）：空心圆圈，1.5 描边白 55%，选中时白 90%
        case noColorTag(selected: Bool)
    }

    let color: TagColor?
    var size: CGFloat = 10
    /// 选中的筛选胶囊上：色点外加一圈白边（设计稿 324）
    var ring = false
    var style: Style = .tag

    var body: some View {
        if case .noColorTag(let selected) = style {
            Circle().strokeBorder(Color.white.opacity(selected ? 0.9 : 0.55), lineWidth: 1.5).frame(width: size, height: size)
                .overlay { if ring { Circle().strokeBorder(.white, lineWidth: 1.5).padding(-2) } }
        } else if let color {
            Circle().fill(color.color).frame(width: size, height: size)
                .overlay { if ring { Circle().strokeBorder(.white, lineWidth: 1.5).padding(-2) } }
        } else {
            Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1).frame(width: size, height: size)
                .overlay { if ring { Circle().strokeBorder(.white, lineWidth: 1.5).padding(-2) } }
        }
    }
}

/// 图标视图格子里叠放的色点（AppKit 版，画法同 TagDots）
final class TagDotsView: NSView {
    private(set) var colors: [TagColor] = []

    override var isFlipped: Bool { true }

    func setColors(_ colors: [TagColor]) {
        guard colors != self.colors else { return }
        self.colors = colors
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = TagDotStyle.thumbnail
        let stroke = NSColor(red: 10 / 255, green: 10 / 255, blue: 12 / 255, alpha: 0.85)
        // 右边的先画，左边的后画、压在上面
        for (i, color) in colors.enumerated().reversed() {
            let x = style.step * CGFloat(i)
            let outer = NSRect(x: x, y: 0, width: style.outer, height: style.outer)
            stroke.setFill()
            NSBezierPath(ovalIn: outer).fill()
            color.nsColor.setFill()
            NSBezierPath(ovalIn: outer.insetBy(dx: style.stroke, dy: style.stroke)).fill()
        }
    }
}

// MARK: - 右键菜单里的色点一排（TG2、设计稿 303、319）

/// 一排七个圆点：直径 16，间距 8，左边和菜单文字对齐，行高 30。
/// 每个圆点是一个按钮（旁白能读出名字、能按）；悬停时外面一圈白描边、里面换成「+」或「×」，下一行「标签…」临时换字
final class TagRowView: NSView {
    static let dot: CGFloat = 16
    static let gap: CGFloat = 8
    /// 第一个圆点的位置：和菜单文字左边对齐。虚拟机实测（2x 截图）原来的 21 让圆点比文字多缩进 16px = 8pt，所以减 8；
    /// 圆点画在按钮里缩进 1pt 的圆里，看得见的左边 = 13 + 1 = 14，正好是菜单文字的起点
    static let leading: CGFloat = 13
    static let height: CGFloat = 30

    private let dots: [TagDotState]
    private let onPick: @MainActor (TagColor) -> Void
    /// 悬停时换字的菜单项（「标签…」）和它原来的文字
    weak var labelItem: NSMenuItem? {
        didSet { originalLabel = labelItem?.title }
    }
    private var originalLabel: String?

    init(dots: [TagDotState], onPick: @escaping @MainActor (TagColor) -> Void) {
        self.dots = dots
        self.onPick = onPick
        let width = Self.leading + CGFloat(dots.count) * Self.dot + CGFloat(max(0, dots.count - 1)) * Self.gap + 14
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        for (i, state) in dots.enumerated() {
            let button = TagDotButton(state: state) { [weak self] hovering in self?.hover(state, hovering) }
            button.frame = NSRect(x: Self.leading + CGFloat(i) * (Self.dot + Self.gap), y: (Self.height - Self.dot) / 2,
                                  width: Self.dot, height: Self.dot)
            button.target = self
            button.action = #selector(picked(_:))
            button.tag = state.color.rawValue
            addSubview(button)
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "标签"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func picked(_ sender: NSButton) {
        guard let color = TagColor(rawValue: sender.tag) else { return }
        restoreLabel()
        // 点完菜单关闭（TG2-04）
        enclosingMenuItem?.menu?.cancelTracking()
        onPick(color)
    }

    private func hover(_ state: TagDotState, _ hovering: Bool) {
        guard let labelItem else { return }
        guard hovering, state.enabled else { restoreLabel(); return }
        // 全都有 → 点了会去掉；否则会打上（TG2-03、TG3-02）
        labelItem.title = state.mark == .all
            ? String(localized: "移除标签“\(state.name)”", comment: "右键菜单：悬停在已有的色点上（TX-M07）")
            : String(localized: "添加标签“\(state.name)”", comment: "右键菜单：悬停在色点上（TX-M06）")
    }

    private func restoreLabel() {
        if let originalLabel { labelItem?.title = originalLabel }
    }
}

/// 一个圆点：没有 → 纯色；有 → 里面一个深色的勾；一部分有 → 横线；悬停 → 白描边 + 「+」或「×」；置灰 → 变淡
final class TagDotButton: NSButton {
    private let dot: TagDotState
    private let onHover: (Bool) -> Void
    private var hovering = false

    init(state: TagDotState, onHover: @escaping (Bool) -> Void) {
        self.dot = state
        self.onHover = onHover
        super.init(frame: .zero)
        isBordered = false
        title = ""
        isEnabled = dot.enabled
        setButtonType(.momentaryChange)
        setAccessibilityLabel(dot.name)
        setAccessibilityValue(dot.mark == .all ? String(localized: "已有", comment: "旁白：这个颜色标签已经打上")
                              : dot.mark == .some ? String(localized: "部分已有", comment: "旁白：多选时一部分有这个颜色标签") : "")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ on: Bool) {
        guard dot.enabled else { return }
        hovering = on
        needsDisplay = true
        onHover(on)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let alpha: CGFloat = dot.enabled ? 1 : 0.35
        dot.color.nsColor.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: r).fill()
        let ink = NSColor.black.withAlphaComponent(0.7 * alpha)
        let mid = NSPoint(x: r.midX, y: r.midY)
        func line(_ a: NSPoint, _ b: NSPoint, _ color: NSColor = ink) {
            let p = NSBezierPath()
            p.lineWidth = 1.6
            p.lineCapStyle = .round
            p.move(to: a)
            p.line(to: b)
            color.setStroke()
            p.stroke()
        }
        if hovering {
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
            let d: CGFloat = 3.5
            if dot.mark == .all {
                line(NSPoint(x: mid.x - d, y: mid.y - d), NSPoint(x: mid.x + d, y: mid.y + d))
                line(NSPoint(x: mid.x - d, y: mid.y + d), NSPoint(x: mid.x + d, y: mid.y - d))
            } else {
                line(NSPoint(x: mid.x - d, y: mid.y), NSPoint(x: mid.x + d, y: mid.y))
                line(NSPoint(x: mid.x, y: mid.y - d), NSPoint(x: mid.x, y: mid.y + d))
            }
        } else if dot.mark == .all {
            let p = NSBezierPath()
            p.lineWidth = 1.6
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            // 按钮的坐标是上下翻转的（原点在左上），勾的低点要往屏幕下方画；用 isFlipped 判断，不写死
            let down: CGFloat = isFlipped ? 1 : -1
            p.move(to: NSPoint(x: mid.x - 3.5, y: mid.y))
            p.line(to: NSPoint(x: mid.x - 1, y: mid.y + 2.5 * down))
            p.line(to: NSPoint(x: mid.x + 3.5, y: mid.y - 2.5 * down))
            ink.setStroke()
            p.stroke()
        } else if dot.mark == .some {
            line(NSPoint(x: mid.x - 3.5, y: mid.y), NSPoint(x: mid.x + 3.5, y: mid.y))
        }
    }
}

// MARK: - ⌃ 快捷键的闪现（TG8-05、设计稿 320、321）

/// 胶囊：七个小圆点（有的实心、没有的空心圈），刚按的那个放大 1.35 倍并带同色光晕；右边一行字
struct TagFlashView: View {
    let flash: TagFlash

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(TagColor.displayOrder, id: \.self) { color in
                    let on = flash.present.contains(color)
                    let pressed = flash.pressed == color
                    Group {
                        if on { Circle().fill(color.color) } else { Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.2) }
                    }
                    .frame(width: 12, height: 12)
                    .scaleEffect(pressed ? 1.35 : 1)
                    .shadow(color: pressed ? color.color.opacity(0.9) : .clear, radius: pressed ? 6 : 0)
                }
            }
            Text(verbatim: flash.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .thickGlass(Capsule())
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: flash.text))
    }
}
