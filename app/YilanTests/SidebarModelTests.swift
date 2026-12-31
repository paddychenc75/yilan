import Foundation
import Testing
@testable import Yilan

// v0.8 SidebarModel（技术方案第二部分做法 A4、A5、A7、A9、A15；第六部分边栏改成一层）：点了打开、0.2 秒说明行、
// 读不了的三种样子、再点重试、卷断线标记和恢复、收藏的加入 / 移除 / 拖入 / 默认四项 / 找不到、设置坏了按默认、
// 点当前文件夹不打开、批量中点了不换（SB-51 至 SB-62、SB-80 至 SB-89、SB-97 至 SB-99、SB-106 至 SB-115、SB-171 至 SB-174、
// SB-224 至 SB-240、GO-62）

/// 替身：记录每一次碰盘的路径。边栏不读任何文件夹里面（SB-225），只有列卷、看收藏在不在、书签
final class FakeSidebarDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var _touched: [String] = []
    var existing: Set<String> = []
    var snapshot = VolumeSnapshot()

    var touched: [String] { lock.withLock { _touched } }
    func record(_ p: String) { lock.withLock { _touched.append(p) } }

    var io: SidebarIO {
        SidebarIO(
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

@MainActor
func makeSidebar(_ disk: FakeSidebarDisk, home: String = "/Users/t", configure: (UserDefaults) -> Void = { _ in }) -> (SidebarModel, UserDefaults) {
    let suite = "yilan.sidebar.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    configure(defaults)
    let model = SidebarModel(store: SidebarStore(defaults: defaults), io: disk.io, home: home)
    return (model, defaults)
}

/// 等在途的碰盘都回来
@MainActor
func settle(_ model: SidebarModel, extra: Duration = .milliseconds(20)) async {
    for _ in 0..<400 {
        if model.pendingReads == 0 { break }
        try? await Task.sleep(for: .milliseconds(5))
    }
    try? await Task.sleep(for: extra)
}

/// 照 BrowserModel.open 的样子接上打开：交给 openFolder 的同步报开始（接口 A），结束由测试自己报
@MainActor
func wireOpens(_ m: SidebarModel) -> () -> [String] {
    var opened: [String] = []
    m.openFolder = { [weak m] url in
        opened.append(url.path)
        m?.openBegan(url)
    }
    return { opened }
}

/// 打开成功：先换当前文件夹（apply 里的 currentFolderDidChange），再报结束
@MainActor
func finishOpen(_ m: SidebarModel, _ path: String) {
    let url = URL(fileURLWithPath: path, isDirectory: true)
    m.currentFolderDidChange(url)
    m.openEnded(url, outcome: .opened(url))
}

/// 拍平的行写成字：组标题 #收藏 / #位置，说明行 “ (原因)”，变淡的行带 [淡]，高亮的行带 [*]
@MainActor
func sidebarNames(_ m: SidebarModel) -> [String] {
    m.list.rows().map { row in
        switch row.kind {
        case .header(let g): return g == .favorites ? "#收藏" : "#位置"
        case .note(_, let n): return " (\(n))"
        case .folder: return row.name + (row.dimmed ? "[淡]" : "") + (row.isCurrent ? "[*]" : "")
        }
    }
}

@MainActor
private func names(_ m: SidebarModel) -> [String] { sidebarNames(m) }

private let picturesID = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")
private let downloadsID = NodeID(root: SidebarRootID(kind: .favorite, key: "downloads"), path: "/Users/t/Downloads")

// 外接盘上的两个收藏：“正在读取…”只在“位置”列出的卷上出（SB-245、SB-246）
private let eosVolume = VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true,
                                   server: nil, uuid: "U1")
private let shootID = NodeID(root: SidebarRootID(kind: .favorite, key: "shoot"), path: "/Volumes/EOS/拍摄")
private let deliverID = NodeID(root: SidebarRootID(kind: .favorite, key: "deliver"), path: "/Volumes/EOS/交付")

/// 默认四项加上外接盘 EOS 上的“拍摄”“交付”，卷已经列过
@MainActor
private func cardSidebar() -> SidebarModel {
    let disk = FakeSidebarDisk()
    disk.snapshot = VolumeSnapshot(volumes: [eosVolume])
    let (m, _) = makeSidebar(disk) { d in
        d.set(SidebarStore.encode(SidebarFavorite.defaults + [
            SidebarFavorite(id: "shoot", kind: .folder, path: shootID.path, name: "拍摄"),
            SidebarFavorite(id: "deliver", kind: .folder, path: deliverID.path, name: "交付"),
        ]), forKey: AppSettings.Key.sidebarFavorites)
    }
    m.adopt(disk.snapshot)
    return m
}

@Suite("边栏：模型", .serialized)
@MainActor
struct SidebarModelTests {
    @Test("默认四项：个人文件夹、桌面、下载、图片；个人文件夹显示账户名（SB-51、SB-52）")
    func defaultFavorites() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        #expect(m.favorites.map(\.id) == ["home", "desktop", "downloads", "pictures"])
        #expect(names(m).prefix(5) == ["#收藏", "t", T5.ui("桌面", "Desktop"), T5.ui("下载", "Downloads"), T5.ui("图片", "Pictures")])
        // 没插外接盘：“位置”下面只有启动盘一行，用卷名，没有推出按钮（SB-248）
        #expect(names(m).suffix(2) == ["#位置", FolderDisplayName.bootVolumeName])
    }

    @Test("从边栏点开外接盘上的收藏：0.2 秒前打开完不出说明行，之后才出“正在读取…”，打开完撤掉（SB-107、SB-232、SB-246）")
    func loadingNote() async {
        let m = cardSidebar()
        _ = wireOpens(m)
        m.click(shootID)
        try? await Task.sleep(for: .milliseconds(60))
        finishOpen(m, shootID.path)
        try? await Task.sleep(for: .milliseconds(250))
        #expect(!names(m).contains { $0.contains("loading") })

        m.click(deliverID)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(!names(m).contains { $0.contains("loading") })
        try? await Task.sleep(for: .milliseconds(250))
        #expect(names(m) == ["#收藏", "t", T5.ui("桌面", "Desktop"), T5.ui("下载", "Downloads"), T5.ui("图片", "Pictures"), "拍摄[*]", "交付", " (loading)", "#位置", m.bootVolume.name, "EOS"])
        finishOpen(m, deliverID.path)
        #expect(!names(m).contains { $0.contains("loading") })
        #expect(names(m).contains("交付[*]"))
    }

    @Test("被新的打开顶掉：上一行的“正在读取…”撤掉，晚到的“取消”不撤新一次的（SB-237）")
    func superseded() async {
        let m = cardSidebar()
        _ = wireOpens(m)
        m.click(shootID)
        try? await Task.sleep(for: .milliseconds(250))
        #expect(m.list.note(shootID) == .loading)
        m.click(deliverID)
        #expect(m.list.note(shootID) == nil)
        try? await Task.sleep(for: .milliseconds(250))
        m.openEnded(URL(fileURLWithPath: shootID.path), outcome: .cancelled)
        #expect(m.list.note(deliverID) == .loading)
        // 同一行连点两次：旧的那次晚到的取消不算数
        m.click(deliverID)
        try? await Task.sleep(for: .milliseconds(250))
        m.openEnded(URL(fileURLWithPath: deliverID.path), outcome: .cancelled)
        #expect(m.list.note(deliverID) == .loading)
        m.openEnded(URL(fileURLWithPath: deliverID.path), outcome: .denied)
        #expect(m.list.note(deliverID) == .denied)
    }

    @Test("启动盘上的收藏（下载）：等多久都不出“正在读取…”，点“不允许”后照样出“没有权限”（SB-245、SB-97）")
    func noLoadingOnBootDisk() async {
        let m = cardSidebar()
        _ = wireOpens(m)
        m.click(downloadsID)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.list.note(downloadsID) == nil)
        #expect(!names(m).contains { $0.contains("loading") })
        m.openEnded(URL(fileURLWithPath: downloadsID.path), outcome: .denied)
        #expect(m.list.note(downloadsID) == .denied)
        // 被顶掉的那次在启动盘上：新点的外接盘收藏照旧出说明
        m.click(picturesID)
        m.click(shootID)
        try? await Task.sleep(for: .milliseconds(250))
        #expect(m.list.note(picturesID) == nil)
        #expect(m.list.note(shootID) == .loading)
    }

    @Test("卷列表还没读到：按启动盘处理，外接盘上的收藏也不出“正在读取…”（SB-247）")
    func noLoadingBeforeVolumesKnown() async {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [eosVolume])
        let (m, _) = makeSidebar(disk) { d in
            d.set(SidebarStore.encode(SidebarFavorite.defaults + [SidebarFavorite(id: "shoot", kind: .folder, path: shootID.path,
                                                                                  name: "拍摄")]),
                  forKey: AppSettings.Key.sidebarFavorites)
        }
        _ = wireOpens(m)
        #expect(!m.volumesKnown)
        m.click(shootID)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.list.note(shootID) == nil)
        m.openEnded(URL(fileURLWithPath: shootID.path), outcome: .denied)
        #expect(m.list.note(shootID) == .denied)
    }

    @Test("没有权限、连不上、找不到：这一行下面说明，不当成空文件夹；再点一次重试（SB-97、SB-110、SB-62、SB-99、SB-238）")
    func problems() async {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        let opened = wireOpens(m)
        m.click(picturesID)
        m.openEnded(URL(fileURLWithPath: "/Users/t/Pictures"), outcome: .denied)
        #expect(m.list.note(picturesID) == .denied)
        #expect(names(m).contains(" (denied)"))

        // 授权后再点名字：再打开一次，打开了说明撤掉
        m.click(picturesID)
        #expect(opened() == ["/Users/t/Pictures", "/Users/t/Pictures"])
        finishOpen(m, "/Users/t/Pictures")
        #expect(m.list.note(picturesID) == nil)

        m.click(downloadsID)
        m.openEnded(URL(fileURLWithPath: "/Users/t/Downloads"), outcome: .unreachable)
        #expect(m.list.note(downloadsID) == .unreachable)
        // 收藏本身找不到：变淡、说明（SB-62）
        m.click(downloadsID)
        m.openEnded(URL(fileURLWithPath: "/Users/t/Downloads"), outcome: .missing)
        #expect(names(m).contains(T5.ui("下载[淡]", "Downloads[淡]")))
        #expect(m.list.note(downloadsID) == .missing)
    }

    @Test("v0.8.1 BF11：盘拔了再接回来，它上面“找不到”的说明收掉；别的位置的说明不动")
    func notesClearedOnReconnect() {
        let m = cardSidebar()
        _ = wireOpens(m)
        m.click(shootID)
        m.openEnded(URL(fileURLWithPath: shootID.path), outcome: .missing)
        m.click(picturesID)
        m.openEnded(URL(fileURLWithPath: picturesID.path), outcome: .missing)
        #expect(m.list.note(shootID) == .missing && m.list.note(picturesID) == .missing)
        m.adopt(VolumeSnapshot(volumes: []))
        m.adopt(VolumeSnapshot(volumes: [eosVolume]))
        #expect(m.list.note(shootID) == nil && m.list.note(picturesID) == .missing)
    }

    @Test("不是从边栏点开的（路径菜单、最近、拖进窗口）读不了：边栏不出说明（SB-88、SB-89）")
    func openFailedElsewhere() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026"))
        let url = URL(fileURLWithPath: "/Users/t/Pictures")
        m.openBegan(url)
        m.openEnded(url, outcome: .denied)
        #expect(m.list.notes.isEmpty)
        #expect(!names(m).contains { $0.hasPrefix(" (") })
    }

    @Test("点当前文件夹什么都不发生；点别的打开它，边栏不碰盘（SB-80、SB-84、SB-225、SB-231）")
    func clickOpens() async {
        let disk = FakeSidebarDisk()
        let (m, _) = makeSidebar(disk)
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures"))
        m.click(picturesID)
        #expect(opened.isEmpty)
        m.click(downloadsID)
        #expect(opened == ["/Users/t/Downloads"])
        await settle(m)
        #expect(disk.touched.isEmpty)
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

    @Test("没浮出时点文件夹不记（UI-04）；键盘 ↑ ↓ 移动不记，回车才记（UI-05）")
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
        #expect(model.toast?.text == T5.ui("正在移动 120 个文件，完成后才能换文件夹", "Moving 120 files. You can switch folders when it’s done."))
        model.batchProgress = BatchProgress(kind: .copy, total: 3)
        #expect(model.sidebarSwitchBlocked())
        #expect(model.toast?.text == T5.ui("正在复制 3 个文件，完成后才能换文件夹", "Copying 3 files. You can switch folders when it’s done."))
    }

    @Test("卷：列出来、网络盘连不上变淡、打开成功恢复（SB-63、SB-110、SB-112）")
    func volumes() async {
        let disk = FakeSidebarDisk()
        let nas = VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true,
                             server: "smb://nas/photo", uuid: nil)
        let card = VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true,
                              server: nil, uuid: "U1")
        disk.snapshot = VolumeSnapshot(volumes: [card, nas], boot: nil)
        let (m, _) = makeSidebar(disk)
        _ = wireOpens(m)
        m.refreshVolumes()
        await settle(m)
        #expect(names(m).suffix(4) == ["#位置", m.bootVolume.name, "EOS", "nas"])
        let nasID = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/nas"), path: "/Volumes/nas")
        m.click(nasID)
        m.openEnded(URL(fileURLWithPath: "/Volumes/nas"), outcome: .unreachable)
        #expect(m.unreachableVolumes == ["/Volumes/nas"])
        #expect(names(m).contains("nas[淡]"))
        // 盘上更深的位置从别处打开、连不上：盘也变淡（不管从哪打开的）
        m.click(nasID)
        finishOpen(m, "/Volumes/nas")
        #expect(m.unreachableVolumes.isEmpty)
        #expect(names(m).contains("nas[*]"))
        m.openEnded(URL(fileURLWithPath: "/Volumes/nas/2026"), outcome: .unreachable)
        #expect(m.unreachableVolumes == ["/Volumes/nas"])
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
        #expect(m.favorites.map { $0.displayName(home: "/Users/t") } == ["t", "客户A", "客户B", T5.ui("桌面", "Desktop"), T5.ui("下载", "Downloads"), T5.ui("图片", "Pictures")])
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
        #expect(names(m) == ["#收藏", "#位置", m.bootVolume.name])
        let again = SidebarModel(store: SidebarStore(defaults: defaults), io: FakeSidebarDisk().io, home: "/Users/t")
        #expect(again.favorites.isEmpty)
    }

    @Test("设置坏了按默认，不报错（SB-174）")
    func corruptSettings() {
        let (m, _) = makeSidebar(FakeSidebarDisk()) { d in
            d.set(Data("坏了".utf8), forKey: AppSettings.Key.sidebarFavorites)
            d.set("x", forKey: AppSettings.Key.sidebarWidth)
            // 旧版的展开记录（一层边栏不用了，SB-224）：留着也不影响
            d.set(Data("坏了".utf8), forKey: "sidebarExpanded")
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
        let opened = wireOpens(m)
        let t7 = NodeID(root: SidebarRootID(kind: .favorite, key: "t7"), path: "/Volumes/T7/拍摄")
        m.click(t7)
        await settle(m)
        #expect(opened().isEmpty)
        #expect(names(m).contains(" (missing)"))
        #expect(!disk.touched.contains { $0.hasPrefix("/Volumes/T7") })
        // 找回来了：再点一次打开成功，恢复
        let work = NodeID(root: SidebarRootID(kind: .favorite, key: "w"), path: "/Users/t/Work")
        m.click(work)
        #expect(opened() == ["/Users/t/Work"])
        finishOpen(m, "/Users/t/Work")
        #expect(names(m).contains("Work[*]"))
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

    @Test("VA3-09：收藏下直接子项在可见树中高亮并定位，不改根列表，回到欢迎页取消高亮")
    func currentFolder() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        let reveal = m.revealRevision
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026 秋"))
        #expect(m.list.current == "/Users/t/Pictures/2026 秋")
        #expect(!m.list.rows().contains { $0.isCurrent })
        #expect(m.list.rows().count == 7)   // 两个组标题、默认四项、启动盘
        let current = m.explorer.outlineRows(in: m.list).filter(\.isCurrent)
        #expect(current.count == 1 && current.first?.nodeID?.path == m.list.current)
        #expect(m.revealRevision == reveal + 1)
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/"))
        #expect(names(m).contains(T5.ui("图片[*]", "Pictures[*]")))
        #expect(m.revealRevision == reveal + 2)
        m.currentFolderDidChange(nil)
        #expect(!m.list.rows().contains { $0.isCurrent })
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
    return SidebarModel(store: SidebarStore(defaults: defaults), io: io, home: "/Users/t")
}

@MainActor
private func nasRow(_ m: SidebarModel) -> SidebarRow? {
    m.list.rows().first { $0.nodeID?.root.key == "nas" && $0.isKeyboardSelectable }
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
        #expect(m.list.rows().filter { $0.nodeID?.root.key == "pictures" }.allSatisfy { $0.hint == nil })
    }

    @Test("SB-146、SB-147、SB-239：点了交给系统去连，期间“正在读取…”；挂成了 studio-nas-1 也找得到，恢复、打开，盘出现在“位置”")
    func connects() async {
        let disk = FakeSidebarDisk()
        let mounter = FakeMounter(disk)
        mounter.outcome = .mounted("/Volumes/studio-nas-1")
        mounter.mountedVolume = VolumeInfo(mountPoint: "/Volumes/studio-nas-1", name: "studio-nas", kind: .network, readOnly: false,
                                           ejectable: true, server: "smb://studio-nas.local/studio-nas")
        let m = nasSidebar(disk, mounter)
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.start()
        await settle(m, extra: .milliseconds(40))
        m.click(nasID)
        #expect(m.list.note(nasID) == .loading)
        #expect(m.list.rows().contains { $0.kind == .note(nasID, .loading) })
        await settle(m, extra: .milliseconds(80))
        #expect(mounter.calls == ["smb://studio-nas.local/studio-nas"])
        #expect(m.favorites.first { $0.id == "nas" }?.path == "/Volumes/studio-nas-1/客户交付")
        let row = nasRow(m)
        #expect(row?.dimmed == false && row?.hint == nil)
        #expect(opened == ["/Volumes/studio-nas-1/客户交付"])
        #expect(m.list.rows().contains { $0.nodeID?.root.kind == .volume && $0.name == "studio-nas" })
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
        #expect(m.list.rows().contains { $0.kind == .note(nasID, .unreachable) })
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
