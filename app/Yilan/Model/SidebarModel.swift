import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

// 边栏的状态（技术方案第二部分做法 A3、A4、A5、A6、A7、A15）：开关和宽度、两组的根、文件夹树、读取的调度和取消、
// 0.2 秒的“正在读取…”、收藏、卷、授权记录。
// 碰盘的事一律经 SidebarIO 在 DiskQueues 上做（每个卷一条队），这个文件里不直接碰盘；启动时一个受保护位置都不碰（SB-91、SB-92）。

/// 边栏碰盘的几件事（测试替身，写法同 FolderIO.Disk）。都在 DiskQueues 上调
struct SidebarIO: Sendable {
    /// 列一层子文件夹（SB-102 至 SB-105 的过滤在 FolderIO 里）
    var listSubfolders: @Sendable (URL) -> ListOutcome = { FolderIO.listSubfolders($0) }
    /// 列卷（getfsstat + DiskArbitration，不读卷上的内容，SB-63）
    var volumes: @Sendable () -> VolumeSnapshot = { FolderIO.volumeSnapshot() }
    /// 不在受保护位置里的收藏还在不在（SB-62）
    var folderExists: @Sendable (String) -> Bool = { FolderIO.isDirectory(atPath: $0) }
    /// 解析收藏的书签，返回现在的路径（SB-61）
    var resolveBookmark: @Sendable (Data) -> String? = { FolderIO.resolveBookmark($0) }
    /// 给收藏建书签
    var makeBookmark: @Sendable (URL) -> Data? = { FolderIO.makeBookmark($0) }

    static let live = SidebarIO()
}

@MainActor
@Observable
final class SidebarModel {
    // MARK: 开关、宽度

    /// 用户的选择（存设置，不含自动收起，SB-23、SB-43）
    var userWantsVisible: Bool {
        didSet { if oldValue != userWantsVisible { store.visible = userWantsVisible } }
    }
    /// 边栏这一列的宽度（180–360）。拖动中只改这里，松手时 commitWidth() 存（SB-07、SB-09）
    var width: CGFloat
    /// 自动收起时临时浮出（SB-45 至 SB-48）
    var overlayOpen = false
    /// 窗口内容区的宽度（RootView 报上来，自动收起按它算）
    var windowWidth: CGFloat = 1280
    /// 键盘焦点在边栏里（第 6 行“键盘进出边栏”接上；现在恒为 false）
    var keyboardFocus = false
    /// 焦点在边栏时键盘选中的那一行（SB-16）
    var keyboardSelection: NodeID?

    // MARK: 树

    private(set) var tree = SidebarTree()
    private(set) var favorites: [SidebarFavorite]
    private(set) var volumes: [VolumeInfo] = []
    private(set) var bootVolume: VolumeInfo?
    /// 卷列过一次了（之前不按“卷没挂着”把收藏变淡，免得启动时闪一下）
    private(set) var volumesKnown = false
    /// 收藏里找不到的（收藏 id，SB-62）
    private(set) var missingFavorites: Set<String> = []
    /// 判断出连不上的卷（挂载点，SB-110）
    private(set) var unreachableVolumes: Set<String> = []
    /// “这个版本号的一览读成功过哪些受保护位置”（DR-05、DR-11）
    private(set) var grants: ProtectionGrants
    /// 树、根变了就加一：边栏控件只在它变时重画（翻图时不变，技术方案第 5 节）
    private(set) var revision = 0
    /// 加一时边栏控件滚到当前文件夹那一行（SB-76）
    private(set) var revealRevision = 0

    // MARK: 依赖

    @ObservationIgnored let store: SidebarStore
    @ObservationIgnored let io: SidebarIO
    /// 个人文件夹（默认收藏、受保护位置的判断按它算；测试里换成临时目录）
    @ObservationIgnored let home: String
    /// “正在读取…”出现前等多久（SB-107，第四部分第 10 条决定）
    @ObservationIgnored var noteDelay: Duration = .milliseconds(200)
    /// 启动后多久在后台重读展开过的层（SB-79，排在第一张图之后）
    @ObservationIgnored var restoreDelay: Duration = .seconds(1)
    /// 打开一个文件夹（BrowserModel 接上：open(url, asFolder: true, via: .sidebar)）
    @ObservationIgnored var openFolder: ((URL) -> Void)?
    /// 现在不能换文件夹时返回 true，并自己出提示（BrowserModel 接上，GO-62）
    @ObservationIgnored var switchBlocked: (() -> Bool)?

    @ObservationIgnored private var nextToken = 0
    @ObservationIgnored private var started = false
    /// 在途的读盘次数（测试等它归零）
    @ObservationIgnored private(set) var pendingReads = 0
    /// 展开过、但这次启动没有展开的层（受保护的、卷还没接上的）：照样存着，下次还在（SB-79）
    @ObservationIgnored private var keptExpanded: Set<SidebarExpandedRecord> = []
    @ObservationIgnored private var mountObservers: [NSObjectProtocol] = []

    init(store: SidebarStore, io: SidebarIO = .live, home: String = NSHomeDirectory()) {
        self.store = store
        self.io = io
        self.home = VolumeTable.normalized(home)
        userWantsVisible = store.visible
        width = store.width
        favorites = store.favorites()
        grants = store.grants()
        rebuildRoots()
    }

    // MARK: - 启动

    /// 窗口出来后调一次：列卷、检查收藏、在后台重读展开过的层。受保护位置一律不碰（SB-91、SB-92）
    func start() {
        guard !started else { return }
        started = true
        refreshVolumes(restoreAfter: true)
        checkFavorites()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            mountObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshVolumes(restoreAfter: false) }
            })
        }
    }

    // MARK: - 卷（“位置”组，做法 A6）

    /// 重列卷（插拔、改名后 2 秒内出现、消失，SB-63、SB-113）。getfsstat 和 DiskArbitration 不读盘上的内容，不会弹框
    func refreshVolumes(restoreAfter: Bool = false) {
        pendingReads += 1
        let io = self.io
        Task { [weak self] in
            let snapshot = await DiskQueues.shared.runSystem { io.volumes() }
            guard let self else { return }
            self.pendingReads -= 1
            self.adopt(snapshot)
            if restoreAfter {
                let delay = self.restoreDelay
                Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    self?.restoreExpanded()
                }
            }
        }
    }

    /// 换上新列出来的卷
    func adopt(_ snapshot: VolumeSnapshot) {
        volumes = snapshot.volumes
        bootVolume = snapshot.boot
        volumesKnown = true
        if let boot = snapshot.boot { tree.bootName = boot.name }
        let mounted = Set(volumes.map(\.mountPoint))
        unreachableVolumes.formIntersection(mounted)
        rebuildRoots()
    }

    // MARK: - 根

    /// 两组的根：先“个人收藏”，后“位置”（SB-50、SB-66）
    private func rebuildRoots() {
        var roots: [SidebarRoot] = favorites.map { fav in
            let path = fav.resolvedPath(home: home)
            return SidebarRoot(id: SidebarRootID(kind: .favorite, key: fav.id), path: path, name: fav.displayName(home: home),
                               symbol: fav.symbol, dimmed: favoriteDimmed(fav, path: path))
        }
        roots += volumes.map { v in
            SidebarRoot(id: SidebarRootID(kind: .volume, key: v.mountPoint), path: VolumeTable.normalized(v.mountPoint), name: v.name,
                        symbol: v.symbol, dimmed: unreachableVolumes.contains(v.mountPoint),
                        ejectable: v.ejectable && BuildFeature.eject.isBuilt)
        }
        tree.setRoots(roots)
        bump()
    }

    /// 收藏变淡（SB-62、SB-110、SB-145）：找不到的；所在的外接盘没接上（不碰盘就知道）；所在的网络盘连不上
    private func favoriteDimmed(_ fav: SidebarFavorite, path: String) -> Bool {
        if missingFavorites.contains(fav.id) { return true }
        guard fav.kind == .folder else { return false }
        if let mp = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)) {
            return unreachableVolumes.contains(mp)
        }
        // 在 /Volumes/ 下面、卷表里没有：盘没接上
        return volumesKnown && path.hasPrefix("/Volumes/")
    }

    // MARK: - 当前文件夹（做法 A4，SB-69 至 SB-78）

    /// 换了当前文件夹（任何方式打开的都走这里，SB-69）；回到欢迎页传 nil（SB-78）。只按路径文字建节点，不碰盘（SB-92）
    func currentFolderDidChange(_ url: URL?) {
        let path = url.map { VolumeTable.normalized($0.standardizedFileURL.path) }
        guard path != tree.current else { return }
        tree.setCurrent(path)
        bump()
        if path != nil { revealRevision += 1 }
    }

    // MARK: - 展开、收起、读取（做法 A5）

    /// 用户点了展开三角（SB-74、SB-75、SB-83）：只展开或收起，不打开文件夹
    func toggleDisclosure(_ id: NodeID) {
        let wasExpanded = tree.isExpanded(id)
        if tree.toggle(id) { load(id) }
        if wasExpanded, !tree.isExpanded(id) {
            keptExpanded.remove(record(for: id) ?? SidebarExpandedRecord(root: "", path: ""))
        }
        saveExpanded()
        bump()
    }

    /// 展开这一层（键盘 →、第 6 行用）
    func expand(_ id: NodeID) {
        if tree.expand(id) { load(id) }
        saveExpanded()
        bump()
    }

    /// 收起这一层（键盘 ←、第 6 行用）。正在读的那次结果作废（SB-109）
    func collapse(_ id: NodeID) {
        tree.collapse(id)
        if let r = record(for: id) { keptExpanded.remove(r) }
        saveExpanded()
        bump()
    }

    /// 在这一层所在卷的读盘队上列子文件夹。0.2 秒后还没读完才出“正在读取…”（SB-107）；
    /// 收起、再读一次后旧的结果扔掉（SB-109，token 对不上）
    func load(_ id: NodeID, priority: DiskQueues.Priority = .user) {
        nextToken += 1
        let token = nextToken
        tree.beginLoading(id, token: token)
        bump()
        pendingReads += 1
        let url = URL(fileURLWithPath: id.path, isDirectory: true)
        let io = self.io
        let delay = noteDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.tree.revealLoadingNote(id, token: token) else { return }
            self.bump()
        }
        Task { [weak self] in
            let outcome = await DiskQueues.shared.run(for: url, priority: priority) { io.listSubfolders(url) }
            self?.finish(id, token: token, outcome)
        }
    }

    private func finish(_ id: NodeID, token: Int, _ outcome: ListOutcome) {
        pendingReads -= 1
        let state: Children
        switch outcome {
        case .listed(let folders): state = .loaded(folders.map { Self.childPath(id.path, $0.name) })
        case .failed(.denied): state = .denied
        case .failed(.missing): state = .missing
        case .failed(.unreachable), .failed(.other): state = .unreachable
        }
        guard tree.finishLoading(id, token: token, state) else { return }
        let isRoot = tree.root(id.root).map { VolumeTable.normalized($0.path) == id.path } ?? false
        switch state {
        case .loaded:
            recordGrant(for: id.path)
            // 连不上的盘、找不到的收藏再点一次读到了：恢复（SB-112、SB-62）
            var rebuild = false
            if let mp = VolumeTable.mountPoint(for: id.path, in: Array(unreachableVolumes)), unreachableVolumes.remove(mp) != nil { rebuild = true }
            if isRoot, id.root.kind == .favorite, missingFavorites.remove(id.root.key) != nil { rebuild = true }
            if isRoot, id.root.kind == .favorite { adoptBookmarkIfNeeded(id.root.key, path: id.path) }
            if rebuild { rebuildRoots() }
        case .denied, .unreachable, .missing:
            // 读不了：在这一行下面说明原因（SB-97、SB-110、SB-62），不显示成空文件夹
            tree.userExpanded.insert(id)
            if state == .unreachable, let v = volumes.first(where: { SidebarTree.isInside(id.path, VolumeTable.normalized($0.mountPoint)) }), v.isNetwork {
                unreachableVolumes.insert(v.mountPoint)
                rebuildRoots()
            }
            if state == .missing, isRoot, id.root.kind == .favorite {
                missingFavorites.insert(id.root.key)
                rebuildRoots()
            }
        default: break
        }
        bump()
    }

    /// 读成功了一次受保护位置：记下这一类（只认这个版本号的一览亲手读成功过的，做法 A7）
    private func recordGrant(for path: String) {
        guard let kind = ProtectedLocations.protection(of: path, home: home, volumes: volumes) else { return }
        if grants.record(kind) { store.saveGrants(grants) }
    }

    static func childPath(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    // MARK: - 点一下就打开（做法 A9，SB-80 至 SB-89）

    /// 点了一行的名字或图标（点三角走 toggleDisclosure）。焦点不进边栏（SB-82）
    func click(_ id: NodeID) {
        guard let root = tree.root(id.root) else { return }
        let isRoot = VolumeTable.normalized(root.path) == id.path
        // 变淡的行（找不到的收藏、没接上的盘、连不上的网络盘）：右边不换（SB-89）
        if isRoot, root.dimmed {
            revealDimmed(id)
            return
        }
        // 点当前已经打开的文件夹：什么都不发生（SB-84、SB-85）
        if tree.current == id.path { return }
        if switchBlocked?() == true { return }
        overlayOpen = false   // 临时浮出的边栏点了文件夹就收回（SB-46）
        // 这一层没读过（或读不了）：同时开始读（点名字时授权框和读取一起，SB-93、SB-95、SB-99）
        switch tree.state(id) {
        case .unread, .pathOnly, .denied, .unreachable, .missing: load(id)
        case .loading, .loaded: break
        }
        openFolder?(URL(fileURLWithPath: id.path, isDirectory: true))
    }

    /// 点了变淡的根：找不到的收藏在下面显示 SB-T16、所在的盘没接上不碰盘；连不上的网络盘在后台重新试（SB-62、SB-112、SB-150）
    private func revealDimmed(_ id: NodeID) {
        let unmounted = id.root.kind == .favorite && volumesKnown && id.path.hasPrefix("/Volumes/")
            && VolumeTable.mountPoint(for: id.path, in: volumes.map(\.mountPoint)) == nil
        if unmounted {
            let fav = favorites.first { $0.id == id.root.key }
            tree.children[id] = fav?.server != nil ? .unreachable : .missing
            tree.userExpanded.insert(id)
            bump()
            return
        }
        tree.userExpanded.insert(id)
        load(id)
    }

    /// 从边栏点的文件夹读不了（BrowserModel.open 的 via: .sidebar 读失败时调，SB-88、SB-89）：右边不换，这一行下面说明原因
    func markProblem(_ url: URL, _ problem: FolderIOProblem) {
        let state: Children = switch problem {
        case .denied: .denied
        case .missing: .missing
        case .unreachable, .other: .unreachable
        }
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        let ids = tree.rows().compactMap { row -> NodeID? in
            if case .folder(let id) = row.kind, id.path == path { return id }
            return nil
        }
        guard !ids.isEmpty else { return }
        var dim = false
        for id in ids {
            // 正在读的那次一起作废：结果以这次为准
            tree.children[id] = state
            tree.userExpanded.insert(id)
            // 收藏本身找不到了：变淡（SB-62，“点了才变淡”）
            if state == .missing, id.root.kind == .favorite, tree.root(id.root).map({ VolumeTable.normalized($0.path) == path }) == true {
                missingFavorites.insert(id.root.key)
                dim = true
            }
        }
        if dim { rebuildRoots() }
        bump()
    }

    // MARK: - 建好、删掉文件夹（NF-24、FV-65）

    /// 建好了文件夹：上一级那一层读过就立刻插进去
    func folderCreated(_ url: URL) {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        updateLoaded(parentOf: path) { $0.contains(path) ? $0 : $0 + [path] }
    }

    /// 新建文件夹建好后、边栏开着时（NF-24）：上一级那一行在边栏里看得到就展开它（没读过、读到一半的重读这一层），
    /// 新文件夹出现在它下面，不高亮。上一级不在眼前就什么都不做
    func expandParent(of url: URL) {
        let parent = (VolumeTable.normalized(url.standardizedFileURL.path) as NSString).deletingLastPathComponent
        let ids = tree.rows().compactMap { row -> NodeID? in
            if case .folder(let id) = row.kind, id.path == parent { return id }
            return nil
        }
        guard !ids.isEmpty else { return }
        for id in ids {
            if case .loaded = tree.state(id), tree.isExpanded(id) { continue }
            let loaded: Bool = if case .loaded = tree.state(id) { true } else { false }
            tree.expand(id)
            if !loaded { load(id) }
        }
        saveExpanded()
        bump()
    }

    /// 删掉了文件夹：上一级那一层读过就立刻去掉
    func folderRemoved(_ url: URL) {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        updateLoaded(parentOf: path) { $0.filter { $0 != path } }
    }

    private func updateLoaded(parentOf path: String, _ change: ([String]) -> [String]) {
        let parent = (path as NSString).deletingLastPathComponent
        var changed = false
        for (id, state) in tree.children where id.path == parent {
            if case .loaded(let list) = state {
                tree.children[id] = .loaded(SidebarTree.sortedPaths(change(list)))
                changed = true
            }
        }
        if changed { bump() }
    }

    // MARK: - 个人收藏（做法 A15，SB-51 至 SB-62）

    /// 这个文件夹已经在“个人收藏”里
    func isFavorite(_ path: String) -> Bool {
        let p = VolumeTable.normalized(path)
        return favorites.contains { $0.resolvedPath(home: home) == p }
    }

    /// 从访达或边栏别处拖来的这些能不能加进收藏（SB-54 至 SB-57）：至少一个是文件夹（不是包）、还不在收藏里。只看路径文字，不碰盘
    func acceptableFavorites(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { url in
            guard url.isFileURL, url.hasDirectoryPath, !Self.isPackagePath(url.path) else { return false }
            let p = VolumeTable.normalized(url.standardizedFileURL.path)
            return !isFavorite(p) && seen.insert(p).inserted
        }
    }

    /// 包（.app、照片图库、Final Cut 资源库……）：按扩展名认，不碰盘（SB-57、SB-104）
    nonisolated static func isPackagePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(tag: ext, tagClass: .filenameExtension, conformingTo: nil) else { return false }
        return type.conforms(to: .package)
    }

    /// 加进收藏（SB-54、SB-55、SB-57、SB-189）：按顺序加在 index 处（nil = 最后），已经在收藏里的跳过。返回加了几项
    @discardableResult
    func addFavorites(_ urls: [URL], at index: Int? = nil) -> Int {
        let accepted = acceptableFavorites(urls)
        guard !accepted.isEmpty else { return 0 }
        let new = accepted.map { url -> SidebarFavorite in
            let path = VolumeTable.normalized(url.standardizedFileURL.path)
            let volume = volumes.first { VolumeTable.normalized($0.mountPoint) == VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)) }
            // 盘本身拖进来时名字用卷名（SB-189）
            let name = volume.flatMap { VolumeTable.normalized($0.mountPoint) == path ? $0.name : nil } ?? (path as NSString).lastPathComponent
            return SidebarFavorite(kind: .folder, path: path, name: name, server: volume?.isNetwork == true ? volume?.server : nil)
        }
        let at = min(max(index ?? favorites.count, 0), favorites.count)
        favorites.insert(contentsOf: new, at: at)
        store.saveFavorites(favorites)
        rebuildRoots()
        // 不在受保护位置里的当场在后台建书签；受保护的等第一次读成功后再建（建书签要碰那个文件夹，会弹框）
        for fav in new where !ProtectedLocations.isProtected(fav.path, home: home, volumes: volumes) {
            makeBookmark(for: fav.id, path: fav.path)
        }
        return new.count
    }

    /// 从“个人收藏”中移除（SB-58）：不确认、不能撤销，磁盘上什么都不动；默认四项也能移除
    func removeFavorite(path: String) {
        let p = VolumeTable.normalized(path)
        let before = favorites.count
        favorites.removeAll { $0.resolvedPath(home: home) == p }
        guard favorites.count != before else { return }
        store.saveFavorites(favorites)
        rebuildRoots()
        saveExpanded()
    }

    private func makeBookmark(for id: String, path: String) {
        let io = self.io
        let url = URL(fileURLWithPath: path, isDirectory: true)
        Task { [weak self] in
            let data = await DiskQueues.shared.run(for: url, priority: .utility) { io.makeBookmark(url) }
            guard let self, let data, let i = self.favorites.firstIndex(where: { $0.id == id }) else { return }
            self.favorites[i].bookmark = data
            self.store.saveFavorites(self.favorites)
        }
    }

    /// 受保护位置里的收藏读成功过一次之后才建书签
    private func adoptBookmarkIfNeeded(_ id: String, path: String) {
        guard let fav = favorites.first(where: { $0.id == id }), fav.kind == .folder, fav.bookmark == nil else { return }
        makeBookmark(for: id, path: path)
    }

    /// 启动时检查自己加的收藏（SB-61、SB-62）：只查不在受保护位置里的；受保护的（桌面、文稿、下载里，外接盘、网络盘上）不查，点了再说
    private func checkFavorites() {
        for fav in favorites where fav.kind == .folder && !ProtectedLocations.isProtected(fav.path, home: home) {
            let io = self.io
            let bookmark = fav.bookmark
            let path = fav.path
            let id = fav.id
            pendingReads += 1
            Task { [weak self] in
                let found = await DiskQueues.shared.run(for: URL(fileURLWithPath: path), priority: .utility) { () -> String? in
                    // 书签跟得上改名和挪动（同一个盘上）；跟不上再看原来的路径
                    if let bookmark, let now = io.resolveBookmark(bookmark), io.folderExists(now) { return now }
                    return io.folderExists(path) ? path : nil
                }
                guard let self else { return }
                self.pendingReads -= 1
                self.favoriteChecked(id, foundAt: found)
            }
        }
    }

    private func favoriteChecked(_ id: String, foundAt path: String?) {
        guard let i = favorites.firstIndex(where: { $0.id == id }) else { return }
        if let path {
            missingFavorites.remove(id)
            if favorites[i].path != path {
                // 改名或挪动了：显示新名字（SB-61）
                favorites[i].path = path
                favorites[i].name = (path as NSString).lastPathComponent
                store.saveFavorites(favorites)
            }
        } else {
            missingFavorites.insert(id)
        }
        rebuildRoots()
    }

    // MARK: - 记住展开过的层（SB-79）

    private func record(for id: NodeID) -> SidebarExpandedRecord? {
        switch id.root.kind {
        case .favorite: return SidebarExpandedRecord(root: "fav:" + id.root.key, path: id.path)
        case .volume:
            let v = volumes.first { $0.mountPoint == id.root.key }
            return SidebarExpandedRecord(root: "vol:" + (v?.uuid ?? id.root.key), path: id.path)
        case .bootVolume: return nil
        }
    }

    private func nodeID(for record: SidebarExpandedRecord) -> NodeID? {
        if record.root.hasPrefix("fav:") {
            let key = String(record.root.dropFirst(4))
            guard favorites.contains(where: { $0.id == key }) else { return nil }
            return NodeID(root: SidebarRootID(kind: .favorite, key: key), path: record.path)
        }
        if record.root.hasPrefix("vol:") {
            let key = String(record.root.dropFirst(4))
            guard let v = volumes.first(where: { $0.uuid == key || $0.mountPoint == key }) else { return nil }
            return NodeID(root: SidebarRootID(kind: .volume, key: v.mountPoint), path: record.path)
        }
        return nil
    }

    private func saveExpanded() {
        let live = tree.userExpanded.compactMap(record(for:))
        store.saveExpanded(Array(Set(live).union(keptExpanded)))
    }

    /// 启动后重读展开过的层：不在受保护位置里的在后台重新读、照样展开；受保护的显示成收起的，等用户点（SB-79）
    func restoreExpanded() {
        let records = store.expanded().sorted { $0.path.count < $1.path.count }
        var changed = false
        for r in records {
            guard let id = nodeID(for: r), tree.root(id.root) != nil else {
                keptExpanded.insert(r)   // 收藏被移除了、盘没接上：照样记着
                continue
            }
            if ProtectedLocations.isProtected(id.path, home: home, volumes: volumes) {
                keptExpanded.insert(r)
                continue
            }
            guard !tree.userExpanded.contains(id) else { continue }
            tree.userExpanded.insert(id)
            changed = true
            if case .loaded = tree.state(id) { continue }
            load(id, priority: .utility)
        }
        if changed { bump() }
    }

    // MARK: - 宽度

    /// 松手后记住宽度（SB-09）
    func commitWidth() {
        width = SidebarLayout.clampWidth(width)
        store.width = width
    }

    private func bump() { revision &+= 1 }
}
