import AppKit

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

// MARK: - 刷新（第二部分 FT9，SB-116 至 SB-123）

extension BrowserModel {
    /// “显示 › 刷新”、⌘R 能不能用（SB-122、SB-191）：批量操作、确认框或对话框、编辑中、主窗口不在最前时灰
    var canRefresh: Bool {
        !batchRunning && !batchModalOpen && pendingDelete == nil && edit == nil && mainWindowIsKey
    }

    /// 刷新（SB-117 至 SB-121）：边栏重读读过、展开着的层，重新查盘和收藏；当前文件夹按 0.7 的同步把变化合进来
    /// （筛选、排序、停在的那一张、选中的都不变，不算换文件夹）。欢迎页上只刷边栏。不出提示条
    func refresh() {
        guard canRefresh else { return }
        sidebar.refresh()
        mediaProbeCache.removeAll()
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

    /// 编辑中按换文件夹的键（GO-06、GO-64）：不换，顶部深色警告条 GO-T12，4 秒
    func warnUnsavedEditOnFolderSwitch() {
        showToast(symbol: "exclamationmark.triangle",
                  text: String(localized: "还有没保存的编辑，先完成或取消编辑", comment: "GO-T12：编辑中换文件夹"),
                  tone: .warning, solid: true, duration: 4)
    }

    /// 上一级文件夹（GO-29 至 GO-35）：边栏里上一级变成当前文件夹、展开，刚才的子文件夹列在下面（GO-30）；
    /// 没有图片也照样打开（GO-31）；读不了照 0.7（GO-35）
    func goEnclosingFolder() {
        guard canGoEnclosing, let folder = folderURL else { return }
        let parent = folder.standardizedFileURL.deletingLastPathComponent()
        sidebar.expandWhenOpened(parent)
        open(parent, asFolder: true, via: .enclosing)
    }

    /// 上一个 / 下一个文件夹（GO-11 至 GO-28）。正在找时再按：同一轮多找一个；换了方向：从找到的那个（没有就是当前文件夹）重新找
    func goSiblingFolder(forward: Bool) {
        guard canGoSibling, let folder = folderURL else { return }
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
        // 边栏：上一级列全部同级、不再读一次（GO-27）
        sidebar.adoptListingWhenOpened(target, parent: parent, children: folders)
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
