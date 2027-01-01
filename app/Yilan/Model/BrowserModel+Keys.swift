import AppKit
import SwiftUI

// 按键分发（v0.8 技术方案第一部分 3.4、3.5；v0.7 第五部分 3.2）：按键只有一个入口（`KeyRouter` 的本地 keyDown 监听 →
// `handleKey`），判断全部写在这个文件里。能改的动作查 `KeymapStore` 的查找表（物理按键 → 动作），
// 固定键（Esc、⌘A、⌥⌘A、⌘C、⌘↓，图标视图里的方向键、Home / End、PageUp / PageDown、回车、空格）查 `KeyBindings`。
// 大图里的方向键、Home / End、PageUp / PageDown、空格 2026-12-21 晚起是“上一个”等动作的键，查查找表（8.37 KO-05）。
// 修饰键按「完全相等」比较；Esc 的顺序只写在 `handleEscapeInGallery()` / `handleEscapeInGrid()` 两个函数里。

/// 一次按键：键 + 完整的修饰键集合。比较、哈希只看这两样
struct KeyChord: Hashable, Sendable {
    enum Key: Hashable, Sendable {
        /// 按字符认的键（字母、符号）：当前键盘布局（不是 ASCII 布局时用最近用的 ASCII 布局）不按修饰键打出的字符，小写
        case char(String)
        /// 按位置认的键（`KeyCode.isPositional`）：方向键、Home / End、PageUp / PageDown、回车、空格、⇥、Esc、⌫、⌦、
        /// F1–F19、主键盘数字行、小键盘全部键。查找表的键一律是它
        case code(UInt16)
    }

    /// ⌘ ⇧ ⌥ ⌃ 四个都算，比较用相等。大写锁定、小键盘、功能键这几个标志不算修饰键
    struct Mods: OptionSet, Hashable, Sendable {
        let rawValue: UInt8
        static let command = Mods(rawValue: 1 << 0)
        static let shift = Mods(rawValue: 1 << 1)
        static let option = Mods(rawValue: 1 << 2)
        static let control = Mods(rawValue: 1 << 3)

        init(rawValue: UInt8) { self.rawValue = rawValue }

        /// 从事件的修饰键标志取 ⌘ ⇧ ⌥ ⌃
        init(_ flags: NSEvent.ModifierFlags) {
            var mods: Mods = []
            if flags.contains(.command) { mods.insert(.command) }
            if flags.contains(.shift) { mods.insert(.shift) }
            if flags.contains(.option) { mods.insert(.option) }
            if flags.contains(.control) { mods.insert(.control) }
            self = mods
        }
    }

    var key: Key
    var mods: Mods

    init(_ key: Key, _ mods: Mods = []) {
        self.key = key
        self.mods = mods
    }

    /// 实际的一次按键。字符键按布局表认（技术方案 3.2）：不用 `charactersIgnoringModifiers`，
    /// 它保留 ⇧ 的效果、拼音下给全角字符（X4）；布局表里这个键打不出字时才退回它
    init(_ event: NSEvent, layout: KeyLayout) {
        mods = Mods(event.modifierFlags)
        let code = event.keyCode
        if KeyCode.isPositional(code) {
            key = .code(code)
        } else {
            let base = layout.baseChar(code)
            key = .char(base.isEmpty ? (event.charactersIgnoringModifiers ?? "").lowercased() : base)
        }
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
    case strip, rotate(Int), info, fullScreen, viewMode
    /// ⇧F：铺满窗口（v0.7 VX-48）
    case fillWindow
    /// ⇧⌘F：开始 / 退出幻灯片（v0.7 SL-09）
    case slideshow
    /// ⌥1–⌥3：送到第几个常用文件夹（v0.7 TF-22、KB-07，从 0 数）
    case favorite(Int)
    case selectAll, deselectAll, gridMove(GridSelection.Direction, extend: Bool), gridEdge(first: Bool), gridPage(down: Bool), gridOpen
    // v0.8 新动作（第零部分 1.1、第一部分 3.5）
    /// ⌥⌘C 拷贝文件路径、⇧⌘E 导出为 JPEG：0.7 由菜单执行，v0.8 起分发认领，执行的还是菜单那一项（`perform`）
    case copyPath, exportJPEG, saveFrame, copyFrame
    /// 拷贝文件名（SP1，第三部分）
    case copyFileNames
    /// 显示或隐藏边栏、上一级文件夹、上一个 / 下一个文件夹、后退 / 前进、新建文件夹、用所选项新建文件夹、刷新（第二部分）
    case sidebar, enclosingFolder, siblingFolder(forward: Bool), history(back: Bool)
    case newFolder, newFolderWithSelection, refresh
    /// ⌘↓：进入文件夹（v0.8 第六部分 GF-38、GF-41，固定键）。只在图标视图里有用，画廊视图里吞掉、没有反应
    case enterFolder
}

/// 固定键表的范围：图标视图先查 `.grid`，再查 `.shared`；大图视图先查 `.shared`，再查 `.gallery`
enum KeyScope: Hashable, Sendable { case shared, gallery, grid }

struct KeyBinding: Sendable {
    let chord: KeyChord
    let scope: KeyScope
    let command: KeyCommand
    /// false：按住不放的重复吞掉、不执行
    let allowsRepeat: Bool
}

/// 固定键的判定表（技术方案第一部分 3.3）：不能改、不进查找表的键。能改的动作在 `KeymapStore.resolved` 里。
/// 不是给用户看的快捷键表（那张是 `ShortcutCatalog`）
enum KeyBindings {
    private typealias M = KeyChord.Mods

    private static func code(_ code: UInt16, _ mods: M = [], _ scope: KeyScope, _ command: KeyCommand, repeats: Bool = true) -> KeyBinding {
        KeyBinding(chord: KeyChord(.code(code), mods), scope: scope, command: command, allowsRepeat: repeats)
    }

    private static func char(_ c: String, _ mods: M = [], _ scope: KeyScope, _ command: KeyCommand) -> KeyBinding {
        KeyBinding(chord: KeyChord(.char(c), mods), scope: scope, command: command, allowsRepeat: true)
    }

    /// 不带 ⇧ 和带 ⇧ 两个组合都认
    private static func codeShiftToo(_ c: UInt16, _ scope: KeyScope, _ command: KeyCommand, repeats: Bool = true) -> [KeyBinding] {
        [code(c, [], scope, command, repeats: repeats), code(c, [.shift], scope, command, repeats: repeats)]
    }

    static let all: [KeyBinding] = shared + gallery + grid

    /// 两个视图共用：Esc、⇧Esc（顺序见 handleEscapeInGallery / handleEscapeInGrid）；⌘C 拷贝当前文件
    private static let shared: [KeyBinding] = codeShiftToo(KeyCode.escape, .shared, .escape) + [char("c", [.command], .shared, .copy)]

    /// 大图视图：只剩 ⌘↓。← → ↑ ↓、PageUp / PageDown、Home / End、空格是“上一个”“下一个”“第一个”“最后一个”“播放 / 暂停”
    /// 的键和附带的按法，在查找表里（8.37 KO-02、KO-04、KO-05），换了键就不再翻张
    private static let gallery: [KeyBinding] = [
        // ⌘↓ 进入文件夹只在图标视图里有用（GF-41）：画廊视图里接住、什么都不做
        code(KeyCode.down, [.command], .gallery, .enterFolder, repeats: false),
    ]

    /// 图标视图（先于共用的查）：方向键、Home / End、PageUp / PageDown、回车、空格照 0.7，和这些键现在分给了谁无关（8.37 KO-07）
    private static let grid: [KeyBinding] = {
        var rows: [KeyBinding] = [
            // ⌘A 全选、⌥⌘A 取消全选。⇧⌘A 不再认（KB-27）
            char("a", [.command], .grid, .selectAll),
            char("a", [.command, .option], .grid, .deselectAll),
            char("c", [.command], .grid, .copy),
        ]
        let directions: [(UInt16, GridSelection.Direction)] = [(KeyCode.left, .left), (KeyCode.right, .right), (KeyCode.up, .up), (KeyCode.down, .down)]
        for (c, direction) in directions {
            rows.append(code(c, [], .grid, .gridMove(direction, extend: false)))
            rows.append(code(c, [.shift], .grid, .gridMove(direction, extend: true)))
        }
        rows += codeShiftToo(KeyCode.home, .grid, .gridEdge(first: true))
        rows += codeShiftToo(KeyCode.end, .grid, .gridEdge(first: false))
        rows += codeShiftToo(KeyCode.pageUp, .grid, .gridPage(down: false))
        rows += codeShiftToo(KeyCode.pageDown, .grid, .gridPage(down: true))
        // 回车、小键盘回车、空格：看大图。按住不放的重复不算
        for c in [KeyCode.returnKey, KeyCode.keypadEnter, KeyCode.space] { rows += codeShiftToo(c, .grid, .gridOpen, repeats: false) }
        // ⌘↓：焦点在文件夹格子上时进去（GF-38、GF-41）
        rows.append(code(KeyCode.down, [.command], .grid, .enterFolder, repeats: false))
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

    /// 焦点在文字输入框里时留给输入框的 ⌘ 键（KC-105）：⌘C ⌘V ⌘X ⌘A ⌥⌘A ⌘Z ⇧⌘Z ⌘← ⌘→ ⌘↑ ⌘↓ ⌘⌫
    static let textEditingChords: Set<KeyChord> = {
        var set: Set<KeyChord> = [KeyChord(.char("a"), [.command, .option]), KeyChord(.char("z"), [.command, .shift])]
        for c in ["c", "v", "x", "a", "z"] { set.insert(KeyChord(.char(c), [.command])) }
        for c in [KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down, KeyCode.delete] { set.insert(KeyChord(.code(c), [.command])) }
        return set
    }()
}

/// 图标视图里没有作用、被吃掉的动作（KC-111；0.7 对 Z、T、R、J、L、M、⌘0、⌘9 就是这样）
let gridSwallowedActions: Set<ShortcutAction> = [.zoomToggle, .zoomFit, .zoomActual, .viewStrip, .rotateRight, .rotateLeft,
                                                 .videoBack5, .videoForward5, .videoFrameBack, .videoFrameForward, .videoMute, .videoPlayPause]

extension BrowserModel {
    /// 主窗口的按键；返回 true 表示已处理（吞掉），false 交回系统（菜单栏的快捷键才有机会执行）
    func handleKey(_ event: NSEvent, sendToFilterPanel: () -> Void = {}) -> Bool {
        if frameRequest != nil { return handleFrameKey(event) }
        let handled = handleKeyCommand(event, sendToFilterPanel: sendToFilterPanel)
        // 键盘操作也算“有动作”：重新开始自动隐藏计时（不主动显示控件）
        if handled { scheduleHide() }
        return handled
    }

    /// 这次按键在查找表里查到的动作（没有返回 nil）
    func shortcutMatch(_ event: NSEvent) -> Keymap.Match? {
        keymapStore.match(event.keyCode, KeyChord.Mods(event.modifierFlags))
    }

    /// FR1-07、08：编辑器与浏览器共用主窗口。文字输入优先由 KeyRouter 处理，
    /// 这里仅认返回和当前绑定的侧栏键，方向键、空格等交给选帧和编辑控件。
    private func handleFrameKey(_ event: NSEvent) -> Bool {
        let chord = KeyChord(event, layout: keymapStore.layout)
        if KeyBindings.command(for: chord, in: .shared)?.command == .escape {
            if !event.isARepeat {
                if sidebarShown && frameSidebarEnabled && sidebar.explorer.escape() { return true }
                // 确认框和提示框开着时，Esc 只关它（VA5-86）
                if frameRequest?.dismissDialog() != true { frameBack() }
            }
            return true
        }
        let action = shortcutMatch(event)?.action
        if action == .sidebarToggle {
            if !event.isARepeat, isShortcutEnabled(.sidebarToggle) { toggleSidebar() }
            return true
        }
        if KeyRouter.isNavigation(chord) || event.keyCode == KeyCode.returnKey || event.keyCode == KeyCode.keypadEnter {
            return false
        }
        // 其他浏览快捷键不交给菜单。回车、Tab、⌘O 和系统窗口命令仍可用。
        return action != nil || KeyRouter.textAction(chord) != nil || KeyBindings.command(for: chord, in: .grid) != nil
    }

    /// 分发的层次（先中先走，技术方案第一部分 3.5）
    private func handleKeyCommand(_ event: NSEvent, sendToFilterPanel: () -> Void) -> Bool {
        // —— 第 1 层：模态层（0.6 的代码原样搬来） ——
        // 更新说明表单打开时：Esc = 稍后，其他单键不起作用（spec U3-01、K-08）
        if UpdateChecker.shared.sheetRelease != nil {
            if event.keyCode == 53 { UpdateChecker.shared.later(); return true }
            // 带 ⌘ ⌥ ⌃ 的也不起作用，只放行 ⌘Q、⌘W 等几个（v0.8.1 BF1：原来 ⌘⌫ 等会交给菜单，动到后面的文件）
            return !Self.cheatSheetPassThrough.contains(KeyChord(event, layout: keymapStore.layout))
        }
        // 新建文件夹的对话框、它的失败提示框（v0.8 NF-21、NF-26，技术方案第二部分 2.3）：回车、Esc 给对话框，
        // 其余交给输入框，一览自己的快捷键都不触发
        if folderDialogOpen { return handleFolderDialogKey(event, match: shortcutMatch(event)) }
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
        // 等星级写完再动文件时也一样（0.9.1 B2）
        if pairCheckRunning || ratingWaitsForFiles > 0 {
            // 等星级不设时限，⌘Q、⌘W 这些要照常
            if !pairCheckRunning, Self.cheatSheetPassThrough.contains(KeyChord(event, layout: keymapStore.layout)) { return false }
            if event.keyCode == 53 { _ = viewMode == .grid ? handleEscapeInGrid() : handleEscapeInGallery() }
            return true
        }
        // 批量操作进行中：按键都不响应（spec X3-08、K-24）
        if batchRunning { return true }

        let chord = KeyChord(event, layout: keymapStore.layout)
        let match = keymapStore.match(event.keyCode, chord.mods)
        let isRepeat = event.isARepeat

        // 拼音还在选字：Esc 只取消候选，交给输入法。已有的搜索文字、面板和选片都不动
        if event.keyCode == KeyCode.escape, isComposingText { return false }

        // —— 第 2 层：快捷键速查盖在边栏上，Esc 不应先收起底下的浮动边栏（KC-117、KH-13） ——
        if let handled = handleCheatSheetKey(chord, match: match, isRepeat: isRepeat) { return handled }

        // VA5-49：从边栏唤出的筛选面板也先关当前层，保留原先的目录探查和键盘落点。
        if filterPanelOpen, KeyBindings.command(for: chord, in: .shared)?.command == .escape {
            return run(.escape)
        }

        // 自动收起后临时浮出的边栏：Esc 收回（v0.8 SB-46）
        if event.keyCode == KeyCode.escape, sidebarShown, !filterPanelOpen,
           sidebar.explorer.escape() {
            sidebar.leaveKeyboardFocus(openPending: false)
            return true
        }
        if event.keyCode == KeyCode.escape, closeSidebarOverlay() { return true }

        // —— 第 3 层：焦点在文字输入框里（主窗口里的输入框；别的窗口的由 KeyRouter 先交给输入框） ——
        // 不带 ⌘ 的键留给输入框（Esc 除外）；文字编辑用的 ⌘ 键也留给输入框（KC-105）
        if textFieldHasFocus {
            if !chord.mods.contains(.command), chord.key != .code(KeyCode.escape) { return false }
            if KeyBindings.textEditingChords.contains(chord) { return false }
        }

        // VA5-48：筛选是主窗内的叠层。导航键先给面板，不能再送到边栏、底图、放映或主菜单。
        // KC-113：主键盘、小键盘数字 0–5 一律选星级；其他评星绑定不写入文件。
        if filterPanelOpen {
            if chord.mods.subtracting(.shift).isEmpty {
                if let value = Self.ratingKey(event.keyCode) {
                    if !isRepeat { filterDigit(value) }
                    return true
                }
                let activate = [KeyCode.returnKey, KeyCode.keypadEnter, KeyCode.space].contains(event.keyCode)
                if activate || event.keyCode == KeyCode.tab || KeyRouter.isNavigation(chord) {
                    if !activate || !isRepeat { sendToFilterPanel() }
                    return true
                }
            }
            if let match, match.action.group == .rating { return true }
        }

        // —— 第 4 层：键盘焦点在边栏里（KC-114、SB-139、SB-140）；不在边栏时 ⇥ / ⇧⇥ 进入边栏（SB-130、SB-132），
        // 边栏看不见时什么都不发生、交回系统（SB-133，和 0.7 一样） ——
        if !sidebarHasKeyboardFocus, chord.key == .code(KeyCode.tab), chord.mods.subtracting(.shift).isEmpty {
            return enterSidebarKeyboardFocus()
        }
        if sidebarHasKeyboardFocus {
            if let handled = handleSidebarKey(chord, isRepeat: isRepeat) { return handled }
            // 焦点在边栏里时 ⌘↓ 没有反应，不进文件夹格子（GF-41、GF-53）
            if chord == KeyChord(.code(KeyCode.down), [.command]) { return true }
            if let match, Self.sidebarBlocks(match.action, mods: chord.mods) { return true }
            // 不在查找表里的不带 ⌘ 的键（字母、空格、⌦ 等）也一律不处理，不交给下面的固定键和视频（SB-140、SB-141）
            if !chord.mods.contains(.command) { return true }
        }

        // —— 第 5 层：未勾选项的信息卡优先于网格批量评星，也接住用户改绑和 ⇧ 派生键。
        if isGrid, infoVisible, let item = gridInfoTarget,
           let match, case .rate(let value)? = match.action.defaults.command {
            if !isRepeat { rateInfoItem(item, value: value, fromKeyboard: true) }
            return true
        }

        // —— 第 6 层：标签（TG8）。条件不满足时也吃掉，不让菜单栏再执行一次、不发提示音 ——
        if let match, case .tag(let digit)? = match.action.defaults.command {
            if !isRepeat { tagShortcut(digit) }
            return true
        }

        // —— 第 7 层：幻灯片进行中（B9）：空格暂停 / 继续，逐帧、缩放、铺满窗口吃掉；其余交给下面 ——
        if let handled = handleSlideshowKey(chord, match: match, isRepeat: isRepeat) { return handled }

        // 0.8.0 的编辑键 E、⇧E：编辑去掉了，按习惯按到时没有反应、不发提示音（v0.8.1 RE1）；录给了别的动作时照常执行
        if match == nil, chord.mods.subtracting(.shift).isEmpty, keymapStore.layout.baseChar(event.keyCode) == "e" { return true }

        // —— 第 8 层：图标视图（spec 第 9 节、KC-110、KC-111）；返回 nil 的按键和大图视图共用下面的处理 ——
        if viewMode == .grid, let handled = handleGridKey(chord, match: match, isRepeat: isRepeat) { return handled }

        // —— 第 9 层：两个视图共用，按动作 ——
        if let match {
            // 快捷键速查（KH-01、KH-02）：叫不出来的时候也吃掉、没有反应（KB-06、KH-20）；按住不放只切换一次（KH-22）
            if match.action == .cheatSheet {
                if !isRepeat, canToggleCheatSheet { toggleCheatSheet() }
                return true
            }
            // ⇧ 加评星键（KC10）：评完跳到下一张，开着“评星后自动跳到下一张”时反过来（KC-172 至 KC-184）
            if match.via == .derived, case .rate(let value)? = match.action.defaults.command {
                if !isRepeat { rateAndAdvance(value, keyCode: event.keyCode) }
                return true
            }
            if let handled = runShortcut(match, isRepeat: isRepeat) { return handled }
            // “播放 / 暂停”的键（默认空格）：从图标视图进来看照片时回去（spec V3-05、8.37 KO-06）；视频上交给视频那一层
            if match.action == .videoPlayPause, viewMode != .grid, cameFromGrid, current?.kind != .video {
                if !isRepeat { returnToGrid() }
                return true
            }
        }
        if let binding = KeyBindings.command(for: chord, in: .shared) {
            if !binding.allowsRepeat, isRepeat { return true }
            return run(binding.command)
        }
        // 下面两层只在大图视图里
        guard viewMode != .grid else { return false }

        // —— 第 10 层：大图视图的固定键 ——
        if let binding = KeyBindings.command(for: chord, in: .gallery) {
            if !binding.allowsRepeat, isRepeat { return true }
            if run(binding.command) { return true }
        }

        // —— 第 11 层：视频 ——
        return handleVideoKey(chord, match: match, isRepeat: isRepeat)
    }

    /// 边栏有键盘焦点时，不是边栏自己的键里吞掉不执行的（KC-114）：不带 ⌘ 的；移到废纸篓、送到常用文件夹、评星、标签不管带不带 ⌘
    nonisolated static func sidebarBlocks(_ action: ShortcutAction, mods: KeyChord.Mods) -> Bool {
        !mods.contains(.command) || [.trash, .favorite1, .favorite2, .favorite3].contains(action)
            || action.group == .rating || action.group == .tags
    }

    /// 按查到的动作执行（第 9 层）。返回 nil：这个动作不在这一层做（视频的几个在第 11 层）。
    /// 不允许按住重复的吞掉重复（KC-112）；凡是有菜单项的动作一律返回 true，键到不了菜单，不会执行两次（KC-118）
    private func runShortcut(_ match: Keymap.Match, isRepeat: Bool) -> Bool? {
        let defaults = match.action.defaults
        guard let command = defaults.command else { return nil }
        if !defaults.repeats, isRepeat { return true }
        // 0.7 由菜单执行的和这一版新加的动作：菜单项灰着，按键就没有反应（技术方案 3.5 第 9 条）
        if Self.menuExecutedActions.contains(match.action) {
            if isShortcutEnabled(match.action) { _ = run(command) }
            return true
        }
        return run(command)
    }

    /// ⇧ 加评星键（KC10，技术方案 3.6）。派生键只在做了 KC10 时进查找表，所以到这里一定是做了的。
    /// 要按 ⇧ 才打得出数字的布局（法文等）上，⇧ 加数字行照旧只评星（KC-178）；图标视图多选时只批量评星、不跳（KC-179）
    private func rateAndAdvance(_ value: Int, keyCode: UInt16) {
        if viewMode == .grid, isMultiSelection {
            rateSelection(value)
            return
        }
        let digitRow = KeyCode.digitRow.contains(keyCode) && keymapStore.layout.digitRowNeedsShift
        rateCurrent(value, fromKeyboard: true, invertAdvance: !digitRow)
    }

    /// 由菜单那一项执行、按键能不能用跟着菜单项灰不灰的动作
    static let menuExecutedActions: Set<ShortcutAction> = [
        .videoSaveFrame, .videoCopyFrame,
        .copyPath, .exportJPEG, .copyFileNames, .sidebarToggle, .folderEnclosing, .folderPrevious, .folderNext,
        .folderBack, .folderForward, .folderNew, .folderNewWithSelection, .folderRefresh,
    ]

    /// 按键能不能用 = 菜单项灰不灰（第零部分 1.1）。0.7 起就由分发执行的动作不经过这里，沿用各自执行函数里的判断
    func isShortcutEnabled(_ a: ShortcutAction) -> Bool {
        if frameRequest != nil { return a == .sidebarToggle && canToggleSidebar }
        return switch a {
        case .copyPath: fileMenu(.menuBarFile).first { $0.action == .copyPath }?.enabled ?? false
        case .exportJPEG: fileMenu(.menuBarFile).first { $0.action == .exportJPEG }?.enabled ?? false
        case .copyFileNames: fileMenu(.menuBarFile).first { $0.action == .copyFileNames }?.enabled ?? false
        case .slideshow: slideshow != nil || canStartPresentation
        case .videoSaveFrame, .videoCopyFrame: !textFieldHasFocus && canGrabFrame
        // 第二部分（边栏、换文件夹、刷新、新建文件夹）：和菜单项灰不灰同一个判断
        case .sidebarToggle: canToggleSidebar
        case .folderEnclosing: canGoEnclosing
        case .folderPrevious, .folderNext: canGoSibling
        case .folderRefresh: canRefresh
        // 新建文件夹（NF-05）；用所选项新建全是受保护的时也接，出警告条（NF-31）
        case .folderNew: canNewFolder
        case .folderNewWithSelection: canNewFolderWithSelection || newFolderWithSelectionAllProtected
        // 后退 / 前进（FT17）
        case .folderBack: canGoBack
        case .folderForward: canGoForward
        default: true
        }
    }

    /// 执行共用和大图视图的命令。返回 false：这一层不处理，交给下面
    private func run(_ command: KeyCommand) -> Bool {
        switch command {
        case .trash:
            // 图标视图：一张按单张规则，多张一定先确认，没有选中时没有反应（spec K-07）
            // 信息卡指着没选中的那一张时删它，勾选不动（VA5-17）
            if viewMode == .grid {
                actingOnInspectedItem {
                    if isMultiSelection { requestBatchDelete() } else if current != nil { requestDelete() }
                }
            } else {
                requestDelete()
            }
        case .escape:
            return viewMode == .grid ? handleEscapeInGrid() : handleEscapeInGallery()
        case .rate(let value):
            // 图标视图多选时是批量评星（spec X7）；筛选面板开着时已经截走（KC-113）
            if viewMode == .grid, isMultiSelection {
                rateSelection(value)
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
        case .clearFilter: clearFilterWithToast()   // ⌥⌘F：没有筛选生效没有反应（FL-82），面板开着关着都行（KB-05）
        case .type(let filter): setFilter(filter)
        case .copy: copyCurrentFile()         // ⌘C 拷贝当前文件（spec M3-05）
        case .previous: previous()
        case .next: next()
        case .first: first()
        case .last: last()
        case .strip: effectiveStripVisible.toggle()
        case .rotate(let turns): rotate(turns)
        case .info: toggleInfo()
        case .fullScreen, .fillWindow:
            // VA4-14：选片时临览焦点，保留原来的整批勾选。
            if isGrid, let focus = grid.focus, !isFolderEntry(focus) {
                openFromGrid(focus)
                guard !isGrid else { return true }
            } else if isPicking { return true }
            if case .fullScreen = command { toggleFullScreen() }
            else { toggleFillWindow() }
        case .slideshow: togglePresentation()    // ⇧⌘F：灰的时候没有反应（SL-14、SL-15）
        case .favorite(let index):
            // ⌥1–⌥3（TF-22、KB-07）：没设第 N 个出提示条、受保护出警告条、文件夹不在出警告条；其余不能用时没有反应。
            // v0.8：按这一块选的方式送（FV-49）
            actingOnInspectedItem { sendToFavorite(index, source: .key) }
        case .viewMode: toggleViewMode()      // G：画廊视图 ↔ 图标视图（spec K-01）
        case .enterFolder:
            // 画廊视图里没有反应（GF-41）；图标视图里由 handleGridKey 执行
            return true
        case .selectAll, .deselectAll, .gridMove, .gridEdge, .gridPage, .gridOpen:
            // 只在 `.grid` 范围里出现，由 handleGridKey 执行
            return false
        // 0.7 由菜单执行的两个：执行菜单那一项（灰不灰已经在 runShortcut 里问过）
        case .copyPath: performFromMenuBar(.copyPath)
        case .saveFrame: perform(.saveFrame)
        case .copyFrame: perform(.copyFrame)
        case .exportJPEG: performFromMenuBar(.exportJPEG)
        // 拷贝文件名（第三部分 SP1）：灰不灰已经在 runShortcut 里问过
        case .copyFileNames: performFromMenuBar(.copyFileNames)
        // 第二部分：边栏、上一级、上一个 / 下一个文件夹、刷新、新建文件夹（灰不灰已经在 runShortcut 里问过）
        case .sidebar: toggleSidebar()
        case .enclosingFolder: goEnclosingFolder()
        case .siblingFolder(let forward): goSiblingFolder(forward: forward)
        case .refresh: refresh()
        case .newFolder: requestNewFolder()
        case .newFolderWithSelection: requestNewFolderWithSelection()
        // 后退 / 前进（FT17）：灰不灰已经在 runShortcut 里问过
        case .history(let back): if back { goBack() } else { goForward() }
            break
        }
        return true
    }

    /// 视频那一层（第 11 层）：播放 / 暂停（默认空格，8.37 KO-06）、快退 / 快进 5 秒、静音、后退 / 前进一帧按动作认
    /// （默认 J / L / M、逗号 / 句号，0.7 的“键位或打出的字符”由查找表的同义键给，VT-17）；“上一个 / 下一个”的键在第 9 层切换文件
    func handleVideoKey(_ chord: KeyChord, match: Keymap.Match?, isRepeat: Bool) -> Bool {
        let action = match?.action
        // 当前是照片、实况正在播：只放行静音（不叫出控制条），仍是 video.toggleMute()，实况的声音跟着它走（v0.7 PR-68）
        if current?.kind == .image, livePhotoPlaying {
            guard action == .videoMute else { return false }
            video.toggleMute()
            return true
        }
        guard current?.kind == .video, failure == nil, video.isActive else { return false }
        switch action {
        case .videoFrameBack?, .videoFrameForward?:
            video.stepFrame(action == .videoFrameForward ? 1 : -1)   // 没准备好时不动（VT-27），但键照样吃掉
            revealFloatingBarForKey()    // 控制条出现，圆点上方显示百分之一秒（VT-23）
            return true
        case .videoBack5?: video.skip(by: -VideoTransport.skipSeconds)
        case .videoForward5?: video.skip(by: VideoTransport.skipSeconds)
        case .videoMute?: video.toggleMute()
        case .videoPlayPause?: video.togglePlay()
        default: return false
        }
        revealFloatingBarForKey()   // 控制条出现 2.5 秒，不动光标（VX-14）
        return true
    }

    /// 中央播放键与放映条共用暂停状态。确认或短片编辑时不能越过弹窗恢复播放。
    var canResumeVideoFromPoster: Bool {
        guard movieRequest == nil, pendingDelete == nil, pendingBatchDelete == nil,
              !isGrid, current?.kind == .video, failure == nil, !video.isPlaying else { return false }
        guard let show = slideshow else { return true }
        return !show.confirmPaused && !show.holds.contains(.movie) && show.phase == .video
    }

    func resumeVideoFromPoster() {
        guard canResumeVideoFromPoster else { return }
        if slideshow?.userPaused == true { setSlideshowPaused(false) }
        else { video.play() }
        revealFloatingBarForKey()
    }

    /// 单击视频画面（v0.8 VX16，UI-117、UI-118）：和空格一样播放 / 暂停，控制条出现 2.5 秒（VX-14）。
    /// 点不点得到、算不算点按由大图区判断（StageClick）；这里再挡一次不该切换的情况（UI-123）
    func toggleVideoByClick() {
        guard !isGrid, current?.kind == .video, failure == nil, video.isActive,
              slideshow == nil else { return }
        video.togglePlay()
        revealFloatingBarForKey()
    }

    // MARK: - Esc 的顺序（只写在这两个函数里，别处不接 Esc）

    /// 大图视图（KB-10）：一次 Esc 只做一件事（spec K-20）。
    /// 0b 只搬 0.6 现有的步骤，顺序不变；标「阶段 n」的注释是后面各家要加的那一行的位置
    func handleEscapeInGallery() -> Bool {
        // 正在找上一个 / 下一个文件夹：只取消找，不退出铺满、全屏（v0.8 GO-20）
        if cancelFolderSearch() { return true }
        // 正在等星级写完：只取消这次移动、删除（0.9.1 B2）
        if cancelRatingWait() { return true }
        // 「正在核对…」时只取消核对（PR-24）
        if pairCheckRunning { cancelPairCheck(); return true }
        // 倍速菜单开着时只关它（VX-56、VT-04）
        if speedMenuOpen { closeSpeedMenu(); return true }
        // 先关「标签…」面板和相机预览图气泡（spec KB-06、PV2-04）
        if tagsPanelOpen { closeTagsPanel(); return true }
        if cameraPreviewPopoverOpen { closeCameraPreviewPopover(); return true }
        // 关快捷键速查（KH-13）：幻灯片在放、表也开着时，第一次 Esc 只关表
        if cheatSheetOpen { closeCheatSheet(); return true }
        // VA5-49：放映时可打开筛选，先关闭筛选并继续放映，再按一次才退出。
        if filterPanelOpen { closeFilterPanel(); return true }
        if slideshow != nil { stopSlideshow(); return true }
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
        // 正在找上一个 / 下一个文件夹：只取消找（v0.8 GO-20）
        if cancelFolderSearch() { return true }
        // 正在等星级写完：只取消这次移动、删除（0.9.1 B2）
        if cancelRatingWait() { return true }
        // 「正在核对…」时只取消核对（PR-24）
        if pairCheckRunning { cancelPairCheck(); return true }
        if tagsPanelOpen { closeTagsPanel(); return true }
        if cameraPreviewPopoverOpen { closeCameraPreviewPopover(); return true }
        // 关快捷键速查（KH-13）
        if cheatSheetOpen { closeCheatSheet(); return true }
        if filterPanelOpen { closeFilterPanel(); return true }
        if infoVisible { setInfoVisible(false); return true }
        if isPicking { endPicking(); return true }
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
