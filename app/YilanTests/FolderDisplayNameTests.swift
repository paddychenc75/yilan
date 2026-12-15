import Foundation
import Testing
@testable import Yilan

// 文件夹显示的名字（SB-221、SB-222，2026-12-15 验收时补）：系统文件夹写系统本地化的名字，和访达一样；
// 盘的根写卷名；只用于显示和排序，路径、重名检查用真名

@Suite("文件夹显示的名字：系统文件夹本地化、盘的根写卷名（SB-221、SB-222）")
struct FolderDisplayNameTests {
    private static let home = "/Users/t"

    @Test("和系统的 FileManager.displayName 一字不差（不受保护的几个系统文件夹，跟着一览界面的语言）")
    func matchesSystem() {
        let real = NSHomeDirectory()
        for path in ["/Applications", "/Applications/Utilities", "/Users", "/Users/Shared", "/Library", "/System",
                     real + "/Library", real + "/Pictures", real + "/Public"] where FileManager.default.fileExists(atPath: path) {
            #expect(FolderDisplayName.name(ofPath: path) == FileManager.default.displayName(atPath: path), "\(path)")
        }
        // 启动盘的根写卷名（“/”在访达里写“Macintosh HD”）
        #expect(FolderDisplayName.name(ofPath: "/") == FileManager.default.displayName(atPath: "/"))
        #expect(FolderDisplayName.name(ofPath: "/") != "/")
    }

    @Test("中文界面写“桌面”“图片”“应用程序”，英文界面写 Desktop、Pictures、Applications（系统自己的翻译表）")
    func languages() {
        let zh = FolderDisplayName.loadTable(preferences: ["zh-Hans"])
        #expect(zh["Desktop"] == "桌面" && zh["Pictures"] == "图片" && zh["Applications"] == "应用程序" && zh["Documents"] == "文稿")
        let en = FolderDisplayName.loadTable(preferences: ["en"])
        #expect(en["Desktop"] == "Desktop" && en["Pictures"] == "Pictures" && en["Applications"] == "Applications")
    }

    @Test("只认系统建的那几个位置：个人文件夹里的、启动盘上的；别处同名的文件夹照写真名，只看路径文字")
    func onlySystemFolders() {
        let h = Self.home
        #expect(FolderDisplayName.systemKey(h + "/Desktop", home: h) == "Desktop")
        #expect(FolderDisplayName.systemKey(h + "/Pictures/", home: h) == "Pictures")
        #expect(FolderDisplayName.systemKey(h + "/Public/Drop Box", home: h) == "Drop Box")
        #expect(FolderDisplayName.systemKey("/Applications/Utilities", home: h) == "Utilities")
        #expect(FolderDisplayName.systemKey(h + "/Desktop/Pictures", home: h) == nil)
        #expect(FolderDisplayName.systemKey("/Volumes/T7/Pictures", home: h) == nil)
        #expect(FolderDisplayName.systemKey(h + "/项目/Music", home: h) == nil)
        #expect(FolderDisplayName.systemKey(h, home: h) == nil)
        #expect(FolderDisplayName.name(ofPath: "/Volumes/T7/Pictures", home: h, volumes: [:]) == "Pictures")
        #expect(FolderDisplayName.name(ofPath: h + "/2026 秋 · 旅行", home: h, volumes: [:]) == "2026 秋 · 旅行")
        let pictures = FolderDisplayName.table["Pictures"] ?? "Pictures"
        #expect(FolderDisplayName.name(ofPath: h + "/Pictures", home: h, volumes: [:]) == pictures)
    }

    @Test("盘的根写卷名：启动盘、同名的第二张卡（挂载点是“EOS_DIGITAL 1”，卷名“EOS_DIGITAL”）；盘里面的文件夹照写真名（SB-222）")
    func volumeRoots() {
        let volumes = ["/": "Macintosh HD", "/Volumes/EOS_DIGITAL 1": "EOS_DIGITAL"]
        #expect(FolderDisplayName.name(ofPath: "/", home: Self.home, volumes: volumes) == "Macintosh HD")
        #expect(FolderDisplayName.name(ofPath: "/Volumes/EOS_DIGITAL 1/", home: Self.home, volumes: volumes) == "EOS_DIGITAL")
        #expect(FolderDisplayName.name(ofPath: "/Volumes/EOS_DIGITAL 1/DCIM", home: Self.home, volumes: volumes) == "DCIM")
    }

    @Test("同一层按显示的名字排（SB-13、SB-221）：和按显示名字比的结果一样，数字按大小；显示名一样时按真名，次序稳定")
    func sortsByDisplayName() {
        let h = Self.home
        let paths = [h + "/Pictures", h + "/Desktop", h + "/10", h + "/2", h + "/Documents", h + "/abc", h + "/Applications"]
        let sorted = FolderDisplayName.sorted(paths, home: h)
        let names = sorted.map { FolderDisplayName.name(ofPath: $0, home: h) }
        for (a, b) in zip(names, names.dropFirst()) { #expect(a.localizedStandardCompare(b) != .orderedDescending, "\(a) / \(b)") }
        #expect(sorted.firstIndex(of: h + "/2")! < sorted.firstIndex(of: h + "/10")!)
        #expect(SidebarTree.sortedPaths(paths, home: h) == sorted)
        for a in paths { for b in paths where a != b {
            #expect(FolderDisplayName.less(a, b, home: h) == (sorted.firstIndex(of: a)! < sorted.firstIndex(of: b)!))
        } }
    }

    @Test("边栏的子文件夹行、“⋯ 中间 N 层”的悬停写显示的名字；路径（行的身份）还是真名")
    func sidebarRows() {
        let h = Self.home
        var tree = SidebarTree(roots: [SidebarRoot(id: SidebarRootID(kind: .favorite, key: "home"), path: h, name: "t", symbol: "house")])
        tree.home = h
        let rootID = NodeID(root: SidebarRootID(kind: .favorite, key: "home"), path: h)
        tree.children[rootID] = .loaded([h + "/Pictures", h + "/Desktop", h + "/项目"])
        tree.userExpanded.insert(rootID)
        let rows = tree.rows().filter { if case .folder = $0.kind { true } else { false } }
        let pictures = FolderDisplayName.table["Pictures"] ?? "Pictures"
        let desktop = FolderDisplayName.table["Desktop"] ?? "Desktop"
        #expect(rows.contains { $0.name == pictures && $0.nodeID?.path == h + "/Pictures" })
        #expect(rows.contains { $0.name == desktop && $0.nodeID?.path == h + "/Desktop" })
        #expect(rows.contains { $0.name == "项目" })
        // 显示的顺序就是按显示名字排的顺序
        let shown = rows.dropFirst().compactMap { $0.nodeID?.path }
        #expect(shown == FolderDisplayName.sorted([h + "/Pictures", h + "/Desktop", h + "/项目"], home: h))
    }

    @Test("上一个 / 下一个文件夹按同样的顺序走（GO-12、SB-221）")
    func siblingOrder() {
        // 找同级时按真的个人文件夹认系统文件夹
        let h = NSHomeDirectory()
        let names = FolderDisplayName.sorted([h + "/Pictures", h + "/Desktop", h + "/Movies", h + "/项目"], home: h)
            .map { ($0 as NSString).lastPathComponent }
        for (i, name) in names.enumerated() {
            let next = BrowserModel.nextSiblingName(after: name, in: names, forward: true, parent: h)
            #expect(next == (i + 1 < names.count ? names[i + 1] : nil))
            let previous = BrowserModel.nextSiblingName(after: name, in: names, forward: false, parent: h)
            #expect(previous == (i > 0 ? names[i - 1] : nil))
        }
    }

    @Test("收藏里自己加的文件夹：存的名字就是文件夹名时写显示的名字；盘本身拖进来存的卷名照写")
    func favorites() {
        let h = Self.home
        let docs = SidebarFavorite(kind: .folder, path: h + "/Documents", name: "Documents")
        #expect(docs.displayName(home: h) == (FolderDisplayName.table["Documents"] ?? "Documents"))
        let card = SidebarFavorite(kind: .folder, path: "/Volumes/EOS_DIGITAL 1", name: "EOS_DIGITAL")
        #expect(card.displayName(home: h) == "EOS_DIGITAL")
        let plain = SidebarFavorite(kind: .folder, path: h + "/项目", name: "项目")
        #expect(plain.displayName(home: h) == "项目")
    }

    @Test("新建文件夹的重名检查、常用文件夹认目标用真名：“Pictures”和“图片”不算同名")
    func realNamesForChecks() {
        #expect(FolderName.problem("Pictures", existing: ["Pictures"]) == .duplicateFolder)
        #expect(FolderName.problem("图片", existing: ["Pictures"]) == nil)
    }
}
