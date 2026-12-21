import Foundation
import Testing
@testable import Yilan

// v0.8 启动不碰受保护位置（SB-91、SB-92、SB-225，PRD 第 8 节，技术方案第二部分做法 A7、第六部分 10.2）：
// 替身记录每一次碰盘的路径。收藏里有桌面里的文件夹、外接盘上的文件夹、网络盘上的文件夹；旧的 0.8 开发版存着展开记录；
// 上次的文件夹在下载 / a / b；最近打开里有外接盘上的文件夹。启动 + 显示边栏 + 换到当前文件夹之后，
// 记录里没有任何受保护位置里的路径，也没有读任何文件夹里面（一层边栏只看不在受保护位置里的收藏还在不在）。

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
        let (m, _) = makeSidebar(disk, home: home) { d in
            let favs = SidebarFavorite.defaults + [
                SidebarFavorite(id: "d1", kind: .folder, path: "/Users/t/Desktop/客户", name: "客户"),
                SidebarFavorite(id: "t1", kind: .folder, path: "/Volumes/T7/拍摄", name: "拍摄"),
                SidebarFavorite(id: "n1", kind: .folder, path: "/Volumes/nas/归档", name: "归档", server: "smb://nas/photo"),
                SidebarFavorite(id: "w1", kind: .folder, path: "/Users/t/Work", name: "Work"),
            ]
            d.set(SidebarStore.encode(favs), forKey: AppSettings.Key.sidebarFavorites)
            // 旧的 0.8 开发版存下的展开记录：不用、不报错（SB-243）
            d.set(Data(#"[{"root":"fav:downloads","path":"/Users/t/Downloads"}]"#.utf8), forKey: "sidebarExpanded")
        }
        return (m, disk)
    }

    @Test("启动 + 显示边栏 + 当前文件夹在“下载 / a / b”：一个受保护位置都不碰，不读任何文件夹里面（SB-225）")
    func launch() async {
        let (m, disk) = scenario()
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Downloads/a/b"))
        await settle(m, extra: .milliseconds(80))
        let protected = disk.touched.filter {
            $0.hasPrefix("/Volumes/") || ProtectedLocations.isProtected($0, home: home)
        }
        #expect(protected.isEmpty, "碰了受保护位置：\(protected)")
        // 碰过的只有“Work 还在不在”
        #expect(Set(disk.touched) == ["/Users/t/Work"])
        // 当前文件夹在“下载”里面更深的地方：没有高亮的行，也不多出行（SB-227）
        #expect(!m.list.rows().contains { $0.isCurrent })
        #expect(m.list.rows().filter { $0.nodeID != nil }.count == 11)   // 八个收藏、启动盘、T7、nas
    }

    @Test("打开受保护位置读成功了才记下这一类的授权（SB-93、DR-05）")
    func readOnClick() async {
        let (m, disk) = scenario()
        m.start()
        await settle(m, extra: .milliseconds(60))
        let downloads = NodeID(root: SidebarRootID(kind: .favorite, key: "downloads"), path: "/Users/t/Downloads")
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.click(downloads)
        #expect(opened == ["/Users/t/Downloads"])
        #expect(!disk.touched.contains("/Users/t/Downloads"))
        #expect(!m.grants.contains(.downloads))
        m.folderRead(URL(fileURLWithPath: "/Users/t/Downloads"))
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
