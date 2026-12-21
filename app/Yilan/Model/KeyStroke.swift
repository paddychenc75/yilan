import AppKit
import SwiftUI

// 一个键的表示（v0.8 技术方案第一部分 3.2）：存下来的、显示在键帽上的、写到菜单上的都是它。
// 数字行、小键盘、F 键、方向键这类按位置认（`.code`）；字母和符号按当前键盘布局打出的字符认（`.char`），
// 同时记下录键那一刻的位置，布局里找不到这个字符时退回按位置（`KeyLayout.locate`）。

/// 用到的键码（美式键盘的位置；`kVK_*`）
enum KeyCode {
    static let returnKey: UInt16 = 36, tab: UInt16 = 48, space: UInt16 = 49, delete: UInt16 = 51, escape: UInt16 = 53
    static let forwardDelete: UInt16 = 117, home: UInt16 = 115, end: UInt16 = 119, pageUp: UInt16 = 116, pageDown: UInt16 = 121
    static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
    static let keypadEnter: UInt16 = 76

    /// 主键盘数字行 0–9 的键码（下标就是数字）
    static let digitRow: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
    /// 小键盘 0–9 的键码（下标就是数字）
    static let keypadDigits: [UInt16] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
    /// 小键盘的其他键：. * + 清除 / 回车 - =
    static let keypadOthers: [UInt16: String] = [65: ".", 67: "*", 69: "+", 71: "⌧", 75: "/", 76: "⌤", 78: "−", 81: "="]
    /// F1–F19（下标 + 1 就是第几个）
    static let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80]

    /// 主键盘数字 → 同一个数字的小键盘键（小键盘那一份，KC-39）；+ − 也有小键盘那一份（⌘+、⌘− 用）
    static func keypadTwin(of code: UInt16) -> UInt16? {
        if let digit = digitRow.firstIndex(of: code) { return keypadDigits[digit] }
        return nil
    }

    static func isKeypad(_ code: UInt16) -> Bool { keypadDigits.contains(code) || keypadOthers[code] != nil }

    /// 按位置认的键（技术方案 3.2）：方向键、Home、End、PageUp、PageDown、回车、小键盘回车、空格、⇥、Esc、⌫、⌦、
    /// F1–F19、主键盘数字行 0–9、小键盘全部键
    static func isPositional(_ code: UInt16) -> Bool {
        [returnKey, tab, space, delete, escape, forwardDelete, home, end, pageUp, pageDown, left, right, down, up, keypadEnter].contains(code)
            || functionKeys.contains(code) || digitRow.contains(code) || isKeypad(code)
    }
}

/// 存下来的一个键：哪个键 + 哪些修饰键 + 附带的按法标记
struct KeyStroke: Sendable {
    enum Key: Hashable, Sendable {
        /// 按位置认
        case code(UInt16)
        /// 按字符认：当前布局下不按修饰键打出的字符（小写）；`recordedCode` 是录的那一刻的位置，布局里打不出这个字符时退回它（KC-202）
        case char(String, recordedCode: UInt16)
    }

    var key: Key
    /// ⌘ ⇧ ⌥ ⌃，沿用分发的 `KeyChord.Mods`
    var mods: KeyChord.Mods
    /// 带小键盘那一份（只有默认键是 true，KC-39、KC-40）：主键盘数字的同一个数字的小键盘键，⌘+ / ⌘− 的小键盘 + −
    var keypadTwin = false
    /// ⌘ 加数字行 1、2、3、9、0 自动带 ⇧⌘ 同一个键（KC-43）；false = 那一份被单独拿走了（KC-44）
    var shiftCommandTwin = true

    init(_ key: Key, _ mods: KeyChord.Mods = [], keypadTwin: Bool = false, shiftCommandTwin: Bool = true) {
        self.key = key
        self.mods = mods
        self.keypadTwin = keypadTwin
        self.shiftCommandTwin = shiftCommandTwin
    }

    /// 按位置的键
    static func code(_ code: UInt16, _ mods: KeyChord.Mods = [], keypad: Bool = false) -> KeyStroke {
        KeyStroke(.code(code), mods, keypadTwin: keypad)
    }

    /// 按字符的键（字符一律小写）
    static func char(_ c: String, _ recordedCode: UInt16, _ mods: KeyChord.Mods = [], keypad: Bool = false) -> KeyStroke {
        KeyStroke(.char(c.lowercased(), recordedCode: recordedCode), mods, keypadTwin: keypad)
    }

    /// 主键盘数字行的数字键
    static func digit(_ n: Int, _ mods: KeyChord.Mods = [], keypad: Bool = false) -> KeyStroke {
        .code(KeyCode.digitRow[n], mods, keypad: keypad)
    }

    /// 录键时的位置（按位置的键就是它本身）
    var code: UInt16 {
        switch key {
        case .code(let c): c
        case .char(_, let c): c
        }
    }

    /// 这个键带不带 ⇧⌘ 那一份：⌘ 加数字行 1、2、3、9、0（KC-43）
    var hasShiftCommandTwin: Bool {
        guard shiftCommandTwin, mods == [.command], case .code(let c) = key else { return false }
        return [18, 19, 20, 25, 29].contains(c)
    }

    /// 小键盘那一份落在哪个键：数字行 → 同一个数字的小键盘键；⌘+ → 小键盘 +；⌘− → 小键盘 −
    var keypadTwinCode: UInt16? {
        guard keypadTwin else { return nil }
        switch key {
        case .code(let c): return KeyCode.keypadTwin(of: c)
        case .char("+", _), .char("=", _): return 69
        case .char("-", _), .char("−", _): return 78
        case .char: return nil
        }
    }
}

// == 和哈希只看 key（字符键只比字符）和 mods：录到“同一个键”不管当时在哪个位置
extension KeyStroke: Hashable {
    private var identity: String {
        switch key {
        case .code(let c): "code:\(c)"
        case .char(let s, _): "char:\(s)"
        }
    }

    static func == (a: KeyStroke, b: KeyStroke) -> Bool { a.identity == b.identity && a.mods == b.mods }

    func hash(into hasher: inout Hasher) {
        hasher.combine(identity)
        hasher.combine(mods)
    }
}

// MARK: - 存储格式（技术方案第一部分 4.2）

/// `{"code": 35, "char": "p", "mods": ["cmd"], "keypad": true, "shiftCmd": false}`：
/// code 必有（字符键是录的那一刻的位置）；char 只有字符键有；mods 空时省略；keypad 只在 true 时写；shiftCmd 只在 false 时写
extension KeyStroke: Codable {
    private enum CodingKeys: String, CodingKey { case code, char, mods, keypad, shiftCmd }

    private static let modNames: [(String, KeyChord.Mods)] = [("ctrl", .control), ("opt", .option), ("shift", .shift), ("cmd", .command)]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let code = try c.decode(UInt16.self, forKey: .code)
        guard code < 128 else { throw DecodingError.dataCorruptedError(forKey: .code, in: c, debugDescription: "键码超出范围") }
        if let ch = try c.decodeIfPresent(String.self, forKey: .char) {
            // 一个键必须正好是一个字（v0.8 RV-05）：空的、两个字以上的（手改偏好）当作认不出的键，这一行不生效（KC-132）
            guard ch.count == 1 else { throw DecodingError.dataCorruptedError(forKey: .char, in: c, debugDescription: "不是一个字") }
            key = .char(ch.lowercased(), recordedCode: code)
        } else {
            key = .code(code)
        }
        var mods: KeyChord.Mods = []
        for name in try c.decodeIfPresent([String].self, forKey: .mods) ?? [] {
            guard let m = Self.modNames.first(where: { $0.0 == name })?.1 else {
                throw DecodingError.dataCorruptedError(forKey: .mods, in: c, debugDescription: "不认识的修饰键 \(name)")
            }
            mods.insert(m)
        }
        self.mods = mods
        keypadTwin = try c.decodeIfPresent(Bool.self, forKey: .keypad) ?? false
        shiftCommandTwin = try c.decodeIfPresent(Bool.self, forKey: .shiftCmd) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(code, forKey: .code)
        if case .char(let s, _) = key { try c.encode(s, forKey: .char) }
        let names = Self.modNames.filter { mods.contains($0.1) }.map(\.0)
        if !names.isEmpty { try c.encode(names, forKey: .mods) }
        if keypadTwin { try c.encode(true, forKey: .keypad) }
        if !shiftCommandTwin { try c.encode(false, forKey: .shiftCmd) }
    }
}

// MARK: - 键帽上写什么（KC-99）

extension KeyChord.Mods {
    /// 修饰键按 ⌃⌥⇧⌘ 的顺序
    var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

extension KeyStroke {
    /// 键帽文字：修饰键在前；数字行写数字（法文键盘也写数字）；小键盘写“小键盘 1”；字母写大写；
    /// 字符键写它在当前布局上落到的那个键打出的字符，退回按位置时写那个位置在当前布局上的字符（KC-99、KC-202）
    func label(in layout: KeyLayout) -> String {
        if case .code(let c) = key, KeyCode.isKeypad(c) {
            let name = KeyCode.keypadDigits.firstIndex(of: c).map(String.init) ?? KeyCode.keypadOthers[c] ?? "?"
            return mods.symbols + String(localized: "小键盘 \(name)", comment: "键帽：小键盘的键，%@ 是键上的字")
        }
        return mods.symbols + keyName(in: layout)
    }

    /// 不带修饰键的那部分
    func keyName(in layout: KeyLayout) -> String {
        switch key {
        case .code(let c):
            return Self.positionalName(c) ?? Self.display(layout.baseChar(c), fallback: "?")
        case .char(let s, let recorded):
            // 布局里打得出（不按修饰键，或按 ⇧ / ⌥）：写原字符；打不出：写录键位置在当前布局上的字符
            if layout.locate(s) != nil { return Self.display(s, fallback: s) }
            return Self.display(layout.baseChar(recorded), fallback: Self.display(s, fallback: s))
        }
    }

    /// 按位置认的键的名字（数字行、方向键、F 键等）；不是这类键返回 nil
    static func positionalName(_ c: UInt16) -> String? {
        if let digit = KeyCode.digitRow.firstIndex(of: c) { return String(digit) }
        if let f = KeyCode.functionKeys.firstIndex(of: c) { return "F\(f + 1)" }
        switch c {
        case KeyCode.left: return "←"
        case KeyCode.right: return "→"
        case KeyCode.up: return "↑"
        case KeyCode.down: return "↓"
        case KeyCode.home: return "Home"
        case KeyCode.end: return "End"
        case KeyCode.pageUp: return "PageUp"
        case KeyCode.pageDown: return "PageDown"
        case KeyCode.returnKey: return "↩"
        case KeyCode.tab: return "⇥"
        case KeyCode.escape: return "Esc"
        case KeyCode.delete: return "⌫"
        case KeyCode.forwardDelete: return "⌦"
        case KeyCode.space: return String(localized: "空格", comment: "快捷键列表里的空格键")
        default: return nil
        }
    }

    /// 字符写到键帽上：字母大写（ß 这类大写后变成两个字的不变）；连字符写成减号（照 0.7 的 ⌘−）
    private static func display(_ s: String, fallback: String) -> String {
        guard !s.isEmpty else { return fallback }
        if s == "-" { return "−" }
        let upper = s.uppercased()
        return upper.count == s.count ? upper : s
    }
}

// MARK: - 写到菜单上（技术方案第一部分 3.4、3.12）

extension KeyStroke {
    /// 菜单项右边写的键。小键盘的键菜单写不出“小键盘”，返回 nil（KC-142）。
    /// 方向键、F1–F19、⌦、Home / End、PageUp / PageDown 用 AppKit 的功能键字符；⌫ 照 0.7 用退格符
    var menuShortcut: MenuShortcut? {
        let key: String
        switch self.key {
        case .code(let c):
            if KeyCode.isKeypad(c) { return nil }
            if let digit = KeyCode.digitRow.firstIndex(of: c) {
                key = String(digit)
            } else if let f = KeyCode.functionKeys.firstIndex(of: c) {
                key = Self.functionKey(NSF1FunctionKey + f)
            } else {
                switch c {
                case KeyCode.delete: key = MenuShortcut.delete.key
                case KeyCode.forwardDelete: key = Self.functionKey(NSDeleteFunctionKey)
                case KeyCode.left: key = Self.functionKey(NSLeftArrowFunctionKey)
                case KeyCode.right: key = Self.functionKey(NSRightArrowFunctionKey)
                case KeyCode.up: key = Self.functionKey(NSUpArrowFunctionKey)
                case KeyCode.down: key = Self.functionKey(NSDownArrowFunctionKey)
                case KeyCode.home: key = Self.functionKey(NSHomeFunctionKey)
                case KeyCode.end: key = Self.functionKey(NSEndFunctionKey)
                case KeyCode.pageUp: key = Self.functionKey(NSPageUpFunctionKey)
                case KeyCode.pageDown: key = Self.functionKey(NSPageDownFunctionKey)
                case KeyCode.space: key = " "
                case KeyCode.tab: key = "\t"
                case KeyCode.returnKey: key = "\r"
                case KeyCode.escape: key = "\u{1B}"
                default: return nil
                }
            }
        case .char(let s, _):
            // 菜单只能写一个字的键（`KeyEquivalent(Character(_:))` 遇到两个字会崩，v0.8 RV-05）；不是一个字的不写到菜单上
            guard s.count == 1 else { return nil }
            key = s
        }
        return MenuShortcut(key: key, command: mods.contains(.command), shift: mods.contains(.shift),
                            option: mods.contains(.option), control: mods.contains(.control))
    }

    private static func functionKey(_ scalar: Int) -> String {
        String(Character(UnicodeScalar(UInt32(scalar))!))
    }
}

extension MenuShortcut {
    /// 菜单上要写的那一个键：这个动作排在前面的键，小键盘的跳到下一个；没有返回 nil（KC-140、KC-142）。
    /// 右键菜单、`FileMenuItem` 用；第二、三部分的菜单项直接接它
    @MainActor
    static func `for`(_ a: ShortcutAction) -> MenuShortcut? {
        KeymapStore.shared.keymap.menuKey(for: a)?.menuShortcut
    }

    /// 换成 SwiftUI 的菜单快捷键（菜单栏用）。⌫ 用 `.delete`，功能键字符直接当键
    var keyboardShortcut: KeyboardShortcut {
        var modifiers: EventModifiers = []
        if command { modifiers.insert(.command) }
        if shift { modifiers.insert(.shift) }
        if option { modifiers.insert(.option) }
        if control { modifiers.insert(.control) }
        let keyEquivalent = self == .delete ? KeyEquivalent.delete : KeyEquivalent(Character(key))
        return KeyboardShortcut(keyEquivalent, modifiers: modifiers)
    }
}
