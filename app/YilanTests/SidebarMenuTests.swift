import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 边栏的右键菜单（技术方案第二部分做法 A12）：项的先后、文字、灰不灰；已知状态只看边栏已经知道的（不碰盘）。
// 对应 spec SB-159 至 SB-170、MN-23 至 MN-26。

@MainActor
private func titles(_ entries: [SidebarMenuEntry]) -> [String] {
    entries.map { $0.kind == .separator ? "—" : $0.title }
}

private let pictures = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")

/// 当前文件夹（测试用的临时文件夹）。一层边栏里没有它这一行（SB-227），菜单照它的路径出，和右键边栏里一项一样
@MainActor
private func currentID(_ m: BrowserModel) throws -> NodeID {
    let url = try #require(m.folderURL)
    return NodeID(root: SidebarRootID(kind: .favorite, key: "home"), path: VolumeTable.normalized(url.standardizedFileURL.path))
}

@Suite("边栏的右键菜单", .serialized)
@MainActor
struct SidebarMenuTests {
    @Test("SB-159、MN-23：文件夹：新建文件夹… ／ 在访达中显示 ⇧⌘R、拷贝路径 ／ 加入个人收藏、设为常用文件夹 ›；没做推出时盘也没有推出（MN-26）")
    func folderMenu() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(folder)
        let id = try currentID(m)
        let entries = m.sidebarMenu(for: id)
        #expect(titles(entries) == [String(localized: "新建文件夹…"), "—", String(localized: "在访达中显示"), String(localized: "拷贝路径"), "—",
                                    String(localized: "加入个人收藏"), String(localized: "设为常用文件夹")])
        #expect(entries[2].shortcut == MenuShortcut(key: "r", command: true, shift: true))
        guard case .favoriteSlots(let slots) = entries[6].kind else {
            Issue.record("没有“设为常用文件夹 ›”子菜单")
            return
        }
        #expect(slots.submenu != nil)
        // 新建文件夹：当前文件夹能写，能点（SB-168 至 SB-170；对话框已接上，NF-03）
        #expect(entries[0].enabled)
        #expect(entries[2].enabled && entries[3].enabled && entries[5].enabled)
    }

    @Test("SB-165、MN-24：已经在个人收藏里的写“从个人收藏中移除”，选了去掉；不在的选了加在最后")
    func favoritesToggle() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(folder)
        let id = try currentID(m)
        let add = try #require(m.sidebarMenu(for: id).first { $0.title == String(localized: "加入个人收藏") })
        guard case .command(let command) = add.kind else { return }
        m.performSidebarMenu(command)
        #expect(m.sidebar.favorites.last.map { VolumeTable.normalized($0.path) } == id.path)
        let remove = try #require(m.sidebarMenu(for: id).first { $0.title == String(localized: "从个人收藏中移除") })
        guard case .command(let removeCommand) = remove.kind else { return }
        m.performSidebarMenu(removeCommand)
        #expect(!m.sidebar.isFavorite(id.path))
    }

    @Test("SB-164：拷贝路径把完整路径作为文字放进剪贴板，不出提示条")
    func copyPath() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(folder)
        let id = try currentID(m)
        m.performSidebarMenu(.copyPath(id.path))
        #expect(NSPasteboard.general.string(forType: .string) == id.path)
        #expect(m.toast == nil)
    }

    @Test("SB-168：连不上的行：新建文件夹、在访达中显示、设为常用文件夹灰；拷贝路径、加入 / 移除收藏照常")
    func unreachableRow() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(folder)
        // 收藏里另一个文件夹，从边栏点开时连不上：那一行下面说明（SB-110）
        let other = try MetaFixtures.copy(["aurora.jpg"])
        _ = m.sidebar.addFavorites([URL(fileURLWithPath: other.path, isDirectory: true)])
        let id = try #require(m.sidebar.list.rows().last { $0.nodeID?.root.kind == .favorite }?.nodeID)
        m.sidebar.openFolder = { [weak m] url in m?.sidebar.openBegan(url) }
        m.sidebar.click(id)
        m.sidebar.openEnded(URL(fileURLWithPath: id.path), outcome: .unreachable)
        let facts = m.sidebarFolderFacts(id)
        #expect(facts.unreachable)
        #expect(!m.sidebarCanNewFolder(facts))
        let entries = m.sidebarMenu(for: id)
        #expect(entries.first { $0.title == String(localized: "在访达中显示") }?.enabled == false)
        #expect(entries.first { $0.title == String(localized: "设为常用文件夹") }?.enabled == false)
        #expect(entries.first { $0.title == String(localized: "拷贝路径") }?.enabled == true)
        #expect(entries.first { $0.title == String(localized: "从个人收藏中移除") }?.enabled == true)
    }

    @Test("SB-169：批量操作进行中：新建文件夹、设为常用文件夹灰，菜单照常")
    func batchRunning() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(folder)
        let id = try currentID(m)
        m.batchProgress = BatchProgress(kind: .move, total: 10)
        defer { m.batchProgress = nil }
        #expect(!m.sidebarCanNewFolder(m.sidebarFolderFacts(id)))
        let entries = m.sidebarMenu(for: id)
        #expect(entries.first { $0.title == String(localized: "设为常用文件夹") }?.enabled == false)
        #expect(entries.first { $0.title == String(localized: "在访达中显示") }?.enabled == true)
    }

    @Test("SB-170：只读的盘、知道不能写的：新建文件夹灰；还不知道能不能写的照样能点（对话框里说明）")
    func writability() {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        func facts(readOnly: Bool = false, writable: Bool? = nil) -> SidebarFolderFacts {
            SidebarFolderFacts(url: URL(fileURLWithPath: "/Volumes/X/a"), volumeReadOnly: readOnly, writable: writable,
                               unreachable: false, denied: false, missing: false)
        }
        #expect(m.sidebarCanNewFolder(facts()))
        #expect(m.sidebarCanNewFolder(facts(writable: true)))
        #expect(!m.sidebarCanNewFolder(facts(writable: false)))
        #expect(!m.sidebarCanNewFolder(facts(readOnly: true)))
    }

    @Test("SB-252：右键启动盘那一行和别的文件夹一样（在访达中显示、拷贝路径、加入个人收藏……），没有“推出”；可推出的盘照旧有")
    func bootDiskMenu() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try T5.model(folder)
        let card = VolumeInfo(mountPoint: "/Volumes/CARD", name: "CARD", kind: .removable, readOnly: false, ejectable: true)
        let boot = VolumeInfo(mountPoint: "/", name: FolderDisplayName.bootVolumeName, kind: .boot, readOnly: false, ejectable: false)
        m.sidebar.adopt(VolumeSnapshot(volumes: [card], boot: boot))
        let bootRow = NodeID(root: SidebarRootID(kind: .volume, key: "/"), path: "/")
        #expect(m.sidebar.list.root(bootRow.root) != nil)
        let entries = m.sidebarMenu(for: bootRow)
        #expect(titles(entries) == [String(localized: "新建文件夹…"), "—", String(localized: "在访达中显示"), String(localized: "拷贝路径"), "—",
                                    String(localized: "加入个人收藏"), String(localized: "设为常用文件夹")])
        #expect(!entries.contains { if case .command(.eject) = $0.kind { true } else { false } })
        #expect(entries.contains { $0.kind == .command(.copyPath("/")) })
        // 可推出的盘：做了推出时有“推出”（SB-167）
        let cardRow = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/CARD"), path: "/Volumes/CARD")
        let cardEject = m.sidebarMenu(for: cardRow).contains { if case .command(.eject) = $0.kind { true } else { false } }
        #expect(cardEject == BuildFeature.eject.isBuilt)
        // “/”是盘的根：在访达中显示打开这个盘，“‹”和 ⌘↑ 在它上面是灰的（SB-250、GO-33）
        #expect(m.isVolumeRoot(URL(fileURLWithPath: "/", isDirectory: true)))
    }

    @Test("SidebarFolderFacts 只用边栏已经知道的：只读的卷、没有权限、找不到的收藏、没接上的盘；打开菜单不碰盘")
    func factsFromList() async {
        let disk = FakeSidebarDisk()
        disk.snapshot = VolumeSnapshot(volumes: [VolumeInfo(mountPoint: "/Volumes/CARD", name: "CARD", kind: .removable,
                                                            readOnly: true, ejectable: true)])
        let (s, _) = makeSidebar(disk)
        s.adopt(disk.snapshot)
        let card = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/CARD"), path: "/Volumes/CARD")
        let cardFacts = s.facts(for: card)
        #expect(cardFacts.volumeReadOnly && cardFacts.writable == false)
        #expect(s.isVolumeRow(card))
        s.openFolder = { [weak s] url in s?.openBegan(url) }
        s.click(pictures)
        s.openEnded(URL(fileURLWithPath: "/Users/t/Pictures"), outcome: .denied)
        await settle(s)
        let before = disk.touched
        let picturesFacts = s.facts(for: pictures)
        #expect(picturesFacts.denied && !picturesFacts.unreachable && !picturesFacts.missing && picturesFacts.writable == nil)
        // 盘没接上的收藏：找不到
        s.addFavorites([URL(fileURLWithPath: "/Volumes/T7/交付", isDirectory: true)])
        let fav = s.favorites.last!
        let gone = s.facts(for: NodeID(root: SidebarRootID(kind: .favorite, key: fav.id), path: "/Volumes/T7/交付"))
        #expect(gone.missing)
        #expect(disk.touched == before)
    }

    @Test("SB-240：刷新重新列卷、看收藏在不在、连不上的网络盘回来了没有（只看盘的根），不读任何文件夹里面")
    func refreshChecksOnly() async {
        let disk = FakeSidebarDisk()
        let nas = VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true,
                             server: "smb://nas/photo", uuid: nil)
        disk.snapshot = VolumeSnapshot(volumes: [nas], boot: nil)
        let (s, _) = makeSidebar(disk)
        s.adopt(disk.snapshot)
        let nasID = NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/nas"), path: "/Volumes/nas")
        s.openFolder = { [weak s] url in s?.openBegan(url) }
        s.click(nasID)
        s.openEnded(URL(fileURLWithPath: "/Volumes/nas"), outcome: .unreachable)
        #expect(s.unreachableVolumes == ["/Volumes/nas"])
        #expect(s.list.note(nasID) == .unreachable)
        // 还连不上：照样变淡
        s.refresh()
        await settle(s)
        #expect(s.unreachableVolumes == ["/Volumes/nas"])
        // 回来了：恢复，说明撤掉
        disk.existing.insert("/Volumes/nas")
        s.refresh()
        await settle(s)
        #expect(s.unreachableVolumes.isEmpty)
        #expect(s.list.note(nasID) == nil)
        #expect(Set(disk.touched) == ["/Volumes/nas"])
    }
}
