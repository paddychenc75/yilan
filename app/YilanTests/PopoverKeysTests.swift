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
}
