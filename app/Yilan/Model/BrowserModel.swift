import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// 缩放指令：界面（菜单、快捷键）发给大图区
struct ZoomCommand: Equatable {
    enum Action: Equatable { case fit, actualSize, percent200, zoomIn, zoomOut, toggle }
    let action: Action
    let serial: Int
}

/// 大图区报告的缩放状态（顶部缩放控件用）
struct ZoomState: Equatable {
    /// 实际比例（100 = 1 图像像素对应 1 屏幕像素），适应窗口时也有值
    var percent: Int
    var isFit: Bool
    /// 还能放大（没到 3200%）
    var canZoomIn: Bool
    /// 还能缩小（没到适应窗口；小图没到 100%）
    var canZoomOut: Bool
    var fitPercent: Int? = nil
}

/// 顶部提示条：切换类型、删除、文件夹变化等
struct Toast: Equatable {
    let symbol: String
    let text: String
    /// 圆点后面的补充说明（例如“已显示下一个”）
    var detail: String? = nil
    /// 点了补充说明要做的事；有它时补充说明写在右边的按钮上（“撤销 ⌘Z”）
    var action: ToastAction? = nil
    var tone: ToastTone = .normal
    /// 深色实底（v0.3 新提示：亮照片上也看得清，同更新提醒）
    var solid = false
    /// 显示在底部缩略图栏上方（导出、存画面之后的提示），撤销做成胶囊按钮
    var bottom = false
    /// 补充说明前面不画圆点（送到常用文件夹之后的提示条，v0.7 设计稿 464）。0.6 的提示条都带圆点，不动
    var dotless = false
    /// 放不下「窗口宽度减 32」时折成两行（最长的几条警告条，PR-145）；其余照 0.6 一行、放不下截短
    var wraps = false
    /// 正文后面次要文字色（t2）的半句：送到常用文件夹之后的「· 那里现在有 N 项」（v0.8 FV-100）。nil = 没有
    var note: String? = nil
    let serial: Int
    /// 按钮是“撤销”时，撤的是撤销记录里的哪一条。那一条不再是最近一步，提示条就收起
    var undoID: Int? = nil

    /// symbol 是它时图标画成转圈（「正在设为桌面壁纸…」，设计稿 311）
    static let progressSymbol = "yilan.progress"
}

enum ToastAction: Equatable {
    /// 撤销类的按钮后面写 ⌘Z
    var shortcut: String? {
        switch self {
        case .undo, .undoDelete, .undoExport: "⌘Z"
        default: nil
        }
    }

    case undoDelete
    /// “选择音乐”（VA6-35）
    case chooseMusic
    /// 撤销批量评星、移动到文件夹
    case undo
    /// 复制完成后在访达里选中新文件（spec R9-07）
    case reveal([URL])
    /// 撤销「导出为 JPEG」
    case undoExport
    /// 打开「设置 › 通用」（常用文件夹的提示条，TF）
    case openSettings
    /// 打开「设置 › 浏览」并滚到「同名文件」那一组（第一次遇到同名文件的提示，PR-268）
    case openPairSettings
    /// 「已清除筛选 · 恢复」：换回清除前的那一组条件（v0.7 FL-86）
    case restoreFilter
    /// 存好当前画面后的「显示」：跳到新图片，被类型或筛选挡住时先放开（v0.7 VT-40 至 VT-42）
    case showFile(URL)
    /// 存不了时的「拷贝当前画面」：拷刚才没存成的那一帧（v0.7 VT-48）
    case copyFrame
}

/// 提示条的图标颜色：普通白色，警告黄色（设计稿“无法保存星级”）
enum ToastTone: Equatable {
    case normal
    case warning
}

/// 浏览状态：当前文件夹、类型切换、当前项、大图加载、控件显示
@MainActor
@Observable
final class BrowserModel {
    static let shared = BrowserModel()

    // MARK: 文件夹

    private(set) var folderURL: URL?
    /// 全部项（v0.7 起含义变了）：`grouping.visible(allFiles)` 排好序，合成一项时藏起来的那个文件不在里面。
    /// 只在 BrowserModel+List 里生成
    internal(set) var allItems: [MediaItem] = []
    /// 当前类型下的列表；缩略图栏、序号、上下切换都只针对它
    internal(set) var items: [MediaItem] = [] {
        // 图标视图里列表一变，选中集合跟着收拾（spec V8-02、V8-04）
        didSet {
            itemsVersion &+= 1
            cachedItemURLs = nil
            groupedGridCache = nil
            if viewMode == .grid, items != oldValue { gridListChanged(old: oldValue) }
            else if viewMode == .grid, !subfolders.isEmpty { gridKnownURLs = gridEntryURLs }
            if slideshow != nil, items != oldValue { slideshowItemsDidChange() }   // 随机顺序跟着列表变（SL-115、SL-116）
        }
    }
    /// 只用本次列目录的可见条目区分空目录和无可预览内容。
    var hasOtherFiles = false
    /// 当前文件夹的子文件夹（v0.8 第六部分 FT25，技术方案 3.1）：只给图标视图的文件夹格子用，不进 items、allItems，
    /// 画廊、缩略图栏、筛选的计数都不看它。打开文件夹时那一次列目录顺带拿到，已按显示的名字排好（GF-06）
    internal(set) var subfolders: [Subfolder] = [] {
        didSet {
            guard subfolders != oldValue else { return }
            groupedGridCache = nil
            subfolderURLs = Set(subfolders.map(\.url))
            subfoldersDidChange(old: oldValue)
        }
    }
    /// subfolders 的 URL 集合：判断一个 URL 是不是文件夹格子时查它（选中集合里文件夹和照片混在一起）
    @ObservationIgnored var subfolderURLs: Set<URL> = []
    /// apply 换文件夹的半中间（子文件夹换了、照片还是旧的）：先不判断“只有子文件夹”，apply 末尾再判断一次
    @ObservationIgnored var applyingScan = false
    /// 列表、选中集合每变一次加 1：下面几个「按选中算出来的东西」靠它判断缓存还能不能用
    @ObservationIgnored var itemsVersion = 0
    /// 按键数据（v0.8 第一部分）：分发查它的查找表。程序里就是 `KeymapStore.shared`，测试换成自己造的
    @ObservationIgnored var keymapStore: KeymapStore = .shared
    @ObservationIgnored var gridVersion = 0
    @ObservationIgnored var cachedItemURLs: [URL]?
    @ObservationIgnored var selectedItemsCache: (items: Int, grid: Int, value: [MediaItem])?
    @ObservationIgnored var selectionSummaryCache: (items: Int, grid: Int, value: GridSummary)?
    @ObservationIgnored var listSummaryCache: (items: Int, value: GridSummary)?
    internal(set) var filter: MediaFilter
    internal(set) var currentIndex: Int?
    private(set) var counts: [MediaFilter: Int] = [.all: 0, .images: 0, .videos: 0]
    private(set) var hasOpenedFolder = false
    private(set) var openError: String?

    var current: MediaItem? {
        if let menuBarTarget { return menuBarTarget }
        guard let i = currentIndex, items.indices.contains(i) else { return nil }
        return items[i]
    }

    var isFirst: Bool { currentIndex == 0 }
    var isLast: Bool { currentIndex.map { $0 >= items.count - 1 } ?? true }
    /// 箭头是否可用：设置里打开“循环到第一个”后，两头也可以继续切
    /// 幻灯片里按这一轮的顺序和“循环播放”算（v0.8.1 BF22）
    var canGoPrevious: Bool { slideshow != nil ? slideshowHasStep(-1) : currentIndex.flatMap { Navigation.target(from: $0, delta: -1, count: items.count, wrap: settings.wrapAround) } != nil }
    var canGoNext: Bool { slideshow != nil ? slideshowHasStep(1) : currentIndex.flatMap { Navigation.target(from: $0, delta: 1, count: items.count, wrap: settings.wrapAround) } != nil }

    // MARK: 列表和同名文件合成（BrowserModel+List）

    /// 磁盘上全部支持的文件，按名称的自然顺序（`FolderScanner.scan` 的原样结果）；合成一项时藏起来的那个也在里面。
    /// 文件夹同步、小文件索引、读星级 / 标签 / 锁定都对它做
    internal(set) var allFiles: [MediaItem] = []
    /// 谁和谁合成一项：allFiles、开关、验明结论任何一个变了就重算
    internal(set) var grouping = FileGrouping.empty
    /// 验明过的一对、验不过的一对（换文件夹时清空；关掉开关不清，重新打开不用再验）
    @ObservationIgnored var pairVerified: Set<PairKey> = []
    @ObservationIgnored var pairRejected: Set<PairKey> = []
    /// 扫描时顺带记下的相机附带文件名（.LRF / .LRV / .THM）
    @ObservationIgnored var companionNames: [String] = []
    /// 一次性标记（PR-17）：拆合引起的重排之后的 itemsVersion。图标视图重排时看到它对得上，就保持眼前的格子不跳
    @ObservationIgnored var gridKeepAnchor: Int?
    /// 「正在核对… n / N」（PR-24）：不为 nil = 顶部正显示（当场验过了 0.5 秒才给值）
    internal(set) var pairCheck: PairCheckProgress?
    /// 当场验的那组并发任务；不为 nil = 正在核对（0.5 秒之前也算，Esc 同样取消）
    @ObservationIgnored var pairCheckTask: Task<PairVerdicts, Never>?
    /// 要动文件，但它们的星级还没写完，正在等（0.9.1 B2）：Esc 不等了，什么都不动
    @ObservationIgnored var ratingWaits = 0
    /// 其中移动、删除、改标签的几次：这期间按键都不响应。推出硬盘的不算
    @ObservationIgnored var ratingWaitsForFiles = 0
    @ObservationIgnored var ratingWaitCancels = 0
    /// 等了 0.5 秒以上：用批量操作的进度条显示「正在保存星级」，「停止」和 Esc 一样
    internal(set) var ratingWait: BatchProgress?
    @ObservationIgnored let ratingWaitCounter = BatchCounter()
    /// 当场验读文件用的读取器（测试换成慢的、说「不是一对」的）；nil = CaptureReader.read
    @ObservationIgnored var pairCheckReader: PairVerifier.Reader?
    /// 实况照片的小播放器（C13，PR2）：声音跟着 video 的静音和音量走
    @ObservationIgnored lazy var livePlayer = LivePhotoPlayer(audio: video)
    /// 这个文件夹里已经出过一条「第一次遇到」的提示（C14，PR-266：两种都有时这一次只出一条）；换文件夹清掉
    @ObservationIgnored var pairHintShownInFolder = false
    /// 文件夹有变化、0.3 秒合并后的那次同步还没做完（C7：planUnits 的第 0 步先把它做完）
    @ObservationIgnored var syncPending = false
    /// 这一版新增的多项提示框（批量 / 撤销时不止一项放不回去、没能删掉的副本，C8、C9）
    internal(set) var itemListReport: ItemListReport?
    /// 一项动到一半又放不回去的提示框（PR-119 至 PR-121）
    internal(set) var strandedAlert: OpSummary.Stranded?
    /// 排着队等前一个提示框关掉的提示框
    @ObservationIgnored var queuedReports: [QueuedReport] = []
    /// 有放不回去的：提示框都关掉后重扫一遍文件夹（PR-122）
    @ObservationIgnored var refreshAfterReports = false
    /// 单项删除确认框对应的那一份计划（确认后执行的就是它；确认框多出的一行按它写，PR-127）
    internal(set) var pendingDeletePlan: OpPlan?
    /// 合成一项的打星（C10）：一次一个编号，两个文件的写入结果都回来后汇总成一次反馈（PR-152、PR-153）
    @ObservationIgnored var pairRatingOps: [Int: PairRatingOp] = [:]
    /// 界面已经先变、还在等计划（先同步、当场验）才排写入的打星次数（C7–C12 审查第 1 条）：不为 0 时不接 ⌘Z
    var ratingPlansPending = 0
    /// Esc 取消当场验的次数：排队等别人核对的操作看到它变了，也算被取消（C7–C12 审查第 2 条）
    @ObservationIgnored var pairCheckCancels = 0 { didSet { ratingPlanCancels[ratingVisit, default: 0] += 1 } }
    /// 最后一次「先计划再写」的打星：后一次等前一次排上写入再计划，按按键的顺序写（C7–C12 审查第 2 条）
    @ObservationIgnored var ratingPlanChains: [String: Task<Void, Never>] = [:]
    /// 各文件夹还排着几次；各文件还排着几次。换文件夹不清：离开后的补写也算（0.9.1 B2）
    @ObservationIgnored var ratingPlansByFolder: [String: Int] = [:]
    @ObservationIgnored var queuedRatingFiles: [URL: Int] = [:]
    /// 每次打开文件夹期间按过几次 Esc 取消核对：在别的文件夹按的不算
    @ObservationIgnored var ratingPlanCancels: [Int: Int] = [:]

    // MARK: 大图

    private(set) var displayed: DecodedImage? {
        didSet { if displayed !== oldValue { displayedSince = .now } }
    }
    /// 这一份画面是什么时候换上来的：特效里的动图从这一刻开始放
    @ObservationIgnored private(set) var displayedSince = Date.distantPast
    /// 特效里退场的动图各停在哪一帧（0.9.1 B16）
    var effectStills: [URL: EffectStill] = [:]
    private(set) var displayedItem: MediaItem?
    /// 大图还没解码好时先显示缩略图
    private(set) var placeholder: CGImage?
    /// displayed 是这个文件在原地被改写（保存旋转、替换原图、撤销它们、被其他程序改动）之前的画面：
    /// 新内容解码好之前继续显示它，不清空成模糊的占位图
    private(set) var showingStaleDisplay = false
    /// 旧画面要额外转几下才和改写后的样子一致（保存旋转前浏览时转的方向）
    private(set) var heldTurns = 0
    private(set) var failure: DecodeFailure? {
        didSet { failureItem = failure == nil ? nil : stageItem }
    }
    /// failure 是哪一项的：每次赋值时记下当时的 stageItem。loadCurrent 换到别的一项时按它当场清掉上一项的 failure
    /// （阶段 5），开始幻灯片也用它再核对一遍
    @ObservationIgnored private(set) var failureItem: MediaItem?
    /// RAW：内嵌预览已显示，正在后台完整解码
    private(set) var isDecodingRaw = false
    private(set) var ambient: CGImage?
    private(set) var ambientItemURL: URL?
    /// 正在临时查看 RAW（v0.7 C17，PR12）：大图换去解这一项的 RAW，current 不变
    internal(set) var peekingOther = false
    /// 切过「临时查看 RAW / 回到 JPEG」之后，这一项里 JPEG ↔ RAW 换画面时带的比例和位置（PR-233）；
    /// peekToggled 为假时不用它，换图照常用 zoomCarry
    internal(set) var peekCarry: ZoomCarry?
    internal(set) var peekToggled = false
    /// 开始临时看 RAW 时大图上的 JPEG 画面：回到 JPEG 时直接换回，不再解一遍
    @ObservationIgnored private var peekBase: (item: MediaItem, image: DecodedImage)?

    // MARK: 界面

    var stripVisible = true
    private(set) var chromeVisible = true
    private(set) var zoomCommand: ZoomCommand?
    /// 当前缩放状态；没有图片时为 nil
    var zoomState: ZoomState?
    private(set) var toast: Toast?
    /// 当前文件的显示旋转（顺时针 90° 的倍数，只影响显示，不改文件）；切换文件后复位
    internal(set) var rotation = 0
    /// 大图实际要转的方向：显示旋转，加上改写前旧画面暂时保留的方向
    var stageRotation: Int { (rotation + heldTurns) % 4 }
    /// 当前显示的画面按显示方向的像素尺寸（旧画面暂留时按改写后的方向）
    var displayedPixelSize: CGSize? {
        guard let s = displayed?.pixelSize else { return nil }
        return heldTurns % 2 == 1 ? CGSize(width: s.height, height: s.width) : s
    }

    /// 鼠标停在提示条上：提示条不消失
    @ObservationIgnored var toastHovered = false
    @ObservationIgnored var toastFocused = false
    private var toastHeld: Bool { toastHovered || toastFocused }

    // MARK: 视频、设置、最近打开

    let settings: AppSettings
    let recents: RecentFolders
    /// 播放器自己是 @Observable，界面直接观察它的播放状态
    @ObservationIgnored let video: VideoPlayerController

    @ObservationIgnored private let pipeline: ImagePipeline
    /// 打开文件夹的那一次扫描（测试里等它做完）
    @ObservationIgnored private(set) var scanTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var fullResTask: Task<Void, Never>?
    @ObservationIgnored private var ambientTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    /// 自动隐藏的时间点：鼠标一直在动时只往后推，不每次都新建计时任务
    @ObservationIgnored private var hideDeadline = ContinuousClock.now
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var hoveredControls: Set<String> = []
    @ObservationIgnored var serial = 0
    @ObservationIgnored let ambientCache = AmbientCache()
    /// 大图区所在屏幕的长边物理像素（由大图区报告；没报告前按当前屏幕估算）
    @ObservationIgnored var screenMaxPixel: Int?
    /// 播放器报告放不了的视频：它的静帧解码好了也不显示，保持出错卡片
    @ObservationIgnored private var unplayable: MediaItem?
    /// 每次加载当前项加 1：排队解码时，新的一轮排在旧的前面
    @ObservationIgnored private var loadGeneration = 0
    /// 最近一次翻页的方向（1 = 往后，-1 = 往前）：RAW 的高清版只往这个方向预加载
    @ObservationIgnored private(set) var browseDirection = 1

    // MARK: 图标视图和多选（BrowserModel+Grid）

    /// 现在是哪种视图（spec SEL-01）
    internal(set) var viewMode: ViewMode = .gallery
    /// 所有目录使用同一套日期分组与组方向，列表生成前从设置恢复。
    var dateGrouping: DateGrouping = .none
    var groupDate: GroupDate = .automatic
    var groupsNewestFirst = true
    @ObservationIgnored var groupToday = GroupRule.day(of: Date())
    /// 测试里换成固定的时间
    @ObservationIgnored var groupNow: () -> Date = { Date() }
    @ObservationIgnored var groupedGridCache: (rule: GroupRule, sort: ItemSortOrder, entries: GridEntries)?
    @ObservationIgnored var ratingSortDeferred = false
    var viewingEffect: ViewingEffect = .plain { didSet { if viewingEffect == .plain { effectStills = [:] } } }
    var focusedEffect: ViewingEffect?
    var hiddenPicks: Set<URL> = []
    var frameRequest: FrameSessionRequest?
    var movieRequest: MovieSession?
    @ObservationIgnored var moviePicks = MoviePickOrder()
    var pickingMode = false
    var previewSelection: GridSelectionState?
    var isPicking: Bool { isGrid && (pickingMode || grid.selection.count > 1) }

    /// 图标视图的选中集合、焦点、⇧ 的起点。画廊视图里不用它。
    internal(set) var grid = GridSelectionState.empty {
        didSet {
            gridVersion &+= 1
            if let returnedFolderFocus, !grid.selection.isEmpty || grid.focus != returnedFolderFocus {
                self.returnedFolderFocus = nil
            }
        }
    }
    /// 返回父级网格后，允许直接用回车或 ⌘↓ 重进原目录。焦点移走或开始选择后失效。
    @ObservationIgnored private(set) var returnedFolderFocus: URL?
    /// 用于区分右键命中和实际选区，使菜单的显示／隐藏文案与信息卡一致。
    @ObservationIgnored private(set) var temporaryGridMenuTarget: MediaItem?

    /// 正在拼菜单栏的「文件」，信息卡指着没选中的这一张（VA5-17）。current 和 selectedItems 先看它，
    /// 所以每一项的文字、灰不灰、打不打勾都跟着卡片，不用逐项写。拼菜单在画界面时进行，不能像下面那样临时改 grid
    @ObservationIgnored private var menuBarTarget: MediaItem?

    var menuBarSelection: [MediaItem]? { menuBarTarget.map { [$0] } }

    func describingMenuBar<T>(_ body: () -> T) -> T {
        menuBarTarget = inspectedItem
        defer { menuBarTarget = nil }
        return body()
    }

    /// VA4-20：仅拼菜单或同步派发动作时临时指向命中项，在系统弹出菜单前即恢复。
    /// 不调用 gridClick，防止取消菜单时丢失焦点、筛选暂留、信息面板或已勾选的批次。
    func withGridMenuTarget<T>(_ item: MediaItem, _ body: () -> T) -> T? {
        guard isGrid, let index = items.firstIndex(of: item) else { return nil }
        if grid.selection.contains(item.url) { return body() }
        let saved = (grid, currentIndex, returnedFolderFocus)
        let folder = folderURL, version = itemsVersion, folders = subfolderURLs
        let hidden = hiddenPicks
        let previousTarget = temporaryGridMenuTarget
        temporaryGridMenuTarget = item
        defer { temporaryGridMenuTarget = previousTarget }
        grid = .single(item.url)
        currentIndex = index
        let result = body()
        guard isGrid, folderURL == folder else { return result }
        if itemsVersion == version, folders == subfolderURLs {
            (grid, currentIndex, returnedFolderFocus) = saved
        } else {
            // 评星可触发重排，系统选择器打开期间文件也可能消失。按原 URL 恢复，
            // 避免旧下标指向其他文件，或把临时命中项误记成筛选隐藏的勾选。
            hiddenPicks = hidden
            grid = restoredPresentationGrid(saved.0, picking: pickingMode)
            returnedFolderFocus = saved.2.flatMap { grid.focus == $0 ? $0 : nil }
            syncCurrentToGrid()
        }
        return result
    }

    /// 这一次进画廊视图，是在图标视图里双击、回车或空格进来的（spec V3）：Esc、空格可以回去
    internal(set) var cameFromGrid = false
    /// 请图标视图滚到这一张让它完整可见（serial 每次加 1）
    var gridScrollRequest: GridScrollRequest?
    /// 正在播放的视图切换动画（spec V2-03）；nil = 没有，或者这次只淡入淡出。只影响画面，模型状态已经切过去了
    internal(set) var viewSwitch: ViewSwitchTransition?
    /// 眼前的网格：切换动画从它那里问某一张缩略图在窗口里的位置
    @ObservationIgnored weak var gridGeometry: GridCollection.Coordinator?
    /// 临览、放映后以原可见格子及其屏幕内位置还原，重排或删图时允许回落到焦点。
    @ObservationIgnored var gridReturnAnchor: (url: URL, minY: CGFloat, scrollY: CGFloat)?
    /// 眼前的大图区：切回图标视图时立即藏起它的画面，过渡图从这里飞走
    @ObservationIgnored weak var stageView: ImageStageView?
    /// 图标视图报上来的排列：一行几列、一屏几行、第一张可见的是第几个（键盘移动用）
    @ObservationIgnored var gridColumns = 6
    @ObservationIgnored var gridVisibleRows = 3
    @ObservationIgnored var gridFirstVisible = 0
    /// 上一次收拾选中时的列表（算焦点落到哪用）
    @ObservationIgnored var gridKnownURLs: [URL] = []
    /// 文件夹同步发现的改名（旧 → 新），收拾选中时用一次
    @ObservationIgnored var gridPendingRenames: [URL: URL] = [:]
    /// 列表变化把唯一选中的那一张去掉了：接下来 select() 给的那一张顶上（单张删除后的落点，spec V4-06）
    @ObservationIgnored var gridLostOnlySelection = false

    // MARK: 批量操作（BrowserModel+Batch）

    /// 批量删除的确认框（spec X3-02）
    internal(set) var pendingBatchDelete: BatchDeleteRequest?
    /// 正在进行的批量操作；nil = 没有
    internal(set) var batchProgress: BatchProgress?
    /// 批量操作结束后的提示框（部分失败）
    internal(set) var batchReport: BatchReport?
    @ObservationIgnored var batchStop: BatchTrash.StopFlag?
    /// 已处理的个数，只有进度条看它（见 BatchCounter 的说明）
    @ObservationIgnored let batchCounter = BatchCounter()
    /// 批量操作进行中用户要求退出：做完这一批再退（spec X3-08）
    @ObservationIgnored var terminateAfterBatch = false
    /// 放行退出（测试里换成假的）
    @ObservationIgnored var replyToTerminate: @MainActor () -> Void = { NSApp.reply(toApplicationShouldTerminate: true) }

    @ObservationIgnored var gridDragSource: (any NSDraggingSource)?
    /// 正在拖出窗口的文件：格子变淡（spec X8-03）
    internal(set) var gridDragging: Set<URL> = []
    /// 图标视图里选中的那一张的基本信息（信息条右边的尺寸，spec V1-10）
    internal(set) var gridMeta: MediaMetadata?
    /// 这次运行里显示过相机预览图的文件（图标视图信息条上的标签，spec V1-10）
    internal(set) var cameraPreviewSeen: Set<URL> = []
    /// 相机预览图气泡对着哪个文件开着（PV2）；nil = 关着
    var cameraPreviewPopoverURL: URL?
    /// 气泡上次关掉的时间：再点黄标时区分「刚被系统关掉」（PV2-04）
    @ObservationIgnored var cameraPreviewPopoverClosedAt: Date?
    /// 在这张图上点黄标时收起了说明卡：在这张图上说明卡不再回来，切到别的文件后照常（设计师修改意见 1）
    @ObservationIgnored var cameraPreviewHintHeldFor: URL?

    // MARK: 信息面板（BrowserModel+Info）

    /// 面板开着时切换文件也保持打开
    var infoVisible = false
    /// 右键查看未勾选项时，只有信息卡临时指向这个文件。网格、底栏和放映仍用原选区。
    var gridInfoTarget: MediaItem?
    var info: InfoContent?
    @ObservationIgnored var infoTask: Task<Void, Never>?
    @ObservationIgnored var metadataCache: [String: MediaMetadata] = [:]

    // MARK: 删除到废纸篓（BrowserModel+Trash）

    /// 等待确认删除的文件（显示确认对话框）
    var pendingDelete: MediaItem?
    /// 确认对话框里“不再询问”的勾选
    var deleteDontAsk = false
    var undoHistory = UndoHistory() {
        didSet { if let id = toast?.undoID, id != undoHistory.lastID { hideToast() } }
    }
    /// 一览自己改动文件夹（删除、撤销）的次数：文件夹同步据此丢弃过期的扫描结果
    @ObservationIgnored var localChangeSerial = 0
    /// 正在移到废纸篓或放回：期间再按 ⌫ / ⌘Z 不重复执行
    @ObservationIgnored var trashBusy = false
    /// 正在导出为 JPEG 的 RAW（spec C6-08）：一次只导出一张，期间「导出为 JPEG」置灰
    var exportingURL: URL?
    /// 删掉这一步自己建、现在已经空了的文件夹（测试里换成能看一眼当时状态的，v0.8 RV-09）。在读盘队上调
    @ObservationIgnored var emptyFolderRemover: @Sendable (CreatedFolder) -> RemoveEmptyOutcome = { FolderIO.removeIfEmpty($0) }
    /// 选择目标文件夹面板的替身（测试用）：nil 时弹系统面板
    /// 选文件窗口开着；测试里 `musicChooser` 直接给出文件
    @ObservationIgnored var choosingMusic = false
    @ObservationIgnored var musicChooser: (() -> URL?)?
    @ObservationIgnored var transferFolderChooser: ((BatchTransfer.Mode, Int) -> URL?)?
    /// 正在设为桌面壁纸的文件（spec WP2-02）：期间「设为桌面壁纸」置灰
    var settingWallpaperURL: URL?
    /// 设壁纸用的系统接口和副本目录；测试进程里自动是假的（技术方案 3.4.5）
    @ObservationIgnored var wallpaper = WallpaperService.makeDefault()
    /// 共享、打开方式用的系统接口；测试进程里自动是假的（不弹面板、不启动别的应用）
    @ObservationIgnored var handOff: FileHandOff = FakeFileHandOff.makeDefault()
    /// 菜单栏「文件 › 打开方式」的内容按作用对象缓存：菜单栏每次重算都会问，不能每次都去查系统（技术方案 3.5）
    @ObservationIgnored var openWithCache: (urls: [URL], items: [FileMenuItem])?

    // MARK: 文件夹变化同步（BrowserModel+Sync）

    /// 刚新增的文件：缩略图高亮 2 秒
    var freshURLs: Set<URL> = []
    @ObservationIgnored var watcher: FolderWatcher?
    /// 在后台算真实路径、随后建监视的那一步（v0.8：realpath 不在主线程上做）
    @ObservationIgnored var watchTask: Task<Void, Never>?
    @ObservationIgnored var syncTask: Task<Void, Never>?
    @ObservationIgnored var freshTask: Task<Void, Never>?

    // MARK: 筛选（BrowserModel+Filter）

    /// 用户选的筛选条件原样（含在当前类型下暂时不起作用的值，v0.7 FL-121）；只对当前窗口，换文件夹清空（spec F-06）。
    /// 生效的那一份是 browseFilter（BrowserModel+Filter）
    var chosenFilter = BrowseFilter()
    /// 清除前的那一组：条件原样（含暂时不起作用的）加类型（v0.8.1 FB5）；「恢复」用，换文件夹清掉（v0.7 FL-85 至 FL-89）
    @ObservationIgnored var clearedFilter: ClearedFilter?
    var filterPanelOpen = false
    /// 暂留：当前文件已经不符合条件，但留在结果里直到切走（spec F-01）
    @ObservationIgnored var stickyURL: URL? {
        // 暂留结束的各条路径（改条件、换类型、切走）同时结束批量评星的暂留
        didSet { if stickyURL == nil { stickyBatch.removeAll() } }
    }
    /// 图标视图里批量评星后不再符合条件、暂留在原位的文件（spec X7-05）：选中集合变化时一起消失
    @ObservationIgnored var stickyBatch: Set<URL> = []
    /// 结果变空前最后在看的文件：清除或放宽筛选后回到它（spec F1-03）
    @ObservationIgnored var emptyResultAnchor: MediaItem?
    /// 筛选事实表的版本号（技术方案第三部分 3.2.2）：allItems、分组、星级、标签、锁定、拍摄信息任何一个变了加 1。
    /// 被观察：面板、类型切换上的数字靠它知道要重算；两个缓存本身不被观察
    var factsRevision = 0
    @ObservationIgnored var factsCache: (revision: Int, table: FactsTable)?
    @ObservationIgnored var facetsCache: (revision: Int, type: MediaFilter, filter: BrowseFilter, value: FilterFacets)?

    // MARK: 拍摄信息（BrowserModel+Capture）

    /// 每个文件的拍摄信息（只放内存）。不被观察：界面只通过 factsRevision 知道它变了
    @ObservationIgnored var captureRecords: [URL: CaptureRecord] = [:]
    /// 上一次排列表时用的那份拍摄信息。读取途中列表不重排，标题也按它分，两边才对得上
    @ObservationIgnored var arrangedCapture: [URL: CaptureRecord] = [:]
    /// 每条记录是文件哪个版本的（大小 + 修改时间）
    @ObservationIgnored var captureStamps: [URL: CaptureStamp] = [:]
    /// 还没读到的文件和要读的版本
    @ObservationIgnored var capturePending: [URL: CaptureStamp] = [:]
    /// 第一遍读取的进度：开始 0.3 秒后还没读完才有值，读完置空
    var captureProgress: CaptureProgress?
    /// 第一遍读完；之后新来的文件不会让它变回 false
    var captureComplete = false
    @ObservationIgnored var captureStarted = false
    /// 这次打开期间连续超时、认为盘不在了（FL-108）
    @ObservationIgnored var captureDiskGone = false
    /// 超时、盘断开没读到的文件：界面上按无记录算，重新打开或刷新时再读
    @ObservationIgnored var captureUnread: Set<URL> = []
    @ObservationIgnored var captureLoadTask: Task<Void, Never>?
    /// 换文件夹加 1：上一个文件夹读回来的结果对不上就丢
    @ObservationIgnored var captureGeneration = 0
    @ObservationIgnored var captureCounter = CaptureProgress(done: 0, total: 0)
    /// 读取的调度（让位、超时）和本次运行里读过的结果；测试换成假的
    @ObservationIgnored var captureScheduler = CaptureScheduler()
    @ObservationIgnored var captureMemo = CaptureMemo.shared

    // MARK: 排序（BrowserModel+Sort）

    /// 用户选的排序：面板、菜单、计数旁的标记都看它（ST-17、ST-23、ST-48）
    var sortOrder = ItemSortOrder.nameAscending
    /// 不为 nil = 正在等拍摄信息读完，列表暂时保持这个顺序（ST-21、ST-24）
    @ObservationIgnored var sortHeldOrder: ItemSortOrder?
    /// 等读完是用户自己选「拍摄时间」引起的（读完出 ST-20 的提示条）；否则是打开文件夹带来的（读完直接收起，ST-24）
    @ObservationIgnored var sortHeldByUser = false
    /// 「正在读取拍摄信息…」那条提示条的编号：读完时还是它才收起（被别的提示条顶掉就不管）
    @ObservationIgnored var sortWaitToastSerial: Int?

    // MARK: 评星（BrowserModel+Rating）

    /// 已经读出来的星级（0 = 未评星）；没有的键表示还没读到
    var ratings: [URL: Int] = [:] { didSet { factsRevision &+= 1 } }
    /// 星级全部读完了
    var ratingsLoaded = false
    /// 当前文件夹能不能写（只读磁盘、写保护卡时 false，spec S-16）
    var folderWritable = true
    /// 按 0–5 时的闪现（spec R1-05）
    var ratingFlash: RatingFlash?
    /// 顶部提示卡片（快捷键变化、.xmp 说明），一次只显示一个（spec U2-03）
    var hint: HintCard?
    @ObservationIgnored var hintQueue: [HintCard] = []
    /// 这次启动显示了快捷键变化提示（新版本提醒顺延，spec U2-03）
    @ObservationIgnored var upgradeNoticeShown = false
    @ObservationIgnored var ratingInfo: [URL: RatingInfo] = [:]
    /// 磁盘上已经确认的星级（写失败时界面恢复成它）
    @ObservationIgnored var persistedRatings: [URL: Int] = [:]
    /// 每个文件还没写完的评星记录条数（写失败时从撤销记录里拿掉）
    @ObservationIgnored var unconfirmedRatingEntries: [URL: Int] = [:]
    @ObservationIgnored var pendingRatingWrites = 0
    @ObservationIgnored var inFlightRatingWrites: [URL: Int] = [:]
    /// 正在写的文件最后会写成几星
    @ObservationIgnored var writingRatings: [URL: Int] = [:]
    /// 界面已经先变、还没轮到写的打星次数（按文件）
    @ObservationIgnored var ratingsShownAhead: [URL: Int] = [:]
    /// 第几次打开文件夹（每次清空星级加一）：离开又回来，地址一样，但已经不是同一次
    @ObservationIgnored var ratingVisit = 0
    @ObservationIgnored var sidecars: SidecarIndex = .empty
    @ObservationIgnored var ratingWriter = RatingWriter()
    @ObservationIgnored var ownWrites = OwnWriteLedger()
    @ObservationIgnored var ratingLoadTask: Task<Void, Never>?
    /// 读到的旧值晚到时丢掉（见 ReadOrder）
    @ObservationIgnored var ratingOrder = ReadOrder()
    @ObservationIgnored var tagOrder = ReadOrder()
    @ObservationIgnored var protectionOrder = ReadOrder()
    /// 后台读星级、读标签用的函数。测试换成能卡住的，重现“旧值晚到”
    @ObservationIgnored var ratingReader: @Sendable ([MediaItem], SidecarIndex) async -> [(URL, RatingInfo)] = { BrowserModel.readChunk($0, sidecars: $1) }
    @ObservationIgnored var tagReader: @Sendable ([URL]) async -> [(URL, [FinderTag]?)] = { FinderTags.readChunk($0) }
    /// 访达标签（v0.6 TG1，只读）：没有键 = 还没读到；读不出的文件按没有标签显示，记在 unreadableTags
    var tags: [URL: [FinderTag]] = [:] { didSet { factsRevision &+= 1 } }
    var tagsLoaded = false
    @ObservationIgnored var unreadableTags: Set<URL> = []
    @ObservationIgnored var tagLoadTask: Task<Void, Never>?
    /// 受保护（文件已锁定）的文件（v0.6 LK1）：后台读，外部改了锁定时重读
    var protectedURLs: Set<URL> = [] { didSet { factsRevision &+= 1 } }
    @ObservationIgnored var protectionLoadTask: Task<Void, Never>?
    /// 正在写标签（多选在后台逐个写）：期间不接新的标签操作
    var tagWriteBusy = false
    /// ⌃1–⌃7、⌃0 后的闪现（spec TG8-05）
    var tagFlash: TagFlash?
    /// 「标签…」面板对着哪些文件开着（TG9）；nil = 关着
    var tagsPanelTargets: [URL]?
    /// 右键未勾选项的标签面板。用户改选、文件被替换或离开网格后失效。
    var gridTagsPanel: (target: MediaItem, selection: Set<URL>)?
    /// 同一种标签问题 10 秒内不重复提示（spec TG7-07）
    @ObservationIgnored var lastTagProblem: (text: String, at: Date)?
    @ObservationIgnored var flashTask: Task<Void, Never>?
    /// 同一种写入失败 10 秒内不重复提示（spec S-14）
    @ObservationIgnored var lastWriteFailure: (error: RatingWriteError, at: Date)?
    @ObservationIgnored var hoveringVideoBar = false
    /// 还在写盘的批量评星（spec X7-04）：编号 → 还剩几个、哪些没写成
    @ObservationIgnored var ratingBatches: [Int: RatingBatchProgress] = [:]

    // MARK: 全屏（BrowserModel+FullScreen）、边缘唤出（BrowserModel+StageMode）

    var isFullScreen = false { didSet { if oldValue != isFullScreen { focusedEffect = nil } } }
    /// 铺满、全屏时鼠标到了顶部边缘：顶部栏（全屏时连同菜单栏）出现
    var edgeTopRevealed = false
    /// 铺满、全屏时鼠标到了底部边缘：缩略图栏浮出来
    var edgeBottomRevealed = false
    /// 全屏时鼠标在动：左右箭头淡入，静止 2 秒淡出（铺满时箭头始终不显示）
    var edgeArrowsVisible = false
    @ObservationIgnored var edgeBottomTask: Task<Void, Never>?
    @ObservationIgnored var edgeIdleTask: Task<Void, Never>?
    @ObservationIgnored var edgeHoveringDock = false
    /// 最后一次记下的鼠标位置（离窗口顶边、窗口内容高度）；面板关掉时按它决定顶部栏收不收（VX-66）
    @ObservationIgnored var edgeLastMouse: (yFromTop: CGFloat, height: CGFloat)?
    /// 浮动控制条（视频控制条）此刻显示着；有自己的 2.5 秒计时，不跟「自动隐藏控件」（VX-10 至 VX-16）
    var floatingBarVisible = true
    @ObservationIgnored var floatingBarHolds: Set<FloatingBarHold> = []
    @ObservationIgnored var floatingBarDeadline = ContinuousClock.now
    @ObservationIgnored var floatingBarTask: Task<Void, Never>?
    /// 铺满窗口的提示（VX-36、VX-40）：此刻显示的是哪一种
    var fillHint: FillHint?
    @ObservationIgnored var fillHintTask: Task<Void, Never>?
    /// 这次打开窗口后还没判断过要不要出「打开窗口时已经铺满」的短提示（每次打开窗口一次，不存盘）
    @ObservationIgnored var fillRestoredHintPending = true
    /// 主窗口是否是键盘焦点窗口（设置窗口在前面时，菜单里的单键快捷键不能删文件）
    var mainWindowIsKey = true
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var windowObservers: [NSObjectProtocol] = []

    // MARK: 滚轮分流（BrowserModel+Wheel）

    /// 缩略图条背后的滚动视图（TW1）
    @ObservationIgnored weak var stripScrollView: NSScrollView?
    /// 让缩略图条自己滚到某个横向位置（第二个参数：要不要动画）。由缩略图条交上来，走 SwiftUI 的 ScrollPosition：
    /// 直接改 NSClipView 的 bounds 时 SwiftUI 不知道，macOS 15 上它刷新时会把位置拉回它记着的地方（滚动抽搐）
    @ObservationIgnored var stripScroller: ((CGFloat, Bool) -> Void)?
    /// 一格一格的滚轮连滚时在「上一次的目标」上累加（TW-03）
    @ObservationIgnored var stripWheelTarget: CGFloat?
    @ObservationIgnored var stripWheelTime: TimeInterval = 0
    /// 控制条上停止滚动 0.8 秒后放开 .wheel
    @ObservationIgnored var barWheelRelease: Task<Void, Never>?

    // MARK: 视频小工具（BrowserModel+VideoTools）

    /// 倍速菜单开着（VT-02 至 VT-04）。开着时控制条不淡出，Esc 只关它（VX-56）
    var speedMenuOpen = false
    /// 把当前画面存为图片（VT3）：正在存、存不了时留着的那一帧、右键菜单是不是对着当前这一张（VT-33）
    var frameSave = FrameSaveState()

    // MARK: 幻灯片（BrowserModel+Slideshow）

    /// 进行中的幻灯片；nil = 没在放。幻灯片是叠在铺满 / 全屏上的一段会话，置空布局就回到原样（技术方案第三部分 3.4.1）
    var slideshow: SlideshowSession?
    @ObservationIgnored let slideshowRuntime = SlideshowRuntime()

    // MARK: 记住位置（BrowserModel+FolderMemory）

    /// 每个文件夹上次看到哪一张。正式运行是 FolderMemory.shared，跑测试时每个模型一份只在内存里。
    @ObservationIgnored var folderMemory: FolderMemory = AppDefaults.dataDirectory == nil ? FolderMemory(fileURL: nil) : .shared
    /// 「清除菜单」之后、下一次打开文件夹之前不记位置（RM-15，PRD 1.10 第 1 条）
    @ObservationIgnored var positionsSuspended = false
    /// 当前文件夹打不开、只显示单个文件（扫描结果的 folderUnreadable）：不记位置（RM-27）
    @ObservationIgnored var folderUnreadable = false

    // MARK: 换图保持放大（BrowserModel+ZoomCarry）

    /// 放大着离开上一张时记下的比例和位置（ZM）；只在内存，不跨启动（ZM-31）。外面读 zoomCarry
    var zoomCarryState: ZoomCarryState?
    /// 放大着换图时，占位缩略图按这个原图尺寸摆（ZM-08 的 ②）；nil = 按缩略图自己的尺寸
    internal(set) var placeholderPixelSize: CGSize?

    // MARK: 快捷键速查（BrowserModel+CheatSheet）

    /// 速查表开着（KH1）；只在内存。开关只走 toggleCheatSheet / closeCheatSheet
    internal(set) var cheatSheetOpen = false

    // MARK: 常用文件夹（BrowserModel+Favorites）

    /// 一次送到常用文件夹超过 20 项时的确认框（TF-53 至 TF-65）；nil = 没开着。只经 askFavoriteConfirm / answerFavoriteConfirm 改
    internal(set) var pendingFavoriteTransfer: FavoriteTransferRequest?
    /// 常用文件夹动手之前的检查还没回来（v0.8 FV-57、FV-124）：期间常用文件夹的键、菜单项没有反应，别的操作照常（不再占 trashBusy）
    /// 要观察（v0.8 RV-08）：菜单里的常用文件夹项跟着它变灰、变亮（FV-85）
    var favoriteSending = false
    /// 最近一次摆出边栏“设为常用文件夹 ›”时那一行的状态（v0.8 FV-96）：选了一行后按它知道的“能不能写”决定要不要在后台查
    @ObservationIgnored var favoriteSlotFacts: SidebarFolderFacts?
    /// 设为常用文件夹时怎么探磁盘（取卷标识、能不能写、是不是同一个文件夹；测试里换成假的）
    @ObservationIgnored var favoriteSlotProbe = FavoriteFolders.Probe.live
    /// 检查时怎么看磁盘（测试里换成卷只读、连不上、慢的假的）
    @ObservationIgnored var favoriteLook = FavoriteFolders.Look.live
    /// 送完数「那里现在有 N 项」（测试里换成慢的假的，FV-102）
    @ObservationIgnored var favoriteCounter: @Sendable (URL, PairingSettings) -> Int? = { FavoriteFolders.itemCount(in: $0, pairing: $1) }

    // MARK: 边栏（v0.8 第二部分，BrowserModel+Sidebar）

    /// 文件夹边栏的状态（开关、宽度、树、收藏、卷）。设置和其他设置存在同一个域里
    @ObservationIgnored let sidebar: SidebarModel
    /// 换文件夹 2 秒后清内存缓存的那一次（实验 X12 的退路，BrowserModel+MemoryTrim）
    @ObservationIgnored var memoryTrimTask: Task<Void, Never>?

    // MARK: 新建文件夹、用所选项新建文件夹（v0.8 第二部分做法 A13，BrowserModel+NewFolder）

    /// 开着的新建文件夹对话框；nil = 没开着。只经 BrowserModel+NewFolder 里的函数改
    internal(set) var folderDialog: FolderDialog?
    /// 建文件夹被系统拒绝时的提示框（NF-26）；nil = 没开着
    internal(set) var folderCreateFailure: FolderCreateFailure?
    /// 对话框打开时看“建在哪”（测试里换成只读、没有权限、慢的假的）
    @ObservationIgnored var folderProbe: @Sendable (URL) -> LocationProbe = { FolderIO.probeLocation($0, followLink: true) }
    /// 真的建文件夹（测试里换成磁盘满、断线等会失败的假的）
    @ObservationIgnored var folderCreator: @Sendable (String, URL) -> Result<CreatedFolder, FolderIOError> = BrowserModel.liveFolderCreator
    /// 对话框的编号：每打开一次加一，后台探测回来时对不上就扔掉
    @ObservationIgnored var folderDialogSerial = 0

    // MARK: 上一个 / 下一个文件夹（v0.8 第二部分做法 A10，BrowserModel+FolderNav）

    /// 正在找的这一轮（只在内存）
    @ObservationIgnored var folderSearch: FolderSearch?
    @ObservationIgnored var folderSearchTask: Task<Void, Never>?
    @ObservationIgnored var folderSearchSerial = 0
    /// 找了 0.5 秒还没找到：底部的“正在找下一个文件夹…”（GO-19）。true = 往后找，false = 往前找，nil = 不显示
    var folderSearchChip: Bool?
    /// 找的时候怎么碰盘（测试里换成会卡住、会失败的假的）
    @ObservationIgnored var folderNavIO = FolderNavIO.live
    /// 连按时最后一次按键后再等多久才打开（中间经过的不打开，GO-22、GO-68）
    @ObservationIgnored var siblingSettle: Duration = .milliseconds(200)
    /// 找了多久还没找到才出提示（GO-19）
    @ObservationIgnored var folderSearchChipDelay: Duration = .milliseconds(500)
    /// 同级文件夹“有没有照片”的结果，按文件夹路径记，带着当时的修改时间（变了就重看）；刷新时清掉
    @ObservationIgnored var mediaProbeCache: [String: (modified: Date, probe: MediaProbe)] = [:]

    // MARK: 后退 / 前进（v0.8 第二部分做法 A10，FT17，BrowserModel+FolderNav）

    /// 这个窗口里依次打开过的文件夹（只在内存，GO-40）。菜单项灰不灰读它，所以要被观察
    var folderHistory = FolderHistory()
    /// 后退 / 前进正在打开、还没打开完的那个文件夹：连按时从它接着往前（往后）退
    @ObservationIgnored var historyCursor: URL?
    /// 正在打开、还没换过去的文件夹：连按 ⌘↑、⌥⌘↑ ⌥⌘↓ 从它接着算（v0.8.1 BF12）
    @ObservationIgnored var openingFolder: URL?
    /// 上一次后退 / 前进之前的记录和位置：取出的文件夹已经不在时退回去、丢掉它再取下一个（GO-41）
    @ObservationIgnored var historyStep: (back: Bool, before: FolderHistory, cursor: URL?)?

    // MARK: 拖到边栏、推出（v0.8 第二部分做法 A6、A14，尽量做；BrowserModel+SidebarDrop、BrowserModel+Eject）

    /// 正在拷贝或移动（含撤销移回）的文件所在的卷和目标所在的卷（挂载点）：这些盘不能推出（SB-156、DR-37）。按次数记，同一个卷可能同时被两件事用着
    @ObservationIgnored var activeTransferVolumes: [String: Int] = [:]
    /// 正在推的卷（挂载点）：同一个盘连点两次只推一次
    @ObservationIgnored var ejectingVolumes: Set<String> = []
    /// 推出怎么做（测试里换成假的：被占用、别的原因）
    @ObservationIgnored var volumeEjector = VolumeEjector.live
    /// 推出时自己刚停掉了东西、系统还说被占用：等多久再试一次（实验 X15：视频停掉后 0.5 秒内关掉文件）
    @ObservationIgnored var ejectRetryDelay: Duration = .milliseconds(500)

    init(settings: AppSettings = .shared, recents: RecentFolders = .shared, pipeline: ImagePipeline = .shared) {
        self.settings = settings
        self.recents = recents
        self.pipeline = pipeline
        slideshowRuntime.options.readSound(settings)
        sidebar = SidebarModel(store: SidebarStore(defaults: settings.store))
        video = VideoPlayerController(
            loopAtEnd: { settings.loopVideo },
            autoplay: { settings.autoplayVideo }
        )
        filter = settings.initialFilter()
        video.onPlaybackFailed = { [weak self] item, message in self?.videoPlaybackFailed(item, message: message) }
        wireSidebar()
    }

    // MARK: - 打开

    /// 启动时：设置里选了“打开上次的文件夹”，并且没有从访达等处打开文件时，打开最近一个还在的文件夹
    func reopenLastFolderIfNeeded() {
        // 跑单元测试时一览是宿主程序：不去打开用户真实的文件夹
        let underTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        guard !underTests, settings.reopenLastFolder, !openRequested else { return }
        // 文件夹、封面是否还在都在后台检查（可能在断开的移动硬盘或网络盘上，不能卡住主线程）
        Task {
            await recents.refreshAvailability()
            guard !openRequested, let last = recents.existing(limit: 1).first else { return }
            // 以文件夹方式打开，停在哪一张按记住的位置（和「打开…」、最近打开、拖进来同一段代码，RM-06、RM-11）
            open(last.url, asFolder: true)
        }
    }

    /// 已经要求打开过文件（启动时用来判断要不要自动打开上次的文件夹）
    private(set) var openRequested = false

    /// 进入相框即撤回尚未完成的导航，避免迅速退出编辑后才收到上次读盘的结果。
    func cancelNavigationForFrame() {
        cancelFolderSearch()
        sidebar.leaveKeyboardFocus(openPending: false)
        guard sidebar.cancelActiveOpen() else { return }
        scanTask?.cancel()
        openingFolder = nil
        restoreInterruptedHistory()
    }

    private func restoreInterruptedHistory() {
        historyCursor = nil
        if let step = historyStep { folderHistory = step.before }
        historyStep = nil
    }

    /// asFolder：这次打开算「打开文件夹」（启动时回到上次的文件夹，传进来的是上次停留的文件），视图按设置来。
    /// via：从哪来（v0.8 技术方案 A9）。边栏、上一级、上一个 / 下一个、后退 / 前进都走这里，规则和 ⌘O 一样（需求 4.4）；
    /// 只有读不了时怎么办、要不要记进后退记录按 via 分
    func open(_ url: URL, asFolder: Bool = false, via: OpenRoute = .other) {
        // FR1-08：先把去向交给编辑器，确认前不碰原目录的浏览记录、选择和读取状态。
        if frameRequest != nil {
            guard canOpenFromOutside else { return }
            if sidebar.list.isCurrentPath(url.standardizedFileURL.path) {
                closeSidebarOverlay()
            } else {
                queueFrameNavigation(url, asFolder: asFolder, via: via)
            }
            return
        }
        // 批量操作进行中不能切换文件夹（spec X3-08）
        guard !batchRunning else { return }
        // 从别的访达窗口直接打开刚导出的成片，等同于在成功页按「完成」再打开。
        if via == .other, !asFolder, let session = movieRequest, case let .saved(output) = session.phase,
           output.standardizedFileURL == url.standardizedFileURL {
            closeMovie(session)
        }
        // ⌘O、打开最近使用、访达、程序坞、拖进窗口（v0.8 RV-01）：确认框、对话框开着，或删除 / 撤销正在进行时不打开，
        // 框留在原来的文件夹上。别的入口各自已经按 canSwitchFolder 拦过
        if via == .other, !canOpenFromOutside { return }
        stopSlideshow(.auto)   // 打开别的文件夹：先退出幻灯片（SL-103）
        openRequested = true
        scanTask?.cancel()
        // 用别的方式换了文件夹：正在找的上一个 / 下一个文件夹取消（GO-23）
        if via != .sibling { cancelFolderSearch() }
        // 用别的方式换了文件夹：后退 / 前进连按的那一串到此为止
        if via != .history {
            historyCursor = nil
            historyStep = nil
        }
        // 从边栏点的读不了时保持原样（SB-88、SB-89）：读成功了再清
        if via != .sidebar { openError = nil }
        // 告诉边栏开始读了（v0.8 第六部分接口 A）；下面每一条出口都配一次 sidebarOpenEnded
        sidebarOpenBegan(url, via: via)
        openingFolder = asFolder ? url : nil
        // 顶部圆箭头与空状态的「返回」始终回父级网格（VA4-02）。普通进出子文件夹仅在图标视图中保持网格（GF-42）。
        let stayInGrid = via == .parentGrid || (viewMode == .grid && (via == .descend || via == .enclosing))
        saveRecentCover()
        rememberPosition()   // 离开这个文件夹：记下停在哪一张（RM-01）
        Perf.mark("open")
        let pipeline = self.pipeline
        scanTask = Task {
            // 重新打开文件夹：之前记住的“打不开”可能已经过时（文件被修好或换掉）
            await pipeline.clearFailures()
            guard !Task.isCancelled else {
                sidebarOpenEnded(url, outcome: .cancelled)
                return
            }
            // 扫描和“是不是文件夹”都在这个卷自己的读盘队上（v0.8 A5）：换文件夹变成高频动作，点到断线的网络盘只卡它自己那条队，
            // 不占 Swift 并发的公共线程
            let result = await DiskQueues.shared.run(for: url) { Result { try FolderScanner.open(url) } }
            // 读的期间开始了删除、移动：等它做完；弹出了确认框、对话框：这一次不换，框留在原来的文件夹上（v0.8.1 BF3）
            while !Task.isCancelled, frameRequest == nil, !canOpenFromOutside, !batchModalOpen, pendingDelete == nil {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else {
                sidebarOpenEnded(url, outcome: .cancelled)
                return
            }
            openingFolder = nil
            // 读盘期间进入了相框，迟到的结果不能替换编辑器背后的目录。
            guard frameRequest == nil, canOpenFromOutside else {
                restoreInterruptedHistory()
                sidebarOpenEnded(url, outcome: .cancelled)
                return
            }
            switch result {
            case .success(let r):
                if via == .sidebar { openError = nil; sidebarOpenSucceeded(url) }   // 浮出的边栏：打开成功才收回（v0.8 UI-04）
                // 记进系统的“最近使用”（系统会为它取书签，要碰盘）：v0.8 挪到扫描成功之后，读不了的位置不去碰
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
                // 打开的是一个具体文件：始终先用画廊视图看它；打开文件夹：按设置（spec V6-03、V6-04）
                prepareView(forFolder: asFolder || r.openedFolder, stayInGrid: stayInGrid)
                // 换了文件夹：之前的删除不能再撤销（文件夹已经不在眼前）
                if r.folder.standardizedFileURL.path != folderURL?.standardizedFileURL.path { undoHistory.removeAll() }
                let previous = folderURL
                apply(r, returningFromFolder: via == .parentGrid ? previous : nil)
                // 回到上一级（⌘↑、路径菜单、后退）：选中刚才那个文件夹的格子（GF-45、GF-46）
                if via == .enclosing || via == .history { selectChildAfterAscending(from: previous) }
                // 后退记录（GO-36、GO-38）：后退 / 前进打开的不记；别的方式打开了新文件夹，离开的那个进后退记录、能前进的清掉
                if via == .history {
                    historyCursor = nil
                    historyStep = nil
                } else {
                    folderHistory.visit(previous, to: r.folder)
                }
                if !r.folderUnreadable {
                    recents.record(folder: r.folder, cover: current?.url, itemCount: r.items.count)
                    startWatching(r.folder)
                } else {
                    stopWatching()
                }
                if r.folderUnreadable {
                    openError = String(localized: "没有权限读取“\(FolderDisplayName.name(of: r.folder))”文件夹，只显示这一个文件。可以到“系统设置 › 隐私与安全性 › 文件与文件夹”里允许一览访问。",
                                       comment: "打开文件时读不到所在文件夹；%@ 是文件夹名")
                }
                sidebarOpenEnded(url, outcome: .opened(r.folder))
            case .failure(let error):
                Log.app.error("打开失败 \(error.localizedDescription, privacy: .public)")
                let problem = FolderIO.problem(for: error, onNetworkVolume: FolderIO.isOnNetworkVolume(url.path))
                // 边栏（接口 A）：先报结束，下面几条出口都不再报
                sidebarOpenEnded(url, outcome: SidebarOpenOutcome(problem))
                sidebar.closeOverlayOnOpen = nil   // 打开不成功：浮出的边栏留着，那一行下面显示原因（v0.8 UI-04）
                // 后退 / 前进取出的文件夹已经不在了：跳过它，接着取再前（再后）一个；都不在时不换（GO-41）
                if via == .history, problem == .missing {
                    historyTargetMissing(url)
                    return
                }
                if via == .history {
                    // 读不了（没有权限、连不上）：照 0.7 出“无法打开”，记录已经挪到它，从当前文件夹接着算
                    historyCursor = nil
                    historyStep = nil
                }
                // 从边栏点的、没有权限或连不上：不换右边、不出“无法打开”，只让边栏把这一行标出来（SB-88、SB-89）
                if via == .sidebar {
                    // 找不到：只有收藏本身才在边栏里变淡、说明（SB-62）；别的照 0.7 出“无法打开”
                    if problem == .denied || problem == .unreachable || (problem == .missing && sidebar.isFavorite(url.path)) {
                        sidebarOpenFailed(url, problem: problem)
                        return
                    }
                }
                openError = String(localized: "无法打开：\(error.localizedDescription)", comment: "%@ 是系统给出的错误说明")
            }
        }
    }

    /// 显示扫描结果（测试里直接调用，绕过文件扫描）
    func apply(_ result: FolderScanner.Result, returningFromFolder previousChild: URL? = nil) {
        Perf.mark("folder scanned")
        let folderChanged = result.folder.standardizedFileURL.path != folderURL?.standardizedFileURL.path
        retryFailedReads()
        if folderChanged {
            // 上一个文件夹里还在显示的“已清除筛选 · 恢复”“撤销 ⌘Z”提示条立即消失（v0.8 GO-45、GO-59）：
            // 撤销记录已经清空，筛选已经换了，点了也没有意义
            if let action = toast?.action, Self.folderBoundToastActions.contains(action) { hideToast() }
            resetRatings()
            resetCapture()
            resetTags()
            resetProtection()
            resetBrowseFilter()
            resetGridSelection()
            resetPairs()
            // 边栏自动展开到它、灰色高亮（SB-69）：只按路径文字，不碰盘
            sidebar.currentFolderDidChange(result.folder)
            scheduleMemoryTrim(for: result.folder, previous: folderURL)
        }
        folderURL = result.folder
        applyingScan = true
        hasOtherFiles = result.hasOtherFiles
        subfolders = result.subfolders
        adoptScannedFiles(result.items, companions: result.companions, folderChanged: folderChanged)
        sidecars = result.sidecars
        // v0.8：读扫描时在后台算好的值，不在主线程碰盘；测试里直接造的结果没有这一项，才当场算
        folderWritable = result.writable ?? SafeReplace.isWritable(folder: result.folder)
        // 读出了这个文件夹：在受保护位置里的，记下这一类这个版本读成功过（拖到边栏的落点按它判断，DR-05）
        if !result.folderUnreadable {
            sidebar.folderRead(result.folder)
            sidebar.explorer.recordSubfolders(in: result.folder, entries: result.subfolders, roots: sidebar.list.roots)
        }
        hasOpenedFolder = true
        recount()
        // 打开的是合成一项里藏起来的那个文件（从访达双击 RAW、实况的小视频）：停在这一项上（PR-284）。
        // 打开的是文件夹本身时没有 opened，停在记住的那一张（RM1）
        let opened = result.openedFolder ? nil : result.initialIndex.map { shownItem(for: result.items[$0]) }
        // 记住的类型里没有内容，或者打开的文件不属于这个类型时，回到“全部”
        if counts[filter] == 0 || (opened.map { !filter.includes($0) } ?? false) {
            filter = .all
        }
        // 同目录明确打开的成片等文件不一定通过当前筛选。仅暂留这一项，翻走即恢复结果。
        if !folderChanged, let opened, browseFilter.isActive, !matchesBrowseFilter(opened) {
            stickyBatch.removeAll()
            stickyURL = opened.url
        }
        items = resultList()
        displayed = nil
        displayedItem = nil
        effectStills = [:]
        // 没有照片、只有子文件夹：不管设置是什么都用图标视图，不记成“上次的视图”（GF-65）
        applyingScan = false
        enforceGridIfOnlySubfolders()
        let index = opened == nil && result.openedFolder ? rememberedIndex(in: result.folder)
            : FilterSelection.index(keeping: opened, in: allItems, newList: items)
        select(index)
        if folderChanged { clearZoomCarry() }   // 换文件夹回到适应窗口（ZM-15）；放在 select 之后，它会按旧画面再记一次
        folderOpenedForMemory(result)
        // 换了文件夹、重新打开时类型留着；有东西因此没显示就说一声（v0.8.1 FB6）
        if folderChanged, filter != .all, items.count < allItems.count {
            showToast(symbol: filter.symbol, text: filter.openedText(count: items.count, total: allItems.count), duration: 3)
        }
        if let previousChild {
            // VA4-02：只定位，不勾选。子目录已隐藏或移走时也不替用户选中父级照片。
            let child = subfolders.first { FolderHistory.same($0.url, previousChild) }
            gridScrollRequest = nil
            setGridSelection(GridSelectionState(focus: child?.url), scrollToFocus: true)
            returnedFolderFocus = child?.url
        } else if viewMode == .grid {
            // 图标视图里打开：选中打开的那一张（启动时回到上次停留的文件，spec V6-05）
            selectInGridAfterOpen(index)
        }
        loadRatings()
        loadTags()
        loadProtection()
        loadCapture()
    }

    /// 回到欢迎页（v0.8 技术方案 A9，SB-155：推出了当前文件夹所在的盘之后用）。不弹报错框；离开前照常记位置
    func closeFolder() {
        scanTask?.cancel()
        scanTask = nil
        cancelFolderSearch()
        guard hasOpenedFolder || folderURL != nil else { return }
        stopSlideshow(.auto)
        rememberPosition()
        stopWatching()
        suspendStage()
        if let action = toast?.action, Self.folderBoundToastActions.contains(action) { hideToast() }
        resetRatings()
        resetCapture()
        resetTags()
        resetProtection()
        resetBrowseFilter()
        resetGridSelection()
        resetPairs()
        undoHistory.removeAll()
        folderURL = nil
        hasOtherFiles = false
        subfolders = []
        sidecars = .empty
        adoptScannedFiles([])
        items = []
        currentIndex = nil
        recount()
        openError = nil
        folderUnreadable = false
        hasOpenedFolder = false
        sidebar.currentFolderDidChange(nil)   // 欢迎页：边栏没有高亮的行（SB-78）
    }

    /// 按 allItems 重新数“全部 / 图片 / 视频”
    func recount() {
        counts = [
            .all: allItems.count,
            .images: allItems.lazy.filter { $0.kind == .image }.count,
            .videos: allItems.lazy.filter { $0.kind == .video }.count,
        ]
    }

    /// “文件 › 打开…”“打开最近使用”、从访达等处交来的文件夹能不能打开（v0.8 RV-01）：没有确认框、对话框，
    /// 没有批量操作、单张删除 / 撤销 / 保存在进行。不看主窗口在不在最前（从访达交来时一览可能还没到前面）
    var canOpenFromOutside: Bool {
        movieRequest == nil && frameSidebarEnabled && !batchRunning && !batchModalOpen && pendingDelete == nil && !trashBusy && !pairCheckRunning
    }

    /// “显示”“前往”菜单里会换当前项或改视图的项（上一个 / 下一个、第一个 / 最后一个、类型切换、筛选…、清除筛选、缩略图栏）
    /// 要不要灰（v0.8 RV-02）：确认框、对话框开着或批量进行中，和排序方式等已经变灰的项一致（MN-33）
    var menuViewChangeBlocked: Bool {
        movieRequest != nil || frameRequest != nil || batchRunning || batchModalOpen || pendingDelete != nil
    }

    func showOpenPanel() {
        guard canOpenFromOutside else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = SupportedFormats.allExtensions.compactMap { UTType(filenameExtension: $0) } + [.folder]
        panel.message = String(localized: "选择一张图片、一个视频或一个文件夹")
        panel.prompt = String(localized: "打开", comment: "打开面板的确认按钮")
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    // MARK: - 类型切换

    func setFilter(_ newFilter: MediaFilter) {
        guard newFilter != filter, hasOpenedFolder, pendingDelete == nil else { return }
        // “全部”一直能切（v0.8.1 FB5）；图片、视频没有可显示的：不切，说明原因（FB7）
        guard newFilter == .all || (filteredCounts[newFilter] ?? 0) > 0 else {
            showToast(symbol: newFilter.symbol, text: newFilter.unavailableText(inFolder: counts[newFilter] ?? 0))
            return
        }
        // 结果为 0 时没有当前文件：按变空之前在看的那张来选（spec F1-03）
        let before = current
        let previous = before ?? emptyResultAnchor.flatMap { anchor in allItems.first { $0.url == anchor.url } }
        filter = newFilter
        settings.saveFilter(newFilter)
        // 切类型不再删条件：新类型下没有的值暂时不起作用，切回来恢复（v0.7 FL-121、FL-129，effectiveFilter）
        stickyURL = nil
        items = resultList()
        let index = browseFilter.isActive
            ? FilterSelection.indexAfterFilterChange(keeping: previous, in: allItems, newList: items)
            : FilterSelection.index(keeping: previous, in: allItems, newList: items)
        showToast(symbol: newFilter.symbol, text: newFilter.toastText(count: items.count))
        if items.isEmpty, let previous { emptyResultAnchor = previous }
        // 列表重建后，旧下标可能已指向另一个文件。只在画廊仍显示原文件时原地保留，
        // 网格始终由实际选区重算当前项，避免删除、评星等快捷键命中未勾选的文件。
        if !isGrid, let before, items[safe: index] == before {
            currentIndex = index   // 当前文件还在，原地不动，不需要重新加载
        } else {
            select(index)
        }
    }

    // MARK: - 切换

    func select(_ index: Int?) {
        // 图标视图里「选中」不加载大图（spec SEL-05）：只更新选中集合
        if viewMode == .grid {
            adoptInGrid(index)
            return
        }
        if let index, items.indices.contains(index), let queue = slideshow?.queue,
           !queue.contains(items[index].url), let showing = slideshow?.showing,
           queue.contains(showing), items.contains(where: { $0.url == showing }) { return }
        var index = index
        // 从暂留的文件切走：它这时才从结果里消失，序号和总数随之更新（spec F-01）
        if let sticky = stickyURL, let i = index, items.indices.contains(i), items[i].url != sticky {
            let target = items[i]
            stickyURL = nil
            items = resultList()
            index = items.firstIndex(of: target)
            if let previous = current, items.firstIndex(of: previous) == nil, index != nil, displayedItem == previous {
                currentIndex = nil   // 原来的当前文件已不在列表里，下面按新位置加载
            }
        }
        guard let index, items.indices.contains(index) else {
            // 结果变空（例如筛选结果为 0）：记住刚才在看的那张，清除筛选后回到它（spec F1-03）
            if let current { emptyResultAnchor = current }
            captureZoomCarry()   // 回到适应窗口后结果变空：旧的比例不留着，清除筛选后不会又放大（v0.8.2）
            stopLivePhoto()
            endPeek()
            currentIndex = nil
            loadCurrent()
            return
        }
        emptyResultAnchor = nil
        // 还是临时看着 RAW 的这一项（列表重排、筛选变了它还在）：原地不动，接着看 RAW
        if peekingOther, items[index] == current, stageItem != current {
            currentIndex = index
            return
        }
        guard index != currentIndex || displayedItem != items[index] else { return }
        // 只改了文件创建或添加日期。列表可跨组移动，正在看的视频仍沿用原来的流和进度。
        let nextItem = items[index]
        if nextItem.kind == .video, let shown = displayedItem, shown != nextItem,
           shown.hasSameContent(as: nextItem), video.item == shown {
            currentIndex = index
            displayedItem = nextItem
            video.prepare(nextItem)
            refreshInfo()
            return
        }
        Perf.beginSwitch(to: items[index].url)
        captureScheduler.noteUserActivity()   // 翻图时读拍摄信息让位（B4）
        captureZoomCarry()   // 放大着离开这一张：记下比例和位置，下一张照着摆（ZM）
        stopLivePhoto()      // 切到别的文件：正在播的实况立即停下（PR-65）
        endPeek()            // 切到别的文件：临时看的 RAW 恢复成 JPEG，下一张显示它自己的文件（PR-232、ZM-20）
        // 同一个文件换了版本（原地改写）：旧画面先按刚才的显示方向留着，新内容解码好再换上
        let carriedTurns = items[index].url == displayedItem?.url ? rotation : 0
        currentIndex = index
        rotation = 0
        loadCurrent(carriedTurns: carriedTurns)
        // 只用键盘切换时鼠标不动，也要开始计时自动隐藏
        scheduleHide()
    }

    // 切换（方向键、Home / End、PageUp / Down、滚轮、箭头按钮）：筛选面板开着时先关掉再切
    func next() { closePanelForNavigation(); step(1) }
    func previous() { closePanelForNavigation(); step(-1) }
    func first() {
        closePanelForNavigation()
        if slideshow != nil { jumpInPresentation(toLast: false); return }
        if !items.isEmpty { select(0) }
    }
    func last() {
        closePanelForNavigation()
        if slideshow != nil { jumpInPresentation(toLast: true); return }
        if !items.isEmpty { select(items.count - 1) }
    }

    private func closePanelForNavigation() {
        if filterPanelOpen { closeFilterPanel() }
    }
    func step(_ delta: Int) {
        guard let i = currentIndex,
              let target = slideshow != nil ? slideshowStepTarget(delta) // 幻灯片里按「循环播放」，不看到头循环（SL-65、SL-66）
                : Navigation.target(from: i, delta: delta > 0 ? 1 : -1, count: items.count, wrap: settings.wrapAround)
        else { return }
        browseDirection = delta > 0 ? 1 : -1
        select(target)
    }

    // MARK: - 加载大图

    /// 解码尺寸：所在屏幕的长边像素（Retina 按物理像素）
    private var displayMaxPixel: Int {
        if let forced = Perf.forcedDecodeSize { return forced }   // 只在性能测量时（启动参数）
        if let screenMaxPixel { return screenMaxPixel }
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return 3072 }
        return Self.maxPixel(for: screen)
    }

    static func maxPixel(for screen: NSScreen) -> Int {
        Int(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
    }

    private func displayVariant(for item: MediaItem) -> ImageDecoder.Variant {
        .display(maxPixel: displayMaxPixel)
    }

    /// 窗口换了屏幕或缩放比例变了（例如从普通显示器拖到 Retina 屏）：记下新的解码尺寸；
    /// 变大时把当前图片按新尺寸重新解码，否则一直是模糊的
    func displayDidChange(maxPixel: Int) {
        guard maxPixel > 0, maxPixel != screenMaxPixel else { return }
        let previous = displayMaxPixel
        screenMaxPixel = maxPixel
        let pipeline = self.pipeline
        Task { await pipeline.displayChanged(maxPixel: maxPixel) }
        guard maxPixel > previous, fullResTask == nil, !isDecodingRaw, failure == nil, !showingStaleDisplay,
              let item = stageItem, item == displayedItem, item.kind == .image,
              let shown = displayed, !shown.isPreview, !shown.isCameraPreview, shown.isDownsampled || item.format == .svg,
              max(shown.image.width, shown.image.height) < maxPixel else { return }
        let variant = displayVariant(for: item)
        fullResTask = Task {
            defer { fullResTask = nil }
            // 期间已经换成了原始分辨率等更清晰的版本就不替换
            guard let image = try? await pipeline.image(item, variant), !Task.isCancelled, item == stageItem,
                  image !== displayed, (displayed?.image.width ?? 0) < image.image.width else { return }
            show(image, for: item)
        }
    }

    private func fullVariant(for item: MediaItem) -> ImageDecoder.Variant {
        // SVG 是矢量图，“原始分辨率”就是按更大的尺寸重新栅格化
        item.format == .svg ? .display(maxPixel: ImageDecoder.maxSVGPixel) : .full
    }

    private func loadCurrent(carriedTurns: Int = 0) {
        slideshowCurrentDidLoad()   // 幻灯片：换了一张就重新计时（技术方案第三部分 3.4.3）
        keepEffectStills()
        // 切到别的文件：相机预览图气泡关掉；不是相机预览图状态时说明卡收起（spec PV2-04、PV3-01）
        if cameraPreviewPopoverURL != current?.url { closeCameraPreviewPopover() }
        // 切换图片：「标签…」面板关掉（TG9-05）
        if tagsPanelTargets != nil, !tagsPanelOpen { closeTagsPanel() }
        if cameraPreviewHintHeldFor != current?.url { cameraPreviewHintHeldFor = nil }
        collapseCameraPreviewHintIfNeeded()
        refreshInfo()
        loadTask?.cancel()
        fullResTask?.cancel()
        fullResTask = nil
        isDecodingRaw = false
        unplayable = nil
        // 切到视频才开始加载；切走时暂停并释放（PRD：视频不预加载整段）
        if let item = current, item.kind == .video {
            video.prepare(item)
            noteFloatingBarActivity()   // 刚切到视频时控制条是显示的，从这一刻起计时（VX-09）
        } else { video.stop() }
        // 临时查看 RAW 时解的是这一项的 RAW（stageItem），current 不变（PR12）
        guard let item = stageItem else {
            // 没有当前文件（空文件夹、筛选结果为空）：正在算的环境光也作废，不然会晚到并盖住空状态
            ambientTask?.cancel()
            displayed = nil
            displayedItem = nil
            placeholder = nil
            failure = nil
            ambient = nil
            ambientItemURL = nil
            return
        }
        // 换到了别的一项（换张、筛选变了、删除 / 移走后跳到相邻的、撤销、幻灯片换张）：上一项的出错状态当场清掉。
        // 不等异步加载任务：在那之前读 failure 的判断（评星、旋转、菜单置灰、视频控制条、出错卡片和底栏文件名）
        // 会把上一项的出错套在这一项上（阶段 5）。还是同一项（重新加载、原地刷新）时留着，加载结果出来自会更新
        if failure != nil, failureItem != item { failure = nil }
        // 同一个文件在原地被改写：在新内容解码好之前继续显示旧画面（不阻塞主线程，只是不清空）
        if let shown = displayedItem, shown != item, shown.url == item.url, displayed != nil, failure == nil, item.kind == .image {
            displayedItem = item
            placeholder = nil
            showingStaleDisplay = true
            heldTurns = (heldTurns + carriedTurns) % 4
        } else if displayedItem != item {
            showingStaleDisplay = false
            heldTurns = 0
        }
        // 临时看 RAW：RAW 没解出来前画面保持 JPEG，不放占位图、不先换成 RAW 的内嵌预览（PR-228）；环境光不变
        let peeking = item != current
        updateAmbient(for: current ?? item)
        let variant = displayVariant(for: item)
        loadGeneration += 1
        let generation = loadGeneration
        loadTask = Task {
            // 每次等待回来都要先看这一轮加载还作不作数：等的时候用户可能已经切到别的文件，
            // 过期的这一轮再往下改「正在显示的文件」，画面上就会闪出一帧别的图片（v0.5.0 的用户反馈）
            let isStale = { [weak self] in Task.isCancelled || self?.loadGeneration != generation }
            let cachedHit = await pipeline.cached(item, variant)
            guard !isStale() else { return }
            if let hit = cachedHit {
                show(hit, for: item)
                preloadNeighbors()
                return
            }
            // 这张 RAW 之前已经确定系统解不了：直接显示缓存里的相机预览图，不再闪一遍「正在解码」
            if item.format == .raw {
                let previewHit = await pipeline.cached(item, .cameraPreview(maxPixel: displayMaxPixel))
                guard !isStale() else { return }
                if let hit = previewHit {
                    show(hit, for: item)
                    preloadNeighbors()
                    return
                }
            }
            // 还没解码好：先用缩略图占位（模糊一点也比黑屏好）
            failure = nil
            // 放大着换图：占位图按原图尺寸摆；拿不到尺寸就不放占位图，旧画面留着等清晰的（ZM-08）
            let carriedSize = peeking ? nil : await carriedPixelSize(for: item)
            guard !isStale() else { return }
            if !peeking, displayedItem != item, carriedSize != nil || !carriesZoom(to: item) {
                displayed = nil
                displayedItem = item
                placeholder = ThumbnailStore.shared.cached(item)?.image
                placeholderPixelSize = carriedSize
                showingStaleDisplay = false
                heldTurns = 0
            }
            // RAW：先取内嵌预览（不排队，立即开始）；显示出来以后，高清解码排队进行，
            // 和前后几张的预加载共用有限的名额，不会同时堆起很多个完整解码抢走 CPU
            var queuedOrder: Int?
            if item.format == .raw, !peeking {
                let preview = try? await pipeline.image(item, .rawPreview)
                guard !isStale() else { return }
                if let preview {
                    show(preview, for: item)
                    isDecodingRaw = true
                    queuedOrder = PreloadOrder.currentFull(generation)
                }
                // 这时只预加载前后几张的预览，它们的高清版等当前这张解完再排
                preloadNeighbors(includeFull: false)
            }
            do {
                let image = try await decodeCurrent(item, variant, order: queuedOrder)
                guard !isStale() else { return }
                show(image, for: item)
            } catch let decodeFailure as DecodeFailure {
                guard !isStale() else { return }
                // 系统解不了这张 RAW（spec C1-02）：改为显示相机存在文件里的预览图；连预览图都没有才显示出错卡片
                var shownFailure = decodeFailure
                if item.format == .raw, decodeFailure.kind == .corrupt {
                    do {
                        let preview = try await pipeline.image(item, .cameraPreview(maxPixel: displayMaxPixel))
                        guard !isStale() else { return }
                        show(preview, for: item)
                        isDecodingRaw = false
                        preloadNeighbors()
                        return
                    } catch let previewFailure as DecodeFailure {
                        guard !isStale() else { return }
                        shownFailure = previewFailure
                    } catch {
                        return   // 切到了别的文件
                    }
                }
                // 临时看的 RAW 读不出来：画面保持 JPEG，回到 JPEG 并出警告条（PR-238）
                if peeking {
                    peekDidFail(item)
                    return
                }
                displayed = nil
                placeholder = nil
                showingStaleDisplay = false
                heldTurns = 0
                failure = shownFailure
                if item.kind == .video { video.stop() }   // 出错卡片后面不留着播放器，不会有声音（v0.8.1 BF17）
                slideshowDidFail()
            } catch {
                return   // 切到了别的文件
            }
            isDecodingRaw = false
            preloadNeighbors()
        }
    }

    /// 解码当前项。解码被过期的取消误伤（自己没被取消、它仍是当前项）时再试一次，
    /// 否则会一直停在模糊的占位缩略图上
    private func decodeCurrent(_ item: MediaItem, _ variant: ImageDecoder.Variant, order: Int? = nil) async throws -> DecodedImage {
        do {
            return try await pipeline.image(item, variant, order: order)
        } catch is CancellationError where !Task.isCancelled && item == stageItem {
            return try await pipeline.image(item, variant, order: order)
        }
    }

    /// 特效里的动图从一遍的第几秒接着放
    func restartDisplayed(from offset: Double) { displayedSince = .now.addingTimeInterval(-offset) }

    private func show(_ image: DecodedImage, for item: MediaItem) {
        // 已经切走（或筛选结果变空）的文件晚到的解码结果不显示；临时看 RAW 时要的是 RAW（stageItem）
        guard item != unplayable, item == stageItem else { return }
        Perf.shown(item.url, isPreview: image.isPreview)
        // 和旧画面的方向一起换掉（同一次界面更新），不会先转一下再换图
        displayed = image
        displayedItem = item
        resumeEffectStill(item)
        placeholder = nil
        failure = nil
        showingStaleDisplay = false
        heldTurns = 0
        // 显示的是相机预览图（新解出来的，或缓存里的）：记下来，还没看过说明卡就出卡片（spec C1-13、PV3-02）
        if image.isCameraPreview { noteCameraPreviewShown(item) }
        slideshowDidShow(image, for: item)
    }

    /// 预加载前后各 2 张；离开这个范围的进行中解码会被取消。
    /// 能最先显示的版本（RAW 的内嵌预览、其他图片的屏幕尺寸版）很快，前后各 2 张都立即开始，翻页方向上的在前；
    /// RAW 的高清版（完整解码，几百毫秒、几十 MB）只预加载翻页方向上的 2 张，经过排队口，
    /// 和当前这张的高清解码共用有限的名额。includeFull 为 false（当前这张的 RAW 还在解高清）时先不排
    private func preloadNeighbors(includeFull: Bool = true) {
        guard let i = currentIndex else { return }
        let d = browseDirection
        // 动图解码很占内存，不预加载；视频只预加载静帧
        let ahead = slideshowPreloadExtra + [i + d, i + 2 * d].filter { items.indices.contains($0) }.map { items[$0] }   // 随机时多预加载往后那一张（SL11）
        let behind = [i - d, i - 2 * d].filter { items.indices.contains($0) }.map { items[$0] }
        let generation = loadGeneration
        let jobs = PreloadOrder.jobs(ahead: ahead.filter { $0.format != .gif }, behind: behind.filter { $0.format != .gif },
                                     generation: generation, includeFull: includeFull, display: displayVariant(for:))
        let pipeline = self.pipeline
        Task {
            // 要保留的范围在真正执行时按最新位置算，并且总是包含当前项：
            // 否则快速跳转时，按旧位置算出的取消会误杀当前图片的解码
            guard !isGrid, generation == loadGeneration else { return }
            await pipeline.cancelAll(except: keepSet())
            for job in jobs {
                guard !isGrid, generation == loadGeneration else { return }
                await pipeline.preload(job.item, job.variant, order: job.order)
            }
        }
        for item in ahead + behind { prefetchAmbient(for: item) }
    }

    /// 当前项和前后各 2 张
    private func keepSet() -> Set<URL> {
        guard let i = currentIndex else { return [] }
        var keep = Set((i - 2...i + 2).filter { items.indices.contains($0) }.map { items[$0].url })
        if let current { keep.insert(current.url) }
        if let displayedItem { keep.insert(displayedItem.url) }
        if let stageItem { keep.insert(stageItem.url) }   // 临时看着的 RAW 正在解，别被预加载的取消误杀
        keep.formUnion(slideshowPreloadExtra.map(\.url))   // 随机时往后那一张（SL11）
        return keep
    }

    /// 放大超过屏幕解码尺寸时，换成原始分辨率
    func requestFullResolution() {
        // RAW 还在完整解码（现在显示的是内嵌预览）时不要再同时解一份原始分辨率
        guard !showingStaleDisplay, let item = displayedItem, item == stageItem, let shown = displayed, shown.isDownsampled,
              !shown.isPreview, !isDecodingRaw,
              // 已经是能解到的最大尺寸：再要也是同一张，不重复解（v0.8.1 BF20）
              max(shown.image.width, shown.image.height) < (item.format == .svg ? ImageDecoder.maxSVGPixel : ImageDecoder.maxDecodePixel) - 1,
              fullResTask == nil || fullResTask?.isCancelled == true else { return }
        // 相机预览图的「原始分辨率」是内嵌 JPEG 的原始大小
        let variant = shown.isCameraPreview ? ImageDecoder.Variant.cameraPreview(maxPixel: nil) : fullVariant(for: item)
        fullResTask = Task {
            defer { fullResTask = nil }
            guard let image = try? await pipeline.image(item, variant), !Task.isCancelled, item == stageItem,
                  image !== displayed else { return }
            show(image, for: item)
        }
    }

    // MARK: - 临时查看 RAW（v0.7 C17，PR12；技术方案第四部分 3.17）

    /// 大图上要解码、显示的文件：临时看 RAW 时是这一项的 RAW，否则是 current。
    /// 一项的身份（打星、删除、拷贝……拿的 current）不变，只有大图换了文件
    var stageItem: MediaItem? {
        guard peekingOther, let current, let group = grouping.group(for: current), group.kind == .rawPlusJPEG else { return current }
        return group.other
    }

    /// 开始临时看 RAW：记下大图上现在的 JPEG 画面，然后去解 RAW（解出来前画面不动）
    func loadPeekedRAW() {
        if let current, displayedItem == current, let displayed { peekBase = (current, displayed) } else { peekBase = nil }
        loadCurrent()
    }

    /// 回到 JPEG：记着的 JPEG 画面当场换回去；没有记着的就重新加载
    func showPeekBase() {
        loadTask?.cancel()
        fullResTask?.cancel()
        fullResTask = nil
        isDecodingRaw = false
        guard let base = peekBase, base.item == current else {
            peekBase = nil
            loadCurrent()
            return
        }
        peekBase = nil
        if displayedItem != base.item {
            displayed = base.image
            displayedItem = base.item
            placeholder = nil
            failure = nil
            showingStaleDisplay = false
            heldTurns = 0
        }
        refreshInfo()
        preloadNeighbors()
    }

    /// 不再临时看 RAW，只清状态不重新加载：切到别的文件、进图标视图时调，由它们自己加载或清空大图
    func endPeek() {
        guard peekingOther || peekToggled || peekBase != nil else { return }
        peekingOther = false
        peekToggled = false
        peekCarry = nil
        peekBase = nil
    }

    /// 临时看的 RAW 读不出来（PR-238）：画面一直是 JPEG，回到 JPEG 的状态，顶部深色警告条 4 秒
    private func peekDidFail(_ raw: MediaItem) {
        peekingOther = false
        showPeekBase()
        showToast(symbol: "exclamationmark.triangle",
                  text: String(localized: "无法显示 RAW：\(raw.name) 读不出来", comment: "警告条：临时查看 RAW 时 RAW 读不出来（PR-238）；%@ 是 RAW 文件名"),
                  tone: .warning, solid: true, duration: 4)
    }

    /// 进入图标视图：停掉大图的加载和视频，放开大图占的内存（spec SEL-05、F2-06）
    func suspendStage() {
        loadGeneration &+= 1
        loadTask?.cancel()
        fullResTask?.cancel()
        fullResTask = nil
        ambientTask?.cancel()
        isDecodingRaw = false
        unplayable = nil
        video.stop()
        stopLivePhoto()   // 切到图标视图：实况停下（PR-65）
        endPeek()         // 切到图标视图：临时看的 RAW 恢复（PR-232）
        effectStills = [:]
        displayed = nil
        displayedItem = nil
        placeholder = nil
        failure = nil
        showingStaleDisplay = false
        heldTurns = 0
        rotation = 0
        zoomState = nil
        clearZoomCarry()   // 进图标视图、回欢迎页：再看大图时是适应窗口（ZM-16）
        let pipeline = self.pipeline, generation = loadGeneration
        Task {
            guard generation == loadGeneration else { return }
            await pipeline.cancelAll(except: [])
            guard generation == loadGeneration else { return }
            await pipeline.trimMemory()
        }
    }

    /// 回到画廊视图：加载当前这一张
    func resumeStage() {
        loadCurrent()
        scheduleHide()
    }

    /// 当前显示的是相机预览图（系统解不了这张 RAW，spec C1-02）
    var showingCameraPreview: Bool {
        displayedItem != nil && displayedItem == stageItem && failure == nil && displayed?.isCameraPreview == true
    }

    /// 显示了相机预览图：出一张说明卡（spec C1-13）。只有用户点了「知道了」或关闭叉才算看过（PV3-03，见 dismissHintByUser）；
    /// 切走时收起不算看过，下次再看到相机预览图还会出现（PV3-02）
    private func noteCameraPreviewShown(_ item: MediaItem) {
        if cameraPreviewSeen.insert(item.url).inserted {
            Log.app.info("系统无法解码 \(item.name, privacy: .public)，显示相机预览图")
        }
        guard !settings.didShowCameraPreviewHint, cameraPreviewHintHeldFor != item.url else { return }
        enqueueHint(.cameraPreview)
    }

    /// 播放器打不开当前视频：显示出错卡片
    private func videoPlaybackFailed(_ item: MediaItem, message: String?) {
        guard item == current else { return }
        Log.app.error("视频无法播放 \(item.name, privacy: .public)：\(message ?? "", privacy: .public)")
        unplayable = item
        displayed = nil
        placeholder = nil
        // 文件不见了 / 读不了就照实说，其他情况统一说“无法播放”
        failure = ImageDecoder.accessFailure(item) ?? DecodeFailure(
            reason: String(localized: "这个视频无法播放。"),
            detail: String(localized: "播放失败 · \(Formatting.fileSize(item.fileSize))", comment: "%@ 是文件大小"),
            kind: .unplayable)
        slideshowDidFail()
    }

    func copyCurrentPath() {
        guard let path = current?.url.path else { return }
        AppPasteboard.shared.clearContents()
        AppPasteboard.shared.setString(path, forType: .string)
    }

    /// 文件夹同步发现这些文件变了：清掉解码失败记录、缩略图、环境光和信息缓存
    func forgetCaches(for urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        let pipeline = self.pipeline
        Task { await pipeline.forget(urls) }
        ThumbnailStore.shared.forget(urls)
        ThumbnailStore.large.forget(urls)
        ambientCache.forget(urls)
        forgetMetadata(for: urls)
    }

    // MARK: - 环境光

    private func updateAmbient(for item: MediaItem) {
        ambientTask?.cancel()
        if let hit = ambientCache.image(for: item.url) {
            ambient = hit
            ambientItemURL = item.url
            return
        }
        ambientTask = Task {
            let image = await makeAmbient(for: item)
            guard !Task.isCancelled else { return }
            ambient = image
            ambientItemURL = item.url
        }
    }

    private func prefetchAmbient(for item: MediaItem) {
        guard ambientCache.image(for: item.url) == nil else { return }
        Task { _ = await makeAmbient(for: item) }
    }

    private func makeAmbient(for item: MediaItem) async -> CGImage? {
        guard !Task.isCancelled, let thumb = await ThumbnailStore.shared.thumbnail(for: item)?.image,
              !Task.isCancelled else { return nil }
        let rendered = await Task.detached(priority: .userInitiated) { AmbientRenderer.render(thumb) }.value
        if let rendered { ambientCache.store(rendered, for: item.url) }
        return rendered
    }

    // MARK: - 缩放

    func zoom(_ action: ZoomCommand.Action) {
        guard current != nil, slideshow == nil else { return }   // 幻灯片里一律适应窗口（SL-28）
        dismissHint(.shortcutsChanged)
        serial += 1
        zoomCommand = ZoomCommand(action: action, serial: serial)
    }

    // MARK: - 旋转

    /// 旋转显示（quarterTurns：1 = 顺时针 90°，-1 = 逆时针 90°）
    func rotate(_ quarterTurns: Int) {
        guard current != nil, failure == nil else { return }
        rotation = ((rotation + quarterTurns) % 4 + 4) % 4
    }

    // MARK: - 最近打开

    /// 记下当前停留的文件，下次在欢迎界面里当作这个文件夹的封面
    func saveRecentCover() {
        guard let folder = folderURL, let url = current?.url else { return }
        recents.updateCover(folder: folder, cover: url)
    }

    // MARK: - 控件自动隐藏

    /// 鼠标在窗口里移动
    func noteMouseActivity() {
        if !chromeVisible {
            withAnimation(.easeOut(duration: 0.15)) { chromeVisible = true }
        }
        scheduleHide()
    }

    func setHovering(_ control: String, _ hovering: Bool) {
        if hovering { hoveredControls.insert(control) } else { hoveredControls.remove(control) }
        if control == "vbar" { setHoveringVideoBar(hovering) }
        if hovering {
            hideTask?.cancel()
            hideTask = nil
        } else {
            scheduleHide()
        }
    }

    func scheduleHide() {
        // 没开自动隐藏：什么都不用做（鼠标每动一下都会走到这里）
        guard settings.autoHideControls else {
            hideTask?.cancel()
            hideTask = nil
            return
        }
        hideDeadline = .now + .seconds(settings.hideDelay)
        // 已经在计时：只把时间点往后推
        guard hideTask == nil else { return }
        hideTask = Task {
            // 睡到时间点；期间时间点被推后就接着睡
            while hideDeadline > .now {
                try? await Task.sleep(until: hideDeadline, clock: .continuous)
                if Task.isCancelled { return }
            }
            hideTask = nil
            guard hoveredControls.isEmpty, canAutoHide, !ShotHooks.keepsChrome else { return }
            withAnimation(.easeOut(duration: 0.35)) { chromeVisible = false }
        }
    }

    /// 只有在看图或视频时才自动隐藏；出错、空文件夹时控件一直显示
    private var canAutoHide: Bool {
        // 只在画廊视图里自动隐藏（spec V1-18）
        settings.autoHideControls && viewMode == .gallery && current != nil && failure == nil && pendingDelete == nil
    }

    // MARK: - 提示条

    func showToast(symbol: String, text: String, detail: String? = nil, action: ToastAction? = nil,
                   tone: ToastTone = .normal, solid: Bool = false, bottom: Bool = false, duration: Double = 1.6,
                   restartOnHoverEnd: Bool = false, dotless: Bool = false, note: String? = nil) {
        serial += 1
        // 顶部的提示条和铺满窗口的提示（VX-36、VX-40）都在画面上方，会叠在一起：新的替换旧的。
        // 规格没写两者之间的规则，按 VX-75（星级提示顶掉它）的做法：铺满的提示立刻消失、不再回来
        if !bottom { dismissFillHint() }
        // 顶部的提示卡片（.xmp 说明、快捷键变化等）也在这个位置：提示条优先，卡片立刻让开（DR-50，2026-12-15 验收时补）
        if !bottom { yieldHintToToast() }
        // 顶部深色警告条（受保护、拆成两项等长句）：放不下「窗口宽度减 32」时折成两行（PR-145）；放得下时和 0.6 一样
        let wraps = solid && tone == .warning && !bottom
        toast = Toast(symbol: symbol, text: text, detail: detail, action: action, tone: tone, solid: solid,
                      bottom: bottom, dotless: dotless, wraps: wraps, note: note, serial: serial,
                      undoID: action?.shortcut == nil ? nil : undoHistory.lastID)
        toastHovered = false
        toastFocused = false
        // 读屏读一遍，出问题的优先
        var spoken = AttributedString(text)
        spoken.accessibilitySpeechAnnouncementPriority = tone == .warning ? .high : .default
        AccessibilityNotification.Announcement(spoken).post()
        toastTask?.cancel()
        if restartOnHoverEnd {
            toastTask = Task { await runRestartingToastTimer(duration: ShotHooks.holdFlash ? 600 : duration) }
            return
        }
        toastTask = Task {
            // 截图时（--shot-hold-flash）提示条一直显示
            try? await Task.sleep(for: .seconds(ShotHooks.holdFlash ? 600 : duration))
            // 鼠标停在提示条上、键盘焦点在它的按钮上时不消失（VA5-82）
            while toastHeld, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            toast = nil
            showQueuedHint()
        }
    }

    /// restartOnHoverEnd 的计时（PR-267）：鼠标停在提示条上时不消失；每次移开都重新计满 duration
    private func runRestartingToastTimer(duration: Double) async {
        var deadline = ContinuousClock.now + .seconds(duration)
        var wasHovered = false
        while !Task.isCancelled {
            if toastHeld {
                wasHovered = true
            } else {
                if wasHovered { deadline = .now + .seconds(duration); wasHovered = false }
                if ContinuousClock.now >= deadline { break }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard !Task.isCancelled else { return }
        toast = nil
        showQueuedHint()
    }

    func hideToast() {
        toastTask?.cancel()
        toast = nil
        showQueuedHint()
    }

    /// shown：点的是哪一条提示。正在淡出时又点到的，不能撤掉后来的操作
    func performToastAction(_ action: ToastAction, of shown: Toast? = nil) {
        if let id = shown?.undoID, id != undoHistory.lastID { return }
        switch action {
        case .undoDelete, .undoExport, .undo: Task { await undoLast() }
        case .reveal(let urls):
            let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            if !existing.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(existing) }
        case .openSettings:
            hideToast()
            SettingsWindow.shared.show(pane: .general)
        case .openPairSettings:
            // 提示条立即消失（PR-268）；滚到「同名文件」那一组由设置页按 scrollTarget 做（C6 加那一组时接上）
            hideToast()
            SettingsNavigation.shared.scrollTarget = SettingsNavigation.pairSection
            SettingsWindow.shared.show(pane: .browsing)
        case .restoreFilter: restoreClearedFilter()
        case .showFile(let url): showSavedFrame(url)
        case .copyFrame: copyHeldFrame()
        case .chooseMusic:
            hideToast()
            choosePresentationMusic()
        }
    }
}

/// 预加载哪些、按什么先后（技术方案 v0.3.1）。
/// - 能最先显示的版本（RAW 的内嵌预览、其他图片的屏幕尺寸版）：前后各 2 张，不排队（order 为 nil），
///   翻页方向上近的在前。预览只要几十毫秒，提前备好，方向键才跟手。
/// - RAW 的高清版：只要翻页方向上的 2 张，排队（数字大的先开始）。新一轮（切换后）整体排在旧一轮前面；
///   同一轮里当前这张的高清版最先，然后是下一张、下下张
enum PreloadOrder {
    struct Job: Equatable {
        let item: MediaItem
        let variant: ImageDecoder.Variant
        /// nil：立即开始，不排队
        let order: Int?
    }

    private static let step = 100

    static func currentFull(_ generation: Int) -> Int { generation * step + 90 }

    /// ahead：翻页方向上的（下一张、下下张）；behind：反方向的（上一张、上上张）
    static func jobs(ahead: [MediaItem], behind: [MediaItem], generation: Int, includeFull: Bool,
                     display: (MediaItem) -> ImageDecoder.Variant) -> [Job] {
        // 近的在前：下一张、上一张、下下张、上上张
        var near: [MediaItem] = []
        for n in 0..<max(ahead.count, behind.count) {
            if n < ahead.count { near.append(ahead[n]) }
            if n < behind.count { near.append(behind[n]) }
        }
        let first = near.map { Job(item: $0, variant: $0.format == .raw ? .rawPreview : display($0), order: nil) }
        guard includeFull else { return first }
        let full = ahead.enumerated().filter { $0.element.format == .raw }
            .map { Job(item: $0.element, variant: display($0.element), order: generation * step + 50 - $0.offset) }
        return first + full
    }
}

/// 请图标视图滚到某一张
struct GridScrollRequest: Equatable {
    let url: URL
    let serial: Int
}

/// NSCache 只能存对象，CGImage 包一层
final class CGImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

extension Array {
    subscript(safe index: Int?) -> Element? {
        guard let index, indices.contains(index) else { return nil }
        return self[index]
    }
}
