import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 通栏：很深的目录中间折起来（技术方案第四部分第 8 节，画板 539）。
// 树（纯值类型）的规则：什么时候折、折哪几层、拍平成什么样、点开、点开过不再折、用户自己点开的不折、改名、删掉；
// 模型：刷新不改变折叠、监视不碰折起来的层；键盘：↑↓ 停在折叠行不打开、回车 / → 展开、← 不动、⇧⌘R 不动、⇥ 离开不打开。
// 对应 spec SB-70、SB-131、SB-134、SB-136、SB-142、SB-184、SB-210 至 SB-220。

private let nas = SidebarRoot(id: SidebarRootID(kind: .volume, key: "/Volumes/studio-nas"), path: "/Volumes/studio-nas",
                              name: "studio-nas", symbol: "externaldrive", ejectable: true)
private let pictures = SidebarRoot(id: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/a/Pictures", name: "图片", symbol: "photo")

/// 画板 539 ① 的路径：studio-nas / 2026 / 客户 / 婚礼 / 2026-10-12 张三 李四 / 精修 / 选片 第一轮（第 6 层）
private let wedding = "/Volumes/studio-nas/2026/客户/婚礼/2026-10-12 张三 李四/精修/选片 第一轮"

private func tree() -> SidebarTree { SidebarTree(roots: [pictures, nas]) }

private func id(_ path: String, _ root: SidebarRoot = nas) -> NodeID { NodeID(root: root.id, path: path) }

/// 从“位置”组标题往下：缩进（层级）+ 名字；折叠行写成“⋯ N：名字 › 名字”
private func locations(_ t: SidebarTree) -> [String] {
    let rows = t.rows()
    guard let start = rows.firstIndex(where: { $0.kind == .header(.locations) }) else { return [] }
    return rows[(start + 1)...].map { row in
        let pad = String(repeating: "  ", count: row.depth)
        switch row.kind {
        case .fold(_, let count): return pad + "⋯\(count)：" + (row.hint ?? "")
        case .note(_, let n): return pad + "(\(n))"
        default: return pad + row.name + (row.isCurrent ? " *" : "")
        }
    }
}

/// 一层层建路径：root / 第 1 层 / … / 第 n 层
private func deepPath(_ levels: Int) -> String {
    (1...levels).reduce("/Volumes/studio-nas") { $0 + "/L\($1)" }
}

@Suite("边栏：很深的目录中间折起来")
struct SidebarFoldTreeTests {
    @Test("SB-210 ①、SB-211：第 4 层不折；第 5 层折 2 层（只留最上两层和最下两层）；门槛固定 5")
    func threshold() {
        #expect(SidebarTree.foldMinLevel == 5)
        var t = tree()
        t.setCurrent(deepPath(4))
        #expect(t.visibleFold == nil)
        #expect(!t.rows().contains { $0.isFold })
        #expect(locations(t) == ["studio-nas", "  L1", "    L2", "      L3", "        L4 *"])

        t.setCurrent(deepPath(5))
        #expect(t.visibleFold?.hidden.map(\.path) == [deepPath(2), deepPath(3)])
        #expect(locations(t) == ["studio-nas", "  L1", "    ⋯2：L2 › L3", "    L4", "      L5 *"])
    }

    @Test("画板 539 ①：折“客户 / 婚礼 / 2026-10-12 张三 李四”3 层；看得见的是 studio-nas、2026、折叠行、精修、选片 第一轮，层级 0、1、2、2、3（SB-212）")
    func board539() throws {
        var t = tree()
        t.setCurrent(wedding)
        #expect(locations(t) == ["studio-nas", "  2026", "    ⋯3：客户 › 婚礼 › 2026-10-12 张三 李四", "    精修", "      选片 第一轮 *"])
        let fold = try #require(t.rows().first { $0.isFold })
        // 身份是折起来的第一层（第 2 层那个文件夹），键盘能停（SB-220）
        #expect(fold.nodeID == id("/Volumes/studio-nas/2026/客户"))
        #expect(fold.isKeyboardSelectable)
        #expect(t.isFold(id("/Volumes/studio-nas/2026/客户")))
        #expect(!t.isFold(id("/Volumes/studio-nas/2026")))
        #expect(t.keyboardRows().map(\.name).suffix(5) == ["studio-nas", "2026", fold.name, "精修", "选片 第一轮"])
        // 折叠只影响画出来的行：树里每一层照样只列着路径（SB-70）
        #expect(t.state(id("/Volumes/studio-nas/2026/客户")) == .pathOnly("/Volumes/studio-nas/2026/客户/婚礼"))
        // 精修（当前文件夹的上一级）照常展开、只列路径；当前文件夹收起
        let rows = t.rows()
        #expect(rows.first { $0.name == "精修" }?.disclosure == .expanded)
        #expect(rows.first { $0.name == "选片 第一轮" }?.disclosure == .collapsed)
    }

    @Test("SB-184：20 层深：中间 17 层折成一行，看得见的是组里那一项、第 1 层、折叠行、第 19 层、第 20 层")
    func twentyLevels() {
        var t = tree()
        t.setCurrent(deepPath(20))
        #expect(locations(t).count == 5)
        #expect(locations(t)[2].hasPrefix("    ⋯17：L2 › L3"))
        #expect(locations(t)[3] == "    L19")
        #expect(locations(t)[4] == "      L20 *")
        // 点开后 20 层都显示，每层一行
        t.unfold()
        #expect(locations(t).count == 21)
        #expect(!t.rows().contains { $0.isFold })
    }

    @Test("SB-210 ②：第 1 层或中间某层已经列全过（读过）就不折")
    func loadedLayerKeepsAll() {
        var t = tree()
        t.children[id("/Volumes/studio-nas/2026")] = .loaded(["/Volumes/studio-nas/2026/客户", "/Volumes/studio-nas/2026/家里"])
        t.setCurrent(wedding)
        #expect(t.visibleFold == nil)
        #expect(locations(t).contains("    家里"))

        var u = tree()
        u.children[id("/Volumes/studio-nas/2026/客户/婚礼")] = .loaded(["/Volumes/studio-nas/2026/客户/婚礼/2026-10-12 张三 李四"])
        u.setCurrent(wedding)
        #expect(u.visibleFold == nil)
    }

    @Test("SB-216：要折的某一层是用户自己展开过的（记住的展开状态里有它）就不折；用户一层层点开的多深都不折")
    func userExpandedNotFolded() {
        var t = tree()
        t.userExpanded.insert(id("/Volumes/studio-nas/2026/客户/婚礼"))
        t.setCurrent(wedding)
        #expect(t.visibleFold == nil)

        // 当前文件夹在浅处，用户自己一层层点开到很深：只有自动展开会折
        var u = tree()
        u.setCurrent("/Volumes/studio-nas/2026")
        var walk = "/Volumes/studio-nas/2026"
        for part in ["客户", "婚礼", "2026-10-12 张三 李四", "精修", "选片 第一轮"] {
            u.children[id(walk)] = .loaded([walk + "/" + part])
            u.expand(id(walk))
            walk += "/" + part
        }
        #expect(!u.rows().contains { $0.isFold })
        #expect(locations(u).last == "            选片 第一轮")
    }

    @Test("SB-214、SB-215：点开后中间几层原地展开、当前文件夹不变；这次运行内再自动展开到同一条路径不再折，换到别的很深的路径照样折")
    func unfoldStaysThisSession() {
        var t = tree()
        t.setCurrent(wedding)
        let before = t.rows()
        t.unfold()
        #expect(t.current == wedding)
        #expect(locations(t) == ["studio-nas", "  2026", "    客户", "      婚礼", "        2026-10-12 张三 李四", "          精修",
                                 "            选片 第一轮 *"])
        // 折叠行原来那一行变成第 2 层那个文件夹（身份一样，键盘选中的行不用换）
        let foldIndex = before.firstIndex { $0.isFold }!
        #expect(t.rows()[foldIndex].nodeID == before[foldIndex].nodeID)
        // 点开不算用户自己展开过的层（不进记住的展开状态，SB-79）
        #expect(t.userExpanded.isEmpty)

        t.setCurrent(deepPath(3))
        t.setCurrent(wedding)
        #expect(t.visibleFold == nil)
        // 同一条路径往下更深：要折的几层里有点开过的，整条照常显示
        t.setCurrent(wedding + "/甲")
        #expect(t.visibleFold == nil)
        // 别的路径：照样折
        t.setCurrent(deepPath(7))
        #expect(t.visibleFold?.hidden.count == 4)
        // 退出再打开一览（新的树）：重新按 SB-210 判断
        var fresh = tree()
        fresh.setCurrent(wedding)
        #expect(fresh.visibleFold != nil)
    }

    @Test("SB-216：第 1 层的三角被点了（这一层列全）时折叠行同时展开、算点开过；读屏或 ⌥ 点展开了折起来的某一层也一样")
    func touchingUnfolds() {
        var t = tree()
        t.setCurrent(wedding)
        let reads = t.toggle(id("/Volumes/studio-nas/2026"))   // 只列着路径的第 1 层：这时才读它
        #expect(reads)
        #expect(t.visibleFold == nil)
        #expect(t.unfoldedThisSession.contains(id("/Volumes/studio-nas/2026/客户/婚礼")))
        #expect(!t.rows().contains { $0.isFold })

        var u = tree()
        u.setCurrent(wedding)
        u.expand(id("/Volumes/studio-nas/2026/客户/婚礼"))
        #expect(u.visibleFold == nil)
        #expect(!u.rows().contains { $0.isFold })
        u.setCurrent(wedding)
        #expect(u.visibleFold == nil)

        // 点组里那一项（第 0 层）的三角不算
        var v = tree()
        v.setCurrent(wedding)
        _ = v.toggle(id("/Volumes/studio-nas"))
        #expect(v.visibleFold != nil)
    }

    @Test("SB-218：折起来的某一层或当前文件夹改名：折叠行按新的路径重新算，悬停里的名字跟着变；点开过的改名后照样不折")
    func renamed() {
        var t = tree()
        t.setCurrent(wedding)
        t.currentPathRenamed(from: "/Volumes/studio-nas/2026/客户/婚礼", to: "/Volumes/studio-nas/2026/客户/婚礼 2026")
        #expect(t.current == "/Volumes/studio-nas/2026/客户/婚礼 2026/2026-10-12 张三 李四/精修/选片 第一轮")
        #expect(locations(t)[2] == "    ⋯3：客户 › 婚礼 2026 › 2026-10-12 张三 李四")

        t.unfold()
        t.currentPathRenamed(from: "/Volumes/studio-nas/2026/客户", to: "/Volumes/studio-nas/2026/客户们")
        #expect(t.visibleFold == nil)
        #expect(t.unfoldedThisSession.contains(id("/Volumes/studio-nas/2026/客户们/婚礼 2026")))

        // 路径变浅到门槛以下：不折
        var u = tree()
        u.setCurrent(wedding)
        u.setCurrent("/Volumes/studio-nas/2026/客户/婚礼/2026-10-12 张三 李四")
        #expect(u.visibleFold == nil)
    }

    @Test("SB-218：折起来的某一层被删了（不再硬画出来）：不画折叠行，也不指向不存在的层")
    func deletedMiddle() {
        var t = tree()
        t.setCurrent(wedding)
        t.unpin(inside: "/Volumes/studio-nas/2026/客户/婚礼")
        #expect(t.visibleFold == nil)
        #expect(!t.rows().contains { $0.isFold })
    }

    @Test("收起第 1 层（← 或点三角收起）后折叠不再画；收藏里那一棵也照样折（第 0 层是收藏里的那一项）")
    func collapseAnchorAndFavorites() {
        var t = tree()
        t.setCurrent(wedding)
        t.collapse(id("/Volumes/studio-nas/2026"))
        #expect(t.visibleFold == nil)
        #expect(locations(t) == ["studio-nas", "  2026"])

        var u = tree()
        u.setCurrent("/Users/a/Pictures/2026/客户/婚礼/张三/精修")
        #expect(u.visibleFold?.anchor == id("/Users/a/Pictures/2026", pictures))
        #expect(u.visibleFold?.hidden.map { ($0.path as NSString).lastPathComponent } == ["客户", "婚礼"])
    }
}

// MARK: - 模型：点开、刷新、监视

/// 很深的路径在“图片”下面：图片 / 2026 / 客户 / 婚礼 / 张三 / 精修 / 选片（第 6 层）
private let deep = "/Users/t/Pictures/2026/客户/婚礼/张三/精修/选片"
private let picturesRoot = SidebarRootID(kind: .favorite, key: "pictures")
private func pic(_ path: String) -> NodeID { NodeID(root: picturesRoot, path: path) }

@Suite("边栏：折叠行的模型和键盘", .serialized)
@MainActor
struct SidebarFoldModelTests {
    private func model(_ disk: FakeSidebarDisk = FakeSidebarDisk()) -> (SidebarModel, () -> [String]) {
        let (m, _) = makeSidebar(disk)
        var opened: [String] = []
        m.openFolder = { opened.append($0.path) }
        m.keyOpenDelay = .milliseconds(60)
        m.currentFolderDidChange(URL(fileURLWithPath: deep))
        return (m, { opened })
    }

    @Test("SB-214：点折叠行：原地展开，不读盘、不打开文件夹、当前文件夹不变；双击也只算一次")
    func clickUnfolds() async {
        let disk = FakeSidebarDisk()
        let (m, opened) = model(disk)
        #expect(m.tree.visibleFold != nil)
        let revision = m.revision
        m.unfold()
        m.unfold()   // 第二次什么都不发生
        await settle(m)
        #expect(m.tree.visibleFold == nil)
        #expect(m.revision == revision + 1)
        #expect(opened().isEmpty)
        #expect(m.tree.current == deep)
        #expect(disk.touched.isEmpty)
    }

    @Test("SB-218：⌘R 刷新不会把折着的读开、也不会把点开过的折回去；刷新前后行一样")
    func refreshKeepsFold() async {
        let disk = FakeSidebarDisk()
        let (m, _) = model(disk)
        let before = m.tree.rows()
        m.refresh()
        await settle(m)
        #expect(m.tree.rows() == before)
        #expect(!disk.touched.contains { $0.hasPrefix("/Users/t/Pictures/2026/") })
        m.unfold()
        let unfolded = m.tree.rows()
        m.refresh()
        await settle(m)
        #expect(m.tree.rows() == unfolded)
        #expect(!m.tree.rows().contains { $0.isFold })
    }

    @Test("SB-218：监视只看读过并展开着的层：折起来的层不监视，点开前后监视的层一样多")
    func watchersIgnoreFold() async throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-fold-\(UUID().uuidString)")
        let chain = "a/b/c/d/e/f"
        try FileManager.default.createDirectory(at: base.appendingPathComponent(chain), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let home = VolumeTable.normalized(base.standardizedFileURL.path)
        let defaults = UserDefaults(suiteName: "yilan.fold.test.\(UUID().uuidString)")!
        var io = SidebarIO.live
        io.volumes = { VolumeSnapshot(volumes: [], boot: nil) }
        let m = SidebarModel(store: SidebarStore(defaults: defaults), io: io, home: home)
        m.restoreDelay = .seconds(3600)
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: home + "/" + chain))
        await settle(m)
        let fold = try #require(m.tree.visibleFold)
        #expect(fold.hidden.map { ($0.path as NSString).lastPathComponent } == ["b", "c", "d"])
        let watched = m.watchedPaths
        #expect(fold.hidden.allSatisfy { !watched.contains($0.path) })
        m.unfold()
        await settle(m)
        #expect(m.watchedPaths == watched)
    }

    @Test("SB-134、SB-220：↑↓ 会停在折叠行上，停下不打开任何东西（前一行还在等的打开也取消）")
    func arrowsStopOnFold() async throws {
        let (m, opened) = model()
        m.enterKeyboardFocus()
        #expect(m.keyboardSelection?.path == deep)
        m.moveKeyboardSelection(down: false)   // 精修：开始等 0.5 秒
        #expect(m.keyboardSelection?.path == "/Users/t/Pictures/2026/客户/婚礼/张三/精修")
        m.moveKeyboardSelection(down: false)   // 折叠行
        #expect(m.keyboardSelectionIsFold)
        #expect(m.keyboardSelection == pic("/Users/t/Pictures/2026/客户"))
        #expect(m.pendingKeyOpen == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(opened().isEmpty)
        #expect(m.tree.visibleFold != nil)
        // 再往上是第 1 层
        m.moveKeyboardSelection(down: false)
        #expect(m.keyboardSelection?.path == "/Users/t/Pictures/2026")
        m.moveKeyboardSelection(down: true)
        #expect(m.keyboardSelectionIsFold)
    }

    @Test("SB-136、SB-220：折叠行上按 → 等于点它，选中的行落在展开出来的第 2 层那个文件夹上、不打开；按 ← 不动")
    func rightLeftOnFold() async throws {
        let (m, opened) = model()
        m.enterKeyboardFocus()
        m.moveKeyboardSelection(down: false)
        m.moveKeyboardSelection(down: false)
        #expect(m.keyboardSelectionIsFold)
        m.collapseKeyboardSelection()
        #expect(m.tree.visibleFold != nil)
        #expect(m.keyboardSelectionIsFold)
        m.expandKeyboardSelection()
        #expect(m.tree.visibleFold == nil)
        #expect(!m.keyboardSelectionIsFold)
        #expect(m.keyboardSelection == pic("/Users/t/Pictures/2026/客户"))
        #expect(m.tree.keyboardRows().contains { $0.kind == .folder(pic("/Users/t/Pictures/2026/客户")) })
        #expect(m.keyboardFocus)
        try await Task.sleep(for: .milliseconds(150))
        #expect(opened().isEmpty)
    }
}

// MARK: - 分发：回车、⇥、⇧⌘R

@MainActor
private func key(_ code: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = []) throws -> NSEvent {
    var flags = mods
    if KeyCode.isPositional(code), code != KeyCode.tab, code != KeyCode.escape, code != KeyCode.returnKey,
       code != KeyCode.delete, !KeyCode.digitRow.contains(code) { flags.insert(.function) }
    return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                         context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                         isARepeat: false, keyCode: code))
}

@Suite("边栏：折叠行的按键分发", .serialized)
@MainActor
struct SidebarFoldKeysTests {
    /// 打开样张的模型，边栏的当前文件夹摆成一条很深的路径（只按路径文字，不碰盘）
    private func browser(_ path: String = deep) throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "harbor_night.png"]))
        m.sidebar.keyOpenDelay = .seconds(60)
        // 边栏显示着（不依赖“没存过时显示”的默认值，v0.8 第二轮界面改成默认收起，UI-01）
        m.sidebar.userWantsVisible = true
        m.sidebar.currentFolderDidChange(URL(fileURLWithPath: path))
        return m
    }

    /// ⇥ 进边栏，再按两次 ↑ 停到折叠行
    private func toFold(_ m: BrowserModel) throws {
        #expect(m.handleKey(try key(KeyCode.tab)))
        #expect(m.handleKey(try key(KeyCode.up)))
        #expect(m.handleKey(try key(KeyCode.up)))
        #expect(m.sidebar.keyboardSelectionIsFold)
    }

    @Test("SB-220、SB-131：折叠行上按回车：原地展开，焦点留在边栏，不打开；在别的行上回车照旧回到图片")
    func returnUnfolds() throws {
        let m = try browser()
        let folder = m.folderURL
        try toFold(m)
        let hidden = m.sidebar.tree.visibleFold?.hidden.first
        #expect(m.sidebar.keyboardSelection == hidden)
        #expect(m.handleKey(try key(KeyCode.returnKey)))
        #expect(m.sidebarHasKeyboardFocus)
        #expect(m.sidebar.tree.visibleFold == nil)
        // 选中的行落在展开出来的那个文件夹上（折叠行原来的身份），它现在是普通文件夹行
        #expect(m.sidebar.keyboardSelection == hidden)
        #expect(m.sidebar.tree.keyboardRows().contains { $0.kind == .folder(hidden!) })
        #expect(m.folderURL == folder)
        #expect(m.sidebar.pendingKeyOpen == nil)
        // 这时选中的是普通文件夹行：回车回到图片（等着的打开没有，什么都不开）
        #expect(m.handleKey(try key(KeyCode.returnKey)))
        #expect(!m.sidebarHasKeyboardFocus)
        #expect(m.folderURL == folder)
    }

    @Test("SB-142、SB-220：选中折叠行时 ⇧⌘R 没有反应；⇥ 离开、不打开；→ 等于点它")
    func revealAndTab() throws {
        let m = try browser()
        let folder = m.folderURL
        try toFold(m)
        #expect(m.handleKey(try key(15, "r", [.command, .shift])))
        #expect(m.sidebar.keyboardSelectionIsFold)
        #expect(m.sidebarHasKeyboardFocus)
        #expect(m.handleKey(try key(KeyCode.tab)))
        #expect(!m.sidebarHasKeyboardFocus)
        #expect(m.folderURL == folder)
        #expect(m.sidebar.tree.visibleFold != nil)

        try toFold(m)
        #expect(m.handleKey(try key(KeyCode.right)))
        #expect(m.sidebar.tree.visibleFold == nil)
        #expect(m.sidebarHasKeyboardFocus)
    }
}

@Suite("边栏：折叠行在界面里的身份")
struct SidebarFoldItemTests {
    @Test("SB-161、SB-217、DR-05：折叠行没有文件夹身份（不弹右键菜单、不接拖放、不能拖出去），但键盘能停在它上面")
    @MainActor
    func noFolderIdentity() throws {
        var t = SidebarTree(roots: [nas])
        t.setCurrent(wedding)
        let row = try #require(t.rows().first { $0.isFold })
        guard case .fold(let id, _) = row.kind else { Issue.record("不是折叠行"); return }
        let item = SidebarItem(key: .fold(id), row: row)
        #expect(item.nodeID == nil)
        #expect(item.selectionID == id)
        #expect(item.isFold)
    }
}

@Suite("边栏：折叠行的文字")
struct SidebarFoldTextTests {
    @Test("SB-T36、SB-T37：“中间 3 层”；悬停和读屏“折起来的 3 层：客户 › 婚礼 › 2026-10-12 张三 李四”")
    @MainActor
    func texts() {
        #expect(SidebarFoldCell.title(count: 3) == String(localized: "中间 \(3) 层"))
        let help = SidebarFoldCell.help(count: 3, names: "客户 › 婚礼 › 2026-10-12 张三 李四")
        #expect(help.contains("客户 › 婚礼 › 2026-10-12 张三 李四"))
        #expect(help.contains("3"))
    }
}
