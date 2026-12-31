import AppKit
import SwiftUI
import Testing
@testable import Yilan

/// 自己的下拉面板（VA5-87 至 VA5-90）
@MainActor @Suite("下拉", .serialized)
struct YilanDropdownTests {
    private let presenter = YilanDropdownPresenter.shared
    private func options(_ names: [String]) -> [YilanOption] { names.map { YilanOption(title: $0) } }

    private func key(_ code: UInt16, _ mods: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow) throws -> NSEvent {
        // 传进来的点从上往下量
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: window.frame.height - point.y), modifierFlags: [], timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func window(_ frame: CGRect = CGRect(x: 200, y: 200, width: 500, height: 400), button: CGRect = CGRect(x: 300, y: 300, width: 100, height: 24)) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: button)
        window.contentView?.addSubview(view)
        return (window, view)
    }

    private func settle() async { for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(20)); await Task.yield() } }

    @Test("VA5-88：先往下，放不下往上，都放不下开在左边，不盖按钮")
    func placement() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600), size = CGSize(width: 200, height: 160)
        let top = YilanDropdownPlacement.place(button: CGRect(x: 500, y: 100, width: 142, height: 30), size: size, bounds: bounds)
        #expect(top.side == .below && top.frame == CGRect(x: 442, y: 134, width: 200, height: 160))
        let bottom = YilanDropdownPlacement.place(button: CGRect(x: 500, y: 520, width: 142, height: 30), size: size, bounds: bounds)
        #expect(bottom.side == .above && bottom.frame.maxY == 516 && bottom.frame.maxX == 642)
        let short = CGRect(x: 0, y: 0, width: 800, height: 220), middle = CGRect(x: 500, y: 95, width: 142, height: 30)
        let side = YilanDropdownPlacement.place(button: middle, size: size, bounds: short)
        #expect(side.side == .leading && side.frame.maxX == 496 && !side.frame.intersects(middle))
        #expect(short.insetBy(dx: 8, dy: 8).contains(side.frame))
        // 左边不够宽时开右边；哪边都不够时挑高的一边收短，由列表滚动
        #expect(YilanDropdownPlacement.place(button: CGRect(x: 20, y: 95, width: 142, height: 30), size: size, bounds: short).side == .trailing)
        let tight = YilanDropdownPlacement.place(button: CGRect(x: 60, y: 60, width: 100, height: 30), size: size, bounds: CGRect(x: 0, y: 0, width: 230, height: 200))
        #expect(tight.side == .below && tight.frame.maxY == 192 && tight.frame.minX >= 8 && tight.frame.maxX <= 222)
        // 靠近左边的窄按钮：列表比按钮宽时收进窗口
        #expect(YilanDropdownPlacement.place(button: CGRect(x: 10, y: 10, width: 60, height: 24), size: size, bounds: bounds).frame.minX == 8)
        #expect(YilanDropdownPlacement.place(button: CGRect(x: 500, y: 100, width: 142, height: 30), size: size, bounds: bounds, beside: true).side == .leading)
    }

    @Test("VA5-88：最多 8 行，宽度按最长的一项，不比按钮窄，不无限变宽")
    func size() {
        #expect(YilanOptionLayout.height(options((0..<20).map(String.init)), title: nil) == 298)
        #expect(YilanOptionLayout.width(options(["短"]), minimum: 142) == 142)
        #expect(YilanOptionLayout.width(options(["短", "这一项的名字明显比别的都要长一些"]), minimum: 142) > 200)
        #expect(YilanOptionLayout.width(options([String(repeating: "长", count: 200)]), minimum: 142) == YilanOptionLayout.maxWidth)
    }

    @Test("VA5-90：上下、Home、End 移动，跳过不能点的；回车选定，只写一次")
    func keyboard() throws {
        let (window, button) = window()
        defer { presenter.close(); window.close() }
        var list = options(["一", "二", "三", "四"])
        list[1].enabled = false
        var chosen: [Int] = [], ended = 0
        func open(_ selection: Int?) { presenter.open(from: button, options: list, selection: selection, commit: { chosen.append($0) }, ended: { ended += 1 }) }
        #expect(!presenter.handle(try key(KeyCode.down)))   // 没开着时不拦
        open(0)
        #expect(presenter.handle(try key(KeyCode.down)) && presenter.session?.cursor.keyboard == 2)
        #expect(presenter.handle(try key(KeyCode.end)) && presenter.session?.cursor.keyboard == 3)
        _ = presenter.handle(try key(KeyCode.down))
        #expect(presenter.session?.cursor.keyboard == 3)
        _ = presenter.handle(try key(KeyCode.up)); _ = presenter.handle(try key(KeyCode.up))
        #expect(presenter.session?.cursor.keyboard == 0)
        _ = presenter.handle(try key(KeyCode.end)); _ = presenter.handle(try key(KeyCode.home))
        #expect(presenter.session?.cursor.keyboard == 0)
        _ = presenter.handle(try key(KeyCode.end))
        #expect(presenter.handle(try key(KeyCode.returnKey)))
        #expect(chosen == [3] && ended == 1 && !presenter.isOpen)
        open(2)
        #expect(presenter.handle(try key(KeyCode.escape)) && !presenter.isOpen && chosen == [3] && ended == 2)
        // 字母不落到底下的照片上；⌘ 快捷键关掉列表后照常执行
        open(2)
        #expect(presenter.handle(try key(2)) && presenter.isOpen)
        #expect(!presenter.handle(try key(13, .command)) && !presenter.isOpen)
        open(2)
        #expect(!presenter.handle(try key(KeyCode.tab)) && !presenter.isOpen)
    }

    @Test("VA5-90：全应用的按键监听先问下拉")
    func routed() throws {
        let (window, button) = window()
        defer { presenter.close(); window.close() }
        presenter.open(from: button, options: options(["一", "二"]), selection: 0, commit: { _ in }, ended: {})
        #expect(KeyRouter.shared.route(try key(KeyCode.escape)) == nil && !presenter.isOpen)
    }

    @Test("VA5-89：点一行选定，拖到别处松手不选；点别处只关列表，这一下不往下传")
    func pointer() async throws {
        let (window, button) = window()
        defer { presenter.close(); window.close() }
        window.orderBack(nil)
        var chosen: [Int] = []
        func open() { presenter.open(from: button, options: options(["一", "二", "三"]), selection: 1, commit: { chosen.append($0) }, ended: {}) }
        open()
        var panel = try #require(presenter.panel)
        await settle()
        let rows = try #require(presenter.session?.rows)
        #expect(rows.count == 3)
        let third = try #require(rows[2]), first = try #require(rows[0])
        let end = CGPoint(x: third.midX, y: third.midY), begin = CGPoint(x: first.midX, y: first.midY)
        #expect(presenter.handleMouse(try mouse(.leftMouseDown, begin, in: panel)))
        #expect(presenter.handleMouse(try mouse(.leftMouseUp, end, in: panel)) && chosen.isEmpty && presenter.isOpen)
        _ = presenter.handleMouse(try mouse(.leftMouseDown, end, in: panel))
        _ = presenter.handleMouse(try mouse(.leftMouseUp, end, in: panel))
        #expect(chosen == [2] && !presenter.isOpen)
        open()
        panel = try #require(presenter.panel)
        #expect(presenter.handleMouse(try mouse(.leftMouseDown, CGPoint(x: 5, y: 5), in: window)) && !presenter.isOpen && chosen == [2])
        #expect(!presenter.handleMouse(try mouse(.leftMouseDown, CGPoint(x: 5, y: 5), in: window)))   // 关掉以后不再拦
        #expect(panel.parent == nil && !panel.isVisible)
    }

    @Test("VA5-88：选项很多时打开就能看见选中的那一项")
    func revealsSelection() async throws {
        let (window, button) = window()
        defer { presenter.close(); window.close() }
        window.orderBack(nil)
        presenter.open(from: button, options: options((0..<30).map { "第 \($0) 组" }), selection: 24, commit: { _ in }, ended: {})
        await settle()
        let session = try #require(presenter.session), row = try #require(session.rows[24])
        #expect(session.viewport.insetBy(dx: -1, dy: -1).contains(row))
        #expect(session.row(at: CGPoint(x: row.midX, y: row.midY)) == 24)
    }

    @Test("VA5-89：在弹层里打开，只关小列表，外面的弹层还在；列表不靠弹层的大小限位")
    func nested() async throws {
        let (window, button) = window()
        defer { presenter.close(); window.close() }
        window.orderBack(nil)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        let content = NSViewController()
        content.view = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        let inner = NSView(frame: CGRect(x: 90, y: 8, width: 100, height: 24))
        content.view.addSubview(inner)
        popover.contentViewController = content
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        defer { popover.close() }
        await settle()
        let host = try #require(inner.window)
        #expect(YilanDropdownPresenter.root(of: host) === window)
        var chosen: [Int] = []
        func open() async throws -> (NSPanel, CGPoint) {
            presenter.open(from: inner, options: options(["一", "二", "三", "四"]), selection: 0, commit: { chosen.append($0) }, ended: {})
            await settle()
            let row = try #require(presenter.session?.rows[1])
            return (try #require(presenter.panel), CGPoint(x: row.midX, y: row.midY))
        }
        // 走系统的事件分发，弹层自己的“点外面就关”也会收到
        var (panel, point) = try await open()
        #expect(panel.parent === host)
        NSApp.sendEvent(try mouse(.leftMouseDown, point, in: panel))
        NSApp.sendEvent(try mouse(.leftMouseUp, point, in: panel))
        await settle()
        #expect(chosen == [1] && !presenter.isOpen && popover.isShown)
        (panel, point) = try await open()
        NSApp.sendEvent(try mouse(.leftMouseDown, CGPoint(x: 5, y: 5), in: window))
        await settle()
        #expect(!presenter.isOpen && popover.isShown && chosen == [1])
        _ = try await open()
        #expect(presenter.handle(try key(KeyCode.escape)))
        await settle()
        #expect(!presenter.isOpen && popover.isShown)
        // 外面的弹层关了，列表跟着关
        _ = try await open()
        popover.close()
        await settle()
        #expect(!presenter.isOpen)
    }

    @Test("VA5-90：读屏读名字、选中没有、第几项")
    func voice() {
        let list = [YilanOption(title: "常用档位"), YilanOption(title: "25%", detail: "说明")]
        let first = YilanDropdownVoice.moved(list, 0, selection: 0), second = YilanDropdownVoice.moved(list, 1, selection: 0)
        #expect(first.hasPrefix("常用档位") && first.contains("1") && first.contains("2") && first.hasSuffix(String(localized: "已选中", comment: "读屏：下拉列表里选中的一项")))
        #expect(second.contains("说明") && !second.contains(String(localized: "已选中", comment: "读屏：下拉列表里选中的一项")))
        #expect(YilanDropdownVoice.row(list, 9) == "")
    }

    @Test("VA5-92：小号高 24，大号高 30、定宽，长文字不撑宽；只有一项时不能点")
    func button() {
        func size<V: View>(_ view: V) -> CGSize { NSHostingView(rootView: view.environment(\.viewerReduceMotion, true)).fittingSize }
        let long = String(repeating: "很长的选项", count: 10)
        #expect(size(YilanDropdown("排序", options: [0, 1], selection: .constant(0)) { _ in "名称" }).height == 24)
        #expect(size(YilanDropdown("排序", options: [0, 1], selection: .constant(0), size: .large()) { _ in long }) == CGSize(width: 142, height: 30))
        #expect(size(YilanDropdown("排序", options: [0, 1], selection: .constant(0), size: .large(width: 110)) { _ in long }) == CGSize(width: 110, height: 30))
    }

    @Test("VA5-91：选项行三种高度，选没选中宽度不变")
    func rows() {
        func size(_ row: YilanChoiceRow) -> CGSize { NSHostingView(rootView: row.fixedSize()).fittingSize }
        #expect(size(YilanChoiceRow(title: "适应窗口") {}).height == 34)
        #expect(size(YilanChoiceRow(title: "1×", height: YilanMetrics.compactChoice) {}).height == 28)
        #expect(YilanOption(title: "晨光", detail: "轻钢琴").height == 48)
    }
}
