import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 D0-2 按键搬到一处、修饰键按「完全相等」比较（技术方案 v0.7 第五部分 3.2；spec KB-10、KB-11、KB-15 至 KB-17、KB-27）。
// v0.8 K2 起判定表只剩固定键（技术方案第一部分 3.3）：能改的动作在查找表里，0.7 判定表逐行的对照搬进了 Legacy07ParityTests。
// 这里留下：① 固定键表逐行；② 走分发的几组（修饰键不严的组合、法文键盘 ⌘ 加数字、⇧ 单键）；③ Esc 顺序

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
private func abc() throws -> KeyLayout { try #require(KeyLayout.load(id: "com.apple.keylayout.ABC")) }

@MainActor
private func chord(_ code: UInt16, _ chars: String = "", _ mods: Mods = [], ignoring: String? = nil) throws -> KeyChord {
    KeyChord(try keyEvent(code, chars, mods, ignoring: ignoring), layout: try abc())
}

/// 固定键表里查到的命令（nil：这一范围不认领）
@MainActor
private func lookup(_ code: UInt16, _ chars: String, _ mods: Mods, _ scope: KeyScope, ignoring: String? = nil) throws -> KeyCommand? {
    KeyBindings.command(for: try chord(code, chars, mods, ignoring: ignoring), in: scope)?.command
}

/// 默认数据、美式布局的查找表里查到的动作
@MainActor
private func action(_ code: UInt16, _ mods: KeyChord.Mods = []) throws -> ShortcutAction? {
    Keymap.standard.resolved(in: try abc())[KeyChord(.code(code), mods)]?.action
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

@Suite("固定键表（v0.8 K2：判定表只剩固定键）")
struct KeyBindingTableTests {
    @Test("① 固定键逐行：Esc、⌘C、图标视图的方向键、Home / End、PageUp / PageDown、回车、空格、⌘A、⌥⌘A；大图的方向键这些在查找表里（8.37 KO-05）")
    @MainActor
    func fixedRows() throws {
        let rows: [(UInt16, String, Mods, KeyScope, KeyCommand)] = [
            (53, "\u{1B}", [], .shared, .escape),
            (53, "\u{1B}", .shift, .shared, .escape),
            (8, "c", .command, .shared, .copy),
            (125, "", [.numericPad, .function, .command], .gallery, .enterFolder),  // 方向键带这两个标志，也不算修饰键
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
        ]
        for (code, chars, mods, scope, command) in rows {
            #expect(try lookup(code, chars, mods, scope) == command, "\(code) \(chars) \(mods.rawValue) \(scope)")
        }
        // 回车、空格看大图按住只算一次
        for binding in KeyBindings.all where binding.command == .gridOpen { #expect(!binding.allowsRepeat) }
        // 大图里的固定键只剩 ⌘↓；方向键、Home / End、PageUp / PageDown、空格（带不带 ⇧）在查找表里
        #expect(KeyBindings.all.filter { $0.scope == .gallery }.map(\.chord) == [KeyChord(.code(KeyCode.down), .command)])
        for mods in [Mods(), .shift] {
            for (code, chars) in [(UInt16(123), ""), (124, ""), (126, ""), (125, ""), (115, ""), (119, ""), (116, ""), (121, ""), (49, " ")] {
                #expect(try lookup(code, chars, mods, .gallery) == nil, "\(code)")
            }
        }
        // 能改的动作和固定键表不重叠（技术方案 3.3）；只有图标视图的方向键这些和“上一个”等的键重叠，图标视图先认固定键（KO-07）
        let layout = try abc()
        let table = Keymap.standard.resolved(in: layout)
        let gridFirst: Set<ShortcutAction> = [.goPrevious, .goNext, .goFirst, .goLast, .videoPlayPause]
        for binding in KeyBindings.all {
            let physical: KeyChord
            switch binding.chord.key {
            case .code: physical = binding.chord
            case .char(let c): physical = Keymap.chord(for: .char(c, 0, binding.chord.mods), in: layout)
            }
            if binding.scope == .grid, let a = table[physical]?.action {
                #expect(gridFirst.contains(a), "\(binding.chord) \(a.rawValue)")
            } else {
                #expect(table[physical] == nil, "\(binding.chord)")
            }
        }
    }

    @Test("F 一族（KB-15 至 KB-17）：F 全屏、⇧F 铺满、⌘F 筛选面板、⌥⌘F 清除筛选、⇧⌘F 幻灯片，⌃⌘F 交回系统；后三个按住只算一次")
    @MainActor
    func fKeys() throws {
        #expect(try action(3) == .fullScreen)
        #expect(try action(3, .shift) == .fillWindow)
        #expect(try action(3, .command) == .filterPanel)
        #expect(try action(3, [.command, .option]) == .filterClear)
        #expect(try action(3, [.command, .shift]) == .slideshow)
        #expect(try action(3, [.command, .control]) == nil)
        for a in [ShortcutAction.filterClear, .fillWindow, .slideshow] { #expect(!a.defaults.repeats) }
    }

    @Test("① 判断不严、0.7 就不再认领的组合：固定键表和查找表都查不到（KB-27）")
    @MainActor
    func removed() throws {
        let rows: [(UInt16, String, Mods)] = [
            (51, "\u{7F}", .shift),                        // ⇧⌫（⌫ 没有派生键，KC-51）
            (51, "\u{7F}", [.command, .shift]),            // ⇧⌘⌫
            (51, "\u{7F}", .option),
            (51, "\u{7F}", .command),                      // ⌘⌫（8.37 KO-03）
            (3, "f", [.command, .control]),                // ⌃⌘F（charactersIgnoringModifiers 是 f）
            (29, "0", [.command, .option]), (29, "0", [.command, .control]),
            (25, "9", [.command, .option]), (25, "9", [.command, .control]),
            (24, "=", [.command, .option]), (27, "-", [.command, .option]),
            (18, "1", [.command, .option]), (19, "2", [.command, .option]), (20, "3", [.command, .option]),
            (18, "1", [.command, .control]), (19, "2", [.command, .control]), (20, "3", [.command, .control]),
            (0, "A", [.command, .shift]),                  // 图标视图 ⇧⌘A
            (18, "1", [.control, .shift]),                 // ⇧⌃1 不打标签
            (21, "4", .option), (25, "9", .option), (29, "0", .option),   // ⌥4–⌥9、⌥0 没有功能（KB-20）
            (44, "/", []),                                 // 不按 ⇧ 的 / 不是 ?
            (53, "\u{1B}", .option),
        ]
        // 0.9 起 ⇧⌘C、⇧⌘S 在可改键表里领取，普通 ⌘C 仍由固定键表处理。
        #expect(try action(8, [.command, .shift]) == .videoCopyFrame)
        #expect(try action(1, [.command, .shift]) == .videoSaveFrame)
        // ⇧1：没做 KC10 时不评星（和 0.7 一样，KC-52）；做了是“评 1 星并跳”（KC-172，ShiftRateTests）
        for scope in [KeyScope.shared, .gallery, .grid] {
            #expect(try lookup(18, "!", .shift, scope) == nil)
        }
        #expect(try action(18, KeyChord.Mods(.shift)) == (BuildFeature.shiftRateAdvance.isBuilt ? .rate1 : nil))
        for (code, chars, mods) in rows {
            for scope in [KeyScope.shared, .gallery, .grid] {
                #expect(try lookup(code, chars, mods, scope) == nil, "\(code) \(chars) \(mods.rawValue) \(scope)")
            }
            #expect(try action(code, KeyChord.Mods(mods)) == nil, "\(code) \(chars) \(mods.rawValue)")
        }
    }

    @Test("KeyChord：位置键（数字行、小键盘、方向键、F 键……）带不带修饰键都按键码认；字母、符号按布局打出的字符认，不看 charactersIgnoringModifiers")
    @MainActor
    func chordShape() throws {
        for scope in [KeyScope.shared, .gallery, .grid] {
            let chords = KeyBindings.all.filter { $0.scope == scope }.map(\.chord)
            #expect(Set(chords).count == chords.count)
        }
        #expect(try chord(18, "1", .command).key == .code(18))
        #expect(try chord(83, "1", [.command, .numericPad]).key == .code(83))
        #expect(try chord(21, "4", .command).key == .code(21))
        #expect(try chord(18, "¡", .option, ignoring: "1").key == .code(18))
        #expect(try chord(3, "F", [.command, .shift]) == KeyChord(.char("f"), [.command, .shift]))
        #expect(try chord(3, "F", .capsLock) == KeyChord(.char("f"), []))                 // 大写锁定不算修饰键
        #expect(try chord(33, "【", [], ignoring: "【") == KeyChord(.char("["), []))       // 拼音下给全角，按布局认
        #expect(try chord(44, "?", .shift) == KeyChord(.char("/"), [.shift]))
    }
}

@Suite("⌘1–⌘3、⌘0、⌘9 按键位认（0.6 已有的快捷键在法文键盘上照旧）")
struct CommandDigitKeyTests {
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

@Suite("按键分发：修饰键不严的组合（D0-2）")
struct KeyDispatchStrictTests {
    @Test("⌥⌘F 没有筛选生效时认领、什么都不变（清除见 D3-1 的测试；⇧⌘F 是幻灯片，见 SlideshowModelTests）；⇧F 大图里开关铺满、网格临览焦点项（VA5-35）；⌘F 开关筛选面板；⌃⌘F 交回系统")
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
                #expect(m.fillWindow && !m.isGrid)
                #expect(m.handleKey(try T5.key(3, "F", .shift)))
                if grid {
                    #expect(!m.filterPanelOpen && m.cameFromGrid)
                    m.returnToGrid()
                    #expect(m.isGrid && m.grid.selection == before.selection)
                    if open { m.toggleFilterPanel() }
                }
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

    @Test("⇧⌫、⇧⌘⌫、⌘⌫ 不删除（⌘⌫ 2026-12-21 晚起不删，8.37 KO-03），⌫ 移到废纸篓（先弹确认）；⌥ / ⌃ 加 ⌘ 数字不再切类型、不再缩放")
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
        #expect(!m.handleKey(try T5.key(51, "\u{7F}", .command)))
        #expect(m.pendingDelete == nil)
        #expect(m.handleKey(try T5.key(51, "\u{7F}")))
        #expect(m.pendingDelete != nil)
        m.cancelDelete()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.count == samples.count)
    }

    @Test("单键带 ⇧：⇧I、⇧T、⇧Esc、⇧→ 和不带 ⇧ 一样；⇧G 这一版起和 G 一样（KC-53）；⇧1 没做 KC10 时没有反应（KC-52）")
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
        if !BuildFeature.shiftRateAdvance.isBuilt {
            let before = State(m)
            #expect(!m.handleKey(try T5.key(18, "!", .shift)))
            #expect(State(m) == before)
            #expect(m.ratings[m.current!.url] == nil)
        }
        #expect(m.handleKey(try T5.key(5, "G", .shift)))
        #expect(m.viewMode == .grid)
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
