import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// v0.8 第一部分 K4（技术方案 3.10、第 7 节 ShortcutDisplayTests；spec KC-134 至 KC-147、KC-148 至 KC-163、KC-165 至 KC-170）：
// 改键以后，菜单栏和右键菜单写的键、`keyboardShortcut(for:)`、速查表、悬停提示、筛选面板底部、提示卡片、“标签…”面板都跟着变。
// 模型用自己的一份按键数据（`BrowserModel.keymapStore`），不动全局那一份；只有“马上变”那一条临时改全局再改回来。

@MainActor
private func abc() throws -> KeyLayout {
    try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
}

/// 默认数据上改几个键：评 5 星 → P；绿色标签加 8；评 1 星只剩小键盘 1；向右旋转删光
@MainActor
private func changed() throws -> Keymap {
    let layout = try abc()
    var k = Keymap.standard
    k = k.assigning(.char("p", 35), to: .rate5, layout: layout)
    k = k.assigning(.digit(8), to: .tagGreen, layout: layout)
    k.setKeys([.code(83)], for: .rate1)
    k.setKeys([], for: .rotateRight)
    return k
}

@MainActor
private func model(_ keymap: Keymap) throws -> BrowserModel {
    let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"]))
    m.keymapStore = KeymapStore(keymap: keymap, layout: try abc())
    return m
}

private func submenu(_ items: [FileMenuItem], _ title: String) -> [FileMenuItem]? {
    items.first { $0.title == title }?.submenu
}

private func capTexts(_ row: ShortcutCatalog.Row) -> [String] {
    row.items.compactMap { if case .cap(let t, _) = $0 { t } else { nil } }
}

@Suite("快捷键：菜单、速查表、悬停提示跟着按键数据变（K4）", .serialized)
@MainActor
struct ShortcutDisplayTests {
    @Test("菜单栏「文件」和右键菜单：评 5 星写 P；绿色换成 8 写 8；只剩小键盘的不写；没有键的不写（KC-137、KC-142、KC-136）")
    func fileMenus() throws {
        let m = try model(try changed())
        for context in [FileMenuContext.menuBarFile, .single] {
            let items = m.fileMenu(context)
            let rating = try #require(submenu(items, String(localized: "评星")), "\(context)")
            let key = { (n: Int) in rating.first { $0.action == .rate(n) }?.shortcut }
            #expect(rating.contains { $0.action == .rate(1) })
            #expect(key(5) == MenuShortcut(key: "p"))
            #expect(key(1) == nil)          // 小键盘 1 写不出来，后面没有键（KC-142）
            #expect(key(3) == MenuShortcut(key: "3"))
            #expect(key(0) == MenuShortcut(key: "0"))
        }
        let tags = try #require(submenu(m.fileMenu(.menuBarFile), String(localized: "标签")))
        let colors = tags.filter { item in item.action.map { if case .tag(.color) = $0 { true } else { false } } ?? false }
        #expect(colors[3].shortcut == MenuShortcut(key: "8"))   // 绿色的 ⌃4 换成了 8（一个动作一个键，8.37 KO-01）
        // 向右旋转删光了：菜单项照样在、照样能点，只是不写键（KC-37、KC-136）
        let rotate = m.fileMenu(.menuBarFile).first { $0.action == .rotateRight }
        #expect(rotate != nil && rotate?.shortcut == nil)
        // 菜单栏的 SwiftUI 快捷键
        let k = try changed()
        #expect(k.keyboardShortcut(for: .rate5) == KeyboardShortcut("p", modifiers: []))
        #expect(k.keyboardShortcut(for: .rate1) == nil && k.keyboardShortcut(for: .rotateRight) == nil)
        #expect(k.keyboardShortcut(for: .tagGreen) == KeyboardShortcut("8", modifiers: []))
    }

    @Test("评 1 星换成小键盘 1：菜单写不出来，不写键；换成 Q 写 Q（KC-142、8.37 KO-15）；移到废纸篓写 ⌫")
    func keypadSkipped() throws {
        var k = Keymap.standard
        k.setKeys([.code(83)], for: .rate1)
        k.setKeys([.char("q", 12)], for: .rate2)
        let m = try model(k)
        let rating = try #require(submenu(m.fileMenu(.single), String(localized: "评星")))
        #expect(rating.first { $0.action == .rate(1) }?.shortcut == nil)
        #expect(rating.first { $0.action == .rate(2) }?.shortcut == MenuShortcut(key: "q"))
        #expect(m.fileMenu(.menuBarFile).first { $0.action == .trash }?.shortcut == .delete)
    }

    @Test("图标视图空白处：画廊视图那一项写“画廊视图 ↔ 图标视图”现在的键，没有键不写；放大 / 缩小缩略图跟着 zoom.in / zoom.out（KC-139、KC-144）")
    func gridBlank() throws {
        var k = Keymap.standard
        k.setKeys([.char("v", 9)], for: .viewToggleMode)
        k.setKeys([.char("=", 24, [.option])], for: .zoomIn)
        let m = try model(k)
        m.setViewMode(.grid)
        let entries = m.gridBlankMenuEntries()
        #expect(entries.first { $0.title == String(localized: "画廊视图") }?.shortcut == MenuShortcut(key: "v"))
        #expect(entries.first { $0.title == String(localized: "放大缩略图") }?.shortcut == MenuShortcut(key: "=", option: true))
        k.setKeys([], for: .viewToggleMode)
        m.keymapStore = KeymapStore(keymap: k, layout: try abc())
        #expect(m.gridBlankMenuEntries().first { $0.title == String(localized: "画廊视图") }?.shortcut == nil)
    }

    @Test("常用文件夹：键写在这个文件夹选的方式那一项上（移动 → 移动到，复制 → 复制到），改了键跟着变（KC-145）")
    func favorites() throws {
        var k = Keymap.standard
        k.setKeys([.code(KeyCode.functionKeys[12])], for: .favorite2)   // F13
        let settings = T5.settings()
        settings.favoriteFolders = [FavoriteFolder(place: .beside, name: "精选", mode: .move),
                                    FavoriteFolder(place: .beside, name: "不要", mode: .copy)]
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg"]), settings: settings)
        m.keymapStore = KeymapStore(keymap: k, layout: try abc())
        let items = m.favoriteMenuItems(.single)
        let moves = items.filter { item in item.action.map { if case .moveToFavorite = $0 { true } else { false } } ?? false }
        let copies = items.filter { item in item.action.map { if case .copyToFavorite = $0 { true } else { false } } ?? false }
        #expect(moves[0].shortcut == MenuShortcut(key: "1", option: true) && copies[0].shortcut == nil)
        #expect(moves[1].shortcut == nil && copies[1].shortcut == KeyCode.functionKeys[12].f13Menu)
    }

    @Test("改完马上变（KC-135）：全局的按键数据换了，MenuShortcut.for、速查表、悬停提示立刻是新的；改回默认一起变回去（KC-134）")
    func live() throws {
        let store = KeymapStore.shared
        let old = store.keymap
        defer { store.apply(old) }
        store.apply(try changed())
        #expect(MenuShortcut.for(.rate5) == MenuShortcut(key: "p"))
        #expect(ShortcutCatalog.current.first { $0.id == "评星" }?.rows.count == 6)
        #expect(Shortcuts.help("向右旋转", .rotateRight) == "向右旋转")
        store.apply(.standard)
        #expect(MenuShortcut.for(.rate5) == MenuShortcut(key: "5"))
        #expect(ShortcutCatalog.current.first { $0.id == "评星" }?.rows.count == 2)
    }

    @Test("悬停提示：有键写“名字（键）”，键换了跟着换；没有键只写名字、不带括号；英文是“Name (Key)”（KC-165、8.37 KO-17）")
    func help() throws {
        let layout = try abc()
        var k = Keymap.standard
        #expect(Shortcuts.help("信息", .info, keymap: k, layout: layout) == String(localized: "\("信息")（\("I")）"))
        k.setKeys([.char("i", 34, [.option])], for: .info)
        #expect(Shortcuts.help("信息", .info, keymap: k, layout: layout) == String(localized: "\("信息")（\("⌥I")）"))
        k.setKeys([], for: .info)
        #expect(Shortcuts.help("信息", .info, keymap: k, layout: layout) == "信息")
        // 绿色标签 ⌃4 换成 8：写 8
        k = k.assigning(.digit(8), to: .tagGreen, layout: layout)
        let green = Shortcuts.help("绿", .tagGreen, keymap: k, layout: layout)
        #expect(green.contains("8") && !green.contains("⌃4"))
        // 上一个换成 D：写 D，不再写 ←
        k = k.assigning(.char("d", 2), to: .goPrevious, layout: layout)
        #expect(Shortcuts.help("上一个", .goPrevious, keymap: k, layout: layout) == String(localized: "\("上一个")（\("D")）"))
        #expect(Shortcuts.help("上一个", .goPrevious, keymap: .standard, layout: layout) == String(localized: "\("上一个")（\("←")）"))
        // 英文的格式
        let en = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(en.localizedString(forKey: "%@（%@）", value: nil, table: nil) == "%1$@ (%2$@)")
        #expect(en.localizedString(forKey: "信息", value: nil, table: nil) == "Info")
        #expect(en.localizedString(forKey: "关闭信息面板", value: nil, table: nil) == "Close Info Panel")
    }

    @Test("筛选面板底部：⌘F 跟着“打开 / 关闭筛选面板”变；没有键写“数字键选星级 · Esc 关闭”（KC-170）")
    func filterFooter() throws {
        let layout = try abc()
        var k = Keymap.standard
        #expect(FilterPanel.footerText(k, layout: layout) == String(localized: "数字键选星级 · \("⌘F") 开关 · Esc 关闭"))
        k.setKeys([.char("f", 3, [.control, .option])], for: .filterPanel)
        #expect(FilterPanel.footerText(k, layout: layout).contains("⌃⌥F"))
        k.setKeys([], for: .filterPanel)
        #expect(FilterPanel.footerText(k, layout: layout) == String(localized: "数字键选星级 · Esc 关闭"))
    }

    @Test("提示卡片：“快捷键有变化”写现在的键，没有键写“未设置”；“0.5 的新变化”的 G 跟着变（KC-168）")
    func hintCards() throws {
        let layout = try abc()
        let standard = HintCardView.shortcutsChangedText(.standard, layout: layout)
        #expect(KeycapText.segments(standard).filter { if case .key = $0 { true } else { false } }
            == ["1", "5", "0", "0", "1", "Z", "⌘0", "⌘9"].map(KeycapText.Segment.key))
        let k = try changed()
        let text = HintCardView.shortcutsChangedText(k, layout: layout)
        #expect(text.contains("[\(String(localized: "小键盘 \("1")"))]–[P]"))
        var none = Keymap.standard
        none.setKeys([], for: .zoomToggle)
        #expect(HintCardView.shortcutsChangedText(none, layout: layout).contains("[\(ShortcutCatalog.unsetText)]"))
        none.setKeys([.char("v", 9)], for: .viewToggleMode)
        #expect(HintCardView.whatsNewText(none, layout: layout) == String(localized: "按 \("V") 切换到图标视图，一屏看很多张，可以选中多张一起删除或拷贝。在图片上点右键能直接操作。"))
    }

    @Test("“标签…”面板每行右边写这种颜色现在排在前面的键；没有键不写（KC-139）")
    func tagsPanel() throws {
        var k = Keymap.standard
        k.setKeys([.digit(6)], for: .tagRed)
        k.setKeys([], for: .tagOrange)
        let m = try model(k)
        let rows = m.tagsPanelRows
        #expect(rows[0].keyText == "6")
        #expect(rows[1].keyText == nil)
        #expect(rows[2].keyText == "⌃3")
    }

    @Test("速查表：都是默认键时评星、标签合成一行；改过一个就拆开，改过的键是强调色（KC-150、KC-151、KC-160）")
    func cheatSheetMerge() throws {
        let layout = try abc()
        let standard = ShortcutCatalog.sections(.standard, layout: layout)
        let rating = try #require(standard.first { $0.id == "评星" })
        #expect(rating.rows.map(\.id) == ["评 1–5 星", "清除星级"])
        #expect(rating.rows[0].items == [.cap("1", .normal), .dash, .cap("5", .normal)])
        let tags = try #require(standard.first { $0.id == "标签" })
        #expect(tags.rows[0].items == [.cap("⌃1", .normal), .dash, .cap("⌃7", .normal)])
        let k = try changed()
        let split = ShortcutCatalog.sections(k, layout: layout)
        let r = try #require(split.first { $0.id == "评星" })
        #expect(r.rows.count == 6)
        #expect(r.rows[4].items == [.cap("P", .changed)])
        #expect(r.rows[0].items == [.cap(String(localized: "小键盘 \("1")"), .changed)])
        let t = try #require(split.first { $0.id == "标签" })
        #expect(t.rows.count == 8)
        #expect(t.rows[3].items == [.cap("8", .changed)])
    }

    @Test("速查表：一行几个动作按顺序写各自的键（← → 换成 A D 就写 A D，↑ ↓ 不写）；有一个没键就拆开，没键的写“未设置”；右上角的 ? 跟着变（KC-158、KC-159、KC-161、KC-162、8.37 KO-16）")
    func cheatSheetRows() throws {
        let layout = try abc()
        var k = Keymap.standard
        k = k.assigning(.char("a", 0), to: .goPrevious, layout: layout)
        k = k.assigning(.char("d", 2), to: .goNext, layout: layout)
        k.setKeys([], for: .videoForward5)
        let s = ShortcutCatalog.sections(k, layout: layout)
        let browse = try #require(s.first { $0.id == "浏览" })
        #expect(capTexts(browse.rows[0]) == ["A", "D"])
        #expect(capTexts(try #require(ShortcutCatalog.sections(.standard, layout: layout).first { $0.id == "浏览" }).rows[0]) == ["←", "→"])
        let video = try #require(s.first { $0.id == "视频" })
        let ids = video.rows.map(\.id)
        #expect(ids.contains("快退 5 秒") && ids.contains("快进 5 秒") && !ids.contains("快退 / 快进 5 秒"))
        #expect(video.rows.first { $0.id == "快进 5 秒" }?.items == [.cap(ShortcutCatalog.unsetText, .unset)])
        // 尽量做没做的行不出现（KC-154、KC-157）
        let folders = try #require(s.first { $0.id == "文件夹" })
        #expect(folders.rows.contains { $0.id == "后退 / 前进" } == BuildFeature.backForward.isBuilt)
        // ⌘↓ 是固定键，“上一级文件夹”下面一行，普通键帽（GF-41a、KC-154）
        let fids = folders.rows.map(\.id)
        let up = try #require(fids.firstIndex(of: "上一级文件夹"))
        #expect(fids[up + 1] == "进入文件夹")
        #expect(folders.rows[up + 1].items == [.cap("⌘↓", .normal)])
        #expect(folders.rows[up + 1].title == String(localized: "cheatSheet.row.enterFolder"))
        let files = try #require(s.first { $0.id == "文件" })
        #expect(files.rows.contains { $0.id == "拷贝文件名" } == BuildFeature.copyFileNames.isBuilt)
        #expect(files.rows.last?.id == "撤销")
    }
}

private extension UInt16 {
    /// F13 在菜单上写的样子（AppKit 的功能键字符）
    var f13Menu: MenuShortcut? { KeyStroke.code(self).menuShortcut }
}
