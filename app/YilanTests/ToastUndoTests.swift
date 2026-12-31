import AppKit
import SwiftUI
import Testing
@testable import Yilan

/// 0.9 发版前验收核对新发现的 20、21
@MainActor
@Suite("MO4-02、VA4-17：撤销只撤自己那一步，窄窗全选原位再点", .serialized)
struct ToastUndoTests {
    private func model(_ names: [String]) async throws -> (BrowserModel, URL) {
        let folder = try MetaFixtures.copy(names)
        let m = try T5.model(folder)
        m.settings.confirmBeforeDelete = false
        try #require(await T5.waitFor { m.ratingsLoaded })
        return (m, folder)
    }

    @Test("删掉甲、给乙评星：删除提示收起；点正在淡出的那条也不撤评星，⌘Z 两步各回各的")
    func laterOperation() async throws {
        let (m, folder) = try await model(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.setViewMode(.gallery)
        m.select(0)
        let gone = try #require(m.current)
        await m.performDelete(gone)
        let toast = try #require(m.toast)
        #expect(toast.action == .undoDelete && toast.undoID != nil)
        let rated = try #require(m.current)
        m.rateCurrent(4, fromKeyboard: false)
        await m.ratingWriter.waitUntilIdle()
        try #require(await T5.waitFor { m.pendingRatingWrites == 0 })
        #expect(m.toast?.undoID == nil)
        m.performToastAction(.undoDelete, of: toast)
        try await Task.sleep(for: .milliseconds(150))
        #expect(m.ratings[rated.url] == 4 && !m.items.contains { $0.url == gone.url })
        await m.undoLast()
        #expect(m.ratings[rated.url] == 0 && !m.items.contains { $0.url == gone.url })
        await m.undoLast()
        #expect(m.items.contains { $0.url == gone.url })
    }

    @Test("没有新操作时点提示上的“撤销”照旧放回来；按 ⌘Z 撤掉后提示一起收起")
    func ownOperation() async throws {
        let (m, folder) = try await model(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        for click in [true, false] {
            let gone = m.items[0]
            await m.performDelete(gone)
            let toast = try #require(m.toast)
            if click { m.performToastAction(.undoDelete, of: toast) } else { await m.undoLast() }
            #expect(await T5.waitFor { m.items.contains { $0.url == gone.url } && !m.trashBusy })
            #expect(m.toast?.undoID == nil)
        }
    }

    @Test("撤销记录的编号跟着增、删、满一百条走")
    func ids() {
        var history = UndoHistory()
        #expect(history.lastID == nil)
        let item = MediaItem(url: URL(fileURLWithPath: "/a.jpg"), format: .standard, fileSize: 1, modificationDate: .now)
        for n in 1...120 { history.push(.rating(RatingChange(item: item, old: 0, new: 1, op: n))) }
        #expect(history.entries.count == 100 && history.lastID == 120)
        history.updateRating(op: 120) { _ in false }
        #expect(history.lastID == 119)
        history.updateRating(op: 50) { _ in false }
        #expect(history.lastID == 119 && history.entries.count == 98)
        history.pop()
        #expect(history.lastID == 118)
        history.push(.rating(RatingChange(item: item, old: 0, new: 1, op: 200)))
        #expect(history.lastID == 121)
        history.removeAll()
        #expect(history.lastID == nil && history.pop() == nil)
    }

    @Test("窄窗里“全选”点完鼠标不动再点一次，还是点在它身上，变成取消全选", arguments: [430, 640, 740, 900], [12, 60])
    func selectAllTwice(_ width: CGFloat, _ x: CGFloat) async throws {
        let (m, folder) = try await model(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.setViewMode(.grid, remember: false)
        struct Bar: View {
            let model: BrowserModel
            let width: CGFloat
            var body: some View { RootView(model: model).selectionBar(width: width) }
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: Bar(model: m, width: width).frame(maxHeight: .infinity, alignment: .top))
        window.orderBack(nil)
        func click() async throws {
            window.contentView?.layoutSubtreeIfNeeded()
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 60 - GridInfoBar.height / 2), modifierFlags: [],
                                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        try await click()
        #expect(m.isPicking && m.pickedVisibleCount == 3)
        try await click()
        #expect(m.isPicking && m.pickedVisibleCount == 0)
        try await click()
        #expect(m.pickedVisibleCount == 3)
    }
}
