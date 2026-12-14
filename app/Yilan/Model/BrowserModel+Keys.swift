import AppKit
import SwiftUI

// 按键分发（技术方案 v0.7 第五部分 3.2）：按键只有一个入口（`EventMonitors` 的本地 keyDown 监听 → `handleKey`），
// 判断全部写在这个文件里。每个组合写明完整的修饰键集合，按「完全相等」比较；Esc 的顺序只写在
// `handleEscapeInGallery()` / `handleEscapeInGrid()` 两个函数里。编辑中的按键是独立的一套（`handleEditKey`），不在这里。

/// 一次按键：键 + 完整的修饰键集合。比较、哈希只看这两样
struct KeyChord: Hashable, Sendable {
    enum Key: Hashable, Sendable {
        /// charactersIgnoringModifiers 的小写：字母键、⌘ 加符号、⌘ 加小键盘数字
        case char(String)
        /// 按键位认：方向键、Home / End、PageUp / PageDown、回车、空格、Esc、⌫；不带 ⌘ 时的数字键（主键盘和小键盘）、逗号 43、句号 47、斜杠 44；
        /// 带 ⌘ 时数字行的 1、2、3、0、9（`commandDigitKeys`）
        case code(UInt16)
    }

    /// ⌘ ⇧ ⌥ ⌃ 四个都算，比较用相等。大写锁定、小键盘、功能键这几个标志不算修饰键
    struct Mods: OptionSet, Hashable, Sendable {
        let rawValue: UInt8
        static let command = Mods(rawValue: 1 << 0)
        static let shift = Mods(rawValue: 1 << 1)
        static let option = Mods(rawValue: 1 << 2)
        static let control = Mods(rawValue: 1 << 3)
    }

    var key: Key
    var mods: Mods
    /// 这次按键实际打出的字符（event.characters）。只给 matches(_:) 用，不参与 == 和哈希
    var typed: String?

    init(_ key: Key, _ mods: Mods = [], typed: String? = nil) {
        self.key = key
        self.mods = mods
        self.typed = typed
    }

    init(_ event: NSEvent) {
        let flags = event.modifierFlags
        var mods: Mods = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.control) { mods.insert(.control) }
        let code = event.keyCode
        if Self.positionKeys.contains(code) || (!mods.contains(.command) && Self.typingKeys.contains(code))
            || (mods.contains(.command) && Self.commandDigitKeys.contains(code)) {
            key = .code(code)
        } else {
            // 统一转小写：按住 ⇧ 时系统给的是大写（⇧F 给「F」），大写锁定时不影响 charactersIgnoringModifiers
            key = .char((event.charactersIgnoringModifiers ?? "").lowercased())
        }
        self.mods = mods
        typed = event.characters
    }

    static func == (a: KeyChord, b: KeyChord) -> Bool { a.key == b.key && a.mods == b.mods }
    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(mods)
    }

    /// 不管带什么修饰键都按键位认的键：方向键、Home、End、PageUp、PageDown、回车、小键盘回车、空格、Esc、⌫
    static let positionKeys: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121, 36, 76, 49, 53, 51]
    /// 不带 ⌘ 时按键位认的键：数字键（主键盘 0–9、小键盘 0–9）、逗号 43、句号 47、斜杠 44。
    /// 带 ⌘ 时按字符认，`commandDigitKeys` 除外
    static let typingKeys: Set<UInt16> = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 43, 47, 44]

    /// 带 ⌘ 时也按键位认的数字行键：1 18、2 19、3 20、0 29、9 25（⌘1–⌘3 切类型、⌘0 实际大小、⌘9 适应窗口）。
    /// 法文等键盘上数字行不按 ⇧ 打出的是符号（& é " à ç），0.6 认字符时要按 ⇧⌘ 加这几个键才响应；
    /// 按键位认之后 ⌘ 和 ⇧⌘ 都认（判定表里两行都写明，只限这几个键）。小键盘的数字各布局一样，带 ⌘ 时仍按字符认
    static let commandDigitKeys: Set<UInt16> = [18, 19, 20, 29, 25]

    /// ?、逗号、句号三个符号键（prd 1.9 第 12 条）
    enum Symbol: Sendable {
        case question, comma, period

        /// 美式键盘上的键位
        var keyCode: UInt16 {
            switch self {
            case .question: 44
            case .comma: 43
            case .period: 47
            }
        }

        /// 按键位认时要求的修饰键：? 是 ⇧ 加 /，逗号、句号不带
        var codeMods: Mods { self == .question ? [.shift] : [] }

        /// 打出来算数的字符：半角、全角都算（拼音输入法下系统给的是全角）
        var chars: Set<String> {
            switch self {
            case .question: ["?", "？"]
            case .comma: [",", "，"]
            case .period: [".", "。"]
            }
        }
    }

    /// 两条满足一条就算：① 键位对：key == .code(s.keyCode) && mods == s.codeMods；
    /// ② 打出的字符对：typed ∈ s.chars && 除 ⇧ 外没有修饰键
    ///    —— 靠字符认出时，打这个符号所需的 ⇧ 不算多余修饰键（德文 ⇧ß 打出「?」、法文 ⇧ 加 43 号键打出「.」）；带 ⌘、⌥、⌃ 一律不算
    func matches(_ s: Symbol) -> Bool {
        if key == .code(s.keyCode), mods == s.codeMods { return true }
        if let typed, s.chars.contains(typed), mods.subtracting(.shift).isEmpty { return true }
        return false
    }
}

/// 一个按键做什么。分发表和测试都认它
enum KeyCommand: Hashable, Sendable {
    case trash, escape, rate(Int), tag(Int)
    case zoomIn, zoomOut, zoomActual, zoomFit, zoomToggle
    case filterPanel, type(MediaFilter), copy
    /// ⌥⌘F：清除筛选（v0.7 FL-81、KB-05、KB-16），和菜单「显示 › 清除筛选」、小叉同一个入口
    case clearFilter
    case previous, next, first, last
    case strip, rotate(Int), info, fullScreen, viewMode, edit, spaceBack
    /// ⇧F：铺满窗口（v0.7 VX-48）
    case fillWindow
    /// ⇧⌘F：开始 / 退出幻灯片（v0.7 SL-09）
    case slideshow
    /// ⌥1–⌥3：移动到第几个常用文件夹（v0.7 TF-22、KB-07，从 0 数）
    case favorite(Int)
    case selectAll, deselectAll, gridMove(GridSelection.Direction, extend: Bool), gridEdge(first: Bool), gridPage(down: Bool), gridOpen
    /// 认领但什么都不做（不交回系统、不发提示音）：图标视图里的 Z、T、R、E、J、L、M、⌘0、⌘9
    case swallow
    // v0.8 新动作（第零部分 1.1、第一部分 3.5）：K1 只定义，判定表里还没有它们；K2 接到查找表、各部分做完执行函数后接上
    /// ⌥⌘C 拷贝文件路径、⇧⌘E 导出为 JPEG：0.7 由菜单执行，v0.8 起分发也认
    case copyPath, exportJPEG
    /// 拷贝文件名（SP1，第三部分）
    case copyFileNames
    /// 显示或隐藏边栏、上一级文件夹、上一个 / 下一个文件夹、后退 / 前进、新建文件夹、用所选项新建文件夹、刷新（第二部分）
    case sidebar, enclosingFolder, siblingFolder(forward: Bool), history(back: Bool)
    case newFolder, newFolderWithSelection, refresh
}

/// 判定表的范围：图标视图先查 `.grid`，再查 `.shared`；大图视图先查 `.shared`，再查 `.gallery`
enum KeyScope: Hashable, Sendable { case shared, gallery, grid }

struct KeyBinding: Sendable {
    let chord: KeyChord
    let scope: KeyScope
    let command: KeyCommand
    /// false：按住不放的重复吞掉、不执行
    let allowsRepeat: Bool
}

/// 分发自己的判定表，只有这一张（不是给用户看的快捷键表，那张是 `ShortcutCatalog`）
enum KeyBindings {
    private typealias M = KeyChord.Mods

    private static func code(_ code: UInt16, _ mods: M = [], _ scope: KeyScope, _ command: KeyCommand, repeats: Bool = true) -> KeyBinding {
        KeyBinding(chord: KeyChord(.code(code), mods), scope: scope, command: command, allowsRepeat: repeats)
    }

    private static func char(_ c: String, _ mods: M = [], _ scope: KeyScope, _ command: KeyCommand, repeats: Bool = true) -> KeyBinding {
        KeyBinding(chord: KeyChord(.char(c), mods), scope: scope, command: command, allowsRepeat: repeats)
    }

    /// 不带 ⇧ 和带 ⇧ 两个组合都认（规格写明这一版不动的单键，0.6 里带 ⇧ 也一样）
    private static func codeShiftToo(_ c: UInt16, _ scope: KeyScope, _ command: KeyCommand) -> [KeyBinding] {
        [code(c, [], scope, command), code(c, [.shift], scope, command)]
    }

    private static func charShiftToo(_ c: String, _ scope: KeyScope, _ command: KeyCommand) -> [KeyBinding] {
        [char(c, [], scope, command), char(c, [.shift], scope, command)]
    }

    /// ⌘ 加数字行的键（`KeyChord.commandDigitKeys`）：⌘ 和 ⇧⌘ 两行都认。法文键盘上要按 ⇧ 才打得出数字，
    /// 0.6 里 ⇧⌘ 加这几个键能用，这一版不能变；别的修饰键（⌥、⌃）仍不认
    private static func commandDigits(_ scope: KeyScope, _ rows: [(UInt16, KeyCommand)]) -> [KeyBinding] {
        rows.flatMap { c, command in [code(c, [.command], scope, command), code(c, [.command, .shift], scope, command)] }
    }

    /// 数字键（主键盘和小键盘）的键码 → 数字 0–7，照 `ratingKey` / `tagKey`
    private static let digitCodes: [(code: UInt16, value: Int)] = KeyChord.typingKeys.sorted()
        .compactMap { c in BrowserModel.tagKey(c).map { (c, $0) } }

    static let all: [KeyBinding] = shared + gallery + grid

    /// 两个视图共用
    private static let shared: [KeyBinding] = {
        var rows: [KeyBinding] = [
            // ⌫、⌘⌫：移到废纸篓。⇧⌫、⇧⌘⌫ 不再认（KB-27）
            code(51, [], .shared, .trash),
            code(51, [.command], .shared, .trash),
            // Esc、⇧Esc：顺序见 handleEscapeInGallery / handleEscapeInGrid
            code(53, [], .shared, .escape),
            code(53, [.shift], .shared, .escape),
            // 缩放（图标视图里是缩略图大小，见 grid）。⌥ / ⌃ 加这些不再认（KB-27）
            char("=", [.command], .shared, .zoomIn),
            char("+", [.command, .shift], .shared, .zoomIn),
            char("+", [.command], .shared, .zoomIn),          // 小键盘的 +
            char("-", [.command], .shared, .zoomOut),
            char("−", [.command], .shared, .zoomOut),
            char("0", [.command], .shared, .zoomActual),          // 小键盘的 0、9；数字行的见下面 commandDigits
            char("9", [.command], .shared, .zoomFit),
            // ⌘F 筛选面板；⌥⌘F 清除筛选（FL-81、KB-16）；⇧⌘F 幻灯片（SL-09）。⌃⌘F 交回系统（KB-17）
            char("f", [.command], .shared, .filterPanel),
            char("f", [.command, .option], .shared, .clearFilter, repeats: false),
            char("f", [.command, .shift], .shared, .slideshow, repeats: false),
            char("c", [.command], .shared, .copy),
            char("1", [.command], .shared, .type(.all)),          // 小键盘的 1–3
            char("2", [.command], .shared, .type(.images)),
            char("3", [.command], .shared, .type(.videos)),
            // F 全屏；⇧F 铺满窗口，不再进全屏（KB-15、VX-48）。按住不放的重复不算
            char("f", [], .shared, .fullScreen),
            char("f", [.shift], .shared, .fillWindow, repeats: false),
            char("g", [], .shared, .viewMode),
        ]
        rows += charShiftToo("i", .shared, .info)
        rows += commandDigits(.shared, [(18, .type(.all)), (19, .type(.images)), (20, .type(.videos)), (29, .zoomActual), (25, .zoomFit)])
        // ⌥1–⌥3：移动到第 1、2、3 个常用文件夹（TF-32、KB-26）：主键盘和小键盘的数字都按键位认；
        // 按住不放只送一次（TF-33）。⌥4–⌥9、⌥0 不认领（KB-20）
        for (index, codes) in [(0, [18, 83]), (1, [19, 84]), (2, [20, 85])] as [(Int, [UInt16])] {
            for c in codes { rows.append(code(c, [.option], .shared, .favorite(index), repeats: false)) }
        }
        // 1–5 评星、0 清除；⌃1–⌃7 打标签、⌃0 清除全部标签。按住不放的重复不算
        for (c, value) in digitCodes {
            if value <= 5 { rows.append(code(c, [], .shared, .rate(value), repeats: false)) }
            rows.append(code(c, [.control], .shared, .tag(value), repeats: false))
        }
        return rows
    }()

    /// 大图视图单键
    private static let gallery: [KeyBinding] = {
        var rows: [KeyBinding] = []
        for c: UInt16 in [123, 126, 116] { rows += codeShiftToo(c, .gallery, .previous) }   // ← ↑ PageUp
        for c: UInt16 in [124, 125, 121] { rows += codeShiftToo(c, .gallery, .next) }       // → ↓ PageDown
        rows += codeShiftToo(115, .gallery, .first)                                         // Home
        rows += codeShiftToo(119, .gallery, .last)                                          // End
        rows += charShiftToo("z", .gallery, .zoomToggle)
        rows += charShiftToo("t", .gallery, .strip)
        rows += charShiftToo("e", .gallery, .edit)
        rows.append(char("r", [], .gallery, .rotate(1)))
        rows.append(char("r", [.shift], .gallery, .rotate(-1)))
        // 空格：从图标视图进来看照片时回去；不是这种情况交给视频那一层
        rows += codeShiftToo(49, .gallery, .spaceBack)
        return rows
    }()

    /// 图标视图（先于共用的查）
    private static let grid: [KeyBinding] = {
        var rows: [KeyBinding] = [
            char("=", [.command], .grid, .zoomIn),
            char("+", [.command, .shift], .grid, .zoomIn),
            char("+", [.command], .grid, .zoomIn),
            char("-", [.command], .grid, .zoomOut),
            char("−", [.command], .grid, .zoomOut),
            // 缩放图片的快捷键在这里没有意义
            char("0", [.command], .grid, .swallow),
            char("9", [.command], .grid, .swallow),
            // ⌘A 全选、⌥⌘A 取消全选。⇧⌘A 不再认（KB-27）
            char("a", [.command], .grid, .selectAll),
            char("a", [.command, .option], .grid, .deselectAll),
            char("c", [.command], .grid, .copy),
        ]
        let directions: [(UInt16, GridSelection.Direction)] = [(123, .left), (124, .right), (126, .up), (125, .down)]
        for (c, direction) in directions {
            rows.append(code(c, [], .grid, .gridMove(direction, extend: false)))
            rows.append(code(c, [.shift], .grid, .gridMove(direction, extend: true)))
        }
        rows += commandDigits(.grid, [(29, .swallow), (25, .swallow)])
        rows += codeShiftToo(115, .grid, .gridEdge(first: true))
        rows += codeShiftToo(119, .grid, .gridEdge(first: false))
        rows += codeShiftToo(116, .grid, .gridPage(down: false))
        rows += codeShiftToo(121, .grid, .gridPage(down: true))
        // 回车、小键盘回车、空格：看大图。按住不放的重复不算
        for c: UInt16 in [36, 76, 49] {
            rows.append(code(c, [], .grid, .gridOpen, repeats: false))
            rows.append(code(c, [.shift], .grid, .gridOpen, repeats: false))
        }
        // 旋转、编辑、缩放切换、缩略图栏、视频的几个键：图标视图里没有反应
        for c in ["z", "t", "r", "e", "j", "l", "m"] { rows += charShiftToo(c, .grid, .swallow) }
        return rows
    }()

    private static let table: [KeyScope: [KeyChord: KeyBinding]] = {
        var table: [KeyScope: [KeyChord: KeyBinding]] = [:]
        for binding in all {
            precondition(table[binding.scope]?[binding.chord] == nil, "判定表里同一范围有重复的组合：\(binding.chord)")
            table[binding.scope, default: [:]][binding.chord] = binding
        }
        return table
    }()

    static func command(for chord: KeyChord, in scope: KeyScope) -> KeyBinding? {
        table[scope]?[chord]
    }

    /// 视频那一层认的组合（供测试对账）：空格播放 / 暂停，J / L 快退 / 快进，M 静音；带不带 ⇧ 都行
    static let videoChords: [KeyChord] = [KeyChord.Key.code(49), .char("j"), .char("l"), .char("m")]
        .flatMap { [KeyChord($0, []), KeyChord($0, [.shift])] }
}

extension BrowserModel {
    /// 主窗口的按键；返回 true 表示已处理（吞掉），false 交回系统（菜单栏的快捷键才有机会执行）
    func handleKey(_ event: NSEvent) -> Bool {
        let handled = handleKeyCommand(event)
        // 键盘操作也算“有动作”：重新开始自动隐藏计时（不主动显示控件）
        if handled { scheduleHide() }
        return handled
    }

    /// 分发的层次（先中先走，技术方案 3.2）
    private func handleKeyCommand(_ event: NSEvent) -> Bool {
        // —— 第 1 层：模态层（0.6 的代码原样搬来） ——
        let legacyMods = event.modifierFlags.intersection([.command, .control, .option])
        // 更新说明表单打开时：Esc = 稍后，其他单键不起作用（spec U3-01、K-08）
        if UpdateChecker.shared.sheetRelease != nil {
            if event.keyCode == 53 { UpdateChecker.shared.later() }
            return legacyMods.isEmpty || event.keyCode == 53
        }
        // 编辑模式：按键另有一套（spec ED-07、ED-08）
        if edit != nil { return handleEditKey(event) }
        // 删除确认对话框：Return 确认，Esc 取消；其他按键不起作用（菜单里的 ⌘ 快捷键也已置灰）
        if pendingDelete != nil {
            switch event.keyCode {
            case 36, 76: confirmDelete()   // Return、小键盘 Enter
            case 53: cancelDelete()        // Esc
            case 49: deleteDontAsk.toggle()   // 空格：勾选“不再询问”
            default: break
            }
            return true
        }
        // 批量确认框、结束提示框：只有回车和 Esc 起作用，交给框里的按钮（spec X3-03、X3-04）
        if batchModalOpen { return !(event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 53) }
        // 「正在核对…」（当场验明，0.5 秒之前也算）：Esc 取消核对，其他按键都不响应（PR-24；期间不能再叠一个会动文件的操作）
        if pairCheckRunning {
            if event.keyCode == 53 { _ = viewMode == .grid ? handleEscapeInGrid() : handleEscapeInGallery() }
            return true
        }
        // 批量操作进行中：按键都不响应（spec X3-08、K-24）
        if batchRunning { return true }

        let chord = KeyChord(event)
        let isRepeat = event.isARepeat

        // 自动收起后临时浮出的边栏：Esc 收回（v0.8 SB-46）
        if event.keyCode == 53, closeSidebarOverlay() { return true }

        // —— 第 2 层：快捷键速查开着（D4-2，KH-14、KH-15）：只认 Esc 和 ?，⌘Q 等放行，其余吞掉 ——
        if let handled = handleCheatSheetKey(chord, isRepeat: isRepeat) { return handled }

        // —— 通用规则一：焦点在文字输入框里 ——
        // 不带 ⌘ 的键留给输入框（Esc 除外）；带 ⌘ 的只有 ⌘C、⌘A、⌥⌘A 留给输入框
        if textFieldHasFocus {
            if !chord.mods.contains(.command), chord.key != .code(53) { return false }
            if chord == KeyChord(.char("c"), [.command]) || chord == KeyChord(.char("a"), [.command])
                || chord == KeyChord(.char("a"), [.command, .option]) { return false }
        }

        // —— 第 3 层：⌃1–⌃7、⌃0 打标签（TG8）。条件不满足时也吃掉，不让菜单栏再执行一次、不发提示音 ——
        if let binding = KeyBindings.command(for: chord, in: .shared), case .tag(let digit) = binding.command {
            if !isRepeat { tagShortcut(digit) }
            return true
        }

        // —— 第 4 层：幻灯片进行中（B9）：空格暂停 / 继续，逐帧、缩放、⇧F 吃掉；其余交给下面 ——
        if let handled = handleSlideshowKey(chord, isRepeat: isRepeat) { return handled }

        // —— 第 5 层：图标视图（spec 第 9 节）；返回 nil 的按键和大图视图共用下面的处理 ——
        if viewMode == .grid, let handled = handleGridKey(chord, isRepeat: isRepeat) { return handled }

        // —— 第 6 层：两个视图共用 ——
        // ?：叫出快捷键速查（KH-01、KH-02，键位或字符都算）。叫不出来的时候也吃掉、没有反应（KB-06、KH-20）；按住不放只切换一次（KH-22）
        if chord.matches(.question) {
            if !isRepeat, canToggleCheatSheet { toggleCheatSheet() }
            return true
        }
        if let binding = KeyBindings.command(for: chord, in: .shared) {
            if !binding.allowsRepeat, isRepeat { return true }   // 通用规则二：按住不放的重复吞掉、不执行
            return run(binding.command)
        }
        // 下面两层只在大图视图里
        guard viewMode != .grid else { return false }

        // —— 第 7 层：大图视图单键 ——
        if let binding = KeyBindings.command(for: chord, in: .gallery) {
            if !binding.allowsRepeat, isRepeat { return true }
            if run(binding.command) { return true }
        }

        // —— 第 8 层：视频 ——
        return handleVideoKey(chord, isRepeat: isRepeat)
    }

    /// 执行共用和大图视图的命令。返回 false：这一层不处理，交给下面（目前只有空格）
    private func run(_ command: KeyCommand) -> Bool {
        switch command {
        case .trash:
            // 图标视图：一张按单张规则，多张一定先确认，没有选中时没有反应（spec K-07）
            if viewMode == .grid {
                if isMultiSelection { requestBatchDelete() } else if current != nil { requestDelete() }
            } else {
                requestDelete()
            }
        case .escape:
            return viewMode == .grid ? handleEscapeInGrid() : handleEscapeInGallery()
        case .rate(let value):
            // 图标视图多选时是批量评星（spec X7）；筛选面板开着时数字键只用来选星级，绝不给照片评星（避免在面板后面悄悄写文件）
            if viewMode == .grid, isMultiSelection {
                if !filterPanelOpen { rateSelection(value) }
            } else if filterPanelOpen {
                filterDigit(value)
            } else {
                rateCurrent(value, fromKeyboard: true)
            }
        case .tag(let digit): tagShortcut(digit)
        case .zoomIn: zoom(.zoomIn)
        case .zoomOut: zoom(.zoomOut)
        case .zoomActual: zoom(.actualSize)   // ⌘0 实际大小（spec K-02）
        case .zoomFit: zoom(.fit)             // ⌘9 适应窗口
        case .zoomToggle: zoom(.toggle)       // Z：适应窗口 ↔ 实际大小（spec K-03）
        case .filterPanel: toggleFilterPanel()   // ⌘F 筛选面板（spec K-06）；筛选关掉时没有反应
        case .clearFilter: clearFilterWithToast()   // ⌥⌘F：没有筛选生效、编辑中没有反应（FL-82），面板开着关着都行（KB-05）
        case .type(let filter): setFilter(filter)
        case .copy: copyCurrentFile()         // ⌘C 拷贝当前文件（spec M3-05）。⌥⌘C 是拷贝路径，走菜单
        case .previous: previous()
        case .next: next()
        case .first: first()
        case .last: last()
        case .strip: withAnimation(.easeInOut(duration: 0.25)) { stripVisible.toggle() }
        case .rotate(let turns): rotate(turns)
        case .info: toggleInfo()
        case .fullScreen: toggleFullScreen()
        case .fillWindow: toggleFillWindow()  // 图标视图、编辑、全屏、幻灯片中没有反应（VX-49、VX-59）
        case .slideshow: toggleSlideshow()    // ⇧⌘F：灰的时候没有反应（SL-14、SL-15）
        case .favorite(let index):
            // ⌥1–⌥3（TF-22、KB-07）：没设第 N 个出提示条、受保护出警告条、文件夹不在出警告条；其余不能用时没有反应
            sendToFavorite(index, mode: .move, source: .key)
        case .viewMode: toggleViewMode()      // G：画廊视图 ↔ 图标视图（spec K-01）
        case .edit: enterEdit()               // 不能编辑的文件上无反应（spec ED-02）
        case .spaceBack:
            // 从图标视图进来看图片：再按空格回去（spec V3-05）；视频上空格仍是播放 / 暂停（交给视频那一层）
            guard cameFromGrid, current?.kind != .video else { return false }
            returnToGrid()
        case .swallow: break
        case .selectAll, .deselectAll, .gridMove, .gridEdge, .gridPage, .gridOpen:
            // 只在 `.grid` 范围里出现，由 handleGridKey 执行
            return false
        case .copyPath, .exportJPEG, .copyFileNames, .sidebar, .enclosingFolder, .siblingFolder, .history,
             .newFolder, .newFolderWithSelection, .refresh:
            // v0.8 K1：判定表里还没有这些命令，走不到这里；K2 接查找表时换成真的执行（先问 isShortcutEnabled）
            return false
        }
        return true
    }

    /// 视频那一层：空格 播放/暂停，J / L 快退/快进 5 秒，M 静音（方向键留给切换文件）；
    /// 逗号 / 句号 后退 / 前进一帧（v0.7 VT2），按 `KeyChord.matches` 认键位或打出的字符（含全角「，」「。」，VT-17），按住连续走
    func handleVideoKey(_ chord: KeyChord, isRepeat: Bool) -> Bool {
        // 当前是照片、实况正在播：只放行 M（不叫出控制条），仍是 video.toggleMute()，实况的声音跟着它走（v0.7 PR-68）
        if current?.kind == .image, livePhotoPlaying {
            guard chord.key == .char("m"), KeyBindings.videoChords.contains(chord) else { return false }
            video.toggleMute()
            return true
        }
        guard current?.kind == .video, failure == nil, video.isActive else { return false }
        if let direction = Self.frameStepDirection(chord) {
            video.stepFrame(direction)   // 没准备好时不动（VT-27），但键照样吃掉
            revealFloatingBarForKey()    // 控制条出现，圆点上方显示百分之一秒（VT-23）
            return true
        }
        guard KeyBindings.videoChords.contains(chord) else { return false }
        switch chord.key {
        case .code(49): video.togglePlay()
        case .char("j"): video.skip(by: -VideoTransport.skipSeconds)
        case .char("l"): video.skip(by: VideoTransport.skipSeconds)
        case .char("m"): video.toggleMute()
        default: return false
        }
        revealFloatingBarForKey()   // 控制条出现 2.5 秒，不动光标（VX-14）
        return true
    }

    /// 逗号后退一帧、句号前进一帧；不是这两个键返回 nil（带 ⌘、⌥、⌃ 不算，VT-25）
    nonisolated static func frameStepDirection(_ chord: KeyChord) -> Int? {
        if chord.matches(.period) { return 1 }
        if chord.matches(.comma) { return -1 }
        return nil
    }

    // MARK: - Esc 的顺序（只写在这两个函数里，别处不接 Esc）

    /// 大图视图（KB-10）：一次 Esc 只做一件事（spec K-20）。
    /// 0b 只搬 0.6 现有的步骤，顺序不变；标「阶段 n」的注释是后面各家要加的那一行的位置
    func handleEscapeInGallery() -> Bool {
        // 「正在核对…」时只取消核对（PR-24）
        if pairCheckRunning { cancelPairCheck(); return true }
        // 倍速菜单开着时只关它（VX-56、VT-04）
        if speedMenuOpen { closeSpeedMenu(); return true }
        // 先关「标签…」面板和相机预览图气泡（spec KB-06、PV2-04）
        if tagsPanelOpen { closeTagsPanel(); return true }
        if cameraPreviewPopoverOpen { closeCameraPreviewPopover(); return true }
        // 关快捷键速查（KH-13）：幻灯片在放、表也开着时，第一次 Esc 只关表
        if cheatSheetOpen { closeCheatSheet(); return true }
        // 退出幻灯片（SL-67、SL-68）：排在速查表之后、筛选面板之前
        if slideshow != nil { stopSlideshow(); return true }
        if filterPanelOpen { closeFilterPanel(); return true }
        if infoVisible { setInfoVisible(false); return true }
        // 退出铺满（全屏时没有这一步，VX-53、VX-55）
        if !isFullScreen, fillWindow, canToggleFillWindow { toggleFillWindow(); return true }
        if isFullScreen { toggleFullScreen(); return true }
        // 从图标视图进来的：回去（spec V3-04）
        if cameFromGrid { returnToGrid(); return true }
        return false
    }

    /// 图标视图（KB-11）：关面板 → 取消选中 → 退出全屏，每次只做一件（spec K-02）
    func handleEscapeInGrid() -> Bool {
        // 「正在核对…」时只取消核对（PR-24）
        if pairCheckRunning { cancelPairCheck(); return true }
        if tagsPanelOpen { closeTagsPanel(); return true }
        if cameraPreviewPopoverOpen { closeCameraPreviewPopover(); return true }
        // 关快捷键速查（KH-13）
        if cheatSheetOpen { closeCheatSheet(); return true }
        if filterPanelOpen { closeFilterPanel(); return true }
        if infoVisible { setInfoVisible(false); return true }
        if !grid.selection.isEmpty { deselectAllInGrid(); return true }
        if isFullScreen { toggleFullScreen(); return true }
        return false
    }
}

extension BrowserModel {
    /// 键码 → 星级：主键盘 0–5（29, 18, 19, 20, 21, 23），小键盘 0–5（82–87）
    /// ⌃ 后面的数字 0–7：主键盘和小键盘都算（TG8-04）
    nonisolated static func tagKey(_ keyCode: UInt16) -> Int? {
        if let n = ratingKey(keyCode) { return n }
        switch keyCode {
        case 22, 88: return 6
        case 26, 89: return 7
        default: return nil
        }
    }

    nonisolated static func ratingKey(_ keyCode: UInt16) -> Int? {
        switch keyCode {
        case 29, 82: 0
        case 18, 83: 1
        case 19, 84: 2
        case 20, 85: 3
        case 21, 86: 4
        case 23, 87: 5
        default: nil
        }
    }
}
