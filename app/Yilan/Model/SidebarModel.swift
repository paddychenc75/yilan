import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

// 边栏的状态（技术方案第二部分做法 A3、A6、A7、A15；第六部分 3.9 改成一层）：开关和宽度、两组的行、收藏、卷、授权记录、
// 行下的说明（由打开文件夹的过程告诉这里，接口 A）、键盘。
// 边栏只有一层，不读任何文件夹里面（SB-225）。碰盘的只有列卷、检查收藏在不在、建书签、连网络盘，一律经 SidebarIO
// 在 DiskQueues 上做；启动时一个受保护位置都不碰（SB-91、SB-92、FT6）。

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

/// 边栏碰盘的几件事（测试替身，写法同 FolderIO.Disk）。都在 DiskQueues 上调；没有“列子文件夹”，边栏不读任何文件夹里面（SB-225）
struct SidebarIO: Sendable {
    /// 列卷（getfsstat + DiskArbitration，不读卷上的内容，SB-63）
    var volumes: @Sendable () -> VolumeSnapshot = { FolderIO.volumeSnapshot() }
    /// 不在受保护位置里的收藏还在不在（SB-62）；刷新时也用它看连不上的网络盘回来了没有（只看盘的根在不在，SB-240）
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
    let explorer = SidebarExplorer()

    // MARK: 开关、宽度

    /// 用户的选择（存设置，不含自动收起，SB-23、SB-43）
    var userWantsVisible: Bool {
        didSet { if oldValue != userWantsVisible { store.visible = userWantsVisible } }
    }
    /// VA3-18：欢迎页默认展开，手动收起只影响本次欢迎，不写进用户设置。
    var welcomeVisible = true
    /// 边栏这一列的宽度（180–360）。拖动中只改这里，松手时 commitWidth() 存（SB-07、SB-09）
    var width: CGFloat
    /// 窄窗里临时浮出（SB-45 至 SB-48，v0.8 第二轮 UI-03）
    var overlayOpen = false
    /// 浮出的边栏里点了（或回车打开了）这个文件夹：打开成功才收回（UI-04、UI-05 ②、SB-234）。打开失败、换了别的时清掉。
    @ObservationIgnored var closeOverlayOnOpen: String?
    /// 窗口内容区的宽度（RootView 报上来，自动收起按它算）
    var windowWidth: CGFloat = 1280
    /// 键盘焦点在边栏里（⇥ 进入，SB-233）。焦点是这里的状态，不是 AppKit 的第一响应者（做法 A2、A11）
    var keyboardFocus = false
    /// 焦点在边栏时键盘选中的那一行（SB-16：强调色底）
    var keyboardSelection: NodeID?
    /// 鼠标在边栏玻璃里（第一轮 SB-207 用；第二轮起三角不再跟它变，一层边栏没有三角，留着给外壳报）
    var pointerInGlass = false
    /// 截图用（`--shot-sidebar-drop=folder-between:N` / `folder-below`，画板 560）：摆成有一个文件夹拖到个人收藏的这个落点
    /// （插在第几项之前；等于收藏的项数时是这一组下面的空白）。平时 nil
    var previewFavoriteInsertion: Int?
    /// 右键菜单开着的那一行：外面一圈强调色细线（VP-55、SB-244）。菜单关了是 nil
    var menuTarget: NodeID?

    // MARK: 两组的行

    private(set) var list = SidebarList()
    private(set) var favorites: [SidebarFavorite]
    /// “位置”里启动盘以外的卷（外接盘、存储卡、网络盘、磁盘映像、其他内置盘和分区），按 SB-66 排好。
    /// 不含启动盘：“推出”、“正在读取…”（SB-245）、连不上、只读这些判断都按它算，启动盘一律不算在内
    private(set) var volumes: [VolumeInfo] = []
    /// 启动盘：“位置”第一行一直是它（SB-248）。卷还没列过时先用系统给“/”的卷名，列过后换成卷表里的
    private(set) var bootVolume: VolumeInfo = SidebarModel.bootPlaceholder
    /// 卷列过一次了（之前不按“卷没挂着”把收藏变淡，免得启动时闪一下）
    private(set) var volumesKnown = false
    /// 收藏里找不到的（收藏 id，SB-62）
    private(set) var missingFavorites: Set<String> = []
    /// 判断出连不上的卷（挂载点，SB-110）
    private(set) var unreachableVolumes: Set<String> = []
    /// “这个版本号的一览读成功过哪些受保护位置”（DR-05、DR-11）
    private(set) var grants: ProtectionGrants
    /// 行变了就加一：边栏控件只在它变时重画（翻图时不变，技术方案第 5 节）
    private(set) var revision = 0
    /// 加一时边栏控件滚到高亮的那一行（SB-228）
    private(set) var revealRevision = 0

    // MARK: 依赖

    @ObservationIgnored let store: SidebarStore
    @ObservationIgnored let io: SidebarIO
    /// 个人文件夹（默认收藏、受保护位置的判断按它算；测试里换成临时目录）
    @ObservationIgnored let home: String
    /// “正在读取…”出现前等多久（SB-237，第四部分第 10 条决定）
    @ObservationIgnored var noteDelay: Duration = .milliseconds(200)
    /// 打开一个文件夹（BrowserModel 接上：open(url, asFolder: true, via: .sidebar)）
    @ObservationIgnored var openFolder: ((URL) -> Void)?
    /// 编辑相框时侧栏只用于查找和切换目录，禁用拖放、整理和推出。
    @ObservationIgnored var navigationOnly: () -> Bool = { false }
    /// 现在不能换文件夹时返回 true，并自己出提示（BrowserModel 接上，GO-62）
    @ObservationIgnored var switchBlocked: (() -> Bool)?
    /// 收回浮出的边栏、焦点回到图片（BrowserModel 接上 closeSidebarOverlay，UI-05 ②）
    @ObservationIgnored var closeOverlayNow: (() -> Void)?

    @ObservationIgnored private var started = false
    /// 在途的碰盘次数（测试等它归零）
    @ObservationIgnored private(set) var pendingReads = 0
    @ObservationIgnored private var mountObservers: [NSObjectProtocol] = []
    /// 正在重新连接的收藏（收藏的 id，FT24）：连的期间再点不重复发起
    @ObservationIgnored private(set) var connecting: Set<String> = []

    // MARK: 打开文件夹的过程（接口 A）

    /// 边栏这一行刚交给 openFolder，等 openBegan 认领（同步调用，认领完就清）
    @ObservationIgnored private var rowOpening: NodeID?
    /// 正在打开的那一次：路径、是不是从边栏哪一行点的、第几次。一次只有一个（新的打开顶掉旧的）
    @ObservationIgnored private var activeOpen: (path: String, row: NodeID?, token: Int)?
    @ObservationIgnored private var openToken = 0
    /// 每个路径还有几次打开没报结束（同一路径连点两次，旧的那次晚到的“取消”不算数）
    @ObservationIgnored private var opensInFlight: [String: Int] = [:]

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
        rebuildRoots()
    }

    // MARK: - 启动

    /// 窗口出来后调一次：列卷、检查不在受保护位置里的收藏。不读任何文件夹里面，受保护位置一律不碰（SB-91、SB-92、FT6）
    func start() {
        guard !started else { return }
        started = true
        refreshVolumes()
        checkFavorites()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            mountObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshVolumes() }
            })
        }
    }

    // MARK: - 卷（“位置”组，做法 A6）

    /// 重列卷（插拔、改名后 2 秒内出现、消失，SB-63、SB-113）。getfsstat 和 DiskArbitration 不读盘上的内容，不会弹框
    func refreshVolumes() {
        pendingReads += 1
        let io = self.io
        Task { [weak self] in
            let snapshot = await DiskQueues.shared.runSystem { io.volumes() }
            guard let self else { return }
            self.pendingReads -= 1
            self.adopt(snapshot)
        }
    }

    /// 换上新列出来的卷
    func adopt(_ snapshot: VolumeSnapshot) {
        let mountedBefore = Set(volumes.map(\.mountPoint))
        volumes = snapshot.volumes.filter { $0.kind != .boot }
        if var boot = snapshot.boot {
            if boot.name.isEmpty { boot.name = Self.bootPlaceholder.name }
            bootVolume = boot
        }
        volumesKnown = true
        // 标题栏、提示条里盘的根写卷名（SB-222）
        var names = Dictionary(volumes.map { ($0.mountPoint, $0.name) }, uniquingKeysWith: { a, _ in a })
        if snapshot.boot != nil { names[bootVolume.mountPoint] = bootVolume.name }
        FolderDisplayName.setVolumeNames(names)
        unreachableVolumes.formIntersection(Set(volumes.map(\.mountPoint)))
        // 盘接回来了：它上面那几行“找不到”“连不上”的说明收掉（v0.8.1 BF11）
        for v in volumes where !mountedBefore.contains(v.mountPoint) { clearProblemNotes(inside: VolumeTable.normalized(v.mountPoint)) }
        rebuildRoots()
    }

    // MARK: - 行

    /// 卷还没列过时的启动盘（名字问系统“/”的卷名，启动盘不受保护，不会弹框）
    private static let bootPlaceholder = VolumeInfo(mountPoint: "/", name: FolderDisplayName.bootVolumeName, kind: .boot,
                                                    readOnly: false, ejectable: false)

    /// 两组的行：先“个人收藏”，后“位置”（SB-50、SB-66）。“位置”第一行一直是启动盘，没有推出按钮，不会变淡（SB-248、SB-249）；
    /// 其余的卷按名字排在后面。不再有临时出现的本机磁盘（SB-230），所以启动盘只有这一行
    private func rebuildRoots() {
        var roots: [SidebarRoot] = favorites.map { fav in
            let path = fav.resolvedPath(home: home)
            return SidebarRoot(id: SidebarRootID(kind: .favorite, key: fav.id), path: path, name: fav.displayName(home: home),
                               // 没连上的网络位置用云的图标（画板 517 ⑦）
                               symbol: isUnmountedNetworkFavorite(fav, path: path) ? "cloud" : fav.symbol,
                               dimmed: favoriteDimmed(fav, path: path), hint: connectHint(fav, path: path))
        }
        roots.append(SidebarRoot(id: SidebarRootID(kind: .volume, key: bootVolume.mountPoint),
                                 path: VolumeTable.normalized(bootVolume.mountPoint), name: bootVolume.name, symbol: bootVolume.symbol))
        roots += volumes.map { v in
            SidebarRoot(id: SidebarRootID(kind: .volume, key: v.mountPoint), path: VolumeTable.normalized(v.mountPoint), name: v.name,
                        symbol: v.symbol, dimmed: unreachableVolumes.contains(v.mountPoint),
                        ejectable: v.ejectable && BuildFeature.eject.isBuilt)
        }
        explorer.reconcile(old: list.roots, new: roots)
        list.setRoots(roots)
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

    // MARK: - 当前文件夹和高亮（SB-227、SB-228、SB-235、SB-236）

    /// 打开目录后，把根行、收藏下已知的当前子目录或探查分支中的高亮滚到可见处，不额外读盘。
    func currentFolderDidChange(_ url: URL?) {
        let path = url.map { VolumeTable.normalized($0.standardizedFileURL.path) }
        guard path != list.current else { return }
        if path == nil {
            // 回到欢迎页时，浏览时的悬浮边栏、待打开行和键盘焦点不应延续。
            welcomeVisible = true
            overlayOpen = false
            closeOverlayOnOpen = nil
            leaveKeyboardFocus(openPending: false)
        }
        list.setCurrent(path)
        explorer.didOpen(url)
        bump()
        if list.currentRow != nil || list.currentFavoriteChild != nil || !explorer.levels.isEmpty { revealRevision += 1 }
    }

    /// 把高亮的那一行滚到看得见（路径菜单里“显示边栏”打开边栏时，SB-235）
    func revealCurrentRow() { revealRevision += 1 }

    // MARK: - 打开文件夹的开始和结束（v0.8 第六部分接口 A，技术方案 3.9、10.6）

    /// BrowserModel.open 开始读一个文件夹时调（经 BrowserModel.sidebarOpenBegan）。
    /// 上一次的“正在读取…”撤掉（被这一次顶掉了，SB-237）；是从边栏某一行点开的、文件夹在“位置”列出的卷上，
    /// 0.2 秒还没完就在那一行箭头处显示进度（FT8、SB-246）。启动盘上的不出：那里 0.2 秒还没读完基本只会是系统在问权限，
    /// 说明行多余（SB-245）；卷列表还没读到时也按启动盘处理（SB-247）
    func openBegan(_ url: URL) {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        openToken += 1
        let token = openToken
        clearLoadingNotes()
        let row = rowOpening.flatMap { $0.path == path ? $0 : nil }
        rowOpening = nil
        activeOpen = (path, row, token)
        opensInFlight[path, default: 0] += 1
        guard let row, isOnListedVolume(path) else { return }
        let delay = noteDelay
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.activeOpen?.token == token, self.list.root(row.root) != nil else { return }
            self.list.notes[row] = .loading
            self.bump()
        }
    }

    /// 立即撤掉在途的标记。读盘任务退出时仍由 openEnded 结清次数，不会覆盖随后打开的同一路径。
    func cancelActiveOpen() -> Bool {
        guard let active = activeOpen else { return false }
        activeOpen = nil
        closeOverlayOnOpen = nil
        if let row = active.row, list.notes[row] == .loading {
            list.notes[row] = nil
            bump()
        }
        return true
    }

    /// BrowserModel.open 结束时调一次（成功、读不了、被新的打开顶掉都调，经 BrowserModel.sidebarOpenEnded）。
    /// 从边栏点开的那一行设回平时或对应的说明（SB-232、SB-237、SB-238）；成功时连不上的盘、找不到的收藏恢复（SB-62、SB-112）
    func openEnded(_ url: URL, outcome: SidebarOpenOutcome) {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        let left = (opensInFlight[path] ?? 1) - 1
        opensInFlight[path] = left > 0 ? left : nil
        // 网络盘上读不了：那个盘变淡（不管从哪打开的，SB-110）
        if outcome == .unreachable { markUnreachable(path) }
        // 已经被别的打开顶掉的那一次：说明在 openBegan 里撤过了
        guard let active = activeOpen, active.path == path else { return }
        if outcome == .cancelled {
            // 同一路径还有更新的一次在途：等它的结果
            guard left <= 0 else { return }
            _ = cancelActiveOpen()
            return
        }
        activeOpen = nil
        if let row = active.row { list.notes[row] = nil }
        switch outcome {
        case .opened(let real):
            // 打开时用的是符号链接：点的那一行照样高亮
            if VolumeTable.normalized(real.standardizedFileURL.path) != path, list.isCurrentPath(real.path) { list.addAlias(path) }
            recovered(path)
        case .denied:
            if let row = active.row { list.notes[row] = .denied }
        case .unreachable:
            if let row = active.row { list.notes[row] = .unreachable }
        case .missing:
            // 找不到：只有收藏本身才在边栏里变淡、说明（SB-62）；别的照 0.7 出“无法打开”
            if let row = active.row, row.root.kind == .favorite, list.root(row.root)?.nodeID == row {
                list.notes[row] = .missing
                missingFavorites.insert(row.root.key)
                rebuildRoots()
            }
        case .failed, .cancelled:
            break
        }
        bump()
    }

    /// 打开成功：这个盘连得上了、这个收藏找到了（SB-62、SB-112）；受保护位置里的收藏第一次读成功，这时才建书签
    private func recovered(_ path: String) {
        var rebuild = false
        if let mp = VolumeTable.mountPoint(for: path, in: Array(unreachableVolumes)), unreachableVolumes.remove(mp) != nil {
            clearProblemNotes(inside: VolumeTable.normalized(mp))
            rebuild = true
        }
        for fav in favorites where fav.resolvedPath(home: home) == path {
            if missingFavorites.remove(fav.id) != nil { rebuild = true }
            adoptBookmarkIfNeeded(fav.id, path: path)
        }
        for (id, note) in list.notes where id.path == path && Self.isProblem(note) { list.notes[id] = nil }
        if rebuild { rebuildRoots() }
    }

    private static func isProblem(_ note: SidebarNote) -> Bool { note == .missing || note == .unreachable }

    /// 这个位置里面的行：“找不到”“连不上”的说明收掉
    private func clearProblemNotes(inside mountPoint: String) {
        for (id, note) in list.notes where Self.isProblem(note) && SidebarList.isInside(id.path, mountPoint) { list.notes[id] = nil }
    }

    /// 网络盘上的这个位置连不上：这个盘的行变淡（SB-110）
    private func markUnreachable(_ path: String) {
        guard let v = volumes.first(where: { SidebarList.isInside(path, VolumeTable.normalized($0.mountPoint)) }), v.isNetwork,
              unreachableVolumes.insert(v.mountPoint).inserted else { return }
        rebuildRoots()
    }

    /// 这个路径在“位置”列出的卷上（外接盘、存储卡、网络盘、磁盘映像；不含启动盘，SB-245、SB-246）
    private func isOnListedVolume(_ path: String) -> Bool {
        volumes.contains { SidebarList.isInside(path, VolumeTable.normalized($0.mountPoint)) }
    }

    private func clearLoadingNotes() {
        let loading = list.notes.filter { $0.value == .loading }.map(\.key)
        guard !loading.isEmpty else { return }
        for id in loading { list.notes[id] = nil }
        bump()
    }

    /// 一层边栏不读任何层，不知道有没有子文件夹（第 0 步留的接口，甲删掉空卡片的这一处用法后可以一起删）
    var currentFolderHasSubfolders: Bool? { nil }

    nonisolated static func childPath(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }

    // MARK: - 点一下就打开（做法 A9，SB-80 至 SB-89、SB-231）

    /// 点了一行。焦点不进边栏（SB-82）；双击也只打开一次（第二下点的是当前文件夹，什么都不发生，SB-85）
    func click(_ id: NodeID) { activate(id, closeOverlay: true) }

    /// 只有单击或明确确认才会打开。浮出时成功打开后再收回。
    private func activate(_ id: NodeID, closeOverlay: Bool) {
        // 从查找或最近打开探查时没有收藏根。只允许仍在屏幕列表中的临时行响应延迟打开。
        let root = list.root(id.root)
        guard root?.nodeID == id || keyboardRows.contains(where: { $0.nodeID == id }) else { return }
        // FR1-08：编辑中先提出请求，连离线收藏的重新连接也要等确认后再做。
        if navigationOnly() {
            guard switchBlocked?() != true else { return }
            openFolder?(URL(fileURLWithPath: id.path, isDirectory: true))
            return
        }
        // 点当前已经打开的那一行：什么都不发生（SB-84、SB-231）
        if list.isCurrentPath(id.path) { return }
        // 变淡的收藏、所在的盘没接上：不碰盘，下面说明；收藏里没连上的网络位置交给系统去连（SB-62、SB-146、SB-150）
        if root?.dimmed == true, id.root.kind == .favorite, volumesKnown, id.path.hasPrefix("/Volumes/"),
           VolumeTable.mountPoint(for: id.path, in: volumes.map(\.mountPoint)) == nil {
            let fav = favorites.first { $0.id == id.root.key }
            if BuildFeature.reconnect.isBuilt, let fav, let server = fav.server {
                reconnect(id, favorite: fav, server: server)
            } else {
                list.notes[id] = fav?.server != nil ? .unreachable : .missing
                bump()
            }
            return
        }
        // 其余（包括变淡的连不上的网络盘、找不到的收藏）：再打开一次，在后台重试（SB-238、SB-62）
        if switchBlocked?() == true { return }
        closeOverlayOnOpen = closeOverlay && overlayOpen ? id.path : nil
        rowOpening = id
        openFolder?(URL(fileURLWithPath: id.path, isDirectory: true))
        // openFolder 同步走到 open → openBegan 认领；没走到（批量进行中 open 直接返回）就作废
        rowOpening = nil
    }

    // MARK: - 收藏里的网络位置重新连接（FT24，做法 A8，SB-145 至 SB-149、SB-239）

    /// 交给系统去连（需要时系统弹登录框），期间这一行下面显示“正在读取…”（SB-146）。
    /// 连上：按新的挂载点重算路径，恢复、打开，盘同时出现在“位置”里（SB-239）；取消或连不上：保持变淡，显示 SB-T15（SB-148）
    private func reconnect(_ id: NodeID, favorite fav: SidebarFavorite, server: String) {
        guard connecting.insert(fav.id).inserted else { return }
        list.notes[id] = .loading
        bump()
        pendingReads += 1
        let io = self.io
        let known = volumes.first { VolumeTable.sameServer($0.server, server) }?.mountPoint
        Log.app.info("重新连接网络位置 \(fav.displayName(home: self.home), privacy: .public)")
        Task { [weak self] in
            // 这个共享已经用别的名字挂着（例如用户在访达里连过）：不再去连，直接用它
            let outcome: MountOutcome = if let known { .mounted(known) } else { await io.mountServer(server) }
            let snapshot: VolumeSnapshot? = if case .mounted = outcome { await DiskQueues.shared.runSystem { io.volumes() } } else { nil }
            self?.reconnected(id, favoriteID: fav.id, outcome, snapshot: snapshot)
        }
    }

    private func reconnected(_ id: NodeID, favoriteID: String, _ outcome: MountOutcome, snapshot: VolumeSnapshot?) {
        pendingReads -= 1
        connecting.remove(favoriteID)
        guard case .mounted(let mountPoint) = outcome, let i = favorites.firstIndex(where: { $0.id == favoriteID }) else {
            if case .failed(let code) = outcome { Log.app.info("重新连接没连上：\(code)") }
            // 取消或连不上（SB-148）：保持变淡，下面说明连不上
            if list.root(id.root) != nil { list.notes[id] = .unreachable }
            bump()
            return
        }
        // 挂成了别的名字也找得到（SB-147）
        let path = VolumeTable.remap(favorites[i].path, toMountPoint: mountPoint)
        if favorites[i].path != path {
            favorites[i].path = path
            store.saveFavorites(favorites)
        }
        list.notes[id] = nil
        missingFavorites.remove(favoriteID)
        if let snapshot { adopt(snapshot) } else { rebuildRoots() }
        // 恢复正常、打开（和点一下普通的文件夹一样）
        activate(NodeID(root: id.root, path: path), closeOverlay: false)
    }

    // MARK: - 个人收藏（做法 A15，SB-51 至 SB-62）

    /// 这个文件夹已经在“个人收藏”里
    func isFavorite(_ path: String) -> Bool {
        let p = VolumeTable.normalized(path)
        return favorites.contains { $0.resolvedPath(home: home) == p }
    }

    /// 从访达、边栏别处、图标视图的文件夹格子拖来的这些能不能加进收藏（SB-54 至 SB-57、GF-85）：至少一个是文件夹（不是包）、
    /// 还不在收藏里。只看路径文字，不碰盘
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

    /// 加进收藏（SB-54、SB-55、SB-57、SB-189、GF-78、GF-80）：按顺序加在 index 处（nil = 最后），已经在收藏里的跳过。返回加了几项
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
        // 加进来的正好是当前文件夹：这一行高亮（GF-88）
        if list.currentRow.map({ $0.root.kind == .favorite }) == true { revealRevision += 1 }
        // 不在受保护位置里的当场在后台建书签；受保护的等第一次读成功后再建（建书签要碰那个文件夹，会弹框）
        for fav in new where !ProtectedLocations.isProtected(fav.path, home: home, volumes: volumes) {
            makeBookmark(for: fav.id, path: fav.path)
        }
        return new.count
    }

    /// 从“个人收藏”中移除（SB-58、GF-79）：不确认、不能撤销，磁盘上什么都不动；默认四项也能移除
    func removeFavorite(path: String) {
        let p = VolumeTable.normalized(path)
        let before = favorites.count
        favorites.removeAll { $0.resolvedPath(home: home) == p }
        guard favorites.count != before else { return }
        store.saveFavorites(favorites)
        rebuildRoots()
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

    /// 启动时、刷新时检查自己加的收藏（SB-61、SB-62）：只查不在受保护位置里的；受保护的（桌面、文稿、下载里，外接盘、网络盘上）不查，点了再说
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
        let row = NodeID(root: SidebarRootID(kind: .favorite, key: id), path: favorites[i].resolvedPath(home: home))
        if let path {
            missingFavorites.remove(id)
            if list.notes[row] == .missing { list.notes[row] = nil }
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

    // MARK: - 键盘（做法 A11，SB-233）

    private var keyboardRows: [SidebarRow] {
        // 即使没有主动探查，收藏下也可能插入了当前子目录。
        return explorer.outlineRows(in: list).filter(\.isKeyboardSelectable)
    }

    /// ⇥ / ⇧⇥ 进入边栏：选中行落在高亮的那一行，没有高亮的行时落在第一行（SB-233）
    func enterKeyboardFocus() {
        let rows = keyboardRows
        keyboardSelection = rows.first(where: \.isCurrent)?.nodeID ?? rows.first?.nodeID
        keyboardFocus = true
    }

    /// 方向键只移动焦点。回车才走打开流程，Tab 和 Esc 不会打开刚经过的目录。
    func leaveKeyboardFocus(openPending _: Bool) {
        keyboardFocus = false
        keyboardSelection = nil
    }

    func confirmKeyboardSelection() {
        let id = keyboardSelection
        leaveKeyboardFocus(openPending: false)
        guard let id, keyboardRows.contains(where: { $0.nodeID == id }) else { return }
        if list.isCurrentPath(id.path) {
            if overlayOpen { closeOverlayNow?() }
        } else {
            activate(id, closeOverlay: true)
        }
    }

    func moveKeyboardSelection(down: Bool) {
        let ids = keyboardRows.compactMap(\.nodeID)
        guard !ids.isEmpty else { return }
        let next: Int
        if let selected = keyboardSelection, let index = ids.firstIndex(of: selected) {
            next = down ? index + 1 : index - 1
            guard ids.indices.contains(next) else { return }
        } else {
            next = down ? 0 : ids.count - 1
        }
        keyboardSelection = ids[next]
    }

    /// → 展开或进入首个子项，← 收起或退到可见父项。焦点不跨到别的收藏。
    func navigateBranch(right: Bool, using io: FolderNavIO) {
        let rows = keyboardRows
        guard let id = keyboardSelection, let index = rows.firstIndex(where: { $0.nodeID == id }) else { return }
        let row = rows[index]
        if right {
            guard !row.dimmed && !row.leaf && !explorer.isChecking(id.path) else { return }
            if !row.expanded || row.failure != nil {
                guard switchBlocked?() != true else { return }
                explorer.expand(URL(fileURLWithPath: id.path, isDirectory: true), root: id.root, using: io)
            } else if rows.indices.contains(index + 1), rows[index + 1].depth > row.depth {
                keyboardSelection = rows[index + 1].nodeID
            }
        } else if row.expanded {
            collapseBranch(id)
        } else if let parent = rows[..<index].last(where: { $0.depth < row.depth && $0.nodeID?.root == id.root }) {
            keyboardSelection = parent.nodeID
        }
    }

    func collapseBranch(_ id: NodeID) {
        if list.root(id.root)?.nodeID == id, list.currentFavoriteChild?.root == id.root {
            explorer.folded = list.currentFavoriteChild
        }
        explorer.collapse(id)
    }

    /// 只在已经点开并读成功的同一权限范围内探测。收藏根、未授权位置和网络卷保留手动入口。
    func checkDisclosure(_ row: SidebarRow, visible: @escaping @MainActor () -> Bool,
                         probe: @escaping @Sendable (URL) -> Bool? = { FolderIO.containsSubfolder($0) }) -> Bool {
        guard case .folder(let id) = row.kind, row.depth > 0, !row.expanded, !row.leaf,
              !row.dimmed, !row.reading, row.failure == nil, list.note(id) == nil else { return false }
        let parent = (id.path as NSString).deletingLastPathComponent
        let scope = ProtectedLocations.protection(of: id.path, home: home, volumes: volumes)
        guard scope != .network, scope != .appData, scope != .cloud,
              scope == ProtectedLocations.protection(of: parent, home: home, volumes: volumes) else { return false }
        return explorer.checkDisclosure(id, parent: parent, visible: visible, probe: probe)
    }

    // MARK: - 右键菜单用的已知状态（做法 A12）

    /// 一个文件夹已经知道的状态（SB-166、SB-168、SB-170、FV-95）。只看路径文字、行下的说明和卷表，不碰盘。
    /// writable：调用方知道的（当前文件夹读过能不能写）；不知道传 nil
    func facts(for id: NodeID, writable: Bool? = nil) -> SidebarFolderFacts {
        let path = id.path
        let volume = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)).flatMap { mp in volumes.first { $0.mountPoint == mp } }
        let note = list.notes[id]
        // 在 /Volumes/ 下面、卷表里没有：盘没接上（收藏里的网络位置算连不上，别的算找不到）
        let unmounted = volumesKnown && volume == nil && path.hasPrefix("/Volumes/")
        let networkFavorite = id.root.kind == .favorite && favorites.first(where: { $0.id == id.root.key })?.server != nil
        let missingFavorite = id.root.kind == .favorite && missingFavorites.contains(id.root.key)
        let unreachable = note == .unreachable || (volume.map { unreachableVolumes.contains($0.mountPoint) } ?? false)
            || (unmounted && networkFavorite)
        let missing = note == .missing || missingFavorite || (unmounted && !networkFavorite)
        let readOnly = volume?.readOnly ?? false
        return SidebarFolderFacts(url: URL(fileURLWithPath: path, isDirectory: true), volumeReadOnly: readOnly,
                                  writable: readOnly ? false : writable, unreachable: unreachable, denied: note == .denied, missing: missing)
    }

    /// 不是边栏的行（图标视图的文件夹格子，接口 C）：只按卷表知道的（只读、连不上），能不能写不知道（技术方案 3.8）
    func facts(forFolder url: URL) -> SidebarFolderFacts {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        let volume = VolumeTable.mountPoint(for: path, in: volumes.map(\.mountPoint)).flatMap { mp in volumes.first { $0.mountPoint == mp } }
        let readOnly = volume?.readOnly ?? false
        return SidebarFolderFacts(url: URL(fileURLWithPath: path, isDirectory: true), volumeReadOnly: readOnly, writable: readOnly ? false : nil,
                                  unreachable: volume.map { unreachableVolumes.contains($0.mountPoint) } ?? false, denied: false, missing: false)
    }

    /// 这一行是不是“位置”里一个盘（右键菜单的“推出”，SB-167）。启动盘那一行也算，但它不在 volumes 里、不可推出，
    /// 所以没有“推出”（SB-252）
    func isVolumeRow(_ id: NodeID) -> Bool { id.root.kind == .volume && list.root(id.root)?.path == id.path }

    // MARK: - 拖到边栏（做法 A14，FT19、FT20，SB-241）

    /// 一览的照片能不能放到这一行上（DR-04 至 DR-06、DR-11、SB-185）。只用已经知道的，拖动途中一次都不碰盘（PRD 第 8 节）：
    /// 当前文件夹自己、只读的盘和上面的文件夹、知道不能写的、连不上 / 找不到 / 没有权限的、变淡的、
    /// 这个版本的一览还没成功读过的受保护位置不接；能不能写还不知道的先接（DR-06）。停多久都不展开（SB-241）
    func acceptsPhotoDrop(_ id: NodeID) -> Bool {
        guard !navigationOnly(), BuildFeature.dragToSidebar.isBuilt, let root = list.root(id.root) else { return false }
        if list.isCurrentPath(id.path) || root.dimmed { return false }
        let f = facts(for: id)
        if f.volumeReadOnly || f.writable == false || f.unreachable || f.missing || f.denied { return false }
        return grantedForDrag(id.path)
    }

    /// 拖动途中能不能碰这个位置（放下，DR-05、DR-11）：不受保护的能；受保护的要这个版本的一览读成功过这一类
    func grantedForDrag(_ path: String) -> Bool {
        guard let kind = ProtectedLocations.protection(of: path, home: home, volumes: volumes) else { return true }
        return grants.contains(kind)
    }

    /// 判断“同一个盘”用的挂载点：“位置”里的盘加上启动盘（个人文件夹在启动盘上）。纯字符串，不碰盘（DR-07）
    var dropMountPoints: [String] { volumes.map(\.mountPoint) + [bootVolume.mountPoint] }

    /// 松手后把照片交给看图区（BrowserModel 接上：dropPhotos(paths, to:, mode:)）
    @ObservationIgnored var dropPhotos: ((_ paths: [String], _ folder: URL, _ mode: BatchTransfer.Mode) -> Void)?

    /// 右边成功读出了一个文件夹（BrowserModel.apply，读不了只显示一个文件的不算）：它在受保护位置里的，记下这一类读成功过
    /// （DR-05：只认这个版本的一览亲手读成功过的）
    func folderRead(_ url: URL) {
        guard let kind = ProtectedLocations.protection(of: VolumeTable.normalized(url.standardizedFileURL.path), home: home, volumes: volumes)
        else { return }
        if grants.record(kind) { store.saveGrants(grants) }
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

    // MARK: - 刷新（SB-240）

    /// 重新列卷、检查收藏在不在、看连不上的网络盘回来了没有（只看盘的根在不在）。
    /// 文件夹里面只重读已经展开、读过的那几层（SB-117），没读过的不碰
    func refresh(using nav: FolderNavIO = .live) {
        explorer.invalidateLeaves()
        explorer.reload(using: nav)
        refreshVolumes()
        checkFavorites()
        for mountPoint in unreachableVolumes {
            let io = self.io
            pendingReads += 1
            Task { [weak self] in
                let back = await DiskQueues.shared.run(for: URL(fileURLWithPath: mountPoint, isDirectory: true), priority: .utility) {
                    io.folderExists(mountPoint)
                }
                guard let self else { return }
                self.pendingReads -= 1
                guard back, self.unreachableVolumes.remove(mountPoint) != nil else { return }
                for (id, note) in self.list.notes where note == .unreachable
                    && SidebarList.isInside(id.path, VolumeTable.normalized(mountPoint)) { self.list.notes[id] = nil }
                self.rebuildRoots()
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

    private func bump() { revision &+= 1 }
}

/// VA3-20：每个已展开目录独立读取。按根和路径区分同名位置，收起只取消该分支。
@MainActor
@Observable
final class SidebarExplorer {
    struct Level {
        let id: NodeID
        var content: ListOutcome?
        var showProgress = false
        var url: URL { URL(fileURLWithPath: id.path, isDirectory: true) }
    }

    /// 正在看的文件夹那一行现在在哪：看得见、滚到上面或下面去了、目录树里没有（上级收起等）
    enum CurrentPlace: Equatable {
        case visible, above, below, missing

        static func of(row: ClosedRange<CGFloat>?, visible: ClosedRange<CGFloat>) -> Self {
            guard let row else { return .missing }
            let middle = (row.lowerBound + row.upperBound) / 2
            return middle < visible.lowerBound ? .above : middle > visible.upperBound ? .below : .visible
        }
    }

    var query = ""
    var recent = false
    var editing = false
    var currentPlace = CurrentPlace.visible
    private(set) var treeRevision = 0
    private(set) var revealNode: NodeID?
    private(set) var revealRevision = 0
    /// 顺序用于 Esc 和路径条，列表顺序始终由真实父子关系决定。
    private var order: [NodeID] = []
    private var branches: [NodeID: Level] = [:]
    private var leaves = Set<String>()
    @ObservationIgnored private var checked = Set<String>()
    @ObservationIgnored private var checks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var updateChecks: Task<Void, Never>?
    private var temporary: NodeID?
    var folded: NodeID? { didSet { if folded != oldValue { treeRevision &+= 1 } } }
    @ObservationIgnored private var loading: [NodeID: Task<Void, Never>] = [:]
    @ObservationIgnored private var reloads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var edits = 0

    var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var showingOverlay: Bool { searching || recent }
    var active: NodeID? { order.last }
    var levels: [Level] {
        guard let active else { return [] }
        return order.compactMap { item in
            guard item.root == active.root, SidebarList.isInside(active.path, item.path) else { return nil }
            return branches[item]
        }
    }

    func dismissOverlay() {
        query = ""
        recent = false
        editing = false
    }

    func isLeaf(_ path: String) -> Bool { leaves.contains(path) }
    func isChecking(_ path: String) -> Bool { checks[path] != nil }

    /// 仅对已经显示的子行发请求，滚动经过的行不碰盘。未完成时暂不显示可点的箭头。
    fileprivate func checkDisclosure(_ id: NodeID, parent: String, visible: @escaping @MainActor () -> Bool,
                                     probe: @escaping @Sendable (URL) -> Bool?) -> Bool {
        let path = id.path
        guard case .listed = branches[NodeID(root: id.root, path: parent)]?.content,
              branches[id] == nil, !leaves.contains(path), !checked.contains(path) else { return false }
        if isChecking(path) { return true }
        checks[path] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            guard visible() else { self?.checks[path] = nil; return }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let result = await DiskQueues.shared.run(for: url, priority: .utility) { probe(url) }
            guard !Task.isCancelled, let self else { return }
            self.checks[path] = nil
            self.checked.insert(path)
            if result == false { self.leaves.insert(path) }
            // 多行同时读完只重绘一次，避免重复构造整个目录树。
            if self.updateChecks == nil {
                self.updateChecks = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(25))
                    self?.updateChecks = nil
                    self?.treeRevision &+= 1
                }
            }
        }
        return true
    }

    private func cancelChecks(under parent: String) {
        for path in checks.keys where SidebarList.isInside(path, parent) {
            checks.removeValue(forKey: path)?.cancel()
        }
    }

    /// 直接复用主区的成功扫描；读不了目录而只打开单个文件时不得推断为叶节点。
    func recordSubfolders(in folder: URL, entries: [Subfolder], roots: [SidebarRoot]) {
        let path = folder.standardizedFileURL.path
        let pending = checks.removeValue(forKey: path)
        pending?.cancel()
        checked.insert(path)
        let wasLeaf = leaves.contains(path)
        if entries.isEmpty { leaves.insert(path) } else { leaves.remove(path) }
        // 直接打开收藏下的子目录再展开它时，父行只借用已知路径，还没有自己的 Level。
        // 主区读到父目录后补齐同级。插到子分支之前，保留当前探查位置和 Esc 的收起次序。
        for root in roots where root.path == path && !root.dimmed && branches[root.nodeID] == nil {
            guard let first = order.firstIndex(where: { isDirectChild($0, of: root.nodeID) }) else { continue }
            order.insert(root.nodeID, at: first)
            branches[root.nodeID] = Level(id: root.nodeID)
        }
        for id in order where id.path == path {
            if entries.isEmpty { collapse(id); continue }
            guard branches[id]?.content != .listed(entries) else { continue }
            // 同一目录较早发起的探查可能还没返回，不能再覆盖成功扫描或把它变回错误行。
            loading.removeValue(forKey: id)?.cancel()
            let expanded = order.filter { isDirectChild($0, of: id) }
            if !expanded.isEmpty {
                let children = Set(entries.map { VolumeTable.normalized($0.url.standardizedFileURL.path) })
                for child in expanded where !children.contains(child.path) { collapse(child) }
            }
            branches[id] = Level(id: id, content: .listed(entries))
            treeRevision &+= 1
        }
        if pending != nil || wasLeaf != entries.isEmpty { treeRevision &+= 1 }
    }

    private func isDirectChild(_ child: NodeID, of parent: NodeID) -> Bool {
        child.root == parent.root && child != parent &&
            (child.path as NSString).deletingLastPathComponent == parent.path
    }

    func locate(in list: SidebarList) {
        folded = nil
        guard let current = list.current, !outlineRows(in: list).contains(where: \.isCurrent) else { return }
        if let temporary { collapse(temporary) }
        temporary = NodeID(root: SidebarRootID(kind: .favorite, key: "preview:" + current), path: current)
        treeRevision &+= 1
    }

    func expand(_ url: URL, root: SidebarRootID? = nil, using io: FolderNavIO) {
        let path = VolumeTable.normalized(url.standardizedFileURL.path)
        let parent = (path as NSString).deletingLastPathComponent
        let source = root ?? order.last(where: { $0.path == parent || $0.path == path })?.root
        let id = NodeID(root: source ?? SidebarRootID(kind: .favorite, key: "preview:" + path), path: path)
        dismissOverlay()
        if source == nil {
            if let temporary { collapse(temporary) }
            temporary = id
        }
        if folded?.root == id.root { folded = nil }
        checks.removeValue(forKey: path)?.cancel()
        leaves.remove(path)
        if branches[id] != nil { collapse(id) }
        order.append(id)
        branches[id] = Level(id: id)
        revealNode = id
        revealRevision &+= 1
        treeRevision &+= 1
        loading[id] = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let progress = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, self.branches[id]?.content == nil,
                      self.loading[id] != nil else { return }
                self.branches[id]?.showProgress = true
                self.treeRevision &+= 1
            }
            defer { progress.cancel() }
            let children = await DiskQueues.shared.run(for: url) { io.listSubfolders(url) }
            guard !Task.isCancelled, let self, self.branches[id] != nil else { return }
            self.loading[id] = nil
            if case .listed(let entries) = children, entries.isEmpty {
                self.leaves.insert(path)
                self.collapse(id)
            } else {
                if case .listed = children { self.checked.insert(path) }
                self.branches[id]?.showProgress = false
                self.branches[id]?.content = children
                if self.revealNode == id { self.revealRevision &+= 1 }
                self.treeRevision &+= 1
            }
        }
    }

    /// 仅移除指定分支，不动兄弟目录的缓存和在途读取。
    func collapse(_ id: NodeID) {
        cancelChecks(under: id.path)
        let removed = order.filter { $0.root == id.root && SidebarList.isInside($0.path, id.path) }
        for key in removed {
            loading.removeValue(forKey: key)?.cancel()
            branches[key] = nil
        }
        order.removeAll { branches[$0] == nil }
        if let revealNode, removed.contains(revealNode) { self.revealNode = nil }
        if !removed.isEmpty { treeRevision &+= 1 }
    }

    func collapse() {
        checks.values.forEach { $0.cancel() }
        checks.removeAll()
        loading.values.forEach { $0.cancel() }
        loading.removeAll()
        branches.removeAll()
        order.removeAll()
        temporary = nil
        revealNode = nil
        dismissOverlay()
        treeRevision &+= 1
    }

    func didOpen(_ url: URL?) {
        folded = nil
        revealNode = nil
        dismissOverlay()
        guard let path = url?.standardizedFileURL.path else { collapse(); return }
        if let temporary, !SidebarList.isInside(path, temporary.path) {
            collapse(temporary)
            self.temporary = nil
            treeRevision &+= 1
        }
    }

    /// 收藏被移除、根目录改名、卷卸载时，过期结果不得变成临时目录。
    func reconcile(old: [SidebarRoot], new: [SidebarRoot]) {
        for root in old where !new.contains(where: { $0.nodeID == root.nodeID && !$0.dimmed }) {
            collapse(root.nodeID)
            leaves = leaves.filter { !SidebarList.isInside($0, root.path) }
            checked = checked.filter { !SidebarList.isInside($0, root.path) }
        }
    }

    func invalidateLeaves() {
        guard !leaves.isEmpty || !checked.isEmpty || !checks.isEmpty else { return }
        checks.values.forEach { $0.cancel() }
        checks.removeAll()
        checked.removeAll()
        leaves.removeAll()
        treeRevision &+= 1
    }

    /// ⌘R：已展开、读过的目录各重读一遍。别处改名、新建、删掉的跟着变，展开着的保持展开；这次读不出来就先留着原样
    func reload(using io: FolderNavIO) {
        let paths = Set(order.filter { branches[$0]?.content != nil && loading[$0] == nil }.map(\.path))
        for path in paths {
            reloads[path]?.cancel()
            let started = edits
            reloads[path] = Task { [weak self] in
                let url = URL(fileURLWithPath: path, isDirectory: true)
                let children = await DiskQueues.shared.run(for: url) { io.listSubfolders(url) }
                guard !Task.isCancelled, let self else { return }
                self.reloads[path] = nil
                // 读的时候又在一览里新建、撤销了文件夹：这份已经旧了
                guard case .listed(let entries) = children, self.edits == started else { return }
                self.recordSubfolders(in: url, entries: entries, roots: [])
            }
        }
    }

    /// 在应用里新建或撤销的目录更新已展开父项，不额外访问磁盘。
    func folderChanged(_ url: URL, created: Bool) {
        edits += 1
        let path = url.standardizedFileURL.path
        let parent = (path as NSString).deletingLastPathComponent
        checks.removeValue(forKey: parent)?.cancel()
        checked.remove(parent)
        leaves.remove(parent)
        if !created {
            cancelChecks(under: path)
            checked = checked.filter { !SidebarList.isInside($0, path) }
            leaves = leaves.filter { !SidebarList.isInside($0, path) }
            for id in order where id.path == path { collapse(id) }
        }
        for id in order where id.path == parent {
            guard case .listed(var entries) = branches[id]?.content else { collapse(id); continue }
            entries.removeAll { $0.url.path == path }
            if created { entries.append(Subfolder(url: url, fileID: nil)) }
            if entries.isEmpty {
                leaves.insert(parent)
                collapse(id)
            } else {
                branches[id]?.content = .listed(FolderIO.sortSubfolders(entries))
            }
        }
        treeRevision &+= 1
    }

    func escape() -> Bool {
        if !query.isEmpty || editing { query = ""; editing = false; return true }
        if recent { recent = false; return true }
        if let active {
            collapse(active)
            revealNode = active
            revealRevision &+= 1
            if temporary == active { temporary = nil }
            return true
        }
        if temporary != nil { temporary = nil; treeRevision &+= 1; return true }
        return false
    }

    /// 搜索来源严格限于已有目录。通过规范化路径去重，同名不同路径仍独立显示。
    func results(roots: [SidebarRoot], visits: [RecentFolder], current: URL?, children: [Subfolder]) -> [URL] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var seen = Set<String>()
        var matches: [URL] = []
        func consider(_ url: URL, name: String? = nil) {
            let path = VolumeTable.normalized(url.standardizedFileURL.path)
            guard seen.insert(path).inserted else { return }
            if path.localizedCaseInsensitiveContains(text)
                || (path as NSString).abbreviatingWithTildeInPath.localizedCaseInsensitiveContains(text)
                || (name ?? FolderDisplayName.name(of: url)).localizedCaseInsensitiveContains(text) {
                matches.append(url)
            }
        }
        for root in roots { consider(URL(fileURLWithPath: root.path, isDirectory: true), name: root.name) }
        for recent in visits { consider(recent.url) }
        if let current { consider(current) }
        for child in children { consider(child.url) }
        for id in order {
            guard let level = branches[id] else { continue }
            consider(level.url)
            if case .listed(let children) = level.content {
                for child in children { consider(child.url) }
            }
        }
        return matches
    }
}

extension SidebarExplorer {
    /// 祖先、同级和子级原位排列。当前目录有多个别名时先高亮收藏根，再考虑展开的子项。
    func outlineRows(in list: SidebarList) -> [SidebarRow] {
        let favorite = list.currentFavoriteChild
        var rows: [SidebarRow] = []
        var highlighted = list.currentRow != nil

        func append(_ source: SidebarRow) {
            if case .note(_, .loading) = source.kind { return }
            guard case .folder(let id) = source.kind else { rows.append(source); return }
            var row = source
            let branch = branches[id]
            let child = row.depth == 0 ? favorite : nil
            // 直接在收藏下展示的当前子项没有读取过父目录。继续深入后仍需保留这个真实祖先。
            var known: [NodeID] = []
            if row.depth == 0, branch == nil {
                known = order.filter { isDirectChild($0, of: id) }
                if let child, child.root == id.root, child != folded, !known.contains(child) { known.append(child) }
            }
            row.expanded = branch != nil || !known.isEmpty
            row.leaf = leaves.contains(id.path) && !row.expanded
            row.reading = branch?.showProgress == true || list.note(id) == .loading
            if case .failed(let reason) = branch?.content {
                row.failure = reason == .denied ? .denied : .unreachable
            }
            if !highlighted, list.isCurrentPath(id.path) {
                row.isCurrent = true
                highlighted = true
            }
            rows.append(row)
            if row.depth > 0, let note = list.note(id), note != .loading {
                rows.append(SidebarRow(kind: .note(id, note), depth: row.depth + 1))
            }
            func subfolder(_ url: URL) {
                let child = NodeID(root: id.root, path: url.path)
                append(SidebarRow(kind: .folder(child), name: FolderDisplayName.name(of: url),
                                  symbol: "folder", hint: url.path, depth: row.depth + 1))
            }
            if case .listed(let entries) = branch?.content {
                for entry in entries { subfolder(entry.url) }
            } else {
                for child in known { subfolder(URL(fileURLWithPath: child.path, isDirectory: true)) }
            }
        }

        for row in list.rows() {
            append(row)
            if row.kind == .header(.favorites), let temporary {
                let url = URL(fileURLWithPath: temporary.path, isDirectory: true)
                append(SidebarRow(kind: .folder(temporary), name: FolderDisplayName.name(of: url),
                                  symbol: "folder", hint: url.path, depth: 1))
            }
        }
        return rows
    }
}
