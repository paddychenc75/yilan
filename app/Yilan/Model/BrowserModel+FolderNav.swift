import AppKit

/// 打开文件夹是从哪来的（v0.8 技术方案 A9）：决定读不了时是否保持当前文件夹、要不要记进后退记录
enum OpenRoute: Sendable, Equatable {
    /// ⌘O、拖进窗口、打开最近使用、访达、启动时：和 0.7 一样
    case other
    /// 点边栏：没有权限、连不上时不换右边、不出“无法打开”，只把边栏那一行标出来（SB-88、SB-89）
    case sidebar
    /// 上一级（GO-29 至 GO-35）：读不了按 0.7（GO-35）
    case enclosing
    /// 顶部圆箭头、空状态卡片的「返回」：回到父级网格，只定位刚离开的文件夹（VA4-02）
    case parentGrid
    /// 上一个 / 下一个文件夹（GO-11 至 GO-28）：读不了按 0.7
    case sibling
    /// 后退 / 前进（GO-36 至 GO-44）：成功后不往后退记录里加
    case history
    /// 在图标视图里进子文件夹（v0.8 第六部分 FT26，GF-36 至 GF-47）：留在图标视图、清空筛选、不看“按文件夹记住的视图”。
    /// 第 0 步只加这一种，各处的判断都还没认它，所以和 .other 一样（技术方案 10.1 第 1 条）
    case descend
}

/// 换文件夹（v0.8 第二部分 FT5、FT15 至 FT17）
extension BrowserModel {
    /// 换了文件夹就立即收起的提示条（GO-45、GO-59）：“已清除筛选 · 恢复”和带“撤销 ⌘Z”的
    static let folderBoundToastActions: [ToastAction] = [.restoreFilter, .undo, .undoDelete, .undoExport]
}

// MARK: - 刷新（第二部分 FT9，SB-116 至 SB-123）

extension BrowserModel {
    /// “显示 › 刷新”、⌘R 能不能用（SB-122、SB-191）：批量操作、确认框或对话框、主窗口不在最前时灰
    var canRefresh: Bool {
        !batchRunning && !batchModalOpen && pendingDelete == nil && mainWindowIsKey
    }

    /// 重新打开文件夹、刷新时：上次没读出来的拍摄信息、缩略图再读一次（v0.8.1 BF13、BF15）
    func retryFailedReads() {
        retryUnreadCapture()
        ThumbnailStore.shared.retryFailed()
        ThumbnailStore.large.retryFailed()
    }

    /// 刷新（SB-117 至 SB-121）：边栏重读读过、展开着的层，重新查盘和收藏；当前文件夹按 0.7 的同步把变化合进来
    /// （筛选、排序、停在的那一张、选中的都不变，不算换文件夹）。欢迎页上只刷边栏。不出提示条
    func refresh() {
        guard canRefresh else { return }
        sidebar.refresh(using: folderNavIO)
        mediaProbeCache.removeAll()
        retryFailedReads()
        if hasOpenedFolder, folderURL != nil, !folderUnreadable { folderDidChange() }
    }
}

// MARK: - 上一级、上一个 / 下一个文件夹（第二部分做法 A10，GO-11 至 GO-35、GO-68 至 GO-76）

/// 找上一个 / 下一个文件夹时怎么碰盘（测试替身）。都在 DiskQueues 上调
struct FolderNavIO: Sendable {
    /// 列同级（过滤隐藏、包、替身、符号链接，排序同边栏，GO-12、GO-14）
    var listSubfolders: @Sendable (URL) -> ListOutcome = { FolderIO.listSubfolders($0) }
    /// 这一层有没有一览能打开的文件（GO-15、GO-71）
    var containsMedia: @Sendable (URL) -> MediaProbe = { FolderIO.containsMedia($0) }
    /// 文件夹的修改时间（里面增删了文件就变，缓存按它作废）
    var modified: @Sendable (URL) -> Date? = { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }

    static let live = FolderNavIO()
}

/// 正在找的这一轮（只在内存）。连按时只加步数，同一轮接着往后找（GO-22）
struct FolderSearch: Equatable, Sendable {
    let token: Int
    let forward: Bool
    /// 同级文件夹所在的上一级
    let parent: URL
    /// 从这个名字往后（往前）找：开始时是当前文件夹，之后是最近看过的那一个
    var anchor: String
    /// 还要再找到几个（每按一次加一）
    var stepsLeft: Int
    /// 最近找到的有照片的那一个（还没打开）
    var found: URL?
    var lastPress: ContinuousClock.Instant
}

extension BrowserModel {
    /// 当前文件夹是不是某个盘的根或“/”（GO-24、GO-33）。只看路径文字和卷表
    func isVolumeRoot(_ url: URL) -> Bool {
        let p = VolumeTable.normalized(url.standardizedFileURL.path)
        if p == "/" || (p as NSString).deletingLastPathComponent == "/Volumes" { return true }
        return sidebar.volumes.contains { VolumeTable.normalized($0.mountPoint) == p }
    }

    /// “前往 › 上一级文件夹”、⌘↑（GO-05、GO-33、GO-63、GO-65）。从访达打开了一个文件、读不了它所在的文件夹时照样按那个文件夹算（GO-74）
    var canGoEnclosing: Bool {
        guard canSwitchFolder, hasOpenedFolder, let folder = folderURL else { return false }
        return !isVolumeRoot(folder)
    }

    /// “前往 › 上一个 / 下一个文件夹”、⌥⌘↑ ⌥⌘↓（GO-05、GO-24、GO-63、GO-65）
    var canGoSibling: Bool { canGoEnclosing }

    /// 上一级文件夹（GO-29 至 GO-35）：边栏里上一级变成当前文件夹、展开，刚才的子文件夹列在下面（GO-30）；
    /// 没有图片也照样打开（GO-31）；读不了照 0.7（GO-35）
    func goEnclosingFolder() {
        // 连按时从还没打开完的那个接着往上（v0.8.1 BF12）
        guard canGoEnclosing, let folder = openingFolder ?? folderURL, !isVolumeRoot(folder) else { return }
        let parent = folder.standardizedFileURL.deletingLastPathComponent()
        open(parent, asFolder: true, via: isGrid ? .parentGrid : .enclosing)
    }

    /// 按钮上的名字指向当前目录的父级。扫描期间重复点按不能再上跳一层。
    func returnFromEmptyFolder() {
        guard showsEmptyFolderCard else { return }
        returnToParentGrid()
    }

    /// 网格上的返回键与 ⌘↑ 都只定位。显式按键可连续向上，单击按钮要等本次加载结束。
    func returnToParentGrid() {
        guard isGrid || showsEmptyFolderCard, openingFolder == nil, canGoEnclosing, let folder = folderURL else { return }
        open(folder.standardizedFileURL.deletingLastPathComponent(), asFolder: true, via: .parentGrid)
    }

    /// 上一个 / 下一个文件夹（GO-11 至 GO-28）。正在找时再按：同一轮多找一个；换了方向：从找到的那个（没有就是当前文件夹）重新找
    func goSiblingFolder(forward: Bool) {
        guard canGoSibling, let folder = openingFolder ?? folderURL, !isVolumeRoot(folder) else { return }
        let now = ContinuousClock.now
        if var search = folderSearch {
            if search.forward == forward {
                search.stepsLeft += 1
                search.lastPress = now
                folderSearch = search
                return
            }
            let from = search.found ?? folder
            cancelFolderSearch()
            startFolderSearch(forward: forward, from: from, at: now)
            return
        }
        startFolderSearch(forward: forward, from: folder, at: now)
    }

    /// 找的期间按 Esc（GO-20）、用别的方式换了文件夹（GO-23）：停止找，不出别的提示。返回 true = 刚才在找
    @discardableResult
    func cancelFolderSearch() -> Bool {
        guard folderSearch != nil else { return false }
        endFolderSearch()
        return true
    }

    private func endFolderSearch() {
        folderSearch = nil
        folderSearchChip = nil
        folderSearchTask?.cancel()
        folderSearchTask = nil
    }

    private func startFolderSearch(forward: Bool, from: URL, at now: ContinuousClock.Instant) {
        folderSearchSerial += 1
        let token = folderSearchSerial
        let from = from.standardizedFileURL
        folderSearch = FolderSearch(token: token, forward: forward, parent: from.deletingLastPathComponent(),
                                    anchor: from.lastPathComponent, stepsLeft: 1, found: nil, lastPress: now)
        // 超过 0.5 秒还没找到：底部出“正在找…”（GO-19）
        let delay = folderSearchChipDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, let search = self.folderSearch, search.token == token, search.stepsLeft > 0 else { return }
            self.folderSearchChip = forward
        }
        folderSearchTask = Task { [weak self] in await self?.runFolderSearch(token) }
    }

    /// 一轮找：读一次同级，逐个往后看有没有照片；都在后台，期间能翻照片、拖窗口、开菜单（GO-21）
    private func runFolderSearch(_ token: Int) async {
        guard let start = folderSearch, start.token == token else { return }
        let io = folderNavIO
        let parent = start.parent
        let listing = await DiskQueues.shared.run(for: parent) { io.listSubfolders(parent) }
        guard folderSearch?.token == token else { return }
        let folders: [Subfolder]
        switch listing {
        case .listed(let list):
            folders = list
        case .failed(let problem):
            endFolderSearch()
            siblingListingFailed(parent, problem)
            return
        }
        let names = folders.map(\.name)
        while true {
            guard var search = folderSearch, search.token == token else { return }
            if search.stepsLeft == 0 {
                // 要找的都找到了：最后一次按键后再等一小会儿，没再按才打开；连按时中间经过的不显示、不读缩略图和拍摄信息（GO-22、GO-68）
                let wait = search.lastPress + siblingSettle - ContinuousClock.now
                if wait > .zero {
                    try? await Task.sleep(for: wait)
                    continue
                }
                guard let target = search.found else { return }
                endFolderSearch()
                openSibling(target, parent: parent, folders: folders)
                return
            }
            guard let name = Self.nextSiblingName(after: search.anchor, in: names, forward: search.forward,
                                                  parent: VolumeTable.normalized(parent.standardizedFileURL.path)) else {
                if search.found != nil {
                    // 后面没有了：停在最后找到的那一个
                    search.stepsLeft = 0
                    folderSearch = search
                    continue
                }
                // 到头了（GO-17、GO-18、GO-70）：不换，不绕回
                endFolderSearch()
                showToast(symbol: "info.circle",
                          text: search.forward
                              ? String(localized: "已经是最后一个文件夹", comment: "GO-T08：下一个文件夹到头了")
                              : String(localized: "已经是第一个文件夹", comment: "GO-T09：上一个文件夹到头了"),
                          duration: 2)
                return
            }
            let url = parent.appendingPathComponent(name, isDirectory: true)
            let probe = await probeMedia(url)
            guard var latest = folderSearch, latest.token == token else { return }
            latest.anchor = name
            // 没有照片的、没有权限读的、读不了的跳过（GO-14、GO-16、GO-25）
            if probe == .yes {
                latest.found = url
                latest.stepsLeft -= 1
            }
            folderSearch = latest
        }
    }

    /// 看一个同级文件夹里有没有照片：修改时间没变就用上次的结果（同一轮连按不重复读）
    private func probeMedia(_ url: URL) async -> MediaProbe {
        let io = folderNavIO
        let key = url.standardizedFileURL.path
        let cached = mediaProbeCache[key]
        let (modified, fresh) = await DiskQueues.shared.run(for: url) { () -> (Date?, MediaProbe?) in
            let modified = io.modified(url)
            if let cached, let modified, cached.modified == modified { return (modified, nil) }
            return (modified, io.containsMedia(url))
        }
        if let fresh {
            if let modified { mediaProbeCache[key] = (modified, fresh) }
            return fresh
        }
        return cached?.probe ?? .no
    }

    /// 排好的同级里，anchor 后面（前面）的那一个名字。anchor 不在列表里（当前文件夹已经被删了）也按它该在的位置找（GO-72）。
    /// 给了 parent 时按显示的名字比（SB-221：和边栏、访达的顺序一样，“图片”按“图片”排）
    nonisolated static func nextSiblingName(after anchor: String, in names: [String], forward: Bool, parent: String? = nil) -> String? {
        let less: (String, String) -> Bool = parent.map { p in
            { FolderDisplayName.less(SidebarModel.childPath(p, $0), SidebarModel.childPath(p, $1)) }
        } ?? FolderIO.nameLess
        if forward { return names.first { less(anchor, $0) } }
        return names.last { less($0, anchor) }
    }

    private func openSibling(_ target: URL, parent: URL, folders: [Subfolder]) {
        // 边栏：上一级列全部同级、不再读一次（GO-27）；乙把边栏改成一层以后这个适配函数是空的
        sidebarSiblingsListed(target: target, parent: parent, folders: folders)
        open(target, asFolder: true, via: .sibling)
    }

    /// 上一级读不了（GO-76）：不换，顶部深色警告条 4 秒；上一级也不在了：和 0.7 打开不在的文件夹一样（GO-72）
    private func siblingListingFailed(_ parent: URL, _ problem: FolderIOProblem) {
        let text: String
        switch problem {
        case .missing:
            open(parent, asFolder: true, via: .sibling)
            return
        case .denied:
            text = String(localized: "没有权限读取“\(FolderDisplayName.name(of: parent))”", comment: "GO-T13：找上一个 / 下一个文件夹时上一级没有权限读；%@ 是上一级的名字")
        case .unreachable, .other:
            text = String(localized: "sidebar.note.unreachable", defaultValue: "这个位置现在连不上", comment: "边栏：连不上的说明行（SB-T15）")
        }
        showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
    }
}

// MARK: - 后退 / 前进（第二部分做法 A10，FT17，GO-36 至 GO-44）

/// 这个窗口里依次打开过的文件夹（纯值类型，只在内存，退出后清空，GO-40）
struct FolderHistory: Equatable, Sendable {
    /// 能后退到的，最后一个是最近离开的
    private(set) var back: [URL] = []
    /// 能前进到的，最后一个是最近退出来的
    private(set) var forward: [URL] = []
    /// 每一边最多记 50 个，超过时丢掉最早的（GO-40）
    static let limit = 50

    /// 用后退 / 前进以外的方式打开了文件夹（GO-36、GO-38）：离开的那个进后退记录，能前进的清掉。同一个文件夹不算
    mutating func visit(_ from: URL?, to: URL) {
        if let from, Self.same(from, to) { return }
        forward.removeAll()
        if let from { Self.push(from, onto: &back) }
    }

    /// 后退：取出前一个，current 进前进记录。没有了返回 nil
    mutating func goBack(current: URL) -> URL? { Self.step(from: &back, to: &forward, current: current) }

    /// 前进：取出后一个，current 进后退记录。没有了返回 nil
    mutating func goForward(current: URL) -> URL? { Self.step(from: &forward, to: &back, current: current) }

    /// 记录里的文件夹已经不在了：两边都去掉（GO-41）
    mutating func remove(_ url: URL) {
        back.removeAll { Self.same($0, url) }
        forward.removeAll { Self.same($0, url) }
    }

    private static func step(from source: inout [URL], to other: inout [URL], current: URL) -> URL? {
        while let target = source.popLast() {
            if same(target, current) { continue }   // 和现在这个是同一个（读不了时留下的）：跳过
            push(current, onto: &other)
            return target
        }
        return nil
    }

    private static func push(_ url: URL, onto list: inout [URL]) {
        if let last = list.last, same(last, url) { return }
        list.append(url)
        if list.count > limit { list.removeFirst(list.count - limit) }
    }

    static func same(_ a: URL, _ b: URL) -> Bool {
        VolumeTable.normalized(a.standardizedFileURL.path) == VolumeTable.normalized(b.standardizedFileURL.path)
    }
}

extension BrowserModel {
    /// “前往 › 后退”、⌘[ 能不能用（GO-39、MN-10）：没有可以后退的文件夹时灰；能不能换文件夹同“上一级”（GO-05、GO-63、GO-65）
    var canGoBack: Bool {
        BuildFeature.backForward.isBuilt && canSwitchFolder && hasOpenedFolder && !folderHistory.back.isEmpty
    }

    /// “前往 › 前进”、⌘]（GO-39、MN-10）
    var canGoForward: Bool {
        BuildFeature.backForward.isBuilt && canSwitchFolder && hasOpenedFolder && !folderHistory.forward.isEmpty
    }

    /// 后退（GO-36、GO-37）：回到前一个打开过的文件夹，停在它上次看的那一张（GO-42）
    func goBack() { stepHistory(back: true) }

    /// 前进（GO-36、GO-37）
    func goForward() { stepHistory(back: false) }

    /// 连按时从还没打开完的那个接着退（和访达一样，中间经过的不显示：每次打开都会取消上一次的扫描）
    private func stepHistory(back: Bool) {
        guard back ? canGoBack : canGoForward, let current = historyCursor ?? folderURL else { return }
        let before = folderHistory
        var history = before
        guard let target = back ? history.goBack(current: current) : history.goForward(current: current) else { return }
        historyStep = (back, before, historyCursor)
        folderHistory = history
        historyCursor = target
        open(target, asFolder: true, via: .history)
    }

    /// 取出的文件夹已经不在了（GO-41）：记录退回这一步之前、丢掉它，再往同一个方向取；都不在时不换，这一项变灰
    func historyTargetMissing(_ url: URL) {
        guard let step = historyStep else {
            folderHistory.remove(url)
            historyCursor = nil
            return
        }
        var history = step.before
        history.remove(url)
        folderHistory = history
        historyCursor = step.cursor
        historyStep = nil
        Log.app.info("后退 / 前进：\(url.lastPathComponent, privacy: .public) 已经不在了，跳过")
        if step.back ? canGoBack : canGoForward {
            stepHistory(back: step.back)
        } else {
            historyCursor = nil
        }
    }
}
