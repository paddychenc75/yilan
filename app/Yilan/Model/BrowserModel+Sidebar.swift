import AppKit

// 边栏的开关、自动收起、临时浮出和看图区的位置（技术方案第二部分做法 A1、A3，SB-22 至 SB-49）；
// 从边栏点开文件夹时“现在能不能换”（做法 A9，GO-62）。
extension BrowserModel {
    /// 信息面板此刻开着（和 RootView 画面板的判断同一个；自动收起的界限按它，SB-39）
    var infoPanelShown: Bool {
        infoVisible && (current != nil || (isGrid && hasOpenedFolder))
    }

    /// 铺满窗口、全屏、幻灯片：不显示边栏（SB-31）
    var sidebarSuppressed: Bool {
        stageMode != .normal || isFullScreen || slideshow != nil
    }

    /// 这一刻边栏的样子（纯函数 SidebarLayout.decide 算）
    var sidebarPresentation: SidebarPresentation {
        SidebarLayout.decide(sidebarInput)
    }

    /// 看图区那一层往右让多少（停靠时等于边栏宽，其余 0）。窗口坐标换成那一层的坐标时减去它
    var sidebarInset: CGFloat { sidebarPresentation.inset }

    /// 看图区离那一层左右两边（通栏 SB-196，StageFrame.contentInset）：停靠时 16，其余 0
    var stageContentInset: CGFloat { sidebarPresentation.docked ? StageFrame.gap : 0 }

    /// “显示 › 边栏”打勾（SB-22、SB-44）：停靠和临时浮出时
    var sidebarShown: Bool { sidebarPresentation.shown }

    /// “显示 › 边栏”、⌃⌘S、边栏按钮能不能用（SB-33 至 SB-35、SB-191）
    var canToggleSidebar: Bool {
        frameSidebarEnabled && !sidebarSuppressed && pendingDelete == nil && !batchModalOpen
            && UpdateChecker.shared.sheetRelease == nil && mainWindowIsKey
    }

    /// 这一刻边栏的输入（窗口宽、用户的选择、信息面板……）
    var sidebarInput: SidebarLayout.Input {
        SidebarLayout.Input(windowWidth: sidebar.windowWidth, width: sidebar.width, userWantsVisible: sidebar.userWantsVisible,
                            infoPanelOpen: infoPanelShown, suppressed: sidebarSuppressed, overlayRequested: sidebar.overlayOpen,
                            welcomeVisible: hasOpenedFolder ? nil : sidebar.welcomeVisible)
    }

    /// 显示或隐藏边栏（v0.8 第二轮 UI-02、UI-03、UI-06，技术方案第五部分 3.1）：
    /// 浮着时收回；窄窗里不管用户选的是什么，点一次就浮出，不改用户的选择；宽窗里在停靠和收起之间切换，记成用户的选择。
    /// 灰的时候没有反应
    func toggleSidebar() {
        guard canToggleSidebar else { return }
        let p = sidebarPresentation
        if p.state == .suppressed { return }
        if p.overlay {
            closeSidebarOverlay()
            return
        }
        if !SidebarLayout.fitsDocked(sidebarInput) {
            sidebar.overlayOpen = true
            return
        }
        if hasOpenedFolder {
            sidebar.userWantsVisible = !p.docked
        } else {
            sidebar.welcomeVisible = !p.docked
        }
        // 边栏收起了：键盘焦点回到图片
        if !sidebarPresentation.visible { sidebar.leaveKeyboardFocus(openPending: false) }
    }

    /// 临时浮出的边栏收回（点了暗层、按 Esc，SB-46、UI-06）。返回 true = 收了
    @discardableResult
    func closeSidebarOverlay() -> Bool {
        guard sidebar.overlayOpen else { return false }
        sidebar.overlayOpen = false
        sidebar.closeOverlayOnOpen = nil
        sidebar.leaveKeyboardFocus(openPending: false)
        return true
    }

    /// 浮出的边栏里点（或回车）打开的文件夹成功打开了（UI-04、UI-05 ②）：就是记着的那一个时收回，焦点回到图片
    func sidebarOpenSucceeded(_ url: URL) {
        guard let pending = sidebar.closeOverlayOnOpen else { return }
        sidebar.closeOverlayOnOpen = nil
        guard VolumeTable.normalized(url.standardizedFileURL.path) == pending else { return }
        closeSidebarOverlay()
    }

    /// 窗口宽度变了、信息面板开关了、进出铺满了：放得下停靠（或铺满等不显示）时清掉临时浮出，
    /// 所以拉宽以后回到用户原来的选择（SB-47 改成 UI-07）
    func sidebarLayoutChanged(windowWidth: CGFloat) {
        if sidebar.windowWidth != windowWidth { sidebar.windowWidth = windowWidth }
        if sidebar.overlayOpen, sidebarPresentation.state != .hiddenAuto {
            sidebar.overlayOpen = false
            sidebar.closeOverlayOnOpen = nil
        }
        // 边栏看不见了（收起、铺满、全屏）：键盘焦点回到图片，再出现时不带着强调色的选中行
        if !sidebarPresentation.visible { sidebar.leaveKeyboardFocus(openPending: false) }
    }

    /// 常规导航和新建目录共用。编辑相框时只允许从侧栏或打开面板提出切换请求。
    var canSwitchFolder: Bool {
        frameRequest == nil && canOpenFromOutside && mainWindowIsKey
    }

    /// 从边栏点文件夹时不能换（GO-62、GO-64）：批量进行中出深色警告条；其余（框开着）点不到，什么都不做。
    /// 返回 true = 不能换
    func sidebarSwitchBlocked() -> Bool {
        if let progress = batchProgress {
            let n = progress.total
            let text: String = switch progress.kind {
            case .move: String(localized: "正在移动 \(n) 个文件，完成后才能换文件夹", comment: "GO-T10：批量移动中点边栏换文件夹；%lld 是文件数")
            case .copy: String(localized: "正在复制 \(n) 个文件，完成后才能换文件夹", comment: "GO-T11：批量复制中点边栏换文件夹；%lld 是文件数")
            case .trash: String(localized: "正在把 \(n) 个文件移到废纸篓，完成后才能换文件夹", comment: "GO-T11：批量移到废纸篓中点边栏换文件夹；%lld 是文件数")
            // 等星级写完不算批量操作，不会走到这里
            case .saveRatings: progress.title
            }
            showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
            return true
        }
        return !canOpenFromOutside || !mainWindowIsKey
    }

    /// 边栏和看图区的接线（BrowserModel.init 里调一次）
    func wireSidebar() {
        sidebar.openFolder = { [weak self] url in self?.open(url, asFolder: true, via: .sidebar) }
        sidebar.navigationOnly = { [weak self] in self?.frameRequest != nil }
        sidebar.switchBlocked = { [weak self] in self?.sidebarSwitchBlocked() ?? true }
        sidebar.closeOverlayNow = { [weak self] in self?.closeSidebarOverlay() }
        sidebar.dropPhotos = { [weak self] paths, folder, mode in self?.dropPhotos(paths, to: folder, mode: mode) }
        sidebar.ejectVolume = { [weak self] mountPoint in self?.ejectVolume(mountPoint) }
    }
}

// MARK: - 接口 A（v0.8 第二轮界面，技术方案第五部分 8.5）：丙的空文件夹卡片用，甲实现

extension BrowserModel {
    /// 路径菜单上的“显示边栏”（UI-10，GO-86）：和点边栏按钮一样——
    /// 宽窗里变成停靠、记成用户选“显示”；窄窗里浮出、不改用户的选择。只有边栏没显示时才有这个入口，所以调了一定是“打开”。
    /// 打开以后把高亮的那一行滚到看得见（SB-235；不读任何文件夹，SB-225）。
    /// v0.8 第六部分第 0 步从 showSidebarFromCard 改名：空卡片上的按钮要去掉（UI7，甲），路径菜单里的还在
    func showSidebarFromMenu() {
        guard !sidebarPresentation.visible else { return }
        toggleSidebar()
        if sidebarPresentation.visible { sidebar.revealCurrentRow() }
    }

    /// 空文件夹卡片要不要出“显示文件夹边栏”按钮时看的“边栏此刻显示着”（停靠或浮出，UI-84）
    var sidebarShownForCards: Bool { sidebarPresentation.visible }
}

// MARK: - 告诉边栏：打开了文件夹、建好 / 删掉了文件夹（v0.8 第六部分第 0 步定的转接，技术方案 10.1 第 2、3 条）
//
// 甲的文件（BrowserModel.open、BrowserModel+FolderNav、+PathMenu、+NewFolder、+Transfer）只调下面这几个函数，不直接调边栏。
// 边栏只有一层（第六部分乙）：不展开、不读、不插行，后面三个只留着名字和参数，什么都不做。

extension BrowserModel {
    /// BrowserModel.open 开始读一个文件夹时（接口 A 的“开始”）：从边栏点的那一行 0.2 秒后出“正在读取…”（SB-237）。
    /// 怎么打开的边栏不管：⌘↑、路径菜单里选上层文件夹之后，边栏只按 SB-227 更新高亮，不展开（SB-236）
    func sidebarOpenBegan(_ url: URL, via route: OpenRoute) {
        sidebar.openBegan(url)
    }

    /// BrowserModel.open 结束时（接口 A 的“结束”）：成功、读不了、被新的打开顶掉都调一次
    func sidebarOpenEnded(_ url: URL, outcome: SidebarOpenOutcome) {
        sidebar.openEnded(url, outcome: outcome)
    }

    /// 找上一个 / 下一个文件夹时读过了上一级，接着就要打开 target（GO-27）。边栏不列任何层，用不上（SB-236）
    func sidebarSiblingsListed(target: URL, parent: URL, folders: [Subfolder]) {}

    /// 同步已经展开的行，不自动探查父目录。
    func sidebarFolderCreated(_ url: URL) { sidebar.explorer.folderChanged(url, created: true) }

    func sidebarFolderRemoved(_ url: URL) { sidebar.explorer.folderChanged(url, created: false) }
}

extension BrowserModel {
    func exploreSidebar(_ url: URL, root: SidebarRootID? = nil) {
        guard !sidebarSwitchBlocked() else { return }
        sidebar.leaveKeyboardFocus(openPending: false)
        let source = root ?? sidebar.explorer.outlineRows(in: sidebar.list).first {
            $0.isKeyboardSelectable && $0.nodeID?.path == url.path
        }?.nodeID?.root
        sidebar.explorer.expand(url, root: source, using: folderNavIO)
    }

    /// 选择搜索或探查结果和访问历史时，仍走原有的打开、错误处理、临时边栏恢复路径。
    func visitSidebarFolder(_ url: URL) {
        guard !sidebarSwitchBlocked() else { return }
        sidebar.leaveKeyboardFocus(openPending: false)
        if frameRequest != nil {
            open(url, asFolder: true, via: .sidebar)
        } else if sidebar.list.isCurrentPath(url.path) {
            sidebar.explorer.didOpen(url)
            sidebar.revealCurrentRow()
            closeSidebarOverlay()
        } else if let root = sidebar.list.roots.first(where: { $0.path == url.path }) {
            sidebar.click(root.nodeID)
        } else {
            sidebar.closeOverlayOnOpen = sidebar.overlayOpen ? VolumeTable.normalized(url.standardizedFileURL.path) : nil
            open(url, asFolder: true, via: .sidebar)
        }
    }
}
