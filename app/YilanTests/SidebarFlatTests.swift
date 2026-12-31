import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1、8.2）：一层边栏。没有三角、rows() 只有两组各项、高亮按路径精确比（标准化、符号链接、盘的根、
// 同路径只高亮收藏那一行）、openBegan / openEnded 的说明行、启动不碰受保护位置、个人收藏的拖入落点（FT28、FT29、FT6、FT8、FT4、UI3）

private let picturesID = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")

@Suite("一层边栏", .serialized)
@MainActor
struct SidebarFlatTests {
    @Test("SB-224、SB-226：只有两组，每项一行，没有下一层；行只有组标题、文件夹、说明三种")
    func twoGroupsOnly() {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false,
                                                            ejectable: true)])
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026 秋/精修"))
        #expect(sidebarNames(m) == ["#收藏", "t", T5.ui("桌面", "Desktop"), T5.ui("下载", "Downloads"), T5.ui("图片", "Pictures"), "#位置", m.bootVolume.name, "EOS"])
        // 每一行的路径就是那一项自己的路径（没有路径经过的那几层）
        let paths = m.list.rows().compactMap { row -> String? in
            if case .folder(let id) = row.kind { return id.path }
            return nil
        }
        #expect(paths == ["/Users/t", "/Users/t/Desktop", "/Users/t/Downloads", "/Users/t/Pictures", "/", "/Volumes/EOS"])
        #expect(m.currentFolderHasSubfolders == nil)
    }

    // MARK: “位置”一直列出本机磁盘（SB-248 至 SB-253）

    /// 启动盘那一行（卷表给的启动盘挂在“/”）
    private static let bootRow = NodeID(root: SidebarRootID(kind: .volume, key: "/"), path: "/")
    /// 卷表里的启动盘。名字用系统给“/”的卷名：卷名会写进全局的卷名表（标题栏用），别的测试按系统的卷名比
    private static let boot = VolumeInfo(mountPoint: "/", name: FolderDisplayName.bootVolumeName, kind: .boot, readOnly: false,
                                         ejectable: false)

    @Test("SB-248：没插外接盘时“位置”下面只有启动盘一行：卷名、内置磁盘图标、没有推出按钮、不变淡；卷还没列过时也有")
    func bootDiskAlone() {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [], boot: Self.boot)
        let (m, _) = makeSidebar(disk)
        // 卷还没列过：先用系统给“/”的卷名，不是空的
        #expect(!m.volumesKnown)
        #expect(sidebarNames(m).suffix(2) == ["#位置", FolderDisplayName.bootVolumeName])
        m.adopt(disk.snapshot)
        #expect(sidebarNames(m) == ["#收藏", "t", T5.ui("桌面", "Desktop"), T5.ui("下载", "Downloads"), T5.ui("图片", "Pictures"), "#位置", Self.boot.name])
        let row = m.list.rows().first { $0.nodeID == Self.bootRow }
        #expect(row != nil)
        #expect(row?.symbol == "internaldrive")
        #expect(row?.ejectable == false && row?.dimmed == false && row?.hint == nil)
        #expect(FolderDisplayName.bootVolumeName != "/" && !FolderDisplayName.bootVolumeName.isEmpty)
        // 启动盘不在 volumes 里：推出、“正在读取…”、连不上、只读这些判断都不算它（SB-245、SB-252）
        #expect(m.volumes.isEmpty)
        #expect(m.isVolumeRow(Self.bootRow))
        #expect(m.dropMountPoints == ["/"])
    }

    @Test("SB-249：有外接盘时启动盘排第一，其余按名字；插拔外接盘时启动盘这一行不动")
    func bootDiskFirst() {
        let disk = FakeSidebarDisk()
        let eos = VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true)
        let data2 = VolumeInfo(mountPoint: "/Volumes/Data2", name: "Data2", kind: .internalDisk, readOnly: false, ejectable: false)
        let aaa = VolumeInfo(mountPoint: "/Volumes/aaa", name: "aaa", kind: .external, readOnly: false, ejectable: true)
        disk.snapshot = VolumeSnapshot(volumes: VolumeTable.sorted([eos, data2, aaa]), boot: Self.boot)
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        #expect(sidebarNames(m).drop { $0 != "#位置" } == ["#位置", Self.boot.name, "aaa", "Data2", "EOS"])
        // 推出按钮只在可推出的盘上（SB-151）
        let ejectable = m.list.rows().filter { $0.nodeID?.root.kind == .volume }.map(\.ejectable)
        #expect(ejectable == [false, BuildFeature.eject.isBuilt, false, BuildFeature.eject.isBuilt])
        // 拔掉 aaa、插上 0 开头的盘：启动盘仍在第一行
        let zero = VolumeInfo(mountPoint: "/Volumes/0卡", name: "0卡", kind: .removable, readOnly: false, ejectable: true)
        m.adopt(VolumeSnapshot(volumes: VolumeTable.sorted([eos, data2, zero]), boot: Self.boot))
        #expect(sidebarNames(m).drop { $0 != "#位置" } == ["#位置", Self.boot.name, "0卡", "Data2", "EOS"])
        // 推出成功：只拿掉那个盘，启动盘还在（SB-154）
        m.volumeEjected("/Volumes/EOS")
        #expect(sidebarNames(m).drop { $0 != "#位置" } == ["#位置", Self.boot.name, "0卡", "Data2"])
        m.volumeEjected("/")
        #expect(sidebarNames(m).drop { $0 != "#位置" } == ["#位置", Self.boot.name, "0卡", "Data2"])
        // 卷表里混进了启动盘（不该有）：也只有一行
        m.adopt(VolumeSnapshot(volumes: [Self.boot, eos], boot: Self.boot))
        #expect(sidebarNames(m).filter { $0.hasPrefix(Self.boot.name) }.count == 1)
    }

    @Test("SB-251、SB-230：当前文件夹在“/Users/Shared/x”时不会多出第二行启动盘，也不高亮；正好是“/”时启动盘那一行高亮")
    func bootDiskOnceAndHighlight() {
        let disk = FakeSidebarDisk()
        let eos = VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true)
        disk.snapshot = VolumeSnapshot(volumes: [eos], boot: Self.boot)
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        let before = sidebarNames(m)
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/Shared/x"))
        #expect(sidebarNames(m) == before)
        #expect(m.list.rows().filter { $0.nodeID?.path == "/" }.count == 1)
        #expect(m.list.currentRow == nil)
        // 在“/Volumes”这种不是盘的根的地方也不高亮
        m.currentFolderDidChange(URL(fileURLWithPath: "/Volumes"))
        #expect(m.list.currentRow == nil)
        m.currentFolderDidChange(URL(fileURLWithPath: "/"))
        #expect(m.list.currentRow == Self.bootRow)
        #expect(sidebarNames(m).filter { $0.hasSuffix("[*]") } == [Self.boot.name + "[*]"])
        // 把“/”也加进了收藏：只高亮收藏那一行（SB-227）
        _ = m.addFavorites([URL(fileURLWithPath: "/", isDirectory: true)])
        #expect(m.list.currentRow?.root.kind == .favorite)
        #expect(m.list.rows().filter(\.isCurrent).count == 1)
    }

    @Test("SB-250、SB-245：点启动盘那一行打开“/”，等多久都不出“正在读取…”；当前已经是“/”时再点什么都不发生")
    func clickBootDisk() async {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false,
                                                            ejectable: true)], boot: Self.boot)
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        var opened: [String] = []
        m.openFolder = { [weak m] url in
            opened.append(url.path)
            m?.openBegan(url)
        }
        m.click(Self.bootRow)
        #expect(opened == ["/"])
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.list.notes.isEmpty)
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        m.currentFolderDidChange(root)
        m.openEnded(root, outcome: .opened(root))
        #expect(m.list.currentRow == Self.bootRow)
        m.click(Self.bootRow)
        #expect(opened == ["/"])
        #expect(disk.touched.isEmpty)
    }

    @Test("SB-227：高亮按路径精确比；结尾的斜杠、. 和 .. 不影响；在某一项下面不高亮")
    func exactHighlight() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        for path in ["/Users/t/Pictures", "/Users/t/Pictures/", "/Users/t/Pictures/./", "/Users/t/Pictures/2026/.."] {
            m.currentFolderDidChange(URL(fileURLWithPath: path))
            #expect(m.list.currentRow == picturesID, "\(path)")
            m.currentFolderDidChange(nil)
        }
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures 2"))
        #expect(m.list.currentRow == nil)
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/2026"))
        #expect(m.list.currentRow == nil)
    }

    @Test("SB-227：同一个文件夹两组都有（把盘加进了收藏）只高亮收藏那一行；盘那一行指盘的根")
    func favoriteWinsOverVolume() {
        let disk = FakeSidebarDisk()
        let t7 = VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false, ejectable: true)
        disk.snapshot = VolumeSnapshot(volumes: [t7])
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        let volumeRow = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/T7"), path: "/Volumes/T7")
        m.currentFolderDidChange(URL(fileURLWithPath: "/Volumes/T7"))
        #expect(m.list.currentRow == volumeRow)
        _ = m.addFavorites([URL(fileURLWithPath: "/Volumes/T7", isDirectory: true)])
        let highlighted = m.list.rows().filter(\.isCurrent)
        #expect(highlighted.count == 1)
        #expect(highlighted.first?.nodeID?.root.kind == .favorite)
        // 点盘那一行：它是当前文件夹，什么都不发生（SB-231）
        var opened = 0
        m.openFolder = { _ in opened += 1 }
        m.click(volumeRow)
        #expect(opened == 0)
    }

    @Test("符号链接：/tmp 和 /private/tmp 两种写法都算；打开时用的路径和真实路径不同时点的那一行照样高亮")
    func symlinks() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        _ = m.addFavorites([URL(fileURLWithPath: "/tmp/交付", isDirectory: true), URL(fileURLWithPath: "/Users/t/链接", isDirectory: true)])
        m.currentFolderDidChange(URL(fileURLWithPath: "/private/tmp/交付"))
        #expect(m.list.rows().contains { $0.isCurrent && $0.name == "交付" })
        // “链接”指到 /Users/t/Work/真的：apply 先报真实路径，结束时报“打开的是链接”
        let link = NodeID(root: SidebarRootID(kind: .favorite, key: m.favorites.last!.id), path: "/Users/t/链接")
        m.openFolder = { [weak m] url in m?.openBegan(url) }
        m.click(link)
        let real = URL(fileURLWithPath: "/Users/t/Work/真的", isDirectory: true)
        m.currentFolderDidChange(real)
        m.openEnded(URL(fileURLWithPath: "/Users/t/链接", isDirectory: true), outcome: .opened(real))
        #expect(m.list.currentRow == link)
        // 换到别处：别名跟着清掉
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures"))
        #expect(m.list.currentRow == picturesID)
    }

    @Test("SB-237、SB-246：外接盘上的收藏点了 0.2 秒还没打开才出“正在读取…”，挂在那一行下面；打开后消失")
    func loadingUnderRow() async {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false,
                                                            ejectable: true)])
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        _ = m.addFavorites([URL(fileURLWithPath: "/Volumes/T7/拍摄", isDirectory: true)])
        let shoot = NodeID(root: SidebarRootID(kind: .favorite, key: m.favorites.last!.id), path: "/Volumes/T7/拍摄")
        m.openFolder = { [weak m] url in m?.openBegan(url) }
        m.click(shoot)
        #expect(m.list.notes.isEmpty)
        try? await Task.sleep(for: .milliseconds(260))
        let rows = m.list.rows()
        let i = rows.firstIndex { $0.kind == .folder(shoot) }!
        #expect(rows[i + 1].kind == .note(shoot, .loading))
        let url = URL(fileURLWithPath: "/Volumes/T7/拍摄", isDirectory: true)
        m.currentFolderDidChange(url)
        m.openEnded(url, outcome: .opened(url))
        #expect(m.list.notes.isEmpty)
    }

    @Test("SB-245：启动盘上的收藏（图片）点了等 0.3 秒也不出“正在读取…”（系统问权限时那一行下面没有说明）；不允许照样出“没有权限”")
    func noLoadingOnBootDisk() async {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false,
                                                            ejectable: true)])
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        m.openFolder = { [weak m] url in m?.openBegan(url) }
        m.click(picturesID)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(m.list.notes.isEmpty)
        #expect(!m.list.rows().contains { $0.kind == .note(picturesID, .loading) })
        m.openEnded(URL(fileURLWithPath: "/Users/t/Pictures", isDirectory: true), outcome: .denied)
        #expect(m.list.note(picturesID) == .denied)
    }

    @Test("SB-247：卷列表为空（还没读到）时点了收藏也不出“正在读取…”")
    func noLoadingWithoutVolumes() async {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        _ = m.addFavorites([URL(fileURLWithPath: "/Volumes/T7/拍摄", isDirectory: true)])
        let shoot = NodeID(root: SidebarRootID(kind: .favorite, key: m.favorites.last!.id), path: "/Volumes/T7/拍摄")
        m.openFolder = { [weak m] url in m?.openBegan(url) }
        #expect(m.volumes.isEmpty)
        for id in [picturesID, shoot] {
            m.click(id)
            try? await Task.sleep(for: .milliseconds(300))
            #expect(m.list.notes.isEmpty, "\(id.path)")
            m.openEnded(URL(fileURLWithPath: id.path, isDirectory: true), outcome: .cancelled)
        }
    }

    @Test("SB-232、SB-238、SB-62：openEnded 的三种说明；找不到只有收藏本身才变淡")
    func endedNotes() {
        let disk = FakeSidebarDisk()
        let nas = VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true, server: "smb://nas/x")
        disk.snapshot = VolumeSnapshot(volumes: [nas])
        let (m, _) = makeSidebar(disk)
        m.adopt(disk.snapshot)
        m.openFolder = { [weak m] url in m?.openBegan(url) }
        let nasID = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/nas"), path: "/Volumes/nas")
        let cases: [(NodeID, SidebarOpenOutcome, SidebarNote?)] = [
            (picturesID, .denied, .denied),
            (nasID, .unreachable, .unreachable),
            (nasID, .missing, nil),           // 盘本身不是收藏：不在边栏里说明（照 0.7 出“无法打开”）
            (picturesID, .missing, .missing),
            (picturesID, .failed, nil),
        ]
        for (id, outcome, note) in cases {
            m.click(id)
            m.openEnded(URL(fileURLWithPath: id.path), outcome: outcome)
            #expect(m.list.note(id) == note, "\(id.path) \(outcome)")
        }
        #expect(m.missingFavorites.contains("pictures"))
        #expect(m.unreachableVolumes == ["/Volumes/nas"])
    }

    @Test("SB-225：启动、显示边栏、换文件夹、键盘走过、拖照片经过都不读任何文件夹里面，受保护位置一次都不碰")
    func neverReadsInside() async {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false,
                                                            ejectable: true)])
        let (m, _) = makeSidebar(disk)
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Desktop/客户"))
        m.enterKeyboardFocus()
        for _ in 0..<5 { m.moveKeyboardSelection(down: true) }
        for row in m.list.rows() { if let id = row.nodeID { _ = m.acceptsPhotoDrop(id) } }
        await settle(m, extra: .milliseconds(60))
        #expect(disk.touched.isEmpty, "碰了：\(disk.touched)")
    }

    @Test("GF-81：行上下各 7 点算两行之间；行中间不算；最后一行下沿往下 29 点、不盖到“位置”两个字算组下空白")
    func dropGeometry() {
        // 组标题 0...25，三行 25...57、57...89、89...121（第二行带一行说明，到 105），“位置”两个字从 150 起
        let rows: [ClosedRange<CGFloat>] = [25...57, 57...105, 105...137]
        func slot(_ y: CGFloat, limit: CGFloat = 200) -> FavoriteDropGeometry.Slot? {
            FavoriteDropGeometry.slot(y: y, rows: rows, headerBottom: 25, limit: limit)
        }
        #expect(slot(20) == nil)                                     // 组标题上
        #expect(slot(26) == .init(index: 0, lineY: 25))              // 第一行上沿
        #expect(slot(40) == nil)                                     // 行中间
        #expect(slot(52) == .init(index: 1, lineY: 57))              // 第一行下沿
        #expect(slot(60) == .init(index: 1, lineY: 57))              // 第二行上沿
        #expect(slot(80) == nil)                                     // 第二行（连着它的说明行）中间
        #expect(slot(100) == .init(index: 2, lineY: 105))
        #expect(slot(140) == .init(index: 3, lineY: 137))            // 组下空白
        #expect(slot(165) == .init(index: 3, lineY: 137))
        #expect(slot(166.5) == nil)                                  // 过了 29 点
        #expect(slot(150, limit: 150) == nil)                        // “位置”两个字上不算
        #expect(slot(149, limit: 150) == .init(index: 3, lineY: 137))
        // 收藏是空的：组标题下面到“位置”两个字之间都插在第 0 项
        #expect(FavoriteDropGeometry.slot(y: 30, rows: [], headerBottom: 25, limit: 48) == .init(index: 0, lineY: 25))
        #expect(FavoriteDropGeometry.slot(y: 48, rows: [], headerBottom: 25, limit: 48) == nil)
    }

    @Test("GF-81、GF-83：按落点插进收藏，插入后的顺序存设置；拖到原来就在的位置不重复加")
    func insertAtSlot() {
        let (m, defaults) = makeSidebar(FakeSidebarDisk())
        #expect(m.addFavorites([URL(fileURLWithPath: "/Users/t/Work/初选", isDirectory: true)], at: 2) == 1)
        #expect(sidebarNames(m).prefix(6) == ["#收藏", "t", T5.ui("桌面", "Desktop"), "初选", T5.ui("下载", "Downloads"), T5.ui("图片", "Pictures")])
        #expect(m.addFavorites([URL(fileURLWithPath: "/Users/t/Work/初选", isDirectory: true)], at: 0) == 0)
        let again = SidebarModel(store: SidebarStore(defaults: defaults), io: FakeSidebarDisk().io, home: "/Users/t")
        #expect(again.favorites.map(\.name)[2] == "初选")
    }

    @Test("截图用的落点：previewFavoriteInsertion 只是显示，不改收藏")
    func previewDoesNotAdd() {
        let (m, _) = makeSidebar(FakeSidebarDisk())
        m.previewFavoriteInsertion = 4
        #expect(m.favorites.count == 4)
    }
}
