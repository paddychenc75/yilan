import Foundation
import Testing
@testable import Yilan

// v0.8 ProtectedLocations、ProtectionGrants（SB-91 至 SB-93、DR-05、DR-11，技术方案 A7）

private let home = "/Users/paddy"

private let volumes = [
    VolumeInfo(mountPoint: "/Volumes/卡", name: "卡", kind: .removable, readOnly: false, ejectable: true),
    VolumeInfo(mountPoint: "/Volumes/T7", name: "T7", kind: .external, readOnly: false, ejectable: true),
    VolumeInfo(mountPoint: "/Volumes/映像", name: "映像", kind: .diskImage, readOnly: true, ejectable: true),
    VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true),
    VolumeInfo(mountPoint: "/Volumes/资料", name: "资料", kind: .internalDisk, readOnly: false, ejectable: false),
]

private func kind(_ path: String) -> Protection? { ProtectedLocations.protection(of: path, home: home, volumes: volumes) }

@Suite("受保护的位置")
struct ProtectedLocationsTests {
    @Test("桌面、文稿、下载：它们自己和里面都受保护（列它们会弹框）")
    func homeFolders() {
        #expect(kind("/Users/paddy/Desktop") == .desktop)
        #expect(kind("/Users/paddy/Desktop/") == .desktop)
        #expect(kind("/Users/paddy/Desktop/客户/2026") == .desktop)
        #expect(kind("/Users/paddy/Documents") == .documents)
        #expect(kind("/Users/paddy/Documents/a") == .documents)
        #expect(kind("/Users/paddy/Downloads") == .downloads)
        #expect(kind("/Users/paddy/Downloads/a/b") == .downloads)
        // 大小写写法不同也认得（多数盘不分大小写）
        #expect(kind("/Users/paddy/downloads/a") == .downloads)
    }

    @Test("不受保护：个人文件夹本身、图片、影片、/Users/Shared、启动盘的其他地方、名字只是开头相同的文件夹")
    func notProtected() {
        for path in ["/Users/paddy", "/Users/paddy/Pictures", "/Users/paddy/Pictures/2026 秋 · 旅行", "/Users/paddy/Movies",
                     "/Users/Shared", "/Users/Shared/活动照片", "/Applications", "/", "/Users/paddy/Desktop 备份",
                     "/Users/paddy/Library", "/Users/paddy/Library/Caches", "/Volumes/资料/照片"] {
            #expect(kind(path) == nil, "\(path)")
        }
    }

    @Test("iCloud 云盘、CloudStorage、其他应用的数据")
    func library() {
        #expect(kind("/Users/paddy/Library/Mobile Documents/com~apple~CloudDocs/照片") == .cloud)
        #expect(kind("/Users/paddy/Library/CloudStorage/Dropbox") == .cloud)
        #expect(kind("/Users/paddy/Library/Containers/com.apple.Photos") == .appData)
        #expect(kind("/Users/paddy/Library/Group Containers/x") == .appData)
    }

    @Test("卷：存储卡、外接盘、磁盘映像算可移除卷，网络盘一类，内置分区不算；卷表里还没有的 /Volumes/ 当可移除卷")
    func volumesKinds() {
        #expect(kind("/Volumes/卡") == .removable)
        #expect(kind("/Volumes/卡/DCIM/100CANON") == .removable)
        #expect(kind("/Volumes/T7/照片") == .removable)
        #expect(kind("/Volumes/映像") == .removable)
        #expect(kind("/Volumes/nas/photos") == .network)
        #expect(kind("/Volumes/资料") == nil)
        #expect(kind("/Volumes/刚插上的卡/DCIM") == .removable)
        #expect(ProtectedLocations.isProtected("/Volumes/nas", home: home, volumes: volumes))
        #expect(!ProtectedLocations.isProtected("/Users/paddy/Pictures", home: home, volumes: volumes))
    }

    @Test("授权记录：读成功一次记下那一类；版本号变了全部作废；没有、坏了、认不出的类别按空的或丢掉那一个")
    func grants() throws {
        var g = ProtectionGrants(build: "11")
        #expect(!g.contains(.downloads))
        let did1 = g.record(.downloads)
        #expect(did1)
        let did2 = g.record(.downloads)
        #expect(!did2)
        g.record(.removable)
        let data = g.encoded()
        #expect(String(data: data, encoding: .utf8) == #"{"build":"11","kinds":["downloads","removable"]}"#)
        let same = ProtectionGrants.decode(data, currentBuild: "11")
        #expect(same.contains(.downloads) && same.contains(.removable) && !same.contains(.desktop))
        // 升级了（临时签名，系统多半要重新问）：全部作废
        let upgraded = ProtectionGrants.decode(data, currentBuild: "12")
        #expect(upgraded.build == "12" && upgraded.kinds.isEmpty)
        #expect(ProtectionGrants.decode(nil, currentBuild: "11").kinds.isEmpty)
        #expect(ProtectionGrants.decode(Data("坏了".utf8), currentBuild: "11").kinds.isEmpty)
        let odd = ProtectionGrants.decode(Data(#"{"build":"11","kinds":["downloads","以后的类别"]}"#.utf8), currentBuild: "11")
        #expect(odd.kinds == [.downloads])
    }
}
