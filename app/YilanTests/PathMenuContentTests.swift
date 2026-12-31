import Foundation
import Testing
@testable import Yilan

/// 路径菜单的内容（v0.8 FT18，技术方案第五部分 7.1，规格 GO-78 至 GO-82、GO-88）。
/// 全部用不存在的假路径和注入的卷表、卷名表：菜单只按路径文字算，碰盘的话这些路径什么也读不到，结果就会不对。
@MainActor
@Suite("路径菜单的内容（FT18）")
struct PathMenuContentTests {
    let home = "/Users/linxiao-fake-home"
    let boot = VolumeInfo(mountPoint: "/", name: "Macintosh HD", kind: .boot, readOnly: false, ejectable: false)
    let t7 = VolumeInfo(mountPoint: "/Volumes/T7 Shield", name: "T7 Shield", kind: .external, readOnly: false, ejectable: true)
    var names: [String: String] { ["/": "Macintosh HD", "/Volumes/T7 Shield": "T7 Shield"] }

    func make(_ path: String, keymap: Keymap = .standard, sidebarShown: Bool = false,
              canSwitch: Bool = true, canToggleSidebar: Bool = true) -> PathMenuContent {
        PathMenuContent.make(folder: URL(fileURLWithPath: path, isDirectory: true), volumes: [boot, t7], names: names, home: home,
                             keymap: keymap, sidebarShown: sidebarShown, canSwitch: canSwitch, canToggleSidebar: canToggleSidebar)
    }

    @Test("上层从上一级起一层层列到启动盘的根（GO-78 ④、GO-81）")
    func ancestorsToBootRoot() {
        let c = make(home + "/Pictures/2026 夏 · 旅行/02 海岸")
        #expect(c.current.name == "02 海岸")
        #expect(c.current.symbol == "folder")
        #expect(c.ancestors.map(\.url.path) == [
            home + "/Pictures/2026 夏 · 旅行", home + "/Pictures", home, "/Users", "/",
        ])
        #expect(c.ancestors.first?.name == "2026 夏 · 旅行")
        #expect(c.ancestors.last?.name == "Macintosh HD")
        // 图标：图片、个人文件夹用边栏收藏的同一个，盘根用卷的
        #expect(c.ancestors.map(\.symbol) == ["folder", "photo", "house", "folder", "internaldrive"])
        #expect(c.siblingEnabled)
        #expect(c.ancestorsEnabled)
    }

    @Test("外接盘上只列到这块盘的根为止，不往上列 /Volumes 和启动盘（GO-81）")
    func externalStopsAtVolumeRoot() {
        let c = make("/Volumes/T7 Shield/客户/婚礼")
        #expect(c.ancestors.map(\.url.path) == ["/Volumes/T7 Shield/客户", "/Volumes/T7 Shield"])
        #expect(c.ancestors.last?.name == "T7 Shield")
        #expect(c.ancestors.last?.symbol == "externaldrive")
    }

    @Test("卷表里没有的 /Volumes 下一层也当盘根")
    func unknownVolumeIsRoot() {
        let c = make("/Volumes/EOS_DIGITAL/DCIM")
        #expect(c.ancestors.map(\.url.path) == ["/Volumes/EOS_DIGITAL"])
        #expect(c.ancestors.first?.symbol == "externaldrive")
    }

    @Test("当前就是盘根：上层为空，上一个下一个是灰的（GO-82）")
    func atRoot() {
        for path in ["/", "/Volumes/T7 Shield"] {
            let c = make(path)
            #expect(c.ancestors.isEmpty)
            #expect(!c.siblingEnabled)
            #expect(c.ancestorsEnabled)
        }
        let entries = PathMenu.describe(make("/Volumes/T7 Shield"))
        // 没有上层时整组（连标题）都不列
        #expect(!entries.contains("上层文件夹"))
    }

    @Test("批量进行中：上一个下一个、上层各项都是灰的（GO-88 ①）")
    func batchDims() {
        let c = make(home + "/Pictures/2026 夏 · 旅行", canSwitch: false)
        #expect(!c.siblingEnabled)
        #expect(!c.ancestorsEnabled)
        #expect(!c.ancestors.isEmpty)
        let dump = PathMenu.describe(c)
        #expect(dump.contains("(灰)"))
    }

    @Test("“显示文件夹边栏”只在边栏没显示时有，铺满全屏时是灰的（GO-78 ⑤、GO-89）")
    func sidebarItem() {
        #expect(make("/Users").showsSidebarItem)
        #expect(!make("/Users", sidebarShown: true).showsSidebarItem)
        #expect(!make("/Users", canToggleSidebar: false).sidebarItemEnabled)
        #expect(make("/Users").sidebarItemEnabled)
    }

    @Test("菜单里写的键跟着“设置 › 快捷键”变（GO-80）")
    func keysFollowKeymap() {
        let standard = make("/Users/a/b")
        #expect(standard.keys.parent.map(PathMenu.describe) == "⌘↑")
        #expect(standard.keys.previous != nil)
        #expect(standard.keys.next != nil)
        #expect(standard.keys.sidebar != nil)

        var keymap = Keymap.standard
        keymap.overrides[.folderEnclosing] = [.char("u", 32, .command)]
        keymap.overrides[.folderNext] = []
        let changed = make("/Users/a/b", keymap: keymap)
        #expect(changed.keys.parent.map(PathMenu.describe) == "⌘U")
        #expect(changed.keys.next == nil)
        #expect(changed.keys.previous == standard.keys.previous)
    }

    @Test("菜单项的先后：当前 → 上一个下一个 → 上层 → 显示边栏（GO-78）")
    func entryOrder() {
        let dump = PathMenu.describe(make(home + "/Pictures/旅行"))
        let lines = dump.split(separator: "\n").map(String.init)
        #expect(lines.first == "✓ 旅行")
        #expect(lines.contains(T5.ui("## 上层文件夹", "## Enclosing Folders")))
        #expect(lines.last?.contains(T5.ui("显示文件夹边栏", "Show Folder Sidebar")) == true)
        let header = lines.firstIndex(of: T5.ui("## 上层文件夹", "## Enclosing Folders"))!
        // 上层第一项（上一级）带 ⌘↑
        #expect(lines[header + 1].contains("[⌘↑]"))
        #expect(!lines[header + 2].contains("[⌘↑]"))
    }

    @Test("名字很长时中间省略，悬停写全名")
    func longNameShortened() {
        let long = String(repeating: "很长的名字", count: 12)
        let short = PathMenu.shortened(long)
        #expect(short.count <= 36)
        #expect(short.contains("…"))
        #expect(PathMenu.shortened("02 海岸") == "02 海岸")
    }
}
