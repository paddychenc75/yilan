import AppKit

// 边栏的开关、自动收起、临时浮出和看图区的位置（技术方案第二部分做法 A1、A3，SB-22 至 SB-49）；
// 从边栏点开文件夹时“现在能不能换”（做法 A9，GO-62）。
extension BrowserModel {
    /// 信息面板此刻开着（和 RootView 画面板的判断同一个；自动收起的界限按它，SB-39）
    var infoPanelShown: Bool {
        infoVisible && edit == nil && (current != nil || (isGrid && hasOpenedFolder))
    }

    /// 铺满窗口、全屏、幻灯片、编辑：不显示边栏（SB-31）
    var sidebarSuppressed: Bool {
        stageMode != .normal || isFullScreen || slideshow != nil || edit != nil
    }

    /// 这一刻边栏的样子（纯函数 SidebarLayout.decide 算）
    var sidebarPresentation: SidebarPresentation {
        SidebarLayout.decide(SidebarLayout.Input(
            windowWidth: sidebar.windowWidth, width: sidebar.width, userWantsVisible: sidebar.userWantsVisible,
            infoPanelOpen: infoPanelShown, suppressed: sidebarSuppressed, overlayRequested: sidebar.overlayOpen))
    }

    /// 看图区那一层往右让多少（停靠时等于边栏宽，其余 0）。窗口坐标换成那一层的坐标时减去它
    var sidebarInset: CGFloat { sidebarPresentation.inset }

    /// 看图区离那一层左右两边（通栏 SB-196，StageFrame.contentInset）：停靠时 16，其余 0
    var stageContentInset: CGFloat { sidebarPresentation.docked ? StageFrame.gap : 0 }

    /// “显示 › 边栏”打勾（SB-22、SB-44）：停靠和临时浮出时
    var sidebarShown: Bool { sidebarPresentation.shown }

    /// “显示 › 边栏”、⌃⌘S、边栏按钮能不能用（SB-33 至 SB-35、SB-191）
    var canToggleSidebar: Bool {
        !sidebarSuppressed && pendingDelete == nil && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil && mainWindowIsKey
    }

    /// 显示或隐藏边栏（SB-23、SB-45、SB-46）：停靠着就收起、收着就显示，记成用户的选择；
    /// 自动收起时只是临时浮出 / 收回，不改用户的选择（SB-43）。灰的时候没有反应
    func toggleSidebar() {
        guard canToggleSidebar else { return }
        let presentation = sidebarPresentation
        switch presentation.state {
        case .docked: sidebar.userWantsVisible = false
        case .hiddenByUser: sidebar.userWantsVisible = true
        case .hiddenAuto: sidebar.overlayOpen.toggle()
        case .suppressed: break
        }
        // 边栏收起了：键盘焦点回到图片
        if !sidebarPresentation.visible { sidebar.leaveKeyboardFocus(openPending: false) }
    }

    /// 临时浮出的边栏收回（点了暗层、按 Esc，SB-46）。返回 true = 收了
    @discardableResult
    func closeSidebarOverlay() -> Bool {
        guard sidebar.overlayOpen else { return false }
        sidebar.overlayOpen = false
        sidebar.leaveKeyboardFocus(openPending: false)
        return true
    }

    /// 窗口宽度变了、信息面板开关了、进出铺满了：不再是“自动收起”时清掉临时浮出（SB-47）
    func sidebarLayoutChanged(windowWidth: CGFloat) {
        if sidebar.windowWidth != windowWidth { sidebar.windowWidth = windowWidth }
        if sidebar.overlayOpen, sidebarPresentation.state != .hiddenAuto { sidebar.overlayOpen = false }
        // 边栏看不见了（收起、铺满、全屏、编辑）：键盘焦点回到图片，再出现时不带着强调色的选中行
        if !sidebarPresentation.visible { sidebar.leaveKeyboardFocus(openPending: false) }
    }

    /// 现在能不能换文件夹（做法 A9）：批量操作、确认框、编辑、正在删除时不能
    var canSwitchFolder: Bool {
        !batchRunning && !batchModalOpen && pendingDelete == nil && edit == nil && !trashBusy && !pairCheckRunning && mainWindowIsKey
    }

    /// 从边栏点文件夹时不能换（GO-62、GO-64）：批量进行中出深色警告条；编辑中出 GO-T12；其余（框开着）点不到，什么都不做。
    /// 返回 true = 不能换
    func sidebarSwitchBlocked() -> Bool {
        if let progress = batchProgress {
            let n = progress.total
            let text: String = switch progress.kind {
            case .move: String(localized: "正在移动 \(n) 个文件，完成后才能换文件夹", comment: "GO-T10：批量移动中点边栏换文件夹；%lld 是文件数")
            case .copy: String(localized: "正在复制 \(n) 个文件，完成后才能换文件夹", comment: "GO-T11：批量复制中点边栏换文件夹；%lld 是文件数")
            case .trash: String(localized: "正在把 \(n) 个文件移到废纸篓，完成后才能换文件夹", comment: "GO-T11：批量移到废纸篓中点边栏换文件夹；%lld 是文件数")
            }
            showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
            return true
        }
        if edit != nil {
            showToast(symbol: "exclamationmark.triangle",
                      text: String(localized: "还有没保存的编辑，先完成或取消编辑", comment: "GO-T12：编辑中换文件夹"),
                      tone: .warning, solid: true, duration: 4)
            return true
        }
        return !canSwitchFolder
    }

    /// 边栏和看图区的接线（BrowserModel.init 里调一次）
    func wireSidebar() {
        sidebar.openFolder = { [weak self] url in self?.open(url, asFolder: true, via: .sidebar) }
        sidebar.switchBlocked = { [weak self] in self?.sidebarSwitchBlocked() ?? true }
        sidebar.dropPhotos = { [weak self] paths, folder, mode in self?.dropPhotos(paths, to: folder, mode: mode) }
        sidebar.ejectVolume = { [weak self] mountPoint in self?.ejectVolume(mountPoint) }
    }
}

// MARK: - 接口 A（v0.8 第二轮界面，技术方案第五部分 8.5）：丙的空文件夹卡片用，甲实现

extension BrowserModel {
    /// 空文件夹卡片上的“显示文件夹边栏”（UI-84、UI-85）。
    /// TODO(甲)：UI-85 的做法；准备提交里先是空的，丙照这个签名接
    func showSidebarFromCard() {}

    /// 空文件夹卡片要不要出“显示文件夹边栏”按钮时看的“边栏此刻显示着”。
    /// TODO(甲)：照 UI-84 定；准备提交里先等于 sidebarShown
    var sidebarShownForCards: Bool { sidebarShown }
}
