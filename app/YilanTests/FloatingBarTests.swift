import AppKit
import Foundation
import Testing
@testable import Yilan

/// 浮动控制条的显隐（v0.7 VX-09 至 VX-20；技术方案第二部分 3.3）
@Suite("浮动控制条：2.5 秒淡出、hold、按键、光标")
@MainActor
struct FloatingBarTests {
    private func model() throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "river.mp4"]))
        m.select(try #require(m.items.firstIndex { $0.name == "river.mp4" }))
        return m
    }

    /// 等到控制条淡出（最多 5 秒）
    private func waitHidden(_ m: BrowserModel) async -> Bool {
        await T5.waitFor { !m.floatingBarVisible }
    }

    @Test("计时固定 2.5 秒")
    func idle() {
        #expect(BrowserModel.floatingBarIdle == .milliseconds(2500))
    }

    @Test("VX-09、VX-10：刚切到视频时显示，2.5 秒不动后淡出，不早于 2 秒")
    func hidesAfterIdle() async throws {
        let m = try model()
        #expect(m.floatingBarVisible)
        let start = ContinuousClock.now
        #expect(await waitHidden(m))
        #expect(ContinuousClock.now - start >= .seconds(2))
    }

    @Test("VX-12：淡出后鼠标一动就回来")
    func comesBack() async throws {
        let m = try model()
        #expect(await waitHidden(m))
        m.noteFloatingBarActivity()
        #expect(m.floatingBarVisible)
    }

    @Test("VX-09：淡出后切到另一段视频（或切回来）控制条重新出现")
    func switchingReveals() async throws {
        let m = try model()
        #expect(await waitHidden(m))
        m.select(try #require(m.items.firstIndex { $0.name == "aurora.jpg" }))
        m.select(try #require(m.items.firstIndex { $0.name == "river.mp4" }))
        #expect(m.floatingBarVisible)
    }

    @Test("VX-13：任何一个 hold 在时不淡出；全部放开后重新计 2.5 秒", arguments: [
        FloatingBarHold.hover, .scrub, .volume, .speedMenu, .wheel, .menu,
    ])
    func holds(_ hold: FloatingBarHold) async throws {
        let m = try model()
        m.setFloatingBarHold(hold, true)
        try await Task.sleep(for: .milliseconds(3000))
        #expect(m.floatingBarVisible)
        m.setFloatingBarHold(hold, false)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(m.floatingBarVisible)
        #expect(await waitHidden(m))
    }

    @Test("VX-13：两个 hold 同时在，放开一个仍不淡出")
    func twoHolds() async throws {
        let m = try model()
        m.setFloatingBarHold(.hover, true)
        m.setFloatingBarHold(.scrub, true)
        m.setFloatingBarHold(.hover, false)
        try await Task.sleep(for: .milliseconds(3000))
        #expect(m.floatingBarVisible)
        m.setFloatingBarHold(.scrub, false)
        #expect(await waitHidden(m))
    }

    @Test("VX-13：已经淡出时开始一个 hold（例如菜单弹出）控制条回来")
    func holdReveals() async throws {
        let m = try model()
        #expect(await waitHidden(m))
        m.setFloatingBarHold(.menu, true)
        #expect(m.floatingBarVisible)
        m.setFloatingBarHold(.menu, false)
    }

    @Test("VX-14：空格、J、L、M 让淡出的控制条出现，2.5 秒后再淡出")
    func keysReveal() async throws {
        let m = try model()
        #expect(await T5.waitFor { m.video.isActive })
        for (code, key) in [(UInt16(46), "m"), (37, "l"), (38, "j")] {
            #expect(await waitHidden(m))
            #expect(m.handleKey(try T5.key(code, key)))
            #expect(m.floatingBarVisible, "\(key)")
        }
        #expect(await waitHidden(m))
    }

    @Test("VX-72：打星的数字键不叫出控制条")
    func ratingKeysDoNotReveal() async throws {
        let m = try model()
        #expect(await waitHidden(m))
        _ = m.handleKey(try T5.key(20, "3"))
        #expect(!m.floatingBarVisible)
    }

    @Test("VX-15、VX-16：「自动隐藏控件」开或关、秒数多少，控制条的表现都一样；chromeVisible 不受控制条影响")
    func independentOfAutoHide() async throws {
        for autoHide in [false, true] {
            let m = try model()
            m.settings.autoHideControls = autoHide
            m.settings.hideDelay = 10
            m.noteMouseActivity()
            m.noteFloatingBarActivity()
            let start = ContinuousClock.now
            #expect(await waitHidden(m))
            let took = ContinuousClock.now - start
            #expect(took >= .seconds(2) && took < .seconds(4), "autoHide=\(autoHide)")
            #expect(m.chromeVisible)   // 顶部栏、缩略图栏按自己的 10 秒（或不隐藏）
        }
    }

    @Test("VX-10、VX-11、VX-18、VX-19：只有在播、鼠标在窗口里、没有盖着的框时才藏光标")
    func cursorRule() {
        #expect(BrowserModel.hidesCursorWithFloatingBar(playing: true, mouseInWindow: true, overlayOpen: false))
        #expect(!BrowserModel.hidesCursorWithFloatingBar(playing: false, mouseInWindow: true, overlayOpen: false))
        #expect(!BrowserModel.hidesCursorWithFloatingBar(playing: true, mouseInWindow: false, overlayOpen: false))
        #expect(!BrowserModel.hidesCursorWithFloatingBar(playing: true, mouseInWindow: true, overlayOpen: true))
    }

    @Test("VX-19：删除确认框开着算「盖在窗口上」")
    func overlayOpen() throws {
        let m = try model()
        m.settings.confirmBeforeDelete = true
        #expect(!m.floatingBarOverlayOpen)
        m.requestDelete()
        #expect(m.pendingDelete != nil)
        #expect(m.floatingBarOverlayOpen)
    }
}
