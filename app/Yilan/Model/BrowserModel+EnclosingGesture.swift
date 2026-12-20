import AppKit

// v0.8 FT33（spec GO-93 至 GO-110，画板 564）：标题栏的“‹”、图标视图里的两指右滑、鼠标“后退”侧键都回到上一级。
// 三样都走 ⌘↑ 的同一个动作 goEnclosingFolder()，不另写换文件夹的逻辑；这里只放“什么时候算数”的判断（纯函数，可测）。

/// 两指右滑、“后退”侧键的判定
enum EnclosingGesture {
    /// 判定要用到的情况（由 BrowserModel.enclosingGestureState 填）
    struct State: Equatable, Sendable {
        /// 图标视图（画廊视图里两指滑动照旧翻照片、侧键不管，GO-106）
        var isGrid = false
        /// 能回上一级（canGoEnclosing：盘的根、批量操作、确认框、主窗口不在最前时不能，GO-96、GO-109）
        var canGoEnclosing = false
        var filterPanelOpen = false
        var cheatSheetOpen = false
        /// 更新说明开着
        var updateSheetOpen = false
    }

    /// 这时候两指右滑、侧键回不回上一级（GO-102、GO-105、GO-106、GO-108、GO-109）
    static func accepts(_ s: State) -> Bool {
        s.isGrid && s.canGoEnclosing && !s.filterPanelOpen && !s.cheatSheetOpen && !s.updateSheetOpen
    }

    /// 鼠标的“后退”侧键：系统报的按键编号 3（0 左键、1 右键、2 中键、3 后退、4 前进，GO-105）
    static let backButtonNumber = 3

    static func isBackButton(_ buttonNumber: Int) -> Bool { buttonNumber == backButtonNumber }

    /// 一次手势开头的判定（GO-103）：合计滑过这么多点以后才下结论
    static let decideDistance: CGFloat = 6
    /// 往右的量至少是上下的量的这么多倍才算横向
    static let horizontalRatio: CGFloat = 2

    /// 一次滚动手势要不要当成“往右滑回上一级”（GO-102、GO-103）。
    /// scrollingDeltaX 为正就是“后退”的方向（和 Safari、系统的“在页面之间轻扫”一样：自然滚动打开时手指往右，关掉时手指往左）
    struct SwipeStart: Equatable, Sendable {
        enum Verdict: Equatable, Sendable {
            /// 还没滑够，再等
            case undecided
            /// 明显往右：开始跟踪这次轻扫
            case swipeBack
            /// 不是（上下滑、往左滑、斜着滑）：这一整次手势都只当滚动
            case scroll
        }

        private var dx: CGFloat = 0
        private var dy: CGFloat = 0
        /// 这次手势已经有结论了（之后的事件不再看，等下一次手势开始）
        private(set) var decided = true

        /// 喂一个滚动事件：phase 是手势的阶段，惯性阶段（momentum）不算。返回这一刻的结论
        mutating func feed(began: Bool, changed: Bool, momentum: Bool, deltaX: CGFloat, deltaY: CGFloat) -> Verdict {
            if momentum { return .scroll }
            if began {
                dx = 0
                dy = 0
                decided = false
            } else if !changed || decided {
                return .scroll
            }
            dx += deltaX
            dy += deltaY
            guard hypot(dx, dy) >= EnclosingGesture.decideDistance else { return .undecided }
            decided = true
            return dx > 0 && dx >= EnclosingGesture.horizontalRatio * abs(dy) ? .swipeBack : .scroll
        }
    }

    /// 系统轻扫跟踪的回调（trackSwipeEvent）：手指抬起、系统判成滑完了（phase == .ended）才回上一级；
    /// 判成没滑完（.cancelled）不回（GO-103）。一次跟踪只回一次（GO-102）
    static func commits(phase: NSEvent.Phase, alreadyDone: Bool) -> Bool {
        !alreadyDone && phase.contains(.ended)
    }

    /// 系统设成“用三指轻扫”时收到的轻扫事件（swipe(with:)）：deltaX 为正是“后退”的方向，和 Safari 一样（GO-104）
    static func isBackSwipe(deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        deltaX > 0 && abs(deltaX) > abs(deltaY)
    }
}

extension BrowserModel {
    /// 标题栏有没有“‹”（GO-93）：打开了文件夹才有（和文件夹名按钮一样）；编辑时标题栏换成编辑那一套，没有
    var showsEnclosingButton: Bool { hasOpenedFolder && folderURL != nil && edit == nil }

    /// 两指右滑、侧键的判定要用的情况
    var enclosingGestureState: EnclosingGesture.State {
        EnclosingGesture.State(isGrid: isGrid, canGoEnclosing: canGoEnclosing, filterPanelOpen: filterPanelOpen,
                               cheatSheetOpen: cheatSheetOpen, updateSheetOpen: UpdateChecker.shared.sheetRelease != nil)
    }

    /// 两指右滑、侧键能不能回上一级
    var acceptsEnclosingGesture: Bool { EnclosingGesture.accepts(enclosingGestureState) }

    /// 两指右滑、侧键：能回就回上一级（就是 ⌘↑，GO-102、GO-105）。返回 true = 回了
    @discardableResult
    func goEnclosingByGesture() -> Bool {
        guard acceptsEnclosingGesture else { return false }
        goEnclosingFolder()
        return true
    }
}
