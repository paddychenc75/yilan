import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// v0.8 第一部分 K1：默认按键和 0.7 完全一样（技术方案第一部分第 7 节 Legacy07ParityTests；spec KC-129、KC-39、KC-43、KC-53、KC-97、KA-80）。
// 0.7 的键从 0.7 的代码原样抄成测试数据（下面写明出处），K2、K4 改掉那些代码以后这份数据照样在：
// ① 分发：BrowserModel+Keys.swift 的判定表 KeyBindings.all（143 行）、KeyChord(_ event:) 的认键规则、
//    KeyChord.matches 的“键位或字符”（?、逗号、句号）、视频那一层（J / L / M、空格）、分发的层次（标签 → ? → 共用 → 大图 → 视频；
//    图标视图：标签 → 图标视图 → ? → 共用）。对 ABC、法文、德文三种布局的每个键码 × 16 种修饰键组合，
//    默认数据的查找表查到的动作和 0.7 分发的结果逐个比：0.7 认领的认成同一个动作（固定键不进查找表，仍由 KeyBindings 认），
//    0.7 不认领的仍不认领——只有这一版的新默认键（KA-27 至 KA-35）、0.7 由菜单执行的 ⌥⌘C / ⇧⌘E（KC-118）、
//    决定 5 列出的 ⇧G、⇧逗号、⇧句号（KA-19、KA-57、KA-58）、图标视图里吞掉的逐帧（KC-111）例外。
// ② 菜单：FileActions.swift、YilanApp.swift、BrowserModel+Batch / StageMode / Slideshow / Favorites、ZoomControl.swift 里写死的键，
//    和 MenuShortcut.for / Keymap.keyboardShortcut(for:) 逐项相等（K4 接上后菜单逐字不变）。
// ③ 显示：ShortcutCatalog.swift（设置 › 快捷键和速查表）里写的键帽文字。

private typealias M = KeyChord.Mods

/// 0.7 判定表的范围、键、结果
private enum OldScope { case shared, gallery, grid }
private enum OldKey: Hashable { case code(UInt16), char(String) }
private enum Old: Hashable {
    /// 认成这个动作
    case act(ShortcutAction)
    /// 固定键（Esc、方向键、Home / End、PageUp / PageDown、空格、回车、⌘A、⌥⌘A、⌘C）：不进查找表，仍由 KeyBindings 认
    case fixed
    /// 图标视图里认领但什么都不做
    case swallow
}

/// 0.7 判定表 KeyBindings.all，原样（0.7.0 的 BrowserModel+Keys.swift，按 shared、gallery、grid 的顺序）：范围、键、修饰键、结果、按住连续
private let legacy07Rows: [(OldScope, OldKey, M, Old, Bool)] = [
        (.shared, .code(51), [], .act(.trash), true),
        (.shared, .code(51), [.command], .act(.trash), true),
        (.shared, .code(53), [], .fixed, true),
        (.shared, .code(53), [.shift], .fixed, true),
        (.shared, .char("="), [.command], .act(.zoomIn), true),
        (.shared, .char("+"), [.shift, .command], .act(.zoomIn), true),
        (.shared, .char("+"), [.command], .act(.zoomIn), true),
        (.shared, .char("-"), [.command], .act(.zoomOut), true),
        (.shared, .char("−"), [.command], .act(.zoomOut), true),
        (.shared, .char("0"), [.command], .act(.zoomActual), true),
        (.shared, .char("9"), [.command], .act(.zoomFit), true),
        (.shared, .char("f"), [.command], .act(.filterPanel), true),
        (.shared, .char("f"), [.option, .command], .act(.filterClear), false),
        (.shared, .char("f"), [.shift, .command], .act(.slideshow), false),
        (.shared, .char("c"), [.command], .fixed, true),
        (.shared, .char("1"), [.command], .act(.typeAll), true),
        (.shared, .char("2"), [.command], .act(.typeImages), true),
        (.shared, .char("3"), [.command], .act(.typeVideos), true),
        (.shared, .char("f"), [], .act(.fullScreen), true),
        (.shared, .char("f"), [.shift], .act(.fillWindow), false),
        (.shared, .char("g"), [], .act(.viewToggleMode), true),
        (.shared, .char("i"), [], .act(.info), true),
        (.shared, .char("i"), [.shift], .act(.info), true),
        (.shared, .code(18), [.command], .act(.typeAll), true),
        (.shared, .code(18), [.shift, .command], .act(.typeAll), true),
        (.shared, .code(19), [.command], .act(.typeImages), true),
        (.shared, .code(19), [.shift, .command], .act(.typeImages), true),
        (.shared, .code(20), [.command], .act(.typeVideos), true),
        (.shared, .code(20), [.shift, .command], .act(.typeVideos), true),
        (.shared, .code(29), [.command], .act(.zoomActual), true),
        (.shared, .code(29), [.shift, .command], .act(.zoomActual), true),
        (.shared, .code(25), [.command], .act(.zoomFit), true),
        (.shared, .code(25), [.shift, .command], .act(.zoomFit), true),
        (.shared, .code(18), [.option], .act(.favorite(0)), false),
        (.shared, .code(83), [.option], .act(.favorite(0)), false),
        (.shared, .code(19), [.option], .act(.favorite(1)), false),
        (.shared, .code(84), [.option], .act(.favorite(1)), false),
        (.shared, .code(20), [.option], .act(.favorite(2)), false),
        (.shared, .code(85), [.option], .act(.favorite(2)), false),
        (.shared, .code(18), [], .act(.rate(1)), false),
        (.shared, .code(18), [.control], .act(.tag(1)), false),
        (.shared, .code(19), [], .act(.rate(2)), false),
        (.shared, .code(19), [.control], .act(.tag(2)), false),
        (.shared, .code(20), [], .act(.rate(3)), false),
        (.shared, .code(20), [.control], .act(.tag(3)), false),
        (.shared, .code(21), [], .act(.rate(4)), false),
        (.shared, .code(21), [.control], .act(.tag(4)), false),
        (.shared, .code(22), [.control], .act(.tag(6)), false),
        (.shared, .code(23), [], .act(.rate(5)), false),
        (.shared, .code(23), [.control], .act(.tag(5)), false),
        (.shared, .code(26), [.control], .act(.tag(7)), false),
        (.shared, .code(29), [], .act(.rate(0)), false),
        (.shared, .code(29), [.control], .act(.tag(0)), false),
        (.shared, .code(82), [], .act(.rate(0)), false),
        (.shared, .code(82), [.control], .act(.tag(0)), false),
        (.shared, .code(83), [], .act(.rate(1)), false),
        (.shared, .code(83), [.control], .act(.tag(1)), false),
        (.shared, .code(84), [], .act(.rate(2)), false),
        (.shared, .code(84), [.control], .act(.tag(2)), false),
        (.shared, .code(85), [], .act(.rate(3)), false),
        (.shared, .code(85), [.control], .act(.tag(3)), false),
        (.shared, .code(86), [], .act(.rate(4)), false),
        (.shared, .code(86), [.control], .act(.tag(4)), false),
        (.shared, .code(87), [], .act(.rate(5)), false),
        (.shared, .code(87), [.control], .act(.tag(5)), false),
        (.shared, .code(88), [.control], .act(.tag(6)), false),
        (.shared, .code(89), [.control], .act(.tag(7)), false),
        (.gallery, .code(123), [], .fixed, true),
        (.gallery, .code(123), [.shift], .fixed, true),
        (.gallery, .code(126), [], .fixed, true),
        (.gallery, .code(126), [.shift], .fixed, true),
        (.gallery, .code(116), [], .fixed, true),
        (.gallery, .code(116), [.shift], .fixed, true),
        (.gallery, .code(124), [], .fixed, true),
        (.gallery, .code(124), [.shift], .fixed, true),
        (.gallery, .code(125), [], .fixed, true),
        (.gallery, .code(125), [.shift], .fixed, true),
        (.gallery, .code(121), [], .fixed, true),
        (.gallery, .code(121), [.shift], .fixed, true),
        (.gallery, .code(115), [], .fixed, true),
        (.gallery, .code(115), [.shift], .fixed, true),
        (.gallery, .code(119), [], .fixed, true),
        (.gallery, .code(119), [.shift], .fixed, true),
        (.gallery, .char("z"), [], .act(.zoomToggle), true),
        (.gallery, .char("z"), [.shift], .act(.zoomToggle), true),
        (.gallery, .char("t"), [], .act(.viewStrip), true),
        (.gallery, .char("t"), [.shift], .act(.viewStrip), true),
        (.gallery, .char("e"), [], .act(.edit), true),
        (.gallery, .char("e"), [.shift], .act(.edit), true),
        (.gallery, .char("r"), [], .act(.rotateRight), true),
        (.gallery, .char("r"), [.shift], .act(.rotateLeft), true),
        (.gallery, .code(49), [], .fixed, true),
        (.gallery, .code(49), [.shift], .fixed, true),
        (.grid, .char("="), [.command], .act(.zoomIn), true),
        (.grid, .char("+"), [.shift, .command], .act(.zoomIn), true),
        (.grid, .char("+"), [.command], .act(.zoomIn), true),
        (.grid, .char("-"), [.command], .act(.zoomOut), true),
        (.grid, .char("−"), [.command], .act(.zoomOut), true),
        (.grid, .char("0"), [.command], .swallow, true),
        (.grid, .char("9"), [.command], .swallow, true),
        (.grid, .char("a"), [.command], .fixed, true),
        (.grid, .char("a"), [.option, .command], .fixed, true),
        (.grid, .char("c"), [.command], .fixed, true),
        (.grid, .code(123), [], .fixed, true),
        (.grid, .code(123), [.shift], .fixed, true),
        (.grid, .code(124), [], .fixed, true),
        (.grid, .code(124), [.shift], .fixed, true),
        (.grid, .code(126), [], .fixed, true),
        (.grid, .code(126), [.shift], .fixed, true),
        (.grid, .code(125), [], .fixed, true),
        (.grid, .code(125), [.shift], .fixed, true),
        (.grid, .code(29), [.command], .swallow, true),
        (.grid, .code(29), [.shift, .command], .swallow, true),
        (.grid, .code(25), [.command], .swallow, true),
        (.grid, .code(25), [.shift, .command], .swallow, true),
        (.grid, .code(115), [], .fixed, true),
        (.grid, .code(115), [.shift], .fixed, true),
        (.grid, .code(119), [], .fixed, true),
        (.grid, .code(119), [.shift], .fixed, true),
        (.grid, .code(116), [], .fixed, true),
        (.grid, .code(116), [.shift], .fixed, true),
        (.grid, .code(121), [], .fixed, true),
        (.grid, .code(121), [.shift], .fixed, true),
        (.grid, .code(36), [], .fixed, false),
        (.grid, .code(36), [.shift], .fixed, false),
        (.grid, .code(76), [], .fixed, false),
        (.grid, .code(76), [.shift], .fixed, false),
        (.grid, .code(49), [], .fixed, false),
        (.grid, .code(49), [.shift], .fixed, false),
        (.grid, .char("z"), [], .swallow, true),
        (.grid, .char("z"), [.shift], .swallow, true),
        (.grid, .char("t"), [], .swallow, true),
        (.grid, .char("t"), [.shift], .swallow, true),
        (.grid, .char("r"), [], .swallow, true),
        (.grid, .char("r"), [.shift], .swallow, true),
        (.grid, .char("e"), [], .swallow, true),
        (.grid, .char("e"), [.shift], .swallow, true),
        (.grid, .char("j"), [], .swallow, true),
        (.grid, .char("j"), [.shift], .swallow, true),
        (.grid, .char("l"), [], .swallow, true),
        (.grid, .char("l"), [.shift], .swallow, true),
        (.grid, .char("m"), [], .swallow, true),
        (.grid, .char("m"), [.shift], .swallow, true),]

/// 0.7 的分发（0.7.0 BrowserModel+Keys.swift 的 KeyChord(_ event:)、KeyChord.matches、handleKeyCommand、handleVideoKey 和
/// BrowserModel+Grid.swift 的 handleGridKey），只取主窗口、没有面板和对话框时的那条路
private enum Dispatch07 {
    /// 不管带什么修饰键都按键位认的键
    static let positionKeys: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121, 36, 76, 49, 53, 51]
    /// 不带 ⌘ 时按键位认的键
    static let typingKeys: Set<UInt16> = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 43, 47, 44]
    /// 带 ⌘ 时也按键位认的数字行键
    static let commandDigitKeys: Set<UInt16> = [18, 19, 20, 29, 25]

    static let table: [OldScope: [OldKey: [M: (Old, Bool)]]] = {
        var t: [OldScope: [OldKey: [M: (Old, Bool)]]] = [:]
        for (scope, key, mods, old, repeats) in legacy07Rows { t[scope, default: [:]][key, default: [:]][mods] = (old, repeats) }
        return t
    }()

    static func lookup(_ scope: OldScope, _ key: OldKey, _ mods: M) -> (Old, Bool)? { table[scope]?[key]?[mods] }

    /// 0.7 KeyChord(_ event:) 的键：ignoring 是 charactersIgnoringModifiers
    static func key(_ code: UInt16, ignoring: String, _ mods: M) -> OldKey {
        if positionKeys.contains(code) || (!mods.contains(.command) && typingKeys.contains(code))
            || (mods.contains(.command) && commandDigitKeys.contains(code)) { return .code(code) }
        return .char(ignoring.lowercased())
    }

    /// 0.7 KeyChord.matches：键位对（code + 要求的修饰键），或打出的字符对且除 ⇧ 外没有修饰键
    static func matches(_ code: UInt16, typed: String, _ mods: M, keyCode: UInt16, codeMods: M, chars: Set<String>) -> Bool {
        if code == keyCode, mods == codeMods { return true }
        return chars.contains(typed) && mods.subtracting(.shift).isEmpty
    }

    static func question(_ code: UInt16, _ typed: String, _ mods: M) -> Bool { matches(code, typed: typed, mods, keyCode: 44, codeMods: [.shift], chars: ["?", "？"]) }
    static func comma(_ code: UInt16, _ typed: String, _ mods: M) -> Bool { matches(code, typed: typed, mods, keyCode: 43, codeMods: [], chars: [",", "，"]) }
    static func period(_ code: UInt16, _ typed: String, _ mods: M) -> Bool { matches(code, typed: typed, mods, keyCode: 47, codeMods: [], chars: [".", "。"]) }

    /// 一次按键在 0.7 里的结果（nil：不认领，交回系统）和按住连不连续
    static func outcome(_ code: UInt16, _ mods: M, layout: KeyLayout, grid: Bool) -> (Old, Bool)? {
        let ignoring = layout.char(code, mods.contains(.shift) ? .shift : .none)
        let typed: String = {
            switch (mods.contains(.shift), mods.contains(.option)) {
            case (false, false): layout.char(code, .none)
            case (true, false): layout.char(code, .shift)
            case (false, true): layout.char(code, .option)
            case (true, true): layout.char(code, .optionShift)
            }
        }()
        let k = key(code, ignoring: ignoring, mods)
        // 第 3 层：⌃ 加数字打标签
        if let hit = lookup(.shared, k, mods), case .act(let a) = hit.0, a.group == .tags { return hit }
        // 第 5 层：图标视图
        if grid, let hit = lookup(.grid, k, mods) { return hit }
        // 第 6 层：? 叫出速查表（按住只开关一次）
        if question(code, typed, mods) { return (.act(.cheatSheet), false) }
        if let hit = lookup(.shared, k, mods) { return hit }
        if grid { return nil }
        // 第 7 层：大图视图单键
        if let hit = lookup(.gallery, k, mods) { return hit }
        // 第 8 层：视频。逗号、句号逐帧（按住连续）；空格、J、L、M 带不带 ⇧ 都行
        if period(code, typed, mods) { return (.act(.videoFrameForward), true) }
        if comma(code, typed, mods) { return (.act(.videoFrameBack), true) }
        if mods.isEmpty || mods == [.shift] {
            switch k {
            case .code(49): return (.fixed, true)
            case .char("j"): return (.act(.videoBack5), true)
            case .char("l"): return (.act(.videoForward5), true)
            case .char("m"): return (.act(.videoMute), true)
            default: break
            }
        }
        return nil
    }
}

/// 图标视图里吞掉的动作（KC-111）
private let gridSwallowed: Set<ShortcutAction> = [.zoomToggle, .zoomFit, .zoomActual, .viewStrip, .rotateRight, .rotateLeft, .edit,
                                                  .videoBack5, .videoForward5, .videoFrameBack, .videoFrameForward, .videoMute]

/// 这一版新增的默认键（KA-27 至 KA-35）
private let newDefaultActions: Set<ShortcutAction> = [.sidebarToggle, .folderEnclosing, .folderPrevious, .folderNext, .folderBack,
                                                      .folderForward, .folderNew, .folderNewWithSelection, .folderRefresh]

/// 16 种修饰键组合
private let allMods: [M] = (0..<16).map { M(rawValue: UInt8($0)) }

@MainActor
private func layout(_ id: String) throws -> KeyLayout {
    try #require(KeyLayout.load(id: "com.apple.keylayout.\(id)"), "载入不了布局 \(id)")
}

@Suite("默认按键和 0.7 一样（v0.8 K1，KC-129）")
struct Legacy07ParityTests {
    @Test("① 分发：每个键码 × 每种修饰键组合，默认数据查到的动作和 0.7 一样（ABC、法文、德文）", arguments: ["ABC", "French", "German"])
    @MainActor
    func dispatch(_ id: String) throws {
        let layout = try layout(id)
        let table = Keymap.standard.resolved(in: layout)
        var checked = 0
        for code in UInt16(0)..<128 {
            for mods in allMods {
                let new = table[KeyChord(.code(code), mods)]
                for grid in [false, true] {
                    let where_ = "\(id) \(grid ? "图标视图" : "大图") 键码 \(code) \(mods.symbols)"
                    switch Dispatch07.outcome(code, mods, layout: layout, grid: grid) {
                    case (.act(let a), let repeats)?:
                        #expect(new?.action == a, "\(where_)：0.7 是 \(a.rawValue)，现在是 \(new?.action.rawValue ?? "nil")")
                        #expect(a.defaults.repeats == repeats, "\(where_)：\(a.rawValue) 按住连续和 0.7 不一样")
                    case (.fixed, _)?:
                        #expect(new == nil, "\(where_)：0.7 是固定键，查找表里却有 \(new?.action.rawValue ?? "")")
                    case (.swallow, _)?:
                        #expect(new.map { gridSwallowed.contains($0.action) } == true, "\(where_)：0.7 吞掉，现在是 \(new?.action.rawValue ?? "nil")")
                    case nil:
                        guard let new else { break }
                        let allowed = (newDefaultActions.contains(new.action) && new.via == .key(0))
                            || ([.copyPath, .exportJPEG].contains(new.action) && new.via == .key(0))
                            || ([.viewToggleMode, .videoFrameBack, .videoFrameForward].contains(new.action) && new.via == .derived)
                            || (grid && [.videoFrameBack, .videoFrameForward].contains(new.action))
                        #expect(allowed, "\(where_)：0.7 不认领，现在认成 \(new.action.rawValue)（\(new.via)）")
                    }
                    checked += 1
                }
            }
        }
        #expect(checked == 128 * 16 * 2)
    }

    @Test("① 0.7 测试里写明的几行：小键盘、⇧⌘ 加数字（法文）、⇧T 这类带 ⇧ 的单键、?、逗号、句号的“键位或字符”")
    @MainActor
    func namedRows() throws {
        let abc = Keymap.standard.resolved(in: try layout("ABC"))
        let fr = Keymap.standard.resolved(in: try layout("French"))
        let de = Keymap.standard.resolved(in: try layout("German"))
        func a(_ t: [KeyChord: Keymap.Match], _ code: UInt16, _ mods: M) -> ShortcutAction? { t[KeyChord(.code(code), mods)]?.action }
        // 小键盘那一份（KC-39）
        #expect(a(abc, 83, []) == .rate1 && a(abc, 82, []) == .rateClear && a(abc, 87, []) == .rate5)
        #expect(a(abc, 89, .control) == .tagGray && a(abc, 82, .control) == .tagClearAll)
        #expect(a(abc, 83, .command) == .typeAll && a(abc, 82, .command) == .zoomActual && a(abc, 92, .command) == .zoomFit)
        #expect(a(abc, 83, .option) == .favorite1 && a(abc, 85, .option) == .favorite3)
        #expect(a(abc, 69, .command) == .zoomIn && a(abc, 78, .command) == .zoomOut)
        // ⌘+ 的三种按法：⌘=、⇧⌘=、小键盘 ⌘+
        #expect(a(abc, 24, .command) == .zoomIn && a(abc, 24, [.shift, .command]) == .zoomIn)
        // ⇧⌘ 那一份（KC-43）：所有布局都认，法文的数字行要按 ⇧
        for t in [abc, fr, de] {
            #expect(a(t, 18, [.shift, .command]) == .typeAll && a(t, 19, [.shift, .command]) == .typeImages)
            #expect(a(t, 20, [.shift, .command]) == .typeVideos && a(t, 29, [.shift, .command]) == .zoomActual)
            #expect(a(t, 25, [.shift, .command]) == .zoomFit)
            #expect(a(t, 18, [.shift, .option, .command]) == nil && a(t, 21, .command) == nil)
            // 数字按位置认（KC-94）：法文数字行不按 ⇧ 打出符号，照样评星
            #expect(a(t, 18, []) == .rate1 && a(t, 29, []) == .rateClear)
        }
        // 带 ⇧ 的单键和不带一样（KC-53）：⇧I、⇧T、⇧Z、⇧E、⇧J、⇧L、⇧M；⇧F、⇧R 另有其主（KC-54）
        let shiftSame: [(UInt16, ShortcutAction)] = [(34, .info), (17, .viewStrip), (6, .zoomToggle), (14, .edit), (38, .videoBack5),
                                                     (37, .videoForward5), (46, .videoMute), (5, .viewToggleMode)]
        for (code, action) in shiftSame { #expect(a(abc, code, .shift) == action, "⇧ \(code)") }
        #expect(a(abc, 3, .shift) == .fillWindow && a(abc, 15, .shift) == .rotateLeft)
        // ⌫ 没有派生键（KC-51）；⇧1 没做 KC10 时没有反应（KC-52）
        #expect(a(abc, 51, .shift) == nil && a(abc, 51, [.shift, .command]) == nil)
        #expect(a(abc, 18, .shift) == nil)
        // ?、逗号、句号（KC-97；0.7 KeySymbolMatchTests 的各布局）
        #expect(a(abc, 44, .shift) == .cheatSheet && a(abc, 43, []) == .videoFrameBack && a(abc, 47, []) == .videoFrameForward)
        #expect(a(abc, 44, []) == nil && a(abc, 44, [.shift, .command]) == nil && a(abc, 43, .command) == nil && a(abc, 47, .option) == nil)
        #expect(a(de, 27, .shift) == .cheatSheet && a(de, 27, []) == nil)                         // 德文 ⇧ß 打出 ?
        #expect(a(de, 43, []) == .videoFrameBack && a(de, 47, []) == .videoFrameForward)
        #expect(a(fr, 43, .shift) == .videoFrameForward)                                          // 法文 ⇧ 加 43 号键打出 .
        #expect(a(fr, 46, []) == .videoFrameBack && a(fr, 46, .shift) == .cheatSheet)              // 法文 46 号键是 ,，⇧ 是 ?
        #expect(a(fr, 46, .command) == nil)
        // 0.7 去掉的组合仍不认（0.7 KB-27）
        for (code, mods) in [(3, [.command, .control]), (29, [.command, .option]), (18, [.command, .control]), (0, [.command, .shift]),
                             (21, .option), (25, .option), (29, .option), (53, .option)] as [(UInt16, M)] {
            #expect(a(abc, code, mods) == nil, "\(code) \(mods.symbols)")
        }
    }

    @Test("① 冻结的 0.7 判定表和现在代码里的 KeyBindings.all 一致（K2 把判定表改成只留固定键时删掉这一条）")
    @MainActor
    func frozenMatchesCode() {
        func old(_ c: KeyCommand) -> Old {
            switch c {
            case .trash: .act(.trash)
            case .rate(let n): .act(.rate(n))
            case .tag(let n): .act(.tag(n))
            case .favorite(let i): .act(.favorite(i))
            case .zoomIn: .act(.zoomIn)
            case .zoomOut: .act(.zoomOut)
            case .zoomActual: .act(.zoomActual)
            case .zoomFit: .act(.zoomFit)
            case .zoomToggle: .act(.zoomToggle)
            case .filterPanel: .act(.filterPanel)
            case .clearFilter: .act(.filterClear)
            case .slideshow: .act(.slideshow)
            case .type(.all): .act(.typeAll)
            case .type(.images): .act(.typeImages)
            case .type(.videos): .act(.typeVideos)
            case .fullScreen: .act(.fullScreen)
            case .fillWindow: .act(.fillWindow)
            case .viewMode: .act(.viewToggleMode)
            case .info: .act(.info)
            case .strip: .act(.viewStrip)
            case .edit: .act(.edit)
            case .rotate(let t): .act(t > 0 ? .rotateRight : .rotateLeft)
            case .swallow: .swallow
            default: .fixed
            }
        }
        let live = KeyBindings.all.map { b -> String in
            let scope: OldScope = switch b.scope { case .shared: .shared; case .gallery: .gallery; case .grid: .grid }
            let key: OldKey = switch b.chord.key { case .code(let c): .code(c); case .char(let s): .char(s) }
            return "\(scope) \(key) \(b.chord.mods.rawValue) \(old(b.command)) \(b.allowsRepeat)"
        }
        let frozen = legacy07Rows.map { "\($0.0) \($0.1) \($0.2.rawValue) \($0.3) \($0.4)" }
        #expect(live == frozen)
    }

    /// 0.7 菜单上写死的键（FileActions.swift 的 fileMenuDescription / menuBarFileItems、BrowserModel+Batch.swift 的 gridBlankMenuEntries、
    /// BrowserModel+StageMode.swift 的 fillMenuItems、BrowserModel+Slideshow.swift 的 slideshowMenuItem、BrowserModel+Favorites.swift 的 favoriteMenuItems）
    static let menu07: [(ShortcutAction, MenuShortcut)] = [
        (.rate1, MenuShortcut(key: "1")), (.rate2, MenuShortcut(key: "2")), (.rate3, MenuShortcut(key: "3")),
        (.rate4, MenuShortcut(key: "4")), (.rate5, MenuShortcut(key: "5")), (.rateClear, MenuShortcut(key: "0")),
        (.tagRed, MenuShortcut(key: "1", control: true)), (.tagOrange, MenuShortcut(key: "2", control: true)),
        (.tagYellow, MenuShortcut(key: "3", control: true)), (.tagGreen, MenuShortcut(key: "4", control: true)),
        (.tagBlue, MenuShortcut(key: "5", control: true)), (.tagPurple, MenuShortcut(key: "6", control: true)),
        (.tagGray, MenuShortcut(key: "7", control: true)), (.tagClearAll, MenuShortcut(key: "0", control: true)),
        (.rotateLeft, MenuShortcut(key: "r", shift: true)), (.rotateRight, MenuShortcut(key: "r")),
        (.info, MenuShortcut(key: "i")), (.edit, MenuShortcut(key: "e")),
        (.exportJPEG, MenuShortcut(key: "e", command: true, shift: true)), (.copyPath, MenuShortcut(key: "c", command: true, option: true)),
        (.trash, .delete), (.fillWindow, MenuShortcut(key: "f", shift: true)), (.slideshow, MenuShortcut(key: "f", command: true, shift: true)),
        (.viewToggleMode, MenuShortcut(key: "g")), (.zoomIn, MenuShortcut(key: "+", command: true)), (.zoomOut, MenuShortcut(key: "-", command: true)),
        (.favorite1, MenuShortcut(key: "1", option: true)), (.favorite2, MenuShortcut(key: "2", option: true)),
        (.favorite3, MenuShortcut(key: "3", option: true)),
    ]

    /// 0.7 菜单栏上 SwiftUI 写死的键（YilanApp.swift 的 AppCommands、ZoomControl.swift 的缩放百分比菜单）：动作、键、修饰键
    static let swiftUI07: [(ShortcutAction, Character, EventModifiers)] = [
        (.viewToggleMode, "g", []), (.typeAll, "1", .command), (.typeImages, "2", .command), (.typeVideos, "3", .command),
        (.filterPanel, "f", .command), (.filterClear, "f", [.command, .option]),
        (.zoomFit, "9", .command), (.zoomActual, "0", .command), (.zoomToggle, "z", []),
        (.zoomIn, "+", .command), (.zoomOut, "-", .command), (.viewStrip, "t", []), (.info, "i", []),
        (.fullScreen, "f", []), (.cheatSheet, "?", []),
    ]

    @Test("② 菜单：默认数据下 MenuShortcut.for、keyboardShortcut(for:) 和 0.7 写死的键逐项相等")
    @MainActor
    func menus() {
        for (action, shortcut) in Self.menu07 {
            #expect(Keymap.standard.menuKey(for: action)?.menuShortcut == shortcut, "\(action.rawValue)")
            #expect(MenuShortcut.for(action) == shortcut, "\(action.rawValue)")
        }
        for (action, key, mods) in Self.swiftUI07 {
            let s = Keymap.standard.keyboardShortcut(for: action)
            #expect(s?.key.character == key && s?.modifiers == mods, "\(action.rawValue)")
        }
        // 0.7 写死的菜单键之外：固定键的几项（前往 › 上一个等）不从数据写（KC-143）；在访达中显示 ⇧⌘R 不能改（KA-76）
        #expect(Keymap.standard.menuKey(for: .goPrevious) == nil && Keymap.standard.menuKey(for: .goFirst) == nil)
    }

    @Test("② 菜单：现在的“文件”菜单和右键菜单上的键，和默认数据给的一样（K4 接上后逐字不变）")
    @MainActor
    func liveFileMenus() throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"]))
        var seen: Set<ShortcutAction> = []
        func walk(_ items: [FileMenuItem]) {
            var colorIndex = 0
            for item in items {
                if let sub = item.submenu { walk(sub) }
                guard let action = item.action else { continue }
                let mapped: ShortcutAction?
                switch action {
                case .rate(let n): mapped = .rate(n)
                case .tag(.color): colorIndex += 1; mapped = .tag(colorIndex)
                case .clearTags: mapped = .tagClearAll
                case .rotateLeft: mapped = .rotateLeft
                case .rotateRight: mapped = .rotateRight
                case .toggleInfo: mapped = .info
                case .edit: mapped = .edit
                case .exportJPEG: mapped = .exportJPEG
                case .copyPath: mapped = .copyPath
                case .toggleFill: mapped = .fillWindow
                case .toggleSlideshow: mapped = .slideshow
                default: mapped = nil
                }
                guard let mapped, item.shortcut != nil else { continue }
                seen.insert(mapped)
                #expect(item.shortcut == MenuShortcut.for(mapped), "\(item.title)")
            }
        }
        walk(m.fileMenu(.menuBarFile))
        walk(m.fileMenu(.single))
        walk(m.viewMenuStageItems())
        #expect(seen.isSuperset(of: [.rate1, .rate5, .rateClear, .tagRed, .tagGray, .tagClearAll, .rotateLeft, .rotateRight, .edit, .exportJPEG]))
        // ⌫ 只写在“移到废纸篓”上
        let trash = m.fileMenu(.menuBarFile).first { $0.action == .trash }
        #expect(trash?.shortcut == MenuShortcut.for(.trash))
        // 图标视图空白处右键：G、⌘+、⌘−
        m.setViewMode(.grid)
        let blank = m.gridBlankMenuEntries().compactMap(\.shortcut)
        for a in [ShortcutAction.viewToggleMode, .zoomIn, .zoomOut] { #expect(blank.contains(MenuShortcut.for(a)!), "\(a.rawValue)") }
    }

    /// 0.7 快捷键表（ShortcutCatalog.swift）里每个动作写的键帽
    static let catalog07: [ShortcutAction: [String]] = [
        .rate1: ["1"], .rate5: ["5"], .rateClear: ["0"], .tagRed: ["⌃1"], .tagGray: ["⌃7"], .tagClearAll: ["⌃0"],
        .viewToggleMode: ["G"], .goFirst: ["Home"], .goLast: ["End"], .typeAll: ["⌘1"], .typeImages: ["⌘2"], .typeVideos: ["⌘3"],
        .filterPanel: ["⌘F"], .filterClear: ["⌥⌘F"], .viewStrip: ["T"], .slideshow: ["⇧⌘F"],
        .zoomFit: ["⌘9"], .zoomActual: ["⌘0"], .zoomToggle: ["Z"], .zoomIn: ["⌘+"], .zoomOut: ["⌘−"], .fullScreen: ["F"],
        .fillWindow: ["⇧F"], .info: ["I"], .rotateRight: ["R"], .rotateLeft: ["⇧R"], .cheatSheet: ["?"],
        .copyPath: ["⌥⌘C"], .edit: ["E"], .exportJPEG: ["⇧⌘E"], .favorite1: ["⌥1"], .favorite2: ["⌥2"], .favorite3: ["⌥3"],
        .trash: ["⌫"], .videoBack5: ["J"], .videoForward5: ["L"], .videoFrameBack: [","], .videoFrameForward: ["."], .videoMute: ["M"],
    ]

    @Test("③ 显示：默认数据的键帽文字和 0.7 快捷键表一样（0.7 表里“移到废纸篓”只写 ⌫，⌘⌫ 这一版单独显示，KC-46）")
    @MainActor
    func catalogLabels() throws {
        let layout = try layout("ABC")
        for (action, labels) in Self.catalog07 {
            let keys = Keymap.standard.keys(for: action) + Keymap.standard.fixedKeys(for: action)
            let mine = keys.map { $0.label(in: layout) }
            #expect(Array(mine.prefix(labels.count)) == labels, "\(action.rawValue)：\(mine)")
        }
        // 0.7 表里的键帽都在现在的代码里（K4 重写 ShortcutCatalog 时删掉这一条）
        let texts = Set(ShortcutCatalog.sections.flatMap { $0.rows.flatMap { $0.keys.flatMap { $0.map { key -> String in
            switch key { case .text(let s): s; case .symbol(_, let label): label }
        } } } })
        for labels in Self.catalog07.values { for label in labels { #expect(texts.contains(label), "\(label)") } }
    }
}
