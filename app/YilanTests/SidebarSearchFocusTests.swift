import AppKit
import SwiftUI
import Testing
@testable import Yilan

/// 0.9 发版前审核第 4、13 条：用真的侧栏搜索框（窗口不显示）
@MainActor
@Suite("VA3-25：侧栏查找让出键盘，拼音候选时的 Esc 归输入法", .serialized)
struct SidebarSearchFocusTests {
    private struct Host {
        let model: BrowserModel
        let window: NSWindow
        let folder: URL
        var editor: NSTextView? { window.firstResponder as? NSTextView }
    }

    private func make() async throws -> Host {
        let folder = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        let model = try GridFolderFixture.model(folder)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let header = SidebarLocationsHeader(model: model, explorer: model.sidebar.explorer, short: false)
            .frame(width: 220).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        window.contentView = NSHostingView(rootView: header)
        window.contentView?.layoutSubtreeIfNeeded()
        model.window = window
        return Host(model: model, window: window, folder: folder)
    }

    private func fields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap(fields)
    }

    /// 点进搜索框打“旅行”
    private func type(_ host: Host) async throws -> NSTextField {
        let field = try #require(fields(in: host.window.contentView).first)
        try #require(host.window.makeFirstResponder(field))
        try #require(await T5.waitFor { host.model.sidebar.explorer.editing })
        try #require(host.editor).insertText("旅行", replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(await T5.waitFor { host.model.sidebar.explorer.query == "旅行" })
        return field
    }

    @Test("点搜索框里面不动，点外面让出键盘，文字留着")
    func clickOutside() async throws {
        let host = try await make()
        defer { GridFolderFixture.cleanup(host.folder); host.window.close() }
        let field = try await type(host)
        let inside = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        host.model.endSidebarSearch(clickedAt: inside, in: host.window)
        #expect(host.editor != nil && host.model.sidebar.explorer.editing)
        host.model.endSidebarSearch(clickedAt: NSPoint(x: 500, y: 100), in: host.window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(host.editor == nil && !host.model.sidebar.explorer.editing)
        #expect(host.model.sidebar.explorer.query == "旅行")
        // 还能再点回来接着打
        try #require(host.window.makeFirstResponder(field))
        #expect(await T5.waitFor { host.model.sidebar.explorer.editing })
    }

    @Test("真的用鼠标点：点框里还能接着打，点照片区键盘就还给照片，左键右键一样", arguments: [NSEvent.EventType.leftMouseDown, .rightMouseDown])
    func realClick(_ type: NSEvent.EventType) async throws {
        let host = try await make()
        let monitors = EventMonitors()
        monitors.install(model: host.model, window: { host.window })
        defer { monitors.remove(); GridFolderFixture.cleanup(host.folder); host.window.close() }
        host.window.alphaValue = 0
        host.window.orderBack(nil)
        let field = try await self.type(host)
        func click(_ point: NSPoint) async throws {
            let up: NSEvent.EventType = type == .leftMouseDown ? .leftMouseUp : .rightMouseUp
            // 先排好抬起：点进文字框会一直等它
            for kind in [up, type] {
                let event = try #require(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: host.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                if kind == up { NSApp.postEvent(event, atStart: false) } else { NSApp.sendEvent(event) }
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        if type == .leftMouseDown {
            try await click(field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil))
            #expect(host.editor != nil && host.model.sidebar.explorer.editing)
        }
        try await click(NSPoint(x: 500, y: 100))
        #expect(host.editor == nil && !host.model.sidebar.explorer.editing)
        #expect(host.model.sidebar.explorer.query == "旅行")
        let first = try #require(host.model.items.first)
        host.model.gridClick(first.url, command: false, shift: false)
        #expect(host.model.handleKey(try GridFolderFixture.key(KeyCode.right)))
        #expect(host.model.current == host.model.items[1])
    }

    @Test("打着字进大图（网格打开、从访达打开、按 G）都让出键盘，之后评星和翻页作用在照片上")
    func enterViewer() async throws {
        let host = try await make()
        defer { GridFolderFixture.cleanup(host.folder); host.window.close() }
        let m = host.model
        for way in 0..<3 {
            if !m.isGrid { m.setViewMode(.grid, remember: false) }
            _ = try await type(host)
            switch way {
            case 0: m.openFromGrid(m.items[0].url)
            case 1:
                m.open(m.items[0].url)
                await m.scanTask?.value
            default: m.toggleViewMode()
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(!m.isGrid && host.editor == nil && !m.sidebar.explorer.editing, "\(way)")
            m.sidebar.explorer.query = ""
        }
        let before = m.currentIndex
        #expect(m.handleKey(try GridFolderFixture.key(KeyCode.right)))
        #expect(m.currentIndex != before)
    }

    @Test("候选窗开着时按 Esc 不清搜索，选完字再按才清")
    func composing() async throws {
        let host = try await make()
        defer { GridFolderFixture.cleanup(host.folder); host.window.close() }
        _ = try await type(host)
        let editor = try #require(host.editor)
        let explorer = host.model.sidebar.explorer
        host.model.sidebar.userWantsVisible = true
        host.model.sidebarLayoutChanged(windowWidth: 1440)
        editor.setMarkedText("lv xing", selectedRange: NSRange(location: 7, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(editor.hasMarkedText())
        #expect(!host.model.handleKey(try GridFolderFixture.key(KeyCode.escape)))
        #expect(explorer.query.hasPrefix("旅行") && explorer.editing)
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.unmarkText()
        #expect(host.model.handleKey(try GridFolderFixture.key(KeyCode.escape)))
        #expect(explorer.query.isEmpty)
    }
}
