import AppKit
import Foundation
import Testing
@testable import Yilan

/// 提示条的两样（v0.7 D2-3，技术方案第五部分 3.6、第一部分 9.4）：showToast 的 restartOnHoverEnd（PR-267）、
/// ToastAction.openSettings / .openPairSettings（PR-268）
@Suite("提示条：移开后重新计时、打开设置", .serialized)
@MainActor
struct ToastActionTests {
    private func model() -> BrowserModel {
        BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
    }

    @Test("默认（0.6 的行为）：到时间后鼠标还停着不消失，移开后很快消失，不重新计满")
    func defaultKeepsOldBehavior() async throws {
        let m = model()
        m.showToast(symbol: "star", text: "t", duration: 0.2)
        m.toastHovered = true
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.toast != nil)
        m.toastHovered = false
        // 0.6：移开后最多一个轮询间隔（0.3 秒）就消失
        #expect(await T5.waitFor { m.toast == nil })
    }

    @Test("PR-267：restartOnHoverEnd 时鼠标停着不消失，移开后重新计满时长")
    func restartsAfterHoverEnds() async throws {
        let m = model()
        m.showToast(symbol: "star", text: "t", duration: 0.6, restartOnHoverEnd: true)
        try await Task.sleep(for: .milliseconds(150))
        m.toastHovered = true                           // 时长还没到就停上去
        try await Task.sleep(for: .milliseconds(800))
        #expect(m.toast != nil)                          // 停着：过了原来的时长也不消失
        m.toastHovered = false
        try await Task.sleep(for: .milliseconds(350))
        #expect(m.toast != nil)                          // 移开后重新计 0.6 秒：0.35 秒时还在
        #expect(await T5.waitFor { m.toast == nil })
        // 没停过的：到时间就消失
        m.showToast(symbol: "star", text: "t", duration: 0.2, restartOnHoverEnd: true)
        #expect(await T5.waitFor { m.toast == nil })
    }

    @Test("PR-268：点「设置…」提示条立即消失，打开「设置 › 浏览」并要滚到同名文件那一组；openSettings 打开「通用」")
    func openSettingsActions() async throws {
        let m = model()
        let nav = SettingsNavigation.shared
        let oldPane = nav.pane
        defer {
            nav.pane = oldPane
            nav.scrollTarget = nil
            for w in NSApp.windows where w.title == String(localized: "设置", comment: "设置窗口的标题（窗口菜单里显示）") { w.close() }
        }
        m.showToast(symbol: "rectangle.stack", text: "t", action: .openPairSettings, duration: 8, restartOnHoverEnd: true)
        m.performToastAction(.openPairSettings)
        #expect(m.toast == nil)
        #expect(nav.pane == .browsing)
        #expect(nav.scrollTarget == SettingsNavigation.pairSection)
        m.showToast(symbol: "folder", text: "t", action: .openSettings, duration: 4)
        m.performToastAction(.openSettings)
        #expect(m.toast == nil)
        #expect(nav.pane == .general)
    }
}
