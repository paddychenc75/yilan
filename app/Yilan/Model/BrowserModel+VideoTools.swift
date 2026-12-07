import Foundation

/// 视频小工具（v0.7 VT，技术方案第二部分 3.7 起）。这里是倍速（VT1）：
/// 倍速本身在 VideoPlayerController（defaultRate、不变调）；这里只管菜单开关、选档、和浮动控制条的 hold
extension BrowserModel {
    /// 点倍速按钮：开着就关，关着就开（VT-04：再点一次按钮关掉）。视频刚切过来、时长没读出来也能点（VT-14）
    func toggleSpeedMenu() {
        speedMenuOpen ? closeSpeedMenu() : openSpeedMenu()
    }

    func openSpeedMenu() {
        guard currentHasVideoBar, !speedMenuOpen else { return }
        speedMenuOpen = true
        setFloatingBarHold(.speedMenu, true)   // 菜单开着时控制条不淡出（VT-04、VX-13）
    }

    /// 点菜单外面、按 Esc、再点按钮、控制条不在了（切到照片）：关掉，不改速度
    func closeSpeedMenu() {
        guard speedMenuOpen else { return }
        speedMenuOpen = false
        setFloatingBarHold(.speedMenu, false)
    }

    /// 选一档：立刻生效，菜单关掉（VT-03）
    func chooseSpeed(_ speed: Float) {
        video.setSpeed(speed)
        closeSpeedMenu()
    }

    /// 倍速按钮的辅助功能值：「1.5 倍」（和名称连起来读「播放速度，1.5 倍」）
    nonisolated static func speedAccessibilityValue(_ speed: Float) -> String {
        let number = String(format: "%g", Double(speed))
        return String(localized: "\(number) 倍", comment: "倍速按钮的辅助功能值，和名称「播放速度」连起来读；%@ 是 0.5、1.25 这样的数字")
    }
}
