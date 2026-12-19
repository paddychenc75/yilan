import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

// 边栏的状态（技术方案第二部分做法 A3、A4、A5、A6、A7、A15）：开关和宽度、两组的根、文件夹树、读取的调度和取消、
// 0.2 秒的“正在读取…”、收藏、卷、授权记录。
// 碰盘的事一律经 SidebarIO 在 DiskQueues 上做（每个卷一条队），这个文件里不直接碰盘；启动时一个受保护位置都不碰（SB-91、SB-92）。

/// 边栏一行“已经知道的事”（第零部分 1.3）：右键菜单定哪几项是灰的。只用边栏已经知道的，打开菜单时不碰盘（SB-170、FV-95）
struct SidebarFolderFacts: Equatable, Sendable {
    let url: URL
    /// 所在的卷是只读的（只读的盘、写保护的卡、只读的磁盘映像）
    let volumeReadOnly: Bool
    /// 能不能写；nil = 还不知道（SB-170、FV-96）
    let writable: Bool?
    /// 连不上（断线的网络盘、读的时候连不上）
    let unreachable: Bool
    /// 显示“没有权限访问”的行
    let denied: Bool
    /// 找不到（收藏本身不在了、所在的盘没接上）
    let missing: Bool
}

/// 打开一个文件夹的结果（v0.8 第六部分接口 A，技术方案 10.6）：BrowserModel.open 结束时告诉边栏，边栏按它显示行下的说明
enum SidebarOpenOutcome: Equatable, Sendable {
    /// 打开了；URL 是打开后得到的真实路径（打开时用的是符号链接的，高亮按它再比一次，3.9）
    case opened(URL)
    /// 没有权限访问
    case denied
    /// 这个位置现在连不上
    case unreachable
    /// 找不到
    case missing
    /// 别的原因打不开（照 0.7 出“无法打开：原因”，边栏不出说明）。技术方案 10.6 只列了五种，第 0 步补的这一种
    case failed
    /// 没读完就被新的打开顶掉了
    case cancelled

    /// 读不了的原因换成结果
    init(_ problem: FolderIOProblem) {
        switch problem {
        case .denied: self = .denied
        case .unreachable: self = .unreachable
        case .missing: self = .missing
        case .other: self = .failed
        }
    }
}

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
    /// 交给系统去连网络盘（FT24，SB-146）：给出挂载点或错误。不在 DiskQueues 上：NetFS 自己异步，不占线程
    var mountServer: @Sendable (String) async -> MountOutcome = { await FolderIO.mountServer($0) }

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
    /// 窄窗里临时浮出（SB-45 至 SB-48，v0.8 第二轮 UI-03）
    var overlayOpen = false
    /// 浮出的边栏里点了（或回车打开了）这个文件夹：打开成功才收回（UI-04、UI-05 ②）。打开失败、换了别的时清掉。
    /// 键盘 ↑ ↓ 停下 0.5 秒打开的不记，所以不收回（UI-05 ①）
    @ObservationIgnored var closeOverlayOnOpen: String?
    /// 窗口内容区的宽度（RootView 报上来，自动收起按它算）
    var windowWidth: CGFloat = 1280
    /// 键盘焦点在边栏里（⇥ 进入，SB-130）。焦点是这里的状态，不是 AppKit 的第一响应者（做法 A2、A11）
    var keyboardFocus = false
    /// 焦点在边栏时键盘选中的那一行（SB-16：强调色底）
    var keyboardSelection: NodeID?
    /// 键盘选中后还在等 0.5 秒才打开的那一行（SB-134）
    @ObservationIgnored private(set) var pendingKeyOpen: NodeID?
    /// 鼠标在边栏玻璃里（SB-207：这时所有行的展开三角变亮）。SidebarPanel 的悬停报上来
    var pointerInGlass = false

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
    /// 键盘停下多久才打开选中的文件夹（SB-134，“约 0.5 秒”；测试里改短）
    @ObservationIgnored var keyOpenDelay: Duration = .milliseconds(500)
    @ObservationIgnored private var keyOpenTask: Task<Void, Never>?
    /// 下次换到这个文件夹时把它展开、读出来（上一级，GO-30）
    @ObservationIgnored private var expandOnArrival: String?
    /// 下次换到这个文件夹时，它的上一级直接用找的时候已经读过的列表（上一个 / 下一个文件夹，GO-27）
    @ObservationIgnored private var listingOnArrival: (target: String, parent: String, children: [String])?
    /// 打开一个文件夹（BrowserModel 接上：open(url, asFolder: true, via: .sidebar)）
    @ObservationIgnored var openFolder: ((URL) -> Void)?
    /// 现在不能换文件夹时返回 true，并自己出提示（BrowserModel 接上，GO-62）
    @ObservationIgnored var switchBlocked: (() -> Bool)?
    /// 收回浮出的边栏、焦点回到图片（BrowserModel 接上 closeSidebarOverlay，UI-05 ②）
    @ObservationIgnored var closeOverlayNow: (() -> Void)?

    @ObservationIgnored private var nextToken = 0
    @ObservationIgnored private var started = false
    /// 在途的读盘次数（测试等它归零）
    @ObservationIgnored private(set) var pendingReads = 0
    /// 展开过、但这次启动没有展开的层（受保护的、卷还没接上的）：照样存着，下次还在（SB-79）
    @ObservationIgnored private var keptExpanded: Set<SidebarExpandedRecord> = []
    @ObservationIgnored private var mountObservers: [NSObjectProtocol] = []
    /// 正在重新连接的收藏（收藏的 id，FT24）：连的期间再点不重复发起
    @ObservationIgnored private(set) var connecting: Set<String> = []

    // MARK: 自己跟着变（FT22，做法 A8）

    /// 目录监视；没做 FT22 时没有（SB-129：要按 ⌘R）
    @ObservationIgnored private var watchers: FolderWatchers?
    /// 想监视的层按展开的先后排（最早的在前），超过上限时最早的让出来
    @ObservationIgnored private var watchOrder: [String] = []
    /// 现在监视着的层（已按上限裁过）
    @ObservationIgnored private(set) var watchedPaths: Set<String> = []
    /// 刚读完的层：开始监视时不用再读一次
    @ObservationIgnored private var justLoaded: Set<String> = []
    /// 暂停监视的卷（挂载点）：推出前、系统说要卸载时（SB-153）
    @ObservationIgnored private var suspendedVolumes: Set<String> = []
    /// 列目录时顺带记下的文件编号（路径 → 编号）：当前文件夹在访达里被改名时靠它认出来（SB-127）
    @ObservationIgnored private var fileIDs: [String: UInt64] = [:]

    init(store: SidebarStore, io: SidebarIO = .live, home: String = NSHomeDirectory()) {
        self.store = store
        self.io = io
        self.home = VolumeTable.normalized(home)
        userWantsVisible = store.visible
        #if DEBUG
        // 截图参数（v0.8 第二轮界面）：当作偏好是这样，不写进设置（init 里赋值不走 didSet）
        if let pref = ShotHooks.sidebarPref {
            userWantsVisible = pref == "shown"
        } else if ShotHooks.sidebar == "docked" {
            userWantsVisible = true
        }
        #endif
        width = store.width
        favorites = store.favorites()
        grants = store.grants()
        tree.home = self.home
        rebuildRoots()
        if BuildFeature.watchFolders.isBuilt {
            watchers = FolderWatchers { [weak self] paths in
                Task { @MainActor in self?.watchedFoldersChanged(paths) }
            }
        }
    }

    // MARK: - 启动

    /// 窗口出来后调一次：列卷、检查收藏、在后台重读展开过的层。受保护位置一律不碰（SB-91、SB-92）
    func start() {
        guard !started else { return }
        started = true
        // 还没重读回来之前，记着的展开层都算“照样存着”：这段时间里展开别的层（例如新建文件夹后展开当前文件夹）存一次，
        // 不会把上次记的冲掉（SB-79）
        keptExpanded.formUnion(store.expanded())
        refreshVolumes(restoreAfter: true)
        checkFavorites()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            mountObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshVolumes(restoreAfter: false) }
            })
        }
        // 系统要卸载一个卷（访达里推出、拔卡前）：先关掉这个卷上的监视（SB-153）；10 秒后还挂着（推不出去）就恢复
        mountObservers.append(center.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let path = (note.userInfo?["NSDevicePath"] as? String) ?? (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path
            MainActor.assumeIsolated {
                guard let self, let path else { return }
                self.suspendWatching(volume: path)
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(10))
                    guard let self, self.volumes.contains(where: { VolumeTable.normalized($0.mountPoint) == VolumeTable.normalized(path) }) else { return }
                    self.resumeWatching(volume: path)
                }
            }
        })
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
        // 标题栏、提示条里盘的根写卷名（SB-222）
        var names = Dictionary(volumes.map { ($0.mountPoint, $0.name) }, uniquingKeysWith: { a, _ in a })
        if let boot = snapshot.boot { names[boot.mountPoint] = boot.name }
        FolderDisplayName.setVolumeNames(names)
        let mounted = Set(volumes.map(\.mountPoint))
        unreachableVolumes.formIntersection(mounted)
        suspendedVolumes.formIntersection(Set(volumes.map { VolumeTable.normalized($0.mountPoint) }))
        rebuildRoots()
    }

    // MARK: - 根

    /// 两组的根：先“个人收藏”，后“位置”（SB-50、SB-66）
    private func rebuildRoots() {
        var roots: [SidebarRoot] = favorites.map { fav in
            let path = fav.resolvedPath(home: home)
            return SidebarRoot(id: SidebarRootID(kind: .favorite, key: fav.id), path: path, name: fav.displayName(home: home),
                               // 没连上的网络位置用云的图标（画板 517 ⑦）
                               symbol: isUnmountedNetworkFavorite(fav, path: path) ? "cloud" : fav.symbol,
                               dimmed: favoriteDimmed(fav, path: path), hint: connectHint(fav, path: path))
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

    /// 收藏里没连上的网络位置：盘没挂着、记着服务器地址（SB-145、SB-149）
    private func isUnmountedNetworkFavorite(_ fav: SidebarFavorite, path: String) -> Bool {
        fav.kind == .folder && fav.server != nil && volumesKnown && path.hasPrefix("/Volumes/")
            && VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)) == nil
    }

    /// 悬停提示 SB-T17“点一下连接“studio-nas””：只有做了 FT24 才有（SB-150）。名字用它原来所在的盘的名字
    private func connectHint(_ fav: SidebarFavorite, path: String) -> String? {
        guard BuildFeature.reconnect.isBuilt, isUnmountedNetworkFavorite(fav, path: path),
              let mount = VolumeTable.formerMountPoint(of: path) else { return nil }
        let name = (mount as NSString).lastPathComponent
        return String(localized: "点一下连接“\(name)”", comment: "边栏：收藏里没连上的网络位置，悬停提示（SB-T17）；%@ 是网络盘的名字")
    }

    // MARK: - 当前文件夹（做法 A4，SB-69 至 SB-78）

    /// 换了当前文件夹（任何方式打开的都走这里，SB-69）；回到欢迎页传 nil（SB-78）。只按路径文字建节点，不碰盘（SB-92）
    func currentFolderDidChange(_ url: URL?) {
        let path = url.map { VolumeTable.normalized($0.standardizedFileURL.path) }
        guard path != tree.current else { return }
        tree.setCurrent(path)
        let expand = expandOnArrival
        let listing = listingOnArrival
        expandOnArrival = nil
        listingOnArrival = nil
        // 上一个 / 下一个文件夹：上一级已经读过了，列出全部同级，不再读一次（GO-27）
        if let listing, listing.target == path, let root = tree.currentRoot {
            let parent = NodeID(root: root, path: listing.parent)
            switch tree.state(parent) {
            case .unread, .pathOnly: tree.children[parent] = .loaded(SidebarTree.sortedPaths(listing.children, home: home))
            default: break
            }
        }
        bump()
        // 上一级：这一层读出来、展开，刚才所在的子文件夹列在下面（GO-30）
        if let expand, expand == path, let root = tree.currentRoot { self.expand(NodeID(root: root, path: expand)) }
        if path != nil { revealRevision += 1 }
    }

    /// 把当前文件夹那一行滚到看得见（“显示文件夹边栏”打开边栏时，UI-85）
    func revealCurrentRow() { revealRevision += 1 }

    /// 下次换到 url 时展开它（上一级，GO-30）
    func expandWhenOpened(_ url: URL) {
        expandOnArrival = VolumeTable.normalized(url.standardizedFileURL.path)
    }

    /// 下次换到 target 时，它的上一级用这份已经读过的列表（上一个 / 下一个文件夹，GO-27）
    func adoptListingWhenOpened(_ target: URL, parent: URL, children: [Subfolder]) {
        let p = VolumeTable.normalized(parent.standardizedFileURL.path)
        listingOnArrival = (VolumeTable.normalized(target.standardizedFileURL.path), p, children.map { Self.childPath(p, $0.name) })
    }

    // MARK: - 打开文件夹的开始和结束（v0.8 第六部分接口 A，技术方案 3.9、10.6）

    /// BrowserModel.open 开始读一个文件夹时调（经 BrowserModel.sidebarOpenBegan）。
    /// 第 0 步只定签名、什么都不做；乙在这里做“0.2 秒还没完就在那一行下面出‘正在读取…’”（FT8、SB-237）
    func openBegan(_ url: URL) {}

    /// BrowserModel.open 结束时调一次（成功、读不了、被新的打开顶掉都调，经 BrowserModel.sidebarOpenEnded）。
    /// 第 0 步只定签名、什么都不做；乙在这里把那一行设回平时或对应的说明，成功时记授权（DR-05）
    func openEnded(_ url: URL, outcome: SidebarOpenOutcome) {}

    // MARK: - 当前文件夹有没有子文件夹（空文件夹卡片 UI-84；第 0 步从 BrowserModel+Grid 挪过来）

    /// 边栏已经读过当前文件夹这一层时：有没有子文件夹；没读过（或正在第一次读）返回 nil，由调用方自己看。
    /// 一层边栏不读任何层，乙删树时改成一直返回 nil（甲删空卡片的这一处用法后可以一起删）
    var currentFolderHasSubfolders: Bool? {
        guard let path = tree.current, let root = tree.currentRoot else { return nil }
        return Self.knownSubfolders(tree.state(NodeID(root: root, path: path)))
    }

    /// 边栏读到的这一层：有结论时返回有没有子文件夹；还没读过（或正在第一次读）返回 nil
    nonisolated static func knownSubfolders(_ state: Children) -> Bool? {
        switch state {
        case .unread: nil
        case .pathOnly: true
        case .loaded(let list): !list.isEmpty
        case .loading(_, _, let previous): previous.map { !$0.isEmpty }
        case .denied, .unreachable, .missing: false
        }
    }

    // MARK: - 很深的路径中间折起来（SB-210 至 SB-220，技术方案第四部分第 8 节）

    /// 键盘选中的是折叠行
    var keyboardSelectionIsFold: Bool { keyboardSelection.map(tree.isFold) ?? false }

    /// 点了折叠行（单击、回车、→、读屏的“按下”，SB-214、SB-219、SB-220）：中间几层原地展开。不打开文件夹、当前文件夹不变、
    /// 焦点不动；键盘选中的行身份不变（折叠行的身份就是展开后第 2 层那个文件夹）
    func unfold() {
        guard tree.visibleFold != nil else { return }
        tree.unfold()
        bump()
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
            let start = Perf.now()
            let outcome = await DiskQueues.shared.run(for: url, priority: priority) { io.listSubfolders(url) }
            self?.finish(id, token: token, outcome)
            // 技术方案第二部分第 5 节：展开一层 → 列出来的耗时（只在 --perf 时打印，验收 SB-177、SB-178 用）
            if case .listed(let folders) = outcome { Perf.sidebarListed(url, count: folders.count, since: start) }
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
            if case .listed(let folders) = outcome { rememberFileIDs(id.path, folders) }
            justLoaded.insert(id.path)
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

    nonisolated static func childPath(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    // MARK: - 点一下就打开（做法 A9，SB-80 至 SB-89）

    /// 点了一行的名字或图标（点三角走 toggleDisclosure）。焦点不进边栏（SB-82）
    func click(_ id: NodeID) { activate(id, closeOverlay: true) }

    /// 打开一行：点了它，或键盘停在它上面 0.5 秒（SB-134）。
    /// closeOverlay：浮出时打开成功就收回（鼠标点、回车，UI-04、UI-05 ②）；键盘 ↑ ↓ 停下打开的不收（UI-05 ①）。
    /// v0.8 第二轮起不在这里立即收回，只记下要收的那一个，等 BrowserModel.open 成功了再收（技术方案第五部分 3.1）
    private func activate(_ id: NodeID, closeOverlay: Bool) {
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
        closeOverlayOnOpen = closeOverlay && overlayOpen ? id.path : nil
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
            // 收藏里没连上的网络位置：做了 FT24 交给系统去连（SB-146）；没做只说明连不上（SB-150）
            if BuildFeature.reconnect.isBuilt, let fav, let server = fav.server {
                reconnect(id, favorite: fav, server: server)
                return
            }
            tree.children[id] = fav?.server != nil ? .unreachable : .missing
            tree.userExpanded.insert(id)
            bump()
            return
        }
        tree.userExpanded.insert(id)
        load(id)
    }

    // MARK: - 收藏里的网络位置重新连接（FT24，做法 A8，SB-145 至 SB-149）

    /// 交给系统去连（需要时系统弹登录框），期间这一行下面显示“正在读取…”（SB-146）。
    /// 连上：按新的挂载点重算路径，恢复、展开、打开，盘同时出现在“位置”里（SB-147）；取消或连不上：保持变淡，显示 SB-T15（SB-148）
    private func reconnect(_ id: NodeID, favorite fav: SidebarFavorite, server: String) {
        guard connecting.insert(fav.id).inserted else { return }
        nextToken += 1
        let token = nextToken
        tree.beginLoading(id, token: token)
        tree.revealLoadingNote(id, token: token)
        tree.userExpanded.insert(id)
        bump()
        pendingReads += 1
        let io = self.io
        let known = volumes.first { VolumeTable.sameServer($0.server, server) }?.mountPoint
        Log.app.info("重新连接网络位置 \(fav.displayName(home: self.home), privacy: .public)")
        Task { [weak self] in
            // 这个共享已经用别的名字挂着（例如用户在访达里连过）：不再去连，直接用它
            let outcome: MountOutcome = if let known { .mounted(known) } else { await io.mountServer(server) }
            let snapshot: VolumeSnapshot? = if case .mounted = outcome { await DiskQueues.shared.runSystem { io.volumes() } } else { nil }
            self?.reconnected(id, favoriteID: fav.id, token: token, outcome, snapshot: snapshot)
        }
    }

    private func reconnected(_ id: NodeID, favoriteID: String, token: Int, _ outcome: MountOutcome, snapshot: VolumeSnapshot?) {
        pendingReads -= 1
        connecting.remove(favoriteID)
        guard case .mounted(let mountPoint) = outcome, let i = favorites.firstIndex(where: { $0.id == favoriteID }) else {
            if case .failed(let code) = outcome { Log.app.info("重新连接没连上：\(code)") }
            // 取消或连不上（SB-148）：保持变淡，下面说明连不上。用户已经收起了就不再展开
            if case .loading(let t, _, _) = tree.state(id), t == token {
                tree.children[id] = .unreachable
                tree.userExpanded.insert(id)
            }
            bump()
            return
        }
        // 挂成了别的名字也找得到（SB-147）
        let path = VolumeTable.remap(favorites[i].path, toMountPoint: mountPoint)
        if favorites[i].path != path {
            favorites[i].path = path
            store.saveFavorites(favorites)
        }
        tree.children[id] = nil
        tree.userExpanded.remove(id)
        missingFavorites.remove(favoriteID)
        if let snapshot { adopt(snapshot) } else { rebuildRoots() }
        // 恢复正常、展开、打开（和点一下普通的文件夹一样）
        let newID = NodeID(root: id.root, path: path)
        tree.userExpanded.insert(newID)
        saveExpanded()
        bump()
        activate(newID, closeOverlay: false)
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
        markCreatedEmpty(path)
        updateLoaded(parentOf: path) { $0.contains(path) ? $0 : $0 + [path] }
    }

    /// 刚建的文件夹肯定没有子文件夹：当作读过、是空的，那一行不画三角（SB-14，画板 525 ⑧）。
    /// 上一级在哪几个根下面出现（收藏和位置可能各有一份），新文件夹在每个根下面都记一份；已经有状态的不动
    private func markCreatedEmpty(_ path: String) {
        let parent = (path as NSString).deletingLastPathComponent
        var roots = Set(tree.children.keys.filter { $0.path == parent }.map(\.root))
        for row in tree.rows() { if case .folder(let id) = row.kind, id.path == parent { roots.insert(id.root) } }
        for root in roots {
            let id = NodeID(root: root, path: path)
            if tree.children[id] == nil { tree.children[id] = .loaded([]) }
        }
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
                tree.children[id] = .loaded(SidebarTree.sortedPaths(change(list), home: home))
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

    // MARK: - 键盘（做法 A11，SB-130 至 SB-144）

    /// ⇥ / ⇧⇥ 进入边栏（SB-130、SB-132）：选中行落在当前文件夹那一行（自动展开的那一棵里），欢迎页落在第一行
    func enterKeyboardFocus() {
        cancelKeyOpen()
        let ids = tree.keyboardRows().compactMap(\.nodeID)
        var target: NodeID?
        if let current = tree.current {
            let matches = ids.filter { $0.path == current }
            target = matches.first { $0.root == tree.currentRoot } ?? matches.first
        }
        keyboardSelection = target ?? ids.first
        keyboardFocus = true
    }

    /// 回到图片（SB-131、SB-137、SB-138、SB-143）：强调色的选中行消失。openPending：还在等 0.5 秒的那一行立即打开（回车、⇥），
    /// 否则不打开（Esc、点了右边）
    func leaveKeyboardFocus(openPending: Bool) {
        let pending = pendingKeyOpen
        cancelKeyOpen()
        guard keyboardFocus || keyboardSelection != nil else { return }
        keyboardFocus = false
        keyboardSelection = nil
        if openPending, let pending { activate(pending, closeOverlay: false) }
    }

    /// 回车（SB-137，v0.8 第二轮 UI-05 ②）：回到图片；还在等 0.5 秒的那一行立即打开。
    /// 浮出时：打开成功后收回；选中的就是已经打开的文件夹时直接收回
    func confirmKeyboardSelection() {
        let pending = pendingKeyOpen
        let selected = keyboardSelection
        cancelKeyOpen()
        keyboardFocus = false
        keyboardSelection = nil
        if let pending {
            activate(pending, closeOverlay: true)
        } else if overlayOpen, let selected, tree.current == selected.path {
            closeOverlayNow?()
        }
    }

    /// ↑ ↓（SB-134、SB-135）：移到上 / 下一个文件夹行，跳过组标题和说明行，到头不动；停下 0.5 秒才打开，连按时中间的不读不开
    func moveKeyboardSelection(down: Bool) {
        let ids = tree.keyboardRows().compactMap(\.nodeID)
        guard !ids.isEmpty else { return }
        let next: Int
        if let selected = keyboardSelection, let index = ids.firstIndex(of: selected) {
            next = down ? index + 1 : index - 1
            guard ids.indices.contains(next) else { return }
        } else {
            next = down ? 0 : ids.count - 1
        }
        keyboardSelection = ids[next]
        // 停在折叠行上不打开任何东西（SB-220）
        if tree.isFold(ids[next]) { cancelKeyOpen() } else { scheduleKeyOpen(ids[next]) }
    }

    /// →（SB-136）：展开选中的这一层，列出全部子文件夹；已经展开着、读过没有子文件夹的不动
    func expandKeyboardSelection() {
        guard let id = keyboardSelection else { return }
        // 折叠行上按 → 等于点它（SB-136、SB-220）
        if tree.isFold(id) {
            unfold()
            return
        }
        switch tree.state(id) {
        case .pathOnly: toggleDisclosure(id)   // 只列着一条路径：这时读这一层，列全
        case .loaded(let list) where list.isEmpty: return
        default:
            guard !tree.isExpanded(id) else { return }
            expand(id)
        }
    }

    /// ←（SB-136）：收起选中的这一层；已经收起的不动
    func collapseKeyboardSelection() {
        // 折叠行上按 ← 不动（SB-220）：它的身份是折起来的第 2 层，那一层“展开着”，不能把它收起
        guard let id = keyboardSelection, !tree.isFold(id), tree.isExpanded(id) else { return }
        collapse(id)
    }

    private func scheduleKeyOpen(_ id: NodeID) {
        keyOpenTask?.cancel()
        pendingKeyOpen = id
        let delay = keyOpenDelay
        keyOpenTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.pendingKeyOpen == id else { return }
            self.pendingKeyOpen = nil
            self.keyOpenTask = nil
            self.activate(id, closeOverlay: false)
        }
    }

    private func cancelKeyOpen() {
        keyOpenTask?.cancel()
        keyOpenTask = nil
        pendingKeyOpen = nil
    }

    // MARK: - 右键菜单用的已知状态（做法 A12）

    /// 这一行已经知道的状态（SB-166、SB-168、SB-170、FV-95）。只看路径文字、读过的结果和卷表，不碰盘。
    /// writable：调用方知道的（当前文件夹读过能不能写）；不知道传 nil
    func facts(for id: NodeID, writable: Bool? = nil) -> SidebarFolderFacts {
        let path = id.path
        let volume = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)).flatMap { mp in volumes.first { $0.mountPoint == mp } }
        let isRoot = tree.root(id.root).map { VolumeTable.normalized($0.path) == path } ?? false
        let state = tree.state(id)
        // 在 /Volumes/ 下面、卷表里没有：盘没接上（收藏里的网络位置算连不上，别的算找不到，同 revealDimmed）
        let unmounted = volumesKnown && volume == nil && path.hasPrefix("/Volumes/")
        let networkFavorite = id.root.kind == .favorite && favorites.first(where: { $0.id == id.root.key })?.server != nil
        let missingFavorite = isRoot && id.root.kind == .favorite && missingFavorites.contains(id.root.key)
        let unreachable = state == .unreachable || (volume.map { unreachableVolumes.contains($0.mountPoint) } ?? false)
            || (unmounted && networkFavorite)
        let missing = state == .missing || missingFavorite || (unmounted && !networkFavorite)
        let readOnly = volume?.readOnly ?? false
        return SidebarFolderFacts(url: URL(fileURLWithPath: path, isDirectory: true), volumeReadOnly: readOnly,
                                  writable: readOnly ? false : writable, unreachable: unreachable, denied: state == .denied, missing: missing)
    }

    /// 这一行是不是“位置”里一个盘本身（右键菜单的“推出”，SB-167）
    func isVolumeRow(_ id: NodeID) -> Bool {
        id.root.kind == .volume && tree.root(id.root).map { VolumeTable.normalized($0.path) == id.path } == true
    }

    // MARK: - 拖到边栏（做法 A14，FT19、FT20，尽量做）

    /// 一览的照片能不能放到这一行上（DR-04 至 DR-06、DR-11、SB-185）。只用已经知道的，拖动途中一次都不碰盘（PRD 第 8 节）：
    /// 当前文件夹自己、只读的盘和上面的文件夹、知道不能写的、连不上 / 找不到 / 没有权限的、变淡的、
    /// 这个版本的一览还没成功读过的受保护位置不接；能不能写还不知道的先接（DR-06）
    func acceptsPhotoDrop(_ id: NodeID) -> Bool {
        guard BuildFeature.dragToSidebar.isBuilt, let root = tree.root(id.root) else { return false }
        if id.path == tree.current { return false }
        if VolumeTable.normalized(root.path) == id.path, root.dimmed { return false }
        let f = facts(for: id)
        if f.volumeReadOnly || f.writable == false || f.unreachable || f.missing || f.denied { return false }
        return grantedForDrag(id.path)
    }

    /// 拖动途中能不能碰这个位置（放下、自动展开，DR-05、DR-11）：不受保护的能；受保护的要这个版本的一览读成功过这一类
    func grantedForDrag(_ path: String) -> Bool {
        guard let kind = ProtectedLocations.protection(of: path, home: home, volumes: volumes) else { return true }
        return grants.contains(kind)
    }

    /// 判断“同一个盘”用的挂载点：“位置”里的盘加上启动盘（个人文件夹在启动盘上）。纯字符串，不碰盘（DR-07）
    var dropMountPoints: [String] { volumes.map(\.mountPoint) + [bootVolume?.mountPoint ?? "/"] }

    /// 松手后把照片交给看图区（BrowserModel 接上：dropPhotos(paths, to:, mode:)）
    @ObservationIgnored var dropPhotos: ((_ paths: [String], _ folder: URL, _ mode: BatchTransfer.Mode) -> Void)?

    /// 右边成功读出了一个文件夹（BrowserModel.apply）：它在受保护位置里的，记下这一类读成功过（DR-05：只认这个版本的一览亲手读成功过的）
    func folderRead(_ url: URL) {
        recordGrant(for: VolumeTable.normalized(url.standardizedFileURL.path))
    }

    // MARK: - 推出（做法 A6，FT11，尽量做）

    /// 点了推出按钮（BrowserModel 接上：ejectVolume）
    @ObservationIgnored var ejectVolume: ((_ mountPoint: String) -> Void)?

    /// 推出成功：这个盘立刻从“位置”里拿掉（SB-154），不等卸载通知
    func volumeEjected(_ mountPoint: String) {
        guard volumes.contains(where: { $0.mountPoint == mountPoint }) else { return }
        volumes.removeAll { $0.mountPoint == mountPoint }
        unreachableVolumes.remove(mountPoint)
        rebuildRoots()
    }

    // MARK: - 刷新（SB-116 至 SB-121）

    /// 重新列卷、检查收藏，重读读过并展开着的层（读不了的也重试，看连不连得上了）；收起着的读过的层丢掉，下次展开时重读。
    /// 慢的层照 SB-107 先留着旧的、0.2 秒后出“正在读取…”，界面能用（SB-119）
    func refresh() {
        refreshVolumes()
        checkFavorites()
        for (id, state) in tree.children {
            switch state {
            case .loaded, .denied, .unreachable, .missing:
                if tree.isExpanded(id) { load(id) } else { tree.children[id] = nil }
            case .unread, .pathOnly, .loading:
                break
            }
        }
        bump()
    }

    // MARK: - 宽度

    /// 松手后记住宽度（SB-09）
    func commitWidth() {
        width = SidebarLayout.clampWidth(width)
        store.width = width
    }

    private func bump() {
        revision &+= 1
        syncWatchers()
    }

    // MARK: - 自己跟着变（FT22，做法 A8，SB-124 至 SB-129、SB-188）

    /// 推出前先停下对这个盘的监视（SB-153，第二部分 FT11 调）；推不出去时 resumeWatching
    func suspendWatching(volume mountPoint: String) {
        guard suspendedVolumes.insert(VolumeTable.normalized(mountPoint)).inserted else { return }
        syncWatchers()
    }

    /// 推不出去：恢复对这个盘的监视（SB-157）。停的期间错过的变化重读一次
    func resumeWatching(volume mountPoint: String) {
        guard suspendedVolumes.remove(VolumeTable.normalized(mountPoint)) != nil else { return }
        syncWatchers()
    }

    /// 这一层在不在本机盘或外接盘上（网络盘不监视，SB-126：远端的改动系统本来就不通知，靠 ⌘R）。只看卷表，不碰盘
    private func watchable(_ path: String) -> Bool {
        if let mp = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)) {
            let key = VolumeTable.normalized(mp)
            guard let v = volumes.first(where: { VolumeTable.normalized($0.mountPoint) == key }) else { return false }
            return !v.isNetwork && !suspendedVolumes.contains(key)
        }
        // 卷表里没有：启动盘上的才算；/Volumes 下面没认出来的不碰
        return !path.hasPrefix("/Volumes/")
    }

    /// 树变了：重新算要监视哪些层（读成功过、展开着、看得见的；收起的不监视，SB-125），开新的、关不要的。
    /// 新开始监视、又不是刚读完的层（收起后再展开、自动展开到它），这时悄悄重读一次，把没监视期间的变化补上
    private func syncWatchers() {
        guard let watchers else { return }
        var wanted: [String] = []
        var seen = Set<String>()
        for row in tree.rows() {
            guard case .folder(let id) = row.kind, row.disclosure == .expanded, case .loaded = tree.state(id),
                  seen.insert(id.path).inserted, watchable(id.path) else { continue }
            wanted.append(id.path)
        }
        let wantedSet = Set(wanted)
        watchOrder.removeAll { !wantedSet.contains($0) }
        let ordered = Set(watchOrder)
        watchOrder += wanted.filter { !ordered.contains($0) }
        let kept = FolderWatchers.kept(watchOrder)
        let fresh = justLoaded
        justLoaded = []
        guard kept != watchedPaths else { return }
        let started = kept.subtracting(watchedPaths)
        watchedPaths = kept
        watchers.update(kept)
        for path in started where !fresh.contains(path) { reloadQuietly(path) }
    }

    /// 监视着的层有变化（0.3 秒合并过）
    func watchedFoldersChanged(_ paths: [String]) {
        for path in paths where watchedPaths.contains(path) { reloadQuietly(path) }
    }

    /// 在后台重列这一层、和旧的比，只刷这一层；不出“正在读取…”。路径上必须显示的那一层（当前文件夹、它的上级）不在列表里时，
    /// 顺带看它还在不在：改名了按文件编号认出新名字（SB-127），删掉了就不再显示（SB-188）
    private func reloadQuietly(_ path: String) {
        let pinned = tree.pinnedPaths.filter { ($0 as NSString).deletingLastPathComponent == path }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let io = self.io
        pendingReads += 1
        Task { [weak self] in
            let (outcome, gone) = await DiskQueues.shared.run(for: url, priority: .utility) { () -> (ListOutcome, [String]) in
                let outcome = io.listSubfolders(url)
                guard case .listed(let folders) = outcome else { return (outcome, []) }
                let listed = Set(folders.map { SidebarModel.childPath(path, $0.name) })
                // 隐藏文件夹、包本来就不列：还在的照样显示（SB-77）
                return (outcome, pinned.filter { !listed.contains($0) && !io.folderExists($0) })
            }
            self?.reloadedQuietly(path, outcome, gone: gone)
        }
    }

    private func reloadedQuietly(_ path: String, _ outcome: ListOutcome, gone: [String]) {
        pendingReads -= 1
        guard case .listed(let folders) = outcome else { return }
        let paths = SidebarTree.sortedPaths(folders.map { Self.childPath(path, $0.name) }, home: home)
        var changed = false
        for old in gone {
            if let id = fileIDs[old], let match = folders.first(where: { $0.fileID == id }) {
                // 改名了：这一行显示新名字，仍然高亮（SB-127）。右边照 0.7
                tree.currentPathRenamed(from: old, to: Self.childPath(path, match.name))
            } else {
                // 删掉了：这一行消失（SB-188）。右边照 0.7
                tree.unpin(inside: old)
            }
            changed = true
        }
        rememberFileIDs(path, folders)
        for (id, state) in tree.children where id.path == path {
            if case .loaded(let list) = state, list != paths {
                tree.children[id] = .loaded(paths)
                changed = true
            }
        }
        if changed {
            Log.app.info("边栏跟着磁盘变了：\((path as NSString).lastPathComponent, privacy: .public)")
            bump()
        }
    }

    private func rememberFileIDs(_ parent: String, _ folders: [Subfolder]) {
        guard watchers != nil else { return }
        for f in folders { fileIDs[Self.childPath(parent, f.name)] = f.fileID }
    }
}
