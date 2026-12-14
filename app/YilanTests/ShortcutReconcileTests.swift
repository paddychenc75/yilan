import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 D3-1 按键接线和菜单总表（技术方案第五部分 3.2、3.3、3.8、第 7 节 KeyBindingTests ②；spec KB-25、KH-26 至 KH-28、MN-12 至 MN-19、MN-30）：
// ② 快捷键表（设置 › 快捷键）和判定表逐项对账：表里每个键帽都有人接（判定表、视频那一层、逐帧、菜单栏快捷键），
//   判定表里每个不是「吞掉」的组合都写在表里，或是写明理由的同义键；菜单栏显示的快捷键也都在表里。
// 另有：⌥⌘F 清除筛选、图标视图空白处右键菜单、「帮助」菜单。

private typealias Mods = KeyChord.Mods

/// 数字键的键位（主键盘），快捷键表里写的「1」「⌘1」「⌃1」都按键位认（KeyChord 的规则）
private let digitCodes: [Character: UInt16] = ["0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25]

/// 键帽上的符号和文字 → 键位
private let namedCodes: [String: UInt16] = [
    "←": 123, "→": 124, "↓": 125, "↑": 126, "↩": 36, "⌫": 51, "Home": 115, "End": 119, "Esc": 53,
    String(localized: "空格", comment: "快捷键列表里的空格键"): 49,
]

/// 快捷键表的一个键帽 → 按键。返回 nil：不是按键（「⌘ 点按」「⇧ 点按」这种鼠标操作）
private func chord(_ text: String) -> KeyChord? {
    var mods: Mods = []
    var rest = Substring(text)
    while let c = rest.first, "⌃⌥⇧⌘".contains(c), rest.count > 1 {
        switch c {
        case "⌃": mods.insert(.control)
        case "⌥": mods.insert(.option)
        case "⇧": mods.insert(.shift)
        default: mods.insert(.command)
        }
        rest = rest.dropFirst()
    }
    let key = String(rest)
    if let code = namedCodes[key] { return KeyChord(.code(code), mods) }
    if key.count == 1, let c = key.first, let code = digitCodes[c] {
        // 数字键（主键盘）带不带修饰键都按键位认（v0.8 KeyChord 的规则）
        return KeyChord(.code(code), mods)
    }
    if key == "," { return KeyChord(.code(43), mods) }
    if key == "." { return KeyChord(.code(47), mods) }
    if key == "?" { return KeyChord(.code(44), mods.union(.shift)) }
    if key == "点按" || key == String(localized: "点按", comment: "快捷键列表里的鼠标点按") || key == "⌘" || key == "⇧" { return nil }
    return KeyChord(.char(key.lowercased()), mods)
}

/// 速查表一行的键帽文字（v0.8 起表从按键数据算出来，ShortcutCatalog.current）
private func capTexts(_ row: ShortcutCatalog.Row) -> [String] {
    row.items.compactMap { item in
        if case .cap(let text, _) = item { return text }
        return nil
    }
}

/// 速查表一行里的全部按键（「1–5」这种范围展开成每一个数字）
private func chords(_ row: ShortcutCatalog.Row) -> [KeyChord] {
    let caps = capTexts(row)
    if row.items.contains(.dash), caps.count == 2, let lo = caps[0].last?.wholeNumberValue, let hi = caps[1].last?.wholeNumberValue {
        let prefix = String(caps[0].dropLast())
        return (lo...hi).compactMap { chord(prefix + String($0)) }
    }
    // 「⌘ 点按」这种几个键帽合起来是一个操作：整行认不出就跳过
    if caps.contains(where: { chord($0) == nil }) { return [] }
    return caps.compactMap(chord)
}

/// v0.8 起能改的动作在查找表里（默认数据、美式布局）：表里写的一个键查到哪个动作
@MainActor
private func keymapAction(_ c: KeyChord) -> ShortcutAction? {
    guard let layout = KeyLayout.load(id: "com.apple.keylayout.ABC") else { return nil }
    let table = Keymap.standard.resolved(in: layout)
    switch c.key {
    case .code(let code): return table[KeyChord(.code(code), c.mods)]?.action
    case .char(let s): return table[Keymap.chord(for: .char(s == "−" ? "-" : s, 0, c.mods), in: layout)]?.action
    }
}

/// 快捷键表里的全部按键，和它所在那一行的文字
@MainActor
private func catalogChords() -> [(chord: KeyChord, row: String)] {
    // 没设键的动作写“未设置”虚线框（KC-161，例如默认没有键的“拷贝文件名”），不是键，不对账
    ShortcutCatalog.current.flatMap { section in section.rows.flatMap { row in
        chords(row).filter { $0.key != .char(ShortcutCatalog.unsetText.lowercased()) }.map { ($0, row.id) }
    } }
}

/// 菜单栏（「一览」「窗口」「帮助」之外）里全部带快捷键的项：标题 → 按键
@MainActor
private func menuBarShortcuts() -> [(title: String, chord: KeyChord)] {
    var out: [(String, KeyChord)] = []
    func walk(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.delegate?.menuWillOpen?(menu)
        menu.update()
        menu.delegate?.menuDidClose?(menu)
        // 系统自己加进「编辑」菜单的两项（听写、表情与符号）不是一览的快捷键
        let system: Set<Selector> = [NSSelectorFromString("startDictation:"), #selector(NSApplication.orderFrontCharacterPalette(_:))]
        for item in menu.items where !item.isHidden && !item.isSeparatorItem && !(item.action.map(system.contains) ?? false) {
            if let sub = item.submenu { walk(sub) }
            let key = item.keyEquivalent
            guard !key.isEmpty else { continue }
            var mods: Mods = []
            let m = item.keyEquivalentModifierMask
            if m.contains(.command) { mods.insert(.command) }
            if m.contains(.option) { mods.insert(.option) }
            if m.contains(.control) { mods.insert(.control) }
            if m.contains(.shift) { mods.insert(.shift) }
            let scalar = key.unicodeScalars.first.map { Int($0.value) } ?? 0
            let function: [Int: UInt16] = [NSUpArrowFunctionKey: 126, NSDownArrowFunctionKey: 125, NSLeftArrowFunctionKey: 123,
                                           NSRightArrowFunctionKey: 124, NSHomeFunctionKey: 115, NSEndFunctionKey: 119]
            let chord: KeyChord
            if let code = function[scalar] {
                chord = KeyChord(.code(code), mods)
            } else if key == "\u{8}" || key == "\u{7F}" {
                chord = KeyChord(.code(51), mods)
            } else if key.count == 1, let c = key.first, let code = digitCodes[c] {
                chord = KeyChord(.code(code), mods)
            } else if key == "-" {
                chord = KeyChord(.char("−"), mods)        // 菜单里是连字符，快捷键表的键帽写的是减号
            } else {
                // 大写字母的快捷键等于带 ⇧
                if key != key.lowercased() { mods.insert(.shift) }
                chord = KeyChord(.char(key.lowercased()), mods)
            }
            out.append((item.title, chord))
        }
    }
    let skipped: Set<NSMenu?> = [NSApp.windowsMenu, NSApp.helpMenu]
    for top in (NSApp.mainMenu?.items ?? []).dropFirst() {
        guard let sub = top.submenu, !skipped.contains(sub) else { continue }
        walk(sub)
    }
    return out
}

@Suite("快捷键表和判定表对账（D3-1 ②）", .serialized)
struct ShortcutReconcileTests {
    @Test("快捷键表里每个键帽都有人接：判定表、视频那一层、逐帧，或菜单栏的快捷键（KH-33、KB-25）")
    @MainActor
    func catalogToBindings() async throws {
        try? await Task.sleep(for: .milliseconds(300))
        let menu = Set(menuBarShortcuts().map(\.chord))
        let bound = Set(KeyBindings.all.map(\.chord))
        for (chord, row) in catalogChords() {
            // v0.8：固定键在 KeyBindings，能改的动作（含 ?、逗号、句号、视频的几个）在查找表
            let handled = bound.contains(chord) || keymapAction(chord) != nil || menu.contains(chord)
            #expect(handled, "表里的「\(row)」\(chord.key) \(chord.mods.rawValue) 没有人接")
        }
    }

    @Test("判定表里每个不是「吞掉」的组合都写在快捷键表里，或是下面写明理由的同义键")
    @MainActor
    func bindingsToCatalog() {
        let listed = Set(catalogChords().map(\.chord))
        /// 不进表的同义键：小键盘的数字和回车、PageUp / PageDown、⌘=、⇧⌘+（都是表里那一行的另一种按法），⌘⌫（0.6 有意保留，访达的习惯）。
        /// v0.8 速查表按 KC-149 至 KC-158 重排：上一个 / 下一个只写 ← →（↑ ↓ 不写）；“图标视图里看大图 ↩”一行去掉了（KC-04）；
        /// Esc 写在右上角“按 ? 或 Esc 关闭”里
        func synonym(_ c: KeyChord) -> Bool {
            switch c.key {
            case .code(let code):
                if [125, 126, 36, 53].contains(code) { return true }                    // ↓ ↑ ↩ Esc
                if [116, 121, 76].contains(code) { return true }                       // PageUp、PageDown、小键盘回车
                if (82...92).contains(code) { return true }                             // 小键盘数字
                if code == 51, c.mods == [.command] { return true }                     // ⌘⌫
            case .char(let s):
                if c.mods == [.command], ["=", "-", "+", "0", "1", "2", "3", "9"].contains(s) { return true }   // ⌘=、⌘-、小键盘 + 和数字
                if c.mods == [.command], s == "c" { return true }                       // ⌘C 拷贝：v0.8 只在设置表“不能改的”一组（KC-12）
                if c.mods == [.command, .shift], s == "+" { return true }               // ⇧⌘+（⇧⌘=）
            }
            return false
        }
        for binding in KeyBindings.all {
            let c = binding.chord
            var plain = c
            plain.mods.remove(.shift)
            // 带 ⇧ 的同义键：规格写明照 0.6 带 ⇧ 也认的单键（KB-27），法文键盘的 ⇧⌘ 加数字
            let ok = listed.contains(c) || synonym(c) || (c.mods.contains(.shift) && listed.contains(plain))
            #expect(ok, "判定表的 \(binding.command)（\(c.key) \(c.mods.rawValue)）不在快捷键表里")
        }
    }

    @Test("0.7 新增的几行（KH-26 至 KH-30）在 v0.8 速查表里的位置和键帽（KC-153、KC-156、KC-157），查找表认成对应的功能")
    @MainActor
    func newRows() throws {
        let sections = ShortcutCatalog.current
        let browse = try #require(sections.first { $0.id == "浏览" })
        let ids = browse.rows.map(\.id)
        let filter = try #require(ids.firstIndex(of: "打开 / 关闭筛选面板"))
        #expect(ids[filter + 1] == "清除筛选")
        #expect(capTexts(browse.rows[filter + 1]) == ["⌥⌘F"])
        #expect(ids.last == "幻灯片播放")
        #expect(capTexts(try #require(browse.rows.last)) == ["⇧⌘F"])
        let view = try #require(sections.first { $0.id == "查看" })
        let vids = view.rows.map(\.id)
        let full = try #require(vids.firstIndex(of: "进入 / 退出全屏"))
        #expect(vids[full + 1] == "铺满窗口")
        #expect(capTexts(view.rows[full + 1]) == ["⇧F"])
        // 查找表
        #expect(keymapAction(try #require(chord("⌥⌘F"))) == .filterClear)
        #expect(keymapAction(try #require(chord("⇧⌘F"))) == .slideshow)
        #expect(keymapAction(try #require(chord("⇧F"))) == .fillWindow)
        // 「查看」最后一行「快捷键速查 ?」（KH-29）
        let lastRow = try #require(view.rows.last)
        #expect(vids.last == "快捷键速查" && capTexts(lastRow) == ["?"])
        let all = sections.flatMap { $0.rows.flatMap(capTexts) }
        #expect(all.filter { $0 == "?" }.count == 1)
        // 常用文件夹：「文件」一组「移到废纸篓」上面一行，一行里三个键帽 ⌥1 ⌥2 ⌥3；查找表认成第 1、2、3 个
        let file = try #require(sections.first { $0.id == "文件" })
        let fids = file.rows.map(\.id)
        let trash = try #require(fids.firstIndex(of: "移到废纸篓"))
        #expect(fids[trash - 1] == "送到第 1 / 2 / 3 个常用文件夹")
        #expect(capTexts(file.rows[trash - 1]) == ["⌥1", "⌥2", "⌥3"])
        #expect(all.filter { $0 == "⌥1" }.count == 1)
        for (n, text) in ["⌥1", "⌥2", "⌥3"].enumerated() {
            #expect(keymapAction(try #require(chord(text))) == .favorite(n))
        }
    }

    @Test("菜单栏显示的快捷键都在快捷键表里（三处一致），除了 0.6 起就不在表里的几项")
    @MainActor
    func menuBarToCatalog() async throws {
        try? await Task.sleep(for: .milliseconds(300))
        let listed = Set(catalogChords().map(\.chord))
        // 0.6 起菜单里有、表里没有的：在访达中显示 ⇧⌘R、重做 ⇧⌘Z、关闭 ⌘W、全部关闭 ⌥⌘W、设置 ⌘,（在「一览」菜单，不在这里）；
        // v0.8 速查表按 KC-152 至 KC-157 重排后不写的：打开… ⌘O、拷贝 ⌘C（在设置表“不能改的”一组），前往 › 上一个 / 下一个的 ↑ ↓（KC-158）
        let notListed: Set<KeyChord> = [KeyChord(.char("r"), [.command, .shift]), KeyChord(.char("z"), [.command, .shift]),
                                        KeyChord(.char("w"), [.command]), KeyChord(.char("w"), [.command, .option]),
                                        KeyChord(.char("o"), [.command]), KeyChord(.char("c"), [.command]),
                                        KeyChord(.code(126), []), KeyChord(.code(125), []),
                                        // v0.8 边栏和换文件夹：速查表的“文件夹”一组由第一部分（K4 显示、KC-149）加，加上后从这里去掉
                                        KeyChord(.char("s"), [.command, .control]), KeyChord(.char("r"), [.command]),
                                        KeyChord(.code(KeyCode.up), [.command]), KeyChord(.code(KeyCode.up), [.command, .option]),
                                        KeyChord(.code(KeyCode.down), [.command, .option]),
                                        // v0.8 新建文件夹 ⇧⌘N、用所选项新建文件夹 ⌃⌘N：同上，等速查表的“文件夹”一组
                                        KeyChord(.char("n"), [.command, .shift]), KeyChord(.char("n"), [.command, .control])]
        let shortcuts = menuBarShortcuts()
        #expect(!shortcuts.isEmpty)
        for (title, c) in shortcuts where !notListed.contains(c) {
            // 「放大」⌘+ 在表里写在一个键帽上；「⌘−」菜单里是连字符，已换成减号
            #expect(listed.contains(c), "菜单「\(title)」的快捷键 \(c.key) \(c.mods.rawValue) 不在快捷键表里")
        }
        // 这一版的三项：菜单栏上的快捷键和快捷键表、判定表是同一个按键（MN-12、MN-13、VX-46、SL-03）
        let byChord = Dictionary(shortcuts.map { ($0.chord, $0.title) }, uniquingKeysWith: { a, _ in a })
        #expect(byChord[KeyChord(.char("f"), [.command, .option])] == String(localized: "清除筛选"))
        #expect([String(localized: "幻灯片播放"), String(localized: "退出幻灯片")].contains(byChord[KeyChord(.char("f"), [.command, .shift])] ?? ""))
        #expect([String(localized: "铺满窗口"), String(localized: "退出铺满窗口")].contains(byChord[KeyChord(.char("f"), [.shift])] ?? ""))
    }
}

@Suite("⌥⌘F 清除筛选、空白处右键、「帮助」菜单（D3-1）", .serialized)
struct D3KeyMenuTests {
    @Test("⌥⌘F：有筛选生效时清除、出「已清除筛选 · 恢复」，面板开着关着都行；没有筛选时认领但不变；按住的重复不算（KB-05、FL-82、FL-85）")
    @MainActor
    func clearFilterKey() throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"]))
        let altCmdF = { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: 0,
                                         context: nil, characters: "ƒ", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3) }
        #expect(m.handleKey(try #require(altCmdF())))
        #expect(!m.chosenFilter.isActive && m.toast == nil)
        for panelOpen in [false, true] {
            if m.filterPanelOpen != panelOpen { m.toggleFilterPanel() }
            m.toggleFormat(.jpeg)
            #expect(m.chosenFilter.isActive)
            #expect(m.handleKey(try #require(altCmdF())))
            #expect(!m.chosenFilter.isActive)
            #expect(m.toast?.action == .restoreFilter)
            #expect(m.filterPanelOpen == panelOpen)    // 不开关面板（KB-16）
        }
        // 按住不放的重复：吞掉、不清
        m.toggleFormat(.jpeg)
        let repeatEvent = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: 0,
                                                        context: nil, characters: "ƒ", charactersIgnoringModifiers: "f", isARepeat: true, keyCode: 3))
        #expect(m.handleKey(repeatEvent))
        #expect(m.chosenFilter.isActive)
        // 图标视图里一样
        m.setViewMode(.grid)
        #expect(m.handleKey(try #require(altCmdF())))
        #expect(!m.chosenFilter.isActive)
    }

    @Test("图标视图空白处右键（MN-30）：全选 ／ 排序方式 ▸ ／ 幻灯片播放 ⇧⌘F ／ 画廊视图 ／ 图标视图 ／ 放大 · 缩小缩略图 ／ 在访达中显示")
    @MainActor
    func gridBlankMenu() throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "harbor_night.png"]))
        m.setViewMode(.grid)
        let entries = m.gridBlankMenuEntries()
        let titles = entries.map { $0.submenu != nil ? "▸" + $0.title : $0.run == nil ? "—" : $0.title }
        let folder = try #require(m.folderURL).lastPathComponent
        #expect(titles == [
            String(localized: "全选"), "—",
            "▸" + String(localized: "排序方式"), String(localized: "幻灯片播放"), "—",
            String(localized: "画廊视图"), String(localized: "图标视图"), "—",
            String(localized: "放大缩略图"), String(localized: "缩小缩略图"), "—",
            String(localized: "在访达中显示“\(folder)”", comment: "空白处右键菜单；%@ 是文件夹名"),
        ])
        let sort = try #require(entries.first { $0.submenu != nil })
        // 子菜单和筛选面板底部、菜单栏是同一份（ST-17）
        #expect(sort.submenu == m.sortMenuItems() && sort.enabled)
        let slideshow = try #require(entries.first { $0.title == String(localized: "幻灯片播放") })
        #expect(slideshow.shortcut == MenuShortcut(key: "f", command: true, shift: true) && slideshow.enabled)
        // 选一项排序：和别处一样改排序
        let pick = try #require(sort.submenu?.first { $0.mark == nil && $0.action != nil }?.action)
        sort.perform?(pick)
        if case .sort(let order) = pick { #expect(m.sortOrder == order) }
        // 幻灯片：从图标视图开始，进大图
        slideshow.run?()
        #expect(m.slideshow != nil && !m.isGrid)
        m.stopSlideshow(.user)
    }

    @Test("「帮助」菜单只有系统的搜索和「快捷键」，没有默认的「一览 帮助」（MN-19；「快捷键」一项见 CheatSheetMenuTests）")
    @MainActor
    func helpMenu() async throws {
        try? await Task.sleep(for: .milliseconds(300))
        // 「帮助」菜单还在（系统的搜索框挂在它上面），只是换掉了默认的一项
        let help = try #require(NSApp.helpMenu)
        #expect(NSApp.mainMenu?.items.last?.submenu === help)
        help.delegate?.menuNeedsUpdate?(help)
        help.update()
        let visible = help.items.filter { !$0.isHidden && !$0.isSeparatorItem && $0.view == nil }
        #expect(visible.allSatisfy { $0.action != #selector(NSApplication.showHelp(_:)) }, "\(visible.map(\.title))")
    }
}

// MARK: - 菜单总表（D3-1，spec MN-12 至 MN-18、MN-20、MN-25 至 MN-27；技术方案第五部分 3.8）

/// v0.8 SP-36、MN-19、MN-20：右键菜单在色点一排上面多「评星 ›」（负责人 2026-12-14 定）
private let rateMenu = "▸" + String(localized: "评星")

/// 一项的简写：分隔线「—」，操作写操作名，子菜单写「▸标题」，色点一排写「色点」
@MainActor
private func menuTokens(_ items: [FileMenuItem]) -> [String] {
    items.map { item in
        switch item.kind {
        case .separator: "—"
        case .action(let a): item.alternate.map { "\(a)/⌥\($0.action)" } ?? "\(a)"
        case .submenu, .openWithMenu: "▸" + item.title
        case .tagRow: "色点"
        case .header: "小标题:" + item.title
        }
    }
}

@Suite("菜单总表（D3-1）", .serialized)
struct MenuTotalTableTests {
    @MainActor
    private func model(_ pick: String) async throws -> BrowserModel {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "river.mp4", "IMG_2034.jpg"]))
        m.select(m.items.firstIndex { $0.name == pick })
        _ = await T5.waitFor { m.displayedItem == m.current }
        return m
    }

    @Test("大图右键（MN-20、VX-47、SL-05）：「显示信息」下面是「铺满窗口 ⇧F」「幻灯片播放 ⇧⌘F」，同一组；照片、视频一样")
    @MainActor
    func single() async throws {
        for name in ["aurora.jpg", "river.mp4"] {
            let m = try await model(name)
            let items = m.fileMenu(.single)
            // v0.7 VT-31 视频多存当前画面一组，负责人 2026-12-07 同意：视频那份在幻灯片播放那组下面多一组
            let frameGroup = name == "river.mp4" ? ["saveFrame", "copyFrame", "—"] : []
            #expect(menuTokens(items) == [
                "reveal", "copy/⌥copyPath", "—",
                "setWallpaper", "share", "▸" + String(localized: "打开方式"), "—",
                "rotateLeft", "rotateRight", "edit", "toggleInfo", "toggleFill", "toggleSlideshow", "—",
            ] + frameGroup + [
                "copyTo", "moveTo", "—",
                rateMenu, "色点", "tagsPanel", "—",
                "trash",
            ], "\(name)")
            let fill = try #require(items.first { $0.action == .toggleFill })
            #expect(fill.title == String(localized: "铺满窗口") && fill.shortcut == MenuShortcut(key: "f", shift: true) && fill.enabled)
            let show = try #require(items.first { $0.action == .toggleSlideshow })
            #expect(show.title == String(localized: "幻灯片播放") && show.shortcut == MenuShortcut(key: "f", command: true, shift: true) && show.enabled)
            // 「⋯」和「文件」菜单里没有这两项（MN-31、MN-02）
            for context in [FileMenuContext.more, .menuBarFile] {
                #expect(!m.fileMenu(context).contains { $0.action == .toggleFill || $0.action == .toggleSlideshow })
            }
        }
    }

    @Test("右键里的两项跟着状态变（MN-25）：铺满后写「退出铺满窗口」；幻灯片进行中「退出幻灯片」可用、铺满是灰的；选它们走同一个函数")
    @MainActor
    func singleStates() async throws {
        let m = try await model("aurora.jpg")
        m.perform(.toggleFill)
        #expect(m.fillWindow)
        #expect(m.fileMenu(.single).first { $0.action == .toggleFill }?.title == String(localized: "退出铺满窗口"))
        m.perform(.toggleFill)
        #expect(!m.fillWindow)
        m.perform(.toggleSlideshow)
        #expect(m.slideshow != nil)
        let items = m.fileMenu(.single)
        #expect(items.first { $0.action == .toggleFill }?.enabled == false)
        let show = try #require(items.first { $0.action == .toggleSlideshow })
        #expect(show.title == String(localized: "退出幻灯片") && show.enabled)
        m.perform(.toggleSlideshow)
        #expect(m.slideshow == nil)
    }

    @Test("图标视图右键（MN-26、MN-27）：单张「显示信息」下面是「幻灯片播放」，没有铺满；多选两样都没有")
    @MainActor
    func grid() async throws {
        let m = try await model("aurora.jpg")
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        #expect(menuTokens(m.fileMenu(.gridItem)) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", "▸" + String(localized: "打开方式"), "—",
            "toggleInfo", "toggleSlideshow", "—",
            "copyTo", "moveTo", "—",
            rateMenu, "色点", "tagsPanel", "—",
            "trash",
        ])
        m.selectAllInGrid()
        let multi = m.fileMenu(.gridItem)
        #expect(!multi.contains { $0.action == .toggleFill || $0.action == .toggleSlideshow })
    }

    @Test("菜单栏「显示」（MN-12）：清除筛选 ⌥⌘F 下面是「排序方式 ▸」，最后一组是铺满窗口 ⇧F ／ 幻灯片播放 ⇧⌘F ／ 进入全屏幕 F")
    @MainActor
    func viewMenu() async throws {
        try? await Task.sleep(for: .milliseconds(300))
        let menu = try #require(NSApp.mainMenu?.items.first { $0.title == String(localized: "显示") }?.submenu)
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.delegate?.menuWillOpen?(menu)
        menu.update()
        menu.delegate?.menuDidClose?(menu)
        let visible = menu.items.filter { !$0.isHidden }
        let titles = visible.map { $0.isSeparatorItem ? "—" : $0.title }
        let model = BrowserModel.shared
        let expected = [
            "画廊视图", "图标视图", "—", "全部", "只看图片", "只看视频", "—", "筛选…", "清除筛选", "排序方式", "—",
            "适应窗口", "实际大小", "切换适应窗口 / 实际大小", model.isGrid ? "放大缩略图" : "放大", model.isGrid ? "缩小缩略图" : "缩小",
            // v0.7 C17：「临时查看 RAW」在缩放一组的最后（MN-12、MN-15），负责人 2026-12-07 同意
            "临时查看 RAW",
            // v0.8：“边栏 ⌃⌘S”在缩略图栏上面，“刷新 ⌘R”单独一组在信息面板下面（MN-05、MN-06）
            "—", "边栏", "缩略图栏", "信息面板", "—", "刷新", "—",
            model.fillWindow ? "退出铺满窗口" : "铺满窗口", model.slideshow != nil ? "退出幻灯片" : "幻灯片播放",
            model.isFullScreen ? "退出全屏幕" : "进入全屏幕",
        ].map { $0 == "—" ? $0 : String(localized: String.LocalizationValue($0)) }
        #expect(Array(titles.prefix(expected.count)) == expected)
        func item(_ title: String) throws -> NSMenuItem { try #require(visible.first { $0.title == String(localized: String.LocalizationValue(title)) }) }
        let clear = try item("清除筛选")
        #expect(clear.keyEquivalent == "f" && clear.keyEquivalentModifierMask == [.command, .option])
        let sort = try item("排序方式")
        #expect(sort.submenu?.items.filter { !$0.isSeparatorItem }.count == 5)
        let fill = try #require(visible.first { $0.title == String(localized: "铺满窗口") || $0.title == String(localized: "退出铺满窗口") })
        #expect(fill.keyEquivalent == "f" && fill.keyEquivalentModifierMask == [.shift])
        let show = try #require(visible.first { $0.title == String(localized: "幻灯片播放") || $0.title == String(localized: "退出幻灯片") })
        #expect(show.keyEquivalent == "f" && show.keyEquivalentModifierMask == [.command, .shift])
    }

    @Test("菜单栏的两项和排序：没有文件夹时灰（VX-49、SL-14、ST-18）；状态和右键是同一个函数给的")
    @MainActor
    func viewMenuItems() async throws {
        let empty = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(empty.viewMenuSortItems().first?.enabled == false)
        #expect(empty.viewMenuStageItems().allSatisfy { !$0.enabled })
        #expect(menuTokens(empty.viewMenuStageItems()) == ["toggleFill", "toggleSlideshow"])
        let m = try await model("aurora.jpg")
        let sort = try #require(m.viewMenuSortItems().first)
        #expect(sort.title == String(localized: "排序方式") && sort.submenu == m.sortMenuItems() && sort.enabled)
        // 选一项排序：和面板、空白处右键一样
        m.perform(.sort(ItemSortOrder(key: .name, ascending: false)))
        #expect(m.sortOrder == ItemSortOrder(key: .name, ascending: false))
        #expect(m.viewMenuSortItems().first?.submenu == m.sortMenuItems())
    }
}
