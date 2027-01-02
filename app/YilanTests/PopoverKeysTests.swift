import AppKit
import Testing
@testable import Yilan

// 0.9 发版前在 macOS 15 上测出：弹层开着时按键算在主窗口上，Esc 连外层一起退，方向键翻走照片（VA5-48、VA5-49、VA5-57）

/// 数一数有多少键走到了窗口末端。真窗口走到这一步会去菜单栏找同键命令
private final class CountingWindow: NSWindow {
    var reached: [UInt16] = []
    override func keyDown(with event: NSEvent) { reached.append(event.keyCode) }
}

private final class KeyView: NSView {
    var got: [UInt16] = []
    var takes: Set<UInt16> = []
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        got.append(event.keyCode)
        if !takes.contains(event.keyCode) { super.keyDown(with: event) }
    }
}

@MainActor
@Suite("弹层开着时的按键")
struct PopoverKeysTests {
    private func window() -> CountingWindow {
        let window = CountingWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func key(_ code: UInt16) throws -> NSEvent {
        let text = code == KeyCode.tab ? "\t" : ""
        return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                      context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    @Test("移动、确认、取消、换焦点的键归弹层，带 ⌘ 的和单键命令不归")
    func whichKeys() {
        let codes = [KeyCode.escape, KeyCode.tab, KeyCode.returnKey, KeyCode.keypadEnter, KeyCode.space, KeyCode.left, KeyCode.right,
                     KeyCode.up, KeyCode.down, KeyCode.home, KeyCode.end, KeyCode.pageUp, KeyCode.pageDown]
        for code in codes {
            #expect(KeyRouter.belongsToPopover(KeyChord(.code(code), [])))
            #expect(KeyRouter.belongsToPopover(KeyChord(.code(code), .shift)))
            #expect(!KeyRouter.belongsToPopover(KeyChord(.code(code), .command)))
            #expect(!KeyRouter.belongsToPopover(KeyChord(.code(code), .option)))
        }
        #expect(!KeyRouter.belongsToPopover(KeyChord(.char("t"), [])))
        #expect(!KeyRouter.belongsToPopover(KeyChord(.code(KeyCode.delete), [])))
    }

    @Test("弹层开着时，删除、评星、单键和 ⌥ 键不动后面的照片，⌘ 组合键交给菜单栏")
    func keysBehindPopover() {
        let swallowed: [KeyChord] = [KeyChord(.code(KeyCode.delete), []), KeyChord(.code(KeyCode.forwardDelete), []), KeyChord(.char("t"), []),
                                     KeyChord(.code(18), []), KeyChord(.code(18), .option), KeyChord(.code(18), .control)]
        for chord in swallowed { #expect(KeyRouter.decideOverPopover(chord) == .swallow, "\(chord)") }
        #expect(KeyRouter.decideOverPopover(KeyChord(.code(KeyCode.delete), .command)) == .menu)
        #expect(KeyRouter.decideOverPopover(KeyChord(.char(","), .command)) == .menu)
        #expect(KeyRouter.decideOverPopover(KeyChord(.code(KeyCode.escape), [])) == .popover)
    }

    @Test("弹层里没人接的方向键到不了窗口末端，Esc 和 Tab 照常到，送完还原响应链")
    func unhandledKeysStop() throws {
        let window = window(), view = KeyView()
        window.contentView = view
        view.takes = [KeyCode.down]
        #expect(window.makeFirstResponder(view))
        var last: NSResponder = view
        while let next = last.nextResponder, next !== window { last = next }
        let codes = [KeyCode.down, KeyCode.right, KeyCode.space, KeyCode.tab, KeyCode.escape]
        for code in codes { PopoverKeyStop.send(try key(code), to: window) }
        #expect(view.got == codes)
        #expect(window.reached == [KeyCode.tab, KeyCode.escape])
        #expect(last.nextResponder === window)
    }

    @Test("弹层里没有焦点时，方向键和空格不送，Esc 仍能收起")
    func nothingFocused() throws {
        let window = window()
        window.makeFirstResponder(nil)
        for code in [KeyCode.right, KeyCode.space, KeyCode.returnKey, KeyCode.escape] { PopoverKeyStop.send(try key(code), to: window) }
        #expect(window.reached == [KeyCode.escape])
    }

    @Test("只认压在这个窗口上、还开着的弹层，取最后打开的")
    func frontPopover() {
        let center = NotificationCenter(), popovers = OpenPopovers(center: center)
        let main = window(), other = window(), first = window(), second = window()
        func popover(in host: NSWindow) -> NSPopover {
            let popover = NSPopover(), controller = NSViewController()
            controller.view = NSView()
            host.contentView = controller.view
            popover.contentViewController = controller
            return popover
        }
        let a = popover(in: first), b = popover(in: second)
        main.addChildWindow(first, ordered: .above)
        first.addChildWindow(second, ordered: .above)
        defer { first.removeChildWindow(second); main.removeChildWindow(first) }
        #expect(popovers.front(over: main) == nil)
        var changes = 0
        popovers.onChange = { changes += 1 }
        center.post(name: NSPopover.willShowNotification, object: a)
        #expect(popovers.front(over: main) === first)
        center.post(name: NSPopover.willShowNotification, object: b)
        #expect(popovers.front(over: main) === second)
        // 两层都开着时，按键算在外面一层也认得，键给里面一层
        #expect(popovers.contains(first) && popovers.contains(second) && !popovers.contains(main))
        #expect(popovers.front(over: other) == nil)
        center.post(name: NSPopover.willCloseNotification, object: b)
        #expect(popovers.front(over: main) === first && !popovers.contains(second))
        center.post(name: NSPopover.willCloseNotification, object: a)
        #expect(popovers.front(over: main) == nil)
        #expect(changes == 2)
        center.post(name: NSPopover.didShowNotification, object: a)
        #expect(changes == 3)
    }

    // MARK: - 关掉弹层以后焦点去哪（0.9.1 B18）

    /// 记下打完字有没有交出来
    private final class Typing: NSObject, NSTextFieldDelegate {
        var ended: [String] = []
        func controlTextDidEndEditing(_ note: Notification) {
            ended.append((note.object as? NSTextField)?.stringValue ?? "")
        }
    }

    /// 主窗口里一个输入框（相当于“查找文件夹”）和一个锚点，真的系统弹层挂在锚点上。
    /// 窗口要有标题栏，弹层才和它共用焦点。都是全透明的，不成为键盘窗口
    @MainActor private struct Stage {
        let main: NSWindow, search: NSTextField, searching = Typing()
        let popover = NSPopover(), inside: NSView
        let watcher = OpenPopovers()

        init(inside: NSView) {
            self.inside = inside
            main = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered, defer: false)
            main.isReleasedWhenClosed = false
            main.alphaValue = 0
            main.ignoresMouseEvents = true
            search = NSTextField(frame: NSRect(x: 10, y: 260, width: 120, height: 24))
            search.isAutomaticTextCompletionEnabled = false
            search.delegate = searching
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            content.addSubview(search)
            main.contentView = content
            main.orderFront(nil)
            main.makeFirstResponder(nil)
            searching.ended = []   // 窗口一显示，输入框会先拿一次焦点，不算
            Self.fill(popover, inside)
        }

        func open() throws -> NSWindow { try Self.show(popover, on: try #require(main.contentView)) }

        static func fill(_ popover: NSPopover, _ inside: NSView) {
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 80))
            inside.frame = NSRect(x: 10, y: 20, width: 120, height: 24)
            controller.view.addSubview(inside)
            popover.contentViewController = controller
            popover.animates = false
        }

        static func show(_ popover: NSPopover, on anchor: NSView) throws -> NSWindow {
            popover.show(relativeTo: NSRect(x: 20, y: 5, width: 20, height: 10), of: anchor, preferredEdge: .minY)
            let window = try #require(popover.contentViewController?.view.window)
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            return window
        }
    }

    /// 弹层和主窗口共用焦点。带着焦点关掉，系统就去主窗口另找一个输入框，键盘进了“查找文件夹”
    @Test("弹层里有焦点时关掉，键盘不会跑进主窗口的输入框")
    func closingDropsFocus() throws {
        let stage = Stage(inside: KeyView())
        defer { stage.main.close() }
        let window = try stage.open()
        #expect(window.makeFirstResponder(stage.inside))
        #expect(stage.main.firstResponder === stage.inside, "没有共用焦点，这条测不到")
        stage.popover.close()
        #expect(stage.main.firstResponder === stage.main, "焦点到了 \(String(describing: stage.main.firstResponder))")
    }

    /// 相框里打着署名，开关“拍摄参数”就是这样。弹层报的焦点其实在主窗口里，不能放掉
    @Test("主窗口里正在打字，开关一个没有焦点的弹层，光标还在")
    func closingKeepsTyping() throws {
        let stage = Stage(inside: NSView())
        defer { stage.main.close() }
        #expect(stage.main.makeFirstResponder(stage.search))
        let editor = try #require(stage.main.firstResponder as? NSTextView)
        editor.insertText("署名", replacementRange: editor.selectedRange())
        #expect(try stage.open().firstResponder === editor, "没有共用焦点，这条测不到")
        stage.popover.close()
        #expect(stage.main.firstResponder === editor && stage.searching.ended.isEmpty && editor.string == "署名")
    }

    @Test("两层弹层，焦点已经还给外层再关里层，外层留着焦点")
    func closingInnerKeepsOuter() throws {
        let stage = Stage(inside: KeyView()), inner = NSPopover(), row = KeyView()
        defer { stage.main.close() }
        Stage.fill(inner, row)
        let outside = try stage.open(), inside = try Stage.show(inner, on: stage.inside)
        #expect(inside.makeFirstResponder(row))
        #expect(outside.makeFirstResponder(stage.inside))
        #expect(inside.firstResponder === stage.inside, "没有共用焦点，这条测不到")
        inner.close()
        #expect(stage.popover.isShown && outside.firstResponder === stage.inside)
        stage.popover.close()
        #expect(stage.main.firstResponder === stage.main)
    }

    @Test("弹层的输入框里打着字关掉，打好的字交出来，只交一次")
    func closingCommitsTyping() throws {
        let field = NSTextField(), typing = Typing()
        field.isAutomaticTextCompletionEnabled = false
        field.delegate = typing
        let stage = Stage(inside: field)
        defer { stage.main.close() }
        let window = try stage.open()
        #expect(window.makeFirstResponder(field))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("海边", replacementRange: editor.selectedRange())
        typing.ended = []
        stage.popover.close()
        #expect(typing.ended == ["海边"] && field.stringValue == "海边")
    }
}
