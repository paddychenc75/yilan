import Foundation
import Testing
@testable import Yilan

// v0.8 启动不碰受保护位置（SB-79、SB-91、SB-92，PRD 第 8 节，技术方案第二部分做法 A7）：
// 替身记录每一次碰盘的路径。收藏里有桌面里的文件夹、外接盘上的文件夹、网络盘上的文件夹；展开过下载、外接盘、图片；
// 上次的文件夹在下载 / a / b；最近打开里有外接盘上的文件夹。启动 + 显示边栏 + 自动展开之后，
// 记录里没有任何受保护位置里的路径，图片那一层被读了。

@Suite("边栏：启动不碰受保护位置", .serialized)
@MainActor
struct SidebarLaunchTests {
    let home = "/Users/t"

    private func scenario() -> (SidebarModel, FakeSidebarDisk) {
        let disk = FakeSidebarDisk()
        let t7 = VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false, ejectable: true, server: nil, uuid: "T7-UUID")
        let nas = VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true,
                             server: "smb://nas/photo", uuid: nil)
        disk.snapshot = VolumeSnapshot(volumes: [t7, nas], boot: nil)
        disk.listings["/Users/t/Pictures"] = listed("2026")
        let (m, _) = makeSidebar(disk, home: home) { d in
            let favs = SidebarFavorite.defaults + [
                SidebarFavorite(id: "d1", kind: .folder, path: "/Users/t/Desktop/客户", name: "客户"),
                SidebarFavorite(id: "t1", kind: .folder, path: "/Volumes/T7/拍摄", name: "拍摄"),
                SidebarFavorite(id: "n1", kind: .folder, path: "/Volumes/nas/归档", name: "归档", server: "smb://nas/photo"),
            ]
            d.set(SidebarStore.encode(favs), forKey: AppSettings.Key.sidebarFavorites)
            let expanded = [
                SidebarExpandedRecord(root: "fav:downloads", path: "/Users/t/Downloads"),
                SidebarExpandedRecord(root: "vol:T7-UUID", path: "/Volumes/T7"),
                SidebarExpandedRecord(root: "fav:pictures", path: "/Users/t/Pictures"),
            ]
            d.set(SidebarStore.encode(expanded), forKey: AppSettings.Key.sidebarExpanded)
        }
        return (m, disk)
    }

    @Test("启动 + 显示边栏 + 自动展开到“下载 / a / b”：一个受保护位置都不碰，图片那一层在后台读了")
    func launch() async {
        let (m, disk) = scenario()
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Downloads/a/b"))
        await settle(m, extra: .milliseconds(80))
        let protected = disk.touched.filter {
            $0.hasPrefix("/Volumes/") || ProtectedLocations.isProtected($0, home: home)
        }
        #expect(protected.isEmpty, "碰了受保护位置：\(protected)")
        #expect(disk.touched.contains("/Users/t/Pictures"))
        // 下载自动展开出“a / b”这条路径（只按路径文字画）
        #expect(m.tree.rows().contains { $0.isCurrent && $0.name == "b" })
        // 展开过的下载、外接盘这次显示成收起，记录还在（SB-79）
        #expect(!m.tree.userExpanded.contains(NodeID(root: SidebarRootID(kind: .favorite, key: "downloads"), path: "/Users/t/Downloads")))
        #expect(!m.tree.userExpanded.contains(NodeID(root: SidebarRootID(kind: .volume, key: "/Volumes/T7"), path: "/Volumes/T7")))
        #expect(m.tree.userExpanded.contains(NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")))
        let stored = m.store.expanded().map(\.root)
        #expect(stored.contains("fav:downloads") && stored.contains("vol:T7-UUID"))
    }

    @Test("记着的展开层还没重读回来时展开了别的层：存一次，上次记的照样在（SB-79，验收时发现会被冲掉）")
    func saveBeforeRestoreKeepsRecords() async {
        let (m, disk) = scenario()
        m.restoreDelay = .seconds(3600)
        disk.listings["/Users/t/Pictures/2026"] = listed()
        m.start()
        await settle(m)
        // 例如新建文件夹后展开当前文件夹（重读还没开始）
        m.expand(NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures/2026"))
        await settle(m)
        let stored = Set(m.store.expanded().map(\.path))
        #expect(stored.contains("/Users/t/Pictures"))
        #expect(stored.contains("/Users/t/Downloads"))
        #expect(stored.contains("/Users/t/Pictures/2026"))
    }

    @Test("用户点开受保护位置时才读（SB-93），读成功记下这一类的授权（DR-05）")
    func readOnClick() async {
        let (m, disk) = scenario()
        m.start()
        await settle(m, extra: .milliseconds(60))
        disk.listings["/Users/t/Downloads"] = listed("a")
        let downloads = NodeID(root: SidebarRootID(kind: .favorite, key: "downloads"), path: "/Users/t/Downloads")
        m.toggleDisclosure(downloads)
        await settle(m)
        #expect(disk.touched.contains("/Users/t/Downloads"))
        #expect(m.grants.contains(.downloads))
    }

    @Test("欢迎页的最近打开：受保护位置和外接盘上的不查“还在不在”（SB-91）")
    func recentsSkipProtected() {
        #expect(RecentFolders.skipsCheck("/Users/t/Desktop/客户", home: home))
        #expect(RecentFolders.skipsCheck("/Users/t/Downloads/a", home: home))
        #expect(RecentFolders.skipsCheck("/Volumes/T7/拍摄", home: home))
        #expect(!RecentFolders.skipsCheck("/Users/t/Pictures/2026", home: home))
    }
}
