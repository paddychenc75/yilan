import AppKit

// 边栏的键盘、从边栏点开文件夹读不了（v0.8 第六部分第 0 步从 BrowserModel+FolderNav 原样挪过来，技术方案 10.1）：
// 这些只和边栏有关，挪出来以后乙改一层边栏（去掉 → ←、折叠行）时不用碰甲的 FolderNav。

extension BrowserModel {
    /// 从边栏点的文件夹读不了（没有权限、连不上、找不到）：右边保持原样，边栏那一行下面说明原因（SB-88、SB-89、SB-62）
    func sidebarOpenFailed(_ url: URL, problem: FolderIOProblem) {
        Log.app.info("从边栏打开失败 \(url.lastPathComponent, privacy: .public)：\(String(describing: problem), privacy: .public)")
        sidebar.markProblem(url, problem)
    }
}

// MARK: - 边栏的键盘（第二部分做法 A11，SB-130 至 SB-144）

extension BrowserModel {
    /// 键盘焦点在不在边栏里（KC-114）。边栏看不见时（收起、铺满、全屏、编辑）一律不在
    var sidebarHasKeyboardFocus: Bool { sidebar.keyboardFocus && sidebarPresentation.visible }

    /// ⇥ / ⇧⇥ 进入边栏（SB-130、SB-132）：边栏看得见才进；看不见时返回 false，什么都不发生（SB-133，和 0.7 一样）
    func enterSidebarKeyboardFocus() -> Bool {
        guard sidebarPresentation.visible else { return false }
        sidebar.enterKeyboardFocus()
        return true
    }

    /// 边栏自己的键（⇥ ⇧⇥ ↑ ↓ → ← 回车 Esc，以及 ⇧⌘R）。nil = 不是边栏自己的键，分发接着按 KC-114 判断（写法同 `handleGridKey`）
    func handleSidebarKey(_ chord: KeyChord, isRepeat: Bool) -> Bool? {
        guard sidebarHasKeyboardFocus else { return nil }
        let mods = chord.mods
        switch chord.key {
        // 回车在折叠行上：等于点它，焦点留在边栏，选中的行落在展开出来的第 2 层那个文件夹上（SB-220）
        case .code(KeyCode.returnKey) where mods.isEmpty && sidebar.keyboardSelectionIsFold,
             .code(KeyCode.keypadEnter) where mods.isEmpty && sidebar.keyboardSelectionIsFold:
            if !isRepeat { sidebar.unfold() }
            return true
        // ⇥、⇧⇥：回到图片；还在等 0.5 秒的那一行立即打开，浮出的边栏不收回（SB-131、UI-05 ④）
        case .code(KeyCode.tab) where mods.subtracting(.shift).isEmpty:
            if !isRepeat { sidebar.leaveKeyboardFocus(openPending: true) }
            return true
        // 回车：同上，浮出时打开成功才收回；已经打开着的直接收回（SB-137、UI-05 ②）
        case .code(KeyCode.returnKey) where mods.isEmpty,
             .code(KeyCode.keypadEnter) where mods.isEmpty:
            if !isRepeat { sidebar.confirmKeyboardSelection() }
            return true
        // Esc：回到图片，不打开（SB-138）；正在找上一个 / 下一个文件夹时一起取消（GO-20）
        case .code(KeyCode.escape) where mods.subtracting(.shift).isEmpty:
            cancelFolderSearch()
            sidebar.leaveKeyboardFocus(openPending: false)
            return true
        // ↑ ↓：换选中的行，停下 0.5 秒才打开（SB-134、SB-135）
        case .code(KeyCode.up) where mods.isEmpty:
            sidebar.moveKeyboardSelection(down: false)
            return true
        case .code(KeyCode.down) where mods.isEmpty:
            sidebar.moveKeyboardSelection(down: true)
            return true
        // → ←：展开 / 收起（SB-136）
        case .code(KeyCode.right) where mods.isEmpty:
            if !isRepeat { sidebar.expandKeyboardSelection() }
            return true
        case .code(KeyCode.left) where mods.isEmpty:
            if !isRepeat { sidebar.collapseKeyboardSelection() }
            return true
        // ⇧⌘R：显示边栏里选中的文件夹（SB-142）。“在访达中显示”这一项欢迎页上是灰的，键在这里认领
        case .char("r") where mods == [.command, .shift]:
            if !isRepeat { revealSidebarSelection() }
            return true
        default:
            return nil
        }
    }

    /// 焦点在边栏时的“在访达中显示”（SB-142）：显示边栏里选中的文件夹
    func revealSidebarSelection() {
        // 选中的是折叠行：没有反应（SB-142、SB-220）
        guard let id = sidebar.keyboardSelection, !sidebar.keyboardSelectionIsFold else { return }
        revealSidebarFolder(id)
    }

    /// 在访达里打开这个文件夹所在的位置并选中它；是盘时打开这个盘（SB-163）
    func revealSidebarFolder(_ id: NodeID) {
        if sidebar.isVolumeRow(id) || id.path == "/" {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: id.path)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: id.path, isDirectory: true)])
        }
    }
}
