import AppKit
import SwiftUI

/// 选项列表里的一项（VA5-87、VA5-91）。`pinned` 的几项固定在列表下面，不跟着滚动。
struct YilanOption: Equatable {
    var title: String
    var detail: String?
    var symbol: String?
    var enabled = true
    /// 文件名放不下时省略中间，悬停看全名
    var isFile = false
    var separated = false
    var pinned = false
    /// 不是单选项，是一个动作（“选择音乐”）
    var isAction = false

    var height: CGFloat { detail == nil ? YilanMetrics.action : YilanMetrics.detailedChoice }
}

/// 鼠标离开后恢复先前键盘落点。仅在键盘移动时把对应项滚进可见区。不能点的项跳过。
struct YilanOptionCursor: Equatable {
    private(set) var keyboard: Int?
    private(set) var pointer: Int?

    func highlighted(selection: Int?) -> Int? { pointer ?? keyboard ?? selection }

    mutating func hover(_ index: Int, inside: Bool) {
        if inside { pointer = index }
        else if pointer == index { pointer = nil }
    }

    mutating func move(to index: Int, count: Int) {
        guard count > 0 else { return }
        pointer = nil
        keyboard = min(max(0, index), count - 1)
    }

    enum Step { case up, down, first, last }

    mutating func move(_ step: Step, options: [YilanOption], selection: Int?) {
        let usable = options.indices.filter { options[$0].enabled }
        guard let first = usable.first, let last = usable.last else { return }
        let from = highlighted(selection: selection)
        let target = switch step {
        case .first: first
        case .last: last
        case .up: from.map { now in usable.last { $0 < now } ?? first } ?? last
        case .down: from.map { now in usable.first { $0 > now } ?? last } ?? first
        }
        move(to: target, count: options.count)
    }
}

/// 列表的大小：按整行限高，单行最多 8 行，带说明的最多 6 行。
@MainActor enum YilanOptionLayout {
    static let spacing: CGFloat = 2
    static let inset: CGFloat = 6
    static let captionHeight: CGFloat = 28
    static let separatorHeight: CGFloat = 9
    static let maxWidth: CGFloat = 420
    /// 带说明的列表至少这么宽。文件名不撑宽列表，省略中间
    static let detailedWidth: CGFloat = 264

    static func visibleRows(detailed: Bool) -> Int { detailed ? 6 : 8 }

    /// 滚动那一段的高度
    static func scrolling(_ options: [YilanOption]) -> CGFloat {
        let rows = options.filter { !$0.pinned }
        let shown = rows.prefix(visibleRows(detailed: rows.contains { $0.detail != nil }))
        return shown.reduce(0) { $0 + $1.height } + CGFloat(max(0, shown.count - 1)) * spacing
    }

    static func pinned(_ options: [YilanOption]) -> CGFloat {
        let rows = options.filter(\.pinned)
        return rows.reduce(0) { $0 + $1.height + spacing + ($1.separated ? separatorHeight : 0) }
    }

    static func height(_ options: [YilanOption], title: String?) -> CGFloat {
        scrolling(options) + pinned(options) + 2 * inset + (title == nil ? 0 : captionHeight)
    }

    /// 按最长的一项，不比按钮窄，也不无限变宽
    static func width(_ options: [YilanOption], minimum: CGFloat) -> CGFloat {
        func measure(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
        }
        let text = options.map { option in
            max(option.isFile ? 0 : measure(option.title, YilanMetrics.labelSize, .semibold) + (option.symbol == nil ? 0 : 20 + YilanChoiceLabel.gap),
                option.detail.map { measure($0, YilanChoiceLabel.detailSize, .regular) } ?? 0)
        }.max() ?? 0
        let chrome = YilanChoiceLabel.leading + YilanChoiceLabel.trailing + 2 * YilanChoiceLabel.gap + YilanChoiceLabel.check + 2 * inset
        return max(minimum, min(maxWidth, (text + chrome).rounded(.up) + 1))
    }
}

/// 选项列表：可选的小标题、会滚动的选项、固定在下面的选项。面板底由外面给。
/// 系统弹层和自己的下拉面板共用这一份。
struct YilanOptionList: View {
    var title: String?
    let options: [YilanOption]
    let selection: Int?
    @Binding var cursor: YilanOptionCursor
    /// 每一行在窗口里的位置，只有下拉面板需要
    var track: ((Int, CGRect) -> Void)?
    var trackViewport: ((CGRect) -> Void)?
    let commit: (Int) -> Void
    private var scrolling: [Int] { options.indices.filter { !options[$0].pinned } }
    private var pinned: [Int] { options.indices.filter { options[$0].pinned } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(verbatim: title).font(.system(size: YilanMetrics.captionSize, weight: .medium)).foregroundStyle(YilanColor.textSecondary)
                    .padding(.horizontal, YilanChoiceLabel.leading)
                    .frame(height: YilanOptionLayout.captionHeight)
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollViewReader { proxy in
                YilanScrollView(edge: YilanOptionLayout.inset) {
                    VStack(spacing: YilanOptionLayout.spacing) {
                        ForEach(scrolling, id: \.self) { row($0) }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { trackViewport?($0) }
                .onAppear { if let selection, scrolling.contains(selection) { proxy.scrollTo(selection) } }
                .onChange(of: cursor.keyboard) { if let row = cursor.keyboard, scrolling.contains(row) { proxy.scrollTo(row) } }
            }
            .frame(maxHeight: YilanOptionLayout.scrolling(options))
            ForEach(pinned, id: \.self) { index in
                if options[index].separated {
                    YilanDivider().padding(.horizontal, YilanChoiceLabel.leading)
                        .frame(height: YilanOptionLayout.separatorHeight)
                }
                row(index).padding(.top, YilanOptionLayout.spacing)
            }
        }
        .padding(YilanOptionLayout.inset)
    }

    private func row(_ index: Int) -> some View {
        let option = options[index]
        let selected = selection == index
        let lit = cursor.highlighted(selection: selection) == index
        return Button { commit(index) } label: {
            YilanChoiceLabel(title: option.title, detail: option.detail, symbol: option.symbol, selected: selected,
                             height: option.height, isFile: option.isFile, lit: lit && option.enabled,
                             ringed: lit && cursor.pointer == nil && cursor.keyboard != nil, iconLeads: option.isAction)
        }
        .buttonStyle(YilanBareStyle())
        .disabled(!option.enabled)
        .focusable(false)
        .help(option.isFile ? Text(verbatim: option.title) : Text(verbatim: ""))
        .onHover { if option.enabled { cursor.hover(index, inside: $0) } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { track?(index, $0) }
        .accessibilityLabel(Text(verbatim: YilanDropdownVoice.row(options, index)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(index)
    }
}

/// 反馈由选项行自己画，这里只负责不能点时变淡
private struct YilanBareStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? 1 : Look.disabledOpacity)
    }
}

/// 读屏的说法：名字、说明、第几项共几项。选中没有由读屏特征另说；键盘移动时没有特征，整句读出来。
enum YilanDropdownVoice {
    static func row(_ options: [YilanOption], _ index: Int) -> String {
        guard options.indices.contains(index) else { return "" }
        let place = String(localized: "第 \(index + 1) 项，共 \(options.count) 项", comment: "读屏：下拉列表里的位置")
        return [options[index].title, options[index].detail, place].compactMap { $0 }.joined(separator: String(localized: "，", comment: "读屏里几段话之间的停顿"))
    }

    static func moved(_ options: [YilanOption], _ index: Int, selection: Int?) -> String {
        let row = row(options, index)
        return index == selection ? row + String(localized: "，", comment: "读屏里几段话之间的停顿") + String(localized: "已选中", comment: "读屏：下拉列表里选中的一项") : row
    }
}

/// 下拉面板放哪边。坐标从上往下量。
enum YilanDropdownPlacement: Equatable {
    case below, above, leading, trailing

    static let gap: CGFloat = 4
    static let margin: CGFloat = 8

    /// 先试下面，再试上面，都放不下开在左边。`beside` 直接从左边开始试。放不下的高度收短，由列表滚动。
    static func place(button: CGRect, size: CGSize, bounds: CGRect, beside: Bool = false) -> (side: Self, frame: CGRect) {
        let area = bounds.insetBy(dx: margin, dy: margin)
        let below = area.maxY - button.maxY - gap, above = button.minY - gap - area.minY
        let left = button.minX - gap - area.minX, right = area.maxX - button.maxX - gap
        let side: Self = if !beside && size.height <= below { .below }
            else if !beside && size.height <= above { .above }
            else if size.width <= left { .leading }
            else if size.width <= right { .trailing }
            else { below >= above ? .below : .above }
        let width = min(size.width, area.width)
        let room = switch side { case .below: below; case .above: above; default: area.height }
        let height = min(size.height, max(0, room))
        // 开在旁边时底边和按钮对齐，再收进窗口
        let y = switch side {
        case .below: button.maxY + gap
        case .above: button.minY - gap - height
        default: min(max(button.maxY - height, area.minY), area.maxY - height)
        }
        let x = switch side {
        case .leading: button.minX - gap - width
        case .trailing: button.maxX + gap
        default: min(max(button.maxX - width, area.minX), area.maxX - width)
        }
        return (side, CGRect(x: x, y: y, width: width, height: height))
    }
}

/// 全应用同一时间只开一个下拉。面板是按钮所在窗口的子窗口，能伸出系统弹层；键盘焦点始终留在按钮上，
/// 按键由 `KeyRouter` 先送来。面板里外的点击都在这里截住，点别处只关列表，不触发下面的控件，外面的弹层也不会跟着关。
@MainActor final class YilanDropdownPresenter {
    static let shared = YilanDropdownPresenter()

    @Observable final class Session {
        let id = UUID()
        let title: String?
        fileprivate(set) var options: [YilanOption]
        fileprivate(set) var selection: Int?
        var cursor = YilanOptionCursor()
        @ObservationIgnored var rows: [Int: CGRect] = [:]
        @ObservationIgnored var viewport = CGRect.null
        @ObservationIgnored let commit: (Int) -> Void
        @ObservationIgnored let ended: () -> Void

        init(title: String?, options: [YilanOption], selection: Int?, commit: @escaping (Int) -> Void, ended: @escaping () -> Void) {
            self.title = title
            self.options = options
            self.selection = selection
            self.commit = commit
            self.ended = ended
        }

        /// 滚出可见范围的行不算点到
        func row(at point: CGPoint) -> Int? {
            rows.first { index, frame in
                options[index].enabled && frame.contains(point) && (options[index].pinned || viewport.contains(point))
            }?.key
        }
    }

    /// 阴影要画在面板外面，窗口四周多留一圈透明
    static let shadowRoom: CGFloat = 44

    private(set) var session: Session?
    private(set) var panel: NSPanel?
    private(set) var side = YilanDropdownPlacement.below
    private weak var anchor: NSView?
    private var monitor: Any?
    private var tokens: [NSObjectProtocol] = []
    private var pressed: Int?
    var isOpen: Bool { session != nil }

    /// 返回这次打开的编号。按钮只收自己那一次。
    @discardableResult
    func open(from anchor: NSView, title: String? = nil, options: [YilanOption], selection: Int?, beside: Bool = false,
              commit: @escaping (Int) -> Void, ended: @escaping () -> Void) -> UUID? {
        close()
        guard let parent = anchor.window, !options.isEmpty else { return nil }
        let session = Session(title: title, options: options, selection: selection, commit: commit, ended: ended)
        let button = Self.flip(parent.convertToScreen(anchor.convert(anchor.bounds, to: nil)))
        let size = CGSize(width: YilanOptionLayout.width(options, minimum: beside ? YilanOptionLayout.detailedWidth : button.width),
                          height: YilanOptionLayout.height(options, title: title))
        let placed = YilanDropdownPlacement.place(button: button, size: size, bounds: Self.bounds(for: parent), beside: beside)
        let host = Host(rootView: PanelContent(session: session, size: placed.frame.size))
        host.presenter = self
        let panel = NSPanel(contentRect: Self.flip(placed.frame.insetBy(dx: -Self.shadowRoom, dy: -Self.shadowRoom)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = host
        parent.addChildWindow(panel, ordered: .above)
        self.session = session
        self.panel = panel
        self.anchor = anchor
        side = placed.side
        watch(parent)
        if let selection { say(YilanDropdownVoice.moved(options, selection, selection: selection)) }
        return session.id
    }

    func close(_ id: UUID? = nil) {
        guard let session, id == nil || id == session.id else { return }
        self.session = nil
        pressed = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        panel = nil
        anchor = nil
        session.ended()
    }

    /// 开着时某一项的状态变了（文件不见了、又回来了）。行数不变才更新，大小不动
    func update(_ id: UUID?, options: [YilanOption], selection: Int?) {
        guard let session, session.id == id, session.options.count == options.count else { return }
        session.options = options
        session.selection = selection
    }

    private func commit(_ index: Int) {
        guard let session, session.options.indices.contains(index), session.options[index].enabled else { return }
        close()
        session.commit(index)
    }

    /// 列表开着时按键先给它。带 ⌘、⌃、⌥ 的快捷键和 Tab 关掉列表后照常执行。
    func handle(_ event: NSEvent) -> Bool {
        guard let session else { return false }
        if !event.modifierFlags.isDisjoint(with: [.command, .control, .option]) { close(); return false }
        switch event.keyCode {
        case KeyCode.up: move(.up)
        case KeyCode.down: move(.down)
        case KeyCode.home, KeyCode.pageUp: move(.first)
        case KeyCode.end, KeyCode.pageDown: move(.last)
        case KeyCode.returnKey, KeyCode.keypadEnter, KeyCode.space:
            if !event.isARepeat, let index = session.cursor.highlighted(selection: session.selection) { commit(index) }
        case KeyCode.escape: close()
        case KeyCode.tab: close(); return false
        default: break
        }
        return true
    }

    private func move(_ step: YilanOptionCursor.Step) {
        guard let session else { return }
        session.cursor.move(step, options: session.options, selection: session.selection)
        if let index = session.cursor.keyboard { say(YilanDropdownVoice.moved(session.options, index, selection: session.selection)) }
    }

    /// 返回 true 表示这次鼠标操作到此为止
    func handleMouse(_ event: NSEvent) -> Bool {
        guard let session else { return false }
        let inside = event.window === panel
        let row = inside ? session.row(at: point(event)) : nil
        switch event.type {
        case .leftMouseDown:
            if let row { pressed = row; return true }
            // 面板边上的滚动条照常拖
            if inside, let host = panel?.contentView, let hit = host.hitTest(event.locationInWindow), hit is NSScroller { return false }
            if inside, card.contains(point(event)) { return true }
            close()
            return true
        case .leftMouseUp:
            defer { pressed = nil }
            guard let start = pressed else { return false }
            if start == row { commit(start) }
            return true
        case .rightMouseDown, .otherMouseDown:
            if !(inside && card.contains(point(event))) { close() }
            return true
        case .scrollWheel:
            return !inside
        default: return false
        }
    }

    fileprivate func pointer(at event: NSEvent?) {
        guard let session else { return }
        let row = event.flatMap { session.row(at: point($0)) }
        if row == session.cursor.pointer { return }
        if let old = session.cursor.pointer { session.cursor.hover(old, inside: false) }
        if let row { session.cursor.hover(row, inside: true) }
    }

    private var card: CGRect {
        guard let panel else { return .null }
        return CGRect(origin: .zero, size: panel.frame.size).insetBy(dx: Self.shadowRoom, dy: Self.shadowRoom)
    }

    private func point(_ event: NSEvent) -> CGPoint {
        CGPoint(x: event.locationInWindow.x, y: (panel?.frame.height ?? 0) - event.locationInWindow.y)
    }

    private func watch(_ parent: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel]) { event in
            YilanDropdownPresenter.shared.handleMouse(event) ? nil : event
        }
        let center = NotificationCenter.default
        let root = Self.root(of: parent)
        var ends: [(Notification.Name, AnyObject?)] = [(NSApplication.didResignActiveNotification, nil)]
        for window in Set([parent, root]) {
            ends += [(NSWindow.willCloseNotification, window), (NSWindow.didResizeNotification, window),
                     (NSWindow.willMiniaturizeNotification, window)]
        }
        // 系统弹层收起时只是藏起窗口，不发关窗通知
        tokens = [center.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: .main) { [weak parent] note in
            let closing = note.object as? NSPopover
            MainActor.assumeIsolated {
                if let window = closing?.contentViewController?.view.window, window === parent { YilanDropdownPresenter.shared.close() }
            }
        }]
        tokens += ends.map { name, object in
            center.addObserver(forName: name, object: object, queue: .main) { _ in
                MainActor.assumeIsolated { YilanDropdownPresenter.shared.close() }
            }
        }
    }

    private func say(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    /// 弹层、表单往上找到应用窗口，列表不伸出它，也不伸出屏幕
    static func root(of window: NSWindow) -> NSWindow {
        var window = window
        while let up = window.sheetParent ?? window.parent { window = up }
        return window
    }

    private static func bounds(for window: NSWindow) -> CGRect {
        let root = root(of: window)
        // 弹层可能已经伸到窗口外面，把它也算进来
        let area = root.frame.union(window.frame)
        let screen = (window.screen ?? root.screen)?.visibleFrame ?? area
        return flip(area.intersection(screen).isNull ? area : area.intersection(screen))
    }

    /// 屏幕坐标在从下往上和从上往下之间换
    private static func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: -rect.maxY, width: rect.width, height: rect.height)
    }

    /// 面板不当主窗口，指针移动要自己跟踪，否则悬停没有反应
    private final class Host: NSHostingView<PanelContent> {
        weak var presenter: YilanDropdownPresenter?
        private lazy var area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, !trackingAreas.contains(area) { addTrackingArea(area) }
        }
        override func mouseMoved(with event: NSEvent) { presenter?.pointer(at: event) }
        override func mouseExited(with event: NSEvent) { presenter?.pointer(at: nil) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private struct PanelContent: View {
        @Bindable var session: Session
        let size: CGSize

        var body: some View {
            YilanOptionList(title: session.title, options: session.options, selection: session.selection, cursor: $session.cursor,
                            track: { session.rows[$0] = $1 }, trackViewport: { session.viewport = $0 }) { index in
                YilanDropdownPresenter.shared.commit(index)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .modifier(YilanPopoverSurface())
            .padding(YilanDropdownPresenter.shadowRoom)
            .ignoresSafeArea()
            .preferredColorScheme(.dark)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: session.title ?? ""))
        }
    }
}

/// 给按钮加上下拉列表。`presented` 由面板关掉时改回 false；按钮移动、消失或不能点时列表跟着关。
struct YilanDropdownAnchor: ViewModifier {
    @Binding var presented: Bool
    var title: String?
    let options: () -> [YilanOption]
    let selection: () -> Int?
    var beside = false
    let commit: (Int) -> Void
    @State private var view = Anchor()
    @State private var id: UUID?
    @Environment(\.isEnabled) private var enabled

    @MainActor final class Anchor { weak var view: NSView? }

    private struct Locator: NSViewRepresentable {
        let anchor: Anchor
        final class Mark: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
        func makeNSView(context: Context) -> Mark { let mark = Mark(); anchor.view = mark; return mark }
        func updateNSView(_ view: Mark, context: Context) { anchor.view = view }
    }

    func body(content: Content) -> some View {
        content
            .background { Locator(anchor: view).accessibilityHidden(true) }
            .onChange(of: presented) { presented ? open() : close() }
            .onChange(of: enabled) { if !enabled { close() } }
            .onChange(of: presented ? options() : []) { _, new in YilanDropdownPresenter.shared.update(id, options: new, selection: selection()) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { old, new in if old != new { close() } }
            .onDisappear { close() }
    }

    private func open() {
        guard enabled, let button = view.view else { presented = false; return }
        id = YilanDropdownPresenter.shared.open(from: button, title: title, options: options(), selection: selection(), beside: beside,
                                                commit: commit) { presented = false }
        if id == nil { presented = false }
    }

    private func close() {
        guard let id else { return }
        self.id = nil
        YilanDropdownPresenter.shared.close(id)
    }
}

/// 下拉按钮（VA5-92）。小号按文字定宽，大号定宽、放不下省略结尾。
struct YilanDropdown<Value: Hashable>: View {
    enum Size: Equatable {
        case small
        case large(width: CGFloat = 142)
    }

    let label: String
    let options: [Value]
    @Binding var selection: Value
    var size: Size = .small
    /// 不能选时按钮上写的话，例如“仅限悬影”
    var placeholder: String?
    let title: (Value) -> String
    @State private var open = false
    @FocusState private var focused: Bool

    init(_ label: String, options: [Value], selection: Binding<Value>, size: Size = .small, placeholder: String? = nil,
         title: @escaping (Value) -> String) {
        self.label = label
        self.options = options
        _selection = selection
        self.size = size
        self.placeholder = placeholder
        self.title = title
    }

    private var value: String { placeholder ?? title(selection) }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Text(verbatim: value).lineLimit(1).foregroundStyle(YilanColor.textPrimary)
                    .font(.system(size: size == .small ? YilanMetrics.compactLabelSize : YilanMetrics.labelSize))
                if size != .small { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(YilanColor.textSecondary)
            }
            .padding(.leading, YilanMetrics.choiceInset)
            .padding(.trailing, size == .small ? 6 : YilanMetrics.choiceInset)
            .frame(width: width, height: size == .small ? 24 : 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(YilanDropdownStyle(open: open, radius: size == .small ? YilanMetrics.compactMenuRadius : YilanMetrics.fieldRadius))
        .fixedSize(horizontal: size == .small, vertical: true)
        .modifier(YilanDropdownAnchor(presented: $open, options: { options.map { YilanOption(title: title($0)) } },
                                      selection: { options.firstIndex(of: selection) }) { index in
            guard options.indices.contains(index), options[index] != selection else { return }
            selection = options[index]
        })
        .focused($focused)
        .onKeyPress(.downArrow) {
            guard !open else { return .ignored }
            open = true
            return .handled
        }
        .disabled(options.count < 2 || placeholder != nil)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: value))
    }

    private var width: CGFloat? {
        if case .large(let width) = size { return width }
        return nil
    }
}

/// 列表开着时按钮一直是按下的底
struct YilanDropdownStyle: ButtonStyle {
    let open: Bool
    var radius: CGFloat
    var restingFill = YilanColor.choiceTrack
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    private var contrast = ViewerContrast()

    init(open: Bool, radius: CGFloat, restingFill: Color = YilanColor.choiceTrack) {
        self.open = open
        self.radius = radius
        self.restingFill = restingFill
    }

    func makeBody(configuration: Configuration) -> some View {
        let state = YilanControlState(enabled: enabled, pressed: configuration.isPressed || open, selected: false, hovering: hovering)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .background(shape.fill(state.fill(resting: restingFill)))
            .overlay { if contrast.increased { shape.strokeBorder(contrast.outline) } }
            .contentShape(.focusEffect, shape)
            .opacity(enabled ? 1 : Look.disabledOpacity)
            .onHover { hovering = $0 }
    }
}
