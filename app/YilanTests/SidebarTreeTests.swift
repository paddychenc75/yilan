import Foundation
import Testing
@testable import Yilan

// v0.8 SidebarTree（纯值类型，技术方案 A4）：选根、只展开一条路径、读过的层显示全部、当前文件夹保持收起、
// 点只列路径那层的三角、收起再展开、离开时收拾、隐藏文件夹在路径上照样显示、20 层深、排序、三角、说明行、键盘可走的行
// （SB-13、SB-14、SB-50、SB-69 至 SB-79、SB-184、SB-190、GO-34）

private func favorite(_ id: String, _ path: String, _ name: String) -> SidebarRoot {
    SidebarRoot(id: SidebarRootID(kind: .favorite, key: id), path: path, name: name, symbol: "folder")
}

private func volume(_ mp: String, _ name: String) -> SidebarRoot {
    SidebarRoot(id: SidebarRootID(kind: .volume, key: mp), path: mp, name: name, symbol: "sdcard", ejectable: true)
}

private let homeRoot = favorite("home", "/Users/a", "a")
private let pictures = favorite("pictures", "/Users/a/Pictures", "图片")
private let desktop = favorite("desktop", "/Users/a/Desktop", "桌面")
private let card = volume("/Volumes/EOS_DIGITAL", "EOS_DIGITAL")

private func tree(_ roots: [SidebarRoot] = [homeRoot, pictures, desktop, card]) -> SidebarTree { SidebarTree(roots: roots) }

/// 只看文件夹行：缩进 + 名字 + 三角（▸ 收起、▾ 展开、空格 没有）+ 当前（*）
private func outline(_ t: SidebarTree) -> [String] {
    t.rows().compactMap { row in
        switch row.kind {
        case .header(let g): return g == .favorites ? "# 个人收藏" : "# 位置"
        case .note(_, let n): return String(repeating: "  ", count: row.depth) + "(\(n))"
        case .fold(_, let count): return String(repeating: "  ", count: row.depth) + "⋯\(count)"
        case .folder:
            let mark = switch row.disclosure { case .none: " "; case .collapsed: "▸"; case .expanded: "▾" }
            return String(repeating: "  ", count: row.depth) + mark + row.name + (row.isCurrent ? " *" : "")
        }
    }
}

private func node(_ root: SidebarRoot, _ path: String) -> NodeID { NodeID(root: root.id, path: path) }

@Suite("边栏：文件夹树")
struct SidebarTreeTests {
    @Test("当前文件夹在树里出现两次（“图片”在收藏里，又在展开着的个人文件夹下面）：只有实际所在的那一行（收藏里的“图片”）高亮（SB-223，2026-12-15 验收时补）")
    func onlyActualRowIsCurrent() {
        var t = tree()
        t.home = "/Users/a"
        t.children[node(homeRoot, "/Users/a")] = .loaded(["/Users/a/Pictures", "/Users/a/项目"])
        t.userExpanded.insert(node(homeRoot, "/Users/a"))
        t.setCurrent("/Users/a/Pictures")
        let current = t.rows().filter(\.isCurrent)
        #expect(current.count == 1)
        #expect(current.first?.nodeID == node(pictures, "/Users/a/Pictures"))
        // 更深的一层也一样：只在“图片”那棵里高亮，个人文件夹下面用户自己展开着的那一份不高亮
        t.children[node(homeRoot, "/Users/a/Pictures")] = .loaded(["/Users/a/Pictures/2026"])
        t.userExpanded.insert(node(homeRoot, "/Users/a/Pictures"))
        t.setCurrent("/Users/a/Pictures/2026")
        #expect(t.rows().filter(\.isCurrent).map(\.nodeID) == [node(pictures, "/Users/a/Pictures/2026")])
    }

    @Test("选根：路径最长的；一样长取收藏里靠前的；都不是就临时用本机磁盘，回到某一项下面后拿掉（SB-71、SB-72、GO-34）")
    func pickRoot() {
        let roots = [homeRoot, pictures, desktop, card]
        #expect(SidebarRootPicker.pick(path: "/Users/a/Pictures/2026", roots: roots)?.id == pictures.id)
        #expect(SidebarRootPicker.pick(path: "/Users/a/Movies", roots: roots)?.id == homeRoot.id)
        #expect(SidebarRootPicker.pick(path: "/Volumes/EOS_DIGITAL/DCIM", roots: roots)?.id == card.id)
        #expect(SidebarRootPicker.pick(path: "/Volumes/EOS_DIGITAL 1/DCIM", roots: roots) == nil)
        let twin = favorite("pictures2", "/Users/a/Pictures", "Pictures")
        #expect(SidebarRootPicker.pick(path: "/Users/a/Pictures/x", roots: [homeRoot, pictures, twin])?.id == pictures.id)
        var t = tree()
        t.setCurrent("/Users/Shared/活动照片")
        #expect(t.bootRoot?.path == "/")
        #expect(t.currentRoot == t.bootRoot?.id)
        // “/Users”“/Users/Shared”写系统本地化的名字，和访达一样（中文界面“用户”“共享”，SB-221，2026-12-15 验收时补）
        let users = FolderDisplayName.name(ofPath: "/Users"), shared = FolderDisplayName.name(ofPath: "/Users/Shared")
        #expect(outline(t) == ["# 个人收藏", "▸a", "▸图片", "▸桌面", "# 位置", "▾Macintosh HD", "  ▾\(users)", "    ▾\(shared)", "      ▸活动照片 *", "▸EOS_DIGITAL"])
        t.setCurrent("/Users/a/Pictures/2026")
        #expect(t.bootRoot == nil)
        #expect(!outline(t).contains("▾Macintosh HD"))
    }

    @Test("只展开一条路径：每层只列路径经过的那一个，当前文件夹自己收起，灰色高亮（SB-69、SB-70、SB-73）")
    func onePath() {
        var t = tree()
        t.setCurrent("/Users/a/Pictures/2026 秋 · 旅行/精修")
        #expect(t.currentRoot == pictures.id)
        #expect(outline(t) == ["# 个人收藏", "▸a", "▾图片", "  ▾2026 秋 · 旅行", "    ▸精修 *", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
        #expect(t.state(node(pictures, "/Users/a/Pictures")) == .pathOnly("/Users/a/Pictures/2026 秋 · 旅行"))
        #expect(t.state(node(pictures, "/Users/a/Pictures/2026 秋 · 旅行/精修")) == .unread)
    }

    @Test("当前文件夹就是根：那一行高亮、收起")
    func currentIsRoot() {
        var t = tree()
        t.setCurrent("/Users/a/Pictures/")
        #expect(outline(t)[2] == "▸图片 *")
    }

    @Test("路径上已经读过的层照常显示全部（SB-70）")
    func loadedLayerShowsAll() {
        var t = tree()
        let pic = node(pictures, "/Users/a/Pictures")
        let did1 = t.expand(pic)
        #expect(did1)
        t.beginLoading(pic, token: 1)
        t.finishLoading(pic, token: 1, .loaded(["/Users/a/Pictures/b", "/Users/a/Pictures/a", "/Users/a/Pictures/2026"]))
        t.setCurrent("/Users/a/Pictures/b/c")
        #expect(outline(t) == ["# 个人收藏", "▸a", "▾图片", "  ▸2026", "  ▸a", "  ▾b", "    ▸c *", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
    }

    @Test("点只列路径那层的三角：这时才读，列出全部，保持展开；读的时候路径那一个还在（SB-74）")
    func pathOnlyTriangle() {
        var t = tree()
        t.setCurrent("/Users/a/Pictures/2026/精修")
        let pic = node(pictures, "/Users/a/Pictures")
        let did2 = t.toggle(pic)
        #expect(did2)
        t.beginLoading(pic, token: 7)
        #expect(outline(t).contains("  ▾2026"))
        let did3 = t.finishLoading(pic, token: 7, .loaded(["/Users/a/Pictures/2026", "/Users/a/Pictures/2025"]))
        #expect(did3)
        #expect(outline(t) == ["# 个人收藏", "▸a", "▾图片", "  ▸2025", "  ▾2026", "    ▸精修 *", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
        // 列全的一层：收起；再展开，列出全部，不用再读（SB-75）
        let did4 = t.toggle(pic)
        #expect(!did4)
        #expect(outline(t)[2] == "▸图片")
        let did5 = t.toggle(pic)
        #expect(!did5)
        #expect(outline(t)[3] == "  ▸2025")
    }

    @Test("离开时收拾：只列路径的层退回没读过，自动展开去掉；用户自己展开的不动（A4）")
    func leaveCleansUp() {
        var t = tree()
        let deskNode = node(desktop, "/Users/a/Desktop")
        t.expand(deskNode)
        t.beginLoading(deskNode, token: 1)
        t.finishLoading(deskNode, token: 1, .loaded(["/Users/a/Desktop/客户"]))
        t.setCurrent("/Users/a/Pictures/2026/精修")
        t.setCurrent("/Volumes/EOS_DIGITAL/DCIM")
        #expect(t.state(node(pictures, "/Users/a/Pictures")) == .unread)
        #expect(t.state(node(pictures, "/Users/a/Pictures/2026")) == .unread)
        #expect(!t.isExpanded(node(pictures, "/Users/a/Pictures")))
        #expect(t.isExpanded(deskNode))
        #expect(outline(t) == ["# 个人收藏", "▸a", "▸图片", "▾桌面", "  ▸客户", "# 位置", "▾EOS_DIGITAL", "  ▸DCIM *"])
    }

    @Test("欢迎页：没有高亮，不自动展开（SB-78）")
    func welcome() {
        var t = tree()
        t.setCurrent("/Users/a/Pictures/2026")
        t.setCurrent(nil)
        #expect(t.current == nil)
        #expect(!t.rows().contains { $0.isCurrent })
        #expect(outline(t) == ["# 个人收藏", "▸a", "▸图片", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
    }

    @Test("路径经过隐藏文件夹或包：只为这一条路径显示；离开后不再显示（SB-77）")
    func hiddenOnPath() {
        var t = tree()
        let home = node(homeRoot, "/Users/a")
        t.expand(home)
        t.beginLoading(home, token: 1)
        t.finishLoading(home, token: 1, .loaded(["/Users/a/Pictures", "/Users/a/Movies"]))   // 列子文件夹时“照片图库.photoslibrary”不在
        t.setCurrent("/Users/a/Movies/片子.fcpbundle/渲染")
        #expect(outline(t) == ["# 个人收藏", "▾a", "  ▾Movies", "    ▾片子.fcpbundle", "      ▸渲染 *", "  ▸Pictures",
                               "▸图片", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
        t.setCurrent("/Users/a/Movies")
        #expect(!outline(t).contains { $0.contains("片子.fcpbundle") })
    }

    @Test("20 层深：自动展开时中间 17 层折成一行，当前文件夹显示在第 3 层的缩进；点开后 20 层都显示（SB-184，2026-12-15 通栏）")
    func deep() {
        var t = tree()
        let parts = (1...20).map { "层\($0)" }
        t.setCurrent("/Volumes/EOS_DIGITAL/" + parts.joined(separator: "/"))
        let rows = t.rows().filter(\.isKeyboardSelectable)
        let last = rows.last { $0.isCurrent }
        #expect(last?.depth == 3)
        #expect(last?.name == "层20")
        #expect(rows.contains { if case .fold(_, 17) = $0.kind { true } else { false } })
        t.unfold()
        let all = t.rows().filter(\.isKeyboardSelectable)
        #expect(all.last { $0.isCurrent }?.depth == 20)
    }

    @Test("三角：没读过的一律画；读过、没有子文件夹的不画（SB-14）")
    func triangles() {
        var t = tree()
        let deskNode = node(desktop, "/Users/a/Desktop")
        t.expand(deskNode)
        t.beginLoading(deskNode, token: 3)
        t.finishLoading(deskNode, token: 3, .loaded([]))
        #expect(outline(t).contains(" 桌面"))
        #expect(outline(t).contains("▸图片"))
    }

    @Test("0.2 秒后才出“正在读取…”；收起后读完的结果扔掉；刷新时先留着旧的（SB-107、SB-109、SB-119）")
    func loadingNote() {
        var t = tree()
        let pic = node(pictures, "/Users/a/Pictures")
        t.expand(pic)
        t.beginLoading(pic, token: 1)
        #expect(outline(t) == ["# 个人收藏", "▸a", "▾图片", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
        let did6 = t.revealLoadingNote(pic, token: 1)
        #expect(did6)
        #expect(outline(t)[3] == "  (loading)")
        // 收起：结果回来时对不上，扔掉
        t.collapse(pic)
        let did7 = t.finishLoading(pic, token: 1, .loaded(["/Users/a/Pictures/x"]))
        #expect(!did7)
        #expect(t.state(pic) == .unread)
        // 读好以后刷新：旧的留着，0.2 秒后说明行在旧的上面
        t.expand(pic)
        t.beginLoading(pic, token: 2)
        t.finishLoading(pic, token: 2, .loaded(["/Users/a/Pictures/x"]))
        t.beginLoading(pic, token: 3)
        let did8 = t.revealLoadingNote(pic, token: 2)
        #expect(!did8)
        t.revealLoadingNote(pic, token: 3)
        #expect(Array(outline(t)[2...4]) == ["▾图片", "  (loading)", "  ▸x"])
        t.finishLoading(pic, token: 3, .loaded(["/Users/a/Pictures/x", "/Users/a/Pictures/y"]))
        #expect(Array(outline(t)[2...4]) == ["▾图片", "  ▸x", "  ▸y"])
    }

    @Test("没有权限、连不上、找不到：说明行；再点重读（SB-97、SB-99、SB-110、SB-62）")
    func failures() {
        var t = tree()
        let deskNode = node(desktop, "/Users/a/Desktop")
        let did9 = t.expand(deskNode)
        #expect(did9)
        t.beginLoading(deskNode, token: 1)
        t.finishLoading(deskNode, token: 1, .denied)
        #expect(Array(outline(t)[3...4]) == ["▾桌面", "  (denied)"])
        // 收起再点：重读，不缓存“没有权限”
        t.collapse(deskNode)
        let did10 = t.expand(deskNode)
        #expect(did10)
        let cardNode = card.nodeID
        t.expand(cardNode)
        t.beginLoading(cardNode, token: 2)
        t.finishLoading(cardNode, token: 2, .unreachable)
        #expect(outline(t).last == "  (unreachable)")
        t.beginLoading(cardNode, token: 3)
        t.finishLoading(cardNode, token: 3, .missing)
        #expect(outline(t).last == "  (missing)")
    }

    @Test("“图片”被移出收藏：当前文件夹在“图片”下面时从个人文件夹展开（SB-190）")
    func favoriteRemoved() {
        var t = tree()
        t.setCurrent("/Users/a/Pictures/2026")
        #expect(t.currentRoot == pictures.id)
        t.setRoots([homeRoot, desktop, card])
        #expect(t.currentRoot == homeRoot.id)
        #expect(outline(t) == ["# 个人收藏", "▾a", "  ▾Pictures", "    ▸2026 *", "▸桌面", "# 位置", "▸EOS_DIGITAL"])
    }

    @Test("“位置”一个都没有时只有组标题；组标题、说明行不是键盘能走的行（SB-50、SB-67）")
    func headersAndKeyboard() {
        var t = tree([homeRoot])
        #expect(outline(t) == ["# 个人收藏", "▸a", "# 位置"])
        let home = homeRoot.nodeID
        t.expand(home)
        t.beginLoading(home, token: 1)
        t.revealLoadingNote(home, token: 1)
        #expect(t.rows().count == 4)
        #expect(t.keyboardRows().map(\.name) == ["a"])
    }

    @Test("子文件夹按名字排：“2”在“10”前、不分大小写（SB-13）")
    func order() {
        #expect(SidebarTree.sortedPaths(["/x/10", "/x/2", "/x/b", "/x/A"]) == ["/x/2", "/x/10", "/x/A", "/x/b"])
    }

    @Test("同一个文件夹在两棵树里：展开状态不串，节点身份带着根")
    func twoTrees() {
        var t = tree()
        let viaHome = node(homeRoot, "/Users/a/Pictures")
        let viaPictures = pictures.nodeID
        #expect(viaHome != viaPictures)
        t.expand(viaPictures)
        #expect(!t.isExpanded(viaHome))
    }
}

// v0.8 第六部分第 0 步：从 GridChromeTests 挪过来（knownSubfolders 跟着边栏的树挪进了 SidebarModel，乙删树时一起删）
@Suite("空文件夹卡片：边栏读过的层有没有子文件夹")
struct SidebarKnownSubfoldersTests {
    @Test("有没有子文件夹：边栏读过按边栏的结论，没读过返回 nil 交给第一层查看（UI-84）")
    func subfolderGuess() {
        #expect(SidebarModel.knownSubfolders(.unread) == nil)
        #expect(SidebarModel.knownSubfolders(.loading(token: 1, noteVisible: false, previous: nil)) == nil)
        #expect(SidebarModel.knownSubfolders(.pathOnly("02 仪式")) == true)
        #expect(SidebarModel.knownSubfolders(.loaded(["02 仪式", "03 晚宴"])) == true)
        #expect(SidebarModel.knownSubfolders(.loaded([])) == false)
        #expect(SidebarModel.knownSubfolders(.loading(token: 1, noteVisible: false, previous: [])) == false)
        #expect(SidebarModel.knownSubfolders(.denied) == false)
        #expect(SidebarModel.knownSubfolders(.unreachable) == false)
        #expect(SidebarModel.knownSubfolders(.missing) == false)
    }
}
