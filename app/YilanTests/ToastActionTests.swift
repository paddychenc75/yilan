import AppKit
import Foundation
import SwiftUI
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

    @Test("VA5-82：撤销写成“撤销 ⌘Z”，键盘焦点在按钮上时提示条不消失")
    func focusHolds() async throws {
        #expect(ToastAction.undo.shortcut == "⌘Z" && ToastAction.undoDelete.shortcut == "⌘Z" && ToastAction.undoExport.shortcut == "⌘Z")
        #expect(ToastAction.openSettings.shortcut == nil && ToastAction.restoreFilter.shortcut == nil)
        let m = model()
        m.showToast(symbol: "trash", text: "t", action: .undo, duration: 0.2)
        m.toastFocused = true
        try await Task.sleep(for: .milliseconds(600))
        #expect(m.toast != nil)
        m.toastFocused = false
        #expect(await T5.waitFor { m.toast == nil })
    }

    @Test("VA5-82：带按钮的警告折成两行时高 50，按钮不被截掉")
    func wrappedAction() {
        let toast = Toast(symbol: "exclamationmark.triangle", text: String(repeating: "找不到常用文件夹，文件没有移动。", count: 3),
                          detail: String(localized: "打开设置"), action: .openSettings, tone: .warning, solid: true, wraps: true, serial: 1)
        let size = NSHostingController(rootView: ToastView(toast: toast)).sizeThatFits(in: CGSize(width: 440, height: 400))
        #expect(size.height >= 46 && size.height <= 52 && size.width <= 440)
    }

    // 阶段 5 设计稿对照（画板 450）：PR-145 最长的几条警告条放不下「窗口宽度减 32」时折成两行
    @Test("PR-145：英文受保护警告条在 700 宽（可用 668）折成两行；中文同宽、英文 1280 宽仍是一行 34 高")
    func longWarningWraps() {
        let en = "This item is protected (DSC_0812.ARW is locked). Neither file was deleted. Turn off Locked in Finder’s Get Info first."
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        let zh = "这一项受保护（DSC_0812.ARW 已锁定），两个文件都没有删除。先在访达的“显示简介”里取消“已锁定”。"
        let m = model()
        func height(_ text: String, width: CGFloat) -> CGFloat {
            m.showToast(symbol: "lock", text: text, tone: .warning, solid: true, duration: 4)
            let toast = m.toast!
            return NSHostingController(rootView: ToastView(toast: toast)).sizeThatFits(in: CGSize(width: width, height: 400)).height
        }
        #expect(m.toast == nil)
        let wrapped = height(en, width: 700 - 32)
        #expect(wrapped >= 44)                              // 两行
        #expect(height(en, width: 1280 - 32) == 34)        // 放得下：和 0.6 一样一行
        #expect(height(zh, width: 700 - 32) == 34)
        // 普通提示条（不是警告条）照 0.6 一行、截短
        m.showToast(symbol: "folder", text: en, duration: 2)
        #expect(m.toast?.wraps == false)
        #expect(NSHostingController(rootView: ToastView(toast: m.toast!)).sizeThatFits(in: CGSize(width: 668, height: 400)).height == 34)
    }
}
