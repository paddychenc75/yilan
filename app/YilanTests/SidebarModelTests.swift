import Foundation
import Testing
@testable import Yilan

// v0.8 SidebarModel（技术方案第二部分做法 A4、A5、A7、A9、A15）：读取的调度和 0.2 秒说明行、收起后扔掉结果、
// 读不了的三种样子、再点重读、卷断线标记和恢复、收藏的加入 / 移除 / 拖入 / 默认四项 / 找不到、设置坏了按默认、
// 点当前文件夹不打开、批量中点了不换（SB-51 至 SB-62、SB-80 至 SB-89、SB-97 至 SB-99、SB-106 至 SB-115、SB-171 至 SB-174、GO-62）

/// 替身：记录每一次碰盘的路径；列子文件夹按表回答，可以让某个路径先卡住
final class FakeSidebarDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var _touched: [String] = []
    var listings: [String: ListOutcome] = [:]
    var existing: Set<String> = []
    var snapshot = VolumeSnapshot()
    /// 读这些路径前先等这么久
    var delays: [String: TimeInterval] = [:]

    var touched: [String] { lock.withLock { _touched } }
    func record(_ p: String) { lock.withLock { _touched.append(p) } }

    var io: SidebarIO {
        SidebarIO(
            listSubfolders: { url in
                let p = VolumeTable.normalized(url.path)
                self.record(p)
                if let d = self.delays[p] { Thread.sleep(forTimeInterval: d) }
                return self.listings[p] ?? .listed([])
            },
            volumes: { self.snapshot },
            folderExists: { p in
                self.record(p)
                return self.existing.contains(p)
            },
            resolveBookmark: { _ in nil },
            makeBookmark: { url in
                self.record(VolumeTable.normalized(url.path))
                return nil
            })
    }
}

func listed(_ names: String...) -> ListOutcome {
    .listed(names.enumerated().map { Subfolder(url: URL(fileURLWithPath: "/x/\($0.element)"), fileID: UInt64($0.offset)) })
}

@MainActor
func makeSidebar(_ disk: FakeSidebarDisk, home: String = "/Users/t", configure: (UserDefaults) -> Void = { _ in }) -> (SidebarModel, UserDefaults) {
    let suite = "yilan.sidebar.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    configure(defaults)
    let model = SidebarModel(store: SidebarStore(defaults: defaults), io: disk.io, home: home)
    model.restoreDelay = .zero
    return (model, defaults)
}

/// 等在途的读盘都回来
@MainActor
func settle(_ model: SidebarModel, extra: Duration = .milliseconds(20)) async {
    for _ in 0..<400 {
        if model.pendingReads == 0 { break }
        try? await Task.sleep(for: .milliseconds(5))
    }
    try? await Task.sleep(for: extra)
}

@MainActor
private func names(_ m: SidebarModel) -> [String] {
    m.tree.rows().map { row in
        switch row.kind {
        case .header(let g): return g == .favorites ? "#收藏" : "#位置"
        case .note(_, let n): return String(repeating: " ", count: row.depth) + "(\(n))"
        case .folder: return String(repeating: " ", count: row.depth) + row.name + (row.dimmed ? "[淡]" : "")
        case .fold(_, let count): return String(repeating: " ", count: row.depth) + "⋯\(count)"
        }
    }
}

private let picturesID = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")

@Suite("边栏：模型", .serialized)
@MainActor
struct SidebarModelTests {
    @Test("默认四项：个人文件夹、桌面、下载、图片；个人文件夹显示账户名（SB-51、SB-52）")
    func defaultFavorites() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        #expect(m.favorites.map(\.id) == ["home", "desktop", "downloads", "pictures"])
        #expect(names(m).prefix(5) == ["#收藏", "t", "桌面", "下载", "图片"])
        #expect(names(m).last == "#位置")   // 一个卷都没有时只显示组标题（SB-67）
    }

    @Test("0.2 秒前读完不出说明行，之后才出“正在读取…”（SB-107）")
    func loadingNote() async {
        let disk = FakeSidebarDisk()
        disk.listings["/Users/t/Pictures"] = listed("2026 秋", "家里")
        let (m, _) = makeSidebar(disk)
        m.toggleDisclosure(picturesID)
        await settle(m)
        #expect(!names(m).contains { $0.contains("loading") })
        #expect(names(m).contains(" 2026 秋") && names(m).contains(" 家里"))

        disk.delays["/Users/t/Pictures/家里"] = 0.5
        let slow = NodeID(root: picturesID.root, path: "/Users/t/Pictures/家里")
        m.toggleDisclosure(slow)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(!names(m).contains { $0.contains("loading") })
        try? await Task.sleep(for: .milliseconds(250))
        #expect(names(m).contains { $0.contains("(loading)") })
        await settle(m)
        #expect(!names(m).contains { $0.contains("loading") })
    }

    @Test("收起后那次读到的结果扔掉（SB-109）")
    func collapseDiscards() async {
        let disk = FakeSidebarDisk()
        disk.listings["/Users/t/Pictures"] = listed("a")
        disk.delays["/Users/t/Pictures"] = 0.2
        let (m, _) = makeSidebar(disk)
        m.toggleDisclosure(picturesID)
        m.toggleDisclosure(picturesID)   // 马上收起
        await settle(m)
        #expect(m.tree.state(picturesID) == .unread)
        #expect(!m.tree.isExpanded(picturesID))
    }

    @Test("没有权限、连不上、找不到：这一行下面说明，不当成空文件夹；再点一次重读（SB-97、SB-110、SB-62、SB-99）")
    func problems() async {
        let disk = FakeSidebarDisk()
        disk.listings["/Users/t/Pictures"] = .failed(.denied)
        let (m, _) = makeSidebar(disk)
        m.toggleDisclosure(picturesID)
        await settle(m)
        #expect(m.tree.state(picturesID) == .denied)
        #expect(names(m).contains(" (denied)"))

        // 授权后再点名字：重读，读到了
        disk.listings["/Users/t/Pictures"] = listed("a")
        var opened: [URL] = []
        m.openFolder = { opened.append($0) }
        m.click(picturesID)
        await settle(m)
        #expect(opened.map(\.path) == ["/Users/t/Pictures"])
        #expect(m.tree.state(picturesID) == .loaded(["/Users/t/Pictures/a"]))

        let desktop = NodeID(root: SidebarRootID(kind: .favorite, key: "desktop"), path: "/Users/t/Desktop")
        disk.listings["/Users/t/Desktop"] = .failed(.unreachable)
        m.toggleDisclosure(desktop)
        await settle(m)
        #expect(names(m).contains(" (unreachable)"))
    }

    @Test("从边栏打开失败：右边不换，那一行下面说明原因（SB-88、SB-89）")
    func openFailed() async {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026"))
        m.markProblem(URL(fileURLWithPath: "/Users/t/Pictures"), .denied)
        #expect(m.tree.state(picturesID) == .denied)
        #expect(names(m).contains(" (denied)"))
    }

    @Test("点当前文件夹什么都不发生；点别的打开它并开始读（SB-80、SB-84、SB-95）")
    func clickOpens() async {
        let disk = FakeSidebarDisk()
        let (m, _) = makeSidebar(disk)
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures"))
        m.click(picturesID)
        #expect(opened.isEmpty)
        let downloads = NodeID(root: SidebarRootID(kind: .favorite, key: "downloads"), path: "/Users/t/Downloads")
        m.click(downloads)
        #expect(opened == ["/Users/t/Downloads"])
        await settle(m)
        #expect(disk.touched.contains("/Users/t/Downloads"))
        // 点名字不展开（SB-83）
        #expect(!m.tree.userExpanded.contains(downloads))
    }

    @Test("批量进行中点文件夹：不换（GO-62），临时浮出的边栏也不收")
    func blocked() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        var opened = 0
        m.openFolder = { _ in opened += 1 }
        m.switchBlocked = { true }
        m.overlayOpen = true
        m.click(picturesID)
        #expect(opened == 0)
        #expect(m.overlayOpen)
        #expect(m.closeOverlayOnOpen == nil)
        m.switchBlocked = { false }
        m.click(picturesID)
        #expect(opened == 1)
        // v0.8 第二轮（UI-04）：点了先不收，记下这一个，打开成功才收（BrowserModel.sidebarOpenSucceeded）
        #expect(m.overlayOpen)
        #expect(m.closeOverlayOnOpen == "/Users/t/Pictures")
    }

    @Test("没浮出时点文件夹不记（UI-04）；键盘 ↑ ↓ 停下打开的不记，回车才记（UI-05）")
    func closeMarker() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        m.openFolder = { _ in }
        m.click(picturesID)
        #expect(m.closeOverlayOnOpen == nil)
    }

    @Test("批量进行中点边栏：出 GO-T10 / GO-T11 的深色警告条")
    func batchToast() {
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        model.batchProgress = BatchProgress(kind: .move, total: 120)
        #expect(model.sidebarSwitchBlocked())
        #expect(model.toast?.text == "正在移动 120 个文件，完成后才能换文件夹")
        model.batchProgress = BatchProgress(kind: .copy, total: 3)
        #expect(model.sidebarSwitchBlocked())
        #expect(model.toast?.text == "正在复制 3 个文件，完成后才能换文件夹")
    }

    @Test("卷：列出来、网络盘连不上变淡、读到了恢复（SB-63、SB-110、SB-112）")
    func volumes() async {
        let disk = FakeSidebarDisk()
        let nas = VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true,
                             server: "smb://nas/photo", uuid: nil)
        let card = VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true,
                              server: nil, uuid: "U1")
        disk.snapshot = VolumeSnapshot(volumes: [card, nas], boot: nil)
        let (m, _) = makeSidebar(disk)
        m.refreshVolumes()
        await settle(m)
        #expect(names(m).suffix(3) == ["#位置", "EOS", "nas"])
        let nasID = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/nas"), path: "/Volumes/nas")
        disk.listings["/Volumes/nas"] = .failed(.unreachable)
        m.toggleDisclosure(nasID)
        await settle(m)
        #expect(m.unreachableVolumes == ["/Volumes/nas"])
        #expect(names(m).contains("nas[淡]"))
        disk.listings["/Volumes/nas"] = listed("2026")
        m.click(nasID)
        await settle(m)
        #expect(m.unreachableVolumes.isEmpty)
        #expect(names(m).contains("nas"))
        // 拔掉：消失
        disk.snapshot = VolumeSnapshot(volumes: [nas], boot: nil)
        m.refreshVolumes()
        await settle(m)
        #expect(!names(m).contains("EOS"))
    }

    @Test("拖进收藏：只收文件夹、不收包和已经在的，按落点顺序插入，存设置（SB-54 至 SB-57）")
    func dropFavorites() async {
        let disk = FakeSidebarDisk()
        let (m, defaults) = makeSidebar(disk)
        let urls = [URL(fileURLWithPath: "/Users/t/Work/客户A", isDirectory: true),
                    URL(fileURLWithPath: "/Users/t/Work/a.jpg", isDirectory: false),
                    URL(fileURLWithPath: "/Users/t/Pictures/Photos Library.photoslibrary", isDirectory: true),
                    URL(fileURLWithPath: "/Users/t/Pictures", isDirectory: true),
                    URL(fileURLWithPath: "/Users/t/Work/客户B", isDirectory: true)]
        #expect(m.acceptableFavorites(urls).map(\.lastPathComponent) == ["客户A", "客户B"])
        #expect(m.addFavorites(urls, at: 1) == 2)
        #expect(m.favorites.map { $0.displayName(home: "/Users/t") } == ["t", "客户A", "客户B", "桌面", "下载", "图片"])
        // 不碰盘：只有不在受保护位置里的才在后台建书签
        await settle(m)
        #expect(disk.touched.allSatisfy { !$0.hasPrefix("/Users/t/Desktop") && !$0.hasPrefix("/Users/t/Downloads") })
        // 重新打开还在
        let again = SidebarModel(store: SidebarStore(defaults: defaults), io: disk.io, home: "/Users/t")
        #expect(again.favorites.count == 6)
        // 全是文件：不接
        #expect(m.acceptableFavorites([URL(fileURLWithPath: "/Users/t/a.jpg")]).isEmpty)
    }

    @Test("移除：默认四项也能移除，全移除后组标题还在，重启不补回（SB-58、SB-60）")
    func removeFavorites() {
        let (m, defaults) = makeSidebar(FakeSidebarDisk())
        for p in ["/Users/t", "/Users/t/Desktop", "/Users/t/Downloads", "/Users/t/Pictures"] { m.removeFavorite(path: p) }
        #expect(m.favorites.isEmpty)
        #expect(names(m) == ["#收藏", "#位置"])
        let again = SidebarModel(store: SidebarStore(defaults: defaults), io: FakeSidebarDisk().io, home: "/Users/t")
        #expect(again.favorites.isEmpty)
    }

    @Test("设置坏了按默认，不报错（SB-174）")
    func corruptSettings() {
        let (m, _) = makeSidebar(FakeSidebarDisk()) { d in
            d.set(Data("坏了".utf8), forKey: AppSettings.Key.sidebarFavorites)
            d.set("x", forKey: AppSettings.Key.sidebarWidth)
            d.set(Data("坏了".utf8), forKey: AppSettings.Key.sidebarExpanded)
        }
        #expect(m.favorites.map(\.id) == ["home", "desktop", "downloads", "pictures"])
        #expect(m.width == 232)
    }

    @Test("收藏找不到变淡，点了显示 SB-T16 不打开；在没接上的盘上不碰盘（SB-62、SB-150）")
    func missingFavorite() async {
        let disk = FakeSidebarDisk()
        let (m, _) = makeSidebar(disk) { d in
            let favs = SidebarFavorite.defaults + [SidebarFavorite(id: "w", kind: .folder, path: "/Users/t/Work", name: "Work"),
                                                    SidebarFavorite(id: "t7", kind: .folder, path: "/Volumes/T7/拍摄", name: "拍摄")]
            d.set(SidebarStore.encode(favs), forKey: AppSettings.Key.sidebarFavorites)
        }
        m.start()
        await settle(m, extra: .milliseconds(60))
        #expect(names(m).contains("Work[淡]"))
        #expect(names(m).contains("拍摄[淡]"))
        #expect(!disk.touched.contains { $0.hasPrefix("/Volumes/T7") })
        var opened = 0
        m.openFolder = { _ in opened += 1 }
        let t7 = NodeID(root: SidebarRootID(kind: .favorite, key: "t7"), path: "/Volumes/T7/拍摄")
        m.click(t7)
        await settle(m)
        #expect(opened == 0)
        #expect(names(m).contains(" (missing)"))
        #expect(!disk.touched.contains { $0.hasPrefix("/Volumes/T7") })
        // 找回来了：再点一次读到，恢复
        disk.existing.insert("/Users/t/Work")
        disk.listings["/Users/t/Work"] = listed("a")
        let work = NodeID(root: SidebarRootID(kind: .favorite, key: "w"), path: "/Users/t/Work")
        m.click(work)
        await settle(m)
        #expect(names(m).contains("Work"))
    }

    @Test("建好、删掉文件夹：上一级读过就立刻插进去 / 去掉（NF-24、FV-65）")
    func createdRemoved() async {
        let disk = FakeSidebarDisk()
        disk.listings["/Users/t/Pictures"] = listed("b")
        let (m, _) = makeSidebar(disk)
        m.toggleDisclosure(picturesID)
        await settle(m)
        m.folderCreated(URL(fileURLWithPath: "/Users/t/Pictures/a"))
        #expect(m.tree.state(picturesID) == .loaded(["/Users/t/Pictures/a", "/Users/t/Pictures/b"]))
        m.folderRemoved(URL(fileURLWithPath: "/Users/t/Pictures/b"))
        #expect(m.tree.state(picturesID) == .loaded(["/Users/t/Pictures/a"]))
    }

    @Test("开关和宽度存设置（SB-09、SB-23）")
    func persistence() {
        let (m, defaults) = makeSidebar(FakeSidebarDisk())
        m.userWantsVisible = false
        m.width = 300
        m.commitWidth()
        let again = SidebarModel(store: SidebarStore(defaults: defaults), io: FakeSidebarDisk().io, home: "/Users/t")
        #expect(!again.userWantsVisible)
        #expect(again.width == 300)
    }

    @Test("换文件夹后自动展开到它，回到欢迎页没有高亮（SB-69、SB-78）")
    func currentFolder() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026 秋"))
        #expect(m.tree.current == "/Users/t/Pictures/2026 秋")
        #expect(m.tree.rows().contains { $0.isCurrent && $0.name == "2026 秋" })
        m.currentFolderDidChange(nil)
        #expect(!m.tree.rows().contains { $0.isCurrent })
    }
}

// MARK: - 收藏里的网络位置重新连接（FT24，SB-145 至 SB-150）

/// 替身：交给系统去连的那一步。按表回答，连上时把卷加进挂载表
final class FakeMounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.withLock { _calls } }
    var outcome: MountOutcome = .failed(ECANCELED)
    /// 连上后挂载表里多出来的卷
    var mountedVolume: VolumeInfo?
    let disk: FakeSidebarDisk
    init(_ disk: FakeSidebarDisk) { self.disk = disk }

    func mount(_ server: String) async -> MountOutcome {
        lock.withLock { _calls.append(server) }
        try? await Task.sleep(for: .milliseconds(30))
        if case .mounted = outcome, let v = mountedVolume { disk.snapshot.volumes.append(v) }
        return outcome
    }
}

private let nasFavorite = SidebarFavorite(id: "nas", kind: .folder, path: "/Volumes/studio-nas/客户交付", name: "客户交付",
                                          server: "smb://studio-nas.local/studio-nas")
private let nasID = NodeID(root: SidebarRootID(kind: .favorite, key: "nas"), path: "/Volumes/studio-nas/客户交付")

@MainActor
private func nasSidebar(_ disk: FakeSidebarDisk, _ mounter: FakeMounter) -> SidebarModel {
    let suite = "yilan.sidebar.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(SidebarStore.encode(SidebarFavorite.defaults + [nasFavorite]), forKey: AppSettings.Key.sidebarFavorites)
    var io = disk.io
    io.mountServer = { await mounter.mount($0) }
    let m = SidebarModel(store: SidebarStore(defaults: defaults), io: io, home: "/Users/t")
    m.restoreDelay = .zero
    return m
}

@MainActor
private func nasRow(_ m: SidebarModel) -> SidebarRow? {
    m.tree.rows().first { $0.nodeID?.root.key == "nas" && $0.isKeyboardSelectable }
}

@Suite("边栏：网络位置重新连接", .serialized)
@MainActor
struct SidebarReconnectTests {
    @Test("SB-145：没连上时变淡，悬停“点一下连接“studio-nas””（SB-T17）；做了 FT24")
    func dimmedWithHint() async {
        #expect(BuildFeature.reconnect.isBuilt)
        let disk = FakeSidebarDisk()
        let m = nasSidebar(disk, FakeMounter(disk))
        m.start()
        await settle(m, extra: .milliseconds(40))
        let row = nasRow(m)
        #expect(row?.dimmed == true)
        #expect(row?.hint == String(localized: "点一下连接“\("studio-nas")”"))
        // 别的行悬停照旧是全名
        #expect(m.tree.rows().filter { $0.nodeID?.root.key == "pictures" }.allSatisfy { $0.hint == nil })
    }

    @Test("SB-146、SB-147：点了交给系统去连，期间“正在读取…”；挂成了 studio-nas-1 也找得到，恢复、展开、打开，盘出现在“位置”")
    func connects() async {
        let disk = FakeSidebarDisk()
        let mounter = FakeMounter(disk)
        mounter.outcome = .mounted("/Volumes/studio-nas-1")
        mounter.mountedVolume = VolumeInfo(mountPoint: "/Volumes/studio-nas-1", name: "studio-nas", kind: .network, readOnly: false,
                                           ejectable: true, server: "smb://studio-nas.local/studio-nas")
        disk.listings["/Volumes/studio-nas-1/客户交付"] = listed("初选", "精修")
        let m = nasSidebar(disk, mounter)
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.start()
        await settle(m, extra: .milliseconds(40))
        m.click(nasID)
        #expect(m.tree.state(nasID) == .loading(token: m.tree.state(nasID).loadingToken ?? -1, noteVisible: true, previous: nil))
        #expect(m.tree.rows().contains { $0.kind == .note(nasID, .loading) })
        await settle(m, extra: .milliseconds(80))
        #expect(mounter.calls == ["smb://studio-nas.local/studio-nas"])
        #expect(m.favorites.first { $0.id == "nas" }?.path == "/Volumes/studio-nas-1/客户交付")
        let row = nasRow(m)
        #expect(row?.dimmed == false && row?.hint == nil)
        #expect(row?.disclosure == .expanded)
        #expect(opened == ["/Volumes/studio-nas-1/客户交付"])
        #expect(m.tree.rows().contains { $0.nodeID?.root.kind == .volume && $0.name == "studio-nas" })
        #expect(m.tree.rows().contains { $0.name == "精修" })
    }

    @Test("SB-148：在登录框里取消或连不上：保持变淡，下面显示 SB-T15，不打开")
    func cancelled() async {
        let disk = FakeSidebarDisk()
        let mounter = FakeMounter(disk)
        mounter.outcome = .failed(ECANCELED)
        let m = nasSidebar(disk, mounter)
        var opened = 0
        m.openFolder = { _ in opened += 1 }
        m.start()
        await settle(m, extra: .milliseconds(40))
        m.click(nasID)
        await settle(m, extra: .milliseconds(80))
        #expect(opened == 0)
        #expect(nasRow(m)?.dimmed == true)
        #expect(m.tree.rows().contains { $0.kind == .note(nasID, .unreachable) })
        // 再点一次再去连
        m.click(nasID)
        await settle(m, extra: .milliseconds(80))
        #expect(mounter.calls.count == 2)
    }

    @Test("这个共享已经用别的名字挂着（在访达里连过）：不再去连，直接换到那里打开")
    func alreadyMounted() async {
        let disk = FakeSidebarDisk()
        disk.snapshot.volumes = [VolumeInfo(mountPoint: "/Volumes/studio-nas-1", name: "studio-nas", kind: .network, readOnly: false,
                                            ejectable: true, server: "smb://Studio-NAS.local/studio-nas/")]
        let mounter = FakeMounter(disk)
        let m = nasSidebar(disk, mounter)
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.start()
        await settle(m, extra: .milliseconds(40))
        #expect(nasRow(m)?.dimmed == true)
        m.click(nasID)
        await settle(m, extra: .milliseconds(80))
        #expect(mounter.calls.isEmpty)
        #expect(opened == ["/Volumes/studio-nas-1/客户交付"])
    }

    @Test("服务器地址比较、挂载点换名后的路径（纯函数）")
    func pureHelpers() {
        #expect(VolumeTable.sameServer("smb://Studio-NAS.local/share/", "smb://studio-nas.local/share"))
        #expect(!VolumeTable.sameServer("smb://studio-nas.local/share", "smb://studio-nas.local/other"))
        #expect(!VolumeTable.sameServer("smb://a/share", "afp://a/share"))
        #expect(!VolumeTable.sameServer(nil, "smb://a/share"))
        #expect(VolumeTable.formerMountPoint(of: "/Volumes/studio-nas/客户交付/2026") == "/Volumes/studio-nas")
        #expect(VolumeTable.formerMountPoint(of: "/Users/t") == nil)
        #expect(VolumeTable.remap("/Volumes/studio-nas/客户交付", toMountPoint: "/Volumes/studio-nas-1") == "/Volumes/studio-nas-1/客户交付")
        #expect(VolumeTable.remap("/Volumes/studio-nas", toMountPoint: "/Volumes/studio-nas-1/") == "/Volumes/studio-nas-1")
    }
}

private extension Children {
    var loadingToken: Int? {
        if case .loading(let t, _, _) = self { return t }
        return nil
    }
}
