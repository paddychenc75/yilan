import AppKit

// 边栏的键盘、从边栏点开文件夹读不了（v0.8 第六部分第 0 步从 BrowserModel+FolderNav 挪过来，技术方案 10.1）。
// VA3-20：⇥ 进入或退出，↑ ↓ 移动，→ ← 收展，回车打开。

extension BrowserModel {
    /// 从边栏点的文件夹读不了（没有权限、连不上、找不到）：右边保持原样（SB-88、SB-89、SB-62）。
    /// 那一行下面的说明由接口 A 的 sidebarOpenEnded 设（SidebarModel.openEnded），这里只记日志
    func sidebarOpenFailed(_ url: URL, problem: FolderIOProblem) {
        Log.app.info("从边栏打开失败 \(url.lastPathComponent, privacy: .public)：\(String(describing: problem), privacy: .public)")
    }
}

// MARK: - 边栏的键盘（第二部分做法 A11，SB-130 至 SB-144）

extension BrowserModel {
    /// 键盘焦点在不在边栏里（KC-114）。边栏看不见时（收起、铺满、全屏）一律不在
    var sidebarHasKeyboardFocus: Bool { sidebar.keyboardFocus && sidebarPresentation.visible }

    /// ⇥ / ⇧⇥ 进入边栏（SB-130、SB-132）：边栏看得见才进；看不见时返回 false，什么都不发生（SB-133，和 0.7 一样）
    func enterSidebarKeyboardFocus() -> Bool {
        guard sidebarPresentation.visible else { return false }
        sidebar.enterKeyboardFocus()
        return true
    }

    /// 边栏自己的键（⇥ ⇧⇥ ↑ ↓ → ← ⌘↓ 回车 Esc，以及 ⇧⌘R）。nil = 不是边栏自己的键，分发接着按 KC-114 判断（写法同 `handleGridKey`）
    func handleSidebarKey(_ chord: KeyChord, isRepeat: Bool) -> Bool? {
        guard sidebarHasKeyboardFocus else { return nil }
        let mods = chord.mods
        switch chord.key {
        // ⇥、⇧⇥：回到图片，不打开刚经过的目录。
        case .code(KeyCode.tab) where mods.subtracting(.shift).isEmpty:
            if !isRepeat { sidebar.leaveKeyboardFocus(openPending: false) }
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
        // ↑ ↓：只移动焦点，不触发系统授权或打断勾选。
        case .code(KeyCode.up) where mods.isEmpty:
            sidebar.moveKeyboardSelection(down: false)
            return true
        case .code(KeyCode.down) where mods.isEmpty:
            sidebar.moveKeyboardSelection(down: true)
            return true
        case .code(KeyCode.right) where mods.isEmpty, .code(KeyCode.left) where mods.isEmpty:
            if !isRepeat { sidebar.navigateBranch(right: chord.key == .code(KeyCode.right), using: folderNavIO) }
            return true
        case .code(KeyCode.down) where mods == [.command]:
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
        guard let id = sidebar.keyboardSelection else { return }
        revealSidebarFolder(URL(fileURLWithPath: id.path, isDirectory: true))
    }

    /// 在访达里打开这个文件夹所在的位置并选中它；是盘的根时打开这个盘（SB-163、GF-93）
    func revealSidebarFolder(_ url: URL) {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        if path == "/" || sidebar.volumes.contains(where: { VolumeTable.normalized($0.mountPoint) == path }) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path, isDirectory: true)])
        }
    }
}
