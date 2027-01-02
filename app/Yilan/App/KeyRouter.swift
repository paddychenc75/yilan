import AppKit

/// 录键框（第一部分 K5 的 `ShortcutRecorder` 实现它）：录键时设置窗口里的按键先给它（KC-25）
@MainActor
protocol KeyRecording: AnyObject {
    var isRecording: Bool { get }
    func handle(_ event: NSEvent)
}

/// 全程序唯一的本地 keyDown 监听（v0.8 技术方案第一部分 3.4；实验 X1、X2）。本地监听在 `NSApplication.sendEvent` 之前，
/// 比菜单的快捷键、窗口的 `performKeyEquivalent`、输入法都早。每次按键按下面的顺序判断（`decide` 是纯函数，可测）：
/// 1 录键 → 2 输入框 → 3 主窗口分发 → 4 设置窗口吞掉 → 5 其他窗口放行。
/// 菜单栏上能改的动作的键只是“照着同一份数据写出来”，在主窗口、设置窗口里按键到不了菜单（KC-118、KC-19）。
@MainActor
final class KeyRouter {
    static let shared = KeyRouter()

    /// 主窗口（`RootView` 拿到窗口时登记）
    weak var mainWindow: NSWindow?
    /// 录键框（K5 登记）
    weak var recorder: (any KeyRecording)?
    /// 筛选面板和底图共用一个窗口。面板在场且焦点确实在它内部时才能把键直接送给窗口。
    /// 面板正在出现、收起或失焦时先定位，不允许空格或回车触发底下的控件。
    final class FilterFocus {
        var containsFocus = false
        var enter: () -> Void = {}
    }
    weak var filterFocus: FilterFocus?
    private var token: Any?
    /// 开着的系统弹层，后打开的在后面
    private let popovers = OpenPopovers()

    /// 按键发生在哪个窗口
    enum WindowKind: Equatable, Sendable {
        case main(hasSheet: Bool)
        case settings
        case other
    }

    /// 判断要用到的全部情况
    struct Context: Equatable, Sendable {
        /// 正在录键
        var recording = false
        /// 按键所在的窗口；nil 是没有窗口
        var window: WindowKind?
        /// 这个窗口的焦点在文字输入框里（`firstResponder is NSText`）
        var textFieldFocused = false
        /// 这个键在查找表里（是某个能改的动作的键、附带的按法或派生键）
        var inKeymap = false
        /// 相框编辑在主窗口内进行，Esc 先结束文字编辑。
        var frameEditing = false
    }

    /// 交给输入框的方法（X1）：剪切、拷贝、粘贴、全选、撤销、重做靠“编辑”菜单执行，`window.sendEvent` 绕过菜单后输入框什么都不做，
    /// 要改发动作；别的键（单键、⌦、PageUp、F13、⌘← → ↑ ↓、⌘⌫）直接 `sendEvent`
    enum TextFieldDelivery: Equatable, Sendable {
        case sendEvent
        case action(TextAction)
        case endEditing
    }

    enum TextAction: String, Equatable, Sendable {
        case cut, copy, paste, selectAll, undo, redo

        var selector: Selector {
            switch self {
            case .cut: #selector(NSText.cut(_:))
            case .copy: #selector(NSText.copy(_:))
            case .paste: #selector(NSText.paste(_:))
            case .selectAll: #selector(NSText.selectAll(_:))
            case .undo: Selector(("undo:"))
            case .redo: Selector(("redo:"))
            }
        }
    }

    enum Decision: Equatable, Sendable {
        /// 第 1 步：给录键框，一律吞掉（⌘Q、⌘W、⌘,、T、Esc、⌫ 都只给录键框，KC-25、KC-26）
        case recorder
        /// 第 2 步：直接交给输入框，菜单拿不到（KC-104 至 KC-107）
        case textField(TextFieldDelivery)
        /// 第 3 步：主窗口分发（`BrowserModel.handleKey`）
        case main
        /// 第 4 步：设置窗口里查找表的键吞掉，不发提示音、不动主窗口（KC-19）
        case swallow
        /// 第 4 步：设置窗口里的方向键、Home / End、PageUp / PageDown、空格（不带或只带 ⇧）直接交给窗口里的控件
        /// （滚动、选项、勾选），绕过菜单栏：它们现在是“上一个”等动作的键（8.37 KO-08）
        case window
        /// 放行（设置窗口里不在查找表的键、其他窗口、主窗口上有 sheet）
        case pass
    }

    /// 文字编辑用的 ⌘ 键里要改发动作的那几个（按布局打出的字母认，不按键码：法文键盘上 ⌘A 在美式 Q 的位置）
    nonisolated static func textAction(_ chord: KeyChord) -> TextAction? {
        guard case .char(let c) = chord.key else { return nil }
        switch (c, chord.mods) {
        case ("x", [.command]): return .cut
        case ("c", [.command]): return .copy
        case ("v", [.command]): return .paste
        case ("a", [.command]): return .selectAll
        case ("z", [.command]): return .undo
        case ("z", [.command, .shift]): return .redo
        default: return nil
        }
    }

    /// 控件自己用的键：方向键、Home / End、PageUp / PageDown、空格，不带修饰键或只带 ⇧（8.37 KO-08）
    nonisolated static func isNavigation(_ chord: KeyChord) -> Bool {
        guard case .code(let c) = chord.key, chord.mods.subtracting(.shift).isEmpty else { return false }
        return [KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down, KeyCode.home, KeyCode.end,
                KeyCode.pageUp, KeyCode.pageDown, KeyCode.space].contains(c)
    }

    /// 主窗口上开着弹层时，一次按键给谁
    enum PopoverDecision: Equatable, Sendable { case popover, menu, swallow }

    /// 带 ⌘ 的照常给菜单栏。删除、评星、⌥1 送到常用文件夹这些键一律不动后面的照片
    nonisolated static func decideOverPopover(_ chord: KeyChord) -> PopoverDecision {
        if belongsToPopover(chord) { return .popover }
        return chord.mods.contains(.command) ? .menu : .swallow
    }

    /// 主窗口上最后打开的弹层。标签面板和相机预览的键由 `handleKey` 管，不算
    func frontPopover(model: BrowserModel) -> NSWindow? {
        guard !model.popoverHandledByModel, let main = mainWindow else { return nil }
        return popovers.front(over: main)
    }

    /// 弹层里的列表和选项自己用的键：移动、确认、取消、换焦点，不带修饰键或只带 ⇧
    nonisolated static func belongsToPopover(_ chord: KeyChord) -> Bool {
        if isNavigation(chord) { return true }
        guard case .code(let c) = chord.key, chord.mods.subtracting(.shift).isEmpty else { return false }
        return [KeyCode.escape, KeyCode.tab, KeyCode.returnKey, KeyCode.keypadEnter].contains(c)
    }

    /// 判断这次按键交给谁（技术方案第一部分 3.4 的表）
    nonisolated static func decide(_ chord: KeyChord, context: Context) -> Decision {
        // 1 录键：按键发生在设置窗口
        if context.recording, context.window == .settings { return .recorder }
        if context.frameEditing, context.window == .main(hasSheet: false), context.textFieldFocused,
           chord == KeyChord(.code(KeyCode.escape)) { return .textField(.endEditing) }
        // 2 输入框有焦点：⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z 一律改发给输入框，不管在不在查找表里（v0.8 RV-04）——
        // “编辑”菜单换掉了剪切、粘贴，不改发的话 ⌘V 什么都不做，⌘C ⌘Z 会落到主窗口变成拷贝文件、撤销删除。
        // 别的键只在查找表里（会被菜单抢的那些）时才绕道：不带 ⌘ 的、文字编辑用的 ⌘ 键直接给输入框。
        // 回车、Esc 不在查找表里，照常走窗口的默认按钮
        if context.textFieldFocused, let action = textAction(chord) { return .textField(.action(action)) }
        if context.textFieldFocused, context.inKeymap {
            if !chord.mods.contains(.command) || KeyBindings.textEditingChords.contains(chord) { return .textField(.sendEvent) }
        }
        switch context.window {
        // 3 主窗口，没有 sheet
        case .main(hasSheet: false)?: return .main
        // 4 设置窗口（不在录键）：查找表的键吞掉，方向键这类给窗口里的控件；⌘W、⌘Q、⌘, 等照常
        case .settings?:
            guard context.inKeymap else { return .pass }
            return isNavigation(chord) ? .window : .swallow
        // 5 其他窗口（主窗口上的 sheet、打开面板、关于窗口等）
        default: return .pass
        }
    }

    /// 装上监听（`applicationDidFinishLaunching`）。装过就不再装
    func install() {
        guard token == nil else { return }
        popovers.onChange = { BrowserModel.shared.refreshMainWindowIsKey() }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            KeyRouter.shared.route(event)
        }
    }

    /// 一次按键：返回 nil 吞掉，返回事件放行
    func route(_ event: NSEvent, model: BrowserModel = .shared) -> NSEvent? {
        // 下拉列表开着：焦点还在按钮上，方向键、回车、Esc 先给列表（VA5-90）
        if YilanDropdownPresenter.shared.handle(event) { return nil }
        let store = model.keymapStore
        let chord = KeyChord(event, layout: store.layout)
        let window = event.window
        // 弹层开着：弹层自己用的键直接给它，绕过菜单栏和主窗口，每次 Esc 只退一层（VA5-49、VA5-57）。
        // macOS 15 上弹层不会自己成为按键窗口，按键算在主窗口或外面一层弹层上，里面也没有焦点，先让它接管键盘
        if let window, let popover = frontPopover(model: model),
           window === mainWindow || popovers.contains(window) {
            switch Self.decideOverPopover(chord) {
            case .popover:
                if !popover.isKeyWindow { popover.makeKey() }
                PopoverKeyStop.send(event, to: popover)
                return nil
            case .swallow: return nil
            // 放行给菜单栏。动照片的菜单项这时停用（`mainWindowIsKey`）
            case .menu: return event
            }
        }
        let context = Context(recording: recorder?.isRecording ?? false, window: kind(of: window),
                              textFieldFocused: window?.firstResponder is NSText,
                              inKeymap: store.match(event.keyCode, chord.mods) != nil,
                              frameEditing: model.frameRequest != nil)
        switch Self.decide(chord, context: context) {
        case .recorder:
            recorder?.handle(event)
            return nil
        case .textField(.sendEvent), .window:
            window?.sendEvent(event)
            return nil
        case .textField(.action(let action)):
            NSApp.sendAction(action.selector, to: nil, from: nil)
            return nil
        case .textField(.endEditing):
            guard !event.isARepeat else { return nil }
            if let text = window?.firstResponder as? NSTextView, text.hasMarkedText() {
                // 输入法组字时只撤掉候选，不再把这次 Esc 传给相框。
                text.keyDown(with: event)
            } else if model.sidebar.overlayOpen {
                model.frameBack()
            } else {
                if model.sidebar.explorer.editing { _ = model.sidebar.explorer.escape() }
                window?.makeFirstResponder(nil)
            }
            return nil
        case .main:
            // 按任意键铺满的提示立刻消失，这次按键照常起作用（VX-38）
            model.dismissFillHint()
            let handled = model.handleKey(event) {
                guard let target = filterFocus else { return }
                guard target.containsFocus else { target.enter(); return }
                // 同设置窗口的 .window：绕过主菜单中前进、后退等同键命令。
                window?.sendEvent(event)
            }
            guard handled else { return event }
            // 路径菜单开着时执行了键（⌃⌘S 等）：照常执行，并关掉菜单（v0.8 GO-92）
            PathMenu.closeIfOpen()
            return nil
        case .swallow:
            return nil
        case .pass:
            return event
        }
    }

    private func kind(of window: NSWindow?) -> WindowKind? {
        guard let window else { return nil }
        if window === mainWindow { return .main(hasSheet: window.attachedSheet != nil) }
        if SettingsWindow.shared.owns(window) { return .settings }
        return .other
    }
}

/// 弹层里没人接的键到这里为止。不拦的话，窗口会拿它去菜单栏找同键命令，方向键就把照片翻走了
@MainActor
final class PopoverKeyStop: NSResponder {
    private static let windowKeys: Set<UInt16> = [KeyCode.escape, KeyCode.tab]

    override func keyDown(with event: NSEvent) {
        // Esc 没人接时由弹层窗口收起，Tab 换焦点也是窗口自己做的
        if Self.windowKeys.contains(event.keyCode) { nextResponder?.keyDown(with: event) }
    }

    /// 只在送这一次键时接在弹层窗口前面，送完还原
    static func send(_ event: NSEvent, to popover: NSWindow) {
        guard let focused = popover.firstResponder, focused !== popover else {
            // 焦点不在任何控件上：移动和确认没有对象，不送
            if windowKeys.contains(event.keyCode) { popover.sendEvent(event) }
            return
        }
        var last = focused
        while let next = last.nextResponder, next !== popover { last = next }
        let stop = PopoverKeyStop(), next = last.nextResponder
        stop.nextResponder = next
        last.nextResponder = stop
        popover.sendEvent(event)
        if last.nextResponder === stop { last.nextResponder = next }
        withExtendedLifetime(stop) {}
    }
}

/// 记着哪些系统弹层开着。弹层的窗口不一定成为按键窗口，要靠它的打开、关闭通知
@MainActor
final class OpenPopovers {
    private struct Entry { weak var popover: NSPopover? }
    private var entries: [Entry] = []
    private var tokens: [any NSObjectProtocol] = []
    /// 弹层打开后、关闭前各调一次
    var onChange: () -> Void = {}

    init(center: NotificationCenter = .default) {
        tokens.append(center.addObserver(forName: NSPopover.didShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange() }
        })
        tokens.append(center.addObserver(forName: NSPopover.willShowNotification, object: nil, queue: .main) { [weak self] note in
            let popover = note.object as? NSPopover
            MainActor.assumeIsolated { self?.opened(popover) }
        })
        tokens.append(center.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            let popover = note.object as? NSPopover
            MainActor.assumeIsolated {
                self?.closed(popover)
                // 弹层和主窗口共用焦点。带着焦点关掉时，系统会去主窗口另找一个输入框，键盘就进了“查找文件夹”（B18）
                // 焦点也可能在主窗口或外层弹层里，那就不动
                if let window = popover?.contentViewController?.view.window,
                   (window.firstResponder as? NSView)?.window === window { window.makeFirstResponder(nil) }
                self?.onChange()
            }
        })
    }

    private func opened(_ popover: NSPopover?) {
        closed(popover)
        entries.append(Entry(popover: popover))
    }

    private func closed(_ popover: NSPopover?) {
        entries.removeAll { $0.popover == nil || $0.popover === popover }
    }

    /// 是不是某个开着的弹层的窗口。弹层里再开一层时，按键可能还算在外面那层
    func contains(_ window: NSWindow) -> Bool {
        entries.contains { $0.popover?.contentViewController?.view.window === window }
    }

    /// 压在这个窗口上、最后打开的弹层的窗口
    func front(over window: NSWindow) -> NSWindow? {
        entries.reversed().lazy.compactMap { $0.popover?.contentViewController?.view.window }.first { popover in
            var parent = popover.parent
            while let next = parent, next !== window { parent = next.parent }
            return parent === window
        }
    }
}
