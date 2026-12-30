import AppKit

// v0.8 FT33（spec GO-93 至 GO-110，画板 564）：标题栏的“‹”、图标视图里的两指右滑、鼠标“后退”侧键都回到上一级。
// 三样都走 ⌘↑ 的同一个动作 goEnclosingFolder()，不另写换文件夹的逻辑；这里只放“什么时候算数”的判断（纯函数，可测）。
// 2026-12-21 改（spec 8.34，GO-107 至 GO-113）：画廊视图里“‹”和后退侧键先切到同一个文件夹的图标视图（就是“切换视图”），
// 图标视图里才回上一级；⌘↑ 和两指滑动不变。

/// 两指右滑、“后退”侧键的判定
enum EnclosingGesture {
    /// 判定要用到的情况（由 BrowserModel.enclosingGestureState 填）
    struct State: Equatable, Sendable {
        /// 图标视图（画廊视图里两指滑动照旧翻照片，GO-106；侧键切到图标视图，GO-112）
        var isGrid = false
        /// 能回上一级（canGoEnclosing：盘的根、批量操作、确认框、主窗口不在最前时不能，GO-96、GO-109）
        var canGoEnclosing = false
        /// 画廊视图里能切到图标视图（和“切换视图”同一个判断，不看盘的根，spec 8.34 GO-109）
        var canSwitchToGrid = false
        /// 幻灯片进行中（侧键不做事，spec 8.34 GO-113）
        var slideshow = false
        var filterPanelOpen = false
        var cheatSheetOpen = false
        /// 更新说明开着
        var updateSheetOpen = false
    }

    /// 这时候两指右滑回不回上一级（GO-102、GO-106、GO-108、GO-109；画廊视图里两指滑动照旧翻照片，spec 8.34 GO-112）
    static func accepts(_ s: State) -> Bool {
        s.isGrid && s.canGoEnclosing && !s.filterPanelOpen && !s.cheatSheetOpen && !s.updateSheetOpen
    }

    /// 后退侧键做的事：和点“‹”一样（spec 8.34 GO-112）
    enum BackButtonAction: Equatable, Sendable {
        /// 图标视图里：回上一级（就是 ⌘↑，GO-105）
        case enclosingFolder
        /// 画廊视图里：切到同一个文件夹的图标视图（就是“切换视图”，GO-107）
        case iconView
    }

    /// 这时候按后退侧键做什么；nil = 不做事（GO-105、GO-108、GO-109；spec 8.34 GO-112、GO-113）
    static func backButtonAction(_ s: State) -> BackButtonAction? {
        guard !s.filterPanelOpen, !s.cheatSheetOpen, !s.updateSheetOpen else { return nil }
        if s.isGrid { return s.canGoEnclosing ? .enclosingFolder : nil }
        return s.canSwitchToGrid && !s.slideshow ? .iconView : nil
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
    /// 标题栏有没有“‹”（GO-93）：打开了文件夹才有（和文件夹名按钮一样）
    var showsEnclosingButton: Bool { hasOpenedFolder && folderURL != nil }

    /// “‹”在画廊视图里是“切到图标视图”（spec 8.34 GO-107），图标视图里是“上一级文件夹”（GO-95、GO-108）
    var enclosingButtonShowsIconView: Bool { !isGrid }

    /// 画廊视图里能不能切到图标视图：和“切换视图”同一个判断，加上主窗口在最前（GO-96 的灰），不看盘的根（spec 8.34 GO-109）
    var canSwitchToGridFromGallery: Bool { !isGrid && canSelectViewMode(.grid) && mainWindowIsKey }

    /// “‹”能不能点：图标视图里和“前往 › 上一级文件夹”同一个判断（GO-96），画廊视图里同上（spec 8.34 GO-109）
    var enclosingButtonEnabled: Bool { isGrid ? canGoEnclosing : canSwitchToGridFromGallery }

    /// 点“‹”：画廊视图里切到同一个文件夹的图标视图，和按“切换视图”的键一样（选中刚才那一张，不进后退记录，spec 8.34 GO-107）；
    /// 图标视图里回上一级，就是 ⌘↑（GO-95、GO-108）
    func pressEnclosingButton() {
        if isGrid {
            goEnclosingFolder()
        } else if canSwitchToGridFromGallery {
            setViewMode(.grid)
        }
    }

    /// 两指右滑、侧键的判定要用的情况
    var enclosingGestureState: EnclosingGesture.State {
        EnclosingGesture.State(isGrid: isGrid, canGoEnclosing: canGoEnclosing, canSwitchToGrid: canSwitchToGridFromGallery,
                               slideshow: slideshow != nil, filterPanelOpen: filterPanelOpen,
                               cheatSheetOpen: cheatSheetOpen, updateSheetOpen: updateSheetOpen)
    }

    /// 两指右滑能不能回上一级
    var acceptsEnclosingGesture: Bool { frameRequest == nil && EnclosingGesture.accepts(enclosingGestureState) }

    /// 两指右滑：能回就回上一级（就是 ⌘↑，GO-102）。返回 true = 回了
    @discardableResult
    func goEnclosingByGesture() -> Bool {
        guard acceptsEnclosingGesture else { return false }
        goEnclosingFolder()
        return true
    }

    /// 后退侧键：和点“‹”一样，图标视图里回上一级（GO-105），画廊视图里切到图标视图（spec 8.34 GO-112）；
    /// 筛选面板、速查表、更新说明开着，幻灯片不做事（GO-108、GO-113）。返回 true = 做了
    @discardableResult
    func pressBackMouseButton() -> Bool {
        guard frameRequest == nil else { return false }
        switch EnclosingGesture.backButtonAction(enclosingGestureState) {
        case .enclosingFolder: goEnclosingFolder()
        case .iconView: setViewMode(.grid)
        case nil: return false
        }
        return true
    }
}
