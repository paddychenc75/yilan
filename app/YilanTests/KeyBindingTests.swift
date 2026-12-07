import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 D0-2 按键搬到一处、修饰键按「完全相等」比较（技术方案第五部分 3.2、第 7 节 KeyBindingTests；spec KB-10、KB-11、KB-15 至 KB-17、KB-27）：
// ① 判定表逐行：「0.7 接受」的组合认成对应的命令，「去掉」的组合不认领（handleKey 返回 false、状态不变）
// ③ Esc 顺序：开关全打开，连按 Esc，一次只关一样，先后照 0.6
// 另有：?、逗号、句号「键位对或字符对」的共用判定（美式、德文、法文、拼音下系统给的字符）；Esc 只在两处接的源码扫描

private typealias Mods = NSEvent.ModifierFlags

/// 合成按键：typed 是 characters（实际打出的字符），ignoring 是 charactersIgnoringModifiers（缺省同 typed）。
/// 例如 ⌥⌘F：characters 是「ƒ」，charactersIgnoringModifiers 是「f」（D0-2 第一天本机读出的）
@MainActor
private func keyEvent(_ code: UInt16, _ typed: String = "", _ mods: Mods = [], ignoring: String? = nil) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                  context: nil, characters: typed, charactersIgnoringModifiers: ignoring ?? typed,
                                  isARepeat: false, keyCode: code))
}

@MainActor
private func chord(_ code: UInt16, _ chars: String = "", _ mods: Mods = [], ignoring: String? = nil) throws -> KeyChord {
    KeyChord(try keyEvent(code, chars, mods, ignoring: ignoring))
}

/// 判定表里查到的命令（nil：这一范围不认领）
@MainActor
private func lookup(_ code: UInt16, _ chars: String, _ mods: Mods, _ scope: KeyScope, ignoring: String? = nil) throws -> KeyCommand? {
    KeyBindings.command(for: try chord(code, chars, mods, ignoring: ignoring), in: scope)?.command
}

private let samples = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

/// 按键前后要保持不变的那些状态
private struct State: Equatable {
    var current: URL?
    var viewMode: ViewMode
    var filterPanelOpen: Bool
    var infoVisible: Bool
    var stripVisible: Bool
    var filter: MediaFilter
    var pendingDelete: Bool
    var selection: Set<URL>

    @MainActor
    init(_ m: BrowserModel) {
        current = m.current?.url
        viewMode = m.viewMode
        filterPanelOpen = m.filterPanelOpen
        infoVisible = m.infoVisible
        stripVisible = m.stripVisible
        filter = m.filter
        pendingDelete = m.pendingDelete != nil || m.pendingBatchDelete != nil
        selection = m.grid.selection
    }
}

@Suite("按键判定表（D0-2）")
struct KeyBindingTableTests {
    @Test("① 0.7 接受的组合：每一行认成对应的命令（含规格写明照 0.6 带 ⇧ 也认的单键）")
    @MainActor
    func accepted() throws {
        let rows: [(UInt16, String, Mods, KeyScope, KeyCommand)] = [
            (51, "\u{7F}", [], .shared, .trash),
            (51, "\u{7F}", .command, .shared, .trash),                 // ⌘⌫ 保留
            (53, "\u{1B}", [], .shared, .escape),
            (53, "\u{1B}", .shift, .shared, .escape),
            (18, "1", [], .shared, .rate(1)),
            (23, "5", [], .shared, .rate(5)),
            (29, "0", [], .shared, .rate(0)),
            (83, "1", .numericPad, .shared, .rate(1)),                 // 小键盘
            (18, "1", .control, .shared, .tag(1)),
            (26, "7", .control, .shared, .tag(7)),
            (29, "0", .control, .shared, .tag(0)),
            (89, "7", [.control, .numericPad], .shared, .tag(7)),
            (24, "=", .command, .shared, .zoomIn),
            (24, "+", [.command, .shift], .shared, .zoomIn),
            (69, "+", [.command, .numericPad], .shared, .zoomIn),
            (27, "-", .command, .shared, .zoomOut),
            (78, "-", [.command, .numericPad], .shared, .zoomOut),
            (29, "0", .command, .shared, .zoomActual),
            (25, "9", .command, .shared, .zoomFit),
            (3, "f", .command, .shared, .filterPanel),
            (8, "c", .command, .shared, .copy),
            (18, "1", .command, .shared, .type(.all)),
            (19, "2", .command, .shared, .type(.images)),
            (20, "3", .command, .shared, .type(.videos)),
            (3, "f", [], .shared, .fullScreen),
            (3, "F", .capsLock, .shared, .fullScreen),                 // 大写锁定不算修饰键
            (5, "g", [], .shared, .viewMode),
            (34, "i", [], .shared, .info),
            (34, "I", .shift, .shared, .info),
            (123, "", [.numericPad, .function], .gallery, .previous),  // 方向键带这两个标志，也不算修饰键
            (123, "", [.numericPad, .function, .shift], .gallery, .previous),
            (126, "", .function, .gallery, .previous),
            (116, "", .function, .gallery, .previous),
            (124, "", .function, .gallery, .next),
            (125, "", [.function, .shift], .gallery, .next),
            (121, "", .function, .gallery, .next),
            (115, "", .function, .gallery, .first),
            (119, "", [.function, .shift], .gallery, .last),
            (6, "z", [], .gallery, .zoomToggle),
            (6, "Z", .shift, .gallery, .zoomToggle),
            (17, "t", [], .gallery, .strip),
            (17, "T", .shift, .gallery, .strip),
            (14, "e", [], .gallery, .edit),
            (14, "E", .shift, .gallery, .edit),
            (15, "r", [], .gallery, .rotate(1)),
            (15, "R", .shift, .gallery, .rotate(-1)),
            (49, " ", [], .gallery, .spaceBack),
            (49, " ", .shift, .gallery, .spaceBack),
            (24, "=", .command, .grid, .zoomIn),
            (27, "-", .command, .grid, .zoomOut),
            (29, "0", .command, .grid, .swallow),
            (25, "9", .command, .grid, .swallow),
            (0, "a", .command, .grid, .selectAll),
            (0, "a", [.command, .option], .grid, .deselectAll),   // charactersIgnoringModifiers 是 a
            (8, "c", .command, .grid, .copy),
            (123, "", .function, .grid, .gridMove(.left, extend: false)),
            (124, "", [.function, .shift], .grid, .gridMove(.right, extend: true)),
            (126, "", .function, .grid, .gridMove(.up, extend: false)),
            (125, "", [.function, .shift], .grid, .gridMove(.down, extend: true)),
            (115, "", .function, .grid, .gridEdge(first: true)),
            (119, "", .function, .grid, .gridEdge(first: false)),
            (116, "", .function, .grid, .gridPage(down: false)),
            (121, "", .function, .grid, .gridPage(down: true)),
            (36, "\r", [], .grid, .gridOpen),
            (76, "\u{3}", .numericPad, .grid, .gridOpen),
            (49, " ", [], .grid, .gridOpen),
            (15, "r", [], .grid, .swallow),
            (38, "J", .shift, .grid, .swallow),
        ]
        for (code, chars, mods, scope, command) in rows {
            #expect(try lookup(code, chars, mods, scope) == command, "\(code) \(chars) \(mods.rawValue) \(scope)")
        }
    }

    @Test("F / ⇧F、⌘F / ⌥⌘F / ⇧⌘F / ⌃⌘F 分开：⇧F 是铺满（v0.7 A1），⇧⌘F 是幻灯片（B9），⌥⌘F 清除筛选（D3-1），⌃⌘F 交回系统（KB-15 至 KB-17）")
    @MainActor
    func fKeys() throws {
        #expect(try lookup(3, "f", [], .shared) == .fullScreen)
        #expect(try lookup(3, "F", .shift, .shared) == .fillWindow)
        #expect(try lookup(3, "f", .command, .shared) == .filterPanel)
        #expect(try lookup(3, "ƒ", [.command, .option], .shared, ignoring: "f") == .clearFilter)
        #expect(try lookup(3, "F", [.command, .shift], .shared) == .slideshow)
        #expect(try lookup(3, "\u{6}", [.command, .control], .shared, ignoring: "f") == nil)
        for scope in [KeyScope.gallery, .grid] {
            #expect(try lookup(3, "\u{6}", [.command, .control], scope, ignoring: "f") == nil)
        }
        for binding in KeyBindings.all where [.clearFilter, .fillWindow, .slideshow].contains(binding.command) && binding.chord.key == .char("f") {
            #expect(!binding.allowsRepeat)
        }
    }

    @Test("① 判断不严、这一版不再认领的组合：三个范围都查不到（KB-27）")
    @MainActor
    func removed() throws {
        let rows: [(UInt16, String, Mods)] = [
            (51, "\u{7F}", .shift),                        // ⇧⌫
            (51, "\u{7F}", [.command, .shift]),            // ⇧⌘⌫
            (51, "\u{7F}", .option),
            (3, "f", [.command, .control]),                // ⌃⌘F（charactersIgnoringModifiers 是 f）
            (29, "0", [.command, .option]), (29, "0", [.command, .control]),
            (25, "9", [.command, .option]), (25, "9", [.command, .control]),
            (24, "=", [.command, .option]), (27, "-", [.command, .option]),
            (18, "1", [.command, .option]), (19, "2", [.command, .option]), (20, "3", [.command, .option]),
            (18, "1", [.command, .control]), (19, "2", [.command, .control]), (20, "3", [.command, .control]),
            (0, "A", [.command, .shift]),                  // 图标视图 ⇧⌘A
            (8, "C", [.command, .shift]),
            (5, "G", .shift),                              // ⇧G 0.6 就不认
            (18, "!", .shift),                             // ⇧1 不评星
            (18, "1", [.control, .shift]),                 // ⇧⌃1 不打标签
            (21, "4", .option), (25, "9", .option), (29, "0", .option),   // ⌥4–⌥9、⌥0 没有功能（KB-20）；⌥1–⌥3 是常用文件夹（D4-1）
            (44, "?", .shift), (43, ",", []), (47, ".", []),                                  // ?、逗号、句号：0b 不加新键
            (53, "\u{1B}", .option),
        ]
        for (code, chars, mods) in rows {
            for scope in [KeyScope.shared, .gallery, .grid] {
                #expect(try lookup(code, chars, mods, scope) == nil, "\(code) \(chars) \(mods.rawValue) \(scope)")
            }
        }
    }

    @Test("判定表：同一范围里没有重复的组合；⌘ 加数字按字符认，不带 ⌘ 的数字按键位认")
    @MainActor
    func tableShape() throws {
        for scope in [KeyScope.shared, .gallery, .grid] {
            let chords = KeyBindings.all.filter { $0.scope == scope }.map(\.chord)
            #expect(Set(chords).count == chords.count)
        }
        #expect(try chord(18, "1", .command).key == .code(18))                       // 数字行的 1、2、3、0、9 带 ⌘ 按键位认
        #expect(try chord(83, "1", [.command, .numericPad]).key == .char("1"))       // 小键盘带 ⌘ 仍按字符认
        #expect(try chord(21, "4", .command).key == .char("4"))                      // 别的数字键带 ⌘ 仍按字符认
        #expect(try chord(18, "¡", .option, ignoring: "1").key == .code(18))
        #expect(try chord(3, "F", [.command, .shift]) == KeyChord(.char("f"), [.command, .shift]))
        // typed 不参与比较
        #expect(KeyChord(.code(43), [], typed: ",") == KeyChord(.code(43), [], typed: "，"))
    }
}

@Suite("⌘1–⌘3、⌘0、⌘9 按键位认（0.6 已有的快捷键在法文键盘上照旧）")
struct CommandDigitKeyTests {
    /// 字符是各布局下系统实际给的：美式数字行直接打出数字；法文（AZERTY）数字行不按 ⇧ 打出 & é " à ç，按 ⇧ 才是数字
    @Test("美式键盘：⌘ 加数字行和小键盘都认；⇧⌘ 也认；⌥ / ⌃ 加 ⌘ 不认")
    @MainActor
    func usLayout() throws {
        let rows: [(UInt16, String, Mods, KeyScope, KeyCommand?)] = [
            (18, "1", .command, .shared, .type(.all)),
            (19, "2", .command, .shared, .type(.images)),
            (20, "3", .command, .shared, .type(.videos)),
            (29, "0", .command, .shared, .zoomActual),
            (25, "9", .command, .shared, .zoomFit),
            (18, "!", [.command, .shift], .shared, .type(.all)),
            (29, ")", [.command, .shift], .shared, .zoomActual),
            (83, "1", [.command, .numericPad], .shared, .type(.all)),     // 小键盘照 0.6
            (82, "0", [.command, .numericPad], .shared, .zoomActual),
            (92, "9", [.command, .numericPad], .shared, .zoomFit),
            (29, "0", .command, .grid, .swallow),
            (25, "(", [.command, .shift], .grid, .swallow),
            (18, "1", [.command, .option], .shared, nil),
            (18, "1", [.command, .control], .shared, nil),
            (18, "!", [.command, .shift, .option], .shared, nil),
            (21, "4", .command, .shared, nil),                             // ⌘4 不是快捷键
            (21, "$", [.command, .shift], .shared, nil),
        ]
        for (code, chars, mods, scope, command) in rows {
            #expect(try lookup(code, chars, mods, scope) == command, "\(code) \(chars) \(mods.rawValue) \(scope)")
        }
    }

    @Test("法文键盘：⇧⌘ 加数字行（0.6 能用的按法）和 ⌘ 加数字行都认；⌥⌘ 不认")
    @MainActor
    func frenchLayout() throws {
        let rows: [(UInt16, String, Mods, KeyScope, KeyCommand?)] = [
            (18, "1", [.command, .shift], .shared, .type(.all)),
            (19, "2", [.command, .shift], .shared, .type(.images)),
            (20, "3", [.command, .shift], .shared, .type(.videos)),
            (29, "0", [.command, .shift], .shared, .zoomActual),
            (25, "9", [.command, .shift], .shared, .zoomFit),
            (18, "&", .command, .shared, .type(.all)),
            (19, "é", .command, .shared, .type(.images)),
            (20, "\"", .command, .shared, .type(.videos)),
            (29, "à", .command, .shared, .zoomActual),
            (25, "ç", .command, .shared, .zoomFit),
            (29, "0", [.command, .shift], .grid, .swallow),
            (25, "ç", .command, .grid, .swallow),
            (18, "1", [.command, .shift, .option], .shared, nil),
            (29, "à", [.command, .control], .shared, nil),
        ]
        for (code, chars, mods, scope, command) in rows {
            #expect(try lookup(code, chars, mods, scope) == command, "\(code) \(chars) \(mods.rawValue) \(scope)")
        }
    }

    @Test("走分发：法文键盘 ⇧⌘2 / ⇧⌘1、⌘ 加 & 切类型，美式 ⌘2 切类型；⌥⌘2 不切")
    @MainActor
    func dispatch() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        #expect(m.handleKey(try T5.key(19, "2", [.command, .shift])))
        #expect(m.filter == .images)
        #expect(m.handleKey(try T5.key(18, "1", [.command, .shift])))
        #expect(m.filter == .all)
        #expect(m.handleKey(try T5.key(19, "2", .command)))
        #expect(m.filter == .images)
        #expect(m.handleKey(try T5.key(18, "&", .command)))
        #expect(m.filter == .all)
        #expect(m.handleKey(try T5.key(20, "3", .command)))      // 没有视频：认领了，类型不变（同 0.6）
        #expect(m.filter == .all)
        #expect(!m.handleKey(try T5.key(19, "é", [.command, .option])))
        #expect(m.filter == .all)
    }
}

@Suite("?、逗号、句号：键位对或字符对（prd 1.9 第 12 条）")
struct KeySymbolMatchTests {
    /// 美式、德文、法文键盘和拼音输入法下系统实际给的字符（D0-2 第一天在本机验证：
    /// 美式 / 德文 / 法文用 UCKeyTranslate 按各自布局算出，拼音用当前输入法下合成的 NSEvent 读出）
    @Test("各键盘布局下的认与不认")
    @MainActor
    func layouts() throws {
        typealias S = KeyChord.Symbol
        let rows: [(String, UInt16, String, Mods, S, Bool)] = [
            ("美式 ⇧/", 44, "?", .shift, .question, true),
            ("美式 /", 44, "/", [], .question, false),
            ("美式 ⇧⌘/（系统的帮助搜索）", 44, "?", [.command, .shift], .question, false),
            ("美式 ,", 43, ",", [], .comma, true),
            ("美式 ⇧,", 43, "<", .shift, .comma, false),
            ("美式 ⌘,（设置）", 43, ",", .command, .comma, false),
            ("美式 .", 47, ".", [], .period, true),
            ("美式 ⇧.", 47, ">", .shift, .period, false),
            ("美式 ⌥.", 47, "≥", .option, .period, false),
            ("美式 ⌃.", 47, ".", .control, .period, false),
            ("拼音 ,", 43, "，", [], .comma, true),
            ("拼音 .", 47, "。", [], .period, true),
            ("拼音 ⇧/", 44, "？", .shift, .question, true),
            ("拼音 ⇧.", 47, "》", .shift, .period, false),
            ("拼音 ⌘,", 43, ",", .command, .comma, false),
            ("德文 ⇧ß", 27, "?", .shift, .question, true),
            ("德文 ß", 27, "ß", [], .question, false),
            ("德文 ,", 43, ",", [], .comma, true),
            ("德文 ⇧,", 43, ";", .shift, .comma, false),
            ("德文 .", 47, ".", [], .period, true),
            ("法文 ⇧ 加 43 号键打出 .", 43, ".", .shift, .period, true),
            ("法文 ⇧ 加 43 号键不是逗号", 43, ".", .shift, .comma, false),
            ("法文 46 号键打出 ,", 46, ",", [], .comma, true),
            ("法文 ⇧ 加 46 号键打出 ?", 46, "?", .shift, .question, true),
            ("法文 ⌘ 加 46 号键", 46, ",", .command, .comma, false),
        ]
        for (name, code, chars, mods, symbol, expected) in rows {
            #expect(try chord(code, chars, mods).matches(symbol) == expected, "\(name)")
        }
    }
}

@Suite("按键分发：修饰键不严的组合（D0-2）")
struct KeyDispatchStrictTests {
    @Test("⌥⌘F 没有筛选生效时认领、什么都不变（清除见 D3-1 的测试；⇧⌘F 是幻灯片，见 SlideshowModelTests）；⇧F 大图里开关铺满、图标视图里没有反应（v0.7 A1）；⌘F 开关筛选面板；⌃⌘F 交回系统")
    @MainActor
    func fFamily() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        for grid in [false, true] {
            m.setViewMode(grid ? .grid : .gallery)
            for open in [false, true] {
                if m.filterPanelOpen != open { m.toggleFilterPanel() }
                #expect(m.filterPanelOpen == open)
                let before = State(m)
                #expect(m.handleKey(try T5.key(3, "F", .shift)))
                #expect(m.fillWindow == !grid)
                if !grid { #expect(m.handleKey(try T5.key(3, "F", .shift))) }   // 再按一次退出铺满
                #expect(!m.fillWindow)
                #expect(m.handleKey(try keyEvent(3, "ƒ", [.command, .option], ignoring: "f")))
                #expect(!m.handleKey(try keyEvent(3, "\u{6}", [.command, .control], ignoring: "f")))
                #expect(State(m) == before)
            }
            #expect(m.handleKey(try T5.key(3, "f", .command)))
            #expect(!m.filterPanelOpen)
            #expect(m.handleKey(try T5.key(3, "f", .command)))
            #expect(m.filterPanelOpen)
            m.closeFilterPanel()
        }
    }

    @Test("⇧⌫、⇧⌘⌫ 不再删除，⌘⌫ 仍然移到废纸篓（先弹确认）；⌥ / ⌃ 加 ⌘ 数字不再切类型、不再缩放")
    @MainActor
    func removedCombos() throws {
        let dir = try MetaFixtures.copy(samples)
        let m = try T5.model(dir)
        let before = State(m)
        #expect(!m.handleKey(try T5.key(51, "\u{7F}", .shift)))
        #expect(!m.handleKey(try T5.key(51, "\u{7F}", [.command, .shift])))
        for (code, chars) in [(18, "1"), (19, "2"), (20, "3"), (29, "0"), (25, "9"), (24, "="), (27, "-")] as [(UInt16, String)] {
            #expect(!m.handleKey(try T5.key(code, chars, [.command, .option])))
            #expect(!m.handleKey(try T5.key(code, chars, [.command, .control])))
        }
        #expect(State(m) == before)
        #expect(m.handleKey(try T5.key(19, "2", .command)))
        #expect(m.filter == .images)
        #expect(m.handleKey(try T5.key(18, "1", .command)))
        #expect(m.filter == .all)
        #expect(m.handleKey(try T5.key(51, "\u{7F}", .command)))
        #expect(m.pendingDelete != nil)
        m.cancelDelete()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.count == samples.count)
    }

    @Test("单键带 ⇧ 照 0.6：⇧I、⇧T、⇧Esc、⇧→ 和不带 ⇧ 一样；⇧G、⇧1 没有反应")
    @MainActor
    func shiftSingles() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        #expect(m.handleKey(try T5.key(34, "I", .shift)))
        #expect(m.infoVisible)
        #expect(m.handleKey(try T5.key(53, "\u{1B}", .shift)))
        #expect(!m.infoVisible)
        let strip = m.stripVisible
        #expect(m.handleKey(try T5.key(17, "T", .shift)))
        #expect(m.stripVisible != strip)
        let first = m.currentIndex
        #expect(m.handleKey(try T5.key(124, "", [.function, .shift])))
        #expect(m.currentIndex == (first ?? 0) + 1)
        let before = State(m)
        #expect(!m.handleKey(try T5.key(5, "G", .shift)))
        #expect(!m.handleKey(try T5.key(18, "!", .shift)))
        #expect(State(m) == before)
        #expect(m.ratings[m.current!.url] == nil)
    }

    @Test("图标视图：⌘A 全选、⌥⌘A 取消全选；⇧⌘A 不再全选")
    @MainActor
    func gridSelectAll() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.setViewMode(.grid)
        m.gridClick(m.items[1].url, command: false, shift: false)
        let before = State(m)
        #expect(!m.handleKey(try T5.key(0, "A", [.command, .shift])))
        #expect(State(m) == before)
        #expect(m.handleKey(try T5.key(0, "a", .command)))
        #expect(m.grid.selection.count == samples.count)
        #expect(m.handleKey(try keyEvent(0, "å", [.command, .option], ignoring: "a")))
        #expect(m.grid.selection.isEmpty)
    }
}

@Suite("Esc 顺序（D0-2，KB-10、KB-11）")
struct EscapeOrderTests {
    @Test("③ 大图视图：标签面板 → 相机预览气泡 → 筛选面板 → 信息面板 → 全屏 → 回图标视图，一次只做一件")
    @MainActor
    func gallery() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.setViewMode(.grid)
        m.openFromGrid(m.items[1].url)
        #expect(!m.isGrid && m.cameFromGrid)
        let url = try #require(m.current?.url)
        m.tagsPanelTargets = [url]
        m.cameraPreviewPopoverURL = url
        m.toggleFilterPanel()
        m.setInfoVisible(true)
        m.isFullScreen = true      // 测试里没有真窗口，toggleFullScreen 不会真的退出
        #expect(m.tagsPanelOpen && m.cameraPreviewPopoverOpen && m.filterPanelOpen && m.infoVisible)

        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.tagsPanelOpen && m.cameraPreviewPopoverOpen && m.filterPanelOpen && m.infoVisible)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.cameraPreviewPopoverOpen && m.filterPanelOpen && m.infoVisible)
        #expect(m.handleKey(try T5.key(53, "\u{1B}", .shift)))   // ⇧Esc 一样
        #expect(!m.filterPanelOpen && m.infoVisible)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.infoVisible)
        #expect(m.handleKey(try T5.key(53)))          // 全屏：这一次只退出全屏
        #expect(!m.isGrid && m.cameFromGrid)
        m.isFullScreen = false
        #expect(m.handleKey(try T5.key(53)))
        #expect(m.isGrid)
        // 什么都没开：图标视图里没有选中时交回系统
        m.deselectAllInGrid()
        #expect(!m.handleKey(try T5.key(53)))
    }

    @Test("③ 图标视图：标签面板 → 相机预览气泡 → 筛选面板 → 信息面板 → 取消全选 → 退出全屏")
    @MainActor
    func grid() throws {
        let m = try T5.model(try MetaFixtures.copy(samples))
        m.setViewMode(.grid)
        m.gridClick(m.items[2].url, command: false, shift: false)
        let url = try #require(m.current?.url)
        m.tagsPanelTargets = [url]
        m.cameraPreviewPopoverURL = url
        m.toggleFilterPanel()
        m.setInfoVisible(true)
        m.isFullScreen = true
        #expect(m.tagsPanelOpen && m.cameraPreviewPopoverOpen && m.filterPanelOpen && m.infoVisible)

        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.tagsPanelOpen && m.cameraPreviewPopoverOpen)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.cameraPreviewPopoverOpen && m.filterPanelOpen)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.filterPanelOpen && m.infoVisible)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.infoVisible && !m.grid.selection.isEmpty)
        #expect(m.handleKey(try T5.key(53)))
        #expect(m.grid.selection.isEmpty)
        #expect(m.handleKey(try T5.key(53)))          // 全屏：退出全屏（测试里没有窗口，状态不变）
        #expect(m.isGrid)
        m.isFullScreen = false
        #expect(!m.handleKey(try T5.key(53)))
    }

    @Test("Esc 只在两处接：keyCode == 53 只出现在 BrowserModel+Keys.swift 和编辑自己的一套（BrowserModel+Edit.swift）")
    func sourceScan() throws {
        let hits = try T5.sources().filter { $0.lines.contains { $0.contains("keyCode == 53") } }.map(\.path)
        #expect(Set(hits).isSubset(of: ["Model/BrowserModel+Keys.swift", "Model/BrowserModel+Edit.swift"]), "\(hits)")
        #expect(hits.contains("Model/BrowserModel+Keys.swift"))
    }
}
