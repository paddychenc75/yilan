import AppKit
import SwiftUI
import Testing
@testable import Yilan

@Suite("双击标题栏（B1）")
struct TitleBarDoubleClickTests {
    @MainActor
    @Test("VA1 顶栏的空白区覆盖网格，向下及全屏时不截获画布事件")
    func hitArea() throws {
        let size = CGSize(width: 1152, height: 720)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for mode: StageMode in [.normal, .fullScreen] {
            let bar = RootView().topBar(StageLayout(size: size, mode: mode, panelOpen: false))
            let host = NSHostingView(rootView: bar)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func hitsDrag(_ y: CGFloat) -> Bool {
                let p = CGPoint(x: size.width / 2, y: host.isFlipped ? y : size.height - y)
                return host.hitTest(host.convert(p, to: host.superview)) is WindowDragStrip.StripView
            }
            #expect(hitsDrag(28) == (mode == .normal))
            #expect(!hitsDrag(Theme.titleBarHeight + 2))
        }
    }

    @MainActor
    @Test("VA5 独立返回、选择按钮的玻璃边缘归按钮，空白仍可拖动窗口")
    func glassEdges() throws {
        let model = try T5.model(try MetaFixtures.copy(["aurora.jpg"]))
        model.setViewMode(.grid, remember: false)
        let root = RootView(model: model)
        for width: CGFloat in [640, 1440] {
            model.sidebarLayoutChanged(windowWidth: width)
            let size = CGSize(width: width - model.sidebarPresentation.inset, height: 440)
            let plan = root.toolbarLayout(size)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let host = NSHostingView(rootView: root.topBar(StageLayout(size: size, mode: .normal, panelOpen: false)))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? {
                let point = CGPoint(x: x, y: host.isFlipped ? y : size.height - y)
                return host.hitTest(host.convert(point, to: host.superview))
            }
            let center = Theme.titleBarHeight / 2
            #expect(hit(4, center) is WindowDragStrip.StripView)
            let selectionX = size.width - plan.trailing - plan.selectionWidth
            for (left, span) in [(plan.leading, ViewingToolbarLayout.back), (selectionX, plan.selectionWidth)] {
                for (x, y) in [(left + 1, center), (left + span - 1, center),
                               (left + span / 2, center - 17), (left + span / 2, center + 17)] {
                    let target = try #require(hit(x, y))
                    #expect(!(target is WindowDragStrip.StripView))
                }
            }
        }
    }

    private func defaults(_ values: [String: Any]) -> UserDefaults {
        let name = "yilan-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        for (k, v) in values { d.set(v, forKey: k) }
        return d
    }

    @Test("按系统设置的四种值")
    func actions() {
        #expect(TitleBarDoubleClick.action(defaults: defaults(["AppleActionOnDoubleClick": "Maximize"])) == .zoom)
        #expect(TitleBarDoubleClick.action(defaults: defaults(["AppleActionOnDoubleClick": "Fill"])) == .fill)
        #expect(TitleBarDoubleClick.action(defaults: defaults(["AppleActionOnDoubleClick": "Minimize"])) == .minimize)
        #expect(TitleBarDoubleClick.action(defaults: defaults(["AppleActionOnDoubleClick": "None"])) == .none)
    }

    @Test("没设过或不认识的值时是缩放")
    func fallback() {
        #expect(TitleBarDoubleClick.action(defaults: defaults([:])) == .zoom)
        #expect(TitleBarDoubleClick.action(defaults: defaults(["AppleActionOnDoubleClick": "Something"])) == .zoom)
    }

    @Test("判断是否已经铺满")
    func filled() {
        let target = NSRect(x: 0, y: 80, width: 1440, height: 795)
        #expect(TitleBarDoubleClick.isFilled(NSRect(x: 1, y: 80, width: 1439, height: 795), in: target))
        #expect(!TitleBarDoubleClick.isFilled(NSRect(x: 100, y: 100, width: 1280, height: 700), in: target))
    }
}
