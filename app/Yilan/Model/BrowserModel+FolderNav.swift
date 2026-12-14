import Foundation

/// 打开文件夹是从哪来的（v0.8 技术方案 A9）：决定读不了时是否保持当前文件夹、要不要记进后退记录
enum OpenRoute: Sendable, Equatable {
    /// ⌘O、拖进窗口、打开最近使用、访达、启动时：和 0.7 一样
    case other
    /// 点边栏：没有权限、连不上时不换右边、不出“无法打开”，只把边栏那一行标出来（SB-88、SB-89）
    case sidebar
    /// 上一级（GO-29 至 GO-35）：读不了按 0.7（GO-35）
    case enclosing
    /// 上一个 / 下一个文件夹（GO-11 至 GO-28）：读不了按 0.7
    case sibling
    /// 后退 / 前进（GO-36 至 GO-44）：成功后不往后退记录里加
    case history
}

/// 换文件夹（v0.8 第二部分 FT5、FT15 至 FT17）
extension BrowserModel {
    /// 换了文件夹就立即收起的提示条（GO-45、GO-59）：“已清除筛选 · 恢复”和带“⌘Z 撤销”的
    static let folderBoundToastActions: [ToastAction] = [.restoreFilter, .undo, .undoDelete, .undoEdit]

    /// 从边栏点的文件夹读不了（没有权限、连不上）：右边保持原样（SB-88、SB-89）。
    /// 边栏做好后在这里调 sidebar.markDenied(url) / markUnreachable(url)
    func sidebarOpenFailed(_ url: URL, problem: FolderIOProblem) {
        Log.app.info("从边栏打开失败 \(url.lastPathComponent, privacy: .public)：\(String(describing: problem), privacy: .public)")
    }
}

// MARK: - 边栏的键盘（第二部分 FT10 的挂点，第一部分 K2 先放的桩）

extension BrowserModel {
    /// 键盘焦点在不在边栏里（KC-114）。桩：边栏还没做，恒为 false；第二部分 FT10 换成真的
    var sidebarHasKeyboardFocus: Bool { false }

    /// 边栏自己的键（⇥ ⇧⇥ 方向键 回车 Esc）。nil = 不是边栏自己的键，分发接着按 KC-114 判断（写法同 `handleGridKey`）。
    /// 桩：恒为 nil；第二部分 FT10 换成真的
    func handleSidebarKey(_ chord: KeyChord, isRepeat: Bool) -> Bool? { nil }
}
