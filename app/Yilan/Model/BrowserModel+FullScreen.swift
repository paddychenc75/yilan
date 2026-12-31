import AppKit
import SwiftUI

/// 全屏（设计稿 08 · 全屏）：这里只管窗口进出全屏的跟踪；
/// 鼠标到边缘叫出顶部栏、缩略图栏的规则和铺满窗口共用一套，在 BrowserModel+StageMode
extension BrowserModel {
    /// 记下主窗口，跟踪全屏和键盘焦点
    func attach(window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        let names: [Notification.Name] = [
            NSWindow.willEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
        ]
        for name in names {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { note in
                let name = note.name
                MainActor.assumeIsolated { BrowserModel.shared.windowEvent(name) }
            })
        }
        mainWindowIsKey = window.isKeyWindow || NSApp.keyWindow == nil
        isFullScreen = window.styleMask.contains(.fullScreen)
    }

    private func windowEvent(_ name: Notification.Name) {
        switch name {
        case NSWindow.willEnterFullScreenNotification: fullScreenChanged(true)
        case NSWindow.didExitFullScreenNotification: fullScreenChanged(false)
        default: refreshMainWindowIsKey()
        }
    }

    /// 弹层开着时主窗口不算在接键。macOS 15 上弹层不会成为按键窗口，要另外看有没有弹层
    func refreshMainWindowIsKey() {
        let key = (window?.isKeyWindow ?? false) && KeyRouter.shared.frontPopover(model: self) == nil
        if key != mainWindowIsKey { mainWindowIsKey = key }
    }

    /// F、菜单“显示 › 进入全屏幕”
    func toggleFullScreen() {
        guard pendingDelete == nil, let window else { return }
        window.toggleFullScreen(nil)
    }

    private func fullScreenChanged(_ fullScreen: Bool) {
        isFullScreen = fullScreen
        resetEdgeReveal()
        if fullScreen { dismissFillHint() }   // 全屏里不显示铺满的提示（VX-98）
    }
}
