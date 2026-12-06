import AppKit
import SwiftUI

/// 大图区的布局形态（技术方案第一部分 4.1、第二部分 3.1）：平时 / 铺满窗口 / 全屏。
/// 是算出来的，不单独存；用户的开关只有 `settings.fillWindow` 一个
enum StageMode: Equatable, Sendable {
    case normal, fill, fullScreen
}

// 铺满窗口（VX10–VX13）
extension BrowserModel {
    /// 用户的「铺满窗口」开关（全应用一个，记在设置里，VX-21、VX-27）。幻灯片不改它（VX-28）
    var fillWindow: Bool {
        get { settings.fillWindow }
        set { settings.fillWindow = newValue }
    }

    /// 此刻大图区是哪种形态。只看开关和视图状态，不看当前是哪个文件、播没播、出没出错（VX-26、VX-34）；
    /// 没有当前文件（空列表、欢迎界面）时不铺满（VX-35）
    var stageMode: StageMode {
        if isFullScreen { return .fullScreen }
        let wants = fillWindow || slideshow != nil
        return viewMode == .gallery && edit == nil && current != nil && wants ? .fill : .normal
    }

    /// 菜单项、右键菜单项、⇧F、控制条按钮能不能用（VX-49、VX-94）
    var canToggleFillWindow: Bool {
        viewMode == .gallery && current != nil && edit == nil && !isFullScreen
            && pendingDelete == nil && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil
            && slideshow == nil
    }

    /// 菜单里的文字：按开关写，全屏时也一样（VX-46、VX-50）
    var fillMenuTitle: String {
        fillWindow ? String(localized: "退出铺满窗口") : String(localized: "铺满窗口")
    }

    /// ⇧F、菜单、右键、控制条按钮：开关铺满窗口（VX-42 至 VX-52）
    func toggleFillWindow() {
        guard canToggleFillWindow else { return }
        // 顶部栏、缩略图栏、信息行和画面一起 0.25 秒过渡（VX-83、VX-84）
        withAnimation(.easeOut(duration: 0.25)) { fillWindow.toggle() }
    }
}
