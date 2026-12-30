import AppKit
import Foundation
import Testing
@testable import Yilan

// 菜单结构（v0.6 spec CM、MB；设计稿 302 方案 A、303–308）：分组和顺序，以及菜单快照。
// v0.7 去掉了简洁模式（spec SM-01），菜单只有一种

/// 一项的简写：分隔线「—」，操作写操作名，子菜单写「▸标题」，色点一排写「色点」；按住 ⌥ 的备用项写成「copy/⌥copyPath」
@MainActor
private func tokens(_ items: [FileMenuItem]) -> [String] {
    items.map { item in
        switch item.kind {
        case .separator: "—"
        case .action(let a): item.alternate.map { "\(a)/⌥\($0.action)" } ?? "\(a)"
        case .submenu, .openWithMenu: "▸" + item.title
        case .tagRow: "色点"
        case .header: "小标题:" + item.title   // v0.7「打开方式」分两段时的小标题（只在子菜单里）
        }
    }
}

/// 某个场合用户看到的菜单
@MainActor
private func designed(_ m: BrowserModel, _ context: FileMenuContext) -> [FileMenuItem] {
    m.fileMenu(context)
}

private let openWith = "▸" + String(localized: "打开方式")
/// v0.8 SP-36、MN-19、MN-20：右键菜单在色点一排上面多「评星 ›」（负责人 2026-12-14 定）
private let rateMenu = "▸" + String(localized: "评星")

@MainActor
private func galleryModel(_ name: String) async throws -> BrowserModel {
    let dir = try MetaFixtures.copy(["aurora.jpg", "river.mp4", "IMG_2034.jpg"])
    let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
    try (Data(repeating: 7, count: 4096) + jpeg + Data(repeating: 7, count: 8192)).write(to: dir.appendingPathComponent("DSC_0001.x3f"))
    let m = try T5.model(dir)
    m.select(m.items.firstIndex { $0.name == name })
    _ = await T5.waitFor { m.displayedItem == m.current }
    return m
}

@Suite("菜单结构：方案 A 的分组和顺序")
struct MenuStructureTests {
    @Test("画廊 · 图片（CM-01）：拷贝组 → 拿去用 → 旋转 / 编辑 / 信息 → 复制 / 移动 → 标记 → 移到废纸篓")
    @MainActor
    func galleryImage() async throws {
        let m = try await galleryModel("aurora.jpg")
        #expect(tokens(designed(m, .single)) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            // v0.7 菜单总表 MN-20 / MN-26 加项，负责人 2026-12-07 同意：「显示信息」下面插入铺满窗口、幻灯片播放
            "rotateLeft", "rotateRight", "addFrame", "toggleInfo", "toggleFill", "toggleSlideshow", "—",
            "copyTo", "moveTo", "—",
            rateMenu, "色点", "tagsPanel", "—",
            "trash",
        ])
        // 快捷键只是显示（CM-18）：新项目没有快捷键
        let items = designed(m, .single)
        for action in [FileAction.setWallpaper, .share, .tagsPanel] {
            #expect(items.first { $0.action == action }?.shortcut == nil)
        }
        #expect(items.first { $0.title == String(localized: "打开方式") }?.shortcut == nil)
    }

    @Test("画廊 · RAW（CM-03）：旋转后面是「导出为 JPEG ⇧⌘E」")
    @MainActor
    func galleryRaw() async throws {
        let m = try await galleryModel("DSC_0001.x3f")
        _ = await T5.waitFor { m.showingCameraPreview }
        let items = designed(m, .single)
        #expect(tokens(items) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            // v0.7 菜单总表 MN-20 / MN-26 加项，负责人 2026-12-07 同意：「显示信息」下面插入铺满窗口、幻灯片播放
            "rotateLeft", "rotateRight", "addFrame", "exportJPEG", "toggleInfo", "toggleFill", "toggleSlideshow", "—",
            "copyTo", "moveTo", "—",
            rateMenu, "色点", "tagsPanel", "—",
            "trash",
        ])
        #expect(items.first { $0.action == .exportJPEG }?.shortcut == MenuShortcut(key: "e", command: true, shift: true))
    }

    @Test("画廊 · 视频（CM-04）：条目同图片；设为桌面壁纸置灰")
    @MainActor
    func galleryVideo() async throws {
        let m = try await galleryModel("river.mp4")
        let items = designed(m, .single)
        // v0.7 VT-31 视频多存当前画面一组，负责人 2026-12-07 同意：视频单独写一份，其余条目同图片
        #expect(tokens(items) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "rotateLeft", "rotateRight", "addFrame", "toggleInfo", "toggleFill", "toggleSlideshow", "—",
            "saveFrame", "copyFrame", "—",
            "copyTo", "moveTo", "—",
            rateMenu, "色点", "tagsPanel", "—",
            "trash",
        ])
        #expect(items.first { $0.action == .setWallpaper }?.enabled == false)
        #expect(items.first { $0.action == .share }?.enabled == true)
        #expect(items.first { $0.action == .rotateLeft }?.enabled == true)
    }

    @Test("图标视图 · 选中一张（CM-08）和多选（CM-09）")
    @MainActor
    func grid() async throws {
        let m = try await galleryModel("aurora.jpg")
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        #expect(tokens(designed(m, .gridItem)) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            // v0.7 菜单总表 MN-20 / MN-26 加项，负责人 2026-12-07 同意：单张时「显示信息」下面插入幻灯片播放
            "addFrame", "toggleInfo", "toggleSlideshow", "—",
            "copyTo", "moveTo", "—",
            rateMenu, "色点", "tagsPanel", "—",
            "trash",
        ])
        m.gridClick(try #require(m.items.first { $0.name == "DSC_0001.x3f" }).url, command: false, shift: false)
        #expect(tokens(designed(m, .gridItem)).prefix(10) == [
            "reveal", "copy/⌥copyPath", "—", "setWallpaper", "share", openWith, "—", "addFrame", "exportJPEG", "toggleInfo",
        ])
        m.selectAllInGrid()
        let multi = designed(m, .gridItem)
        #expect(tokens(multi) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "addFrame", "—",
            "copyTo", "moveTo", "—",
            rateMenu, "色点", "tagsPanel", "—",
            "trash",
        ])
        let n = m.grid.selection.count
        #expect(multi.first { $0.action == .setWallpaper }?.enabled == false)
        #expect(multi.first { $0.action == .copy }?.alternate?.title == String(localized: "拷贝 \(n) 个文件路径"))
        // 「保护」这一版仍然没有（MN-11）
        #expect(!multi.contains { $0.title.hasPrefix(String(localized: "保护")) })
    }

    @Test("「⋯」菜单（CM-17）：「拷贝文件路径」仍单独一行；v0.8.1 只在最下面加「快捷键」（KE2）")
    @MainActor
    func more() async throws {
        let m = try await galleryModel("aurora.jpg")
        #expect(tokens(designed(m, .more)) == ["reveal", "copy", "copyPath", "—", "trash", "—", "open", "cheatSheet"])
        let raw = try await galleryModel("DSC_0001.x3f")
        _ = await T5.waitFor { raw.showingCameraPreview }
        #expect(tokens(designed(raw, .more)) == ["reveal", "copy", "copyPath", "—", "exportJPEG", "trash", "—", "open", "cheatSheet"])
    }

    @Test("菜单栏「文件」（MB-01、MB-04）：评星、标签一组（没有「保护」，MN-11）；拷贝文件路径仍单独一行 ⌥⌘C；导出为 JPEG 列出，没有编辑（v0.8.1）")
    @MainActor
    func menuBarFile() async throws {
        let m = try await galleryModel("aurora.jpg")
        let items = designed(m, .menuBarFile)
        // v0.8 NF-01、MN-01：最上面一组「新建文件夹…」「用所选项新建文件夹…」
        #expect(tokens(items) == [
            // v0.8 MN-01：「打开最近使用」下面单独一组新建文件夹的两项（菜单栏自己加的分隔线在它们上面）
            "newFolder", "newFolderWithSelection", "—",
            "▸" + String(localized: "评星"), "▸" + String(localized: "标签"), "—",
            "reveal", "copyPath", "copyFileNames", "—",
            "setWallpaper", "share", openWith, "—",
            "rotateRight", "rotateLeft", "exportJPEG", "—",
            "copyTo", "moveTo", "—",
            "trash",
        ])
        // v0.8 SP1：「拷贝文件名」默认没有键（SP-18）
        #expect(items.first { $0.action == .copyFileNames }?.shortcut == nil)
        #expect(items.first { $0.action == .copyPath }?.shortcut == MenuShortcut(key: "c", command: true, option: true))
        // 标签子菜单：⌃1–⌃7、清除全部标签 ⌃0、标签…（MB-02）
        let tags = try #require(items.first { $0.title == String(localized: "标签") }?.submenu)
        #expect(tokens(tags) == TagColor.displayOrder.map { "\(FileAction.tag(.color($0)))" } + ["—", "clearTags", "—", "tagsPanel"])
        #expect(tags.prefix(7).map(\.title) == TagColor.displayOrder.map(m.colorTagName))
        #expect(tags.first?.shortcut == MenuShortcut(key: "1", control: true))
        #expect(tags.first { $0.action == .clearTags }?.shortcut == MenuShortcut(key: "0", control: true))
    }

    @Test("MN-01 至 MN-03、MN-14：「新建文件夹… ⇧⌘N」「用所选项新建文件夹… ⌃⌘N」在「文件」最前面，键读按键数据；右键菜单里没有（MN-21）")
    @MainActor
    func newFolderItems() async throws {
        let m = try await galleryModel("aurora.jpg")
        let items = m.fileMenu(.menuBarFile)
        #expect(items.prefix(2).map(\.title) == [String(localized: "新建文件夹…"), String(localized: "用所选项新建文件夹…")])
        #expect(items[0].shortcut == MenuShortcut(key: "n", command: true, shift: true))
        #expect(items[1].shortcut == MenuShortcut(key: "n", command: true, control: true))
        for context in [FileMenuContext.single, .gridItem, .more] {
            #expect(!m.fileMenu(context).contains { $0.action == .newFolder || $0.action == .newFolderWithSelection })
        }
    }

    @Test("FV-80 至 FV-85：常用文件夹一组先三个移动、再三个复制；键在每块选的方式那一项上；相对位置的后面跟小灰字，固定的没有；检查期间灰")
    @MainActor
    func favoriteGroup() async throws {
        let inbox = FileManager.default.temporaryDirectory.appendingPathComponent("修图师收件箱")
        let m = try FV.model(try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"]),
                             [FV.inside("精修", .copy), FV.beside("不要", .move), FV.fixed(inbox, .copy)])
        for context in [FileMenuContext.single, .gridItem, .menuBarFile] {
            if context == .gridItem {
                m.setViewMode(.grid)
                m.gridClick(try #require(m.items.first).url, command: false, shift: false)
            }
            let all = m.fileMenu(context)
            let start = try #require(all.firstIndex { $0.action == .moveToFavorite(0) })
            let group = Array(all[start..<(start + 6)])
            #expect(all[start - 1].isSeparator && all[start + 6].isSeparator, "\(context)")
            #expect(group.map(\.title) == [
                String(localized: "移动到“\("精修")”"), String(localized: "移动到“\("不要")”"), String(localized: "移动到“\("修图师收件箱")”"),
                String(localized: "复制到“\("精修")”"), String(localized: "复制到“\("不要")”"), String(localized: "复制到“\("修图师收件箱")”"),
            ])
            let inside = String(localized: "当前文件夹里"), beside = String(localized: "当前文件夹旁边")
            #expect(group.map(\.note) == [inside, beside, nil, inside, beside, nil])
            // ⌥1 在“复制到“精修””、⌥2 在“移动到“不要””、⌥3 在“复制到“修图师收件箱””（FV-82）
            #expect(group.map { $0.shortcut?.key } == [nil, "2", nil, "1", nil, "3"])
            #expect(group.compactMap(\.shortcut).allSatisfy { $0.modifierMask == .option })
        }
        // 检查还没回来时整组灰（FV-85、FV-57）
        m.favoriteSending = true
        #expect(m.favoriteMenuItems(.gridItem).allSatisfy { !$0.enabled })
        m.favoriteSending = false
        #expect(m.favoriteMenuItems(.gridItem).allSatisfy { $0.enabled })
    }

    @Test("FV-83：右键菜单把小灰字画进 attributedTitle（名字用菜单字体，小灰字 10.5 号、tertiaryLabel 色），右边的键照常")
    @MainActor
    func noteInContextMenu() throws {
        let item = FileMenuItem(kind: .action(.copyToFavorite(0)), title: "复制到“精修”", shortcut: MenuShortcut(key: "1", option: true),
                                note: "当前文件夹里")
        let menu = ContextMenuPresenter.make([item, FileMenuItem(kind: .action(.moveToFavorite(2)), title: "移动到“收件箱”")]) { _ in }
        let first = try #require(menu.items.first)
        let title = try #require(first.attributedTitle)
        #expect(title.string.hasPrefix("复制到“精修”") && title.string.hasSuffix("当前文件夹里"))
        #expect((title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == NSFont.menuFont(ofSize: 0).pointSize)
        #expect((title.attribute(.font, at: title.length - 1, effectiveRange: nil) as? NSFont)?.pointSize == 10.5)
        #expect(title.attribute(.foregroundColor, at: title.length - 1, effectiveRange: nil) as? NSColor == .tertiaryLabelColor)
        // 名字和小灰字之间的空加在名字最后一个字（”）的字距上：名字以”结尾时系统会吞掉后面的空格
        let quote = ("复制到“精修”" as NSString).length - 1
        #expect(title.attribute(.kern, at: quote, effectiveRange: nil) as? CGFloat == ContextMenuPresenter.noteGap)
        #expect(title.size().width > NSAttributedString(string: title.string).size().width)
        #expect(first.keyEquivalent == "1" && first.keyEquivalentModifierMask == .option)
        // 没有小灰字的照旧是普通文字
        #expect(menu.items[1].attributedTitle == nil || menu.items[1].attributedTitle?.string == "移动到“收件箱”")
    }

    @Test("用户看到的菜单：分隔线不连续、不在首尾（CM-16）")
    @MainActor
    func builtOnly() async throws {
        let m = try await galleryModel("aurora.jpg")
        #expect(tokens(m.fileMenu(.single)) == [
            "reveal", "copy/⌥copyPath", "—", "setWallpaper", "share", openWith, "—",
            // v0.7 菜单总表 MN-20 / MN-26 加项，负责人 2026-12-07 同意：「显示信息」下面插入铺满窗口、幻灯片播放
            "rotateLeft", "rotateRight", "addFrame", "toggleInfo", "toggleFill", "toggleSlideshow", "—", "copyTo", "moveTo", "—", rateMenu, "色点", "tagsPanel", "—", "trash",
        ])
        for context in [FileMenuContext.single, .more, .gridItem, .menuBarFile] {
            let t = tokens(m.fileMenu(context))
            #expect(t.first != "—" && t.last != "—")
            #expect(!zip(t, t.dropFirst()).contains { $0 == "—" && $1 == "—" })
        }
    }

    @Test("右键「评星 ›」（SP-36、MN-19、MN-20、MN-22）：在色点一排上面；和「文件 › 评星」是同一份：1 星到 5 星、分隔线、清除星级，右边写键")
    @MainActor
    func ratingSubmenu() async throws {
        let m = try await galleryModel("aurora.jpg")
        func rating(_ context: FileMenuContext) throws -> FileMenuItem {
            try #require(m.fileMenu(context).first { $0.title == String(localized: "评星") })
        }
        let bar = try rating(.menuBarFile)
        let rows = try #require(bar.submenu)
        #expect(tokens(rows) == ["rate(1)", "rate(2)", "rate(3)", "rate(4)", "rate(5)", "—", "rate(0)"])
        #expect(rows.prefix(5).map(\.title) == (1...5).map { String(localized: "\($0) 星", comment: "文件 › 评星 子菜单") })
        #expect(rows.last?.title == String(localized: "清除星级"))
        #expect(rows.compactMap(\.shortcut).map(\.key) == ["1", "2", "3", "4", "5", "0"])
        #expect(rows.compactMap(\.shortcut).allSatisfy { $0.modifierMask.isEmpty })
        func checkContext(_ context: FileMenuContext) throws {
            let items = m.fileMenu(context)
            let t = tokens(items)
            let i = try #require(t.firstIndex(of: rateMenu))
            #expect(t[i + 1] == "色点", "\(context)")
            #expect(try rating(context).submenu == rows, "\(context)")
            #expect(try rating(context).enabled)
        }
        try checkContext(.single)
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        try checkContext(.gridItem)
        m.selectAllInGrid()
        try checkContext(.gridItem)
        // 「⋯」菜单不变，没有评星（CM-17）
        #expect(!m.fileMenu(.more).contains { $0.title == String(localized: "评星") })
    }

    @Test("分隔线整理：去掉开头、结尾和连续的分隔线，子菜单里同样")
    @MainActor
    func tidy() {
        let a = FileMenuItem(kind: .action(.reveal), title: "a")
        let sub = FileMenuItem(kind: .submenu([.separator, a, .separator, .separator]), title: "s")
        let result = BrowserModel.tidy([.separator, a, .separator, .separator, sub, .separator])
        #expect(tokens(result) == ["reveal", "—", "▸s"])
        #expect(result.last?.submenu.map(tokens) == ["reveal"])
    }
}

// MARK: - 菜单快照（v0.6 起；v0.7 去掉简洁模式后只留完整的一份）

/// 快照文件跟着测试包走（xcodegen 把 YilanTests/Snapshots/*.txt 放进测试包的资源），读的时候不碰「桌面」
private final class SnapshotBundle {}

private func shortcutText(_ k: MenuShortcut?) -> String {
    guard let k else { return "" }
    return "  [" + (k.control ? "⌃" : "") + (k.command ? "⌘" : "") + (k.shift ? "⇧" : "") + (k.option ? "⌥" : "")
        + (k.key == "\u{8}" ? "⌫" : k.key) + "]"
}

/// 菜单清单的文字快照：一项一行；子菜单缩进列出；按住 ⌥ 时的备用项写在下一行，前面标「⌥ →」
@MainActor
private func snapshotLines(_ items: [FileMenuItem], indent: String = "") -> [String] {
    var out: [String] = []
    for item in items {
        let gray = item.enabled ? "" : "  [灰]"
        switch item.kind {
        case .separator:
            out.append(indent + "—")
        case .action:
            out.append(indent + item.title + shortcutText(item.shortcut) + gray)
            if let alt = item.alternate { out.append(indent + "    ⌥ → " + alt.title + shortcutText(alt.shortcut) + gray) }
        case .submenu(let children):
            out.append(indent + item.title + "  ▸" + gray)
            out += snapshotLines(children, indent: indent + "    ")
        case .header:
            // v0.7「打开方式」分两段时的小标题（只在子菜单里，快照不会走到）
            out.append(indent + item.title + gray)
        case .openWithMenu:
            // 内容打开时才查（依赖本机装了什么应用），快照里只记这一行
            out.append(indent + item.title + "  ▸" + gray)
        case .tagRow(let dots):
            out.append(indent + "<色点一排 " + dots.map { "\($0.color)" + ($0.mark == .all ? "✓" : $0.mark == .some ? "–" : "") }.joined(separator: " ") + ">" + gray)
        }
    }
    return out
}

/// 菜单键在快照里的写法：⌫ 和功能键字符（方向键、Home、End，v0.8 ⌘↑、⌥⌘↓ 等）写成看得见的符号
private func keyName(_ key: String) -> String {
    if key == "\u{8}" { return "⌫" }
    guard let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1 else { return key }
    let names: [Int: String] = [NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←",
                                NSRightArrowFunctionKey: "→", NSHomeFunctionKey: "Home", NSEndFunctionKey: "End"]
    return names[Int(scalar.value)] ?? key
}

@MainActor
private func snapshotLines(_ menu: NSMenu, indent: String = "") -> [String] {
    var out: [String] = []
    for item in menu.items where !item.isHidden {
        if item.isSeparatorItem { out.append(indent + "—"); continue }
        var s = indent + item.title
        if !item.keyEquivalent.isEmpty {
            let m = item.keyEquivalentModifierMask
            let mods = (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "")
            s += "  [\(mods)\(keyName(item.keyEquivalent))]"
        }
        if item.state == .on { s += "  [✓]" }
        if !item.isEnabled { s += "  [灰]" }
        out.append(s)
        // 「打开最近使用」的内容随最近打开的文件夹变，不进快照
        if let sub = item.submenu, item.title != String(localized: "打开最近使用") { out += snapshotLines(sub, indent: indent + "    ") }
    }
    return out
}

/// 和快照文件比对。实际内容总是写到 /tmp/yilan-snapshots-actual/，改了菜单时把它拷回 app/YilanTests/Snapshots/ 再评审
private func compareSnapshot(_ name: String, _ lines: [String]) throws {
    let text = lines.joined(separator: "\n") + "\n"
    let out = URL(fileURLWithPath: "/tmp/yilan-snapshots-actual")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try text.write(to: out.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
    let url = try #require(Bundle(for: SnapshotBundle.self).url(forResource: name, withExtension: "txt"), "缺快照文件 \(name).txt")
    let expected = try String(contentsOf: url, encoding: .utf8)
    if expected != text {
        let a = expected.components(separatedBy: "\n"), b = text.components(separatedBy: "\n")
        let firstDiff = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }.map { "第 \($0.offset + 1) 行：快照「\($0.element.0)」，实际「\($0.element.1)」" }
            ?? "行数不同：快照 \(a.count) 行，实际 \(b.count) 行"
        Issue.record("\(name) 和快照不一致（实际内容在 /tmp/yilan-snapshots-actual/\(name).txt）。\(firstDiff)")
    }
}

/// 快照里的文字是中文界面的；界面是别的语言时不比对
private var chineseUI: Bool { Bundle.main.preferredLocalizations.first == "zh-Hans" }

@Suite("菜单快照", .serialized)
struct MenuSnapshotTests {
    @Test("右键菜单和「⋯」菜单：画廊（图片、RAW、视频、出错卡片）、图标（单张图片、单张 RAW、多张、没有选中）")
    @MainActor
    func contextMenus() async throws {
        guard chineseUI else { return }
        var out: [String] = []
        func dump(_ label: String, _ m: BrowserModel, _ contexts: [FileMenuContext]) {
            for c in contexts {
                out.append("## \(label) · \(c)")
                out += snapshotLines(m.fileMenu(c))
                out.append("")
            }
        }
        let dir = try MetaFixtures.copy(["aurora.jpg", "river.mp4", "broken.jpg", "IMG_2034.jpg"])
        let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
        try (Data((0..<4096).map { UInt8($0 % 251) }) + jpeg + Data((0..<8192).map { UInt8($0 % 251) }))
            .write(to: dir.appendingPathComponent("DSC_0001.x3f"))
        let m = try T5.model(dir)
        func pick(_ name: String) async {
            m.select(m.items.firstIndex { $0.name == name })
            await T5.waitFor { m.displayedItem == m.current || m.failure != nil }
            try? await Task.sleep(for: .milliseconds(200))
        }
        await pick("aurora.jpg")
        dump("画廊 · 图片", m, [.single, .more])
        await pick("DSC_0001.x3f")
        await T5.waitFor { m.showingCameraPreview }
        dump("画廊 · RAW（相机预览图）", m, [.single, .more])
        await pick("river.mp4")
        // 全量时机器忙，视频载入可能超过上面的 0.2 秒；能取画面了再拍菜单
        await T5.waitFor { m.canGrabFrame }
        dump("画廊 · 视频", m, [.single, .more])
        await pick("broken.jpg")
        await T5.waitFor { m.failure != nil }
        dump("画廊 · 出错卡片", m, [.single, .more])
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        dump("图标 · 单张图片", m, [.gridItem, .more])
        m.gridClick(try #require(m.items.first { $0.name == "DSC_0001.x3f" }).url, command: false, shift: false)
        dump("图标 · 单张 RAW", m, [.gridItem, .more])
        m.selectAllInGrid()
        dump("图标 · 多张", m, [.gridItem, .more])
        m.deselectAllInGrid()
        dump("图标 · 没有选中", m, [.gridItem, .more])
        try compareSnapshot("snapshot-context-full", out)
    }

    @Test("菜单栏「文件」「显示」「前往」（没有打开文件夹时；v0.8 MN-01、MN-05、MN-09）")
    @MainActor
    func menuBar() async throws {
        guard chineseUI else { return }
        func top(_ title: String) throws -> NSMenu {
            let menu = try #require(NSApp.mainMenu?.items.first { $0.title == title }?.submenu)
            // SwiftUI 在菜单要打开时才刷新内容：模拟一次「将要打开」
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.delegate?.menuWillOpen?(menu)
            menu.update()
            menu.delegate?.menuDidClose?(menu)
            return menu
        }
        // 读的是测试宿主（一览本身）真实的菜单栏，按的是 BrowserModel.shared。宿主的窗口在屏幕上，跑测试的这几分钟里
        // 可能被人或别的程序点到：打开了文件夹、收起了边栏、焦点切到了别的应用（2026-12-21 两次失败就是这样）。
        // 这里先把宿主放回这条测试说的样子：没有打开文件夹、主窗口在最前、边栏收起（快照按收起时拍的；v0.8.1 起新装时默认打开）。
        // 上一轮测试或别处留下的设置，宿主启动时已经清掉（AppDefaults.store）
        let shared = BrowserModel.shared
        shared.closeFolder()
        shared.sidebar.overlayOpen = false
        // VA3-18：无目录时只改欢迎页临时状态，保持原来的收起快照，不写浏览偏好。
        let welcomeVisible = shared.sidebar.welcomeVisible
        shared.sidebar.welcomeVisible = false
        defer { shared.sidebar.welcomeVisible = welcomeVisible }
        // 视图模式不随关文件夹复原：前面的测试切到过图标视图，“显示”菜单的勾和 G 就落在另一项上（2026-12-21 晚又失败一次）
        shared.viewMode = .gallery
        let wasKey = shared.mainWindowIsKey
        shared.mainWindowIsKey = true
        defer { shared.mainWindowIsKey = wasKey }
        try? await Task.sleep(for: .milliseconds(600))
        #expect(shared.folderURL == nil && !shared.hasOpenedFolder && !shared.sidebarShown)
        let lines = ["## 文件"] + snapshotLines(try top(String(localized: "文件")))
            + ["", "## 显示"] + snapshotLines(try top(String(localized: "显示")))
            + ["", "## 前往"] + snapshotLines(try top(String(localized: "前往")))
        try compareSnapshot("snapshot-menubar-full", lines)
    }
}
