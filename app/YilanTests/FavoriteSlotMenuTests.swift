import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 边栏里设为常用文件夹（技术方案第三部分 2.10、6.1 SP9）：子菜单的行、小灰字、打勾、空位、整项变灰；
// 选了之后换掉这个位置、提示条、撤销（含原来是空位、设置页这期间又改过）；还不知道能不能写时在后台查。
// 对应 spec FV-88 至 FV-99、MN-12。会动设置的只用测试自己的 UserDefaults 套件，文件夹都在 /tmp 下现建

@MainActor
private func facts(_ url: URL, readOnly: Bool = false, writable: Bool? = nil, unreachable: Bool = false,
                   denied: Bool = false, missing: Bool = false) -> SidebarFolderFacts {
    SidebarFolderFacts(url: url, volumeReadOnly: readOnly, writable: writable, unreachable: unreachable, denied: denied, missing: missing)
}

/// /tmp 下现建一个空文件夹
private func tmpDir(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("fav-slot-\(UUID().uuidString)").appendingPathComponent(name)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("边栏里设为常用文件夹", .serialized)
@MainActor
struct FavoriteSlotMenuTests {
    @Test("FV-89、FV-90：已设的每个一行“第 N 个”，小灰字写它现在是什么，右边写这个位置的键；没设满时再加下一个空位“现在空着”")
    func rows() throws {
        let inbox = try tmpDir("修图师收件箱")
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修", .copy), FV.beside("不要")])
        let target = try tmpDir("修图师-小王")
        let item = m.favoriteSlotSubmenu(for: facts(target))
        #expect(item.title == String(localized: "设为常用文件夹"))
        #expect(item.enabled)
        let rows = try #require(item.submenu)
        #expect(rows.map(\.title) == [1, 2, 3].map { String(localized: "第 \($0) 个", comment: "FV-T37：设为常用文件夹子菜单的行；%lld 是第几个") })
        #expect(rows.map(\.note) == [
            String(localized: "现在是当前文件夹里的“\("精修")”"),
            String(localized: "现在是当前文件夹旁边的“\("不要")”"),
            String(localized: "现在空着"),
        ])
        #expect(rows.map(\.shortcut) == (1...3).map { MenuShortcut(key: "\($0)", option: true) })
        #expect(rows.map(\.action) == (0..<3).map { FileAction.setFavoriteSlot($0, target) })
        #expect(rows.allSatisfy { $0.enabled && $0.mark == nil })
        // 设满 3 个：三行，没有空位那一行；固定的写“现在是“名字””
        m.settings.favoriteFolders.append(FV.fixed(inbox, .copy))
        let full = try #require(m.favoriteSlotSubmenu(for: facts(target)).submenu)
        #expect(full.count == 3)
        #expect(full[2].note == String(localized: "现在是“\("修图师收件箱")”"))
        // 一个都没设：只有“第 1 个 现在空着”
        m.settings.favoriteFolders = []
        let empty = try #require(m.favoriteSlotSubmenu(for: facts(target)).submenu)
        #expect(empty.count == 1 && empty[0].note == String(localized: "现在空着"))
    }

    @Test("FV-97：这个文件夹已经是第 K 个（固定的）：三行都是灰的，第 K 个打勾；末尾有没有“/”都算同一个")
    func alreadySet() throws {
        let inbox = try tmpDir("修图师收件箱")
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修"), FV.fixed(inbox, .copy)])
        let rows = try #require(m.favoriteSlotSubmenu(for: facts(URL(fileURLWithPath: inbox.path + "/"))).submenu)
        #expect(rows.count == 3)
        #expect(rows.allSatisfy { !$0.enabled })
        #expect(rows.map(\.mark) == [nil, .all, nil])
        // 相对位置同名的不算（FV-98：子菜单只认固定的）
        let other = try tmpDir("精修")
        #expect(try #require(m.favoriteSlotSubmenu(for: facts(other)).submenu).allSatisfy { $0.enabled })
    }

    @Test("FV-95、SB-168、SB-169：只读的卷、知道不能写、连不上、没有权限访问、找不到、批量进行中、确认框开着：整项灰；还不知道能不能写的可以点（FV-96）")
    func gray() throws {
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修")])
        let url = try tmpDir("交付")
        #expect(m.favoriteSlotSubmenu(for: facts(url)).enabled)
        #expect(m.favoriteSlotSubmenu(for: facts(url, writable: true)).enabled)
        for f in [facts(url, readOnly: true), facts(url, writable: false), facts(url, unreachable: true),
                  facts(url, denied: true), facts(url, missing: true)] {
            #expect(!m.favoriteSlotSubmenu(for: f).enabled)
        }
        m.batchProgress = BatchProgress(kind: .move, total: 10)
        #expect(!m.favoriteSlotSubmenu(for: facts(url)).enabled)
        m.batchProgress = nil
        #expect(m.favoriteSlotSubmenu(for: facts(url)).enabled)
    }

    @Test("SP9、FV-91、FV-92：选“第 2 个” → 换成这个固定的文件夹，方式沿用、记着的名字保留；提示条带“⌘Z 撤销”；编辑菜单写“撤销“设为常用文件夹””")
    func replace() async throws {
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修", .copy), FV.beside("不要", .copy)])
        let target = try tmpDir("修图师-小王")
        // 经菜单选：perform 读摆出子菜单时边栏知道的状态
        let rows = try #require(m.favoriteSlotSubmenu(for: facts(target, writable: true)).submenu)
        m.perform(try #require(rows[1].action))
        #expect(await T5.waitFor { m.settings.favoriteFolders[1].place == .fixed })
        let slot = m.settings.favoriteFolders[1]
        #expect(slot.path == target.standardizedFileURL.path)
        #expect(slot.mode == .copy)                       // 方式沿用这个位置原来的（FV-91）
        #expect(slot.relativeName == "不要")               // 记着的相对位置的名字保留（FV-21）
        #expect(slot.displayName == "修图师-小王")
        #expect(m.settings.favoriteFolders[0] == FV.inside("精修", .copy))
        #expect(m.toast?.text == String(localized: "第 \(2) 个常用文件夹改成了“\("修图师-小王")”"))
        #expect(m.toast?.action == .undo)
        #expect(m.toast?.detail == String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接"))
        #expect(m.toast?.dotless == true)                 // 「⌘Z 撤销」前面不画圆点（画板 536）
        #expect(m.undoMenuTitle == String(localized: "撤销“设为常用文件夹”"))
        // 撤销：变回替换前的样子，提示条消失，不另出提示（FV-93）
        await m.undoLast()
        #expect(m.settings.favoriteFolders == [FV.inside("精修", .copy), FV.beside("不要", .copy)])
        #expect(m.toast == nil)
        #expect(!m.undoHistory.canUndo)
    }

    @Test("FV-91、FV-92、FV-93：设到空位 → 方式是移动，提示“设成了”；撤销去掉这一块")
    func emptySlot() async throws {
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修", .copy)])
        let target = try tmpDir("交付")
        m.setFavoriteSlot(1, folder: target, knownWritable: true)
        #expect(await T5.waitFor { m.settings.favoriteFolders.count == 2 })
        let slot = m.settings.favoriteFolders[1]
        #expect(slot.place == .fixed && slot.mode == .move && slot.displayName == "交付")
        #expect(m.toast?.text == String(localized: "第 \(2) 个常用文件夹设成了“\("交付")”"))
        await m.undoLast()
        #expect(m.settings.favoriteFolders == [FV.inside("精修", .copy)])
    }

    @Test("FV-93：替换之后、撤销之前在设置页又改了这个位置：撤销照样恢复成替换前的样子；原来是空位、那一块已经被改掉的，什么都不做")
    func undoAfterSettingsEdit() async throws {
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修", .copy)])
        let target = try tmpDir("交付")
        m.setFavoriteSlot(0, folder: target, knownWritable: true)
        #expect(await T5.waitFor { m.settings.favoriteFolders[0].place == .fixed })
        m.settings.favoriteFolders[0].mode = .move          // 设置页里改了方式
        await m.undoLast()
        #expect(m.settings.favoriteFolders == [FV.inside("精修", .copy)])
        // 原来是空位：设置页里把它换成了别的，撤销找不到一样的那一块，不动
        m.setFavoriteSlot(1, folder: target, knownWritable: true)
        #expect(await T5.waitFor { m.settings.favoriteFolders.count == 2 })
        m.settings.favoriteFolders[1] = FV.beside("不要")
        await m.undoLast()
        #expect(m.settings.favoriteFolders == [FV.inside("精修", .copy), FV.beside("不要")])
    }

    @Test("FV-96：打开菜单时还不知道能不能写，选了之后在后台查，查出不能写：什么都不变，出“是只读的”警告条，没有撤销记录")
    func unknownWritable() async throws {
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修")])
        m.favoriteSlotProbe = FavoriteFolders.Probe(isWritable: { _ in false }, same: { BrowserModel.sameFolder($0, $1) })
        let target = try tmpDir("只读的")
        let rows = try #require(m.favoriteSlotSubmenu(for: facts(target)).submenu)
        m.perform(try #require(rows[0].action))
        #expect(await T5.waitFor { m.toast != nil })
        #expect(m.toast?.text == String(localized: "“\("只读的")”是只读的，不能设为常用文件夹", comment: "设置：选的文件夹不能写（TF-T28）；%@ 是文件夹名"))
        #expect(m.toast?.tone == .warning)
        #expect(m.settings.favoriteFolders == [FV.inside("精修")])
        #expect(!m.undoHistory.canUndo)
        // 边栏已经知道能写的：不再查，照样换（knownWritable 为 true）
        m.setFavoriteSlot(0, folder: target, knownWritable: true)
        #expect(await T5.waitFor { m.settings.favoriteFolders[0].place == .fixed })
    }

    @Test("TF-12：经过替身 / 符号链接才认出是同一个已经设了的文件夹：什么都不变、不提示")
    func duplicateThroughLink() async throws {
        let real = try tmpDir("精选")
        let link = real.deletingLastPathComponent().appendingPathComponent("精选的链接")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.fixed(real), FV.inside("不要")])
        m.setFavoriteSlot(1, folder: link, knownWritable: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.settings.favoriteFolders == [FV.fixed(real), FV.inside("不要")])
        #expect(m.toast == nil && !m.undoHistory.canUndo)
    }

    @Test("FV-99：设置窗口开着时从边栏替换：设置页读的是同一份设置，名字框里不合法的草字不再挡住这一块")
    func settingsFollow() async throws {
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg"]), [FV.inside("精修")])
        var editor = FavoriteSettingsEditor()
        var list = m.settings.favoriteFolders
        editor.type("a/b", at: 0, in: &list)            // 名字框里打了不合法的
        #expect(editor.isInvalid(at: 0, in: m.settings.favoriteFolders))
        let target = try tmpDir("交付")
        m.setFavoriteSlot(0, folder: target, knownWritable: true)
        #expect(await T5.waitFor { m.settings.favoriteFolders[0].place == .fixed })
        #expect(!editor.isInvalid(at: 0, in: m.settings.favoriteFolders))
        #expect(m.settings.favoriteFolders[0].displayName == "交付")
    }

    @Test("边栏右键菜单里的“设为常用文件夹 ›”就是这一份；画成系统菜单时小灰字是 10.5 号、跟在名字后面，打勾的那一行是勾选状态")
    func sidebarMenu() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let m = try FV.model(folder, [FV.inside("精修"), FV.fixed(folder, .copy)])
        // 一层边栏里没有当前文件夹（临时文件夹）这一行（SB-227）：加进个人收藏，右键它那一行
        _ = m.sidebar.addFavorites([URL(fileURLWithPath: folder.path, isDirectory: true)])
        let id = try #require(m.sidebar.list.rows().first { $0.isCurrent }?.nodeID)
        let entry = try #require(m.sidebarMenu(for: id).last)
        guard case .favoriteSlots(let item) = entry.kind else {
            Issue.record("最后一项不是“设为常用文件夹 ›”")
            return
        }
        #expect(item == m.favoriteSlotSubmenu(for: m.sidebarFolderFacts(id)))
        let menu = SidebarPanel.contextMenu(m, id)
        let sub = try #require(menu.items.last?.submenu)
        #expect(sub.items.count == 3)
        let second = sub.items[1]
        #expect(second.state == .on)
        let title = try #require(second.attributedTitle)
        #expect(title.string.hasPrefix(String(localized: "第 \(2) 个", comment: "FV-T37：设为常用文件夹子菜单的行；%lld 是第几个")))
        #expect(title.string.hasSuffix(String(localized: "现在是“\(FavoriteFolders.menuName(folder.lastPathComponent))”")))
        let noteFont = title.attribute(.font, at: title.length - 1, effectiveRange: nil) as? NSFont
        #expect(noteFont?.pointSize == 10.5)
        #expect(second.keyEquivalent == "2" && second.keyEquivalentModifierMask == .option)
    }
}
